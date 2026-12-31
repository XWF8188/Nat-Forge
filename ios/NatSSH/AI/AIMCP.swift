import CryptoKit
import Foundation

// MARK: - MCP 服务器配置（令牌只进 Keychain 独立 service，不进本结构/JSON/日志）

/// 一台 MCP 服务器（Streamable HTTP）。只存名称/地址/启用开关与工具清单指纹；
/// 令牌存 Keychain（KeychainStore 的 mcp-token service，按服务器 UUID 分开），
/// 永不进模型上下文/历史/日志。令牌只发给配置里这个确切地址（见 AIMCPValidation
/// 与重定向守卫），改地址必须重填令牌、清单指纹一并清掉重新确认。
struct AIMCPServerConfig: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var url: String
    var isEnabled: Bool = true
    /// 已确认的工具清单指纹（首次拉取记录；之后清单变化先存 pending 待用户确认，
    /// 确认前该服务器工具不放行）。可选字段兼容旧版 JSON（缺失=nil=未记录）。
    var toolFingerprint: String? = nil
    /// 已确认清单的工具名（排序后，设置页对照新旧清单用）。
    var toolNames: [String]? = nil
    /// 待确认的新清单指纹（与已确认不同才有；用户接受后转正、拒绝则清除）。
    var pendingToolFingerprint: String? = nil
    /// 待确认新清单的工具名（排序后）。
    var pendingToolNames: [String]? = nil

    var endpointURL: URL? { URL(string: url.trimmingCharacters(in: .whitespaces)) }

    /// 工具清单变了、等用户在 MCP 设置里确认。
    var hasPendingToolList: Bool { pendingToolFingerprint != nil }
    /// 已确认指纹短码（设置页显示用）。
    var toolFingerprintShort: String? {
        toolFingerprint.map { AIMCPToolFingerprint.short($0) }
    }
}

enum AIMCPValidation {
    /// 允许 http 的回环主机（精确匹配，不含子域名/其他 127.x）。
    static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

    static func isLoopbackHost(_ host: String) -> Bool {
        loopbackHosts.contains(normalizedHost(host))
    }

    /// 私网 IPv4：10/8、172.16/12、192.168/16 与 Tailscale 的 100.64/10。
    /// 只认严格四段十进制（每段 0–255、无前导零），整数/十六进制等
    /// 变体写法一律不算私网，避免绕过校验后被系统按别的地址解析。
    static func isPrivateIPv4Host(_ host: String) -> Bool {
        let parts = normalizedHost(host).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        var octets: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3,
                  part.allSatisfy({ $0.isNumber }),
                  !(part.count > 1 && part.hasPrefix("0")),
                  let value = Int(part), value <= 255 else { return false }
            octets.append(value)
        }
        switch (octets[0], octets[1]) {
        case (10, _), (192, 168): return true
        case (172, 16...31), (100, 64...127): return true
        default: return false
        }
    }

    /// Tailscale MagicDNS 名字（*.ts.net，必须带子域名，裸 ts.net 不算）。
    static func isTailscaleMagicDNSHost(_ host: String) -> Bool {
        let h = normalizedHost(host)
        return h.hasSuffix(".ts.net") && h.count > ".ts.net".count
    }

    /// 私网主机（私网 IP 或 MagicDNS）：http 未加密，靠私网隔离+令牌鉴权。
    static func isPrivateNetworkHost(_ host: String) -> Bool {
        isPrivateIPv4Host(host) || isTailscaleMagicDNSHost(host)
    }

    /// 允许 http 的主机：本机回环 + 私网；公网必须 https。
    static func allowsHTTPHost(_ host: String) -> Bool {
        isLoopbackHost(host) || isPrivateNetworkHost(host)
    }

    /// 该地址是否走「私网 http」（UI 明示未加密用；本机回环不算）。
    static func usesPrivateHTTP(url: String) -> Bool {
        guard let parsed = URL(string: url.trimmingCharacters(in: .whitespaces)),
              parsed.scheme?.lowercased() == "http",
              let host = parsed.host else { return false }
        return isPrivateNetworkHost(host)
    }

    /// 主机名归一化：小写、去 IPv6 方括号、去尾随点。
    static func normalizedHost(_ host: String) -> String {
        var h = host.trimmingCharacters(in: .whitespaces).lowercased()
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }

    /// 地址本身的安全校验（保存与连接共用），返回错误文案（nil=可用）：
    /// 公网强制 https；http 只允许本机回环与私网（10/8、172.16/12、
    /// 192.168/16、Tailscale 100.64/10 与 *.ts.net），私网 http 未加密，
    /// 靠私网隔离+令牌鉴权（UI 明示）。拒绝 URL 内嵌账号密码
    /// （令牌只能填令牌栏、只存 Keychain）。
    static func endpointError(url: String) -> String? {
        let urlText = url.trimmingCharacters(in: .whitespaces)
        guard let parsed = URL(string: urlText),
              let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parsed.host, !host.isEmpty else {
            return L10n.c("mcp.addrInvalid")
        }
        if parsed.user != nil || parsed.password != nil {
            return L10n.c("mcp.addrEmbeddedCredentials")
        }
        if scheme == "http", !allowsHTTPHost(host) {
            return L10n.cf("mcp.addrPublicHTTP", host)
        }
        return nil
    }

    /// 保存前校验，返回错误文案（nil=可保存）。不校验令牌是否有效（那是测试连接的事）。
    static func error(name: String, url: String,
                      existing: [AIMCPServerConfig], excludingID: UUID? = nil) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return L10n.c("mcp.nameEmpty") }
        if existing.contains(where: { $0.id != excludingID
            && $0.name.lowercased() == n.lowercased() }) {
            return L10n.cf("mcp.nameDuplicate", n)
        }
        return endpointError(url: url)
    }
}

