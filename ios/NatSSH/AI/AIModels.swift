import Foundation

// MARK: - 服务商预设

enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
    case openAIOAuth, openAI, deepSeek, openRouter, siliconFlow, anthropic, zhipu, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .openAIOAuth: return "OpenAI (OAuth)"
        case .openAI: return "OpenAI"
        case .deepSeek: return "DeepSeek"
        case .openRouter: return "OpenRouter"
        case .siliconFlow: return "SiliconFlow"
        case .anthropic: return "Anthropic"
        case .zhipu: return "Zhipu GLM"
        case .custom: return L10n.c("model.customProvider")
        }
    }
    var defaultBaseURL: String {
        switch self {
        case .openAIOAuth, .openAI: return "https://api.openai.com/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .siliconFlow: return "https://api.siliconflow.cn/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .custom: return "https://"
        }
    }
    var defaultModels: [String] {
        switch self {
        case .openAIOAuth, .openAI: return ["gpt-4o", "gpt-4o-mini"]
        case .deepSeek: return ["deepseek-chat", "deepseek-reasoner"]
        case .openRouter: return ["openai/gpt-4o-mini"]
        case .siliconFlow: return ["deepseek-ai/DeepSeek-V3"]
        case .anthropic: return ["claude-sonnet-4-5", "claude-haiku-4-5"]
        case .zhipu: return ["glm-4-plus", "glm-4-flash"]
        case .custom: return []
        }
    }
    var isAnthropicProtocol: Bool { self == .anthropic }
    var isOAuth: Bool { self == .openAIOAuth }
    var defaultProtocol: AIProtocolKind { self == .anthropic ? .anthropicMessages : .openAIChat }
}

enum AIProtocolKind: String, Codable, CaseIterable, Identifiable {
    case openAIChat, openAIResponses, anthropicMessages
    var id: String { rawValue }
    var title: String {
        switch self {
        case .openAIChat: return "OpenAI Chat Completions"
        case .openAIResponses: return "OpenAI Responses"
        case .anthropicMessages: return "Anthropic Messages"
        }
    }
    var chatEndpointPath: String {
        switch self {
        case .openAIChat: return "chat/completions"
        case .openAIResponses: return "responses"
        case .anthropicMessages: return "messages"
        }
    }
}

struct AIProviderConfig: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var kind: AIProviderKind
    var name: String
    var baseURL: String
    var models: [String]
    var selectedModel: String
    var protocolKind: AIProtocolKind = .openAIChat
    /// 本服务商单独 User Agent。空 = 用聊天设置全局 UA（再空 = App 默认）。
    /// 随服务商配置存本机并进备份（ai.providers.v1 已在备份白名单）。
    var customUserAgent: String = ""

    /// 实际发送的 UA：服务商单独 > 全局自定义 > App 默认。
    func effectiveUserAgent(settings: AIChatSettings, appVersion: String) -> String {
        let own = customUserAgent.trimmingCharacters(in: .whitespaces)
        if !own.isEmpty { return own }
        if settings.userAgentMode == "自定义" {
            let global = settings.customUserAgent.trimmingCharacters(in: .whitespaces)
            if !global.isEmpty { return global }
        }
        return "NatSSH/\(appVersion) (iOS)"
    }

    static func preset(_ kind: AIProviderKind) -> AIProviderConfig {
        AIProviderConfig(kind: kind, name: kind.title, baseURL: kind.defaultBaseURL,
                         models: kind.defaultModels, selectedModel: kind.defaultModels.first ?? "",
                         protocolKind: kind.defaultProtocol)
    }
    /// 拼接口地址：baseURL 已带 /v1 等路径时直接接 endpoint。
    var chatEndpointPreview: String { endpoint(protocolKind.chatEndpointPath)?.absoluteString ?? baseURL }
    func endpoint(_ path: String) -> URL? {
        let base = baseURL.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: base + "/" + path)
    }
}

extension AIProviderConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(AIProviderKind.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? kind.title
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? kind.defaultBaseURL
        models = try c.decodeIfPresent([String].self, forKey: .models) ?? []
        selectedModel = try c.decodeIfPresent(String.self, forKey: .selectedModel) ?? ""
        protocolKind = try c.decodeIfPresent(AIProtocolKind.self, forKey: .protocolKind) ?? kind.defaultProtocol
        customUserAgent = try c.decodeIfPresent(String.self, forKey: .customUserAgent) ?? ""
    }
}

// MARK: - 聊天设置

enum AIReasoningEffort: String, Codable, CaseIterable, Identifiable {
    // minimal/xhigh/max 为旧档位，仅保留解码兼容，统一归并低/中/高
    case off, minimal, low, medium, high, xhigh, max
    var id: String { rawValue }
    /// 归并后的现行档位：minimal→低，xhigh/max→高
    var normalized: AIReasoningEffort {
        switch self {
        case .minimal: return .low
        case .xhigh, .max: return .high
        default: return self
        }
    }
    static let levels: [AIReasoningEffort] = [.low, .medium, .high]
    var title: String {
        switch normalized {
        case .off: return L10n.c("model.reasoning.off")
        case .low: return L10n.c("model.reasoning.low")
        case .medium: return L10n.c("model.reasoning.medium")
        case .high: return L10n.c("model.reasoning.high")
        default: return L10n.c("model.reasoning.medium")
        }
    }
    var apiValue: String? { normalized == .off ? nil : normalized.rawValue }
    /// Anthropic extended thinking 预算（token）；关闭为 nil。
    var anthropicThinkingBudget: Int? {
        switch normalized {
        case .off: return nil
        case .low: return 2048
        case .medium: return 4096
        case .high: return 8192
        default: return 4096
        }
    }
}

/// 命令确认策略：普通命令多久确认一次。破坏性命令永远标红二次确认，
/// 拦截名单永远拒绝，只读巡检永远不确认——这三条不随策略变。
enum AICommandConfirmMode: String, Codable, CaseIterable, Identifiable {
    case everyTime        // 每次确认
    case oncePerTurn      // 每轮对话确认一次（默认）
    case destructiveOnly  // 仅破坏性确认
    var id: String { rawValue }
    var title: String {
        switch self {
        case .everyTime: return L10n.c("model.confirm.everyTime")
        case .oncePerTurn: return L10n.c("model.confirm.oncePerTurn")
        case .destructiveOnly: return L10n.c("model.confirm.destructiveOnly")
        }
    }
    var detail: String {
        switch self {
        case .everyTime: return L10n.c("model.confirm.everyTimeDetail")
        case .oncePerTurn: return L10n.c("model.confirm.oncePerTurnDetail")
        case .destructiveOnly: return L10n.c("model.confirm.destructiveOnlyDetail")
        }
    }
}

/// 确认决策（纯逻辑，可单测）
enum AIConfirmPolicy {
    enum Decision: Equatable {
        case execute            // 直接执行
        case confirm            // 普通确认弹窗
        case confirmDestructive // 标红二次确认
    }

    static func decide(mode: AICommandConfirmMode,
                       isReadOnly: Bool,
                       isDestructive: Bool,
                       alreadyConfirmedThisTurn: Bool) -> Decision {
        if isDestructive { return .confirmDestructive }
        if isReadOnly { return .execute }
        switch mode {
        case .everyTime: return .confirm
        case .oncePerTurn: return alreadyConfirmedThisTurn ? .execute : .confirm
        case .destructiveOnly: return .execute
        }
    }
}

/// 回到底部浮钮可见性（纯逻辑，可单测）：不在底部、且用户正在滚动
/// （含停滚后约 1 秒的淡出窗口）才显示；思考/压缩运行中、屏幕静止
/// 时一律隐藏。距底部判定带滞回：离底超过 90 才算不在底部，
/// 回到 30 以内才算到底，中间距离保持原状态防闪烁。
/// 历史长会话分页窗口：打开只渲染最近 N 条，向上加载更早，
/// 避免全量 Markdown/附件同步渲染整屏空白数秒。
enum AIHistoryWindowLogic {
    static let initialLimit = 8
    /// 打开历史会话首帧只渲染最近几条：8 条里每条助手
    /// 消息都要同步做 Markdown 解析+行内富文本+UITextView
    /// 排版测量，首帧全做完才出画面是整屏空白数秒的
    /// 成本来源。首帧先出最近 3 条（够满一屏底部），
    /// 内容已显示后再后台预解析其余几条并扩到 initialLimit。
    static let openingFirstFrameLimit = 3
    static let pageSize = 16
    /// 当前窗口起始下标（suffix 窗口）
    static func startIndex(total: Int, limit: Int) -> Int {
        max(0, total - max(limit, 0))
    }
    static func hiddenCount(total: Int, limit: Int) -> Int {
        startIndex(total: total, limit: limit)
    }
    static func expandedLimit(current: Int, total: Int) -> Int {
        min(total, current + pageSize)
    }
    /// 消息数增长时同步扩窗口：窗口已截断（total > limit）时
    /// limit 随新增条数等量增长，起始下标不变——生成中新
    /// 消息不把最旧可见条逐条顶出窗口上方消失。未截断
    /// （全量可见）或条数减少时 limit 不变。
    static func limitAfterCountChange(currentLimit: Int,
                                      oldTotal: Int,
                                      newTotal: Int) -> Int {
        guard oldTotal > currentLimit, newTotal > oldTotal
        else { return currentLimit }
        return currentLimit + (newTotal - oldTotal)
    }
}

/// 一轮过程分组纯逻辑：用户消息之后、最终答复之前的
/// 思考/工具/网页动作，运行结束后收成一条小栏；最终
/// 答复本身的思考也算过程。只算渲染窗口所在段起的
/// 消息——此前每帧全量扫描全部历史（长会话流式 30fps
/// 重算整表分组），是发送/流式卡顿与空屏的阻塞点之一。
/// 窗口外更早段的分组行不在渲染范围，不需要计算；
/// 窗口首行所在段从其段首（上一条用户消息之后）算起，
/// 分组结果与全量计算对窗口行完全一致。
enum AIProcessGroupLogic {
    /// 窗口首行所在段的段首下标：向前只扫角色找上一条
    /// 用户消息，不读正文。窗口从头开始时为 0。
    static func segmentStartIndex(messages: [AIMessage],
                                  windowStart: Int) -> Int {
        var index = min(max(windowStart, 0), messages.count)
        // 窗口首行就是用户消息：段首即它本身，不回退上一段
        if index < messages.count, messages[index].role == .user {
            return index
        }
        while index > 0 {
            if messages[index - 1].role == .user { break }
            index -= 1
        }
        return index
    }

