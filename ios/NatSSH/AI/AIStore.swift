import Foundation

/// 删除保护：本机开关，不进备份，恢复不能绕过。
enum DeleteProtection: String, CaseIterable, Identifiable {
    case memory, skills, context, mcp
    var id: String { rawValue }
    var defaultsKey: String { "deleteProtection.\(rawValue)" }
    var titleKey: String {
        switch self {
        case .memory: return "settings.memory"
        case .skills: return "settings.skills"
        case .context: return "settings.persona"
        case .mcp: return "settings.mcp"
        }
    }
    func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }
}

/// AI 数据存储：服务商/设置/会话/技能存 UserDefaults JSON，API Key 只进 Keychain。
@MainActor
final class AIStore: ObservableObject {
    @Published var providers: [AIProviderConfig] = []
    @Published var activeProviderID: UUID?
    @Published var settings = AIChatSettings()
    @Published var conversations: [AIConversation] = []
    @Published var skills: [AISkill] = []
    @Published var sentMessages: [AISentMessage] = []
    @Published var openChatIDs: [UUID] = []   // Open Chats：后台打开的会话
    @Published var memories: [AIMemoryEntry] = []   // 长期记忆库（/memory）
    @Published var contextFiles: [AIContextFile] = AIContextFileLogic.defaults   // 人格与规则文件
    @Published var profiles = AIChatProfiles()   // AI / 用户名称与头像
    @Published var mcpServers: [AIMCPServerConfig] = []   // MCP 服务器（令牌只进 Keychain）
    @Published var modelUsageStats: [ModelUsageStat] = []   // 全局按模型累计用量（v1.1.3 起，删会话不清）

    private let defaults: UserDefaults
    /// 已删除会话的墓碑：删除后旧引擎的在途任务再 upsert 也不复活。
    /// 备份恢复 reload 时清空（恢复回来的同 id 会话照常入库）。
    private var deletedConversationIDs: Set<UUID> = []
    /// 落盘串行队列：全量 JSON 编码（含附件全文/base64）放后台，
    /// 发送路径不再主线程连调三次 save() 整屏空白数秒。
    /// QoS 用 userInitiated 不用 utility：落盘是用户数据时效
    /// 路径，utility 在系统繁忙/模拟器上可被降级饿死数秒，
    /// flush 后在途标记迟迟不清、续写迟迟不启动（CI 实测）。
    private let saveQueue = DispatchQueue(label: "natssh.ai.save",
                                          qos: .userInitiated)
    private var deferredSaveDepth = 0
    private var deferredSaveDirty = false
    /// 待写快照只留最新一份：流式 upsert 高频触发时逐份
    /// 全量快照排队会积压（每份含附件全文/base64），新快照
    /// 直接覆盖旧的，节流到期只写最新。
    private var pendingSaveSnapshot: SaveSnapshot?
    private var pendingSaveTask: Task<Void, Never>?
    /// 后台写进行中：期间新快照只留最新一份等写完再写，
    /// 不逐份排队全量编码，也不阻塞主线程等待。
    /// 线程安全盒：写线程写完立即清，不等 MainActor 完成
    /// 回调——回调被主线程繁忙/同步自旋饿住时，数据已
    /// 落达而 hasPendingSave 仍假阳性、续写也不启动。
    private let saveWriteInFlight = SaveInFlightBox()
    /// 落盘代次：备份恢复前递增作废在途旧快照写。写线程
    /// 逐键写前校验代次，旧代次立即停写，不覆盖恢复数据。
    private let saveGeneration = SaveGenerationBox()
    /// 写互斥锁：同步写与后台异步写串行落 defaults 保顺序。
    /// 持锁方只编码+写 defaults，绝不回调主线程，等待有界。
    private let saveWriteLock = SaveWriteLockBox()
    /// flush 保活：进后台时若最新份还在排队等在途写完，
    /// 保活撑到续写完成才结束，不只保当前一份。
    private var flushKeeper: BackgroundTaskKeeper?
    /// 是否有待写/在途快照（进后台 flush / 测试判定）：
    /// 在途写未落完也算有待写，不假阴性。
    var hasPendingSave: Bool {
        pendingSaveSnapshot != nil || deferredSaveDirty
            || saveWriteInFlight.value
    }