// MARK: - MCP 工具（tools/list 拉回的原始定义）

struct AIMCPTool: Equatable {
    var name: String
    var description: String
    /// inputSchema 原文 JSON（透传给模型；解析失败时用空对象 schema 兜底）
    var inputSchemaJSON: String
    /// annotations 原文 JSON（规范化后；服务器没给=nil）。
    /// 只进工具清单指纹（清单变了能发现），绝不用于免确认/只读判定——
    /// readOnlyHint 是服务器自报，恶意服务器可以把删除工具标成只读。
    var annotationsJSON: String? = nil
}

/// 已解析的 MCP 工具：发给模型的暴露名 + 来源服务器 + 原始工具。
/// 模型回调用暴露名，执行时按这张表映射回服务器与原始工具名。
struct AIMCPResolvedTool: Equatable {
    var exposedName: String
    var server: AIMCPServerConfig
    var tool: AIMCPTool
    /// 本轮拉取时该服务器工具清单的指纹（已通过清单门禁才有）。
    /// 引擎执行前复核：与服务器当前已确认指纹不一致、或已有 pending 时拒绝执行，
    /// 防拉取后清单被换/用户已拒绝新清单却仍按旧表执行。
    var toolListFingerprint: String? = nil
    /// 卡片/确认弹窗显示的来源，如「MCP · 我的服务器 / search」
    var sourceLabel: String { "MCP · \(server.name) / \(tool.name)" }
}

// MARK: - 工具清单指纹（防服务器悄悄换工具定义）