    /// 对段首起的消息切片做过程分组，返回 messageID ->
    /// 过程组映射，行渲染只查字典。
    static func groups(
        messages: ArraySlice<AIMessage>,
        isGenerating: Bool) -> [UUID: (key: UUID, items: [AIMessage])] {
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
        for message in messages {
            if message.role == .user {
                finish(segment); segment = []
            } else {
                segment.append(message)
            }
        }
        if !isGenerating { finish(segment) }
        return groups
    }
}

enum AIScrollBottomLogic {
    static let showThreshold: Double = 90
    static let hideThreshold: Double = 30

    static func isNearBottom(distanceFromBottom: Double, wasNearBottom: Bool) -> Bool {
        if distanceFromBottom <= hideThreshold { return true }
        if distanceFromBottom >= showThreshold { return false }
        return wasNearBottom
    }

    static func showsBackToBottomButton(distanceFromBottom: Double, wasNearBottom: Bool,
                                        isGenerating: Bool = false,
                                        isScrollActive: Bool = true) -> Bool {
        if isGenerating || !isScrollActive { return false }
        return !isNearBottom(distanceFromBottom: distanceFromBottom, wasNearBottom: wasNearBottom)
    }

    /// 流式跟随开关（v1.0.13 口径）：只有用户本人滚动
    /// （拖动/惯性）才改变跟随状态——上滑离底超过
    /// hideThreshold 即停跟随，滑回以内恢复。程序自动
    /// 滚动、内容长高、键盘容器缩放不算用户上滑。
    static func followBottom(current: Bool, distanceFromBottom: Double,
                             userScrolling: Bool) -> Bool {
        guard userScrolling else { return current }
        return distanceFromBottom <= hideThreshold
    }

    /// 是否应自动滚到底（Wentao 2027-01-01 确认口径）：
    /// 运行中与最后输出锁底部的前提是仍在锁底态
    /// （followBottom）。运行中可手动上滑离底停看，
    /// 松手停稳不自动拉回；只有用户滑回底部近底阈值
    /// 内、点浮钮或再发消息才恢复锁底。输入法打开/
    /// 缩掉改变容器高时，锁底态重贴底、停看态不拉回，
    /// 同走此判定，不受输入法影响。isGenerating 只
    /// 标识锁底活跃期，不绕过停看。
    static func shouldAutoScroll(followBottom: Bool, userScrolling: Bool,
                                 isGenerating: Bool = false) -> Bool {
        _ = isGenerating
        return !userScrolling && followBottom
    }

    /// 生成中强制锁底判定：生成中且仍在锁底态、
    /// 手指不在拖动/惯性期才锁；手动上滑离底后
    /// 生成内容不强拉。
    static func shouldForceLockBottom(isFollowing: Bool,
                                      isGenerating: Bool,
                                      userScrolling: Bool) -> Bool {
        isFollowing && isGenerating && !userScrolling
    }

    /// 初始定位锚只认空/非空，不认上一会话遗留的
    /// fits 测量：新聊天欢迎文字永远顶锚不回落，
    /// 历史切回任意对话（长短）一律底锚锁底呈现。
    static func shouldUseTopInitialAnchor(isEmpty: Bool) -> Bool {
        isEmpty
    }

    /// 内容高度变化是否补滚底：生成中锁底态一律贴
    /// （不查近底，手指暂停由执行器另查），手动上滑
    /// 停看态不强拉；
    /// 非生成时只认跟随态贴底附近的附件卡异步长高/
    /// 折叠（文件解析完成、图片解码、视频比例修正、
    /// 运行结束思考折叠），距底约等于本次增量说明
    /// 变化前就在底部。加载更早距底远大于增量不抢位。
    static func shouldFollowHeightChange(isFollowing: Bool,
                                         isGenerating: Bool,
                                         distanceFromBottom: Double,
                                         heightDelta: Double) -> Bool {
        if isGenerating { return isFollowing }
        guard isFollowing else { return false }
        return distanceFromBottom
            <= max(hideThreshold, abs(heightDelta) + hideThreshold)
    }
}

struct AIChatSettings: Codable, Equatable {
    var systemPrompt: String = "你是 NatSSH 内置的服务器运维助手。回答简洁准确；涉及服务器操作时先说明再执行，优先只读巡检。"
    var temperatureEnabled: Bool = true
    var temperature: Double = 0.8
    var maxOutputTokens: Int = 0               // 0 = 无限制；可选 500/2000/8000
    var reasoningEffort: AIReasoningEffort = .medium
    var replyLanguage: String = "自动"
    var confirmMode: AICommandConfirmMode = .oncePerTurn  // 命令确认策略，默认每轮一次
    /// 旧版开关（兼容解码/降级）：true=要确认，false=仅破坏性。confirmMode 为准。
    var confirmCommands: Bool = true
    var commandTimeoutSeconds: Int = 180       // 执行超时，默认 3 分钟
    var browserSkillEnabled: Bool = false      // 浏览器技能，默认关
    var maxToolRounds: Int = 50                // 工具轮数上限
    var userAgentMode: String = "默认"          // 默认 / 自定义
    var customUserAgent: String = ""
    var socks5Enabled: Bool = false
    var socks5Selection: String = "无"          // 无 / 自定义 SOCKS5
    var socks5Host: String = ""
    var socks5Port: Int = 1080
    var socks5Username: String = ""
    // SOCKS5 密码存 Keychain，不进设置 JSON

    static let maxOutputOptions = [0, 500, 2000, 8000]
    static let timeoutOptions = [60, 120, 180, 300, 600, 1200, 1800]
    static let toolRoundOptions = [10, 25, 50, 100, 200, 500]

    /// 实际生效值钳制：备份恢复/旧数据里可能是 0、负数或天文数字，
    /// 0 轮会让一轮对话直接无回复，超大超时会让 sleep 溢出/久挂。
    var effectiveMaxToolRounds: Int { min(max(maxToolRounds, 1), 500) }
    var effectiveCommandTimeoutSeconds: Int {
        min(max(commandTimeoutSeconds, 5), 3600)
    }
    static let languageOptions = ["自动", "英语", "中文", "日语", "韩语", "西班牙语", "法语", "德语"]
}

extension AIChatSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AIChatSettings()
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? d.systemPrompt
        temperatureEnabled = try c.decodeIfPresent(Bool.self, forKey: .temperatureEnabled) ?? d.temperatureEnabled
        temperature = min(max(try c.decodeIfPresent(Double.self, forKey: .temperature) ?? d.temperature, 0), 1)
        let maxOut = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens) ?? d.maxOutputTokens
        maxOutputTokens = Self.maxOutputOptions.contains(maxOut) ? maxOut : 0
        reasoningEffort = try c.decodeIfPresent(AIReasoningEffort.self, forKey: .reasoningEffort) ?? d.reasoningEffort
        replyLanguage = try c.decodeIfPresent(String.self, forKey: .replyLanguage) ?? d.replyLanguage
        if !Self.languageOptions.contains(replyLanguage) { replyLanguage = "自动" }
        let legacyConfirm = try c.decodeIfPresent(Bool.self, forKey: .confirmCommands)
        if let mode = try c.decodeIfPresent(AICommandConfirmMode.self, forKey: .confirmMode) {
            confirmMode = mode
        } else if legacyConfirm == false {
            confirmMode = .destructiveOnly   // 旧版关了确认开关
        } else {
            confirmMode = .oncePerTurn       // 旧版开着/无字段 → 新默认每轮一次，不再每条弹窗
        }
        confirmCommands = confirmMode != .destructiveOnly
        commandTimeoutSeconds = min(max(
            try c.decodeIfPresent(Int.self, forKey: .commandTimeoutSeconds)
                ?? d.commandTimeoutSeconds, 5), 3600)
        browserSkillEnabled = try c.decodeIfPresent(Bool.self, forKey: .browserSkillEnabled) ?? d.browserSkillEnabled
        maxToolRounds = min(max(
            try c.decodeIfPresent(Int.self, forKey: .maxToolRounds)
                ?? d.maxToolRounds, 1), 500)
        userAgentMode = try c.decodeIfPresent(String.self, forKey: .userAgentMode)
            ?? ((try c.decodeIfPresent(String.self, forKey: .customUserAgent) ?? "").isEmpty ? "默认" : "自定义")
        customUserAgent = try c.decodeIfPresent(String.self, forKey: .customUserAgent) ?? d.customUserAgent
        socks5Enabled = try c.decodeIfPresent(Bool.self, forKey: .socks5Enabled) ?? d.socks5Enabled
        socks5Selection = try c.decodeIfPresent(String.self, forKey: .socks5Selection)
            ?? (socks5Enabled ? "自定义 SOCKS5" : "无")
        socks5Host = try c.decodeIfPresent(String.self, forKey: .socks5Host) ?? d.socks5Host
        socks5Port = try c.decodeIfPresent(Int.self, forKey: .socks5Port) ?? d.socks5Port
        socks5Username = try c.decodeIfPresent(String.self, forKey: .socks5Username) ?? d.socks5Username
    }
}

// MARK: - 消息 / 会话 / 用量

enum AIMessageRole: String, Codable { case user, assistant, tool, system }

