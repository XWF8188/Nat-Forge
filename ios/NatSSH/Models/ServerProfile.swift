import Foundation

/// SSH 登录优先顺序：密码与私钥可同时保存，第一种被拒绝后自动回退第二种。
enum SSHAuthPriority: String, Codable, CaseIterable, Equatable, Hashable {
    case privateKeyFirst
    case passwordFirst
}

/// 一台 VPS 的 SSH 连接信息。密码/私钥/私钥口令不放在这里，单独存 Keychain（见 KeychainStore）。
struct ServerProfile: Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var host: String = ""
    var port: Int = 22
    var username: String = "root"
    var authPriority: SSHAuthPriority = .privateKeyFirst

    var displayName: String {
        name.trimmingCharacters(in: .whitespaces).isEmpty ? host : name
    }

    /// 表单校验，返回当前语言的错误提示；nil 表示没问题。
    var validationError: String? {
        if host.trimmingCharacters(in: .whitespaces).isEmpty {
            return L10n.c("deploy.hostEmpty")
        }
        if username.trimmingCharacters(in: .whitespaces).isEmpty {
            return L10n.c("deploy.usernameEmpty")
        }
        if !(1...65535).contains(port) {
            return L10n.c("deploy.portRange")
        }
        return nil
    }
}

extension ServerProfile: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, username, authPriority
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(Int.self, forKey: .port)
        username = try container.decode(String.self, forKey: .username)
        // 旧版 JSON 没有 authPriority：默认私钥优先（旧数据只有密码时顺序不影响结果）
        authPriority = try container.decodeIfPresent(SSHAuthPriority.self, forKey: .authPriority) ?? .privateKeyFirst
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(host, forKey: .host)
        try container.encode(port, forKey: .port)
        try container.encode(username, forKey: .username)
        try container.encode(authPriority, forKey: .authPriority)
    }
}

/// 服务器列表的本地存储：UserDefaults 里存 Codable JSON，不含密码/私钥/口令。
@MainActor
final class ServerStore: ObservableObject {
    @Published private(set) var servers: [ServerProfile] = []
    /// 服务器表解码失败被停写：界面须可见提示+导出/重置入口，不静默。
    @Published private(set) var corruptionBlocked = false
    /// 停写状态下做新增/修改/删除时明说未保存（不假装成功）。
    @Published var unsavedNotice: String?

    private let defaultsKey = "servers.v1"
    static let blockedNotice = "服务器数据损坏已停写，本次操作未保存。请先导出原始数据或重置后再操作。"

    /// 导出损坏的原始数据（备份键优先），供人工恢复。
    func corruptRawDataText() -> String {
        let data = UserDefaults.standard.data(forKey: defaultsKey + ".corrupt-backup")
            ?? UserDefaults.standard.data(forKey: defaultsKey)
        guard let data else { return "" }
        return String(data: data, encoding: .utf8) ?? data.base64EncodedString()
    }

    /// 重置损坏的服务器表：原始数据保留在 .corrupt-backup，只清当前键解封。
    func resetCorruptedServers() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey) {
            UserDefaults.standard.set(data, forKey: defaultsKey + ".corrupt-backup")
        }
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        servers = []
        corruptionBlocked = false
        unsavedNotice = nil
    }

    init() {
        load()
    }

    func add(_ server: ServerProfile) {
        guard !corruptionBlocked else { unsavedNotice = Self.blockedNotice; return }
        servers.append(server)
        save()
    }

    func update(_ server: ServerProfile) {
        guard !corruptionBlocked else { unsavedNotice = Self.blockedNotice; return }
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
        let old = servers[index]
        servers[index] = server
        // 地址/账号变了 = 换了一台逻辑服务器：旧预设不能带到新地址，
        // 旧主机指纹也不能留着让新地址冒充已信任（或反过来误报指纹变更）。
        // 只改名称/登录优先顺序不动这两样。
        let addressChanged = Self.normalizedHost(old.host) != Self.normalizedHost(server.host)
            || old.port != server.port
        let identityChanged = addressChanged
            || old.username.trimmingCharacters(in: .whitespaces)
                != server.username.trimmingCharacters(in: .whitespaces)
        if identityChanged {
            ForgePresetStore.delete(server: old)
        }
        if addressChanged, !servers.contains(where: {
            $0.id != server.id
                && Self.normalizedHost($0.host) == Self.normalizedHost(old.host)
                && $0.port == old.port
        }) {
            // 还有别的条目指向旧地址时指纹归它继续用，不误删
            HostKeyStore.forget(host: old.host, port: old.port)
        }
        save()
    }

    private static func normalizedHost(_ host: String) -> String {
        host.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// 主页排序：把服务器上移/下移一位并持久化
    func move(_ server: ServerProfile, by offset: Int) {
        guard !corruptionBlocked else { unsavedNotice = Self.blockedNotice; return }
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
        let target = index + offset
        guard servers.indices.contains(target) else { return }
        servers.swapAt(index, target)
        save()
    }

    func delete(_ server: ServerProfile) {
        guard !corruptionBlocked else { unsavedNotice = Self.blockedNotice; return }
        // 以已存条目为准清理：编辑页草稿的地址可能已改未存，
        // 按草稿删会漏掉旧地址的预设/指纹
        let stored = servers.first { $0.id == server.id } ?? server
        servers.removeAll { $0.id == server.id }
        KeychainStore.deleteSSHCredentials(for: server.id)
        SSHPrivateKeyParser.clearCache()
        ForgePresetStore.delete(server: stored)
        // 同主机:端口还有别的条目时指纹继续归它用；删光了才忘，
        // 免得同地址重加时把旧指纹当已信任直接放行
        if !servers.contains(where: {
            Self.normalizedHost($0.host) == Self.normalizedHost(stored.host)
                && $0.port == stored.port
        }) {
            HostKeyStore.forget(host: stored.host, port: stored.port)
        }
        save()
    }

    /// 备份恢复后热刷新：重读 defaults，键不存在即清空（不保留旧列表）。
    func reloadFromDefaults() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else {
            servers = []
            corruptionBlocked = false
            return
        }
        guard let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) else {
            // 解码失败：原始数据备份保全并报错，不静默当空表；
            // save() 同样被拦，旧数据不会被空表覆盖
            UserDefaults.standard.set(data, forKey: defaultsKey + ".corrupt-backup")
            AppLog.record(.app, .error, operation: "app.exception",
                          success: false, errorCode: "serversDecodeFailed")
            servers = []
            corruptionBlocked = true
            return
        }
        corruptionBlocked = false
        servers = decoded
    }

    private func save() {
        if let existing = UserDefaults.standard.data(forKey: defaultsKey),
           (try? JSONDecoder().decode([ServerProfile].self, from: existing)) == nil {
            UserDefaults.standard.set(existing, forKey: defaultsKey + ".corrupt-backup")
            AppLog.record(.app, .error, operation: "app.exception",
                          success: false, errorCode: "serversSaveBlocked")
            corruptionBlocked = true
            unsavedNotice = Self.blockedNotice
            return
        }
        guard let data = try? JSONEncoder().encode(servers) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}