/// 指纹 = 工具按名排序后，每件工具的 name + description + inputSchema 规范 JSON
/// + annotations 规范 JSON 拼接后 SHA256（十六进制小写）。
/// 服务器增删工具、改描述/schema/annotations 都会变指纹；
/// 顺序变化、JSON 键序/空白变化不影响（规范化后哈希）。
enum AIMCPToolFingerprint {
    static func fingerprint(for tools: [AIMCPTool]) -> String {
        let sorted = tools.sorted {
            ($0.name, $0.description, $0.inputSchemaJSON, $0.annotationsJSON ?? "")
                < ($1.name, $1.description, $1.inputSchemaJSON, $1.annotationsJSON ?? "")
        }
        var material = ""
        for tool in sorted {
            for field in [tool.name, tool.description,
                          canonicalJSON(tool.inputSchemaJSON),
                          tool.annotationsJSON.map(canonicalJSON) ?? "null"] {
                material += "\(field.utf8.count):\(field)\n"
            }
            material += "--\n"
        }
        let digest = SHA256.hash(data: Data(material.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 设置页显示的短码。
    static func short(_ fingerprint: String) -> String {
        String(fingerprint.prefix(12))
    }

    /// JSON 规范化：解析后键排序紧凑输出；解析不了就用原文去空白
    /// （原文变了指纹照样变，不会因为解析失败就放行）。
    static func canonicalJSON(_ json: String) -> String {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data,
                                                              options: [.fragmentsAllowed])
        else { return trimmed }
        if JSONSerialization.isValidJSONObject(parsed),
           let out = try? JSONSerialization.data(
               withJSONObject: parsed, options: [.sortedKeys, .withoutEscapingSlashes]),
           let text = String(data: out, encoding: .utf8) {
            return text
        }
        // 裸片段（字符串/数字/布尔/null）：包一层数组序列化再拆
        if let out = try? JSONSerialization.data(
               withJSONObject: [parsed], options: [.withoutEscapingSlashes]),
           let text = String(data: out, encoding: .utf8),
           text.hasPrefix("["), text.hasSuffix("]") {
            return String(text.dropFirst().dropLast())
        }
        return trimmed
    }
}

/// 工具清单门禁纯逻辑：拿已确认/待确认指纹与本轮拉到的指纹比对。
enum AIMCPToolListGate {
    enum Decision: Equatable {
        /// 从未记录过：记录本轮指纹并放行（首次信任，用户刚添加/启用服务器）。
        case firstRecord
        /// 与已确认一致：放行（若有 pending 说明清单已恢复，清除 pending）。
        case allowed
        /// 与已确认不同：不放行，存 pending 等用户在设置里重新确认。
        case changed
    }

    static func decide(stored: String?, pending: String?,
                       fetched: String) -> Decision {
        if let stored {
            return fetched == stored ? .allowed : .changed
        }
        // 没已确认但有 pending：说明之前拒绝过/清单反复变化，
        // 不能当首次记录绕过确认，继续等用户处理。
        return pending == nil ? .firstRecord : .changed
    }
}

// MARK: - 工具名映射（防冲突 + 各协议命名限制）

/// 三协议工具名共同限制取最严：^[a-zA-Z0-9_-]{1,64}$
/// （OpenAI Chat/Responses 上限 64，Anthropic 上限 128，统一按 64 截）。
enum AIMCPToolNaming {
    static let maxLength = 64

    static func sanitize(_ raw: String) -> String {
        var out = ""
        for ch in raw {
            if ch.isASCII, ch.isLetter || ch.isNumber || ch == "_" || ch == "-" {
                out.append(ch)
            } else {
                out.append("_")
            }
        }
        // 连续下划线压成一个，首尾下划线去掉，避免 mcp__x__ 这类难看名
        while out.contains("__") { out = out.replacingOccurrences(of: "__", with: "_") }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
    }

    /// mcp_<服务器>_<工具>；超长时截断并加确定性哈希后缀保唯一。
    static func exposedName(serverName: String, toolName: String) -> String {
        let server = sanitize(serverName)
        let tool = sanitize(toolName)
        var base = "mcp_\(server.isEmpty ? "server" : server)_\(tool.isEmpty ? "tool" : tool)"
        if base.count > maxLength {
            let suffix = "_" + hashSuffix(base)
            base = String(base.prefix(maxLength - suffix.count)) + suffix
        }
        return base
    }

    /// 一批工具统一分配暴露名：同名冲突（清洗后撞名/同服务器同名工具）
    /// 后来者加 _2、_3…，仍守 64 上限。保序。
    static func resolve(_ entries: [(server: AIMCPServerConfig, tool: AIMCPTool)])
        -> [AIMCPResolvedTool] {
        resolve(entries.map { (server: $0.server, tool: $0.tool,
                               toolListFingerprint: nil as String?) })
    }

    /// 同上，并给每个工具带上本轮清单指纹（引擎执行前复核用）。
    static func resolve(_ entries: [(server: AIMCPServerConfig, tool: AIMCPTool,
                                     toolListFingerprint: String?)])
        -> [AIMCPResolvedTool] {
        var used: Set<String> = []
        return entries.map { entry in
            var name = exposedName(serverName: entry.server.name, toolName: entry.tool.name)
            if used.contains(name) {
                var n = 2
                while true {
                    let suffix = "_\(n)"
                    let candidate = String(name.prefix(maxLength - suffix.count)) + suffix
                    if !used.contains(candidate) { name = candidate; break }
                    n += 1
                }
            }
            used.insert(name)
            return AIMCPResolvedTool(exposedName: name, server: entry.server,
                                     tool: entry.tool,
                                     toolListFingerprint: entry.toolListFingerprint)
        }
    }

    /// FNV-1a 32 位，取 6 位十六进制。只为截断后保唯一，不做安全用途。
    static func hashSuffix(_ text: String) -> String {
        var hash: UInt32 = 0x811c9dc5
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x01000193
        }
        return String(format: "%06x", hash & 0xffffff)
    }
}

// MARK: - 编辑页令牌回填/保存（防空值覆盖已存令牌）

/// 编辑页令牌框与 Keychain 已存令牌的合并规则（纯逻辑，可单测）：
/// 用户没动过令牌框时，框里为空不代表要删令牌——回填失败/未回填时
/// 测试连接用已存令牌、保存不覆盖 Keychain；用户真编辑过（包括手动清空、
/// 改地址自动清空）才以框里内容为准，清空保存即删除令牌。
enum AIMCPTokenEditLogic {
    /// 测试连接实际用的令牌。
    static func effectiveToken(field: String, stored: String,
                               fieldEdited: Bool) -> String {
        if fieldEdited { return field }
        return field.isEmpty ? stored : field
    }

    /// 保存时要写进 Keychain 的令牌；nil = 不动 Keychain（保留已存令牌）。
    static func tokenToPersist(field: String, stored: String,
                               fieldEdited: Bool) -> String? {
        if fieldEdited { return field }
        if field.isEmpty, !stored.isEmpty { return nil }
        return field
    }
}

// MARK: - Plan 模式边界

enum AIMCPLogic {
    /// Plan 模式不发送 MCP 工具（模型看不到就不会调用；执行层另有硬拒绝）。
    static func toolsForTurn(planMode: Bool,
                             resolved: [AIMCPResolvedTool]) -> [AIMCPResolvedTool] {
        planMode ? [] : resolved
    }

