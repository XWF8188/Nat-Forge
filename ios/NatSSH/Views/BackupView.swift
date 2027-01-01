import Foundation
import SwiftUI
import CryptoKit
import CommonCrypto
import UniformTypeIdentifiers
import UIKit

/// 备份与恢复：导出/导入 App 全部数据。
/// 含：服务器配置、部署预设、主机指纹、终端命令片段、AI 服务商/设置/聊天历史/
/// 已发送消息/Open Chats、技能、记忆库、MCP 配置、阈值/外观/语言等设置。
/// 凭据（SSH 密码/私钥/口令、API Key、SOCKS5 密码、MCP 令牌）只进加密备份
/// （PBKDF2-HMAC-SHA256 21 万轮 + AES-256-GCM，用户自设密码）；
/// 明文备份不含任何凭据，导入后需重填。面容解锁开关是本机安全设置，不随备份迁移。
enum BackupService {
    static let format = "natssh-backup"
    static let currentVersion = 2

    struct Envelope: Codable {
        var format: String
        var version: Int
        var createdAt: String
        var appVersion: String
        var encrypted: Bool
        var includesCredentials: Bool
        var salt: String?        // base64，加密时
        var sealedBox: String?   // base64 AES-GCM combined，加密时
        var payload: Payload?    // 明文时（不含凭据）
    }

    struct Payload: Codable {
        /// UserDefaults 键 → plist 序列化后 base64
        var defaults: [String: String]
        /// 凭据键 → 值（仅加密备份内出现）
        var credentials: [String: String]
        /// 逐项勾选的类别；旧备份无此字段，视为全部类别。
        var selectedCategories: [String]? = nil
    }

    enum Category: String, CaseIterable, Identifiable {
        case servers, presets, hostkeys, providers, chats, skills, memory,
             context, mcp, usageStats, settings, snippets, applog
        var id: String { rawValue }
        var manifestKey: String { "backup.m.\(rawValue)" }
    }

    static func category(forKey key: String) -> Category? {
        switch key {
        case "servers.v1": return .servers
        case "ai.providers.v1", "ai.activeProviderID": return .providers
        case "ai.settings.v1", "ai.conversations.v1", "ai.sentMessages.v1",
             "ai.openChatIDs.v1": return .chats
        case "ai.skills.v1": return .skills
        case "ai.memories.v1": return .memory
        case "ai.contextFiles.v1", "ai.profiles.v1": return .context
        case "ai.mcpServers.v1": return .mcp
        case "ai.usageStats.v1": return .usageStats
        case "appearance", "appLanguage", "Feather.userInterfaceStyle":
            return .settings
        case "terminal.snippets.v1": return .snippets
        case "appLog.entries.v1": return .applog
        default:
            if key.hasPrefix("forgePreset.") { return .presets }
            if key.hasPrefix("hostkey.") { return .hostkeys }
            if key.hasPrefix("statusThresholds.")
                || key.hasPrefix("settingsSectionExpanded.")
                || key.hasPrefix("APP.") { return .settings }
            return nil
        }
    }

    static func category(forCredentialKey key: String) -> Category? {
        if key.hasPrefix("sshPassword.") || key.hasPrefix("sshPrivateKey.")
            || key.hasPrefix("sshPrivateKeyPassphrase.") { return .servers }
        if key.hasPrefix("apiKey.") || key == "socks5Password" { return .providers }
        if key.hasPrefix("mcpToken.") { return .mcp }
        return nil
    }

    enum BackupError: LocalizedError {
        case notBackup, unsupportedVersion(Int), wrongPassword, corrupted, io(String)
        var errorDescription: String? {
            // 错误文案跟随 App 语言（与界面同一 AppStorage 键）
            let language = AppLanguage(
                rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "")
                ?? .zhHans
            switch self {
            case .notBackup: return L10n.t("backup.err.notBackup", language)
            case .unsupportedVersion(let v):
                return String(format: L10n.t("backup.err.unsupportedVersion", language),
                              "\(v)", "\(currentVersion)")
            case .wrongPassword: return L10n.t("backup.err.wrongPassword", language)
            case .corrupted: return L10n.t("backup.err.corrupted", language)
            case .io(let m): return m
            }
        }
    }

    // MARK: - 备份范围（白名单，一项不落但不带系统杂项）

    static let exactKeys: Set<String> = [
        "servers.v1",
        "ai.providers.v1", "ai.activeProviderID", "ai.settings.v1",
        "ai.conversations.v1", "ai.skills.v1", "ai.sentMessages.v1",
        "ai.memories.v1", "ai.contextFiles.v1", "ai.profiles.v1", "ai.mcpServers.v1", "ai.openChatIDs.v1",
        "ai.usageStats.v1", "appLog.entries.v1",
        "appearance", "appLanguage", "terminal.snippets.v1",
        "Feather.userInterfaceStyle",
    ]
    static let keyPrefixes = [
        "forgePreset.", "hostkey.",
        "statusThresholds.", "settingsSectionExpanded.", "APP.",
    ]
    /// 本机安全设置不迁移：换机后由用户在新机重新开启。
    static let excludedKeys: Set<String> = ["faceIDLockEnabled"]
    /// 已移除功能（桌面小组件/文字大小选择）：旧备份里的这些键
    /// 导入时静默丢弃，不让整份旧备份因已删功能被判损坏。
    static let legacyIgnoredKeys: Set<String> = [
        "widget.serverName", "widget.host", "widget.port",
        "settingsSectionExpanded.widget", "appTextSize",
    ]

