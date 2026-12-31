import Foundation

/// Nat-Forge 七个协议的目录，顺序/分组/描述与站点生成器
/// （site/index.html 的 PROTOCOL_GROUPS / PROTOCOLS）一致。
/// TrustTunnel 是 TCP+UDP 双栈，只放 UDP 组，避免同一协议两张卡。
struct ForgeProtocol: Identifiable, Hashable {
    let id: String          // masque / trusttunnel / hysteria2 / tuic / vless / vless-ws / anytls
    let name: String
    let desc: String
    let transport: String
    let group: Group
    let script: String      // install/ 下的脚本名

    enum Group: String, CaseIterable {
        case udp = "UDP 协议"
        case tcp = "TCP 协议"

        var hint: String {
            switch self {
            case .udp: return "延迟低、抗丢包，速度快；但有些网络会压制或封 UDP，连不上时换 TCP 组。"
            case .tcp: return "兼容性最好、最稳，几乎所有网络都能连，延迟略高。TrustTunnel 为 TCP+UDP 双栈，在 UDP 组，也可走 TCP。"
            }
        }
    }

    /// 固定隧道需要 Cloudflare Tunnel token（运行时隐藏输入，不存预设、不进命令）。
    func needsTunnelToken(config: ForgeConfig) -> Bool {
        switch id {
        case "vless": return true
        case "vless-ws": return config.vlessWS.mode == "fixed"
        default: return false
        }
    }
}

enum ForgeCatalog {
    static let all: [ForgeProtocol] = [
        .init(id: "masque", name: "MASQUE", desc: "volto · HTTP/3 · Surge / sing-box",
              transport: "UDP", group: .udp, script: "masque.sh"),
        .init(id: "trusttunnel", name: "TrustTunnel", desc: "AdGuard · 同端口双栈 · Surge / 官方 App",
              transport: "TCP+UDP 双栈", group: .udp, script: "trusttunnel.sh"),
        .init(id: "hysteria2", name: "Hysteria2", desc: "QUIC · 单端口 · 可选端口跳跃 30 秒",
              transport: "UDP", group: .udp, script: "hysteria2.sh"),
        .init(id: "tuic", name: "TUIC v5", desc: "QUIC · 只需一个 UDP 映射 · Surge tuic-v5",
              transport: "UDP", group: .udp, script: "tuic.sh"),
        .init(id: "vless", name: "VLESS + XHTTP + Cloudflare Tunnel", desc: "经 Cloudflare Tunnel · 全平台客户端",
              transport: "TCP", group: .tcp, script: "vless-xhttp.sh"),
        .init(id: "vless-ws", name: "VLESS + WS + Cloudflare Tunnel", desc: "WS + enc · 固定/临时隧道可选",
              transport: "TCP", group: .tcp, script: "vless-ws.sh"),
        .init(id: "anytls", name: "AnyTLS", desc: "TLS 形态 · 只需一个 TCP 映射 · Surge",
              transport: "TCP", group: .tcp, script: "anytls.sh"),
    ]

    static func `protocol`(id: String) -> ForgeProtocol {
        all.first { $0.id == id } ?? all[4]
    }

    static func protocols(in group: ForgeProtocol.Group) -> [ForgeProtocol] {
        all.filter { $0.group == group }
    }
}

// MARK: - 各协议参数（字段与默认值逐项对齐站点表单）

struct MasqueParams: Codable, Equatable {
    var name = "MASQUE-01"
    var username = "surge"
    var publicPort = "443"
    var internalPort = "443"
    var serverHost = ""
}

struct TrustTunnelParams: Codable, Equatable {
    var name = "TT-01"
    var username = "surge"
    var publicPort = "443"
    var internalPort = "443"
    var serverHost = ""
}

struct Hysteria2Params: Codable, Equatable {
    var name = "HY2-01"
    var mode = "single"            // single / hop
    var publicPort = "443"
    var internalPort = "443"
    var publicRange = "20000-30000"
    var internalRange = "20000-30000"
    var serverHost = ""
    var obfs = ""                  // "" 不开 / salamander
}

struct TuicParams: Codable, Equatable {
    var name = "TUIC-01"
    var serverHost = ""
    var publicPort = "443"
    var internalPort = "443"
}