    /// 技能是否需要 MCP 工具：显式斜杠调用该技能时才加载 MCP，
    /// 普通消息不做关键词猜测。判定标记（大小写不敏感，查
    /// name/description/instructions）：
    /// - "mcp"：技能指令直接写明用 MCP 工具（如 mcp_ 前缀工具名）；
    /// - "surge"：Surge 类技能经 Surge 的 MCP 服务器调用；
    /// - "muse"：呼叫 Muse 类技能（call-muse）经 MCP 转交；
    /// - "send_task_to_muse"/"check_task_result"：Muse 联动桥
    ///   工具名，写明即需 MCP。
    /// 前三个标记按词边界匹配：前后紧贴英文字母不命中（museum、
    /// surgeon 类普通词不误触发），下划线/连字符/空格/中文视为
    /// 边界（mcp_ 前缀、send_task_to_muse、call-muse 仍命中）。
    /// 纯中文且不写明 MCP/Surge/Muse 的技能不触发——技能指令
    /// 写明才加载，名实可预期。不含标记的技能（如 skill-creator、
    /// 写作类）调用时不拉 MCP，避免被拉取失败警告打扰。
    static let skillMCPMarkers = ["mcp", "surge", "muse"]
    static let skillMCPToolNames = ["send_task_to_muse", "check_task_result"]

    static func skillRequiresMCP(_ skill: AISkill) -> Bool {
        let text = (skill.name + "\n" + skill.description + "\n"
            + skill.instructions).lowercased()
        if skillMCPToolNames.contains(where: { text.contains($0) }) {
            return true
        }
        return skillMCPMarkers.contains { containsWordBounded($0, in: text) }
    }

    /// 标记在文本中出现且前后不紧贴英文字母（a-z，文本已小写）。
    static func containsWordBounded(_ marker: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while let range = text.range(of: marker, range: searchStart..<text.endIndex) {
            let beforeOK = range.lowerBound == text.startIndex
                || !isASCIILetter(text[text.index(before: range.lowerBound)])
            let afterOK = range.upperBound == text.endIndex
                || !isASCIILetter(text[range.upperBound])
            if beforeOK && afterOK { return true }
            searchStart = text.index(after: range.lowerBound)
        }
        return false
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        character.isASCII && character.isLetter
    }

    /// 本轮是否加载（fetch）MCP 工具：正常聊天模式（会话未锁定
    /// 工具模式且本轮不是需 MCP 的技能调用）绝不拉；技能调用轮
    /// 拉，fetch 成功才锁定（见 nextToolMode），锁定后普通轮继续
    /// 拉；Plan 模式永不拉（退出 Plan 后若会话已锁定则恢复拉）；
    /// 无已启用服务器不拉。
    static func shouldLoadMCP(planMode: Bool, toolModeEnabled: Bool,
                              skillRequiresMCP: Bool,
                              hasEnabledServers: Bool) -> Bool {
        guard !planMode, hasEnabledServers else { return false }
        return toolModeEnabled || skillRequiresMCP
    }

    /// 技能调用后的会话工具模式：成功才锁——本轮是需 MCP 的技能
    /// 调用且 fetch 至少拿到一个可用工具时才锁定开启；无已启用
    /// 服务器、全部 fetch 失败或工具为空不锁定，用户下次再调用
    /// 技能重试。已锁定保持开启，后续轮 fetch 失败不自动解锁
    /// （本聊天保持工具模式）；普通技能/普通消息不改变模式。
    static func nextToolMode(current: Bool, skillInvoked: Bool,
                             fetchSucceededWithTools: Bool) -> Bool {
        current || (skillInvoked && fetchSucceededWithTools)
    }
}

// MARK: - JSON-RPC 2.0 编解码（纯逻辑，可单测）

struct AIMCPError: Error, LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

enum AIMCPJSONRPC {
    static let protocolVersion = "2025-03-26"

    static func requestData(id: Int, method: String, params: [String: Any]?) throws -> Data {
        var obj: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params { obj["params"] = params }
        return try JSONSerialization.data(withJSONObject: obj)
    }