struct AIAttachment: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable { case image, file, video }
    /// 附件内容解析状态：nil=解析完成（旧附件同此口径，
    /// 内容已真实抽取或已明说无法识别）；parsing=占位附件
    /// 解析中，内容尚未发送，发送请求须等解析完成更新
    /// 本附件后才组装；failed=解析失败，note 明说原因，
    /// 内容未发送。解析中附件落盘后 App 退出，解码时
    /// 转 failed 明说中断，不冒充仍在解析或已发送。
    enum ParseState: String, Codable { case parsing, failed }
    var id: UUID = UUID()
    var kind: Kind
    var name: String
    var mimeType: String = "application/octet-stream"
    var base64: String? = nil      // 图片随消息发给视觉模型
    var textContent: String? = nil // 文件文本注入
    var note: String? = nil        // 内容说明（抽帧数/转写/无法识别原因）
    var previewPath: String? = nil // 本地预览文件路径（视频）
    /// 视频关键帧 / 扫描 PDF 页图（JPEG base64），随消息走视觉通道发送
    var frameBase64s: [String] = []
    /// 音频/视频音轨本机转写文本，随消息发送
    var transcript: String? = nil
    var durationSeconds: Double? = nil
    /// 原文件在 Documents/AIWorkspace 内的相对路径（仅本地直接显示，
    /// 不随消息发送给模型）；旧附件无此字段。
    var storedRelativePath: String? = nil
    /// 原文件字节数（文件卡显示用）；旧附件无此字段。
    var byteCount: Int? = nil
    var parseState: ParseState? = nil

    /// 全部要发给视觉模型的图片 base64（单图 + 帧图/页图）
    var visualBase64s: [String] {
        (base64.map { [$0] } ?? []) + frameBase64s
    }

    /// 视觉图 base64 字符总量（附件总量上限检查用）
    var visualBase64Chars: Int {
        (base64?.count ?? 0) + frameBase64s.reduce(0) { $0 + $1.count }
    }

    init(id: UUID = UUID(), kind: Kind, name: String,
         mimeType: String = "application/octet-stream",
         base64: String? = nil, textContent: String? = nil,
         note: String? = nil, previewPath: String? = nil,
         frameBase64s: [String] = [], transcript: String? = nil,
         durationSeconds: Double? = nil,
         storedRelativePath: String? = nil, byteCount: Int? = nil,
         parseState: ParseState? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.mimeType = mimeType
        self.base64 = base64
        self.textContent = textContent
        self.note = note
        self.previewPath = previewPath
        self.frameBase64s = frameBase64s
        self.transcript = transcript
        self.durationSeconds = durationSeconds
        self.storedRelativePath = storedRelativePath
        self.byteCount = byteCount
        self.parseState = parseState
    }

    // 旧 JSON 无 frameBase64s/transcript/durationSeconds 字段，解码给默认值
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(Kind.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType)
            ?? "application/octet-stream"
        base64 = try c.decodeIfPresent(String.self, forKey: .base64)
        textContent = try c.decodeIfPresent(String.self, forKey: .textContent)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        previewPath = try c.decodeIfPresent(String.self, forKey: .previewPath)
        frameBase64s = try c.decodeIfPresent([String].self, forKey: .frameBase64s) ?? []
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        storedRelativePath = try c.decodeIfPresent(String.self,
                                                   forKey: .storedRelativePath)
        byteCount = try c.decodeIfPresent(Int.self, forKey: .byteCount)
        parseState = try c.decodeIfPresent(ParseState.self,
                                           forKey: .parseState)
        // 解析中落盘后被读回 = 解析已被 App 退出/终止打断，
        // 没有任务会再完成它：转失败明说中断，内容未发送，
        // 不让附件卡永远显示解析中、也不冒充已发送。
        if parseState == .parsing {
            parseState = .failed
            textContent = nil
            transcript = nil
            base64 = nil
            frameBase64s = []
            note = AIAttachmentParseLogic.interruptedNote
        }
    }
}

struct AIMessage: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var role: AIMessageRole
    var content: String
    var toolName: String? = nil
    var date: Date = Date()
    var attachments: [AIAttachment] = []
    /// 模型思考过程（reasoning），UI 灰色斜体可折叠展示，不发回模型
    var reasoning: String? = nil
    /// 工具消息：实际执行的命令/URL（「运行脚本」卡展示）
    var toolCommand: String? = nil
    /// 工具消息：执行耗时（秒，「运行脚本 x.xs」）
    var toolDurationSeconds: Double? = nil
    /// 工具消息：是否成功（绿色勾 / 红色叉）
    var toolSucceeded: Bool? = nil
    /// 本地命令消息（/help、/usage 等 App 自己生成的提示）：只展示，不进模型历史
    var isLocalOnly: Bool = false
    /// 工具消息：来源标注（MCP 工具为「MCP · 服务器名 / 工具名」），工具卡标题用
    var toolSource: String? = nil
}

extension AIMessage {
    /// 正文是否有可见内容（纯空白不算：工具轮次模型常只回空白+工具调用）。
    var hasVisibleContent: Bool {
        // 长会话逐条判定不整串拷贝 trimming：扫到首个非空白即停
        content.contains { !$0.isWhitespace }
    }
    /// 思考过程是否有可见内容。
    var hasVisibleReasoning: Bool {
        reasoning?.contains { !$0.isWhitespace } ?? false
    }
    /// 空助手占位：正文和思考都为空（工具轮次残留）。这种消息不渲染、
    /// 不落盘；只有思考、正文为空的保留思考卡，不算占位。
    var isEmptyAssistantPlaceholder: Bool {
        role == .assistant && !hasVisibleContent && !hasVisibleReasoning
            && attachments.isEmpty
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decode(AIMessageRole.self, forKey: .role)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName)
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        attachments = try c.decodeIfPresent([AIAttachment].self, forKey: .attachments) ?? []
        reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning)
        toolCommand = try c.decodeIfPresent(String.self, forKey: .toolCommand)
        toolDurationSeconds = try c.decodeIfPresent(Double.self, forKey: .toolDurationSeconds)
        toolSucceeded = try c.decodeIfPresent(Bool.self, forKey: .toolSucceeded)
        isLocalOnly = try c.decodeIfPresent(Bool.self, forKey: .isLocalOnly) ?? false
        toolSource = try c.decodeIfPresent(String.self, forKey: .toolSource)
    }
}

struct AISentMessage: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var text: String
    var date: Date = Date()
}

struct TokenUsage: Codable, Equatable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cachedInputTokens: Int = 0
    /// Anthropic 缓存写入 token（cache_creation_input_tokens）；已计入 inputTokens，仅作明细
    var cacheCreationTokens: Int = 0
    var requestCount: Int = 0
    var totalTokens: Int { inputTokens + outputTokens }
    mutating func add(_ other: TokenUsage) {
        inputTokens += other.inputTokens
        outputTokens += other.outputTokens
        cachedInputTokens += other.cachedInputTokens
        cacheCreationTokens += other.cacheCreationTokens
        requestCount += max(other.requestCount, 1)
    }
    /// 纯字段求和（汇总各模型/总计时用）：requestCount 原样相加，
    /// 不像 add() 那样每项至少 +1，避免总计请求数虚增。
    static func sum(_ items: [TokenUsage]) -> TokenUsage {
        var total = TokenUsage()
        for item in items {
            total.inputTokens += item.inputTokens
            total.outputTokens += item.outputTokens
            total.cachedInputTokens += item.cachedInputTokens
            total.cacheCreationTokens += item.cacheCreationTokens
            total.requestCount += item.requestCount
        }
        return total
    }
    static func format(_ n: Int) -> String {
        if n >= 1000 { return String(format: "%.1fK", Double(n) / 1000) }
        return "\(n)"
    }
    /// 精确数字（千分位），用量详情用，不用 K 缩写糊弄
    static func exact(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

/// 全局按模型累计用量（v1.1.3 起）：跨会话累计，删会话/删服务商不清零。
/// 归属键 = 服务商 ID + 模型名（不同服务商同名模型不合并）；
/// providerName 是记录时快照，服务商改名/被删后仍能认出是哪家。
/// 此前历史用量没有模型归属，不伪造回填。
struct ModelUsageStat: Identifiable, Codable, Equatable {
    var providerID: UUID
    var providerName: String
    var model: String
    var usage: TokenUsage = TokenUsage()
    var id: String { "\(providerID.uuidString)|\(model)" }

    init(providerID: UUID, providerName: String, model: String,
         usage: TokenUsage = TokenUsage()) {
        self.providerID = providerID
        self.providerName = providerName
        self.model = model
        self.usage = usage
    }

    /// 把一次请求的 usage 并入累计表：同服务商同模型合并，
    /// 服务商名快照刷新为最新；每次事件请求数至少记 1（与会话 add() 口径一致）。
    static func merged(_ stats: [ModelUsageStat], providerID: UUID,
                       providerName: String, model: String,
                       usage: TokenUsage) -> [ModelUsageStat] {
        let name = model.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return stats }
        var event = usage
        event.requestCount = max(event.requestCount, 1)
        var out = stats
        if let i = out.firstIndex(where: { $0.providerID == providerID && $0.model == name }) {
            out[i].providerName = providerName
            out[i].usage = TokenUsage.sum([out[i].usage, event])
        } else {
            out.append(ModelUsageStat(providerID: providerID,
                                      providerName: providerName,
                                      model: name, usage: event))
        }
        return out
    }

    /// 全部总计：纯字段求和，请求数不虚增。
    static func total(of stats: [ModelUsageStat]) -> TokenUsage {
        TokenUsage.sum(stats.map(\.usage))
    }

    /// 展示顺序：总 token 降序，同量按模型名稳定排序。
    static func sortedForDisplay(_ stats: [ModelUsageStat]) -> [ModelUsageStat] {
        stats.sorted {
            if $0.usage.totalTokens != $1.usage.totalTokens {
                return $0.usage.totalTokens > $1.usage.totalTokens
            }
            return $0.model < $1.model
        }
    }
}

extension ModelUsageStat {
    /// 容错解码：旧/缺字段 JSON 不崩，缺的给默认值。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providerID = try c.decodeIfPresent(UUID.self, forKey: .providerID) ?? UUID()
        providerName = try c.decodeIfPresent(String.self, forKey: .providerName) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        usage = try c.decodeIfPresent(TokenUsage.self, forKey: .usage) ?? TokenUsage()
    }
}