    static func isBackupKey(_ key: String) -> Bool {
        if excludedKeys.contains(key) || legacyIgnoredKeys.contains(key) {
            return false
        }
        if exactKeys.contains(key) { return true }
        return keyPrefixes.contains { key.hasPrefix($0) }
    }

    /// 导出前清单（与实际收集范围一致，名实审计用），文案走 L10n 跟随语言。
    static let manifestKeys = Category.allCases.map(\.manifestKey)
    static func manifestLines(_ language: AppLanguage) -> [String] {
        manifestKeys.map { L10n.t($0, language) }
    }
    static func credentialManifestLine(_ language: AppLanguage) -> String {
        L10n.t("backup.m.credentials", language)
    }

    // MARK: - 明文脱敏（凭据字段）

    /// 凭据字段名（归一化：小写、去 _/-）。明文备份里这些字段一律清空，
    /// 导入明文时带非空凭据字段的备份直接判损坏——明文不许夹带凭据。
    static let credentialFieldNames: Set<String> = [
        "agk", "subid", "uuid", "apikey", "password", "passwd", "passphrase",
        "privatekey", "token", "accesstoken", "refreshtoken", "secret",
        "clientsecret", "authorization", "socks5password", "mcptoken",
    ]
    /// 值是 Data(JSON) 的配置键：明文导出时递归 scrub 凭据字段，
    /// 导入明文时递归检查凭据字段。聊天/记忆等内容键不在此列
    /// （内容本身由用户决定是否备份，字段级脱敏管不到正文）。
    static let configJSONKeys: Set<String> = [
        "servers.v1", "ai.providers.v1", "ai.mcpServers.v1", "ai.settings.v1",
    ]

    private static func normalizedFieldName(_ name: String) -> String {
        name.lowercased().filter { $0 != "_" && $0 != "-" }
    }

    private static func scrubbedCredentialFields(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (key, element) in dict {
                if credentialFieldNames.contains(normalizedFieldName(key)) {
                    // 字符串凭据清空保留字段（解码不缺字段）；非字符串直接删
                    if element is String { out[key] = "" }
                } else {
                    out[key] = scrubbedCredentialFields(element)
                }
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map(scrubbedCredentialFields)
        }
        return value
    }