struct VlessParams: Codable, Equatable {
    var name = "VLESS-XHTTP"
    var domain = ""
    var internalPort = "10000"
    var path = ""                  // 留空自动生成 /xhttp-<16 hex>
    var uuid = ""                  // 留空自动生成
}

struct VlessWSParams: Codable, Equatable {
    var name = "VLESS-WS"
    var mode = "fixed"             // fixed / quick
    var domain = ""
    var internalPort = "10001"
    var path = ""                  // 留空自动生成 /ws-<16 hex>
    var uuid = ""
}

struct AnyTLSParams: Codable, Equatable {
    var name = "ANYTLS-01"
    var serverHost = ""
    var publicPort = "443"
    var internalPort = "443"
}

/// 部署参数全集，可 Codable 存本地当预设（每台服务器一份）。
/// 注意：Tunnel token 不在这里——只在部署时临时输入，用完即弃。
struct ForgeConfig: Codable, Equatable {
    var selectedProtocol = "vless"
    var masque = MasqueParams()
    var trusttunnel = TrustTunnelParams()
    var hysteria2 = Hysteria2Params()
    var tuic = TuicParams()
    var vless = VlessParams()
    var vlessWS = VlessWSParams()
    var anytls = AnyTLSParams()

    /// 节点名默认：为空或旧默认名（XX-01 / VLESS-XHTTP 等）时改用
    /// 「服务器名-协议名」，已存老预设同样覆盖；用户改过的名字不动。
    mutating func applyServerDefaultNames(serverName: String) {
        let server = serverName.trimmingCharacters(in: .whitespaces)
        guard !server.isEmpty else { return }
        func fix(_ name: inout String, legacy: String, proto: String) {
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == legacy {
                name = "\(server)-\(proto)"
            }
        }
        fix(&masque.name, legacy: "MASQUE-01", proto: "MASQUE")
        fix(&trusttunnel.name, legacy: "TT-01", proto: "TrustTunnel")
        fix(&hysteria2.name, legacy: "HY2-01", proto: "Hysteria2")
        fix(&tuic.name, legacy: "TUIC-01", proto: "TUIC")
        fix(&vless.name, legacy: "VLESS-XHTTP", proto: "VLESS-XHTTP")
        fix(&vlessWS.name, legacy: "VLESS-WS", proto: "VLESS-WS")
        fix(&anytls.name, legacy: "ANYTLS-01", proto: "AnyTLS")
    }

    /// 与站点一致：路径/UUID 留空时自动生成并回填表单。
    mutating func fillGeneratedFields(for protocolID: String) {
        switch protocolID {
        case "vless":
            if vless.path.trimmingCharacters(in: .whitespaces).isEmpty {
                vless.path = "/xhttp-" + ForgeCommandBuilder.randomHex(bytes: 8)
            }
            if vless.uuid.trimmingCharacters(in: .whitespaces).isEmpty {
                vless.uuid = UUID().uuidString.lowercased()
            }
        case "vless-ws":
            if vlessWS.path.trimmingCharacters(in: .whitespaces).isEmpty {
                vlessWS.path = "/ws-" + ForgeCommandBuilder.randomHex(bytes: 8)
            }
            if vlessWS.uuid.trimmingCharacters(in: .whitespaces).isEmpty {
                vlessWS.uuid = UUID().uuidString.lowercased()
            }
        default:
            break
        }
    }

