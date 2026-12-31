import SwiftUI
import PhotosUI
import Combine
import UIKit
import UniformTypeIdentifiers


enum AIAvatarImageCache {
    private static let cache = NSCache<NSData, UIImage>()
    static func image(for data: Data) -> UIImage? {
        let key = data as NSData
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: key, cost: data.count)
        return image
    }
}

// MARK: - 聊天引擎

@MainActor
final class AIChatEngine: ObservableObject {
    @Published var conversation: AIConversation
    @Published var isStreaming = false
    @Published var planMode = false
    @Published var pendingCommand: PendingCommand?
    @Published var errorMessage: String?
    /// 失败后可点「重试」续接（只重试模型请求，不重跑已执行的服务器命令）
    @Published var canRetry = false
    /// /compact 压缩中（调模型生成摘要；失败保留原文）
    @Published var isCompacting = false
    /// 上一轮服务商没返回 usage（用量统计没计入，要明示不能装作 0）
    @Published var lastUsageMissing = false

    struct PendingCommand: Identifiable {
        let id = UUID()
        let toolName: String
        let command: String
        let serverName: String
        /// 破坏性命令标红原因；非空时确认弹窗红色警告 + 二次确认
        var destructiveWarnings: [String] = []
        /// MCP 工具确认：标题/说明/复制按钮文案与服务器命令不同，command 存参数全文
        var isMCP: Bool = false
        var heading: String? = nil
        var detail: String? = nil
    }

    private var confirmContinuation: CheckedContinuation<Bool, Never>?
    private var streamTask: Task<Void, Never>?
    private let backgroundKeeper = BackgroundTaskKeeper()
    private var lifecycleCancellables: Set<AnyCancellable> = []
    /// 本轮期间切过后台（断流多半因此，回前台自动重试一次）
    private var appWasBackgroundedThisTurn = false
    private var autoRetriedThisTurn = false
    private var pendingAutoRetry = false
    private var executedToolCountThisTurn = 0
    /// 本轮对话已确认过普通命令（每轮确认一次策略用；发新消息重置）
    private var confirmedThisTurn = false
    /// 本轮已确认过 MCP 工具（与服务器命令分开记：确认过命令不等于确认过 MCP）
    private var mcpConfirmedThisTurn = false
    /// 递增令牌：用户停止/新发消息后，旧的延迟自动重试作废
    private var retryGeneration = 0
    /// 引擎代次：stop/新一轮/compact 时递增。在途旧任务落盘、改状态、
    /// 弹确认前都比对代次，删除/恢复/clear 后旧任务不复活会话、
    /// 不清掉新一轮的 isStreaming/isCompacting。
    private var generation = 0

    private func isCurrentGeneration(_ gen: Int) -> Bool {
        gen == generation && !Task.isCancelled
    }

    /// 代次守卫落盘：旧任务的 upsert 直接丢弃。
    private func upsertIfCurrent(ai: AIStore, generation gen: Int) {
        guard gen == generation else { return }
        ai.upsertConversation(conversation)
    }

    /// 消息截断/压缩后清理被删消息的附件原文件：确认无现存会话、
    /// 当前会话剩余消息与待发附件仍引用同一路径才删。
    private func deleteStoredFiles(candidates: Set<String>, ai: AIStore,
                                   retainedAttachments: [AIAttachment]) {
        AIAttachmentFileStore.deleteUnreferencedStoredFiles(
            candidates: candidates,
            retainedConversations: ai.conversations + [conversation],
            retainedAttachments: retainedAttachments)
    }

    private struct TurnContext {
        weak var ai: AIStore?
        var server: ServerProfile?
        var extraSystem: String?
        /// 本轮是否为需 MCP 的技能调用：重试保持同样的 MCP 加载，
        /// 不靠解析 extraSystem 字符串猜。
        var invokesMCPSkill: Bool = false
    }
    private var lastContext: TurnContext?