    private static func containsCredentialField(_ value: Any) -> Bool {
        if let dict = value as? [String: Any] {
            for (key, element) in dict {
                if credentialFieldNames.contains(normalizedFieldName(key)) {
                    if let text = element as? String {
                        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            return true
                        }
                    } else if !(element is NSNull) {
                        return true
                    }
                } else if containsCredentialField(element) {
                    return true
                }
            }
            return false
        }
        if let array = value as? [Any] {
            return array.contains(where: containsCredentialField)
        }
        return false
    }

    private static func plistValue(fromBase64 b64: String) -> Any? {
        guard let raw = Data(base64Encoded: b64) else { return nil }
        return try? PropertyListSerialization.propertyList(
            from: raw, options: [], format: nil)
    }

    private static func base64Plist(_ value: Any) -> String? {
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: value, format: .binary, options: 0)
        else { return nil }
        return data.base64EncodedString()
    }

    /// 明文备份的 defaults 脱敏：预设清 VLESS uuid，配置 JSON 递归清
    /// 凭据字段。解不开的预设/配置键直接丢弃——宁可少备一项，
    /// 不能把证明不了无凭据的数据明文带出去。
    static func plaintextDefaults(_ defaults: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for (key, b64) in defaults {
            if key.hasPrefix("forgePreset") {
                guard key.hasPrefix("forgePreset.v1.")
                        || key.hasPrefix("forgePreset.v2."),
                      let data = plistValue(fromBase64: b64) as? Data,
                      var config = try? JSONDecoder().decode(ForgeConfig.self, from: data)
                else { continue }
                config.vless.uuid = ""
                config.vlessWS.uuid = ""
                guard let encoded = try? JSONEncoder().encode(config),
                      let scrubbed = base64Plist(encoded) else { continue }
                out[key] = scrubbed
            } else if configJSONKeys.contains(key) {
                guard let data = plistValue(fromBase64: b64) as? Data,
                      let json = try? JSONSerialization.jsonObject(with: data),
                      let encoded = try? JSONSerialization.data(
                          withJSONObject: scrubbedCredentialFields(json),
                          options: [.sortedKeys]),
                      let scrubbed = base64Plist(encoded) else { continue }
                out[key] = scrubbed
            } else {
                out[key] = b64
            }
        }
        return out
    }

    // MARK: - 收集

    static func collectDefaults(
        _ defaults: UserDefaults = .standard,
        categories: Set<Category> = Set(Category.allCases)
    ) -> [String: String] {
        var out: [String: String] = [:]
        for (key, value) in defaults.dictionaryRepresentation()
        where isBackupKey(key)
            && category(forKey: key).map(categories.contains) == true {
            if let data = try? PropertyListSerialization.data(
                fromPropertyList: value, format: .binary, options: 0) {
                out[key] = data.base64EncodedString()
            }
        }
        return out
    }

    /// 按已存配置的 ID 逐个从 Keychain 取凭据（不枚举 Keychain 全量）。
    static func collectCredentials(
        defaults: UserDefaults = .standard,
        categories: Set<Category> = Set(Category.allCases)
    ) -> [String: String] {
        var out: [String: String] = [:]
        if categories.contains(.servers) {
        for id in ids(in: defaults.data(forKey: "servers.v1")) {
            if let v = KeychainStore.password(for: id) { out["sshPassword.\(id.uuidString)"] = v }
            if let v = KeychainStore.privateKey(for: id) { out["sshPrivateKey.\(id.uuidString)"] = v }
            if let v = KeychainStore.privateKeyPassphrase(for: id) {
                out["sshPrivateKeyPassphrase.\(id.uuidString)"] = v
            }
        }
        }
        if categories.contains(.providers) {
        for id in ids(in: defaults.data(forKey: "ai.providers.v1")) {
            if let v = KeychainStore.aiCredential(account: "apikey.\(id.uuidString)") {
                out["apiKey.\(id.uuidString)"] = v
            }
        }
        if let v = KeychainStore.aiCredential(account: "socks5.password") {
            out["socks5Password"] = v
        }
        }
        if categories.contains(.mcp) {
        for id in ids(in: defaults.data(forKey: "ai.mcpServers.v1")) {
            if let v = KeychainStore.mcpToken(for: id) { out["mcpToken.\(id.uuidString)"] = v }
        }
        }
        return out
    }

    private static func ids(in data: Data?) -> [UUID] {
        guard let data,
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return array.compactMap { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) }
    }

    // MARK: - 导出

    static func makeBackup(
        password: String?,
        categories: Set<Category> = Set(Category.allCases)
    ) throws -> Data {
        guard !categories.isEmpty else { throw BackupError.corrupted }
        let collected = collectDefaults(categories: categories)
        let payload = Payload(
            // 明文备份不含任何凭据：预设的 VLESS uuid 与配置里的
            // 同类凭据字段先脱敏再进 payload（加密备份才带全量）
            defaults: password == nil ? plaintextDefaults(collected) : collected,
            credentials: password == nil
                ? [:] : collectCredentials(categories: categories),
            selectedCategories: Category.allCases
                .filter(categories.contains).map(\.rawValue))
        let payloadData = try JSONEncoder().encode(payload)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        var envelope = Envelope(
            format: format,
            // 部分备份升 v2：旧版不认识 selectedCategories，
            // 必须拒绝而不是误当全量覆盖；全选仍写 v1 兼容旧版。
            version: categories.count == Category.allCases.count ? 1 : 2,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            appVersion: version, encrypted: password != nil,
            includesCredentials: password != nil,
            salt: nil, sealedBox: nil, payload: nil)
        if let password {
            let salt = randomBytes(16)
            let key = try deriveKey(password: password, salt: salt)
            let sealed = try AES.GCM.seal(payloadData, using: key)
            guard let combined = sealed.combined else { throw BackupError.corrupted }
            envelope.salt = salt.base64EncodedString()
            envelope.sealedBox = combined.base64EncodedString()
        } else {
            envelope.payload = payload
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    // MARK: - 导入校验（语义 + 信封不变量，清旧数据之前全部过完）

    /// 信封不变量：加密 ⇔ 含凭据；明文必须带 payload 且不带
    /// salt/sealedBox/凭据；加密必须带 salt/sealedBox 且不带明文 payload。
    /// 不满足一律判损坏——防止构造备份绕过「明文不含凭据」，
    /// 或用 includesCredentials 标记骗导入流程清掉/写入凭据。
    private static func validateEnvelope(_ envelope: Envelope) throws {
        guard envelope.format == format else { throw BackupError.notBackup }
        guard envelope.version >= 1 else { throw BackupError.corrupted }
        guard envelope.version <= currentVersion else {
            throw BackupError.unsupportedVersion(envelope.version)
        }
        if envelope.version >= 2 {
            // v2 只用于部分备份，必须带类别清单
            let raw = envelope.payload?.selectedCategories
            if !envelope.encrypted, raw == nil || raw?.isEmpty == true {
                throw BackupError.corrupted
            }
        }
        guard envelope.encrypted == envelope.includesCredentials else {
            throw BackupError.corrupted
        }
        if envelope.encrypted {
            guard envelope.payload == nil,
                  let saltB64 = envelope.salt,
                  let salt = Data(base64Encoded: saltB64), salt.count >= 8,
                  let boxB64 = envelope.sealedBox,
                  let combined = Data(base64Encoded: boxB64), combined.count >= 28
            else { throw BackupError.corrupted }
        } else {
            guard envelope.salt == nil, envelope.sealedBox == nil,
                  let payload = envelope.payload, payload.credentials.isEmpty
            else { throw BackupError.corrupted }
        }
    }

    /// payload 语义校验：主要键类型、凭据键格式与归属、明文无凭据。
    /// 任一不满足整体拒绝，调用方此时还没动任何现有数据。
    private static func validatePayload(_ payload: Payload,
                                        encrypted: Bool) throws {
        // 值是 Data(JSON 数组) 的主要键
        let jsonArrayKeys: Set<String> = [
            "servers.v1", "ai.providers.v1", "ai.conversations.v1",
            "ai.skills.v1", "ai.sentMessages.v1", "ai.memories.v1",
            "ai.mcpServers.v1", "ai.openChatIDs.v1", "ai.usageStats.v1",
            "terminal.snippets.v1", "appLog.entries.v1",
        ]
        var serverIDs: Set<UUID> = []
        var providerIDs: Set<UUID> = []
        var mcpIDs: Set<UUID> = []
        let selected: Set<Category>
        if let raw = payload.selectedCategories {
            let parsed = raw.compactMap(Category.init(rawValue:))
            guard !raw.isEmpty, parsed.count == raw.count,
                  Set(parsed).count == parsed.count
            else { throw BackupError.corrupted }
            selected = Set(parsed)
        } else {
            selected = Set(Category.allCases)
        }

        for (key, b64) in payload.defaults {
            guard isBackupKey(key),
                  category(forKey: key).map(selected.contains) == true,
                  let value = plistValue(fromBase64: b64)
            else { throw BackupError.corrupted }

            if jsonArrayKeys.contains(key) || key == "ai.settings.v1" {
                guard let data = value as? Data,
                      let json = try? JSONSerialization.jsonObject(with: data)
                else { throw BackupError.corrupted }
                if !encrypted, configJSONKeys.contains(key),
                   containsCredentialField(json) {
                    throw BackupError.corrupted
                }
                if key == "ai.settings.v1" {
                    guard json is [String: Any] else { throw BackupError.corrupted }
                    continue
                }
                guard let array = json as? [Any] else { throw BackupError.corrupted }
                switch key {
                case "servers.v1":
                    guard let servers = try? JSONDecoder().decode(
                        [ServerProfile].self, from: data),
                        Set(servers.map(\.id)).count == servers.count,
                        servers.allSatisfy({ $0.validationError == nil })
                    else { throw BackupError.corrupted }
                    serverIDs = Set(servers.map(\.id))
                case "ai.providers.v1", "ai.mcpServers.v1":
                    var ids: Set<UUID> = []
                    for element in array {
                        guard let dict = element as? [String: Any]
                        else { throw BackupError.corrupted }
                        // 旧版 provider JSON 可能没 id（解码时自动生成），
                        // 缺 id 放行；有 id 必须是合法 UUID 且不重复
                        if let raw = dict["id"] {
                            guard let text = raw as? String,
                                  let id = UUID(uuidString: text),
                                  ids.insert(id).inserted
                            else { throw BackupError.corrupted }
                        } else if key == "ai.mcpServers.v1" {
                            throw BackupError.corrupted
                        }
                    }
                    if key == "ai.providers.v1" { providerIDs = ids } else { mcpIDs = ids }
                case "ai.openChatIDs.v1":
                    guard (try? JSONDecoder().decode([UUID].self, from: data)) != nil
                    else { throw BackupError.corrupted }
                case "appLog.entries.v1":
                    guard (try? JSONDecoder().decode([AppLogEntry].self, from: data)) != nil
                    else { throw BackupError.corrupted }
                case "terminal.snippets.v1":
                    guard (try? JSONDecoder().decode([CommandSnippet].self, from: data)) != nil
                    else { throw BackupError.corrupted }
                default:
                    guard array.allSatisfy({ $0 is [String: Any] })
                    else { throw BackupError.corrupted }
                }
                continue
            }

            switch key {
            case "appearance":
                guard let text = value as? String,
                      AppearanceMode(rawValue: text) != nil
                else { throw BackupError.corrupted }
            case "appLanguage":
                guard let text = value as? String,
                      AppLanguage(rawValue: text) != nil
                else { throw BackupError.corrupted }
            case "ai.activeProviderID":
                guard let text = value as? String,
                      UUID(uuidString: text) != nil
                else { throw BackupError.corrupted }
            case "Feather.userInterfaceStyle":
                guard value is String || value is NSNumber
                else { throw BackupError.corrupted }
            default:
                try validatePrefixedValue(key: key, value: value,
                                          encrypted: encrypted)
            }
        }

        // 凭据：键格式严格、值非空、归属 ID 必须在备份的配置里
        // （防构造备份往 Keychain 塞不属于任何条目的孤儿凭据）
        for (key, credential) in payload.credentials {
            guard !credential.isEmpty,
                  category(forCredentialKey: key).map(selected.contains) == true
            else { throw BackupError.corrupted }
            if key == "socks5Password" { continue }
            let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2, let id = UUID(uuidString: parts[1])
            else { throw BackupError.corrupted }
            switch parts[0] {
            case "sshPassword", "sshPrivateKey", "sshPrivateKeyPassphrase":
                guard serverIDs.contains(id) else { throw BackupError.corrupted }
            case "apiKey":
                guard providerIDs.contains(id) else { throw BackupError.corrupted }
            case "mcpToken":
                guard mcpIDs.contains(id) else { throw BackupError.corrupted }
            default:
                throw BackupError.corrupted
            }
        }
        if !encrypted, !payload.credentials.isEmpty {
            throw BackupError.corrupted
        }
    }

    private static func validatePrefixedValue(key: String, value: Any,
                                              encrypted: Bool) throws {
        if key.hasPrefix("forgePreset.v1.")
            || key.hasPrefix("forgePreset.v2.") {
            guard let data = value as? Data,
                  let config = try? JSONDecoder().decode(ForgeConfig.self, from: data)
            else { throw BackupError.corrupted }
            if !encrypted {
                // 明文备份的预设不许带 VLESS uuid（旧版明文备份带了的
                // 会被拒，需用新版重新导出明文或改用加密备份）
                let secrets = [config.vless.uuid, config.vlessWS.uuid]
                guard secrets.allSatisfy({
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }) else { throw BackupError.corrupted }
            }
            return
        }
        if key.hasPrefix("hostkey.") {
            // 键形如 hostkey.<host>:<port>（IPv6 host 本身带冒号，取最后一个）
            let suffix = String(key.dropFirst("hostkey.".count))
            guard let text = value as? String, !text.isEmpty,
                  let colon = suffix.lastIndex(of: ":"),
                  colon != suffix.startIndex,
                  let port = Int(suffix[suffix.index(after: colon)...]),
                  (1...65535).contains(port)
            else { throw BackupError.corrupted }
            return
        }
        if key.hasPrefix("statusThresholds.") {
            let suffix = String(key.dropFirst("statusThresholds.".count))
            if suffix == "enabled" {
                guard value is NSNumber else { throw BackupError.corrupted }
                return
            }
            let parts = suffix.split(separator: ".").map(String.init)
            guard parts.count == 2,
                  ["cpu", "memory", "disk"].contains(parts[0]),
                  ["yellow", "red"].contains(parts[1]),
                  let number = value as? NSNumber,
                  (0...100).contains(number.doubleValue)
            else { throw BackupError.corrupted }
            return
        }
        if key.hasPrefix("settingsSectionExpanded.") {
            guard key.count > "settingsSectionExpanded.".count,
                  value is NSNumber
            else { throw BackupError.corrupted }
            return
        }
        if key.hasPrefix("APP.") {
            guard key.count > "APP.".count,
                  value is String || value is NSNumber
            else { throw BackupError.corrupted }
            return
        }
        throw BackupError.corrupted
    }

    // MARK: - 导入（先全量校验，失败不破坏现有数据）

    struct Preview {
        var envelope: Envelope
        var payload: Payload
    }

    /// 解析并解密（加密备份需密码），校验通过才返回；不写任何数据。
    static func parse(_ data: Data, password: String?) throws -> Preview {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data)
        else { throw BackupError.notBackup }
        try validateEnvelope(envelope)
        var payload: Payload
        if envelope.encrypted {
            guard let password, !password.isEmpty,
                  let saltB64 = envelope.salt, let salt = Data(base64Encoded: saltB64),
                  let boxB64 = envelope.sealedBox, let combined = Data(base64Encoded: boxB64)
            else { throw BackupError.wrongPassword }
            let key = try deriveKey(password: password, salt: salt)
            guard let box = try? AES.GCM.SealedBox(combined: combined),
                  let plain = try? AES.GCM.open(box, using: key),
                  let decoded = try? JSONDecoder().decode(Payload.self, from: plain)
            else { throw BackupError.wrongPassword }
            payload = decoded
        } else {
            guard let plain = envelope.payload else { throw BackupError.corrupted }
            payload = plain
        }
        // 已移除功能的旧键先丢弃，其余做语义校验，任一坏项整体拒绝
        payload.defaults = payload.defaults.filter {
            !legacyIgnoredKeys.contains($0.key)
        }
        try validatePayload(payload, encrypted: envelope.encrypted)
        return Preview(envelope: envelope, payload: payload)
    }

    /// 应用导入：先快照现有数据，中途失败自动回滚。
    static func apply(_ preview: Preview, defaults: UserDefaults = .standard) throws {
        // 应用前再全量校验一遍（Preview 可能不是 parse 来的）：
        // 校验不过直接抛，此时还没清任何旧数据
        try validateEnvelope(preview.envelope)
        var payload = preview.payload
        payload.defaults = payload.defaults.filter {
            !legacyIgnoredKeys.contains($0.key)
        }
        try validatePayload(payload, encrypted: preview.envelope.encrypted)
        let selected = Set((payload.selectedCategories ?? [])
            .compactMap(Category.init(rawValue:)))
        var categories = payload.selectedCategories == nil
            ? Set(Category.allCases) : selected
        // 删除保护是本机开关，恢复跳过受保护类别，不能绕过
        let protected: [DeleteProtection: Category] = [
            .memory: .memory, .skills: .skills,
            .context: .context, .mcp: .mcp,
        ]
        for (protection, category) in protected
        where protection.isEnabled(defaults) {
            categories.remove(category)
        }
        let snapshotDefaults = collectDefaults(defaults, categories: categories)
        let snapshotCredentials = collectCredentials(
            defaults: defaults, categories: categories)
        // 受保护/未选类别的凭据不写入也不回滚删除，防止绕过删除保护
        let effectiveCredentials = payload.credentials.filter {
            category(forCredentialKey: $0.key).map(categories.contains) == true
        }
        do {
            // 只清选中类别再写入，未选类别保留现有数据
            for key in defaults.dictionaryRepresentation().keys
            where isBackupKey(key)
                && category(forKey: key).map(categories.contains) == true {
                defaults.removeObject(forKey: key)
            }
            // defaults 写入同样按选中类别过滤：受保护/未选类别绝不写入，
            // 否则删除保护被绕过（MCP 同 ID 换 URL 还会继承旧 token）
            for (key, b64) in payload.defaults
            where category(forKey: key).map(categories.contains) == true {
                guard let raw = Data(base64Encoded: b64),
                      let value = try? PropertyListSerialization.propertyList(
                          from: raw, options: [], format: nil)
                else { throw BackupError.corrupted }
                defaults.set(value, forKey: key)
            }
            let credentialCategories: Set<Category> = [.servers, .providers, .mcp]
            if preview.envelope.includesCredentials
                || !categories.isDisjoint(with: credentialCategories) {
                // 选中凭据相关类别时先清目标机旧凭据再写备份内凭据；
                // 明文备份不带凭据，恢复后不留错配的旧密码/Key/令牌。
                guard writeCredentials(snapshotCredentials, deleting: true),
                      writeCredentials(effectiveCredentials, deleting: false)
                else { throw BackupError.corrupted }
            }
        } catch {
            // 回滚只动选中类别
            for key in defaults.dictionaryRepresentation().keys
            where isBackupKey(key)
                && category(forKey: key).map(categories.contains) == true {
                defaults.removeObject(forKey: key)
            }
            for (key, b64) in snapshotDefaults {
                if let raw = Data(base64Encoded: b64),
                   let value = try? PropertyListSerialization.propertyList(
                       from: raw, options: [], format: nil) {
                    defaults.set(value, forKey: key)
                }
            }
            let credentialCategories: Set<Category> = [.servers, .providers, .mcp]
            if preview.envelope.includesCredentials
                || !categories.isDisjoint(with: credentialCategories) {
                writeCredentials(effectiveCredentials, deleting: true)
                writeCredentials(snapshotCredentials, deleting: false)
            }
            throw error
        }
    }

    @discardableResult
    private static func writeCredentials(_ credentials: [String: String],
                                         deleting: Bool) -> Bool {
        var allSucceeded = true
        for (key, value) in credentials {
            let parts = key.split(separator: ".", maxSplits: 1).map(String.init)
            switch parts.first {
            case "sshPassword":
                if let id = parts.last.flatMap(UUID.init(uuidString:)) {
                    allSucceeded = (deleting ? KeychainStore.deletePassword(for: id)
                             : KeychainStore.savePassword(value, for: id)) && allSucceeded
                }
            case "sshPrivateKey":
                if let id = parts.last.flatMap(UUID.init(uuidString:)) {
                    allSucceeded = (deleting ? KeychainStore.deletePrivateKey(for: id)
                             : KeychainStore.savePrivateKey(value, for: id)) && allSucceeded
                }
            case "sshPrivateKeyPassphrase":
                if let id = parts.last.flatMap(UUID.init(uuidString:)) {
                    allSucceeded = (deleting ? KeychainStore.deletePrivateKeyPassphrase(for: id)
                             : KeychainStore.savePrivateKeyPassphrase(value, for: id)) && allSucceeded
                }
            case "apiKey":
                if parts.count == 2 {
                    allSucceeded = (deleting ? KeychainStore.deleteAICredential(account: "apikey.\(parts[1])")
                             : KeychainStore.saveAICredential(value, account: "apikey.\(parts[1])")) && allSucceeded
                }
            case "socks5Password":
                allSucceeded = (deleting ? KeychainStore.deleteAICredential(account: "socks5.password")
                         : KeychainStore.saveAICredential(value, account: "socks5.password")) && allSucceeded
            case "mcpToken":
                if let id = parts.last.flatMap(UUID.init(uuidString:)) {
                    allSucceeded = (deleting ? KeychainStore.deleteMCPToken(for: id)
                             : KeychainStore.saveMCPToken(value, for: id)) && allSucceeded
                }
            default:
                allSucceeded = false
            }
        }
        return allSucceeded
    }

    // MARK: - 密钥派生

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    static func deriveKey(password: String, salt: Data) throws -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let passwordBytes = Array(password.utf8)
        let status = salt.withUnsafeBytes { saltPtr in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                passwordBytes, passwordBytes.count,
                saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                210_000, &derived, derived.count)
        }
        guard status == kCCSuccess else { throw BackupError.corrupted }
        return SymmetricKey(data: Data(derived))
    }
}