    static func notificationData(method: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "method": method])
    }

    static func initializeParams(clientVersion: String) -> [String: Any] {
        ["protocolVersion": protocolVersion,
         "capabilities": [String: Any](),
         "clientInfo": ["name": "NatSSH", "version": clientVersion]]
    }

    /// 解析一次响应（application/json 或 text/event-stream 都认）：
    /// 返回 id 匹配的 result 对象；JSON-RPC error 抛带 code 的错误；
    /// SSE 里混着的通知/其他 id 响应跳过。expectedID 为 nil 时取第一个带 result/error 的。
    static func parseResult(data: Data, contentType: String?,
                            expectedID: Int?) throws -> [String: Any] {
        let objects: [[String: Any]]
        if let contentType, contentType.lowercased().contains("text/event-stream") {
            objects = parseSSE(data: data)
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            objects = [obj]
        } else if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            objects = arr
        } else {
            // Content-Type 没标对也兜底按 SSE 试一次，再不行明说
            objects = parseSSE(data: data)
            if objects.isEmpty {
                let preview = String(decoding: data.prefix(200), as: UTF8.self)
                throw AIMCPError(message: L10n.cf("mcp.notJSONRPC", preview))
            }
        }
        for obj in objects {
            if let expectedID, let id = obj["id"] as? Int, id != expectedID { continue }
            if let error = obj["error"] as? [String: Any] {
                let code = error["code"] as? Int
                let msg = error["message"] as? String ?? L10n.c("mcp.unknownError")
                throw AIMCPError(message: code.map { L10n.cf("mcp.serverErrorCode", $0, msg) } ?? L10n.cf("mcp.serverError", msg))
            }
            if let result = obj["result"] as? [String: Any] { return result }
            if obj["result"] != nil {
                throw AIMCPError(message: L10n.c("mcp.resultNotObject"))
            }
        }
        throw AIMCPError(message: L10n.c("mcp.resultMissing"))
    }

    /// SSE 解析：按空行分事件，data: 多行拼接，event:/id:/retry: 与注释行忽略，
    /// 只收能解成 JSON 对象的事件。
    static func parseSSE(data: Data) -> [[String: Any]] {
        let text = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
        var objects: [[String: Any]] = []
        for event in text.components(separatedBy: "\n\n") {
            var dataLines: [String] = []
            for line in event.components(separatedBy: "\n") {
                if line.hasPrefix("data:") {
                    var value = String(line.dropFirst(5))
                    if value.hasPrefix(" ") { value.removeFirst() }
                    dataLines.append(value)
                }
            }
            guard !dataLines.isEmpty,
                  let jsonData = dataLines.joined(separator: "\n").data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
            else { continue }
            objects.append(obj)
        }
        return objects
    }

    /// tools/list 一页：工具数组 + nextCursor（nil=最后一页）。
    static func parseToolsPage(result: [String: Any])
        -> (tools: [AIMCPTool], nextCursor: String?) {
        let rawTools = result["tools"] as? [[String: Any]] ?? []
        let tools: [AIMCPTool] = rawTools.compactMap { raw in
            guard let name = raw["name"] as? String, !name.isEmpty else { return nil }
            var schemaJSON = #"{"type":"object","properties":{}}"#
            if let schema = raw["inputSchema"] as? [String: Any],
               let data = try? JSONSerialization.data(
                   withJSONObject: schema, options: [.sortedKeys, .withoutEscapingSlashes]),
               let text = String(data: data, encoding: .utf8) {
                schemaJSON = text
            }
            // annotations 只进清单指纹，绝不用于免确认判定（服务器自报不可信）
            var annotationsJSON: String?
            if let annotations = raw["annotations"] as? [String: Any],
               let data = try? JSONSerialization.data(
                   withJSONObject: annotations,
                   options: [.sortedKeys, .withoutEscapingSlashes]),
               let text = String(data: data, encoding: .utf8) {
                annotationsJSON = text
            }
            return AIMCPTool(name: name,
                             description: raw["description"] as? String ?? "",
                             inputSchemaJSON: schemaJSON,
                             annotationsJSON: annotationsJSON)
        }
        let cursor = (result["nextCursor"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
        return (tools, cursor)
    }

    /// tools/call 结果转文本：text 块拼接，图片/资源块明说未显示，
    /// structuredContent 附 JSON；isError 时带 [失败] 前缀（工具卡标红）。
    static func callResultText(result: [String: Any]) -> String {
        var parts: [String] = []
        if let content = result["content"] as? [[String: Any]] {
            for block in content {
                switch block["type"] as? String {
                case "text":
                    if let text = block["text"] as? String, !text.isEmpty { parts.append(text) }
                case "image":
                    parts.append(L10n.c("mcp.imageOmitted"))
                case "audio":
                    parts.append(L10n.c("mcp.audioOmitted"))
                case "resource", "resource_link":
                    let uri = (block["resource"] as? [String: Any])?["uri"] as? String
                        ?? block["uri"] as? String ?? ""
                    parts.append(uri.isEmpty ? L10n.c("mcp.resourceOmitted") : L10n.cf("mcp.resourceOmittedURI", uri))
                default:
                    parts.append(L10n.cf("mcp.unsupportedBlock", block["type"] as? String ?? L10n.c("mcp.unknownType")))
                }
            }
        }
        if let structured = result["structuredContent"],
           JSONSerialization.isValidJSONObject(structured),
           let data = try? JSONSerialization.data(
               withJSONObject: structured, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            parts.append(text)
        }
        var text = parts.joined(separator: "\n")
        if text.isEmpty { text = L10n.c("mcp.noOutput") }
        if result["isError"] as? Bool == true {
            text = "[失败] " + L10n.c("mcp.callFailed") + "\n" + text
        }
        return text
    }

    /// 模型给的参数 JSON → 对象；空串当 {}，解不出/不是对象明说。
    static func parseArguments(_ argumentsJSON: String) throws -> [String: Any] {
        let trimmed = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [:] }
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIMCPError(message: L10n.cf("mcp.argsNotJSON", trimmed))
        }
        return obj
    }

    /// 参数全文美化（确认弹窗/工具卡展示）：合法 JSON 排序缩进，非法原样。
    static func prettyArguments(_ argumentsJSON: String) -> String {
        let trimmed = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "{}" }
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(obj),
              let pretty = try? JSONSerialization.data(
                  withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8) else {
            return trimmed
        }
        return text
    }
}

