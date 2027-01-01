import XCTest
@testable import NatSSH

final class BackupTests: XCTestCase {
    func testBackupLocalizationAllLanguages() {
        // 备份区全部文案 8 语都有词条（查不到会回退 key 本身）
        let keys = ["backup.title", "backup.includes", "backup.m.credentials",
                    "backup.noteEncrypted", "backup.notePlain",
                    "backup.encryptedToggle", "backup.passwordPlaceholder",
                    "backup.passwordConfirm", "backup.export", "backup.import",
                    "backup.importNote", "backup.exportFailed", "backup.exportDone",
                    "backup.readFailed", "backup.importTitle", "backup.importPassword",
                    "backup.validatePreview", "backup.importPasswordNote",
                    "backup.confirmOverwriteTitle", "backup.overwrite",
                    "backup.previewWithCred", "backup.previewNoCred",
                    "backup.importDone", "backup.importFailed",
                    "backup.err.notBackup", "backup.err.unsupportedVersion",
                    "backup.err.wrongPassword", "backup.err.corrupted"]
            + BackupService.manifestKeys
        for language in AppLanguage.allCases {
            for key in keys {
                XCTAssertNotEqual(L10n.t(key, language), key, "\(key) \(language)")
            }
            XCTAssertEqual(BackupService.manifestLines(language).count,
                           BackupService.manifestKeys.count)
        }
        XCTAssertEqual(L10n.t("backup.title", .es),
                       "Copia de seguridad y restauración")
    }

    func testBackupKeyAllowlist() {
        for key in ["servers.v1", "ai.conversations.v1", "ai.memories.v1",
                    "ai.mcpServers.v1", "ai.usageStats.v1",
                    "forgePreset.v2.x", "hostkey.example.com:22",
                    "statusThresholds.cpu.yellow", "APP.glassIntensity",
                    "appearance", "appLanguage"] {
            XCTAssertTrue(BackupService.isBackupKey(key), key)
        }
        // v1.1.4 小组件已移除，旧配置键不再进备份
        for key in ["widget.serverName", "widget.host", "widget.port"] {
            XCTAssertFalse(BackupService.isBackupKey(key), key)
        }
        XCTAssertFalse(BackupService.isBackupKey("faceIDLockEnabled"))
        for key in ["deleteProtection.memory", "deleteProtection.skills",
                    "deleteProtection.context", "deleteProtection.mcp"] {
            XCTAssertFalse(BackupService.isBackupKey(key))
        }
        XCTAssertFalse(BackupService.isBackupKey("com.apple.something"))
    }

    /// 旧版备份带小组件键：导入不报错，键被丢弃，其余照常。
    func testOldBackupWidgetKeysDropped() throws {
        func b64(_ value: String) throws -> String {
            try PropertyListSerialization.data(
                fromPropertyList: value, format: .binary, options: 0
            ).base64EncodedString()
        }
        let payload = BackupService.Payload(defaults: [
            "appearance": try b64("dark"),
            "widget.serverName": try b64("old"),
            "widget.host": try b64("example.com"),
            "widget.port": try b64("22"),
            "settingsSectionExpanded.widget": try b64("true"),
        ], credentials: [:])
        let envelope = BackupService.Envelope(
            format: BackupService.format, version: 1, createdAt: "x",
            appVersion: "1.1.3", encrypted: false, includesCredentials: false,
            salt: nil, sealedBox: nil, payload: payload)
        let preview = try BackupService.parse(
            JSONEncoder().encode(envelope), password: nil)
        XCTAssertEqual(Set(preview.payload.defaults.keys), ["appearance"])
    }

    func testPlainBackupHasNoCredentials() throws {
        let data = try BackupService.makeBackup(password: nil)
        let preview = try BackupService.parse(data, password: nil)
        XCTAssertFalse(preview.envelope.encrypted)
        XCTAssertFalse(preview.envelope.includesCredentials)
        XCTAssertTrue(preview.payload.credentials.isEmpty)
    }