    init(conversation: AIConversation) {
        self.conversation = conversation
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    if self.isStreaming { self.appWasBackgroundedThisTurn = true }
                }
            }
            .store(in: &lifecycleCancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    guard self.pendingAutoRetry, !self.isStreaming else { return }
                    self.pendingAutoRetry = false
                    self.retryInternal()
                }
            }
            .store(in: &lifecycleCancellables)
    }

    func stop() {
        retryGeneration += 1
        generation += 1
        pendingAutoRetry = false
        canRetry = false
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
        isCompacting = false
        backgroundKeeper.end()
        resolveConfirm(false)
    }

    /// 用户点「重试」：只重新发模型请求续接，历史里的工具结果保留，
    /// 已执行的服务器命令绝不重跑。
    func retry() {
        guard !isStreaming, !isCompacting else { return }
        pendingAutoRetry = false
        autoRetriedThisTurn = false
        appWasBackgroundedThisTurn = false
        retryInternal()
    }

    /// 长按用户消息重试：保留该消息，删掉其后的回复/工具结果后重新生成。
    /// 已在服务器执行过的命令不会被撤销；新一轮若再发命令仍走确认。
    func retryUserMessage(id: UUID, ai: AIStore, server: ServerProfile?,
                          retainedAttachments: [AIAttachment] = []) {
        guard !isStreaming, !isCompacting,
              let provider = ai.activeProvider, !provider.selectedModel.isEmpty,
              let index = conversation.messages.firstIndex(where: {
                  $0.id == id && $0.role == .user
              }) else {
            if ai.activeProvider?.selectedModel.isEmpty != false {
                errorMessage = L10n.c("chat.noModel")
            }
            return
        }
        let removedPaths = AIAttachmentFileStore.storedPaths(
            in: Array(conversation.messages[(index + 1)...])
                .flatMap(\.attachments))
        conversation.messages.removeSubrange((index + 1)...)
        conversation.serverID = server?.id
        conversation.serverName = server?.displayName
        ai.upsertConversation(conversation)
        deleteStoredFiles(candidates: removedPaths, ai: ai,
                          retainedAttachments: retainedAttachments)
        retryGeneration += 1
        confirmedThisTurn = false
        mcpConfirmedThisTurn = false
        canRetry = false
        errorMessage = nil
        runTurn(ai: ai, server: server, extraSystem: nil)
    }

    /// /compact：调当前模型把历史压成摘要，成功才替换；失败保留原文。
    func compact(ai: AIStore,
                 retainedAttachments: [AIAttachment] = []) {
        guard !isStreaming, !isCompacting else { return }
        guard AICompactLogic.canCompact(messages: conversation.messages) else {
            errorMessage = L10n.c("chat.compact.tooShort")
            return
        }
        guard let provider = ai.activeProvider, !provider.selectedModel.isEmpty else {
            errorMessage = L10n.c("chat.noModel")
            return
        }
        let original = conversation.messages
        generation += 1
        let gen = generation
        isCompacting = true
        errorMessage = nil
        backgroundKeeper.begin(name: "AICompact")
        streamTask = Task {
            defer {
                // 旧任务收尾不清新一轮的状态（stop 已清过，这里只清自己的）
                if gen == generation {
                    isCompacting = false
                    backgroundKeeper.end()
                }
            }
            let client = AIClient(provider: provider, apiKey: ai.apiKey(for: provider),
                                  settings: ai.settings, socks5Password: ai.socks5Password)
            var summary = ""
            do {
                for try await event in client.streamChat(
                    system: AICompactLogic.summaryInstruction,
                    history: [AIMessage(role: .user,
                                        content: AICompactLogic.transcript(messages: original,
                                                           knownSecrets: knownSecrets(ai: ai, server: lastContext?.server)))],
                    toolsEnabled: false) {
                    switch event {
                    case .textDelta(let delta): summary += delta
                    case .usage(let usage):
                        if isCurrentGeneration(gen) {
                            conversation.usage.add(usage)
                            ai.recordUsage(provider: provider, usage: usage)
                        }
                    default: break
                    }
                }
            } catch {
                if gen == generation, !(error is CancellationError) {
                    errorMessage = L10n.cf("chat.compact.failed", error.localizedDescription)
                }
                return
            }
            guard isCurrentGeneration(gen) else { return }
            guard !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = L10n.c("chat.compact.noSummary")
                return
            }
            let removedPaths = AIAttachmentFileStore.storedPaths(
                in: conversation.messages.flatMap(\.attachments))
            conversation.messages = AICompactLogic.replacedMessages(summary: summary)
            conversation.contextTokens = 0
            upsertIfCurrent(ai: ai, generation: gen)
            deleteStoredFiles(candidates: removedPaths, ai: ai,
                              retainedAttachments: retainedAttachments)
        }
    }

    /// 本机已知真实凭据（脱敏器精确打码用）：各服务商 API Key、SOCKS5 密码、
    /// 全部服务器 SSH 密码/私钥/私钥口令、全部部署预设的节点密钥（VLESS uuid）、MCP 令牌。
    /// 只在本机内存里传给脱敏器，绝不进系统提示词/模型上下文/MCP 参数。
    private func knownSecrets(ai: AIStore, server: ServerProfile?) -> [String] {
        var secrets = ai.providers.map { ai.apiKey(for: $0) }
        secrets.append(ai.socks5Password)
        secrets += ai.mcpServers.map { ai.mcpToken(for: $0) }
        secrets += ForgePresetStore.allKnownSecrets()
        // 全部已存服务器的 SSH 密码/私钥/私钥口令（不只目标机）：参数/输出里出现哪台的都不许外发
        if let data = UserDefaults.standard.data(forKey: "servers.v1"),
           let servers = try? JSONDecoder().decode([ServerProfile].self, from: data) {
            for item in servers {
                if let value = KeychainStore.password(for: item.id) { secrets.append(value) }
                if let value = KeychainStore.privateKey(for: item.id) { secrets.append(value) }
                if let value = KeychainStore.privateKeyPassphrase(for: item.id) { secrets.append(value) }
            }
        }
        if let server {
            if let value = KeychainStore.password(for: server.id) { secrets.append(value) }
            if let value = KeychainStore.privateKey(for: server.id) { secrets.append(value) }
            if let value = KeychainStore.privateKeyPassphrase(for: server.id) { secrets.append(value) }
        }
        return secrets.filter { !$0.isEmpty }
    }

    private func retryInternal() {
        guard !isStreaming, !isCompacting,
              let context = lastContext, let ai = context.ai else { return }
        // 重试是新的一轮确认：普通命令重新确认，不沿用上一轮的「已确认」
        confirmedThisTurn = false
        mcpConfirmedThisTurn = false
        canRetry = false
        errorMessage = nil
        runTurn(ai: ai, server: context.server, extraSystem: context.extraSystem,
                invokesMCPSkill: context.invokesMCPSkill)
    }

    func resolveConfirm(_ approved: Bool) {
        confirmContinuation?.resume(returning: approved)
        confirmContinuation = nil
        pendingCommand = nil
    }

    private func askConfirm(tool: String, command: String, server: ServerProfile) async -> Bool {
        guard !Task.isCancelled else { return false }
        resolveConfirm(false)   // 防上一个未决确认的 continuation 泄漏
        pendingCommand = PendingCommand(toolName: tool, command: command, serverName: server.displayName,
                                        destructiveWarnings: AIDestructiveGuard.warnings(for: command))
        return await withCheckedContinuation { confirmContinuation = $0 }
    }

    /// MCP 工具确认：弹窗显示服务器 + 工具 + 脱敏后参数全文（即实际发送内容）。
    /// 破坏性自判命中时标红二次确认；服务器自报只读不作免确认依据。
    private func askConfirmMCP(resolved: AIMCPResolvedTool, redactedArgumentsJSON: String,
                               redactedCount: Int, warnings: [String]) async -> Bool {
        guard !Task.isCancelled else { return false }
        resolveConfirm(false)
        let redactionNote = redactedCount > 0
            ? L10n.cf("chat.mcp.redactedNote", redactedCount)
            : L10n.c("chat.mcp.fullParamsNote")
        pendingCommand = PendingCommand(
            toolName: resolved.exposedName,
            command: AIMCPJSONRPC.prettyArguments(redactedArgumentsJSON),
            serverName: resolved.server.name,
            destructiveWarnings: warnings,
            isMCP: true,
            heading: warnings.isEmpty ? L10n.c("chat.mcp.callTitle") : L10n.c("chat.mcp.destructiveTitle"),
            detail: L10n.cf("chat.mcp.detail", resolved.server.name, resolved.tool.name, redactionNote))
        return await withCheckedContinuation { confirmContinuation = $0 }
    }

    /// 发送一轮：流式回复 + 工具调用循环（上限 settings.maxToolRounds）。
    func send(text: String, attachments: [AIAttachment] = [], ai: AIStore, server: ServerProfile?, extraSystem: String? = nil,
              invokesMCPSkill: Bool = false,
              replacingFrom messageID: UUID? = nil,
              retainedAttachments: [AIAttachment] = []) {
        // 与生成/压缩互斥：进行中不追加消息、不起第二轮（UI 本就禁用，
        // 这里是引擎层硬边界，斜杠技能等入口同样受约束）
        guard !isStreaming, !isCompacting else {
            errorMessage = L10n.c("chat.generatingSwitchNote")
            return
        }
        guard let provider = ai.activeProvider, !provider.selectedModel.isEmpty else {
            errorMessage = L10n.c("chat.noModel")
            return
        }
        var removedPaths: Set<String> = []
        if let messageID,
           let index = conversation.messages.firstIndex(where: { $0.id == messageID }) {
            removedPaths = AIAttachmentFileStore.storedPaths(
                in: Array(conversation.messages[index...])
                    .flatMap(\.attachments))
            conversation.messages.removeSubrange(index...)
        }
        conversation.messages.append(AIMessage(role: .user, content: text, attachments: attachments))
        conversation.serverID = server?.id
        // 服务器名快照：历史分组用；服务器删掉后靠它认出是哪台
        conversation.serverName = server?.displayName
        // 工具模式成功才锁：技能调用轮 fetch 拿到可用工具后才在
        // runTurn 置位落盘；发送时不预锁，失败不锁（Plan 同样不锁）。
        ai.recordSent(text)
        ai.markOpen(conversation.id)
        ai.upsertConversation(conversation)
        // 编辑重发：被截断消息的原文件若不再被新消息/待发/其它会话
        // 引用才删（编辑回填共用路径时新消息仍引用，不误删）。
        deleteStoredFiles(candidates: removedPaths, ai: ai,
                          retainedAttachments: retainedAttachments + attachments)
        retryGeneration += 1
        appWasBackgroundedThisTurn = false
        autoRetriedThisTurn = false
        pendingAutoRetry = false
        executedToolCountThisTurn = 0
        confirmedThisTurn = false
        mcpConfirmedThisTurn = false
        lastUsageMissing = false
        runTurn(ai: ai, server: server, extraSystem: extraSystem,
                invokesMCPSkill: invokesMCPSkill)
    }

    /// 跑一轮模型请求 + 工具循环。重试也走这里：不追加用户消息，
    /// 历史（含已执行的工具结果）原样发给模型续接，不重跑命令。
    private func runTurn(ai: AIStore, server: ServerProfile?, extraSystem: String?,
                         invokesMCPSkill: Bool = false) {
        guard let provider = ai.activeProvider, !provider.selectedModel.isEmpty else {
            errorMessage = L10n.c("chat.noModel")
            canRetry = false
            return
        }
        lastContext = TurnContext(ai: ai, server: server, extraSystem: extraSystem,
                                  invokesMCPSkill: invokesMCPSkill)
        generation += 1
        let gen = generation
        let maxRounds = ai.settings.effectiveMaxToolRounds
        isStreaming = true
        isCompacting = false
        errorMessage = nil
        canRetry = false
        lastUsageMissing = false
        // 流式回复/工具执行期间申请后台时间，切后台不立刻断流
        backgroundKeeper.begin(name: "AIChatTurn")

        streamTask = Task {
            defer {
                // 只有本代任务收尾才清状态：stop 后新一轮已开始时，
                // 旧任务 defer 不能把新一轮的 isStreaming 清掉
                if gen == generation {
                    isStreaming = false
                    backgroundKeeper.end()
                }
                if gen == generation, pendingAutoRetry,
                   UIApplication.shared.applicationState == .active {
                    pendingAutoRetry = false
                    let generation = retryGeneration
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard !self.isStreaming,
                              self.retryGeneration == generation else { return }
                        self.retryInternal()
                    }
                }
            }
            let client = AIClient(provider: provider, apiKey: ai.apiKey(for: provider),
                                  settings: ai.settings, socks5Password: ai.socks5Password)
            // 正常聊天模式不拉 MCP：只有显式调用需 MCP 的技能、或
            // 本会话已锁定工具模式时才 fetch；Plan 模式不拉、不发送。
            // 拉不到的服务器明说并跳过，警告只在工具模式轮次出现。
            var mcpResolved: [AIMCPResolvedTool] = []
            if AIMCPLogic.shouldLoadMCP(
                planMode: planMode,
                toolModeEnabled: conversation.mcpToolModeEnabled,
                skillRequiresMCP: invokesMCPSkill,
                hasEnabledServers: !ai.enabledMCPServers.isEmpty) {
                let fetched = await ai.fetchMCPTools()
                guard isCurrentGeneration(gen) else { return }
                mcpResolved = fetched.resolved
                // 成功才锁：技能调用轮至少拿到一个可用工具才锁定
                // 本会话工具模式并落盘；全失败/无工具不锁，下次
                // 再调用技能重试。已锁定会话失败保持锁定不解锁。
                let nextMode = AIMCPLogic.nextToolMode(
                    current: conversation.mcpToolModeEnabled,
                    skillInvoked: invokesMCPSkill,
                    fetchSucceededWithTools: !mcpResolved.isEmpty)
                if nextMode != conversation.mcpToolModeEnabled {
                    conversation.mcpToolModeEnabled = nextMode
                    upsertIfCurrent(ai: ai, generation: gen)
                }
                if !fetched.failures.isEmpty {
                    conversation.messages.append(AIMessage(
                        role: .assistant,
                        content: L10n.cf("chat.mcp.fetchFailed",
                                          fetched.failures.joined(separator: "\n")),
                        isLocalOnly: true))
                    upsertIfCurrent(ai: ai, generation: gen)
                }
            }
            if !isCurrentGeneration(gen) { return }
            let mcpForTurn = AIMCPLogic.toolsForTurn(planMode: planMode, resolved: mcpResolved)
            let system = buildSystemPrompt(
                ai: ai, server: server, extra: extraSystem,
                mcpServerNames: Array(Set(mcpForTurn.map(\.server.name))).sorted(),
                invokesMCPSkill: invokesMCPSkill)
            var rounds = 0
            while rounds < maxRounds {
                guard isCurrentGeneration(gen) else { return }
                rounds += 1
                var assistantText = ""
                var reasoningText = ""
                var toolCalls: [AIToolCall] = []
                let assistantIndex = conversation.messages.count
                // 流式节流：逐字 delta 合并到约 30fps 再发布，避免整表逐字重绘
                var lastFlush = ContinuousClock.now - .seconds(1)
                @MainActor func flushStreaming(force: Bool = false) {
                    guard gen == generation else { return }
                    let now = ContinuousClock.now
                    guard force || now - lastFlush >= .milliseconds(33) else { return }
                    lastFlush = now
                    if conversation.messages.indices.contains(assistantIndex) {
                        if conversation.messages[assistantIndex].content != assistantText {
                            conversation.messages[assistantIndex].content = assistantText
                        }
                        if !reasoningText.isEmpty, conversation.messages[assistantIndex].reasoning != reasoningText {
                            conversation.messages[assistantIndex].reasoning = reasoningText
                        }
                    }
                }
                conversation.messages.append(AIMessage(role: .assistant, content: ""))
                var sawUsageThisRound = false
                do {
                    let toolsEnabled = AIPlanGuard.toolsEnabled(planMode: planMode, hasServer: server != nil)
                    let secrets = knownSecrets(ai: ai, server: server)
                    // 本地命令消息不进模型历史；其余全角色（含用户消息与附件文本）
                    // 发出前脱敏，已知凭据精确打码
                    let historyForModel = conversation.messages.dropLast()
                        // 本地提示不进历史；正文为空的助手消息（只有思考/占位）
                        // 也不发回模型，免得空 content 被接口拒或占上下文
                        .filter { !$0.isLocalOnly && !($0.role == .assistant && !$0.hasVisibleContent) }
                        .map { message -> AIMessage in
                            var copy = message
                            copy.content = AISecretRedactor.redacted(message.content,
                                                                     knownSecrets: secrets)
                            copy.attachments = message.attachments.map { att in
                                var a = att
                                if let text = a.textContent {
                                    a.textContent = AISecretRedactor.redacted(text, knownSecrets: secrets)
                                }
                                if let note = a.note {
                                    a.note = AISecretRedactor.redacted(note, knownSecrets: secrets)
                                }
                                return a
                            }
                            return copy
                        }
                    for try await event in client.streamChat(system: system,
                                                             history: historyForModel,
                                                             toolsEnabled: toolsEnabled,
                                                             browserEnabled: ai.settings.browserSkillEnabled && !planMode,
                                                             memoryEnabled: conversation.memoryEnabled && !planMode,
                                                             skillCreatorEnabled: !planMode && ai.enabledSkills.contains { $0.name == AISkill.skillCreator.name },
                                                             mcpTools: mcpForTurn) {
                        switch event {
                        case .textDelta(let delta):
                            assistantText += delta
                            flushStreaming()
                        case .reasoningDelta(let delta):
                            reasoningText += delta
                            flushStreaming()
                        case .toolCalls(let calls):
                            toolCalls = calls
                        case .usage(let usage):
                            sawUsageThisRound = true
                            if gen == generation {
                                conversation.usage.add(usage)
                                ai.recordUsage(provider: provider, usage: usage)
                                conversation.contextTokens = usage.inputTokens
                            }
                        case .finished:
                            flushStreaming(force: true)
                        }
                    }
                    flushStreaming(force: true)
                } catch {
                    // stop/删除/恢复后旧代任务的失败收尾整体跳过：
                    // assistantIndex 可能已是新一轮的消息，不能误删/落盘
                    guard gen == generation else { return }
                    // 失败的这一截回复丢弃，重试时模型重新生成，避免重复/半截
                    if conversation.messages.indices.contains(assistantIndex) {
                        conversation.messages.remove(at: assistantIndex)
                    }
                    upsertIfCurrent(ai: ai, generation: gen)
                    let isCancellation = error is CancellationError
                        || (error as? URLError)?.code == .cancelled
                    let errorCode = (error as? URLError)?.code.rawValue
                    let decision = AIRetryPolicy.decide(
                        errorCode: errorCode,
                        isCancellation: isCancellation,
                        alreadyAutoRetried: autoRetriedThisTurn,
                        appWasBackgrounded: appWasBackgroundedThisTurn,
                        executedToolCount: executedToolCountThisTurn)
                    switch decision {
                    case .none:
                        break
                    case .autoRetryModelOnly:
                        autoRetriedThisTurn = true
                        if UIApplication.shared.applicationState == .active {
                            errorMessage = L10n.c("chat.retry.autoBackground")
                            let generation = retryGeneration
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_000_000_000)
                                guard !self.isStreaming,
                                      self.retryGeneration == generation else { return }
                                self.retryInternal()
                            }
                        } else {
                            // 还在后台：等回前台再自动重试，不在后台空耗
                            pendingAutoRetry = true
                            errorMessage = L10n.c("chat.retry.background")
                            canRetry = true
                        }
                    case .manualRetry:
                        errorMessage = AIRetryPolicy.friendlyMessage(
                            errorCode: errorCode,
                            original: error.localizedDescription,
                            appWasBackgrounded: appWasBackgroundedThisTurn)
                        canRetry = true
                    }
                    return
                }
                guard isCurrentGeneration(gen) else { return }
                lastUsageMissing = !sawUsageThisRound
                // 空正文不留占位气泡：工具轮次模型常只回工具调用（正文为空
                // 或纯空白），旧逻辑只在正文/思考/工具全空时才删，占位就
                // 残留成只有复制按钮的空卡并落盘。只有思考时保留思考卡，
                // 正文清空、渲染层不画空正文卡。
                let bodyEmpty = assistantText
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let reasoningEmpty = reasoningText
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if bodyEmpty, reasoningEmpty {
                    if conversation.messages.indices.contains(assistantIndex) {
                        conversation.messages.remove(at: assistantIndex)
                    }
                } else if conversation.messages.indices.contains(assistantIndex) {
                    if bodyEmpty {
                        conversation.messages[assistantIndex].content = ""
                    }
                    conversation.messages[assistantIndex].reasoning =
                        reasoningEmpty ? nil : reasoningText
                }
                upsertIfCurrent(ai: ai, generation: gen)

                guard !toolCalls.isEmpty, !planMode,
                      server != nil || ai.settings.browserSkillEnabled
                        || conversation.memoryEnabled
                        || !mcpForTurn.isEmpty
                        || ai.enabledSkills.contains(where: { $0.name == AISkill.skillCreator.name })
                else { return }
                for call in toolCalls {
                    guard isCurrentGeneration(gen) else { return }
                    let started = Date()
                    let result = await runTool(call, ai: ai, server: server, mcpTools: mcpForTurn)
                    guard isCurrentGeneration(gen) else { return }
                    executedToolCountThisTurn += 1
                    let mcpResolvedTool = mcpForTurn.first { $0.exposedName == call.name }
                    let command = mcpResolvedTool != nil
                        ? AIMCPJSONRPC.prettyArguments(
                            AISecretRedactor.redactJSONArguments(
                                call.argumentsJSON,
                                knownSecrets: knownSecrets(ai: ai, server: server)).json)
                        : (call.name == "browser_open" ? call.url
                           : (call.name == "save_memory" ? call.argument("content")
                              : (call.name == "create_skill"
                                 ? "\(call.argument("name"))：\(call.argument("description"))"
                                 : call.command)))
                    conversation.messages.append(AIMessage(
                        role: .tool, content: result, toolName: call.name,
                        toolCommand: command.isEmpty ? nil : AISecretRedactor.redacted(command, knownSecrets: knownSecrets(ai: ai, server: server)),
                        toolDurationSeconds: Date().timeIntervalSince(started),
                        toolSucceeded: !AIToolCardLogic.isFailureResult(result),
                        toolSource: mcpResolvedTool?.sourceLabel))
                    upsertIfCurrent(ai: ai, generation: gen)
                }
                if rounds >= maxRounds {
                    conversation.messages.append(AIMessage(
                        role: .assistant,
                        content: L10n.cf("chat.toolLimit", maxRounds)))
                    upsertIfCurrent(ai: ai, generation: gen)
                    return
                }
            }
        }
    }

    private func buildSystemPrompt(ai: AIStore, server: ServerProfile?, extra: String?,
                                   mcpServerNames: [String] = [],
                                   invokesMCPSkill: Bool = false) -> String {
        AISystemPromptBuilder.build(
            userPrompt: ai.settings.systemPrompt,
            replyLanguage: ai.settings.replyLanguage,
            planMode: planMode,
            browserEnabled: ai.settings.browserSkillEnabled,
            serverName: server?.displayName,
            skills: ai.enabledSkills,
            contextFiles: ai.contextFiles,
            memories: ai.memories,
            memoryEnabled: conversation.memoryEnabled,
            mcpServerNames: mcpServerNames,
            // 技能调用轮 fetch 失败未锁定也要走「工具不可用」文案，
            // 不能误导模型说用户还没调用技能。
            mcpToolModeEnabled: conversation.mcpToolModeEnabled || invokesMCPSkill,
            extra: extra)
    }

    /// 工具结果回喂模型前统一脱敏；存进历史/UI 展示的也是脱敏版。
    private func runTool(_ call: AIToolCall, ai: AIStore, server: ServerProfile?,
                         mcpTools: [AIMCPResolvedTool] = []) async -> String {
        let raw = await runToolRaw(call, ai: ai, server: server, mcpTools: mcpTools)
        let secrets = knownSecrets(ai: ai, server: server)
        let result = AISecretRedactor.redact(raw, knownSecrets: secrets)
        // 先脱敏后截断并标注，免得凭据被切一半漏残片、也免得模型以为输出就这么多
        var text = AISecretRedactor.redactedTruncated(result.text, limit: 12_000)
        if result.count > 0 {
            text += "\n" + L10n.cf("chat.tool.redactedNote", result.count)
        }
        return text
    }

    private func runToolRaw(_ call: AIToolCall, ai: AIStore, server: ServerProfile?,
                            mcpTools: [AIMCPResolvedTool] = []) async -> String {
        // 已停止：不执行工具、不弹确认（结果会被上层代次守卫丢弃）
        guard !Task.isCancelled else { return AIPlanGuard.blockedMessage }
        // Plan 模式硬边界：即使模型硬发工具调用也直接拒绝，绝不执行（MCP 同样）
        guard !planMode else { return AIPlanGuard.blockedMessage }
        // MCP 工具：按暴露名映射回服务器+原始工具；不在本轮清单里的 mcp_ 名不执行
        if let resolved = mcpTools.first(where: { $0.exposedName == call.name }) {
            return await runMCPTool(call, resolved: resolved, ai: ai, server: server)
        }
        // 未知工具名直接拒绝（模型编的工具不许落到服务器命令分支）
        let knownTools: Set<String> = ["inspect_server", "execute_script",
                                       "browser_open", "save_memory", "create_skill"]
        guard knownTools.contains(call.name) else {
            return L10n.cf("chat.tool.unknown", call.name)
        }
        if call.name == "create_skill" {
            guard ai.enabledSkills.contains(where: { $0.name == AISkill.skillCreator.name }) else {
                return L10n.c("chat.tool.skillCreatorOff")
            }
            return ai.createSkillFromTool(
                name: call.argument("name"),
                description: call.argument("description"),
                instructions: call.argument("instructions"),
                knownSecrets: knownSecrets(ai: ai, server: server))
        }
        if call.name == "save_memory" {
            guard conversation.memoryEnabled else {
                return L10n.c("chat.tool.memoryOff")
            }
            return ai.addMemory(call.argument("content"),
                                knownSecrets: knownSecrets(ai: ai, server: server))
                ? L10n.c("chat.tool.memorySaved")
                : L10n.c("chat.tool.memoryEmpty")
        }
        if call.name == "browser_open" {
            guard ai.settings.browserSkillEnabled else { return L10n.c("chat.tool.browserOff") }
            return await AIBrowserTool.fetchText(urlString: call.url)
        }
        guard let server else { return L10n.c("chat.tool.noServer") }
        let command = call.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return L10n.c("chat.tool.noCommand") }
        if let reason = DangerCommandGuard.blockReason(for: command) {
            return L10n.cf("chat.tool.dangerBlocked", reason, command)
        }
        if call.name == "inspect_server", !DangerCommandGuard.isReadOnly(command) {
            return L10n.cf("chat.tool.inspectReadOnly", command)
        }
        let decision = AIConfirmPolicy.decide(
            mode: ai.settings.confirmMode,
            // inspect 免确认仅限非敏感路径；读私钥/节点存档等走普通确认
            isReadOnly: call.name == "inspect_server"
                && !DangerCommandGuard.touchesSensitivePath(command),
            isDestructive: AIDestructiveGuard.isDestructive(command),
            alreadyConfirmedThisTurn: confirmedThisTurn)
        if decision != .execute {
            let approved = await askConfirm(tool: call.name, command: command, server: server)
            guard approved else { return L10n.cf("chat.tool.userRejected", command) }
            if decision == .confirm { confirmedThisTurn = true }
        }
        guard !Task.isCancelled else { return AIPlanGuard.blockedMessage }
        return await executeSSH(command: command, server: server,
                                timeout: ai.settings.effectiveCommandTimeoutSeconds)
    }

    /// MCP 工具执行安全边界：
    /// - Plan 模式零调用（连只读也不调，执行层硬拒绝）；
    /// - 执行前复核工具清单指纹/pending/地址，中途变脸拒绝；
    /// - 参数发出前过同一层脱敏（SSH 密码/私钥/口令/节点配置永不进参数），只发脱敏版；
    /// - 破坏性自判（工具名+参数），不信服务器自报 readOnly；命中标红二次确认；
    /// - 输出回模型前由 runTool 统一脱敏。
    private func runMCPTool(_ call: AIToolCall, resolved: AIMCPResolvedTool,
                            ai: AIStore, server: ServerProfile?) async -> String {
        guard !Task.isCancelled else { return AIPlanGuard.blockedMessage }
        guard !planMode else { return AIPlanGuard.blockedMessage }
        guard let current = ai.mcpServers.first(where: { $0.id == resolved.server.id }),
              current.isEnabled else {
            return L10n.cf("chat.mcp.disabled", resolved.server.name, resolved.tool.name)
        }
        guard current.pendingToolFingerprint == nil,
              current.toolFingerprint == resolved.toolListFingerprint,
              current.url == resolved.server.url else {
            return L10n.cf("chat.mcp.changed", resolved.server.name)
        }
        let secrets = knownSecrets(ai: ai, server: server)
        let redacted = AISecretRedactor.redactJSONArguments(
            call.argumentsJSON, knownSecrets: secrets)
        let warnings = AIMCPDestructiveLogic.warnings(
            toolName: resolved.tool.name, argumentsJSON: call.argumentsJSON)
        let decision = AIConfirmPolicy.decide(
            mode: ai.settings.confirmMode,
            isReadOnly: false,
            isDestructive: !warnings.isEmpty,
            alreadyConfirmedThisTurn: mcpConfirmedThisTurn)
        if decision != .execute {
            let approved = await askConfirmMCP(
                resolved: resolved, redactedArgumentsJSON: redacted.json,
                redactedCount: redacted.count, warnings: warnings)
            guard approved else {
                return L10n.cf("chat.mcp.userRejected", resolved.sourceLabel)
            }
            if decision == .confirm { mcpConfirmedThisTurn = true }
        }
        guard !Task.isCancelled else { return AIPlanGuard.blockedMessage }
        let client = AIMCPClient(server: current, token: ai.mcpToken(for: current),
                                 timeoutSeconds: ai.settings.effectiveCommandTimeoutSeconds)
        do {
            return try await client.callTool(name: resolved.tool.name,
                                             argumentsJSON: redacted.json)
        } catch {
            return "[失败] " + L10n.cf("chat.mcp.callFailed", resolved.sourceLabel, error.localizedDescription)
        }
    }

    private func executeSSH(command: String, server: ServerProfile, timeout: Int) async -> String {
        await withTaskGroup(of: String?.self) { group in
            group.addTask {
                var output = ""
                // 与部署/状态探测同一认证：密码+私钥双套，优先顺序+失败回退
                for await event in SSHService.run(server: server, command: command) {
                    switch event {
                    case .log(let text): output += text
                    case .failed(let message, _, _): output += "\n[失败] \(message)"
                    case .notice, .finished: break
                    }
                    if output.count > 200_000 { break }
                }
                if output.isEmpty { return L10n.c("chat.ssh.noOutput") }
                // 这里只防内存爆；给模型的 12000 字截断在 runTool 脱敏后做并标注
                if output.count > 200_000 {
                    return String(output.prefix(200_000))
                        + "\n" + L10n.c("chat.ssh.outputTruncated")
                }
                return output
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(timeout, 1)) * 1_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? L10n.cf("chat.ssh.timeout", timeout)
        }
    }
}