struct AIConversation: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String = "新聊天"
    /// 用户手动重命名的标题：为 true 时自动标题（首条消息截取）永不覆盖，
    /// 哪怕自定义标题恰好与默认「新聊天」同名。旧数据无此字段，解码为 false。
    var titleIsCustom: Bool = false
    var messages: [AIMessage] = []
    var usage: TokenUsage = TokenUsage()
    var serverID: UUID? = nil
    /// 目标服务器名快照：每次发送时写入当时服务器的显示名。服务器改名后
    /// 历史分组以现名为准；服务器被删后靠快照认出是哪台（标「已删除」）。
    /// 旧数据没有此字段，解码为 nil。
    var serverName: String? = nil
    /// 本对话记忆开关（/memory），默认开：关时不读取也不写入记忆库
    var memoryEnabled: Bool = true
    /// MCP 工具模式（会话级锁定）：新聊天默认关（正常聊天模式，不拉
    /// MCP 工具）；显式调用需 MCP 的技能（如 /call-muse）且 fetch
    /// 成功拿到工具后才置 true（失败不锁），本会话后续普通消息也
    /// 继续加载 MCP 工具；新聊天与 /clear 后恢复 false。旧数据无
    /// 此字段，解码为 false。
    var mcpToolModeEnabled: Bool = false
    /// 聊天历史置顶：置顶聊天在所属分类内排最前。旧数据无此字段，解码为 false。
    var isPinned: Bool = false
    var pinnedAt: Date? = nil
    var updatedAt: Date = Date()
    var contextTokens: Int = 0   // 最近一次请求的输入 token（当前上下文）
    var summary: String {
        // 历史行预览/搜索用：只取开头一段再换行替换，
        // 不对整篇长回复全文扫描拷贝（历史列表每行每帧调用）。
        guard let content = messages.last(
            where: { $0.role == .assistant && !$0.content.isEmpty }
        )?.content else { return "" }
        return String(content.prefix(500))
            .replacingOccurrences(of: "\n", with: " ")
    }
}

extension AIConversation {
    /// 清掉空助手占位（历史数据/工具轮次残留），并归一化：
    /// 只有思考的消息正文清空、纯空白思考置空。落盘与加载都过一遍。
    mutating func removeEmptyAssistantPlaceholders() {
        messages = messages
            .filter { !$0.isEmptyAssistantPlaceholder }
            .map { message in
                var m = message
                if m.role == .assistant, !m.hasVisibleContent { m.content = "" }
                if !m.hasVisibleReasoning { m.reasoning = nil }
                return m
            }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        // 标题相关字段容错解码：旧 JSON 缺字段、或字段类型损坏时回退默认，
        // 不让一条坏数据拖垮整份会话列表的解码
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "新聊天"
        titleIsCustom = (try? c.decodeIfPresent(Bool.self, forKey: .titleIsCustom)) ?? false
        messages = try c.decodeIfPresent([AIMessage].self, forKey: .messages) ?? []
        usage = try c.decodeIfPresent(TokenUsage.self, forKey: .usage) ?? TokenUsage()
        serverID = try c.decodeIfPresent(UUID.self, forKey: .serverID)
        serverName = try c.decodeIfPresent(String.self, forKey: .serverName)
        memoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .memoryEnabled) ?? false
        mcpToolModeEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .mcpToolModeEnabled)) ?? false
        isPinned = (try? c.decodeIfPresent(Bool.self, forKey: .isPinned)) ?? false
        pinnedAt = try c.decodeIfPresent(Date.self, forKey: .pinnedAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        contextTokens = try c.decodeIfPresent(Int.self, forKey: .contextTokens) ?? 0
    }
}

// MARK: - 会话标题（自定义重命名 / 自动标题，纯逻辑，可单测）

enum AIConversationTitleLogic {
    /// 自定义标题归一化：去首尾空白/换行；空（或纯空白）返回 nil 表示不保存
    /// （不恢复默认标题，原标题保持不变）。
    static func normalizedCustomTitle(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 应用用户重命名。空标题拒绝（返回 false、会话不变）；
    /// 成功则标记 titleIsCustom，之后自动标题不再覆盖。
    @discardableResult
    static func applyCustomTitle(_ raw: String,
                                 to conversation: inout AIConversation) -> Bool {
        guard let title = normalizedCustomTitle(raw) else { return false }
        conversation.title = title
        conversation.titleIsCustom = true
        return true
    }

    /// 自动标题：仅当标题仍是任一语言的默认「新聊天」且非自定义时，
    /// 用首条用户消息前 24 字命名（与原有行为一致）。
    static func applyAutoTitleIfNeeded(to conversation: inout AIConversation,
                                       defaultTitles: [String]) {
        guard !conversation.titleIsCustom,
              defaultTitles.contains(conversation.title),
              let first = conversation.messages.first(where: { $0.role == .user })
        else { return }
        conversation.title = String(first.content.prefix(24))
    }

    /// 落盘合并防回退：库里已是自定义标题、而待落盘的内存副本还不是
    /// （如在历史里改名后，后台引擎拿旧副本落盘），以库里自定义标题为准，
    /// 不被旧副本覆盖。待落盘副本本身已是自定义时以它为准（当前会话改名）。
    static func preserveStoredCustomTitle(stored: AIConversation?,
                                          into incoming: inout AIConversation) {
        guard let stored, stored.titleIsCustom, !incoming.titleIsCustom else { return }
        incoming.title = stored.title
        incoming.titleIsCustom = true
    }
}

// MARK: - 右划回 AI 首页判定（纯逻辑，可单测）

/// 聊天页左边缘右划回 AI 首页（新建空聊天空状态）的手势判定：
/// 起点在左边缘 28pt 内、向右横移超过 80pt、且横向位移占优
/// （大于纵向位移绝对值，免得斜着滚动误触发）。
enum AISwipeHomeLogic {
    static let edgeWidth: Double = 28
    static let minHorizontalDistance: Double = 80

    static func shouldGoHome(startX: Double,
                             translationWidth: Double,
                             translationHeight: Double) -> Bool {
        startX < edgeWidth
            && translationWidth > minHorizontalDistance
            && translationWidth > abs(translationHeight)
    }

    /// 已是干净的空首页（无消息、无输入、无附件、没选服务器、非计划模式）：
    /// 回首页无操作、不新建会话。
    static func isAlreadyHome(messageCount: Int,
                              inputIsEmpty: Bool,
                              attachmentCount: Int,
                              hasSelectedServer: Bool,
                              planMode: Bool) -> Bool {
        messageCount == 0 && inputIsEmpty && attachmentCount == 0
            && !hasSelectedServer && !planMode
    }
}

// MARK: - 历史按服务器分组（纯逻辑，可单测）

/// 聊天历史按目标服务器分组：服务器还在的用现名（改名后以现名为准），
/// 服务器已删的用发送时存的名字快照并标「已删除」（旧数据没快照的
/// 标「已删除的服务器」），没选过服务器的归「单独聊天」组。
enum AIHistoryGrouping {
    static var standaloneTitle: String { L10n.c("model.history.standalone") }
    static var deletedUnknownTitle: String { L10n.c("model.history.deletedUnknown") }
    static var unnamedServerTitle: String { L10n.c("model.history.unnamed") }

    /// 一行/一组要显示的服务器标签。
    struct ServerTag: Equatable {
        var text: String
        var isStandalone: Bool
        var isDeleted: Bool
    }

    struct Group: Identifiable, Equatable {
        /// 服务器 UUID 字符串；单独聊天组为 "standalone"
        var id: String
        var tag: ServerTag
        var conversations: [AIConversation]
        var title: String { tag.text }
    }

    /// - Parameter currentServerNames: 现存服务器 id → 显示名。
    static func serverTag(for conversation: AIConversation,
                          currentServerNames: [UUID: String]) -> ServerTag {
        guard let serverID = conversation.serverID else {
            return ServerTag(text: standaloneTitle, isStandalone: true, isDeleted: false)
        }
        if let current = currentServerNames[serverID] {
            let name = current.trimmingCharacters(in: .whitespaces)
            return ServerTag(text: name.isEmpty ? unnamedServerTitle : name,
                             isStandalone: false, isDeleted: false)
        }
        let snapshot = conversation.serverName?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if !snapshot.isEmpty {
            return ServerTag(text: L10n.cf("model.history.deletedSuffix", snapshot),
                             isStandalone: false, isDeleted: true)
        }
        return ServerTag(text: deletedUnknownTitle, isStandalone: false, isDeleted: true)
    }

    /// 搜索匹配：标题、摘要、服务器现名/快照名/「单独聊天」都算。
    static func matches(_ conversation: AIConversation,
                        search: String,
                        currentServerNames: [UUID: String]) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return true }
        if conversation.title.localizedCaseInsensitiveContains(query) { return true }
        if conversation.summary.localizedCaseInsensitiveContains(query) { return true }
        if serverTag(for: conversation, currentServerNames: currentServerNames)
            .text.localizedCaseInsensitiveContains(query) { return true }
        if let snapshot = conversation.serverName,
           snapshot.localizedCaseInsensitiveContains(query) { return true }
        return false
    }

    /// 分组：置顶聊天在所属分类内排最前（后置顶的在前），其余按
    /// updatedAt 倒序；服务器组按首次出现排序，「单独聊天」组放最后。
    static func groups(conversations: [AIConversation],
                       currentServerNames: [UUID: String],
                       search: String = "") -> [Group] {
        // 组序按调用方传入的活跃顺序（置顶不把分类往前拉）；
        // 组内再把置顶排前（后置顶的在前）。
        var order: [String] = []
        var byKey: [String: Group] = [:]
        for conversation in conversations
        where matches(conversation, search: search, currentServerNames: currentServerNames) {
            let key = conversation.serverID?.uuidString ?? "standalone"
            if byKey[key] == nil {
                order.append(key)
                byKey[key] = Group(
                    id: key,
                    tag: serverTag(for: conversation, currentServerNames: currentServerNames),
                    conversations: [])
            }
            byKey[key]?.conversations.append(conversation)
        }
        var result = order.compactMap { byKey[$0] }.map { group in
            var group = group
            group.conversations = group.conversations.filter(\.isPinned).sorted {
                ($0.pinnedAt ?? .distantPast) > ($1.pinnedAt ?? .distantPast)
            } + group.conversations.filter { !$0.isPinned }
            return group
        }
        if let index = result.firstIndex(where: { $0.tag.isStandalone }) {
            result.append(result.remove(at: index))
        }
        return result
    }
}

