import Foundation
import Security

/// 轻量 Keychain 封装：SSH 密码/私钥/私钥口令、AI 凭据、MCP 令牌分 service 存。
/// 凭据只存在手机 Keychain 里，不进 UserDefaults/JSON、不上传任何地方。
enum KeychainStore {
    private static let service = "com.weibreeze.forgessh.ssh-password"
    private static let privateKeyService = "com.weibreeze.forgessh.ssh-private-key"
    private static let passphraseService = "com.weibreeze.forgessh.ssh-private-key-passphrase"

    // MARK: - SSH 凭据（密码与私钥可同时保存）

    @discardableResult
    static func savePassword(_ password: String, for serverID: UUID) -> Bool {
        return save(password, service: service, account: serverID.uuidString)
    }

    static func password(for serverID: UUID) -> String? {
        read(service: service, account: serverID.uuidString)
    }

    @discardableResult
    static func deletePassword(for serverID: UUID) -> Bool {
        return delete(service: service, account: serverID.uuidString)
    }

    @discardableResult
    static func savePrivateKey(_ privateKey: String, for serverID: UUID) -> Bool {
        return save(privateKey, service: privateKeyService, account: serverID.uuidString)
    }

    static func privateKey(for serverID: UUID) -> String? {
        read(service: privateKeyService, account: serverID.uuidString)
    }

    @discardableResult
    static func deletePrivateKey(for serverID: UUID) -> Bool {
        return delete(service: privateKeyService, account: serverID.uuidString)
    }

    @discardableResult
    static func savePrivateKeyPassphrase(_ passphrase: String, for serverID: UUID) -> Bool {
        return save(passphrase, service: passphraseService, account: serverID.uuidString)
    }

    static func privateKeyPassphrase(for serverID: UUID) -> String? {
        read(service: passphraseService, account: serverID.uuidString)
    }

    @discardableResult
    static func deletePrivateKeyPassphrase(for serverID: UUID) -> Bool {
        return delete(service: passphraseService, account: serverID.uuidString)
    }

    /// 删除一台服务器的全部 SSH 凭据（删服务器时调用）。
    @discardableResult
    static func deleteSSHCredentials(for serverID: UUID) -> Bool {
        let passwordDeleted = deletePassword(for: serverID)
        let keyDeleted = deletePrivateKey(for: serverID)
        let passphraseDeleted = deletePrivateKeyPassphrase(for: serverID)
        return passwordDeleted && keyDeleted && passphraseDeleted
    }

    // MARK: - 通用读写（空值=删除）

    /// 先 Update 后 Add：旧值在新值写入成功前始终保留，
    /// 不再「先删后加」——Add 失败时旧凭据不会跟着一起丢。
    /// 返回是否写入成功（空值=删除，删掉或本就不存在都算成功）。
    @discardableResult
    private static func save(_ value: String, service: String, account: String) -> Bool {
        if value.isEmpty {
            return delete(service: service, account: account)
        }
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary,
                                         attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var addQuery = query
        for (key, attribute) in attributes { addQuery[key] = attribute }
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    private static func read(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - AI 凭据（API Key / SOCKS5 密码），与 SSH 密码分开的 service

    private static let aiService = "com.weibreeze.forgessh.ai-credential"

    @discardableResult
    static func saveAICredential(_ value: String, account: String) -> Bool {
        return save(value, service: aiService, account: account)
    }

    static func aiCredential(account: String) -> String? {
        read(service: aiService, account: account)
    }

    @discardableResult
    static func deleteAICredential(account: String) -> Bool {
        return delete(service: aiService, account: account)
    }

    // MARK: - MCP 服务器令牌（独立 service，与 SSH 密码/AI 凭据分开）

    private static let mcpService = "com.weibreeze.forgessh.mcp-token"

    @discardableResult
    static func saveMCPToken(_ token: String, for serverID: UUID) -> Bool {
        return save(token, service: mcpService, account: serverID.uuidString)
    }

    static func mcpToken(for serverID: UUID) -> String? {
        read(service: mcpService, account: serverID.uuidString)
    }

    @discardableResult
    static func deleteMCPToken(for serverID: UUID) -> Bool {
        return delete(service: mcpService, account: serverID.uuidString)
    }
}