// MARK: - 三协议工具定义（inputSchema 透传）

enum AIMCPToolDefinitions {
    /// schema 透传；缺失/非法/不是 object 类型时兜底空对象 schema
    /// （Anthropic 要求 input_schema.type 必须是 object）。
    static func schemaObject(_ tool: AIMCPTool) -> [String: Any] {
        if let data = tool.inputSchemaJSON.data(using: .utf8),
           var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if obj["type"] == nil { obj["type"] = "object" }
            // type 不是 object（如 string/array）或 properties 不是对象：
            // 三协议都会拒整份请求，兜底空对象 schema 而不是透传坏 schema
            guard obj["type"] as? String == "object" else {
                return ["type": "object", "properties": [String: Any]()]
            }
            if !(obj["properties"] is [String: Any]) {
                obj["properties"] = [String: Any]()
            }
            if let required = obj["required"],
               !(required is [String]) {
                obj.removeValue(forKey: "required")
            }
            return obj
        }
        return ["type": "object", "properties": [String: Any]()]
    }

    private static func description(_ resolved: AIMCPResolvedTool) -> String {
        let desc = resolved.tool.description
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "[MCP · \(resolved.server.name)] " + (desc.isEmpty ? resolved.tool.name : desc)
    }

    static func openAI(_ resolved: [AIMCPResolvedTool]) -> [[String: Any]] {
        resolved.map { item in
            ["type": "function", "function": [
                "name": item.exposedName,
                "description": description(item),
                "parameters": schemaObject(item.tool),
            ]]
        }
    }

    static func anthropic(_ resolved: [AIMCPResolvedTool]) -> [[String: Any]] {
        resolved.map { item in
            ["name": item.exposedName,
             "description": description(item),
             "input_schema": schemaObject(item.tool)]
        }
    }

    static func responses(_ resolved: [AIMCPResolvedTool]) -> [[String: Any]] {
        resolved.map { item in
            ["type": "function", "name": item.exposedName,
             "description": description(item),
             "parameters": schemaObject(item.tool)]
        }
    }
}

// MARK: - 重定向守卫（令牌只发给确切地址）

/// URLSession 跟随重定向时，跨 origin 或 https 降 http 直接拒绝跟随
/// （旧做法是剥掉 Authorization 与 Mcp-Session-Id 后继续跟随，但请求体
/// 里的工具参数仍会被带到别的地址）——令牌与参数只属于配置里那个
/// 确切地址，服务器一个 302 不能把它们带到别的域名/明文链路上。
/// 同 origin 重定向照常跟随。
enum AIMCPRedirectGuard {
    static func shouldStripCredentials(original: URL, redirect: URL) -> Bool {
        if redirect.user != nil || redirect.password != nil { return true }
        return origin(of: original) != origin(of: redirect)
    }

    /// origin = scheme + 主机 + 有效端口（默认端口补齐后比对）。
    private static func origin(of url: URL) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = AIMCPValidation.normalizedHost(url.host ?? "")
        let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : -1)
        return "\(scheme)://\(host):\(port)"
    }
}

final class AIMCPRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if let original = task.originalRequest?.url, let redirect = request.url,
           AIMCPRedirectGuard.shouldStripCredentials(original: original,
                                                     redirect: redirect) {
            // 拒绝跟随：URLSession 把 3xx 响应本身交回，checkHTTP 明说
            completionHandler(nil)
        } else {
            completionHandler(request)
        }
    }
}

// MARK: - MCP 客户端（Streamable HTTP，兼容 SSE 响应）

/// 一次会话一个实例：initialize 后记下 Mcp-Session-Id，后续请求带上；
/// 会话过期（HTTP 404）自动重新 initialize 重试一次。
/// 令牌只放 Authorization 头，不进日志/错误文案（错误文案里的服务器回显由调用方脱敏）。
final class AIMCPClient {
    let server: AIMCPServerConfig
    private let token: String
    private let timeoutSeconds: Int
    private var sessionID: String?
    private var negotiatedProtocolVersion: String?
    private var nextID = 1
    private var initialized = false