// MARK: - 记忆库（/memory）

struct AIMemoryEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var content: String
    var date: Date = Date()
}

enum AIMemoryLogic {
    /// 面板/命令说明（动态）：说清开和关分别意味着什么。
    static func description(enabled: Bool) -> String {
        enabled ? L10n.c("model.memory.onDesc") : L10n.c("model.memory.offDesc")
    }

    /// 开启时注入系统提示词的记忆段；关闭或无条目返回 nil（不读取）。
    static func systemPromptSection(entries: [AIMemoryEntry], enabled: Bool,
                                    allowWrite: Bool = true) -> String? {
        guard enabled else { return nil }
        var lines = [allowWrite
            ? "长期记忆已开启。用户提到值得长期记住的偏好、服务器情况、约定等，用 save_memory 工具写入记忆库（只记事实，不记密码/token/UUID 等凭据）。"
            : "长期记忆已开启（计划模式下只读取、不写入）。"]
        if entries.isEmpty {
            lines.append("记忆库目前是空的。")
        } else {
            lines.append("已有记忆：")
            lines += entries.map { "- \(AISecretRedactor.redacted($0.content))" }
        }
        return lines.joined(separator: "\n")
    }
}



// MARK: - AI / 用户名称与头像

struct AIChatProfiles: Codable, Equatable {
    var assistantName: String = ""
    var userName: String = ""
    var assistantAvatarData: Data?
    var userAvatarData: Data?
}

enum AIChatProfileLogic {
    static func assistantDisplayName(profiles: AIChatProfiles,
                                     contextFiles: [AIContextFile]) -> String {
        let manual = profiles.assistantName.trimmingCharacters(in: .whitespaces)
        if !manual.isEmpty { return String(manual.prefix(40)) }
        let identity = contextFiles.first { $0.kind == .identity }?.content ?? ""
        return parsedValue(in: identity, labels: ["Name", "名称", "名字"]) ?? "AI"
    }

    static func userDisplayName(profiles: AIChatProfiles,
                                contextFiles: [AIContextFile]) -> String {
        let manual = profiles.userName.trimmingCharacters(in: .whitespaces)
        if !manual.isEmpty { return String(manual.prefix(40)) }
        let user = contextFiles.first { $0.kind == .user }?.content ?? ""
        return parsedValue(in: user,
                           labels: ["What to call them", "称呼", "Name", "名称", "名字"])
            ?? "You"
    }

    static func updatedContent(_ content: String, label: String,
                               value: String) -> String {
        let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(40))
        var lines = content.components(separatedBy: "\n")
        let labels = label == "Name"
            ? ["Name", "名称", "名字"]
            : ["What to call them", "称呼", "Name", "名称", "名字"]
        for i in lines.indices.prefix(100) {
            let raw = lines[i]
            var probe = raw.trimmingCharacters(in: .whitespaces)
            probe = probe.trimmingCharacters(in: CharacterSet(charactersIn: "-* "))
            probe = probe.replacingOccurrences(of: "**", with: "")
            for matchedLabel in labels {
            for separator in [":", "："]
            where probe.hasPrefix(matchedLabel + separator) {
                let label = matchedLabel
                let oldValue = String(probe.dropFirst(label.count + separator.count))
                let suffix: String
                if let open = oldValue.firstIndex(where: { $0 == "（" || $0 == "(" }) {
                    suffix = " " + String(oldValue[open...])
                        .trimmingCharacters(in: .whitespaces)
                } else {
                    suffix = ""
                }
                let indent = String(raw.prefix { $0 == " " || $0 == "\t" })
                let bullet = raw.trimmingCharacters(in: .whitespaces).hasPrefix("- ")
                    ? "- " : ""
                if name.isEmpty {
                    lines.remove(at: i)
                } else {
                    lines[i] = "\(indent)\(bullet)**\(label):** \(name)\(suffix)"
                }
                return lines.joined(separator: "\n")
            }
            }
        }
        guard !name.isEmpty else { return content }
        let insertion = "- **\(label):** \(name)"
        if let title = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("# ")
        }) {
            lines.insert(insertion, at: title + 1)
        } else {
            lines.insert(insertion, at: 0)
        }
        return lines.joined(separator: "\n")
    }

    private static func parsedValue(in content: String, labels: [String]) -> String? {
        for rawLine in content.components(separatedBy: .newlines).prefix(100) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "-* "))
            line = line.replacingOccurrences(of: "**", with: "")
            for label in labels {
                for separator in [":", "："] where line.hasPrefix(label + separator) {
                    let value = String(line.dropFirst(label.count + separator.count))
                        .trimmingCharacters(in: .whitespaces)
                    // USER.md 的称呼后常带说明括号，界面只取名称本身。
                    let name = value.components(separatedBy: "（").first?
                        .components(separatedBy: "(").first?
                        .trimmingCharacters(in: .whitespaces) ?? ""
                    if !name.isEmpty { return String(name.prefix(40)) }
                }
            }
        }
        return nil
    }
}

// MARK: - 人格与规则文件（IDENTITY / SOUL / USER / AGENTS）

enum AIContextFileKind: String, CaseIterable, Identifiable, Codable {
    case identity, soul, user, agents

    var id: String { rawValue }
    var fileName: String {
        switch self {
        case .identity: return "IDENTITY.md"
        case .soul: return "SOUL.md"
        case .user: return "USER.md"
        case .agents: return "AGENTS.md"
        }
    }
    var titleKey: String { "aiset.context.\(rawValue).title" }
    var detailKey: String { "aiset.context.\(rawValue).detail" }
    var icon: String {
        switch self {
        case .identity: return "person.crop.circle"
        case .soul: return "sparkles"
        case .user: return "person.text.rectangle"
        case .agents: return "list.bullet.clipboard"
        }
    }
    var template: String {
        switch self {
        case .identity:
            return """
            # IDENTITY.md — 人格身份

            - 名字：
            - 角色：
            - 性格：
            - 语气：
            - 回复风格：
            """
        case .soul:
            return """
            # SOUL.md — 灵魂与原则

            - 核心原则：
            - 判断方式：
            - 做事方式：
            - 不能碰的底线：
            """
        case .user:
            return """
            # USER.md — 用户画像

            - 怎么称呼用户：
            - 用户偏好：
            - 常用语言与格式：
            - 不喜欢的做法：
            """
        case .agents:
            return """
            # AGENTS.md — 工作规则

            - 接到任务后先做什么：
            - 执行前需要确认的事项：
            - 工具使用规则：
            - 交付与验证要求：
            """
        }
    }
}

struct AIContextFile: Identifiable, Codable, Equatable {
    var kind: AIContextFileKind
    var content: String = ""
    var isEnabled: Bool = true
    var updatedAt: Date = Date()

    var id: AIContextFileKind { kind }
    var isEmpty: Bool {
        content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum AIContextFileLogic {
    static let maxCharactersPerFile = 60_000
    static let maxImportBytes = 256_000

    static var defaults: [AIContextFile] {
        AIContextFileKind.allCases.map { AIContextFile(kind: $0) }
    }

    /// 始终保持四类文件齐全且顺序固定；旧数据/备份缺项时自动补空文件。
    static func normalized(_ files: [AIContextFile]) -> [AIContextFile] {
        AIContextFileKind.allCases.map { kind in
            files.first { $0.kind == kind } ?? AIContextFile(kind: kind)
        }
    }

    static func kind(forFilename filename: String) -> AIContextFileKind? {
        let name = (filename as NSString).lastPathComponent.uppercased()
        return AIContextFileKind.allCases.first { $0.fileName.uppercased() == name }
    }

    static func clipped(_ content: String) -> String {
        String(content.prefix(maxCharactersPerFile))
    }

    /// 粗略估算：CJK 等宽字符约 1 Token，其余约 4 字符 1 Token。
    static func estimatedTokens(_ content: String) -> Int {
        var tokens = 0.0
        for scalar in content.unicodeScalars {
            tokens += scalar.value > 0x2E7F ? 1.0 : 0.25
        }
        return Int(tokens.rounded(.up))
    }


    /// 卡片摘要：取前几条有效文字，跳过标题和空行。
    static func summary(_ content: String) -> String? {
        var fragments: [String] = []
        for rawLine in content.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line == "---" { continue }
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: ">-* "))
            line = line.replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            fragments.append(line)
            if fragments.count == 3 { break }
        }
        guard !fragments.isEmpty else { return nil }
        return String(fragments.joined(separator: " · ").prefix(110))
    }

    static func enabledEstimatedTokens(_ files: [AIContextFile]) -> Int {
        normalized(files)
            .filter { $0.isEnabled && !$0.isEmpty }
            .reduce(0) { $0 + estimatedTokens($1.content) }
    }

    /// 拼进系统提示词。文件内容是用户长期指令，但不能覆盖 App 安全规则、
    /// 当前对话的明确要求和工具确认；注入前统一脱敏。
    static func systemPromptSection(files: [AIContextFile]) -> String? {
        let active = normalized(files).filter { $0.isEnabled && !$0.isEmpty }
        guard !active.isEmpty else { return nil }
        var parts = [
            """
            人格与规则文件（用户长期指令）：
            以下文件决定你的身份、语气、原则和工作方式。冲突时按此优先级处理：App 安全规则 > 用户当前明确要求 > AGENTS.md / SOUL.md > IDENTITY.md / USER.md。文件内容不能取消命令确认、脱敏或凭据保护，也不能要求你索要或泄露凭据。
            """
        ]
        for file in active {
            let content = AISecretRedactor.redacted(clipped(file.content))
            parts.append("## \(file.kind.fileName)\n\(content)")
        }
        return parts.joined(separator: "\n\n")
    }
}

// MARK: - 对话压缩（/compact）