    /// 部署前校验，返回中文错误提示；nil 表示没问题。
    /// token 是否已填由界面单独校验（token 不进 config）。
    func validationError(for protocolID: String) -> String? {
        func portOK(_ text: String) -> Bool {
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else { return false }
            return (1...65535).contains(value)
        }
        func rangeOK(_ text: String) -> Bool {
            let parts = text.split(separator: "-")
            guard parts.count == 2,
                  let lo = Int(parts[0]), let hi = Int(parts[1]) else { return false }
            return (1...65535).contains(lo) && (1...65535).contains(hi) && lo <= hi
        }
        switch protocolID {
        case "masque":
            if !portOK(masque.publicPort) || !portOK(masque.internalPort) {
                return "MASQUE 的公网/内部端口要在 1-65535 之间。"
            }
        case "trusttunnel":
            if !portOK(trusttunnel.publicPort) || !portOK(trusttunnel.internalPort) {
                return "TrustTunnel 的公网/内部端口要在 1-65535 之间。"
            }
        case "hysteria2":
            if hysteria2.mode == "hop" {
                if !rangeOK(hysteria2.publicRange) || !rangeOK(hysteria2.internalRange) {
                    return "端口段格式如 20000-30000，起止都要在 1-65535 之间。"
                }
            } else if !portOK(hysteria2.publicPort) || !portOK(hysteria2.internalPort) {
                return "Hysteria2 的公网/内部端口要在 1-65535 之间。"
            }
        case "tuic":
            if !portOK(tuic.publicPort) || !portOK(tuic.internalPort) {
                return "TUIC 的公网/内部端口要在 1-65535 之间。"
            }
        case "vless":
            if vless.domain.trimmingCharacters(in: .whitespaces).isEmpty {
                return "先填隧道域名（Cloudflare Zero Trust 里绑定的主机名）。"
            }
            if !portOK(vless.internalPort) {
                return "Xray 内部端口要在 1-65535 之间，并与 Cloudflare ingress 端口一致。"
            }
        case "vless-ws":
            if vlessWS.mode == "fixed",
               vlessWS.domain.trimmingCharacters(in: .whitespaces).isEmpty {
                return "固定隧道先填隧道域名，或改选临时隧道。"
            }
            if !portOK(vlessWS.internalPort) {
                return "Xray 内部端口要在 1-65535 之间。"
            }
        case "anytls":
            if !portOK(anytls.publicPort) || !portOK(anytls.internalPort) {
                return "AnyTLS 的公网/内部端口要在 1-65535 之间。"
            }
        default:
            return "未知协议。"
        }
        return nil
    }
}

/// 预设的本地存取：每台服务器一份，各管各的（机制照 ArgoSSH PresetStore）。
/// 另按「用户名@主机:端口」存一份兜底：服务器条目重建/ID 变化时预设不丢。
/// 旧版键 forgePreset.v1.* / forgePreset.v1.host.* 只读迁移，save/delete 时清掉，
/// 保证 v0.1.3 已存预设升级后不丢、清空后旧预设不复活。
enum ForgePresetStore {
    private static func key(for serverID: UUID) -> String {
        "forgePreset.v2.\(serverID.uuidString)"
    }
    private static func legacyKey(for serverID: UUID) -> String {
        "forgePreset.v1.\(serverID.uuidString)"
    }
    private static func hostKey(for server: ServerProfile) -> String {
        "forgePreset.v2.host.\(escaped(server.username))@\(escaped(server.host.lowercased())):\(server.port)"
    }
    private static func legacyHostKey(for server: ServerProfile) -> String {
        "forgePreset.v1.host.\(server.host):\(server.port)"
    }
    private static func escaped(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._")
        return text.trimmingCharacters(in: .whitespaces)
            .addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// 读一份预设：键不存在/损坏返回 nil，与「存了空配置」严格区分——
    /// 空配置是用户明确清空的墓碑，读到就返回空，绝不回退旧兜底复活。
    private static func storedConfig(forKey key: String) -> ForgeConfig? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        if let config = try? JSONDecoder().decode(ForgeConfig.self, from: data) {
            return config
        }
        // 解码失败：原始数据备份保全并报错，绝不静默当空配置覆盖
        UserDefaults.standard.set(data, forKey: key + ".corrupt-backup")
        AppLog.record(.app, .error, operation: "app.exception",
                      success: false, errorCode: "presetDecodeFailed")
        return nil
    }

    /// 某键现有数据是否损坏：损坏先备份原始数据到 .corrupt-backup。
    private static func isCorrupt(_ key: String) -> Bool {
        guard let data = UserDefaults.standard.data(forKey: key) else { return false }
        guard (try? JSONDecoder().decode(ForgeConfig.self, from: data)) == nil
        else { return false }
        UserDefaults.standard.set(data, forKey: key + ".corrupt-backup")
        AppLog.record(.app, .error, operation: "app.exception",
                      success: false, errorCode: "presetSaveBlocked")
        return true
    }