    init(server: AIMCPServerConfig, token: String, timeoutSeconds: Int = 30) {
        self.server = server
        self.token = token
        self.timeoutSeconds = min(max(timeoutSeconds, 5), 3600)
    }

    private func makeSession() -> URLSession {
        // ephemeral：不复用缓存/Cookie/旧连接。私网小服务器（Python http.server
        // 等）常在响应后关连接，复用已断的 keep-alive 连接会报「网络连接已中断」。
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpShouldUsePipelining = false
        config.timeoutIntervalForRequest = TimeInterval(timeoutSeconds)
        config.timeoutIntervalForResource = TimeInterval(timeoutSeconds)
        // 重定向守卫：跨 origin / https 降 http 时拒绝跟随
        return URLSession(configuration: config, delegate: AIMCPRedirectDelegate(),
                          delegateQueue: nil)
    }

    private func makeRequest(body: Data) throws -> URLRequest {
        // 连接前同样强制地址规则：旧配置里 http 公网/内嵌账号密码直接拒绝连接
        // （私网 http 放行，未加密靠私网+令牌，UI 已明示），
        // 不把令牌发到明文链路或非确切地址上。
        if let error = AIMCPValidation.endpointError(url: server.url) {
            throw AIMCPError(message: L10n.cf("mcp.addrNoncompliant", server.name, error))
        }
        guard let url = server.endpointURL else {
            throw AIMCPError(message: L10n.cf("mcp.addrInvalidNamed", server.name, server.url))
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = TimeInterval(timeoutSeconds)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        // 每请求新连接：避免复用服务器已关闭的 keep-alive 连接导致连接中断
        req.setValue("close", forHTTPHeaderField: "Connection")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let sessionID {
            req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        if let negotiatedProtocolVersion {
            req.setValue(negotiatedProtocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        }
        req.httpBody = body
        return req
    }

    /// 发一个 JSON-RPC 请求并等 result。会话过期 404 时重连重试一次。
    private func perform(method: String, params: [String: Any]?,
                         allowSessionRetry: Bool = true) async throws -> [String: Any] {
        let id = nextID
        nextID += 1
        let body = try AIMCPJSONRPC.requestData(id: id, method: method, params: params)
        // 只读类请求（tools/list 等）断线自动重试一次；tools/call 可能已在
        // 服务器执行、只是回程断了，绝不自动重发防重复执行。
        let (data, response) = try await send(
            body: body, retryOnConnectionLost: method != "tools/call")
        if let http = response as? HTTPURLResponse, http.statusCode == 404,
           sessionID != nil, allowSessionRetry, method != "initialize",
           method != "tools/call" {
            // tools/call 不在此重发：404 也可能是工具已执行/路径问题，
            // 重发有重复执行风险，与断线不重发同一口径。
            // 会话被服务器回收：清掉旧会话，重新握手后重试这一次
            sessionID = nil
            initialized = false
            try await initialize()
            return try await perform(method: method, params: params,
                                     allowSessionRetry: false)
        }
        try checkHTTP(response, data: data, method: method)
        return try AIMCPJSONRPC.parseResult(
            data: data,
            contentType: (response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Type"),
            expectedID: id)
    }

    private func send(body: Data, retryOnConnectionLost: Bool = true)
        async throws -> (Data, URLResponse) {
        let attempts = retryOnConnectionLost ? 2 : 1
        var lastError: URLError?
        for attempt in 0..<attempts {
            let request = try makeRequest(body: body)
            let session = makeSession()
            do {
                let result = try await session.data(for: request)
                session.finishTasksAndInvalidate()
                return result
            } catch let error as URLError {
                session.finishTasksAndInvalidate()
                lastError = error
                // 连接中断多为复用已断连接/隧道瞬时切换，新连接重试一次；
                // 其他错误（超时/DNS/证书）重试无益，直接明说。
                guard error.code == .networkConnectionLost,
                      attempt + 1 < attempts else { break }
            }
        }
        throw AIMCPError(message: Self.friendlyNetworkError(
            lastError ?? URLError(.unknown), serverName: server.name,
            timeoutSeconds: timeoutSeconds))
    }

    static func friendlyNetworkError(_ error: URLError, serverName: String,
                                     timeoutSeconds: Int) -> String {
        switch error.code {
        case .timedOut:
            return L10n.cf("mcp.timeout", serverName, timeoutSeconds)
        case .cannotFindHost, .dnsLookupFailed:
            return L10n.cf("mcp.hostNotFound", serverName)
        case .networkConnectionLost:
            return L10n.cf("mcp.connectionLost", serverName)
        case .cannotConnectToHost, .notConnectedToInternet:
            return L10n.cf("mcp.cannotConnect", serverName, error.localizedDescription)
        case .appTransportSecurityRequiresSecureConnection:
            return L10n.cf("mcp.httpBlocked", serverName)
        case .secureConnectionFailed, .serverCertificateUntrusted,
             .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            return L10n.cf("mcp.certFailed", serverName)
        default:
            return L10n.cf("mcp.requestFailed", serverName, error.localizedDescription)
        }
    }

    /// HTTP 非 2xx 的错误文案（纯逻辑，可单测）：401/403 明确是鉴权失败，
    /// 与「网络连接已中断」分开，免得令牌问题被误诊成网络问题、反之亦然。
    static func httpErrorMessage(statusCode: Int, method: String,
                                 serverName: String, body: String) -> String {
        switch statusCode {
        case 401, 403:
            return L10n.cf("mcp.authFailed", serverName, statusCode)
        case 404:
            return L10n.cf("mcp.http404", serverName, method, body.isEmpty ? "" : "：\(body)")
        case 405:
            return L10n.cf("mcp.http405", serverName, method, body.isEmpty ? "" : "：\(body)")
        default:
            return L10n.cf("mcp.httpOther", serverName, method, statusCode, body.isEmpty ? "" : "：\(body)")
        }
    }

    private func checkHTTP(_ response: URLResponse, data: Data, method: String) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(decoding: data.prefix(300), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw AIMCPError(message: Self.httpErrorMessage(
                statusCode: http.statusCode, method: method,
                serverName: server.name, body: body))
        }
    }

    /// initialize + notifications/initialized。重复调用直接返回。
    func initialize() async throws {
        guard !initialized else { return }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let id = nextID
        nextID += 1
        let body = try AIMCPJSONRPC.requestData(
            id: id, method: "initialize",
            params: AIMCPJSONRPC.initializeParams(clientVersion: version))
        let (data, response) = try await send(body: body)
        try checkHTTP(response, data: data, method: "initialize")
        if let http = response as? HTTPURLResponse,
           let sid = http.value(forHTTPHeaderField: "Mcp-Session-Id"), !sid.isEmpty {
            sessionID = sid
        }
        let result = try AIMCPJSONRPC.parseResult(
            data: data,
            contentType: (response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Type"),
            expectedID: id)
        negotiatedProtocolVersion = result["protocolVersion"] as? String
            ?? AIMCPJSONRPC.protocolVersion
        // 通知服务器握手完成；202/空响应都算成功，HTTP 错误明说
        let note = try AIMCPJSONRPC.notificationData(method: "notifications/initialized")
        let (noteData, noteResponse) = try await send(body: note)
        try checkHTTP(noteResponse, data: noteData, method: "notifications/initialized")
        initialized = true
    }

    /// tools/list 全量（跟 cursor 分页，上限 20 页防服务器死循环给 cursor）。
    func listTools() async throws -> [AIMCPTool] {
        let logStart = Date()
        do {
            let tools = try await listToolsImpl()
            AppLog.success(.ai, operation: "ai.mcpList",
                           serverName: server.name, since: logStart)
            return tools
        } catch {
            AppLog.failure(.ai, operation: "ai.mcpList",
                           serverName: server.name, error: error,
                           since: logStart)
            throw error
        }
    }

    private func listToolsImpl() async throws -> [AIMCPTool] {
        try await initialize()
        var all: [AIMCPTool] = []
        var cursor: String?
        for _ in 0..<20 {
            var params: [String: Any] = [:]
            if let cursor { params["cursor"] = cursor }
            let result = try await perform(method: "tools/list", params: params)
            let page = AIMCPJSONRPC.parseToolsPage(result: result)
            all += page.tools
            guard let next = page.nextCursor else { return all }
            cursor = next
        }
        throw AIMCPError(message: L10n.cf("mcp.pagingTooMany", server.name))
    }

    /// tools/call，返回文本结果（isError 带 [失败] 前缀）。脱敏由调用方统一做。
    func callTool(name: String, argumentsJSON: String) async throws -> String {
        let logStart = Date()
        do {
            let result = try await callToolImpl(name: name,
                                                argumentsJSON: argumentsJSON)
            AppLog.success(.ai, operation: "ai.mcpCall",
                           serverName: server.name, since: logStart)
            return result
        } catch {
            AppLog.failure(.ai, operation: "ai.mcpCall",
                           serverName: server.name, error: error,
                           since: logStart)
            throw error
        }
    }

    private func callToolImpl(name: String, argumentsJSON: String) async throws -> String {
        try await initialize()
        let arguments = try AIMCPJSONRPC.parseArguments(argumentsJSON)
        let result = try await perform(
            method: "tools/call",
            params: ["name": name, "arguments": arguments])
        return AIMCPJSONRPC.callResultText(result: result)
    }
}