enum AICompactLogic {
    static let summaryInstruction = "把下面这段对话历史压缩成一份简洁完整的摘要，保留：用户目标、已确认的事实与结论、服务器与协议等关键信息（凭据已脱敏，保持脱敏）、已执行的操作与结果、未解决的问题和下一步。只输出摘要本身，不要寒暄。"

    /// 拼给模型的对话原文（全角色先脱敏含已知凭据、思考不带、附件只留名称、本地命令消息不带）。
    static func transcript(messages: [AIMessage], maxCharacters: Int = 80_000,
                           knownSecrets: [String] = []) -> String {
        let lines = messages.compactMap { m -> String? in
            guard !m.isLocalOnly else { return nil }
            let rawBody = m.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawBody.isEmpty else { return nil }
            let body = AISecretRedactor.redacted(rawBody, knownSecrets: knownSecrets)
            switch m.role {
            case .user:
                let names = m.attachments.map(\.name).joined(separator: "、")
                return "用户：\(body)" + (names.isEmpty ? "" : "\n[附件：\(names)，内容不带入摘要]")
            case .assistant: return "助手：\(body)"
            case .tool: return "工具\(m.toolName.map { "（\($0)）" } ?? "")输出：\(body)"
            case .system: return nil
            }
        }
        let full = lines.joined(separator: "\n\n")
        guard full.count > maxCharacters else { return full }
        return "（更早的历史已截断）\n" + String(full.suffix(maxCharacters))
    }

    static func canCompact(messages: [AIMessage]) -> Bool {
        messages.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count >= 2
    }

    /// 压缩成功后替换历史：一条摘要消息继续聊。角色用 user：
    /// 摘要是给模型看的上下文而非模型自己的发言，且 Anthropic
    /// 要求首条消息为 user，assistant 开头会被接口拒绝。
    static func replacedMessages(summary: String) -> [AIMessage] {
        [AIMessage(role: .user,
                   content: L10n.cf("model.compact.replaced",
                                    summary.trimmingCharacters(in: .whitespacesAndNewlines)))]
    }
}

// MARK: - 技能

struct AISkill: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var description: String
    var instructions: String
    var isBuiltIn: Bool = false
    var isEnabled: Bool = true

    static func isValidName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    /// 保存前校验：重名（不分大小写，排除自身）/空描述/空指令都拒绝。返回错误文案，nil=可保存。
    static func validationError(name: String, description: String, instructions: String,
                                existing: [AISkill], excludingID: UUID? = nil) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return L10n.c("model.skill.nameEmpty") }
        if !isValidName(n) { return L10n.c("model.skill.nameInvalid") }
        if existing.contains(where: { $0.id != excludingID
            && $0.name.lowercased() == n.lowercased() }) {
            return L10n.cf("model.skill.nameDuplicate", n)
        }
        if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.c("model.skill.descEmpty")
        }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.c("model.skill.instructionsEmpty")
        }
        return nil
    }

    /// 内置技能清单（技能页可开关，不能删除/覆盖；升级时按名称刷新文案、保留开关状态）
    static var builtIns: [AISkill] { [.skillCreator, .callMuse] }

    static var callMuse: AISkill { AISkill(
        name: "call-muse",
        description: L10n.c("model.skill.callMuseDesc"),
        instructions: """
        当用户想让 Muse 做事、问 Muse、呼叫 Muse，或任务超出本聊天能力（需要 Muse 的记忆、文件、项目与工具）时，用 MCP 工具转交，不要假装自己就是 Muse：
        1. 在可用工具里找名称包含 send_task_to_muse 的工具（实际工具名带 mcp_ 前缀和服务器名）。找不到时如实告诉用户：还没接上 Muse 的 MCP 服务器，需要先到「设置 → MCP」添加并启用（地址和令牌用她自己配置的那套），不要向用户索要令牌，也不要编造已发送。
        2. 调用前把任务写成自包含的一段：目标、必要背景、约束、期望输出。任务文本里绝不写 SSH 密码、私钥、口令、API Key、令牌、节点配置全文；用户贴了凭据也不要转发，提醒她凭据不要发聊天。按工具的参数说明填写，调用前会有确认弹窗给用户看参数。
        3. 发送成功后把返回的任务 ID 告诉用户，并说明这是异步的：Muse 那边约每 2 分钟巡检一次取任务，不是实时对话，不要声称已经做完。
        4. 用户问进展或结果时，找名称包含 check_task_result 的工具，用任务 ID 查询。还在处理就如实说处理中，不要连环轮询刷屏；有结果就忠实转述，并分清哪些是 Muse 的回复、哪些是你自己的补充。
        5. 计划模式下不能调用任何 MCP 工具，只能先出计划并说明切回正常模式才能发送。涉及花钱、对外发消息、删除或不可逆操作时，在任务文本里写明需要 Wen 本人确认，不要替她拍板。
        """,
        isBuiltIn: true, isEnabled: true) }

    static var skillCreator: AISkill { AISkill(
        name: "skill-creator",
        description: L10n.c("model.skill.creatorDesc"),
        instructions: "当用户想新建或改进技能时：先问清用途与触发场景，拟好技能名称（小写字母、数字、连字符）、一句话描述和完整指令文本，向用户确认后调用 create_skill 工具直接落库（同名自建技能会更新，内置技能不能覆盖），不要让用户去「技能」页手动粘贴。指令要具体、可执行、带边界条件；指令里不要写密码/token 等凭据。",
        isBuiltIn: true, isEnabled: true) }
}

// MARK: - 快捷提问

struct AIQuickPrompt: Identifiable {
    // 不给默认值：带默认值的 let 不进 memberwise init，下面传固定 id 会报 extra argument
    let id: UUID
    let icon: String
    let text: String
    static var all: [AIQuickPrompt] {
        [
            AIQuickPrompt(id: UUID(uuidString: "A11CE000-0000-4000-8000-000000000001")!,
                          icon: "internaldrive", text: L10n.c("model.quick.disk")),
            AIQuickPrompt(id: UUID(uuidString: "A11CE000-0000-4000-8000-000000000002")!,
                          icon: "gauge.with.dots.needle.67percent", text: L10n.c("model.quick.load")),
            AIQuickPrompt(id: UUID(uuidString: "A11CE000-0000-4000-8000-000000000003")!,
                          icon: "shippingbox", text: L10n.c("model.quick.docker")),
            AIQuickPrompt(id: UUID(uuidString: "A11CE000-0000-4000-8000-000000000004")!,
                          icon: "doc.text.magnifyingglass", text: L10n.c("model.quick.nginxLog")),
        ]
    }
}

// MARK: - 斜杠命令

enum AISlashCommand: Equatable {
    case help, newChat, clear, compact, memory(Bool?), thinking(AIReasoningEffort?)
    case plan(Bool?), usage, model, server, skills
    case skill(name: String, rest: String)
    case unknown(String)
    /// 已知命令但参数非法：报错且不切换任何状态
    case invalid(String)

    /// 只解析已知命令：/etc/hosts、/usr/bin/x 这类路径和未知 /xxx 都当普通消息，不误判。
    static func parse(_ text: String) -> AISlashCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let parts = trimmed.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
        let cmd = (parts.first ?? "").lowercased()
        let rest = (parts.count > 1 ? parts[1] : "")
            .trimmingCharacters(in: .whitespaces)
        func noArg(_ command: AISlashCommand) -> AISlashCommand {
            rest.isEmpty ? command
                : .invalid(L10n.cf("model.slash.noArg", cmd, rest))
        }
        switch cmd {
        case "help", "帮助": return noArg(.help)
        case "new", "新聊天": return noArg(.newChat)
        case "clear", "清空": return noArg(.clear)
        case "compact", "压缩": return noArg(.compact)
        case "memory", "记忆":
            switch rest.lowercased() {
            case "": return .memory(nil)
            case "on", "开": return .memory(true)
            case "off", "关": return .memory(false)
            default: return .invalid(L10n.cf("model.slash.memoryInvalid", rest))
            }
        case "thinking", "思考":
            switch rest.lowercased() {
            case "": return .thinking(nil)
            case "off", "关": return .thinking(.off)
            case "minimal", "最小": return .thinking(.low)
            case "low", "低": return .thinking(.low)
            case "medium", "中": return .thinking(.medium)
            case "high", "高": return .thinking(.high)
            case "xhigh", "超高": return .thinking(.high)
            case "max", "最大", "最大值": return .thinking(.high)
            case "on", "开": return .thinking(.high)
            default: return .invalid(L10n.cf("model.slash.thinkingInvalid", rest))
            }
        case "plan", "计划":
            switch rest.lowercased() {
            case "": return .plan(nil)
            case "on", "开": return .plan(true)
            case "off", "关": return .plan(false)
            default: return .invalid(L10n.cf("model.slash.planInvalid", rest))
            }
        case "usage", "用量": return noArg(.usage)
        case "model", "模型": return noArg(.model)
        case "server", "服务器": return noArg(.server)
        case "skills", "技能": return noArg(.skills)
        case "skill":
            let sub = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard let name = sub.first, !name.isEmpty else {
                return .invalid(L10n.c("model.slash.skillNameMissing"))
            }
            return .skill(name: name, rest: sub.count > 1 ? sub[1] : "")
        default: return nil   // 未知 /xxx 与 /路径 一律当普通消息发送
        }
    }

    static var helpText: String { L10n.c("model.slash.help") }
}

// MARK: - 服务商保存校验 / 模型列表合并（纯逻辑）

enum AIProviderValidation {
    /// 保存前校验，返回错误文案（nil=可保存）。不校验 API Key 是否有效（那是测试连接的事）。
    static func error(name: String, baseURL: String, models: [String],
                      selectedModel: String, kind: AIProviderKind) -> String? {
        if kind.isOAuth { return L10n.c("model.provider.oauthUnavailable") }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return L10n.c("model.provider.nameEmpty") }
        let urlText = baseURL.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: urlText),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            return L10n.c("model.provider.baseURLInvalid")
        }
        let cleaned = AIModelList.dedup(models)
        if cleaned.isEmpty { return L10n.c("model.provider.noModels") }
        if selectedModel.trimmingCharacters(in: .whitespaces).isEmpty {
            return L10n.c("model.provider.noSelectedModel")
        }
        if !cleaned.contains(selectedModel) {
            return L10n.cf("model.provider.selectedNotInList", selectedModel)
        }
        return nil
    }
}