// MARK: - 多会话管理（Open Chats 后台切换，流式不中断）

@MainActor
final class AIChatSessionManager: ObservableObject {
    @Published private(set) var currentID: UUID
    private var engines: [UUID: AIChatEngine] = [:]
    private var cancellable: AnyCancellable?

    init(conversation: AIConversation) {
        currentID = conversation.id
        engines[conversation.id] = AIChatEngine(conversation: conversation)
        observeCurrent()
    }

    var current: AIChatEngine {
        if let engine = engines[currentID] { return engine }
        let engine = AIChatEngine(conversation: AIConversation(id: currentID))
        engines[currentID] = engine
        return engine
    }

    func switchTo(_ conversation: AIConversation) {
        if engines[conversation.id] == nil {
            engines[conversation.id] = AIChatEngine(conversation: conversation)
        }
        currentID = conversation.id
        observeCurrent()
    }

    @discardableResult
    func newChat() -> AIConversation {
        let conversation = AIConversation()
        engines[conversation.id] = AIChatEngine(conversation: conversation)
        currentID = conversation.id
        observeCurrent()
        return conversation
    }

    /// 重命名后同步内存引擎副本：当前/后台会话改名后引擎标题即时更新，
    /// 之后引擎落盘不会拿旧标题覆盖库里的自定义标题。引擎不在内存则无操作
    /// （下次从历史打开时读到的就是新标题）。
    func applyRenamedTitle(conversationID: UUID, title: String) {
        guard let engine = engines[conversationID] else { return }
        engine.conversation.title = title
        engine.conversation.titleIsCustom = true
    }

    /// 历史里置顶/取消置顶后同步内存引擎副本，防旧副本落盘覆盖。
    func applyPinned(conversationID: UUID, pinned: Bool, pinnedAt: Date?) {
        guard let engine = engines[conversationID] else { return }
        engine.conversation.isPinned = pinned
        engine.conversation.pinnedAt = pinnedAt
    }

    /// Open Chats 徽标：生成中 / 待确认（引擎还在内存里才有，关掉的没有）
    func badge(for conversationID: UUID) -> String? {
        guard let engine = engines[conversationID] else { return nil }
        if engine.pendingCommand != nil { return L10n.c("chat.badge.pending") }
        if engine.isStreaming || engine.isCompacting { return L10n.c("chat.badge.generating") }
        return nil
    }

    /// 关闭/删除会话时处理引擎：停流、拒掉待确认、移出内存；
    /// 关的是当前会话则切到另一个打开的（没有就新建空会话，不入库）。
    func closeEngine(_ conversationID: UUID, fallback: AIConversation?) {
        if let engine = engines[conversationID] {
            engine.stop()
            engines[conversationID] = nil
        }
        if currentID == conversationID {
            if let fallback, fallback.id != conversationID {
                switchTo(fallback)
            } else {
                _ = newChat()
            }
        }
    }

    /// 备份恢复后热刷新：停掉全部旧引擎、丢弃内存会话副本，
    /// 切到恢复后的会话（无则新建空会话），不重启 App 即生效，
    /// 也防旧引擎落盘把恢复的聊天历史盖回去。
    func resetAfterRestore(to conversation: AIConversation?) {
        for engine in engines.values { engine.stop() }
        engines = [:]
        if let conversation {
            currentID = conversation.id
            engines[conversation.id] = AIChatEngine(conversation: conversation)
        } else {
            let fresh = AIConversation()
            currentID = fresh.id
            engines[fresh.id] = AIChatEngine(conversation: fresh)
        }
        observeCurrent()
    }

    private func observeCurrent() {
        cancellable = engines[currentID]?.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }
}

// MARK: - 聊天页

/// 滚动跟随状态盒（引用型）：延后滚底任务执行前读实时值，
/// 用户刚上滑查看历史时待执行的滚底不会按旧状态强拉；
/// 且状态变化不触发整页重绘。
final class AIChatScrollFollowState {
    var followBottom = true
    var userScrolling = false
    var userPhase: AIScrollBottomLogic.UserPhase = .idle
    /// 最近一次距底距离（滚动几何回调写入，不触发重绘），
    /// 停稳判定与落点校验读实时值
    var lastDistanceFromBottom: Double = 0
    var coalescer = AIScrollCoalescer()
    var landingRetryTask: Task<Void, Never>?
    /// 定时钉底任务：生成中每 100ms 独立节拍把镜头钉到底部，
    /// 不依赖 token 触发/锚底/距底读数。生成结束/切会话/视图
    /// 消失即停。
    var pinTask: Task<Void, Never>?
    /// 钉底代次：stop/start 递增，旧任务醒来凭代次作废，
    /// 不误清新任务引用（停钉后立刻新一轮生成时）。
    var pinGeneration = 0
    /// 上次钉底时的内容签名：签名变化一律再钉，不信距底低报。
    var lastPinnedSignature: Int?
    /// 本轮用户滚动是否实际位移过（拖动/惯性）：纯 tracking 按住
    /// 未移动不算，停稳时不做跟随判定；拖动后按住再松手仍判定。
    var userDisplacedSinceSettle = false
    /// 停稳判定已排队待下一 runloop 执行：期间手动滚底与锚底都
    /// 先让路，避免判定关跟随前先被补滚强拉回底部。
    var settlePending = false
    /// 停稳落点距底超阈值的闩锁：用户主动上滑停在远处后，
    /// 钉底/手动滚底都不拉回，直到滑回底部恢复跟随才清。
    /// 只由用户滚动停稳判定置位，生成中长高不置位。
    var settledAway = false
    /// 内容是否一屏放得下（状态盒镜像）：钉底闭包读实时值，
    /// 不读捕获的 View 副本 @State。
    var contentFits = true
    /// 当前钉底任务所属会话：切会话旧任务未退时新启动不被吞。
    var pinSessionID: UUID?
    /// 距上次真滚的拍数：周期强制执行防收敛盲区。
    var ticksSincePinExecute = 0
    /// 代次标记：reset/用户重新滚动时递增，旧排队闭包（合并滚底/
    /// 停稳判定/落点校验）凭代次作废，不污染新会话。
    var generation = 0
}

/// 胶囊行自然尺寸 / 可用宽度上报（单行等比缩放用）
private struct CapsuleRowSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