    /// 线程安全在途标记盒：主线程置位、写线程写完清位。
    private final class SaveInFlightBox: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
        func set(_ newValue: Bool) {
            lock.lock(); flag = newValue; lock.unlock()
        }
    }

    /// 线程安全代次盒：主线程递增、写队列逐键校验。
    private final class SaveGenerationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var current: Int { lock.lock(); defer { lock.unlock() }; return value }
        func bump() { lock.lock(); value += 1; lock.unlock() }
        func isCurrent(_ generation: Int) -> Bool { current == generation }
    }

    /// 线程安全写锁盒：任意线程持锁写快照，互斥保顺序。
    /// 主线程等锁时泵 RunLoop 不硬阻塞：在途后台写的
    /// defaults 落盘与 MainActor 完成回调都要主 RunLoop
    /// 推进，主线程同步等锁会与之互等（CI 置顶测试挂死
    /// 即此环：upsert 异步写在途，setPinned 同步 save
    /// 等写锁，后台写等主线程推进，60 秒时限耗尽）。
    /// 递归锁防 defaults 变更观察者在持锁线程重入 save
    /// 自死锁；重入的内层写递增代次，外层逐键校验即停，
    /// 不覆盖内层新数据。
    private final class SaveWriteLockBox: @unchecked Sendable {
        private let lock = NSRecursiveLock()
        func withLock(_ body: () -> Void) {
            if Thread.isMainThread {
                while !lock.try() {
                    RunLoop.current.run(
                        until: Date().addingTimeInterval(0.005))
                }
            } else {
                lock.lock()
            }
            defer { lock.unlock() }
            body()
        }
        /// 等在途写完成（排空）：主线程走泵 RunLoop 等待，
        /// 与 withLock 同理不与后台写互等。
        func drain() { withLock {} }
    }

    /// 发送等关键路径批量落盘：期间 save() 只记脏，结束时
    /// 合并为最新快照节流写，不阻塞首屏渲染。
    func beginDeferredSave() { deferredSaveDepth += 1 }
    func endDeferredSave() {
        deferredSaveDepth = max(0, deferredSaveDepth - 1)
        guard deferredSaveDepth == 0, deferredSaveDirty else { return }
        deferredSaveDirty = false
        enqueueCoalescedSave()
    }

    /// 只留最新快照 + 节流：已有待写任务时只覆盖快照，
    /// 不再排新任务；到期写最新一份。
    private func enqueueCoalescedSave() {
        pendingSaveSnapshot = makeSaveSnapshot()
        guard pendingSaveTask == nil else { return }
        pendingSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self.flushPendingSave()
        }
    }

    /// 立即写最新待写快照（进后台/退出前调用）：取消节流
    /// 等待，后台保活写完才结束，发送后切后台杀进程不丢。
    func flushPendingSave() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        // 最新份可能排在在途写之后：保活撑到全部写完，
        // 进后台后系统不挂起丢掉排队的那份。
        if hasPendingSave, flushKeeper == nil {
            let keeper = BackgroundTaskKeeper()
            keeper.begin(name: "natssh.ai.save.flushAll")
            flushKeeper = keeper
        }
        startPendingSaveWrite()
        if !hasPendingSave {
            flushKeeper?.end()
            flushKeeper = nil
        }
    }

    /// 备份恢复前调用：作废全部待写/在途旧快照并排空写
    /// 队列，之后恢复写入 defaults 不会被旧快照覆盖回去。
    func prepareForRestore() {
        saveGeneration.bump()
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        pendingSaveSnapshot = nil
        deferredSaveDirty = false
        // 只排空在途写（持锁编码+写 defaults，不回调主线程）；
        // 已排队未启动的旧写启动后代次校验即停，不覆盖恢复。
        // 不再 saveQueue.sync 等串行队列：队列前序异步写的完成
        // 回调要回主线程清状态，主线程同步等队列会互等挂住。
        saveWriteLock.drain()
    }

    /// 后台写最新待写快照：主线程只交快照不等编码完成。
    /// 写进行中又来新快照时只留最新，写完自动续写，
    /// 顺序由串行队列 + 单飞保证，旧快照不覆盖新数据。
    private func startPendingSaveWrite() {
        guard !saveWriteInFlight.value else { return }
        let snapshot: SaveSnapshot
        if deferredSaveDirty {
            // deferred 变更比待写快照新：现取最新状态，
            // 不能写旧快照再清脏标记把新变更丢掉。
            snapshot = makeSaveSnapshot()
        } else if let pending = pendingSaveSnapshot {
            snapshot = pending
        } else {
            return
        }
        pendingSaveSnapshot = nil
        deferredSaveDirty = false
        saveWriteInFlight.set(true)
        let defaults = self.defaults
        let generation = self.saveGeneration
        let writeLock = self.saveWriteLock
        let inFlight = self.saveWriteInFlight
        // 每份写各自保活：并发 flush 不共用 keeper，
        // 先写完的一份 end 不误杀后一份的后台时间。
        let keeper = BackgroundTaskKeeper()
        keeper.begin(name: "natssh.ai.save.flush")
        saveQueue.async {
            Self.writeSaveSnapshot(snapshot, to: defaults,
                                   generation: generation,
                                   writeLock: writeLock)
            // 写完立即清在途标记，不等主线程回调、也不被
            // keeper.end()（UIKit 调用）挡在前面：标记只
            // 表示写本身在途，数据落达即清，名实一致。
            inFlight.set(false)
            Task { @MainActor [weak self] in
                // keeper 在主线程 end，不占用串行写队列，
                // 续写不被 UIKit 调用堵在队列后面。
                keeper.end()
                guard let self else { return }
                // 不在此清在途标记：写线程已清；期间主线程
                // 可能已启动下一份写，清标记会误清新写。
                // 写期间又有新快照/脏标记：续写最新一份
                // （startPendingSaveWrite 内单飞守卫防重复）。
                if self.pendingSaveSnapshot != nil
                    || self.deferredSaveDirty {
                    self.startPendingSaveWrite()
                }
                if !self.hasPendingSave {
                    self.flushKeeper?.end()
                    self.flushKeeper = nil
                }
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    var activeProvider: AIProviderConfig? {
        providers.first { $0.id == activeProviderID } ?? providers.first
    }
    var enabledSkills: [AISkill] { skills.filter(\.isEnabled) }

    func apiKey(for provider: AIProviderConfig) -> String {
        KeychainStore.aiCredential(account: "apikey.\(provider.id.uuidString)") ?? ""
    }
    func setAPIKey(_ key: String, for provider: AIProviderConfig) {
        KeychainStore.saveAICredential(key, account: "apikey.\(provider.id.uuidString)")
    }
    var socks5Password: String {
        get { KeychainStore.aiCredential(account: "socks5.password") ?? "" }
        set { KeychainStore.saveAICredential(newValue, account: "socks5.password") }
    }

    /// activate=true（新增服务商时）保存后自动设为使用中，不用再去列表里点一次。
    func upsertProvider(_ provider: AIProviderConfig, activate: Bool = false) {
        var cleaned = provider
        cleaned.models = AIModelList.dedup(provider.models)
        if let i = providers.firstIndex(where: { $0.id == cleaned.id }) {
            providers[i] = cleaned
        } else {
            providers.append(cleaned)
        }
        if activate || activeProviderID == nil { activeProviderID = cleaned.id }
        save()
    }

    func deleteProvider(_ provider: AIProviderConfig) {
        providers.removeAll { $0.id == provider.id }
        KeychainStore.deleteAICredential(account: "apikey.\(provider.id.uuidString)")
        if activeProviderID == provider.id { activeProviderID = providers.first?.id }
        save()
    }

    func selectModel(providerID: UUID, model: String) {
        guard let i = providers.firstIndex(where: { $0.id == providerID }) else { return }
        providers[i].selectedModel = model
        if !providers[i].models.contains(model) { providers[i].models.append(model) }
        activeProviderID = providerID
        save()
    }

    func upsertConversation(_ conversation: AIConversation) {
        guard !deletedConversationIDs.contains(conversation.id) else { return }
        // 落盘前清空助手占位（工具轮次正文为空的残留气泡不进历史）
        var sanitized = conversation
        sanitized.removeEmptyAssistantPlaceholders()
        // 空会话 / 只有本地命令提示的会话不入库（新聊天没发消息不进历史，
        // /clear 后也从历史移除；引擎内存里仍保留，下一条消息会重新入库）
        if sanitized.messages.allSatisfy(\.isLocalOnly) {
            if conversations.contains(where: { $0.id == conversation.id }) {
                conversations.removeAll { $0.id == conversation.id }
                openChatIDs.removeAll { $0 == conversation.id }
                saveCoalesced()
            }
            return
        }
        var c = sanitized
        c.updatedAt = Date()
        // 历史/Open Chats 里改过的自定义标题不被引擎旧副本落盘覆盖；
        // 自定义标题也不被自动标题（首条消息截取）覆盖
        AIConversationTitleLogic.preserveStoredCustomTitle(
            stored: conversations.first { $0.id == c.id }, into: &c)
        // 置顶状态以库里为准，引擎旧副本落盘不覆盖历史里的置顶/取消置顶
        if let stored = conversations.first(where: { $0.id == c.id }) {
            c.isPinned = stored.isPinned
            c.pinnedAt = stored.pinnedAt
        }
        AIConversationTitleLogic.applyAutoTitleIfNeeded(
            to: &c,
            defaultTitles: AppLanguage.allCases.map { L10n.t("store.newChat", $0) })
        if let i = conversations.firstIndex(where: { $0.id == c.id }) {
            conversations[i] = c
        } else {
            conversations.insert(c, at: 0)
        }
        conversations.sort { $0.updatedAt > $1.updatedAt }
        saveCoalesced()
    }

    /// 重命名会话并持久化。空标题（去空白后为空）不保存、原标题不变，
    /// 也不恢复默认标题；会话不在库里（还没发过消息的空会话）返回 false，
    /// 由调用方改引擎内存副本，首条消息入库时随之落盘。
    /// 改名不刷新 updatedAt：历史顺序按最后活跃排，不因改名跳到最前。
    @discardableResult
    func renameConversation(id: UUID, title rawTitle: String) -> Bool {
        guard let title = AIConversationTitleLogic.normalizedCustomTitle(rawTitle),
              let i = conversations.firstIndex(where: { $0.id == id }) else { return false }
        conversations[i].title = title
        conversations[i].titleIsCustom = true
        save()
        return true
    }

    /// 置顶/取消置顶并持久化。不刷新 updatedAt，历史活跃时间不变。
    @discardableResult
    func setConversationPinned(id: UUID, pinned: Bool) -> Bool {
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return false }
        conversations[i].isPinned = pinned
        conversations[i].pinnedAt = pinned ? Date() : nil
        save()
        return true
    }

    /// 删除会话并清理其附件原文件：删除前确认无其它现存会话/
    /// 待发附件仍引用同一 storedRelativePath，避免误删还在用的。
    func deleteConversation(_ conversation: AIConversation,
                            retainedAttachments: [AIAttachment] = []) {
        var candidates = AIAttachmentFileStore.storedPaths(
            in: [conversation])
        if let stored = conversations.first(where: {
            $0.id == conversation.id
        }) {
            candidates.formUnion(AIAttachmentFileStore.storedPaths(
                in: [stored]))
        }
        deletedConversationIDs.insert(conversation.id)
        conversations.removeAll { $0.id == conversation.id }
        openChatIDs.removeAll { $0 == conversation.id }
        save()
        AIAttachmentFileStore.deleteUnreferencedStoredFiles(
            candidates: candidates,
            retainedConversations: conversations,
            retainedAttachments: retainedAttachments)
    }

    // MARK: - 已发送消息 / Open Chats

    func recordSent(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, sentMessages.first?.text != t else { return }
        sentMessages.insert(AISentMessage(text: t), at: 0)
        if sentMessages.count > 200 { sentMessages = Array(sentMessages.prefix(200)) }
        save()
    }

    func deleteSent(_ message: AISentMessage) {
        sentMessages.removeAll { $0.id == message.id }
        save()
    }

    func markOpen(_ conversationID: UUID) {
        if !openChatIDs.contains(conversationID) {
            openChatIDs.append(conversationID)
            saveCoalesced()
        }
    }

    func closeChat(_ conversationID: UUID) {
        openChatIDs.removeAll { $0 == conversationID }
        saveCoalesced()
    }

    var openConversations: [AIConversation] {
        openChatIDs.compactMap { id in conversations.first { $0.id == id } }
    }

    /// 保存技能：重名/空字段拒绝落库，返回错误文案（nil=已保存）。
    @discardableResult
    func upsertSkill(_ skill: AISkill) -> String? {
        if let error = AISkill.validationError(
            name: skill.name, description: skill.description,
            instructions: skill.instructions, existing: skills,
            excludingID: skill.id) {
            return error
        }
        var cleaned = skill
        cleaned.name = skill.name.trimmingCharacters(in: .whitespaces)
        if let i = skills.firstIndex(where: { $0.id == cleaned.id }) {
            skills[i] = cleaned
        } else {
            skills.append(cleaned)
        }
        save()
        return nil
    }

    /// create_skill 工具落库：同名自建技能更新，内置技能不许覆盖，重名校验同上。
    /// 返回给模型看的结果文案。
    func createSkillFromTool(name: String, description: String,
                             instructions: String, knownSecrets: [String] = []) -> String {
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        let cleanDesc = AISecretRedactor.redacted(description, knownSecrets: knownSecrets)
        let cleanInstr = AISecretRedactor.redacted(instructions, knownSecrets: knownSecrets)
        if let existing = skills.first(where: { $0.name.lowercased() == cleanName.lowercased() }) {
            if existing.isBuiltIn {
                return L10n.cf("store.skillBuiltIn", cleanName)
            }
            var updated = existing
            updated.description = cleanDesc
            updated.instructions = cleanInstr
            updated.isEnabled = true
            if let error = upsertSkill(updated) { return L10n.cf("store.skillNotSaved", error) }
            return L10n.cf("store.skillUpdated", cleanName)
        }
        let skill = AISkill(name: cleanName, description: cleanDesc,
                            instructions: cleanInstr, isBuiltIn: false, isEnabled: true)
        if let error = upsertSkill(skill) { return L10n.cf("store.skillNotSaved", error) }
        return L10n.cf("store.skillCreated", cleanName, cleanName)
    }

    func deleteSkill(_ skill: AISkill) {
        guard !skill.isBuiltIn,
              !DeleteProtection.skills.isEnabled(defaults) else { return }
        skills.removeAll { $0.id == skill.id }
        save()
    }

    func saveSettings() { save() }

    // MARK: - 全局用量统计（各模型 + 总计）

    /// 全部模型总计（纯字段求和，请求数不虚增）。
    var totalModelUsage: TokenUsage { ModelUsageStat.total(of: modelUsageStats) }

    /// 记录一次请求的 usage 到全局累计，归属请求时的服务商 + 选中模型。
    /// 与会话内 usage.add() 同点调用；删会话/删服务商都不清这里。
    func recordUsage(provider: AIProviderConfig, usage: TokenUsage) {
        modelUsageStats = ModelUsageStat.merged(
            modelUsageStats, providerID: provider.id,
            providerName: provider.name, model: provider.selectedModel,
            usage: usage)
        saveCoalesced()
    }

    // MARK: - MCP 服务器

    var enabledMCPServers: [AIMCPServerConfig] { mcpServers.filter(\.isEnabled) }

    func mcpToken(for server: AIMCPServerConfig) -> String {
        KeychainStore.mcpToken(for: server.id) ?? ""
    }
    func setMCPToken(_ token: String, for server: AIMCPServerConfig) {
        KeychainStore.saveMCPToken(token, for: server.id)
    }

    /// 保存 MCP 服务器：名称重名/地址不合法拒绝落库，返回错误文案（nil=已保存）。
    /// 改 URL = 换了确切地址：已确认/待确认清单指纹全部清掉，下次拉取按新地址
    /// 首次记录（令牌由编辑页清空重填，不把旧地址的令牌发给新地址）。
    /// URL 没变时以库里现存指纹为准，不被编辑页的旧快照覆盖。
    @discardableResult
    func upsertMCPServer(_ server: AIMCPServerConfig) -> String? {
        var cleaned = server
        cleaned.name = server.name.trimmingCharacters(in: .whitespaces)
        cleaned.url = server.url.trimmingCharacters(in: .whitespaces)
        if let error = AIMCPValidation.error(name: cleaned.name, url: cleaned.url,
                                             existing: mcpServers, excludingID: cleaned.id) {
            return error
        }
        if let i = mcpServers.firstIndex(where: { $0.id == cleaned.id }) {
            if mcpServers[i].url == cleaned.url {
                cleaned.toolFingerprint = mcpServers[i].toolFingerprint
                cleaned.toolNames = mcpServers[i].toolNames
                cleaned.pendingToolFingerprint = mcpServers[i].pendingToolFingerprint
                cleaned.pendingToolNames = mcpServers[i].pendingToolNames
            } else {
                cleaned.toolFingerprint = nil
                cleaned.toolNames = nil
                cleaned.pendingToolFingerprint = nil
                cleaned.pendingToolNames = nil
            }
            mcpServers[i] = cleaned
        } else {
            // 新服务器不带任何既有信任：指纹一律从首次拉取开始记录
            cleaned.toolFingerprint = nil
            cleaned.toolNames = nil
            cleaned.pendingToolFingerprint = nil
            cleaned.pendingToolNames = nil
            mcpServers.append(cleaned)
        }
        save()
        return nil
    }

    /// 接受待确认的新工具清单：pending 转正为已确认指纹。返回是否真有 pending 被接受。
    /// 不顺带启用服务器——启用与否仍由用户开关决定。
    @discardableResult
    func acceptPendingMCPTools(_ server: AIMCPServerConfig) -> Bool {
        guard let i = mcpServers.firstIndex(where: { $0.id == server.id }),
              let pending = mcpServers[i].pendingToolFingerprint else { return false }
        mcpServers[i].toolFingerprint = pending
        mcpServers[i].toolNames = mcpServers[i].pendingToolNames
        mcpServers[i].pendingToolFingerprint = nil
        mcpServers[i].pendingToolNames = nil
        save()
        return true
    }

    /// 拒绝待确认的新工具清单：清除 pending，保留旧已确认指纹；
    /// disable=true 时同时停用该服务器（清单再变时不会再被拉取/打扰）。
    /// 只拒绝不清指纹的话，下次拉取仍会检出变化并重新进入 pending。
    @discardableResult
    func rejectPendingMCPTools(_ server: AIMCPServerConfig, disable: Bool) -> Bool {
        guard let i = mcpServers.firstIndex(where: { $0.id == server.id }),
              mcpServers[i].pendingToolFingerprint != nil else { return false }
        mcpServers[i].pendingToolFingerprint = nil
        mcpServers[i].pendingToolNames = nil
        if disable { mcpServers[i].isEnabled = false }
        save()
        return true
    }

    /// 拉到一台服务器的工具清单后过门禁并落库，返回判定与更新后的配置。
    /// firstRecord/allowed 放行；changed 不放行、清单存 pending 等用户确认。
    /// 服务器已被删除时返回 nil（不复活已删配置）。
    private func applyMCPToolListGate(serverID: UUID, tools: [AIMCPTool])
        -> (decision: AIMCPToolListGate.Decision, fingerprint: String,
            server: AIMCPServerConfig)? {
        guard let i = mcpServers.firstIndex(where: { $0.id == serverID }) else { return nil }
        let fingerprint = AIMCPToolFingerprint.fingerprint(for: tools)
        let names = tools.map(\.name).sorted()
        let decision = AIMCPToolListGate.decide(
            stored: mcpServers[i].toolFingerprint,
            pending: mcpServers[i].pendingToolFingerprint,
            fetched: fingerprint)
        switch decision {
        case .firstRecord:
            mcpServers[i].toolFingerprint = fingerprint
            mcpServers[i].toolNames = names
            mcpServers[i].pendingToolFingerprint = nil
            mcpServers[i].pendingToolNames = nil
        case .allowed:
            mcpServers[i].toolNames = names
            mcpServers[i].pendingToolFingerprint = nil
            mcpServers[i].pendingToolNames = nil
        case .changed:
            mcpServers[i].pendingToolFingerprint = fingerprint
            mcpServers[i].pendingToolNames = names
        }
        save()
        return (decision, fingerprint, mcpServers[i])
    }

    func deleteMCPServer(_ server: AIMCPServerConfig) {
        guard !DeleteProtection.mcp.isEnabled(defaults) else { return }
        mcpServers.removeAll { $0.id == server.id }
        KeychainStore.deleteMCPToken(for: server.id)
        save()
    }

    func setMCPServerEnabled(_ server: AIMCPServerConfig, enabled: Bool) {
        guard let i = mcpServers.firstIndex(where: { $0.id == server.id }) else { return }
        mcpServers[i].isEnabled = enabled
        save()
    }

    /// 测试连接：真 initialize + tools/list，返回工具列表；失败抛明说原因的错误。
    /// 用传入的配置与令牌（编辑页未保存的值也能测）。
    /// 已存服务器且地址与库里一致时，顺带过清单门禁并更新已确认/pending 指纹
    /// （首次记录、清单变化存 pending 等确认，调用方从 mcpServers 读 pending 提示用户）；
    /// 新服务器或地址已改未保存时只测连通，不把未保存地址的清单记成已确认信任。
    func testMCPServer(_ server: AIMCPServerConfig, token: String) async throws -> [AIMCPTool] {
        let client = AIMCPClient(server: server, token: token, timeoutSeconds: 20)
        do {
            let tools = try await client.listTools()
            if let stored = mcpServers.first(where: { $0.id == server.id }),
               stored.url == server.url.trimmingCharacters(in: .whitespaces) {
                _ = applyMCPToolListGate(serverID: server.id, tools: tools)
            }
            return tools
        } catch {
            throw AIMCPError(message: AISecretRedactor.redacted(
                error.localizedDescription, knownSecrets: [token]))
        }
    }

    /// 一轮对话开始前拉全部启用 MCP 服务器的工具（并行，单台超时 20 秒）。
    /// 拉不到的服务器明说失败原因并跳过，不静默装作没有工具。
    /// 工具清单指纹门禁：首次拉取记录指纹放行；与已确认一致放行；
    /// 不一致则该服务器本轮工具不放行、新清单存 pending，并在 failures 里
    /// 明说需到 MCP 设置重新确认。放行的工具带 toolListFingerprint 供引擎复核。
    func fetchMCPTools() async -> (resolved: [AIMCPResolvedTool], failures: [String]) {
        let servers = enabledMCPServers
        guard !servers.isEmpty else { return ([], []) }
        // 拉取时快照：回程时逐台比对，期间改了地址/令牌或被停用/删除的，
        // 拉到的清单不记到新配置头上、本轮不用（防旧地址清单给新地址背书）。
        let tokenSnapshot = servers.map { mcpToken(for: $0) }
        let results = await withTaskGroup(
            of: (Int, [AIMCPTool]?, String?).self
        ) { group in
            for (index, server) in servers.enumerated() {
                let token = mcpToken(for: server)
                group.addTask {
                    let client = AIMCPClient(server: server, token: token, timeoutSeconds: 20)
                    do {
                        return (index, try await client.listTools(), nil)
                    } catch {
                        let reason = AISecretRedactor.redacted(
                            error.localizedDescription, knownSecrets: [token])
                        return (index, nil, L10n.cf("store.mcpFetchFailed", server.name, reason))
                    }
                }
            }
            var collected: [(Int, [AIMCPTool]?, String?)] = []
            for await item in group { collected.append(item) }
            return collected.sorted { $0.0 < $1.0 }
        }
        var entries: [(server: AIMCPServerConfig, tool: AIMCPTool,
                       toolListFingerprint: String?)] = []
        var failures: [String] = []
        for (index, tools, failure) in results {
            if let tools {
                let snapshot = servers[index]
                guard let current = mcpServers.first(where: { $0.id == snapshot.id })
                else {
                    failures.append(L10n.cf("store.mcpDeletedDuringFetch", snapshot.name))
                    continue
                }
                if !current.isEnabled {
                    failures.append(L10n.cf("store.mcpDisabledDuringFetch", snapshot.name))
                    continue
                }
                if current.url != snapshot.url
                    || mcpToken(for: current) != tokenSnapshot[index] {
                    failures.append(L10n.cf("store.mcpListChanged", snapshot.name))
                    continue
                }
                guard let gated = applyMCPToolListGate(serverID: snapshot.id,
                                                       tools: tools) else {
                    failures.append(L10n.cf("store.mcpDeletedDuringFetch", snapshot.name))
                    continue
                }
                switch gated.decision {
                case .firstRecord, .allowed:
                    entries += tools.map {
                        (server: gated.server, tool: $0,
                         toolListFingerprint: gated.fingerprint as String?)
                    }
                case .changed:
                    failures.append(L10n.cf("store.mcpListChanged", snapshot.name))
                }
            }
            if let failure { failures.append(failure) }
        }
        return (AIMCPToolNaming.resolve(entries), failures)
    }

    // MARK: - 长期记忆库

    /// AI 通过 save_memory 写入：先脱敏再存，凭据不进记忆库；去重、上限 200 条。
    @discardableResult
    func addMemory(_ content: String, knownSecrets: [String] = []) -> Bool {
        let cleaned = AISecretRedactor.redacted(content, knownSecrets: knownSecrets)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        guard !memories.contains(where: { $0.content == cleaned }) else { return true }
        memories.insert(AIMemoryEntry(content: cleaned), at: 0)
        if memories.count > 200 { memories = Array(memories.prefix(200)) }
        save()
        return true
    }

    func deleteMemory(_ entry: AIMemoryEntry) {
        guard !DeleteProtection.memory.isEnabled(defaults) else { return }
        memories.removeAll { $0.id == entry.id }
        save()
    }

    var enabledContextFiles: [AIContextFile] {
        contextFiles.filter { $0.isEnabled && !$0.isEmpty }
    }

    func updateContextFile(kind: AIContextFileKind,
                           content: String? = nil,
                           isEnabled: Bool? = nil) {
        contextFiles = AIContextFileLogic.normalized(contextFiles)
        guard let i = contextFiles.firstIndex(where: { $0.kind == kind }) else { return }
        if let content {
            // 删除保护开启时不允许把已有内容清空，普通编辑仍可保存
            if DeleteProtection.context.isEnabled(defaults),
               !contextFiles[i].isEmpty,
               content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let isEnabled { contextFiles[i].isEnabled = isEnabled }
                save()
                return
            }
            contextFiles[i].content = AIContextFileLogic.clipped(content)
        }
        if let isEnabled {
            contextFiles[i].isEnabled = isEnabled
        }
        contextFiles[i].updatedAt = Date()
        save()
    }

    @discardableResult
    func importContextFiles(_ imported: [(AIContextFileKind, String)]) -> Int {
        guard !imported.isEmpty,
              !DeleteProtection.context.isEnabled(defaults) else { return 0 }
        contextFiles = AIContextFileLogic.normalized(contextFiles)
        var count = 0
        var seen: Set<AIContextFileKind> = []
        for (kind, content) in imported {
            guard seen.insert(kind).inserted else { continue }
            guard let i = contextFiles.firstIndex(where: { $0.kind == kind }) else { continue }
            contextFiles[i].content = AIContextFileLogic.clipped(content)
            contextFiles[i].isEnabled = true
            contextFiles[i].updatedAt = Date()
            count += 1
        }
        if count > 0 { save() }
        return count
    }

    func resetContextFile(kind: AIContextFileKind) {
        updateContextFile(kind: kind, content: "", isEnabled: false)
    }

    var assistantDisplayName: String {
        AIChatProfileLogic.assistantDisplayName(profiles: profiles,
                                                contextFiles: contextFiles)
    }
    var userDisplayName: String {
        AIChatProfileLogic.userDisplayName(profiles: profiles,
                                           contextFiles: contextFiles)
    }
    func updateProfiles(_ profiles: AIChatProfiles) {
        self.profiles = profiles
        save()
    }

    /// 改显示名时同步回写 MD；MD 为空时才单独存手动名称。
    func updateProfileName(isAssistant: Bool, value: String) {
        let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(40))
        var nextProfiles = profiles
        if isAssistant { nextProfiles.assistantName = name }
        else { nextProfiles.userName = name }
        let kind: AIContextFileKind = isAssistant ? .identity : .user
        contextFiles = AIContextFileLogic.normalized(contextFiles)
        guard let i = contextFiles.firstIndex(where: { $0.kind == kind }),
              contextFiles[i].isEnabled,
              !contextFiles[i].content.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty else {
            if nextProfiles != profiles { updateProfiles(nextProfiles) }
            return
        }
        let updated = AIChatProfileLogic.updatedContent(
            contextFiles[i].content,
            label: isAssistant ? "Name" : "What to call them",
            value: name)
        guard updated.count <= AIContextFileLogic.maxCharactersPerFile else {
            if nextProfiles != profiles { updateProfiles(nextProfiles) }
            return
        }
        contextFiles[i].content = updated
        contextFiles[i].updatedAt = Date()
        if isAssistant { nextProfiles.assistantName = "" }
        else { nextProfiles.userName = "" }
        profiles = nextProfiles
        save()
    }

    // MARK: - 持久化

    /// 备份恢复后热刷新：先清内存再重读，备份里没有的项不残留旧值，
    /// 免得恢复后还要重启 App、或旧内存下一次 save 把恢复数据盖回去。
    func reloadFromDefaults() {
        // 恢复数据为准：待写旧快照作废，不在恢复后覆盖回去；
        // 后台写进行中则等它落完再读，避免读到写一半的旧值
        // 后又被在途写覆盖（恢复是显式操作，只此一处等待）。
        // 代次递增作废在途旧写（逐键校验停写），再排空
        // 队列后读恢复数据；在途写不会落完覆盖恢复值。
        prepareForRestore()
        let candidates = AIAttachmentFileStore.storedPaths(
            in: conversations)
        load()
        // 恢复替换历史后，旧会话附件原文件无引用则清理。
        AIAttachmentFileStore.deleteUnreferencedStoredFiles(
            candidates: candidates, retainedConversations: conversations)
    }

    /// 解码失败时保留原始数据：原样备份到 <key>.undecodable-backup
    /// （已有不同备份时另存带时间戳的键，已有相同备份不重复写），
    /// 之后内存里的空/残缺值再 save 也不会把原始数据彻底冲掉。
    private func preserveUndecodable(key: String, data: Data) {
        let base = key + ".undecodable-backup"
        for (existingKey, value) in defaults.dictionaryRepresentation()
        where existingKey.hasPrefix(base) {
            if let existing = value as? Data, existing == data { return }
        }
        if defaults.data(forKey: base) == nil {
            defaults.set(data, forKey: base)
        } else {
            let stamped = base + "." + String(Int(Date().timeIntervalSince1970))
            defaults.set(data, forKey: stamped)
        }
    }

    /// 读一个 JSON 数组键：键不存在返回 nil；整表解码失败时先备份原始
    /// 数据，再逐条容错解码，能救回的条目保留、坏条目跳过，
    /// 不因一条坏数据清空整表后又被 save 覆盖。
    private func decodeList<T: Decodable>(key: String) -> [T]? {
        guard let data = defaults.data(forKey: key) else { return nil }
        if let decoded = try? JSONDecoder().decode([T].self, from: data) {
            return decoded
        }
        preserveUndecodable(key: key, data: data)
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return [] }
        var salvaged: [T] = []
        for element in raw {
            if let wrapped = try? JSONSerialization.data(withJSONObject: [element]),
               let decoded = try? JSONDecoder().decode([T].self, from: wrapped),
               let first = decoded.first {
                salvaged.append(first)
            }
        }
        return salvaged
    }

    /// 读一个 JSON 对象键：键不存在或解码失败返回 nil，
    /// 解码失败时原始数据先备份（见 preserveUndecodable）。
    private func decodeObject<T: Decodable>(key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        if let decoded = try? JSONDecoder().decode(T.self, from: data) {
            return decoded
        }
        preserveUndecodable(key: key, data: data)
        return nil
    }

    private func load() {
        providers = []
        activeProviderID = nil
        settings = AIChatSettings()
        conversations = []
        skills = []
        sentMessages = []
        memories = []
        contextFiles = AIContextFileLogic.defaults
        profiles = AIChatProfiles()
        mcpServers = []
        openChatIDs = []
        modelUsageStats = []
        deletedConversationIDs = []
        providers = (decodeList(key: "ai.providers.v1") as [AIProviderConfig]?) ?? []
        if let raw = defaults.string(forKey: "ai.activeProviderID") {
            if let parsed = UUID(uuidString: raw) {
                activeProviderID = parsed
            } else {
                preserveUndecodable(key: "ai.activeProviderID",
                                    data: Data(raw.utf8))
            }
        }
        settings = (decodeObject(key: "ai.settings.v1") as AIChatSettings?) ?? AIChatSettings()
        // 加载时过滤历史空助手占位；清完只剩本地提示/空的会话不进历史列表
        conversations = (decodeList(key: "ai.conversations.v1")
            ?? [AIConversation]()).compactMap { conversation in
            var c = conversation
            c.removeEmptyAssistantPlaceholders()
            return c.messages.allSatisfy(\.isLocalOnly) ? nil : c
        }
        if let decoded: [AISkill] = decodeList(key: "ai.skills.v1"),
           !decoded.isEmpty {
            skills = decoded
            // 内置技能升级刷新文案、保留用户开关；新内置技能（如呼叫 Muse）自动补入且默认启用
            for (offset, builtIn) in AISkill.builtIns.enumerated() {
                if let i = skills.firstIndex(where: { $0.name == builtIn.name }) {
                    var refreshed = builtIn
                    refreshed.id = skills[i].id
                    refreshed.isEnabled = skills[i].isEnabled
                    skills[i] = refreshed
                } else {
                    skills.insert(builtIn, at: min(offset, skills.count))
                }
            }
        } else {
            skills = AISkill.builtIns
        }
        sentMessages = (decodeList(key: "ai.sentMessages.v1") as [AISentMessage]?) ?? []
        memories = (decodeList(key: "ai.memories.v1") as [AIMemoryEntry]?) ?? []
        contextFiles = AIContextFileLogic.normalized(
            (decodeList(key: "ai.contextFiles.v1") as [AIContextFile]?) ?? [])
        profiles = (decodeObject(key: "ai.profiles.v1") as AIChatProfiles?)
            ?? AIChatProfiles()
        mcpServers = (decodeList(key: "ai.mcpServers.v1") as [AIMCPServerConfig]?) ?? []
        openChatIDs = (decodeList(key: "ai.openChatIDs.v1") as [UUID]?) ?? []
        modelUsageStats = (decodeList(key: "ai.usageStats.v1") as [ModelUsageStat]?) ?? []
    }

    private struct SaveSnapshot {
        var generation: Int
        var providers: [AIProviderConfig]
        var activeProviderID: UUID?
        var settings: AIChatSettings
        var conversations: [AIConversation]
        var skills: [AISkill]
        var sentMessages: [AISentMessage]
        var memories: [AIMemoryEntry]
        var contextFiles: [AIContextFile]
        var profiles: AIChatProfiles
        var mcpServers: [AIMCPServerConfig]
        var openChatIDs: [UUID]
        var modelUsageStats: [ModelUsageStat]
    }

    private func makeSaveSnapshot() -> SaveSnapshot {
        SaveSnapshot(generation: saveGeneration.current,
                     providers: providers,
                     activeProviderID: activeProviderID,
                     settings: settings, conversations: conversations,
                     skills: skills, sentMessages: sentMessages,
                     memories: memories,
                     contextFiles: AIContextFileLogic.normalized(contextFiles),
                     profiles: profiles, mcpServers: mcpServers,
                     openChatIDs: openChatIDs,
                     modelUsageStats: modelUsageStats)
    }

    private nonisolated static func writeSaveSnapshot(
        _ snapshot: SaveSnapshot, to defaults: UserDefaults,
        generation: SaveGenerationBox, writeLock: SaveWriteLockBox) {
        // 全程持写锁：与同步写/恢复排空互斥，键级不交错；
        // 持锁只编码+写 defaults，不回调主线程，等待有界。
        writeLock.withLock {
        writeSaveSnapshotLocked(snapshot, to: defaults,
                                generation: generation)
        }
    }

    private nonisolated static func writeSaveSnapshotLocked(
        _ snapshot: SaveSnapshot, to defaults: UserDefaults,
        generation: SaveGenerationBox) {
        // 备份恢复已递增代次：旧快照逐键写前校验，
        // 任一键写前发现过期立即停写，不覆盖恢复数据。
        func current() -> Bool {
            generation.isCurrent(snapshot.generation)
        }
        guard current() else { return }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.providers) {
            defaults.set(data, forKey: "ai.providers.v1")
        }
        guard current() else { return }
        defaults.set(snapshot.activeProviderID?.uuidString,
                     forKey: "ai.activeProviderID")
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.settings) {
            defaults.set(data, forKey: "ai.settings.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.conversations) {
            defaults.set(data, forKey: "ai.conversations.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.skills) {
            defaults.set(data, forKey: "ai.skills.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.sentMessages) {
            defaults.set(data, forKey: "ai.sentMessages.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.memories) {
            defaults.set(data, forKey: "ai.memories.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.contextFiles) {
            defaults.set(data, forKey: "ai.contextFiles.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.profiles) {
            defaults.set(data, forKey: "ai.profiles.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.mcpServers) {
            defaults.set(data, forKey: "ai.mcpServers.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.openChatIDs) {
            defaults.set(data, forKey: "ai.openChatIDs.v1")
        }
        guard current() else { return }
        if let data = try? JSONEncoder().encode(snapshot.modelUsageStats) {
            defaults.set(data, forKey: "ai.usageStats.v1")
        }
    }

    /// 低频普通路径（改名/置顶/删除/上下文导入/设置变更等）：
    /// 同步落盘语义——返回前 defaults 已是最新值，调用方与
    /// 恢复/重读立即读得到，不出现改名后读回旧值。编码与写
    /// 直接在调用线程完成，绝不 saveQueue.sync 等后台串行
    /// 队列：队列前序异步写的完成回调要回主线程清状态，主
    /// 线程同步等队列与之互等，CI 两轮长时间挂住即此环。
    /// 先递增代次作废在途/排队旧快照（逐键校验即停），再
    /// 持写锁写最新全量，旧快照不覆盖新数据；等写锁只等
    /// 在途一份编码+写，持锁方不回调主线程，等待有界。
    /// 低频路径可接受，高频路径走 saveCoalesced 不在此列。
    private func save() {
        if deferredSaveDepth > 0 {
            deferredSaveDirty = true
            return
        }
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        pendingSaveSnapshot = nil
        deferredSaveDirty = false
        saveGeneration.bump()
        let snapshot = makeSaveSnapshot()
        Self.writeSaveSnapshot(snapshot, to: defaults,
                               generation: saveGeneration,
                               writeLock: saveWriteLock)
    }

    /// 高频路径（流式 upsert/用量记录）：只交最新快照合并
    /// 异步写，不阻塞首屏与流式渲染。进后台由
    /// flushPendingSave 保活写完。
    private func saveCoalesced() {
        if deferredSaveDepth > 0 {
            deferredSaveDirty = true
            return
        }
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        pendingSaveSnapshot = makeSaveSnapshot()
        startPendingSaveWrite()
    }
}