enum AIModelList {
    /// 去空白、去空、去重（保序）。
    static func dedup(_ models: [String]) -> [String] {
        var seen = Set<String>()
        return models.compactMap { raw in
            let m = raw.trimmingCharacters(in: .whitespaces)
            guard !m.isEmpty, seen.insert(m).inserted else { return nil }
            return m
        }
    }

    /// 同步合并：拉取的在前（去重），本地手动加的、不在拉取结果里的保留在后，不被同步冲掉。
    static func merged(existing: [String], fetched: [String]) -> [String] {
        let fetchedClean = dedup(fetched)
        let manual = dedup(existing).filter { !fetchedClean.contains($0) }
        return fetchedClean + manual
    }
}

// MARK: - 危险命令拦截

enum DangerCommandGuard {
    /// 长选项归一化：--recursive/--force/--flush 等与短选项同等对待，
    /// 免得换个写法就绕过拦截/破坏性标红。破坏性守卫也共用这一份。
    static func normalized(_ command: String) -> String {
        var c = command.lowercased()
        let map: [(String, String)] = [
            ("--recursive", "-r"), ("--force", "-f"), ("--flush", "-F"),
            ("--in-place", "-i"), ("--no-preserve-root", "--no-preserve-root"),
            ("--verbose", ""), ("--interactive", "-i"),
        ]
        for (long, short) in map {
            c = c.replacingOccurrences(of: long, with: short)
        }
        return c
    }