// MARK: - 设置页分区

struct BackupSettingsSection: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var serverStore: ServerStore
    @EnvironmentObject private var aiStore: AIStore
    @StateObject private var pickerPresenter = BackupPickerPresenter()
    @State private var exportPassword = ""
    @State private var exportPasswordConfirm = ""
    @State private var includeCredentials = true
    @State private var selectedCategories = Set(BackupService.Category.allCases)
    @State private var exportFile: BackupFile?
    // 导入页是本视图唯一的 sheet；文件选择器走 UIKit 直接呈现（见
    // BackupPickerPresenter），不再嵌进 SwiftUI sheet 与导入页串联——
    // 此前 sheet 关、sheet 开靠 onDismiss+延时衔接，时序不稳，
    // 表现为选了文件要多次点击才弹输密码页。
    @State private var showImportPage = false
    @State private var pendingData: Data?
    @State private var importPassword = ""
    @State private var preview: BackupService.Preview?
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        GlassCard(title: L10n.t("backup.title", language), shadow: false, collapseKey: "backup", defaultExpanded: false) {
            Text(L10n.t("backup.includes", language))
                .font(.subheadline.bold())
            VStack(alignment: .leading, spacing: 2) {
            ForEach(BackupService.Category.allCases) { category in
                let selected = selectedCategories.contains(category)
                Button {
                    if selected { selectedCategories.remove(category) }
                    else { selectedCategories.insert(category) }
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: selected
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected
                                             ? GlassTheme.accent
                                             : GlassTheme.readableSecondary)
                        Text(L10n.t(category.manifestKey, language))
                            .font(.footnote)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(selected
                                             ? GlassTheme.readableSecondary
                                             : GlassTheme.readableSecondary.opacity(0.55))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Label(BackupService.credentialManifestLine(language),
                  systemImage: includeCredentials ? "lock.fill" : "lock.open")
                .font(.footnote)
                .foregroundStyle(includeCredentials
                                 ? GlassTheme.readableSecondary : GlassTheme.statusRed)
            }
            Text(L10n.t(includeCredentials ? "backup.noteEncrypted" : "backup.notePlain",
                        language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)

            AdaptiveToggle(L10n.t("backup.encryptedToggle", language), isOn: $includeCredentials)
            if includeCredentials {
                SecureField(L10n.t("backup.passwordPlaceholder", language), text: $exportPassword)
                    .glassField()
                SecureField(L10n.t("backup.passwordConfirm", language), text: $exportPasswordConfirm)
                    .glassField()
            }
            AdaptiveButtonPair {
            Button {
                export()
            } label: {
                Label(L10n.t("backup.export", language), systemImage: "square.and.arrow.up")
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glassProminent)
            .disabled(busy || selectedCategories.isEmpty || (includeCredentials &&
                        (exportPassword.count < 8 || exportPassword != exportPasswordConfirm)))
            } second: {
            Button {
                pickerPresenter.present { url in
                    loadImport(url)
                    // 选择器已完全关闭（presenter 在关闭完成回调里才交回），
                    // 此刻弹导入页不会被呈现冲突吞掉，一次点击到位。
                    if pendingData != nil { showImportPage = true }
                }
            } label: {
                Label(L10n.t("backup.import", language), systemImage: "square.and.arrow.down")
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glass)
            .disabled(busy)
            }
            Text(L10n.t("backup.importNote", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)

            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
        }
        .fileExporter(isPresented: Binding(
            get: { exportFile != nil }, set: { if !$0 { exportFile = nil } }),
            document: exportFile,
            contentType: .json,
            defaultFilename: BackupFile.defaultName) { result in
            if case .failure(let error) = result {
                AppLog.failure(.backup, operation: "backup.export", error: error)
                message = String(format: L10n.t("backup.exportFailed", language), error.localizedDescription)
            } else {
                AppLog.success(.backup, operation: "backup.export")
                message = L10n.t("backup.exportDone", language)
            }
            exportFile = nil
        }
        .sheet(isPresented: $showImportPage) {
            importSheet
        }
        .onAppear { consumeExternalBackup() }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshOpenBackupFile)) { _ in
            // 外部打开备份文件：等切到设置页、分区挂载后再消费
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                consumeExternalBackup()
            }
        }
    }

    private func export() {
        busy = true
        defer { busy = false }
        do {
            let data = try BackupService.makeBackup(
                password: includeCredentials ? exportPassword : nil,
                categories: selectedCategories)
            exportFile = BackupFile(data: data)
            exportPassword = ""
            exportPasswordConfirm = ""
        } catch {
            AppLog.failure(.backup, operation: "backup.export", error: error)
            message = String(format: L10n.t("backup.exportFailed", language), error.localizedDescription)
        }
    }

    private func loadImport(_ url: URL) {
        // asCopy 选择器给的是本机拷贝；仍按安全域流程读并再拷贝到临时目录，
        // 兼容 iCloud/聊天软件转发/改名文件，读完即删临时拷贝。
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("natssh-import-\(UUID().uuidString).json")
        do {
            try FileManager.default.copyItem(at: url, to: temp)
            pendingData = try Data(contentsOf: temp)
            try? FileManager.default.removeItem(at: temp)
            importPassword = ""
            preview = nil
        } catch {
            try? FileManager.default.removeItem(at: temp)
            AppLog.failure(.backup, operation: "backup.import", error: error)
            message = String(format: L10n.t("backup.readFailed", language), error.localizedDescription)
        }
    }

    private func consumeExternalBackup() {
        guard let data = BackupImportInbox.shared.take() else { return }
        pendingData = data
        importPassword = ""
        preview = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if !showImportPage { showImportPage = true }
        }
    }

    private var importSheet: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(L10n.t("backup.importPassword", language),
                                text: $importPassword)
                    Text(L10n.t("backup.importPasswordNote", language))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(L10n.t("backup.validatePreview", language)) {
                        validateImport()
                    }
                    .disabled(pendingData == nil)
                }
                if let preview {
                    Section(L10n.t("backup.confirmOverwriteTitle", language)) {
                        Text(String(format: L10n.t(
                                preview.envelope.includesCredentials
                                    ? "backup.previewWithCred" : "backup.previewNoCred",
                                language),
                            preview.envelope.createdAt, preview.envelope.appVersion))
                        let previewCategories = BackupService.Category.allCases.filter {
                            preview.payload.selectedCategories == nil
                                || preview.payload.selectedCategories?
                                    .contains($0.rawValue) == true
                        }
                        Text(L10n.t("backup.previewCategories", language))
                            .font(.footnote.bold())
                        ForEach(previewCategories) { category in
                            previewCategoryRow(category, preview: preview)
                        }
                        if !preview.envelope.includesCredentials,
                           previewCategories.contains(.servers)
                            || previewCategories.contains(.providers)
                            || (previewCategories.contains(.mcp)
                                && !DeleteProtection.mcp.isEnabled()) {
                            Text(L10n.t("backup.previewPlainCredentialClear", language))
                                .font(.footnote.bold())
                                .foregroundStyle(.red)
                        }
                        Button(L10n.t("backup.overwrite", language), role: .destructive) {
                            applyImport()
                        }
                        .disabled(busy)
                    }
                }
                if let message {
                    Section { Text(message).font(.footnote) }
                }
            }
            .navigationTitle(L10n.t("backup.importTitle", language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("common.cancel", language)) {
                        showImportPage = false
                        pendingData = nil
                        preview = nil
                        importPassword = ""
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func previewCategoryRow(
        _ category: BackupService.Category,
        preview: BackupService.Preview) -> some View {
        let hasData: Bool = preview.payload.defaults.keys.contains {
            BackupService.category(forKey: $0) == category
        } || preview.payload.credentials.keys.contains {
            BackupService.category(forCredentialKey: $0) == category
        }
        let isProtected: Bool = DeleteProtection(
            rawValue: category.rawValue)?.isEnabled() == true
        let suffix: String = isProtected
            ? L10n.t("backup.previewProtected", language)
            : (hasData ? "" : L10n.t(
                "backup.previewEmptyCategory", language))
        let icon: String = isProtected ? "lock.shield"
            : (hasData ? "checkmark.circle.fill"
               : "exclamationmark.triangle")
        Label(L10n.t(category.manifestKey, language) + suffix,
              systemImage: icon)
            .font(.footnote)
            .foregroundStyle(hasData || isProtected
                             ? Color.secondary : Color.orange)
    }

    private func validateImport() {
        guard let pendingData else { return }
        do {
            preview = try BackupService.parse(
                pendingData, password: importPassword.isEmpty ? nil : importPassword)
            AppLog.success(.backup, operation: "backup.importValidate")
            message = nil
        } catch {
            AppLog.failure(.backup, operation: "backup.importValidate",
                           error: error, level: .warning)
            // 密码不对等错误留在导入页内提示，可改密码重试，不关页不丢文件
            preview = nil
            message = error.localizedDescription
        }
    }

    private func applyImport() {
        guard let preview else { return }
        busy = true
        defer { busy = false; self.preview = nil }
        do {
            // 恢复写入前先作废并排空 AI 在途旧快照写，
            // 旧值不覆盖恢复数据（互审 P0）
            aiStore.prepareForRestore()
            try BackupService.apply(preview)
            // 热刷新：各内存 store 重读恢复后的 defaults，立即生效不重启；
            // 顺序上先重载日志再记本次导入，免得新条目被旧日志盖掉。
            serverStore.reloadFromDefaults()
            aiStore.reloadFromDefaults()
            AppLogStore.shared.reloadFromDefaults()
            ThemeManager.shared.reloadFromDefaults()
            SSHPrivateKeyParser.clearCache()
            NotificationCenter.default.post(
                name: .natsshBackupRestored, object: nil)
            AppLog.success(.backup, operation: "backup.import")
            message = L10n.t("backup.importDone", language)
            pendingData = nil
            importPassword = ""
            showImportPage = false
        } catch {
            AppLog.failure(.backup, operation: "backup.import", error: error)
            message = String(format: L10n.t("backup.importFailed", language), error.localizedDescription)
        }
    }
}

struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
    static var defaultName: String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        return "natssh-backup-\(f.string(from: Date())).json"
    }
}