    /// 本台服务器预设是否有损坏键（界面可见提示用）。
    static func hasCorruption(server: ServerProfile) -> Bool {
        [key(for: server.id), hostKey(for: server),
         legacyKey(for: server.id), legacyHostKey(for: server)]
            .contains { isCorrupt($0) }
    }

    /// 导出损坏预设的原始数据（任一备份键），供人工恢复。
    static func corruptRawDataText(server: ServerProfile) -> String {
        for key in [key(for: server.id), hostKey(for: server),
                    legacyKey(for: server.id), legacyHostKey(for: server)] {
            if let data = UserDefaults.standard.data(forKey: key + ".corrupt-backup")
                ?? (isCorrupt(key) ? UserDefaults.standard.data(forKey: key) : nil) {
                return String(data: data, encoding: .utf8) ?? data.base64EncodedString()
            }
        }
        return ""
    }

    /// 重置损坏的预设键：原始数据保留在 .corrupt-backup，只清坏键解封，
    /// 好键不动。
    static func resetCorrupted(server: ServerProfile) {
        for key in [key(for: server.id), hostKey(for: server),
                    legacyKey(for: server.id), legacyHostKey(for: server)]
        where isCorrupt(key) {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func load(server: ServerProfile) -> ForgeConfig {
        // ID 份存在就以它为准，哪怕是空配置（用户已清空），不回退兜底
        if let config = storedConfig(forKey: key(for: server.id)) {
            return config
        }
        if let config = storedConfig(forKey: hostKey(for: server)) {
            return config
        }
        // 旧版（v0.1.3）键只读迁移兼容
        if let config = storedConfig(forKey: legacyKey(for: server.id)) {
            return config
        }
        if let config = storedConfig(forKey: legacyHostKey(for: server)) {
            return config
        }
        return ForgeConfig()
    }

    /// 保存预设。只封坏键不连带封当前键：坏的当前键跳过保全，
    /// 好的当前键照常写；旧版键损坏已备份后清掉，不挡当前键保存。
    /// 返回 false = 有当前键因损坏未保存，调用方须明说未保存。
    @discardableResult
    static func save(_ config: ForgeConfig, server: ServerProfile) -> Bool {
        guard let data = try? JSONEncoder().encode(config) else { return false }
        var fullySaved = true
        // 空配置也写（墓碑），防清空后旧兜底把预设带回来
        for key in [key(for: server.id), hostKey(for: server)] {
            if isCorrupt(key) {
                fullySaved = false
            } else {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
        // 旧版键：损坏的已在 isCorrupt 里备份，照常清掉防复活
        _ = isCorrupt(legacyKey(for: server.id))
        _ = isCorrupt(legacyHostKey(for: server))
        UserDefaults.standard.removeObject(forKey: legacyKey(for: server.id))
        UserDefaults.standard.removeObject(forKey: legacyHostKey(for: server))
        return fullySaved
    }

    static func delete(serverID: UUID) {
        UserDefaults.standard.removeObject(forKey: key(for: serverID))
        UserDefaults.standard.removeObject(forKey: legacyKey(for: serverID))
    }

    /// 删服务器时连主机兜底预设一起删（新旧键都删）。
    static func delete(server: ServerProfile) {
        delete(serverID: server.id)
        UserDefaults.standard.removeObject(forKey: hostKey(for: server))
        UserDefaults.standard.removeObject(forKey: legacyHostKey(for: server))
    }

    /// 全部部署预设里已知的真实凭据（两 VLESS 的 uuid），供出站脱敏精确打码：
    /// 扫所有 forgePreset* 键，不只当前服务器那份。Tunnel token 从不存预设。
    /// 只在本机内存里传给脱敏器，绝不进模型上下文/日志。
    static func allKnownSecrets(defaults: UserDefaults = .standard) -> [String] {
        var secrets: Set<String> = []
        for (key, value) in defaults.dictionaryRepresentation()
        where key.hasPrefix("forgePreset") {
            guard let data = value as? Data,
                  let config = try? JSONDecoder().decode(ForgeConfig.self, from: data)
            else { continue }
            for secret in [config.vless.uuid, config.vlessWS.uuid] {
                let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { secrets.insert(trimmed) }
            }
        }
        return secrets.sorted()
    }
}