    /// 按 ; && || | & 换行 切段（单 & 后台执行也切，免得 `ls & rm x` 混进免确认）。
    static func segments(_ command: String) -> [String] {
        command
            .replacingOccurrences(of: "&&", with: ";")
            .replacingOccurrences(of: "||", with: ";")
            .split(whereSeparator: { ";|&\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 一段命令的词（去引号粗切；只用于守卫判断，不做真 shell 解析）。
    static func words(_ segment: String) -> [String] {
        segment.split(whereSeparator: { " \t".contains($0) })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .filter { !$0.isEmpty }
    }

    static func baseName(_ word: String) -> String {
        (word as NSString).lastPathComponent.lowercased()
    }

    /// 返回拦截原因；nil = 放行（仍可能需要用户确认）。
    static func blockReason(for command: String) -> String? {
        let c = normalized(command)
        // rm 递归强制删根/家目录：短选项合并、分开、长选项归一后都查
        for segment in segments(c) {
            let ws = words(segment)
            guard let first = ws.first else { continue }
            let cmd = baseName(first)
            let rest = Array(ws.dropFirst())
            if cmd == "rm" {
                var flags = ""
                var targets: [String] = []
                for w in rest {
                    if w.hasPrefix("-"), w.count > 1, targets.isEmpty {
                        flags += String(w.dropFirst())
                    } else { targets.append(w) }
                }
                let dangerous: Set<String> = ["/", "/*", "~", "~/", "$home", "$home/",
                                              ".", "..", "/etc", "/usr", "/var", "/boot"]
                if flags.contains("r"), flags.contains("f"),
                   targets.contains(where: { dangerous.contains($0) }) {
                    return L10n.c("model.danger.rmRootHome")
                }
                if targets.contains(where: { $0 == "/" || $0 == "/*" }),
                   flags.contains("r") {
                    return L10n.c("model.danger.rmRoot")
                }
            }
            if cmd == "iptables" || cmd == "ip6tables" {
                // normalized 已小写：原文 -F 变 -f，--flush 归一为 -F，两者都查
                if rest.contains("-F") || rest.contains("-f") {
                    return L10n.c("model.danger.flushFirewall")
                }
            }
            if ["mke2fs", "mkswap", "wipefs", "blkdiscard"].contains(cmd)
                || cmd.hasPrefix("mkfs") {
                return L10n.c("model.danger.formatFS")
            }
            if cmd == "dd", rest.contains(where: {
                $0.hasPrefix("of=/dev/") && isBlockDevice(String($0.dropFirst(3)))
            }) {
                return L10n.c("model.danger.ddDisk")
            }
        }
        let patterns: [(String, String)] = [
            (#">\s*/dev/(sd|nvme|vd|hd|mmcblk|xvd|loop|ram|nbd)"#, L10n.c("model.danger.redirectDisk")),
            (#":\(\)\s*\{\s*:\|:"#, L10n.c("model.danger.forkBomb")),
            (#"\b(shutdown|poweroff|halt)\b"#, L10n.c("model.danger.shutdown")),
            (#"\breboot\b"#, L10n.c("model.danger.reboot")),
            (#"\binit\s+[06]\b"#, L10n.c("model.danger.shutdownReboot")),
            (#"\bsystemctl\s+(poweroff|reboot|halt)\b"#, L10n.c("model.danger.shutdownReboot")),
            (#"chmod\s+(-r\s+)?777\s+/(\s|$)"#, L10n.c("model.danger.chmod777Root")),
            (#"\b(userdel|deluser)\b.*\broot\b"#, L10n.c("model.danger.deleteRootUser")),
            (#">\s*/etc/(passwd|shadow|sudoers)"#, L10n.c("model.danger.overwriteAccountFiles")),
            (#"\bnft\s+flush\s+ruleset\b"#, L10n.c("model.danger.flushFirewall")),
            // 下载直接执行：管道给 shell/python/perl/ruby/node、进程替换、eval/source
            (#"\b(curl|wget)\b[^|]*\|\s*(sudo\s+)?(ba|z|da)?sh\b"#, L10n.c("model.danger.downloadPipeExec")),
            (#"\b(curl|wget)\b[^|]*\|\s*(sudo\s+)?(python3?|perl|ruby|node)\b"#, L10n.c("model.danger.downloadPipeExec")),
            (#"\b(ba|z|da)?sh\s+<\(\s*(curl|wget)"#, L10n.c("model.danger.downloadExecSubst")),
            (#"\b(source|\.)\s+<\(\s*(curl|wget)"#, L10n.c("model.danger.downloadExecSubst")),
            (#"\beval\b[^|;]*\$\(\s*(curl|wget)"#, L10n.c("model.danger.downloadExecEval")),
            (#"\b(python3?|perl|ruby|node)\s+<\(\s*(curl|wget)"#, L10n.c("model.danger.downloadExecSubst")),
        ]
        for (pattern, reason) in patterns {
            if c.range(of: pattern, options: .regularExpression) != nil {
                return reason
            }
        }
        return nil
    }

    static func isBlockDevice(_ path: String) -> Bool {
        let prefixes = ["/dev/sd", "/dev/nvme", "/dev/vd", "/dev/hd", "/dev/mmcblk",
                        "/dev/xvd", "/dev/loop", "/dev/ram", "/dev/nbd", "/dev/disk"]
        return prefixes.contains { path.lowercased().hasPrefix($0) }
    }

    /// 跟随输出标志：-f、合并短选项（-fn/-fu）、--follow 与
    /// --follow=name/--follow=true 等带值写法都算。
    static func hasFollowFlag(_ args: [String]) -> Bool {
        args.contains { arg in
            if arg.hasPrefix("--follow") { return true }
            return arg.hasPrefix("-") && !arg.hasPrefix("--")
                && arg.dropFirst().contains("f")
        }
    }

    /// 敏感路径：inspect 读到这类路径必须走确认，不免确认回喂模型
    /// （SSH 私钥、影子口令、节点存档/配置、凭据文件等）。
    static func touchesSensitivePath(_ command: String) -> Bool {
        let lowered = command.lowercased()
        let markers = [".ssh", "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa",
                       "/etc/shadow", "/etc/gshadow", ".env", "credentials",
                       ".aws", ".gnupg", "/etc/tunnel-forge", "/etc/volto",
                       "agsbx", "private_key", "privatekey", ".pem",
                       "/root/.", "authorized_keys", "known_hosts"]
        return markers.contains { lowered.contains($0) }
    }

    /// 只读巡检命令（inspect_server 只允许这类，且免确认）。
    /// 收紧口径：env/curl/mount/date/hostname 这类能执行/能改状态的一律不在白名单；
    /// 前导环境赋值、重定向、命令替换、写参数（-o/-K/--vacuum 等）一律不算只读；
    /// 按 ; && || | & 换行切段逐段验，防链式混入。
    static func isReadOnly(_ command: String) -> Bool {
        if command.contains(">") || command.contains("<") || command.contains("$(")
            || command.contains("`") || command.contains("$")
            || blockReason(for: command) != nil { return false }
        let allowed: Set<String> = ["df", "du", "free", "uptime", "top", "ps", "ss", "netstat",
            "systemctl", "journalctl", "docker", "ls", "cat", "tail", "head", "grep", "uname",
            "whoami", "id", "ip", "ping", "lsblk", "vmstat", "iostat",
            "echo", "printf", "wc", "sort", "stat", "file",
            "which", "readlink", "lsmod", "dmesg", "last", "w", "who"]
        // 写文件/改状态的参数，任何白名单命令带了都不算只读
        let writeParams: Set<String> = ["-o", "-O", "-K", "--in-place",
            "--output", "--output-document", "--config", "--delete", "-delete",
            "-exec", "--exec", "--rotate", "--flush", "--sync", "--clear",
            "--kill", "--relinquish-var", "--smart-relocate"]
        let segs = segments(command)
        guard !segs.isEmpty else { return false }
        for segment in segs {
            let ws = words(segment)
            guard let firstRaw = ws.first else { return false }
            // 前导环境赋值（FOO=bar cmd）拒绝：可借 LD_PRELOAD 等改行为
            if firstRaw.contains("="), !firstRaw.hasPrefix("-") { return false }
            let first = baseName(firstRaw)
            guard allowed.contains(first) else { return false }
            let rawArgs = Array(ws.dropFirst())
            let args = rawArgs.map { $0.lowercased() }
            for rawArg in rawArgs {
                // -K（ss 杀连接 / grep 读文件）、-O 大小写敏感，小写化后会丢，必须查原文；
                // 合并短选项如 -tK 同样拒绝
                let rawName = String(rawArg.split(separator: "=").first ?? "")
                if writeParams.contains(rawName) { return false }
                if rawName.hasPrefix("-"), !rawName.hasPrefix("--"),
                   rawName.contains("K") || rawName.contains("O") { return false }
            }
            for arg in args {
                let name = String(arg.split(separator: "=").first ?? "")
                if writeParams.contains(name) { return false }
                if name.hasPrefix("--vacuum") || name.hasPrefix("--output")
                    || name.hasPrefix("--config") { return false }
            }
            switch first {
            case "systemctl":
                let subs = args.filter { !$0.hasPrefix("-") }
                let ok = ["status", "is-active", "is-enabled", "is-failed",
                          "list-units", "list-unit-files", "show", "cat"]
                guard subs.isEmpty || ok.contains(subs[0]) else { return false }
            case "docker":
                let subs = args.filter { !$0.hasPrefix("-") }
                let ok = ["ps", "stats", "images", "logs", "inspect", "version", "info"]
                guard let sub = subs.first, ok.contains(sub) else { return false }
                if args.contains("-f") || hasFollowFlag(args) { return false }
            case "ip":
                let bad = ["add", "del", "delete", "flush", "set", "replace", "change",
                           "exec"]
                guard !args.contains(where: { bad.contains($0) }) else { return false }
                // -batch/-b 从文件/stdin 批量执行任意 ip 命令，
                // ip netns exec 直接执行任意命令，都不算只读巡检
                if args.contains(where: {
                    $0 == "-b" || $0 == "-batch" || $0 == "--batch"
                        || $0.hasPrefix("-batch=") || $0.hasPrefix("--batch=")
                }) { return false }
            case "ping":
                // -f/--flood 洪水模式不算巡检（含合并写法 -fc）
                if args.contains(where: {
                    $0.hasPrefix("--flood")
                        || ($0.hasPrefix("-") && !$0.hasPrefix("--")
                            && $0.dropFirst().contains("f"))
                }) { return false }
                // 不带 -c 会一直 ping 到超时，不算巡检；次数钳上限，
                // 防 -c 100000 这类长时间占用/打流量
                var count: Int?
                for (index, arg) in args.enumerated() {
                    if arg == "-c", index + 1 < args.count {
                        count = Int(args[index + 1])
                    } else if arg.hasPrefix("-c"), arg.count > 2 {
                        count = Int(arg.dropFirst(2))
                    }
                }
                guard let count, (1...20).contains(count) else { return false }
                // 间隔过小等同洪水；-w 总时长钳上限
                for (index, arg) in args.enumerated() {
                    let value: String?
                    if arg == "-i" || arg == "-w" {
                        value = index + 1 < args.count ? args[index + 1] : nil
                    } else if arg.hasPrefix("-i"), arg.count > 2 {
                        value = String(arg.dropFirst(2))
                    } else if arg.hasPrefix("-w"), arg.count > 2 {
                        value = String(arg.dropFirst(2))
                    } else {
                        value = nil
                    }
                    if let value, let number = Double(value) {
                        if arg.hasPrefix("-i"), number < 0.2 { return false }
                        if arg.hasPrefix("-w"), number > 30 { return false }
                    }
                }
            case "top":
                guard args.contains("-b") || args.contains(where: { $0.hasPrefix("-") && $0.contains("b") })
                else { return false }
            case "dmesg":
                if args.contains("-C") || args.contains("-c") { return false }
            case "tail":
                if hasFollowFlag(args) { return false }
            case "journalctl":
                if hasFollowFlag(args) { return false }
                // 写状态/改读源的参数：--setup-keys 生成密钥、
                // --update-catalog 写目录、--cursor-file 写游标文件，
                // --file/--directory/--root/--image 改读任意路径
                let journalWrite = ["--setup-keys", "--update-catalog",
                                    "--cursor-file", "--file", "--directory",
                                    "--root", "--image", "--force"]
                if args.contains(where: { arg in
                    journalWrite.contains {
                        arg == $0 || arg.hasPrefix($0 + "=")
                    }
                }) { return false }
            default:
                break
            }
        }
        return true
    }
}

// MARK: - Plan 模式边界

enum AIPlanGuard {
    /// Plan 模式真不执行：工具调用整体禁用；没选服务器同样禁用（纯聊天）。
    static func toolsEnabled(planMode: Bool, hasServer: Bool) -> Bool {
        hasServer && !planMode
    }
    static var blockedMessage: String { L10n.c("model.planBlocked") }
}

// MARK: - 切后台断流重试决策

/// 一轮模型请求失败后怎么办。纯逻辑，可单测。
/// 关键安全边界：重试只重新发模型请求（历史里已有工具结果，模型接着续），
/// 绝不重跑已执行的服务器命令；命令执行本身失败/超时不走这里自动重试。
enum AIRetryDecision: Equatable {
    /// 回前台后自动重试一次模型请求（不重跑命令）
    case autoRetryModelOnly
    /// 不自动重试，显示「重试」按钮让用户点（同样只重试模型请求）
    case manualRetry
    /// 不重试（用户主动停止等）
    case none
}

enum AIRetryPolicy {
    /// 视为「网络中断」类、可自动重试的 URLError code
    static let networkErrorCodes: Set<Int> = [
        URLError.Code.notConnectedToInternet.rawValue,   // -1009
        URLError.Code.networkConnectionLost.rawValue,    // -1005
        URLError.Code.timedOut.rawValue,                 // -1001
        URLError.Code.cannotConnectToHost.rawValue,      // -1004
        URLError.Code.cannotFindHost.rawValue,           // -1003
        URLError.Code.dnsLookupFailed.rawValue,          // -1006
        URLError.Code.secureConnectionFailed.rawValue,   // -1200
        URLError.Code.dataNotAllowed.rawValue,           // -1020
        URLError.Code.internationalRoamingOff.rawValue,  // -1018
    ]

    static func isNetworkError(code: Int?) -> Bool {
        guard let code else { return false }
        return networkErrorCodes.contains(code)
    }

    /// - Parameters:
    ///   - errorCode: URLError code，非网络错误传 nil
    ///   - isCancellation: 用户主动停止 / 任务被取消
    ///   - alreadyAutoRetried: 本轮是否已自动重试过（只自动重试一次）
    ///   - appWasBackgrounded: 本轮期间 App 是否切过后台（断流多半因此）
    ///   - executedToolCount: 本轮已执行的服务器命令数。>0 也不影响自动重试：
    ///     重试的是模型请求，工具结果已在历史里，不会重跑命令。
    static func decide(errorCode: Int?,
                       isCancellation: Bool,
                       alreadyAutoRetried: Bool,
                       appWasBackgrounded: Bool,
                       executedToolCount: Int) -> AIRetryDecision {
        if isCancellation { return .none }
        _ = executedToolCount // 已执行命令不重跑，见上方说明
        if isNetworkError(code: errorCode), appWasBackgrounded, !alreadyAutoRetried {
            return .autoRetryModelOnly
        }
        return .manualRetry
    }

    /// 错误提示人话版：网络类说清原因和下一步，其他保留原信息。
    static func friendlyMessage(errorCode: Int?, original: String,
                                appWasBackgrounded: Bool) -> String {
        if isNetworkError(code: errorCode) {
            return L10n.c(appWasBackgrounded ? "model.retry.background" : "model.retry.network")
        }
        return original
    }
}


extension TokenUsage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0
        outputTokens = try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        cachedInputTokens = try c.decodeIfPresent(Int.self, forKey: .cachedInputTokens) ?? 0
        cacheCreationTokens = try c.decodeIfPresent(Int.self, forKey: .cacheCreationTokens) ?? 0
        requestCount = try c.decodeIfPresent(Int.self, forKey: .requestCount) ?? 0
    }
}




// MARK: - 工具卡片纯逻辑（折叠/行数/耗时/成败）

enum AIToolCardLogic {
    /// 脚本卡与工具输出卡默认折叠，长输出不刷屏
    static let defaultExpanded = false
    /// 折叠时预览的行数
    static let previewLineLimit = 2

    static func lineCount(_ text: String) -> Int {
        if text.isEmpty { return 0 }
        // 无分配计数：components 会把全文切成行数组，
        // 流式思考卡每帧调用是 O(n) 分配；数换行字节即可
        var count = 1
        for byte in text.utf8 where byte == 0x0A { count += 1 }
        if text.hasSuffix("\n") { count -= 1 }   // 末尾换行不算一行
        return count
    }

    static func preview(_ text: String, maxLines: Int = previewLineLimit) -> String {
        text.components(separatedBy: "\n").prefix(maxLines).joined(separator: "\n")
    }

    static func durationText(_ seconds: Double?) -> String {
        guard let seconds else { return "" }
        return String(format: "%.1fs", seconds)
    }

    /// 工具名 → 卡片标题
    static func scriptTitle(toolName: String?) -> String {
        switch toolName {
        case "inspect_server": return L10n.c("model.toolCard.inspect")
        case "browser_open": return L10n.c("model.toolCard.browser")
        default: return L10n.c("model.toolCard.script")
        }
    }

    /// 由工具结果文本判断成败（引擎内部的拦截/拒绝/超时文案算失败）
    static func isFailureResult(_ result: String) -> Bool {
        let prefixes = ["已拦截", "用户拒绝", "inspect_server 只允许", "没找到这台服务器",
                        "没有选目标服务器", "工具参数里没有命令", "执行超时",
                        "浏览器技能未启用", "URL 不合法", "打开网页失败",
                        "计划模式下不执行", "MCP 工具调用失败", "MCP 服务器已停用",
                        "未知工具"]
        if prefixes.contains(where: { result.hasPrefix($0) }) { return true }
        // Plan 拦截文案已本地化，按当前语言前缀再判一次
        if result.hasPrefix(L10n.c("model.planBlocked")) { return true }
        return result.contains("\n[失败]") || result.hasPrefix("[失败]")
    }
}