// MARK: - 文档选择器（UIKit 直接呈现，拷贝模式）

/// UIDocumentPicker asCopy：系统把选中文件拷贝到本机再交回，
/// 不依赖安全域原地读取；iCloud/转发/改名文件都能选、都能读。
/// 类型放宽到 .item 兜底，是否备份由 BackupService.parse 校验文件头。
///
/// 呈现方式是关键：选择器由 UIKit 直接 present，不嵌 SwiftUI sheet。
/// 选中后等选择器关闭动画真正完成（transitionCoordinator / dismiss
/// completion）才回调，调用方随即弹导入页——没有 sheet 关开串联、
/// 没有延时猜测，一次点击就到位。此前嵌 sheet + onDismiss + 0.15 秒
/// 延时衔接，时序不稳，要多次点击才弹输密码页。
final class BackupPickerPresenter: NSObject, ObservableObject,
    UIDocumentPickerDelegate {
    /// 呈现期间自持引用，防设置页重绘/分区折叠时被释放导致回调丢失。
    private static var retained: BackupPickerPresenter?
    private var onPick: ((URL) -> Void)?
    private var presenting = false

    func present(onPick: @escaping (URL) -> Void) {
        guard !presenting, let top = Self.topViewController() else { return }
        presenting = true
        self.onPick = onPick
        Self.retained = self
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.json, .data, .item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController,
                        didPickDocumentsAt urls: [URL]) {
        let url = urls.first
        finish(controller) { [weak self] in
            if let url { self?.onPick?(url) }
            self?.onPick = nil
        }
    }

    func documentPickerWasCancelled(
        _ controller: UIDocumentPickerViewController) {
        finish(controller) { [weak self] in self?.onPick = nil }
    }

    /// 等选择器关闭动画完成再执行回调；系统已自行关闭时走转场协调器，
    /// 避免对已消失的控制器再 dismiss（可能误关上层）。
    private func finish(_ controller: UIDocumentPickerViewController,
                        then: @escaping () -> Void) {
        let complete = { [weak self] in
            self?.presenting = false
            Self.retained = nil
            then()
        }
        if let coordinator = controller.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in complete() }
        } else if controller.presentingViewController != nil {
            controller.dismiss(animated: true, completion: complete)
        } else {
            complete()
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
            ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

// MARK: - 外部打开备份文件（Files 点文件用 NatSSH 打开）

extension Notification.Name {
    static let natsshOpenBackupFile = Notification.Name("natssh.openBackupFile")
    /// 备份恢复完成且各 store 已热重载；聊天引擎/终端等内存副本据此同步。
    static let natsshBackupRestored = Notification.Name("natssh.backupRestored")
}

/// 外部打开的文件先存这里，设置页备份分区挂载后消费；
/// App 锁定/未切到设置页时不丢。
final class BackupImportInbox {
    static let shared = BackupImportInbox()
    private var pending: Data?
    func store(_ data: Data) { pending = data }
    func take() -> Data? {
        defer { pending = nil }
        return pending
    }
}