    func testEncryptedRoundTripAndWrongPassword() throws {
        let data = try BackupService.makeBackup(password: "correct-horse-8")
        let preview = try BackupService.parse(data, password: "correct-horse-8")
        XCTAssertTrue(preview.envelope.encrypted)
        XCTAssertTrue(preview.envelope.includesCredentials)
        XCTAssertThrowsError(try BackupService.parse(data, password: "wrong-password"))
        XCTAssertThrowsError(try BackupService.parse(data, password: nil))
        // 密文里不应出现明文凭据字段名
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("sshPassword."))
    }

    func testRejectsNonBackupAndFutureVersion() {
        XCTAssertThrowsError(try BackupService.parse(Data("{}".utf8), password: nil))
        let future = """
        {"format":"natssh-backup","version":99,"createdAt":"x","appVersion":"9",
         "encrypted":false,"includesCredentials":false,
         "payload":{"defaults":{},"credentials":{}}}
        """
        XCTAssertThrowsError(try BackupService.parse(Data(future.utf8), password: nil))
    }

    func testApplyRestoresDefaults() throws {
        let suite = "backup-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("old", forKey: "appearance")
        let payload = BackupService.Payload(defaults: [
            "appearance": try PropertyListSerialization.data(
                fromPropertyList: "dark", format: .binary, options: 0).base64EncodedString(),
        ], credentials: [:])
        let envelope = BackupService.Envelope(
            format: BackupService.format, version: 1, createdAt: "x",
            appVersion: "1.1.0", encrypted: false, includesCredentials: false,
            salt: nil, sealedBox: nil, payload: payload)
        try BackupService.apply(
            BackupService.Preview(envelope: envelope, payload: payload),
            defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: "appearance"), "dark")
    }

    func testPartialBackupOnlyRestoresSelectedCategories() throws {
        let suite = "backup-partial-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("keep", forKey: "ai.memories.v1")
        let payload = BackupService.Payload(defaults: [
            "appearance": try PropertyListSerialization.data(
                fromPropertyList: "dark", format: .binary, options: 0).base64EncodedString(),
        ], credentials: [:], selectedCategories: ["settings"])
        let envelope = BackupService.Envelope(
            format: BackupService.format, version: 1, createdAt: "x",
            appVersion: "1.0.12", encrypted: false, includesCredentials: false,
            salt: nil, sealedBox: nil, payload: payload)
        try BackupService.apply(
            BackupService.Preview(envelope: envelope, payload: payload),
            defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: "appearance"), "dark")
        XCTAssertEqual(defaults.string(forKey: "ai.memories.v1"), "keep")
        XCTAssertEqual(BackupService.category(forKey: "ai.memories.v1"), .memory)
    }

    func testDeleteProtectionSkipsBackupRestoreCategory() throws {
        let suite = "backup-protection-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "deleteProtection.memory")
        defaults.set("keep", forKey: "ai.memories.v1")
        let payload = BackupService.Payload(defaults: [
            "appearance": try PropertyListSerialization.data(
                fromPropertyList: "dark", format: .binary, options: 0).base64EncodedString(),
        ], credentials: [:], selectedCategories: ["settings", "memory"])
        let envelope = BackupService.Envelope(
            format: BackupService.format, version: 2, createdAt: "x",
            appVersion: "1.0.12", encrypted: false, includesCredentials: false,
            salt: nil, sealedBox: nil, payload: payload)
        try BackupService.apply(
            BackupService.Preview(envelope: envelope, payload: payload),
            defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: "appearance"), "dark")
        XCTAssertEqual(defaults.string(forKey: "ai.memories.v1"), "keep")
    }

    /// 恢复后热刷新：store 重读 defaults 立即生效，键被删时清内存不残留，
    /// 不用重启 App（v1.1.5 修复）。
    @MainActor
    func testStoresReloadFromDefaultsAfterRestore() async throws {
        let suite = "backup-reload-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // AI：先有旧会话，恢复写入新会话后 reload 看到新、再删键 reload 清空
        let ai = AIStore(defaults: defaults)
        var old = AIConversation()
        old.title = "old"
        old.messages = [AIMessage(role: .user, content: "hi")]
        ai.upsertConversation(old)
        XCTAssertEqual(ai.conversations.count, 1)
        // 与真实恢复流程一致：等落盘、恢复写入前先作废排空在途旧写
        let saveDeadline = Date().addingTimeInterval(10)
        while ai.hasPendingSave, Date() < saveDeadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(ai.hasPendingSave)
        ai.prepareForRestore()
        var restored = AIConversation()
        restored.title = "restored"
        restored.messages = [AIMessage(role: .user, content: "yo")]
        defaults.set(try JSONEncoder().encode([restored]),
                     forKey: "ai.conversations.v1")
        ai.reloadFromDefaults()
        XCTAssertEqual(ai.conversations.map(\.title), ["restored"])
        defaults.removeObject(forKey: "ai.conversations.v1")
        ai.reloadFromDefaults()
        XCTAssertTrue(ai.conversations.isEmpty)

        // 命令片段
        let snippets = CommandSnippetStore(defaults: defaults)
        snippets.add(title: "a", command: "ls")
        defaults.set(try JSONEncoder().encode(
            [CommandSnippet(title: "b", command: "pwd")]),
            forKey: CommandSnippetStore.defaultsKey)
        snippets.reloadFromDefaults()
        XCTAssertEqual(snippets.snippets.map(\.title), ["b"])
        defaults.removeObject(forKey: CommandSnippetStore.defaultsKey)
        snippets.reloadFromDefaults()
        XCTAssertTrue(snippets.snippets.isEmpty)

        // 日志
        let log = AppLogStore(defaults: defaults)
        log.record(category: .backup, level: .info,
                   operation: "backup.export", success: true)
        XCTAssertEqual(log.snapshot().count, 1)
        defaults.removeObject(forKey: AppLogStore.storageKey)
        log.reloadFromDefaults()
        XCTAssertTrue(log.snapshot().isEmpty)
    }
}