private struct CapsuleRowWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct AIChatView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    /// 全 App 固定小字体，布局只随语言文案自适应。输入栏下方
    /// 胶囊行始终单行，放不下时整行等比缩小，见 inputCapsuleRow。
    @EnvironmentObject private var ai: AIStore
    @EnvironmentObject private var serverStore: ServerStore
    @StateObject private var sessions: AIChatSessionManager
    @StateObject private var voice = AIVoiceInputController()
    @State private var swipeHomeOffset: CGFloat = 0
    @State private var input: String = ""
    @State private var editingMessageID: UUID?
    @State private var pendingEditMessage: AIMessage?
    @State private var pendingRetryMessageID: UUID?
    @State private var expandedProcessGroups: Set<UUID> = []
    @State private var attachments: [AIAttachment] = []
    @State private var showHistory = false
    @State private var renameTarget: AIConversation?
    @State private var renameDraft = ""
    @State private var showSentMessages = false
    @State private var showUsage = false
    @State private var showSkillPanel = false
    @State private var showBrowser = false
    @State private var showServerPicker = false
    @State private var showModelSettings = false
    @State private var showChatSettings = false
    @State private var showSkills = false
    @State private var showMemories = false
    @State private var filePicker = AIFilePickerPresenter()
    @State private var attachmentError: String?
    /// 附件真实内容提取中数量（抽帧/转写/解析），>0 时显示处理中并禁用发送
    @State private var attachmentProcessingCount = 0
    @State private var previewAttachment: AIAttachment?
    @State private var showPhotoPicker = false
    @State private var showVideoPicker = false
    @State private var showCamera = false
    @State private var cameraUnavailable = false
    @State private var photoItem: PhotosPickerItem?
    @State private var videoItem: PhotosPickerItem?
    @State private var selectedServerID: UUID?
    /// 自动滚动跟随状态：流式时跟到底；手动上滑后停，滑回底部/点浮钮
    /// 恢复。只由用户真实上滑改变，见 AIScrollBottomLogic.followBottom
    @State private var scrollFollow = AIChatScrollFollowState()
    /// 跟随开关的视图镜像：sizeChanges 锚底修饰符需要 @State 驱动，
    /// 只在开关真正翻转时写，避免逐帧重绘。一律经 setFollowBottom 同步。
    @State private var followBottomEnabled = true
    /// settledAway 闩锁的视图镜像：状态盒属性变化不触发重绘，
    /// 锚底修饰符读镜像保证条件新鲜，不靠陈旧值继续锚底。
    /// 一律经 setSettledAway 同步。
    @State private var settledAwayEnabled = false
    /// 系统级底部锚定绑定：生成中跟随开时绑定底部哨兵 id +
    /// anchor .bottom，内容长高（含突发大块）由系统维持贴底。
    /// 用户手动上滑时系统把绑定更新到可见消息，借此判定停
    /// 跟随并解绑；滑回/浮钮/新消息重绑。
    @State private var scrolledID: UUID?
    private static let bottomSentinelID =
        UUID(uuidString: "B0770B07-7B07-7B07-7B07-B0770B0770B0")!
    /// 用户实际位移滚动中（拖动/惯性/停稳判定待执行）的视图镜像：
    /// 锚底修饰符读它决定是否让路。tracking 按住未移动不在内，
    /// 按住阅读/长按菜单时锚定保持。只在翻转时写。
    @State private var userScrollDisplacing = false
    /// 是否在底部（只由滚动位置决定，带滞回防闪烁）
    @State private var isNearBottom = true
    /// 内容一屏放得下（空会话欢迎区/少量提示）：禁滚顶锚定，
    /// 划上去不回落中间；内容长高后自动恢复滚动与贴底跟随。
    @State private var scrollContentFits = true
    /// 用户滚动活跃（含停滚后约 1 秒淡出窗口）：回到底部浮钮只在此期间
    /// 且不在底部、未生成时出现；思考运行中和屏幕静止时隐藏
    @State private var isScrollActive = false
    @State private var scrollIdleTask: Task<Void, Never>?
    /// 会话切换/清屏时递增，强制重建 ScrollView 丢弃上一会话的
    /// 滚动偏移（同一 ScrollView 复用会把历史会话的 offset 带进
    /// 新聊天，欢迎区空白或被顶到标题栏下半截）。
    @State private var scrollResetToken = 0
    /// 输入栏胶囊行未缩放时的自然尺寸（单行等比缩放用）
    @State private var capsuleRowNaturalSize: CGSize = .zero
    @State private var capsuleRowAvailableWidth: CGFloat = 0

    private var engine: AIChatEngine { sessions.current }

    /// 部署页「问 AI」推入时为 true：仍在服务器标签内，须通知
    /// 根视图缩起标签栏并给输入栏留长条高度，否则完整标签栏
    /// 盖住输入栏胶囊。AI 标签内实例为 false（切页逻辑已处理）。
    var collapsesTabBar = false
    /// 缩起长条高度（与 RootTabView collapsedBarHeight 同口径）
    private let collapsedBarHeight: CGFloat = 22

    init(conversation: AIConversation = AIConversation(), preselectedServer: ServerProfile? = nil,
         collapsesTabBar: Bool = false) {
        self.collapsesTabBar = collapsesTabBar
        _sessions = StateObject(wrappedValue: AIChatSessionManager(conversation: conversation))
        _selectedServerID = State(initialValue: preselectedServer?.id ?? conversation.serverID)
    }

    private var selectedServer: ServerProfile? {
        serverStore.servers.first { $0.id == selectedServerID }
    }

    /// 流式内容变化签名：正文/思考/工具命令增长都触发跟随滚动
    private var streamSignature: Int {
        let last = engine.conversation.messages.last
        return (last?.content.count ?? 0) + (last?.reasoning?.count ?? 0)
            + (last?.toolCommand?.count ?? 0)
            + engine.conversation.messages.count * 1_000_000
    }

    /// 切新聊天/回首页/清屏/切历史会话时重置滚动与贴底状态，
    /// 并重建 ScrollView 清掉残留偏移；历史会话重建后由
    /// onAppear/defaultScrollAnchor 定位到底部，空会话定位顶部。
    private func resetScrollState() {
        stopPinTimer()
        scrollFollow.generation += 1
        scrollFollow.landingRetryTask?.cancel()
        scrollFollow.landingRetryTask = nil
        scrollFollow.coalescer.reset()
        scrollFollow.userPhase = .idle
        scrollFollow.userDisplacedSinceSettle = false
        scrollFollow.settlePending = false
        setSettledAway(false)
        scrollFollow.lastDistanceFromBottom = 0
        scrolledID = nil
        setFollowBottom(true)
        if userScrollDisplacing { userScrollDisplacing = false }
        scrollFollow.userScrolling = false
        // 切入正在生成会话补绑底部哨兵：reset 只置 nil 时
        // 常驻视图不重现、生成标志无变化、token 不改消息数，
        // 无人 bind 只剩 sizeChanges 单通道。
        if AIScrollBottomLogic.shouldBindAfterReset(
            isGenerating: engine.isStreaming || engine.isCompacting,
            followBottom: scrollFollow.followBottom,
            settledAway: scrollFollow.settledAway,
            userScrolling: scrollFollow.userScrolling) {
            bindBottomAnchor()
        }
        scrollIdleTask?.cancel()
        isScrollActive = false
        isNearBottom = true
        scrollContentFits = engine.conversation.messages.isEmpty
        scrollFollow.contentFits = scrollContentFits
        scrollResetToken += 1
    }

    /// 同步跟随开关到状态盒与视图镜像（锚底修饰符读镜像），
    /// 只在真正翻转时写 @State。
    /// 通用跟随开关同步：不清 settledAway 闩锁。闩锁只在滑回
    /// 距底 30 内、点回到底部浮钮、发新消息三处显式清
    /// （见 resumeFollowBottom 与几何回调），否则停稳刚置闩锁
    /// 紧接 setFollowBottom 就会把闩锁清掉、下一拍拉回。
    private func setFollowBottom(_ value: Bool) {
        if scrollFollow.followBottom != value {
            scrollFollow.followBottom = value
        }
        if followBottomEnabled != value {
            followBottomEnabled = value
        }
        // 跟随关即解绑系统锚定，否则绑定仍指底部哨兵，内容
        // 长高时系统仍会把镜头拉回底部、与手动上滑打架。
        if !value, scrolledID == Self.bottomSentinelID {
            scrolledID = nil
        }
    }

    /// 同步 settledAway 闩锁到状态盒与视图镜像；置位立即
    /// 解绑系统锚定，不等修饰符条件刷新。
    private func setSettledAway(_ value: Bool) {
        if scrollFollow.settledAway != value {
            scrollFollow.settledAway = value
        }
        if settledAwayEnabled != value {
            settledAwayEnabled = value
        }
        if value, scrolledID == Self.bottomSentinelID {
            scrolledID = nil
        }
    }

    /// 重绑系统底部锚定（滑回底部/浮钮/新消息/生成开始/
    /// 进会话定位时调用）；跟随关、闩锁、或用户手动滚动中
    /// 不绑，重绑不抢手动滚动位置，停稳后再绑。
    private func bindBottomAnchor() {
        guard AIScrollBottomLogic.shouldBindBottomAnchor(
            followBottom: scrollFollow.followBottom,
            settledAway: scrollFollow.settledAway,
            userScrolling: scrollFollow.userScrolling,
            userDisplacing: userScrollDisplacing)
        else { return }
        if scrolledID != Self.bottomSentinelID {
            scrolledID = Self.bottomSentinelID
        }
    }

    /// 显式恢复跟随并清 settledAway 闩锁：只用于点回到底部
    /// 浮钮与发新消息（submit/快捷提问/重试）。滑回底部清闩锁
    /// 走几何回调的 shouldClearSettledAwayOnScroll。
    private func resumeFollowBottom() {
        setSettledAway(false)
        setFollowBottom(true)
        bindBottomAnchor()
    }

    /// 生成中连续锁底的主路径是系统 sizeChanges 锚底（见 ScrollView
    /// 修饰符），这里是补充通道：内容长高/签名变化后下一 runloop
    /// 无动画滚底，镜头随输出走。请求经合并器做 runloop 合并+尾随
    /// （不是时间节流），不被高频 token 取消饿死；执行时先查最新
    /// 距底，已贴底就跳过，不与锚底双通道逐 token 抢目标抖动，
    /// 镜头确实落后才补滚。force 用于离散事件（新消息/生成开始
    /// 结束/报错），距底读数未更新时也不误跳过。执行前复查跟随
    /// 状态，用户已上滑查看历史时不强拉。滚底不带动画，动画
    /// 追赶会被输出甩开。
    private func scrollToBottomImmediate(_ proxy: ScrollViewProxy,
                                         force: Bool = false) {
        guard !scrollContentFits else { return }
        guard !scrollFollow.settlePending,
              !scrollFollow.userDisplacedSinceSettle,
              !scrollFollow.settledAway else { return }
        // 生成中单通道：钉底运行期间签名/高度滚底让路，不三通道叠加
        guard !AIScrollBottomLogic.shouldYieldToPin(
            isGenerating: engine.isStreaming || engine.isCompacting,
            pinRunning: scrollFollow.pinTask != nil,
            force: force) else { return }
        guard AIScrollBottomLogic.shouldAutoScroll(
            followBottom: scrollFollow.followBottom,
            userScrolling: scrollFollow.userScrolling) else { return }
        guard scrollFollow.coalescer.request(force: force) else { return }
        let generation = scrollFollow.generation
        DispatchQueue.main.async { [self] in
            let trailing = scrollFollow.coalescer.consume()
            // reset 后旧排队闭包作废，不滚新会话
            guard generation == scrollFollow.generation else { return }
            if !scrollFollow.settlePending,
               AIScrollBottomLogic.shouldManualScrollToBottom(
                   followBottom: scrollFollow.followBottom,
                   userScrolling: scrollFollow.userScrolling,
                   distanceFromBottom: scrollFollow.lastDistanceFromBottom,
                   force: force) {
                proxy.scrollTo(Self.bottomSentinelID, anchor: .bottom)
            }
            if trailing.needsTrailing {
                scrollToBottomImmediate(proxy, force: trailing.force)
            }
        }
    }

    /// 定时钉底（主跟随通道）：生成中每 100ms 一拍，无动画滚到
    /// 底部锚点。真机证明 sizeChanges 锚底+签名触发手动滚底仍
    /// 跟不上——两者都依赖距底读数与 LazyVStack 估算高度，落点
    /// 偏短后没有持续纠正。定时节拍独立于 token 到达，不被
    /// 高频 delta 重置/取消；每拍复查跟随意图，手动上滑关
    /// 跟随或手指滚动中立即停钉，滑回底部恢复后自动续钉。
    /// 程序滚动只触发 animating/idle 阶段，不关跟随。锚底保留
    /// 为辅助（同目标无动画，不打架），钉底负责强保证。
    private func startPinTimer(_ proxy: ScrollViewProxy) {
        // 旧任务一律取消替换（代次递增作废旧任务）：同会话旧
        // 任务可能正因生成结束退出但引用未清，此时跳过会把新
        // 一轮启动吞掉、全程无钉；重复启动只是换新任务，无害。
        scrollFollow.pinTask?.cancel()
        let state = scrollFollow
        let generation = state.generation
        state.pinGeneration += 1
        let pinGeneration = state.pinGeneration
        let sessionID = sessions.currentID
        state.pinSessionID = sessionID
        state.ticksSincePinExecute = 0
        state.pinTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(
                    nanoseconds: AIScrollBottomLogic.pinIntervalMs * 1_000_000)
                guard !Task.isCancelled,
                      generation == state.generation,
                      pinGeneration == state.pinGeneration,
                      sessionID == sessions.currentID else { break }
                let generating = engine.isStreaming || engine.isCompacting
                guard generating else { break }
                // userScrolling 卡真自愈：阶段已 idle 却仍标志滚动中
                if AIScrollBottomLogic.shouldHealUserScrolling(
                    userScrolling: state.userScrolling, phase: state.userPhase),
                   !state.userDisplacedSinceSettle, !state.settlePending {
                    state.userScrolling = false
                }
                state.ticksSincePinExecute += 1
                guard AIScrollBottomLogic.shouldPinToBottom(
                    isGenerating: generating,
                    followBottom: state.followBottom,
                    userScrolling: state.userScrolling,
                    contentFits: state.contentFits,
                    settlePending: state.settlePending,
                    settleAwaiting: state.userDisplacedSinceSettle,
                    settledAway: state.settledAway) else { continue }
                let signature = streamSignature
                // 系统锚定为主通道：定时器在镜头真落后超 90
                // 时兜底补滚；落后 8-90 且有新输出（签名变化）
                // 也补滚，不留盲区；已贴底不抢目标。未执行时
                // 不更新签名记录，签名变化需求保留到真补滚。
                guard AIScrollBottomLogic.shouldExecutePinFallback(
                    distanceFromBottom: state.lastDistanceFromBottom,
                    signatureChanged: signature
                        != state.lastPinnedSignature)
                else { continue }
                proxy.scrollTo(Self.bottomSentinelID, anchor: .bottom)
                state.lastPinnedSignature = signature
                state.ticksSincePinExecute = 0
            }
            if pinGeneration == state.pinGeneration {
                state.pinTask = nil
                state.pinSessionID = nil
            }
        }
    }

    private func stopPinTimer() {
        scrollFollow.pinGeneration += 1
        scrollFollow.pinTask?.cancel()
        scrollFollow.pinTask = nil
        scrollFollow.pinSessionID = nil
        scrollFollow.lastPinnedSignature = nil
    }

    /// 落点校验兜底：懒加载对超长 Markdown 卡高度估算不准，
    /// scrollTo 可能落点偏短。流式结束/停稳后约 120ms、350ms
    /// 各复查一次实际距底，跟随仍开且用户未滚动、还没真落底
    /// 才再滚，确保最终贴底而不是停在半空。首查不通过（已贴底
    /// 但高度未测准/用户正滚动）不提前放弃，只要跟随仍开就
    /// 继续第二次复查；跟随被关（用户上滑看历史）才放弃。
    private func scheduleLandingRetry(_ proxy: ScrollViewProxy) {
        scrollFollow.landingRetryTask?.cancel()
        let state = scrollFollow
        let generation = state.generation
        state.landingRetryTask = Task { @MainActor in
            let delaysMs = AIScrollBottomLogic.landingCheckDelaysMs
            for (index, delayMs) in delaysMs.enumerated() {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
                guard !Task.isCancelled,
                      generation == state.generation else { return }
                let forceLanding = AIScrollBottomLogic
                    .shouldForceLanding(checkIndex: index)
                    && state.followBottom && !state.userScrolling
                    && !state.settledAway
                    && !state.userDisplacedSinceSettle
                if forceLanding || AIScrollBottomLogic.shouldRetryLanding(
                    followBottom: state.followBottom,
                    userScrolling: state.userScrolling,
                    distanceFromBottom: state.lastDistanceFromBottom) {
                    proxy.scrollTo(Self.bottomSentinelID, anchor: .bottom)
                }
                guard AIScrollBottomLogic.shouldContinueLandingChecks(
                    followBottom: state.followBottom,
                    isLastCheck: index == delaysMs.count - 1)
                else { return }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    // 懒加载：长对话只渲染可见区附近消息，滚动不全表布局
                    LazyVStack(spacing: GlassTheme.cardSpacing) {
                        if engine.conversation.messages.isEmpty {
                            emptyState.id("chat-top")
                        }
                        let processGroups = processGroupByMessageID
                        ForEach(engine.conversation.messages) { message in
                            messageRow(message, processGroups: processGroups)
                                .id(message.id)
                        }
                        if engine.isStreaming || engine.isCompacting {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text(L10n.t(engine.isCompacting ? "chat.compacting"
                                            : (engine.planMode ? "chat.planning" : "chat.thinking"),
                                            language))
                                    .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                Spacer()
                            }
                        }
                        if let error = engine.errorMessage {
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label(error, systemImage: "exclamationmark.triangle")
                                        .font(.footnote).foregroundStyle(GlassTheme.statusRed)
                                    if engine.canRetry && !engine.isStreaming {
                                        Button {
                                            resumeFollowBottom()
                                            engine.retry()
                                        } label: {
                                            Label(L10n.t("chat.retry", language),
                                                  systemImage: "arrow.clockwise")
                                                .lineLimit(2).minimumScaleFactor(0.85)
                                                .multilineTextAlignment(.leading)
                                                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                        }
                                        .buttonStyle(.glass)
                                    }
                                }
                            }
                        }
                        Color.clear.frame(height: 1)
                            .id(Self.bottomSentinelID)
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, GlassTheme.pagePadding)
                    .padding(.vertical, GlassTheme.cardSpacing)
                }
                // 左边缘右划回 AI 首页：simultaneous 不阻断纵向滚动与文本选择，
                // 只在松手时按纯逻辑判定（起点<28、横移>80、横向占优）。
                // 只挂消息滚动区，输入框里拖光标不会误触发清输入
                .id("\(sessions.currentID)-\(scrollResetToken)")
                // 初始定位与短内容对齐保持顶锚（欢迎区/进会话定位不变）；
                // 生成中内容长高时跟随开则系统锚底连续锁底，镜头随
                // 输出往下走；跟随关（手动上滑看历史）/非生成时不锚底，
                // 避免强拉或推走阅读位置。
                .defaultScrollAnchor(
                    AIScrollBottomLogic.shouldUseTopInitialAnchor(
                        contentFits: scrollContentFits)
                        ? .top : .bottom,
                    for: .initialOffset)
                // 短内容对齐顶锚：短会话/欢迎区不被推到底部
                // 留白，布局与原来一致；超一屏不设 alignment
                // 锚，避免与 sizeChanges 底锚冲突。
                .defaultScrollAnchor(
                    AIScrollBottomLogic.shouldUseTopInitialAnchor(
                        contentFits: scrollContentFits)
                        ? .top : nil,
                    for: .alignment)
                // 系统级底部锚定（主跟随机制，第三轮）：生成中跟随
                // 开时 sizeChanges 锚底 + scrollPosition 绑定底部
                // 哨兵，内容长高由系统维持贴底，突发一帧长高超
                // 一屏也不靠 scrollTo 落点。第一轮锚底失败与此
                // 不同：当时 alignment 顶锚与 sizeChanges 底锚
                // 冲突；这次 alignment 顶锚只在短内容时设，
                // 超一屏为 nil 不冲突。锚底随生成+跟随+闩锁+
                // 未真实位移开关，手动上滑解绑逃逸。
                // 定时钉底降级为兜底补滚，不抢目标。用户真实
                // 位移中锚底禁用：快速输出时上滑一次即可逃逸，
                // 不被锚定钉死。闩锁读视图镜像保证新鲜。
                .defaultScrollAnchor(
                    AIScrollBottomLogic.shouldAnchorBottom(
                        isGenerating: engine.isStreaming
                            || engine.isCompacting,
                        followBottom: followBottomEnabled,
                        settledAway: settledAwayEnabled,
                        userDisplacing: userScrollDisplacing)
                        ? .bottom : nil,
                    for: .sizeChanges)
                .scrollPosition(id: $scrolledID, anchor: .bottom)
                .onChange(of: scrolledID) { _, newID in
                    // 用户拖动/惯性把绑定带离底部哨兵 = 手动上滑
                    // 看历史，关跟随（setFollowBottom 内解绑）；
                    // 程序滚动/长高引起的绑定变化不关。
                    if AIScrollBottomLogic
                        .shouldUnfollowOnScrollPositionChange(
                            newIsBottomSentinel:
                                newID == Self.bottomSentinelID,
                            phase: scrollFollow.userPhase,
                            distanceFromBottom:
                                scrollFollow.lastDistanceFromBottom) {
                        setFollowBottom(false)
                    }
                }
                .onScrollGeometryChange(for: Bool.self) { geo in
                    geo.contentSize.height <= geo.containerSize.height + 1
                } action: { _, fits in
                    scrollFollow.contentFits = fits
                    if fits != scrollContentFits { scrollContentFits = fits }
                }
                .offset(x: swipeHomeOffset)
                .opacity(1 - min(Double(swipeHomeOffset) / 600, 0.35))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            // 跟手位移：左边缘起、横向占优才跟，带阻尼
                            guard value.startLocation.x < AISwipeHomeLogic.edgeWidth,
                                  value.translation.width > 0,
                                  value.translation.width > abs(value.translation.height)
                            else { return }
                            let w = value.translation.width
                            swipeHomeOffset = w <= 120 ? w : 120 + (w - 120) * 0.35
                        }
                        .onEnded { value in
                            if AISwipeHomeLogic.shouldGoHome(
                                startX: value.startLocation.x,
                                translationWidth: value.translation.width,
                                translationHeight: value.translation.height) {
                                // 过阈值：滑出后回首页，再无动画复位
                                withAnimation(.easeOut(duration: 0.22)) {
                                    swipeHomeOffset = 440
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
                                    goHome()
                                    swipeHomeOffset = 0
                                }
                            } else if swipeHomeOffset != 0 {
                                // 未过阈值：弹簧回弹
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                    swipeHomeOffset = 0
                                }
                            }
                        })
                .onScrollGeometryChange(for: Double.self) { geo in
                    Double(geo.contentSize.height - geo.contentOffset.y
                        - geo.containerSize.height)
                } action: { _, distance in
                    // 只在状态真正变化时写 @State：逐帧写会让整页每帧重绘
                    //（Markdown 重解析+全部 UITextView 重测），是拖影主因
                    scrollFollow.lastDistanceFromBottom = distance
                    // 滑回距底 30 内显式清闩锁恢复钉底；生成长高/
                    // 程序滚动（idle/tracking）不清，闩锁不被误清
                    if AIScrollBottomLogic.shouldClearSettledAwayOnScroll(
                        distanceFromBottom: distance,
                        phase: scrollFollow.userPhase) {
                        setSettledAway(false)
                        bindBottomAnchor()
                    }
                    let near = AIScrollBottomLogic.isNearBottom(
                        distanceFromBottom: distance, wasNearBottom: isNearBottom)
                    if near != isNearBottom { isNearBottom = near }
                    // 只认用户真实上滑：拖动中离底关跟随、滑回恢复；
                    // 惯性/流式长高/程序滚动不关跟随（见纯逻辑）
                    setFollowBottom(AIScrollBottomLogic.followBottom(
                        current: scrollFollow.followBottom,
                        distanceFromBottom: distance,
                        phase: scrollFollow.userPhase))
                    // 逃逸保证：用户真实位移距底超阈值即关跟随
                    // 解绑（惯性阶段 followBottom 保持现值不关，
                    // 快速输出时靠这里一次上滑逃出锚定）；
                    // 滑回阈值内上面 followBottom 恢复跟随。
                    if AIScrollBottomLogic.shouldEscapeFollow(
                        distanceFromBottom: distance,
                        phase: scrollFollow.userPhase,
                        userDisplaced:
                            scrollFollow.userDisplacedSinceSettle) {
                        setFollowBottom(false)
                    }
                }
                // 内容高度变化（流式长高、卡片展开/折叠、懒加载实测高度
                // 修正估算高度）后补滚底：这是签名触发滚偏短后的纠正通道，
                // 高度落定才滚，思考/工具/正文任一长高都保持贴底
                .onScrollGeometryChange(for: Double.self) { geo in
                    Double(geo.contentSize.height)
                } action: { oldHeight, newHeight in
                    // 只在生成中补滚底，且以跟随意图为准不以当前位置
                    // 为准：大块内容一次长高就把距底拉过阈值，按
                    // isNearBottom 判定会把补滚通道关掉、镜头停在半空。
                    // 非生成时不补滚：进历史会话懒加载实测高度变化
                    // 也会触发这里，补滚会把用户上滑强拉回底部。
                    if newHeight != oldHeight,
                       engine.isStreaming || engine.isCompacting,
                       AIScrollBottomLogic.shouldAutoScroll(
                           followBottom: scrollFollow.followBottom,
                           userScrolling: scrollFollow.userScrolling) {
                        scrollToBottomImmediate(proxy)
                    }
                }
                .onScrollPhaseChange { _, phase in
                    // 只认用户手势滚动，程序自动跟随滚动（animating）不算。
                    // 跟随关闭只认拖动中离底或停稳后距底超 30，惯性阶段
                    // 不关、tracking 按住未移动不关跟随也不关锚定
                    // （见 AIScrollBottomLogic.followBottom）。
                    switch phase {
                    case .tracking:
                        // 手指按住未移动（长按菜单/按住阅读）：锚定保持、
                        // 跟随不变，松手无跳位；手动滚底通道先让路，
                        // 不在手指下跳。纯 tracking 不置位移标记，
                        // 停稳时不做跟随判定。若停稳判定待执行时按住，
                        // 先作废判定并恢复位移标记，松手停稳再判定，
                        // 判定前锚底仍让路不抢拉。
                        if scrollFollow.settlePending {
                            scrollFollow.settlePending = false
                            scrollFollow.generation += 1
                            scrollFollow.userDisplacedSinceSettle = true
                        }
                        scrollFollow.userPhase = .tracking
                        scrollFollow.userScrolling = true
                        scrollIdleTask?.cancel()
                        if !isScrollActive { isScrollActive = true }
                    case .interacting, .decelerating:
                        // 用户重新滚动：作废待执行的停稳判定
                        if scrollFollow.settlePending {
                            scrollFollow.settlePending = false
                            scrollFollow.generation += 1
                        }
                        scrollFollow.userPhase = phase == .decelerating
                            ? .decelerating : .interacting
                        scrollFollow.userDisplacedSinceSettle = true
                        scrollFollow.userScrolling = true
                        if !userScrollDisplacing { userScrollDisplacing = true }
                        // 通知根视图立即缩回展开的标签栏（与滚动解耦，
                        // 一次性 transform 动画，不逐帧跟手）
                        if phase == .interacting {
                            NotificationCenter.default.post(
                                name: .natsshChatScrollBegan, object: nil)
                        }
                        scrollIdleTask?.cancel()
                        if !isScrollActive { isScrollActive = true }
                    case .idle:
                        scrollFollow.userPhase = .idle
                        scrollFollow.userScrolling = false
                        if scrollFollow.userDisplacedSinceSettle {
                            // 用户滚动停稳：几何回调与阶段回调顺序无
                            // 保证，延后一帧再读最新距底判定（停稳距底
                            // 超 30 关跟随，轻 flick 不被强拉回底部）；
                            // 判定前锚底/手动滚底先让路，期间用户重新
                            // 滚动则判定作废。
                            scrollFollow.userDisplacedSinceSettle = false
                            scrollFollow.settlePending = true
                            let generation = scrollFollow.generation
                            DispatchQueue.main.async { [self] in
                                guard generation == scrollFollow.generation,
                                      scrollFollow.settlePending,
                                      scrollFollow.userPhase == .idle
                                else { return }
                                scrollFollow.settlePending = false
                                if userScrollDisplacing {
                                    userScrollDisplacing = false
                                }
                                let distance =
                                    scrollFollow.lastDistanceFromBottom
                                let settledFollow = AIScrollBottomLogic
                                    .followBottom(
                                        current: scrollFollow.followBottom,
                                        distanceFromBottom: distance,
                                        phase: .settled)
                                // 只认用户主动滚动停稳落点：距底超
                                // 阈值闩锁 settledAway，钉底不再拉回；
                                // 生成中长高（idle）不走这里不误关。
                                // 置/清闩锁只认停稳落点：超 30 置位，
                                // 30 内清位；随后 setFollowBottom
                                // 不再清闩锁，轻 flick 落点不被拉回
                                // 闩锁置位经 setSettledAway 同步
                                // 镜像并立即解绑系统锚定
                                setSettledAway(AIScrollBottomLogic
                                    .settledAwayAfterSettle(
                                        distanceFromBottom: distance))
                                setFollowBottom(settledFollow)
                                // 停稳距底 30 以内才补滚到底；停在更远
                                // 处是手动上滑看历史，不强拉。
                                if AIScrollBottomLogic
                                    .shouldScrollAfterSettle(
                                        distanceFromBottom: distance) {
                                    bindBottomAnchor()
                                    scrollToBottomImmediate(proxy, force: true)
                                    scheduleLandingRetry(proxy)
                                }
                            }
                        } else if !scrollFollow.settlePending,
                                  userScrollDisplacing {
                            userScrollDisplacing = false
                        }
                        if isScrollActive {
                            // 停滚约 1 秒后淡出
                            scrollIdleTask?.cancel()
                            scrollIdleTask = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_000_000_000)
                                if !Task.isCancelled {
                                    withAnimation(.easeOut(duration: 0.25)) { isScrollActive = false }
                                }
                            }
                        }
                    case .animating:
                        scrollFollow.userPhase = .idle
                        scrollFollow.userScrolling = false
                        if !scrollFollow.settlePending, userScrollDisplacing {
                            userScrollDisplacing = false
                        }
                    @unknown default:
                        scrollFollow.userPhase = .idle
                        scrollFollow.userScrolling = false
                        if !scrollFollow.settlePending, userScrollDisplacing {
                            userScrollDisplacing = false
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if AIScrollBottomLogic.showsBackToBottomButton(
                        distanceFromBottom: isNearBottom ? 0 : 1000,
                        wasNearBottom: isNearBottom,
                        isGenerating: engine.isStreaming || engine.isCompacting,
                        isScrollActive: isScrollActive) {
                        Button {
                            resumeFollowBottom()
                            isNearBottom = true
                            withAnimation { proxy.scrollTo(Self.bottomSentinelID, anchor: .bottom) }
                        } label: {
                            Label(L10n.t("chat.backToBottom", language), systemImage: "arrow.down")
                                .font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 8)
                        }
                        .buttonStyle(.glass)
                        .padding(.trailing, GlassTheme.pagePadding)
                        .padding(.bottom, 10)
                        .accessibilityLabel(L10n.t("chat.backToBottomA11y", language))
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: isScrollActive)
                .animation(.easeInOut(duration: 0.2), value: engine.isStreaming)
                .onChange(of: engine.conversation.messages.count) { _, _ in
                    // 生成中工具消息增减由钉底单通道跟随；非生成
                    // （用户新消息）强制滚底。
                    bindBottomAnchor()
                    scrollToBottomImmediate(
                        proxy,
                        force: !(engine.isStreaming || engine.isCompacting))
                }
                .onChange(of: streamSignature) { _, _ in
                    scrollToBottomImmediate(proxy)
                }
                .onChange(of: engine.isStreaming) { _, streaming in
                    // 开始/结束流式时思考指示行增减高度，立即补滚保持
                    // 贴底；生成中启动定时钉底持续跟随，结束停钉并
                    // 做落点校验，确保真落底不留半空
                    scrollToBottomImmediate(proxy, force: true)
                    if streaming {
                        bindBottomAnchor()
                        startPinTimer(proxy)
                    } else {
                        if !engine.isCompacting { stopPinTimer() }
                        scheduleLandingRetry(proxy)
                    }
                }
                .onChange(of: engine.isCompacting) { _, compacting in
                    scrollToBottomImmediate(proxy, force: true)
                    if compacting {
                        bindBottomAnchor()
                        startPinTimer(proxy)
                    } else {
                        if !engine.isStreaming { stopPinTimer() }
                        scheduleLandingRetry(proxy)
                    }
                }
                .onChange(of: engine.errorMessage) { _, _ in
                    scrollToBottomImmediate(proxy, force: true)
                }
                .onChange(of: sessions.currentID) { _, _ in
                    editingMessageID = nil
                    resetScrollState()
                    // 切入正在生成的会话补启动钉底：reset 已停旧钉，
                    // 生成标志无变化、视图不重现，靠这里重启。
                    if AIScrollBottomLogic.shouldRestartPinAfterReset(
                        isGenerating: engine.isStreaming
                            || engine.isCompacting) {
                        bindBottomAnchor()
                        startPinTimer(proxy)
                    }
                }
                .onAppear {
                    // 进会话时已在生成（切回生成中的会话）：续上钉底
                    if engine.isStreaming || engine.isCompacting {
                        startPinTimer(proxy)
                    }
                    if engine.conversation.messages.isEmpty {
                        proxy.scrollTo("chat-top", anchor: .top)
                    } else {
                        bindBottomAnchor()
                        proxy.scrollTo(Self.bottomSentinelID, anchor: .bottom)
                        // 懒加载高度测准后再补一次落底，用户已上滑
                        // （跟随已关或正在滚动）则放弃，不强拉；
                        // 切会话 reset 后旧任务凭代次作废
                        let generation = scrollFollow.generation
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            guard generation == scrollFollow.generation,
                                  !scrollFollow.userScrolling,
                                  scrollFollow.followBottom
                            else { return }
                            proxy.scrollTo(Self.bottomSentinelID, anchor: .bottom)
                        }
                    }
                }
            }
            .onDisappear {
                stopPinTimer()
            }
            .alert(L10n.t("chat.truncateConfirmTitle", language),
                   isPresented: Binding(
                    get: { pendingEditMessage != nil },
                    set: { if !$0 { pendingEditMessage = nil } })) {
                Button(L10n.t("common.edit", language)) {
                    if let pending = pendingEditMessage {
                        let discarded = attachments
                        input = pending.content
                        attachments = pending.attachments
                        editingMessageID = pending.id
                        deletePendingStoredFiles(
                            candidates: discarded,
                            retainedPending: attachments)
                    }
                    pendingEditMessage = nil
                }
                Button(L10n.t("common.cancel", language), role: .cancel) {
                    pendingEditMessage = nil
                }
            } message: {
                Text(L10n.t("chat.truncateConfirmBody", language))
            }
            .alert(L10n.t("chat.retryShort", language),
                   isPresented: Binding(
                    get: { pendingRetryMessageID != nil },
                    set: { if !$0 { pendingRetryMessageID = nil } })) {
                Button(L10n.t("chat.retryShort", language)) {
                    if let id = pendingRetryMessageID {
                        resumeFollowBottom()
                        engine.retryUserMessage(
                            id: id, ai: ai, server: selectedServer,
                            retainedAttachments: attachments)
                    }
                    pendingRetryMessageID = nil
                }
                Button(L10n.t("common.cancel", language), role: .cancel) {
                    pendingRetryMessageID = nil
                }
            } message: {
                Text(L10n.t("chat.retryConfirmBody", language))
            }
            if engine.planMode {
                Label(L10n.t("chat.planBanner", language), systemImage: "list.bullet.clipboard")
                    .font(.footnote.bold())
                    .foregroundStyle(GlassTheme.onAccent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, GlassTheme.pagePadding)
                    .padding(.vertical, 8)
                    .background(GlassTheme.accent.opacity(0.85))
            }
            inputBar
        }
        // 推入实例底部给缩起长条留位（AI 标签内由 RootTabView 预留，
        // 此处不重复垫高）
        .padding(.bottom, collapsesTabBar ? collapsedBarHeight + 8 : 0)
        .glassPage()
        .onAppear {
            if collapsesTabBar {
                NotificationCenter.default.post(
                    name: .natsshAIChatAppeared, object: nil)
            }
        }
        .onDisappear {
            if collapsesTabBar {
                NotificationCenter.default.post(
                    name: .natsshAIChatDisappeared, object: nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshBackupRestored)) { _ in
            let discarded = attachments
            sessions.resetAfterRestore(
                to: ai.openConversations.first ?? ai.conversations.first)
            selectedServerID = sessions.current.conversation.serverID
            input = ""
            attachments = []
            editingMessageID = nil
            deletePendingStoredFiles(candidates: discarded,
                                     retainedPending: [])
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Menu {
                    ForEach(ai.providers) { provider in
                        Menu(provider.name) {
                            ForEach(provider.models, id: \.self) { model in
                                Button {
                                    ai.selectModel(providerID: provider.id, model: model)
                                } label: {
                                    if ai.activeProvider?.id == provider.id,
                                       provider.selectedModel == model {
                                        Label(model, systemImage: "checkmark")
                                    } else {
                                        Text(model)
                                    }
                                }
                                .disabled(engine.isStreaming)
                            }
                            if provider.models.isEmpty {
                                Text(L10n.t("chat.noModels", language))
                            }
                        }
                    }
                    if ai.providers.isEmpty {
                        Text(L10n.t("chat.noProviders", language))
                    }
                    if engine.isStreaming {
                        Text(L10n.t("chat.generatingSwitchNote", language))
                    }
                    Divider()
                    Button { showServerPicker = true } label: {
                        Label(selectedServer.map { L10n.tf("chat.targetServer", language, $0.displayName) }
                                ?? L10n.t("chat.targetServerNone", language),
                              systemImage: "server.rack")
                    }
                    .disabled(engine.isStreaming)
                    Button { showModelSettings = true } label: {
                        Label(L10n.t("settings.model", language), systemImage: "cpu")
                    }
                } label: {
                    VStack(spacing: 1) {
                        HStack(spacing: 4) {
                            Text(ai.activeProvider?.selectedModel.isEmpty == false
                                 ? ai.activeProvider!.selectedModel : L10n.t("tab.ai", language))
                                .font(.headline).lineLimit(1).truncationMode(.middle)
                                .minimumScaleFactor(0.85)
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }
                        // 当前聊天标题，与历史列表中的标题一致；空标题不占高
                        let chatTitle = engine.conversation.title
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !chatTitle.isEmpty {
                            Text(chatTitle)
                                .font(.caption)
                                .foregroundStyle(GlassTheme.readableSecondary)
                                .lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: 220)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { newChat() } label: { Label(L10n.t("chat.new", language), systemImage: "plus.circle") }
                    Button {
                        renameDraft = engine.conversation.title
                        renameTarget = engine.conversation
                    } label: { Label(L10n.t("chat.rename.current", language), systemImage: "pencil") }
                    Button { showHistory = true } label: { Label(L10n.t("chat.history", language), systemImage: "clock.arrow.circlepath") }
                    Button { showSentMessages = true } label: { Label(L10n.t("chat.sent", language), systemImage: "paperplane") }
                    Divider()
                    Button { showModelSettings = true } label: { Label(L10n.t("settings.model", language), systemImage: "cpu") }
                    Button { showChatSettings = true } label: { Label(L10n.t("settings.chat", language), systemImage: "slider.horizontal.3") }
                    Button { showSkills = true } label: { Label(L10n.t("settings.skills", language), systemImage: "sparkles") }
                    Button { showMemories = true } label: { Label(L10n.t("settings.memory", language), systemImage: "brain.head.profile") }
                    if ai.settings.browserSkillEnabled {
                        Button { showBrowser = true } label: { Label(L10n.t("chat.browser", language), systemImage: "globe") }
                    }
                    Divider()
                    Section {
                        Text(L10n.tf("chat.usage.total", language, TokenUsage.exact(engine.conversation.usage.totalTokens)))
                        Text(L10n.tf("chat.usage.input", language, TokenUsage.exact(engine.conversation.usage.inputTokens)))
                        Text(L10n.tf("chat.usage.cacheRead", language, TokenUsage.exact(engine.conversation.usage.cachedInputTokens)))
                        Text(L10n.tf("chat.usage.cacheWrite", language, TokenUsage.exact(engine.conversation.usage.cacheCreationTokens)))
                        Text(L10n.tf("chat.usage.output", language, TokenUsage.exact(engine.conversation.usage.outputTokens)))
                        Text(L10n.tf("chat.usage.requests", language, engine.conversation.usage.requestCount, TokenUsage.exact(engine.conversation.contextTokens)))
                        if engine.lastUsageMissing {
                            Text(L10n.t("chat.usage.missing", language))
                        }
                    } header: {
                        Text(L10n.t("chat.usage.token", language))
                    }
                    Button { showUsage = true } label: { Label(L10n.t("chat.usage.detail", language), systemImage: "chart.bar") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showHistory) {
            AIHistoryView(onPick: { conversation in
                sessions.switchTo(conversation)
                ai.markOpen(conversation.id)
                selectedServerID = conversation.serverID
            }, onDelete: { conversation in
                // 删的是正在编辑的会话：待发回填随会话一起丢弃；
                // 其它待发附件保留并作为原文件引用计数的一部分。
                if engine.conversation.id == conversation.id,
                   editingMessageID != nil {
                    attachments = []
                    input = ""
                    editingMessageID = nil
                }
                let fallback = ai.openConversations.first { $0.id != conversation.id }
                sessions.closeEngine(conversation.id, fallback: fallback)
                ai.deleteConversation(conversation,
                                      retainedAttachments: attachments)
                selectedServerID = sessions.current.conversation.serverID ?? selectedServerID
            }, onRename: { conversation, title in
                sessions.applyRenamedTitle(conversationID: conversation.id, title: title)
            }, onPin: { conversation, pinned, pinnedAt in
                sessions.applyPinned(conversationID: conversation.id,
                                     pinned: pinned, pinnedAt: pinnedAt)
            })
        }
        .sheet(isPresented: $showSentMessages) {
            AISentMessagesView { input = $0 }
        }
        .sheet(isPresented: $showUsage) {
            AIUsageDetailView(conversation: engine.conversation, modelStats: ai.modelUsageStats)
        }
        .sheet(isPresented: $showSkillPanel) {
            AISkillPanelView(memoryEnabled: engine.conversation.memoryEnabled,
                             thinkingEffort: ai.settings.reasoningEffort,
                             onPickSkill: { skill in
                input = "/skill \(skill.name) "
            }, onPickCommand: { input = $0 },
                             onRunCommand: { text in
                if let command = AISlashCommand.parse(text) {
                    handleSlash(command, raw: text)
                }
            }, onSetThinking: { effort in
                ai.settings.reasoningEffort = effort
                ai.saveSettings()
            })
        }
        .sheet(isPresented: $showBrowser) {
            AIBrowserView()
        }
        .sheet(isPresented: $showServerPicker) {
            AIServerPickerView(selectedServerID: $selectedServerID)
        }
        .sheet(isPresented: $showModelSettings) {
            NavigationStack { AIModelSettingsView() }
        }
        .sheet(isPresented: $showChatSettings) {
            NavigationStack { AIChatSettingsView() }
        }
        .sheet(isPresented: $showSkills) {
            NavigationStack { AISkillsView() }
        }
        .sheet(isPresented: $showMemories) {
            AIMemoryLibraryView()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .photosPicker(isPresented: $showVideoPicker, selection: $videoItem, matching: .videos)
        .sheet(isPresented: $showCamera) {
            AICameraPicker { image in
                if let att = AIAttachmentLoader.imageAttachment(image, name: "camera.jpg") {
                    appendAttachment(att)
                }
            }
            .ignoresSafeArea()
        }
        .alert(L10n.t("chat.voice.title", language), isPresented: Binding(
            get: { voice.alertMessage != nil },
            set: { if !$0 { voice.alertMessage = nil } })) {
            Button(L10n.t("chat.voice.openSettings", language)) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                voice.alertMessage = nil
            }
            Button(L10n.t("chat.voice.gotIt", language), role: .cancel) { voice.alertMessage = nil }
        } message: {
            Text(voice.alertMessage ?? "")
        }
        .alert(L10n.t("chat.camera.unavailableTitle", language), isPresented: $cameraUnavailable) {
            Button(L10n.t("chat.ok", language), role: .cancel) {}
        } message: {
            Text(L10n.t("chat.camera.unavailableBody", language))
        }
        .sheet(item: $previewAttachment) { att in
            AIAttachmentPreviewView(attachment: att)
        }
        .alert(L10n.t("chat.attach.file", language), isPresented: Binding(
            get: { attachmentError != nil },
            set: { if !$0 { attachmentError = nil } })) {
            Button(L10n.t("chat.ok", language), role: .cancel) { attachmentError = nil }
        } message: {
            Text(attachmentError ?? "")
        }
        .aiConversationRenameAlert(target: $renameTarget, draft: $renameDraft,
                                   language: language) { conversation, raw in
            guard let title = AIConversationTitleLogic.normalizedCustomTitle(raw)
            else { return }
            // 引擎副本与库里同步改：已入库的直接落盘；还没发过消息的空会话
            // 不入库（原有规则），标题先记在引擎里，首条消息入库时随之保存，
            // 且 titleIsCustom 保证不被自动标题覆盖
            sessions.applyRenamedTitle(conversationID: conversation.id, title: title)
            ai.renameConversation(id: conversation.id, title: title)
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                attachmentProcessingCount += 1
                defer {
                    attachmentProcessingCount -= 1
                    photoItem = nil
                }
                guard let data = try? await item.loadTransferable(type: Data.self)
                else { return }
                // 解码/缩放放后台，不卡主线程
                let att = await Task.detached(priority: .userInitiated) {
                    UIImage(data: data).flatMap {
                        AIAttachmentLoader.imageAttachment($0)
                    }
                }.value
                if let att { appendAttachment(att) }
            }
        }
        .onChange(of: videoItem) { _, item in
            guard let item else { return }
            Task {
                attachmentProcessingCount += 1
                defer {
                    attachmentProcessingCount -= 1
                    videoItem = nil
                }
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    attachmentError = L10n.cf("chat.attach.videoFailed", "video.mov")
                    return
                }
                if AIAttachmentLimits.exceedsLimit(
                    size: data.count, limit: AIAttachmentLimits.maxVideoBytes) {
                    attachmentError = AIAttachmentContentError.fileTooLarge(
                        "video.mov", data.count,
                        AIAttachmentLimits.maxVideoBytes).localizedDescription
                    return
                }
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("natssh-video-\(UUID().uuidString).mov")
                do {
                    try data.write(to: url)
                    // 真实抽帧 + 音轨转写；失败明确报错，不生成占位附件
                    let att = try await AIAttachmentLoader.videoAttachment(
                        url: url, name: "video.mov", previewPath: url.path)
                    appendAttachment(att)
                    // 原视频已存 AIWorkspace 唯一名，临时副本可删；
                    // 存储失败时保留临时文件作旧 previewPath 兜底。
                    if att.storedRelativePath != nil {
                        try? FileManager.default.removeItem(at: url)
                    }
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    attachmentError = error.localizedDescription
                }
            }
        }
        .sheet(item: Binding(get: { engine.pendingCommand },
                             set: { if $0 == nil { engine.resolveConfirm(false) } })) { pending in
            AIConfirmSheetView(pending: pending) { approved in
                engine.resolveConfirm(approved)
            }
                .interactiveDismissDisabled(true)
                .presentationDetents([.medium, .large])
        }
    }

    /// 快捷提问卡文案随界面语言（原文定义在 AIModels，按图标映射词条；显示与发送一致）
    private func quickPromptText(_ prompt: AIQuickPrompt) -> String {
        switch prompt.icon {
        case "internaldrive": return L10n.t("chat.quick.disk", language)
        case "gauge.with.dots.needle.67percent": return L10n.t("chat.quick.load", language)
        case "shippingbox": return L10n.t("chat.quick.docker", language)
        case "doc.text.magnifyingglass": return L10n.t("chat.quick.nginx", language)
        default: return prompt.text
        }
    }

    private var emptyState: some View {
        VStack(spacing: GlassTheme.cardSpacing) {
            VStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 34))
                    .foregroundStyle(GlassTheme.accent)
                    .frame(width: 60, height: 60)
                    .glassEffect(.regular, in: .circle)
                Text(L10n.t("chat.empty.title", language)).font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(selectedServer == nil
                     ? L10n.t("chat.empty.noServer", language)
                     : L10n.tf("chat.empty.withServer", language,
                               selectedServer?.displayName ?? ""))
                    .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                    .multilineTextAlignment(.center)
                if selectedServer == nil {
                    Button { showServerPicker = true } label: {
                        Label(L10n.t("chat.selectServer", language), systemImage: "server.rack")
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.top, 8)
            // 快捷提问卡固定双列填满宽度，长语言文案在卡内换行
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                      spacing: GlassTheme.cardSpacing) {
                ForEach(AIQuickPrompt.all) { prompt in
                    Button {
                        resumeFollowBottom()
                        engine.send(text: quickPromptText(prompt), ai: ai, server: selectedServer)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Image(systemName: prompt.icon)
                                .foregroundStyle(GlassTheme.accent)
                            Text(quickPromptText(prompt))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(GlassTheme.cardPadding)
                        .themedGlassCard(cornerRadius: GlassTheme.cardRadius)
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedServer == nil)
                    .opacity(selectedServer == nil ? 0.45 : 1)
                }
            }
            if selectedServer == nil {
                Text(L10n.t("chat.quick.needServer", language))
                    .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
            }
        }
    }


    /// 一轮过程分组：用户消息之后、最终答复之前的思考/工具/网页动作，
    /// 运行结束后收成一条小栏；最终答复本身的思考也算过程。
    /// 一次构建 messageID -> 过程组映射，行渲染只查字典，避免长会话 O(n²)。
    private var processGroupByMessageID: [UUID: (key: UUID, items: [AIMessage])] {
        var groups: [UUID: (key: UUID, items: [AIMessage])] = [:]
        var segment: [AIMessage] = []
        func finish(_ segment: [AIMessage]) {
            guard let finalIndex = segment.lastIndex(where: {
                $0.role == .assistant && $0.hasVisibleContent && !$0.isLocalOnly
            }) else { return }
            var process = Array(segment[..<finalIndex]).filter {
                $0.role == .tool || ($0.role == .assistant && !$0.isLocalOnly
                    && ($0.hasVisibleContent || $0.hasVisibleReasoning))
            }
            if segment[finalIndex].hasVisibleReasoning {
                process.append(segment[finalIndex])
            }
            if let first = process.first {
                for item in process { groups[item.id] = (first.id, process) }
            }
        }
        for message in engine.conversation.messages {
            if message.role == .user {
                finish(segment); segment = []
            } else {
                segment.append(message)
            }
        }
        if !engine.isStreaming && !engine.isCompacting { finish(segment) }
        return groups
    }

    @ViewBuilder
    private func processSummaryBar(key: UUID, items: [AIMessage]) -> some View {
        let expanded = expandedProcessGroups.contains(key)
        let failed = items.contains { $0.toolSucceeded == false }
        let count = items.reduce(0) { partial, item in
            if item.role == .tool { return partial + 1 }
            if item.id == items.last?.id {
                return partial + (item.hasVisibleReasoning ? 1 : 0)
            }
            return partial + (item.role == .assistant
                              && (item.hasVisibleContent || item.hasVisibleReasoning)
                              ? 1 : 0)
        }
        Button {
            if expanded { expandedProcessGroups.remove(key) }
            else { expandedProcessGroups.insert(key) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: failed ? "exclamationmark.triangle.fill"
                      : "checkmark.circle.fill")
                    .foregroundStyle(failed ? GlassTheme.statusRed : GlassTheme.statusGreen)
                Text(L10n.tf(failed ? "chat.processFailed" : "chat.processDone",
                             language, String(max(count, 1))))
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(GlassTheme.accent.opacity(0.10)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func messageRow(_ message: AIMessage,
                            processGroups: [UUID: (key: UUID, items: [AIMessage])]) -> some View {
        if let group = processGroups[message.id],
           !expandedProcessGroups.contains(group.key) {
            if group.key == message.id {
                processSummaryBar(key: group.key, items: group.items)
            }
            if message.id == group.items.last?.id,
               message.role == .assistant, message.hasVisibleContent,
               message.hasVisibleReasoning {
                assistantRow(message, showReasoning: false)
            }
        } else if let group = processGroups[message.id],
                  group.key == message.id {
            VStack(alignment: .leading, spacing: 8) {
                processSummaryBar(key: group.key, items: group.items)
                messageRowContent(message)
            }
        } else {
            messageRowContent(message)
        }
    }

    @ViewBuilder
    private func assistantRow(_ message: AIMessage, showReasoning: Bool) -> some View {
        // 渲染层防御：正文为空（纯空白也算）不画正文卡、不出复制按钮；
        // 只有思考时只留思考卡；全空占位什么都不画（流式等待有下方
        // 「思考中…」指示，不靠空卡占位）。
        VStack(alignment: .leading, spacing: 8) {
            if message.hasVisibleContent || message.hasVisibleReasoning {
                HStack(spacing: 8) {
                    chatAvatar(data: ai.profiles.assistantAvatarData,
                               fallback: "sparkles")
                    Text(ai.assistantDisplayName)
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            if showReasoning, message.hasVisibleReasoning, let reasoning = message.reasoning {
                AIReasoningView(
                    text: reasoning,
                    isStreaming: engine.isStreaming
                        && engine.conversation.messages.last?.id == message.id)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if message.hasVisibleContent {
                // 聊天卡关双层大模糊阴影：滚动时逐卡合成是拖影来源之一
                GlassCard(shadow: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        AIMarkdownView(text: message.content).equatable()
                        HStack {
                            Spacer()
                            // 整篇复制原文（保留段落/Markdown 原样）；
                            // 流式生成中的最后一条只能复制已生成部分，标签明说
                            AICopyButton(
                                text: message.content,
                                label: L10n.t(engine.isStreaming
                                    && engine.conversation.messages.last?.id == message.id
                                    ? "cards.copyGenerated" : "cards.copyFull", language))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func messageRowContent(_ message: AIMessage) -> some View {
        switch message.role {
        case .user:
            HStack(alignment: .top, spacing: 8) {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(ai.userDisplayName)
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .lineLimit(1)
                    if !message.attachments.isEmpty {
                        AIAttachmentMessageView(
                            attachments: message.attachments,
                            language: language,
                            onPreview: { previewAttachment = $0 })
                    }
                    AISelectableText(text: message.content, font: AIFont.body(),
                                     color: UIColor(GlassTheme.onAccent))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(GlassTheme.accent.opacity(0.85)))
                }
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = message.content
                    } label: {
                        Label(L10n.t("chat.copy", language),
                              systemImage: "doc.on.doc")
                    }
                    Button {
                        pendingEditMessage = message
                    } label: {
                        Label(L10n.t("common.edit", language),
                              systemImage: "square.and.pencil")
                    }
                    .disabled(engine.isStreaming || engine.isCompacting)
                    Button {
                        pendingRetryMessageID = message.id
                    } label: {
                        Label(L10n.t("chat.retryShort", language),
                              systemImage: "arrow.counterclockwise")
                    }
                    .disabled(engine.isStreaming || engine.isCompacting)
                }
                chatAvatar(data: ai.profiles.userAvatarData,
                           fallback: "person.fill")
            }
        case .assistant:
            assistantRow(message, showReasoning: true)
        case .tool:
            AIToolCardsView(message: message)
        case .system:
            EmptyView()
        }
    }


    @ViewBuilder
    private func chatAvatar(data: Data?, fallback: String) -> some View {
        if let data, let image = AIAvatarImageCache.image(for: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 30, height: 30)
                .clipShape(Circle())
        } else {
            Image(systemName: fallback)
                .font(.footnote)
                .foregroundStyle(GlassTheme.accent)
                .frame(width: 30, height: 30)
                .background(Circle().fill(GlassTheme.accent.opacity(0.14)))
        }
    }

    /// 斜杠命令菜单：输入以 / 开头即出，继续输入按命令名过滤；
    /// 点选无参命令直接执行，带参命令填入输入框补参数。
    private var slashCommands: [(name: String, detailKey: String, needsArg: Bool)] {
        [("clear", "extras.cmd.clearDetail", false),
         ("compact", "extras.cmd.compactDetail", false),
         ("memory", "extras.memory.note", true),
         ("thinking", "extras.thinking.detail", true),
         ("new", "chat.new", false),
         ("plan", "extras.cmd.plan", false),
         ("model", "settings.model", false),
         ("server", "extras.cmd.server", false),
         ("skills", "settings.skills", false),
         ("skill", "settings.skills", true),
         ("usage", "extras.cmd.usage", false),
         ("help", "extras.cmd.help", false)]
    }

    private var slashMenu: some View {
        let query = String(input.dropFirst())
            .split(separator: " ").first.map(String.init) ?? ""
        let filtered = slashCommands.filter {
            query.isEmpty || $0.name.hasPrefix(query.lowercased())
        }
        return Group {
            if input.hasPrefix("/"), !input.contains(" "), !filtered.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered, id: \.name) { cmd in
                            Button {
                                if cmd.needsArg {
                                    input = "/\(cmd.name) "
                                } else {
                                    input = ""
                                    if let command = AISlashCommand.parse("/\(cmd.name)") {
                                        handleSlash(command, raw: "/\(cmd.name)")
                                    }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Text("/\(cmd.name)").font(.headline)
                                        .foregroundStyle(GlassTheme.accent)
                                    Text(L10n.t(cmd.detailKey, language))
                                        .font(.footnote)
                                        .foregroundStyle(GlassTheme.readableSecondary)
                                        .lineLimit(1).truncationMode(.tail)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 240)
                .themedGlassCard(cornerRadius: GlassTheme.cardRadius)
            }
        }
    }

    private var inputBar: some View {
        VStack(spacing: 8) {
            slashMenu
            if attachmentProcessingCount > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("chat.attach.processing", language))
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                    Spacer()
                }
            }
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(attachments) { att in
                            AIAttachmentComposerView(
                                attachment: att, language: language,
                                onPreview: { previewAttachment = att },
                                onRemove: {
                                    attachments.removeAll { $0.id == att.id }
                                    deletePendingStoredFiles(
                                        candidates: [att],
                                        retainedPending: attachments)
                                })
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            if voice.isRecording {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(GlassTheme.statusRed)
                        .symbolEffect(.variableColor.iterative, isActive: true)
                    Text(L10n.t("chat.voice.dictating", language))
                        .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
                    Spacer()
                }
            }
            HStack(spacing: 8) {
                TextField(L10n.t("chat.input.placeholder", language), text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .glassField()
                Button {
                    voice.toggle(currentInput: input) { input = $0 }
                } label: {
                    Image(systemName: voice.isRecording ? "mic.fill" : "mic")
                        .font(.title3)
                        .foregroundStyle(voice.isRecording ? GlassTheme.statusRed : Color.primary)
                        .scaleEffect(voice.isRecording ? 1.15 : 1)
                        .animation(voice.isRecording
                                   ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true)
                                   : .default, value: voice.isRecording)
                }
                .accessibilityLabel(L10n.t(voice.isRecording ? "chat.voice.stop" : "chat.voice.start", language))
                if engine.isStreaming {
                    Button { engine.stop() } label: {
                        Image(systemName: "stop.circle.fill").font(.title2)
                    }
                    .accessibilityLabel(L10n.t("chat.stop", language))
                } else {
                    Button { submit() } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .disabled(attachmentProcessingCount > 0
                              || (input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty))
                    .accessibilityLabel(L10n.t("chat.send", language))
                }
            }
            inputCapsuleRow
        }
        .padding(.horizontal, GlassTheme.pagePadding)
        .padding(.vertical, 10)
    }

    /// 输入栏下方胶囊行：始终保持一排。胶囊内文字与图标不截断、
    /// 不换行；一行放不下（长语言/长服务器名）时整行
    /// 等比缩小（字体、图标、内边距同比例）塞进可用宽度，
    /// 放得下时不放大、左对齐紧凑相邻。
    private var capsuleRowScale: CGFloat {
        guard capsuleRowNaturalSize.width > 0,
              capsuleRowAvailableWidth > 0 else { return 1 }
        return min(1, capsuleRowAvailableWidth / capsuleRowNaturalSize.width)
    }

    private var inputCapsuleRow: some View {
        GeometryReader { geo in
            let scale = capsuleRowNaturalSize.width > 0
                ? min(1, geo.size.width / capsuleRowNaturalSize.width) : 1
            HStack(spacing: 6) {
                attachMenuButton
                skillSlashButton
                planModeButton
                serverCapsuleButton
                tokenCapsuleButton
            }
            .font(.subheadline)
            .fixedSize(horizontal: true, vertical: false)
            .background(
                GeometryReader { inner in
                    Color.clear.preference(
                        key: CapsuleRowSizePreferenceKey.self,
                        value: inner.size)
                }
            )
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: geo.size.width,
                   height: capsuleRowNaturalSize.height > 0
                       ? capsuleRowNaturalSize.height * scale : 38,
                   alignment: .topLeading)
            .preference(key: CapsuleRowWidthPreferenceKey.self,
                        value: geo.size.width)
        }
        .frame(height: capsuleRowNaturalSize.height > 0
               ? capsuleRowNaturalSize.height * capsuleRowScale : 38)
        .onPreferenceChange(CapsuleRowSizePreferenceKey.self) { size in
            if size != capsuleRowNaturalSize {
                capsuleRowNaturalSize = size
            }
        }
        .onPreferenceChange(CapsuleRowWidthPreferenceKey.self) { width in
            if width != capsuleRowAvailableWidth {
                capsuleRowAvailableWidth = width
            }
        }
    }

    /// 待发附件被移除/拒绝/丢弃时清理其原文件：确认无现存会话、
    /// 当前会话消息与剩余待发仍引用同一路径才删（编辑回填共用
    /// 路径时原消息还在，不误删）。
    private func deletePendingStoredFiles(
        candidates: [AIAttachment], retainedPending: [AIAttachment]) {
        AIAttachmentFileStore.deleteUnreferencedStoredFiles(
            candidates: AIAttachmentFileStore.storedPaths(in: candidates),
            retainedConversations: ai.conversations + [engine.conversation],
            retainedAttachments: retainedPending)
    }

    private func discardPendingAttachments() {
        let candidates = attachments
        attachments = []
        deletePendingStoredFiles(candidates: candidates,
                                 retainedPending: [])
    }

    /// 附件追加统一入口：数量/视觉图总量超限明确提示，不静默丢弃；
    /// 被拒附件刚复制的原文件立即清理，不留残留。
    private func appendAttachment(_ att: AIAttachment) {
        guard AIAttachmentLimits.canAppend(existing: attachments, new: att) else {
            deletePendingStoredFiles(candidates: [att],
                                     retainedPending: attachments)
            attachmentError = L10n.cf("chat.attach.tooMany",
                                      AIAttachmentLimits.maxAttachmentsPerMessage)
            return
        }
        attachments.append(att)
    }

    private var attachMenuButton: some View {
        Menu {
            Button {
                filePicker.present { urls in
                    Task {
                        attachmentProcessingCount += 1
                        defer { attachmentProcessingCount -= 1 }
                        for url in urls {
                            do {
                                appendAttachment(
                                    try await AIAttachmentLoader.fileAttachmentAsync(url: url))
                            } catch {
                                attachmentError = error.localizedDescription
                            }
                        }
                    }
                }
            } label: {
                Label(L10n.t("chat.attach.file", language), systemImage: "doc")
            }
            Button { showPhotoPicker = true } label: {
                Label(L10n.t("chat.attach.photo", language), systemImage: "photo")
            }
            Button { showVideoPicker = true } label: {
                Label(L10n.t("chat.attach.video", language), systemImage: "film")
            }
            Button {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    showCamera = true
                } else {
                    cameraUnavailable = true
                }
            } label: {
                Label(L10n.t("chat.attach.camera", language), systemImage: "camera")
            }
            Divider()
            Button { showSentMessages = true } label: {
                Label(L10n.t("chat.sent", language), systemImage: "paperplane")
            }
        } label: {
            Image(systemName: "plus")
        }
        .buttonStyle(.glass)
        .accessibilityLabel(L10n.t("chat.attach.add", language))
    }

    private var skillSlashButton: some View {
        Button { showSkillPanel = true } label: {
            Text("/").font(.headline)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(L10n.t("chat.skillsSlashA11y", language))
    }

    private var planModeButton: some View {
        Button {
            engine.planMode.toggle()
        } label: {
            Label(L10n.t("chat.plan", language), systemImage: "list.bullet.clipboard")
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(engine.planMode ? GlassTheme.onAccent : Color.primary)
        }
        .buttonStyle(.glass)
        .background(engine.planMode
                    ? RoundedRectangle(cornerRadius: 999).fill(GlassTheme.accent)
                    : RoundedRectangle(cornerRadius: 999).fill(Color.clear))
    }

    private var serverCapsuleButton: some View {
        Button { showServerPicker = true } label: {
            Label(selectedServer?.displayName ?? L10n.t("chat.selectServer", language),
                  systemImage: "server.rack")
                // 不截断不换行：整行等比缩小时随行一起缩小保完整
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.glass)
        .disabled(engine.isStreaming)
    }

    private var tokenCapsuleButton: some View {
        Button { showUsage = true } label: {
            Label(TokenUsage.format(engine.conversation.usage.totalTokens),
                  systemImage: "chart.bar")
                .font(.caption).monospacedDigit()
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(L10n.t("chat.usage.a11y", language))
    }

    private func newChat() {
        // 空会话不入库、不进 Open Chats；发第一条消息时才存。
        // 目标服务器继承当前选择（空状态页有明示，可在下方切换）。
        discardPendingAttachments()
        _ = sessions.newChat()
        input = ""
        editingMessageID = nil
    }

    /// 回到 AI 首页：新建空聊天空状态，并清输入/附件、取消选服务器
    /// （与「新聊天」不同：新聊天继承目标服务器，回首页不继承）。
    /// 旧对话保留在历史与 Open Chats 里不删，后台流式不停（只切当前会话，
    /// 旧引擎留在会话管理器里继续生成）。已是空首页则无操作、不新建。
    private func goHome() {
        if AISwipeHomeLogic.isAlreadyHome(
            messageCount: engine.conversation.messages.count,
            inputIsEmpty: input.isEmpty,
            attachmentCount: attachments.count,
            hasSelectedServer: selectedServerID != nil,
            planMode: engine.planMode) {
            return
        }
        if engine.conversation.messages.isEmpty {
            // 当前就是空聊天（只是有输入/附件/选了服务器）：原地清干净，
            // 不再新建一个空会话
            input = ""
            discardPendingAttachments()
            editingMessageID = nil
            selectedServerID = nil
            engine.planMode = false
            resetScrollState()
            return
        }
        // 确保旧对话在 Open Chats 里能切回来（发过消息的本就已标记；
        // 只有本地命令消息的补标记一次，已入库才标，免得留悬空 id）
        if ai.conversations.contains(where: { $0.id == engine.conversation.id }) {
            ai.markOpen(engine.conversation.id)
        }
        discardPendingAttachments()
        _ = sessions.newChat()
        input = ""
        editingMessageID = nil
        selectedServerID = nil
        resumeFollowBottom()
        isNearBottom = true
    }

    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        // 发出新消息即恢复跟随并清闩锁，回复流式期间保持贴底
        resumeFollowBottom()
        input = ""
        if attachments.isEmpty, let command = AISlashCommand.parse(text) {
            editingMessageID = nil
            handleSlash(command, raw: text)
            return
        }
        let sending = attachments
        attachments = []
        let replacing = editingMessageID.flatMap { id in
            engine.conversation.messages.contains { $0.id == id } ? id : nil
        }
        editingMessageID = nil
        engine.send(text: text.isEmpty ? L10n.t("chat.pleaseViewAttachment", language) : text,
                    attachments: sending, ai: ai, server: selectedServer,
                    replacingFrom: replacing)
    }

    private func handleSlash(_ command: AISlashCommand, raw: String) {
        switch command {
        case .help:
            appendLocal(AISlashCommand.helpText)
        case .newChat:
            newChat()
        case .clear:
            engine.stop()
            let removedPaths = AIAttachmentFileStore.storedPaths(
                in: engine.conversation.messages.flatMap(\.attachments))
            engine.conversation.messages = []
            engine.conversation.usage = TokenUsage()
            engine.conversation.contextTokens = 0
            // /clear 等同新聊天：恢复正常聊天模式，不再拉 MCP
            engine.conversation.mcpToolModeEnabled = false
            engine.lastUsageMissing = false
            ai.upsertConversation(engine.conversation)
            appendLocal(L10n.t("chat.clear.done", language))
            AIAttachmentFileStore.deleteUnreferencedStoredFiles(
                candidates: removedPaths,
                retainedConversations: ai.conversations
                    + [engine.conversation],
                retainedAttachments: attachments)
            resetScrollState()
        case .compact:
            engine.compact(ai: ai, retainedAttachments: attachments)
        case .memory(let value):
            engine.conversation.memoryEnabled = value ?? !engine.conversation.memoryEnabled
            ai.upsertConversation(engine.conversation)
            appendLocal(AIMemoryLogic.description(enabled: engine.conversation.memoryEnabled))
        case .thinking(let effort):
            if let effort {
                ai.settings.reasoningEffort = effort
            } else {
                ai.settings.reasoningEffort = ai.settings.reasoningEffort == .off ? .high : .off
            }
            ai.saveSettings()
            appendLocal(ai.settings.reasoningEffort == .off
                ? L10n.t("chat.thinking.off", language)
                : L10n.tf("chat.thinking.on", language, ai.settings.reasoningEffort.title))
        case .plan(let value):
            engine.planMode = value ?? !engine.planMode
            appendLocal(L10n.t(engine.planMode ? "chat.plan.on" : "chat.plan.off", language))
        case .usage:
            let u = engine.conversation.usage
            var line = L10n.tf("chat.usage.line", language, TokenUsage.exact(u.totalTokens), TokenUsage.exact(u.inputTokens), TokenUsage.exact(u.cachedInputTokens), TokenUsage.exact(u.cacheCreationTokens), TokenUsage.exact(u.outputTokens), u.requestCount, TokenUsage.exact(engine.conversation.contextTokens))
            if engine.lastUsageMissing || u.requestCount == 0 {
                line += "\n" + L10n.t("chat.usage.missingNote", language)
            }
            let stats = ModelUsageStat.sortedForDisplay(ai.modelUsageStats)
            if !stats.isEmpty {
                let total = ai.totalModelUsage
                line += "\n" + L10n.tf("chat.usage.allLine", language,
                                       TokenUsage.exact(total.totalTokens),
                                       TokenUsage.exact(total.inputTokens),
                                       TokenUsage.exact(total.outputTokens),
                                       total.requestCount)
                for stat in stats {
                    line += "\n" + L10n.tf("chat.usage.modelLine", language,
                                           stat.providerName, stat.model,
                                           TokenUsage.exact(stat.usage.totalTokens),
                                           TokenUsage.exact(stat.usage.inputTokens),
                                           TokenUsage.exact(stat.usage.outputTokens),
                                           stat.usage.requestCount)
                }
            }
            appendLocal(line)
        case .model:
            showModelSettings = true
        case .server:
            showServerPicker = true
        case .skills:
            showSkills = true
        case .skill(let name, let rest):
            guard let skill = ai.skills.first(where: { $0.name.lowercased() == name.lowercased() }) else {
                appendLocal(L10n.tf("chat.skill.notFound", language, name))
                return
            }
            guard skill.isEnabled else {
                appendLocal(L10n.tf("chat.skill.disabled", language, skill.name))
                return
            }
            let question = rest.isEmpty ? L10n.tf("chat.skill.pleaseUse", language, skill.name) : rest
            engine.send(text: question, ai: ai, server: selectedServer,
                        extraSystem: "本次必须使用技能「\(skill.name)」：\(skill.instructions)",
                        invokesMCPSkill: AIMCPLogic.skillRequiresMCP(skill))
        case .unknown(let cmd):
            appendLocal(L10n.tf("chat.slash.unknown", language, cmd, AISlashCommand.helpText))
        case .invalid(let message):
            appendLocal(message)
        }
    }

    /// 本地命令提示：只展示、不进模型历史（isLocalOnly）。
    private func appendLocal(_ text: String) {
        engine.conversation.messages.append(
            AIMessage(role: .assistant, content: text, isLocalOnly: true))
        ai.upsertConversation(engine.conversation)
    }
}

// MARK: - 历史 / 目标服务器

struct AIHistoryView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @EnvironmentObject private var serverStore: ServerStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var renameTarget: AIConversation?
    @State private var renameDraft = ""
    /// 折叠分类 ID 以逗号分隔保存（UUID 与 standalone 均不含逗号）。
    /// 直接用 AppStorage 驱动界面，避免本地 State 与持久化状态不一致。
    @AppStorage("aiHistoryCollapsedGroups.v3") private var collapsedGroupIDsRaw = ""
    var onPick: (AIConversation) -> Void
    var onDelete: (AIConversation) -> Void = { _ in }
    /// 重命名落库后同步内存引擎副本，参数为归一化后的标题
    var onRename: (AIConversation, String) -> Void = { _, _ in }
    /// 置顶落库后同步内存引擎副本
    var onPin: (AIConversation, Bool, Date?) -> Void = { _, _, _ in }

    private var collapsedGroupIDs: Set<String> {
        Set(collapsedGroupIDsRaw.split(separator: ",").map(String.init))
    }

    private func isCollapsed(_ group: AIHistoryGrouping.Group) -> Bool {
        // 搜索时自动展开，避免匹配结果被折叠藏住
        search.trimmingCharacters(in: .whitespaces).isEmpty
            && collapsedGroupIDs.contains(group.id)
    }

    private func setCollapsed(_ group: AIHistoryGrouping.Group, _ collapsed: Bool) {
        var next = collapsedGroupIDs
        if collapsed {
            next.insert(group.id)
        } else {
            next.remove(group.id)
        }
        collapsedGroupIDsRaw = next.sorted().joined(separator: ",")
    }

    private func togglePin(_ conversation: AIConversation) {
        let pinned = !conversation.isPinned
        guard ai.setConversationPinned(id: conversation.id, pinned: pinned) else { return }
        let pinnedAt = ai.conversations.first { $0.id == conversation.id }?.pinnedAt
        onPin(conversation, pinned, pinnedAt)
    }

    /// 现存服务器 id → 显示名（分组时现名优先于发送时的名字快照）
    private var currentServerNames: [UUID: String] {
        Dictionary(uniqueKeysWithValues: serverStore.servers.map { ($0.id, $0.displayName) })
    }

    /// 按目标服务器分组（搜索同时匹配服务器名/快照名/单独聊天）
    private var groups: [AIHistoryGrouping.Group] {
        AIHistoryGrouping.groups(conversations: ai.conversations,
                                 currentServerNames: currentServerNames,
                                 search: search)
    }

    var body: some View {
        NavigationStack {
            // 普通 VStack（不用 Lazy/DisclosureGroup）：懒加载容器里
            // 展开高度变化会让点击区域与画面错位，点上组误触下组。
            ScrollView {
                VStack(spacing: GlassTheme.cardSpacing) {
                    if groups.isEmpty {
                        GlassCard {
                            Text(L10n.t(ai.conversations.isEmpty ? "chat.history.empty" : "chat.history.noMatch", language))
                                .foregroundStyle(GlassTheme.readableSecondary)
                        }
                    }
                    ForEach(groups) { group in
                        categoryCard(group)
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
                // 折叠/展开只改布局，不做动画：多层玻璃在高度变化时
                // 若各自补间移动，会出现卡片重影与文字叠加。
                .transaction { transaction in
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .glassPage()
            .navigationTitle(L10n.t("chat.history", language))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: Text(L10n.t("chat.history.search", language)))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
            .aiConversationRenameAlert(target: $renameTarget, draft: $renameDraft,
                                       language: language) { conversation, raw in
                guard let title = AIConversationTitleLogic.normalizedCustomTitle(raw),
                      ai.renameConversation(id: conversation.id, title: title)
                else { return }
                onRename(conversation, title)
            }
        }
    }

    private func beginRename(_ conversation: AIConversation) {
        renameDraft = conversation.title
        renameTarget = conversation
    }

    /// 一个分类只用一张玻璃卡：标题长条在卡顶，聊天记录在同一卡内
    /// 以分隔线区分。行不再各自带玻璃层与阴影，避免展开/折叠时
    /// 多张玻璃卡高度变化、移动不同步而重影错位。
    private func categoryCard(_ group: AIHistoryGrouping.Group) -> some View {
        VStack(spacing: 0) {
            categoryHeader(group)
            if !isCollapsed(group) {
                Divider()
                    .padding(.horizontal, GlassTheme.cardPadding)
                ForEach(Array(group.conversations.enumerated()),
                        id: \.element.id) { index, conversation in
                    row(conversation, tag: group.tag)
                    if index < group.conversations.count - 1 {
                        Divider()
                            .padding(.horizontal, GlassTheme.cardPadding)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedGlassCard(cornerRadius: GlassTheme.cardRadius)
    }

    private func categoryHeader(_ group: AIHistoryGrouping.Group) -> some View {
        Button {
            guard search.trimmingCharacters(in: .whitespaces).isEmpty
            else { return }
            setCollapsed(group, !isCollapsed(group))
        } label: {
        HStack(spacing: 6) {
            Image(systemName: group.tag.isStandalone ? "bubble.left" : "server.rack")
                .font(.subheadline)
                .foregroundStyle(group.tag.isDeleted
                                 ? GlassTheme.readableSecondary : GlassTheme.accent)
            Text(group.title).font(.headline).lineLimit(1).truncationMode(.middle)
            Text("· \(group.conversations.count)")
                .font(.subheadline).foregroundStyle(GlassTheme.readableSecondary)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            if group.conversations.contains(where: \.isPinned) {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(GlassTheme.accent)
            }
            Spacer()
            // 搜索时分类强制展开、点按不改状态，不显示折叠文案免误会失效
            if search.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(L10n.t(isCollapsed(group)
                            ? "chat.history.expand" : "chat.history.collapse",
                            language))
                    .font(.subheadline)
                    .foregroundStyle(GlassTheme.accent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Image(systemName: "chevron.down")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(GlassTheme.accent)
                .frame(width: 28, height: 44)
                .rotationEffect(.degrees(isCollapsed(group) ? -90 : 0))
        }
        .padding(.horizontal, GlassTheme.cardPadding)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.title)
        .accessibilityValue(L10n.t(isCollapsed(group)
                                   ? "chat.history.expand" : "chat.history.collapse",
                                   language))
    }

    private func row(_ conversation: AIConversation,
                     tag: AIHistoryGrouping.ServerTag) -> some View {
        // 行在分类整卡内，不再单独套玻璃卡；整行仍可点开聊天。
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.title).font(.headline).lineLimit(1)
                if !conversation.summary.isEmpty {
                    Text(conversation.summary)
                        .font(.footnote).foregroundStyle(GlassTheme.readableSecondary).lineLimit(2)
                }
                AIServerLabelChip(tag: tag)
                Text(L10n.tf("chat.history.meta", language, conversation.updatedAt.formatted(date: .abbreviated, time: .shortened), conversation.messages.count, TokenUsage.format(conversation.usage.totalTokens)))
                    .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { togglePin(conversation) } label: {
                Image(systemName: conversation.isPinned ? "pin.fill" : "pin")
                    .foregroundStyle(conversation.isPinned
                                     ? GlassTheme.accent
                                     : GlassTheme.readableSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t(conversation.isPinned
                                       ? "chat.unpin" : "chat.pin", language))
            Button(role: .destructive) {
                onDelete(conversation)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(GlassTheme.statusRed)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("common.delete", language))
        }
        .padding(.horizontal, GlassTheme.cardPadding)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            onPick(conversation)
            dismiss()
        }
        // 长按菜单置顶/重命名/删除（删除按钮仍在行内）
        .contextMenu {
            Button { togglePin(conversation) } label: {
                Label(L10n.t(conversation.isPinned ? "chat.unpin" : "chat.pin",
                             language),
                      systemImage: conversation.isPinned ? "pin.slash" : "pin")
            }
            Button { beginRename(conversation) } label: {
                Label(L10n.t("chat.rename", language), systemImage: "pencil")
            }
            Button(role: .destructive) {
                onDelete(conversation)
            } label: {
                Label(L10n.t("common.delete", language), systemImage: "trash")
            }
        }
        .accessibilityAction(named: Text(L10n.t(conversation.isPinned
                                                ? "chat.unpin" : "chat.pin",
                                                language))) {
            togglePin(conversation)
        }
        .accessibilityAction(named: Text(L10n.t("chat.rename", language))) {
            beginRename(conversation)
        }
    }
}

struct AIServerPickerView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var serverStore: ServerStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedServerID: UUID?
    @State private var search = ""

    private var filteredServers: [ServerProfile] {
        search.isEmpty ? serverStore.servers
            : serverStore.servers.filter {
                $0.displayName.localizedCaseInsensitiveContains(search)
                    || $0.host.localizedCaseInsensitiveContains(search)
            }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    GlassCard {
                        Label(L10n.t(selectedServerID == nil
                              ? "chat.picker.none" : "chat.picker.selected", language),
                              systemImage: "bubble.left.and.bubble.right")
                            .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                    }
                    Text(L10n.t("tab.servers", language)).font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(filteredServers) { server in
                        GlassCard {
                            HStack(spacing: 10) {
                                Image(systemName: "server.rack")
                                    .foregroundStyle(GlassTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.displayName).font(.headline)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(verbatim: "\(server.username)@\(server.host):\(server.port)")
                                        .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
                                        .lineLimit(1).truncationMode(.middle)
                                        .minimumScaleFactor(0.85)
                                }
                                Spacer()
                                Image(systemName: selectedServerID == server.id
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedServerID == server.id
                                                     ? GlassTheme.accent : GlassTheme.readableSecondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedServerID = selectedServerID == server.id ? nil : server.id
                            }
                        }
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(L10n.t("chat.targetServerTitle", language))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: Text(L10n.t("chat.picker.search", language)))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("chat.clear", language)) { selectedServerID = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
        }
    }
}


// MARK: - 命令确认弹窗（完整命令原文；破坏性命令标红 + 二次确认）

struct AIConfirmSheetView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    /// 命令区最大高（区内可滚）。
    private let commandMaxHeight: CGFloat = 320
    var pending: AIChatEngine.PendingCommand
    var onResolve: (Bool) -> Void
    /// 破坏性命令第一下「执行」只进入待确认态，第二下红色按钮才真执行，防误触。
    @State private var armed = false

    private var isDestructive: Bool { !pending.destructiveWarnings.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(pending.heading ?? L10n.tf(isDestructive
                                ? "chat.confirm.destructiveTitle" : "chat.confirm.title",
                                language, pending.serverName),
                  systemImage: isDestructive ? "exclamationmark.triangle.fill"
                                : (pending.isMCP ? "puzzlepiece.extension" : "terminal"))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(isDestructive ? GlassTheme.statusRed : Color.primary)
            Text(pending.detail ?? L10n.tf("chat.confirm.detail", language, pending.toolName))
                .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
            if isDestructive {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(pending.destructiveWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.octagon.fill")
                            .font(.footnote.bold())
                            .foregroundStyle(GlassTheme.statusRed)
                    }
                    Text(L10n.t("chat.confirm.destructiveNote", language))
                        .font(.footnote)
                        .foregroundStyle(GlassTheme.statusRed)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(GlassTheme.statusRed.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(GlassTheme.statusRed.opacity(0.55), lineWidth: 1))
            }
            ScrollView {
                AISelectableText(text: pending.command, font: AIFont.monoCallout(),
                                 color: UIColor.white.withAlphaComponent(0.92))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxHeight: commandMaxHeight)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.07, green: 0.07, blue: 0.12)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isDestructive ? GlassTheme.statusRed.opacity(0.7) : Color.clear, lineWidth: 1.5))
            HStack(spacing: 8) {
                AICopyButton(text: pending.command, label: L10n.t(pending.isMCP ? "chat.confirm.copyParams" : "chat.confirm.copyCommand", language))
                Spacer()
            }
            AdaptiveButtonPair(spacing: 10) {
                Button(role: .cancel) {
                    onResolve(false)
                } label: {
                    Text(L10n.t("chat.confirm.reject", language))
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.glass)
            } second: {
                if isDestructive && !armed {
                    Button {
                        armed = true
                    } label: {
                        Text(L10n.t("chat.confirm.understood", language))
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    // 实色底保证白字对比：橙 5.02:1、红 6.47:1、深蓝 6.87:1
                    .buttonStyle(SolidCapsuleButtonStyle(fill: GlassTheme.solidOrange,
                                                         foreground: .white))
                } else {
                    Button(role: isDestructive ? .destructive : nil) {
                        onResolve(true)
                    } label: {
                        Text(L10n.t(isDestructive
                             ? (pending.isMCP ? "chat.confirm.againMCP" : "chat.confirm.againCommand")
                             : (pending.isMCP ? "chat.confirm.call" : "chat.confirm.execute"), language))
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(SolidCapsuleButtonStyle(
                        fill: isDestructive ? GlassTheme.solidRed : GlassTheme.deployBlue,
                        foreground: .white))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(GlassTheme.pagePadding)
        .glassPage()
    }
}
