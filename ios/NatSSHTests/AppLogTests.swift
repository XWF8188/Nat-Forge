import XCTest
@testable import NatSSH

final class AppLogTests: XCTestCase {
    private func makeStore() -> (AppLogStore, UserDefaults) {
        let suite = "applog.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (AppLogStore(defaults: defaults), defaults)
    }

    func testRecordSanitizesAndPersists() {
        let (store, defaults) = makeStore()
        store.record(category: .ssh, level: .error, operation: "ssh.execute",
                     serverName: "my-server password=hunter2secret",
                     success: false, errorCode: "HTTP 401", durationMs: 123)
        let entries = store.snapshot()
        XCTAssertEqual(entries.count, 1)
        let entry = entries[0]
        XCTAssertEqual(entry.category, .ssh)
        XCTAssertEqual(entry.level, .error)
        XCTAssertEqual(entry.success, false)
        XCTAssertEqual(entry.errorCode, "HTTP 401")
        XCTAssertEqual(entry.durationMs, 123)
        // 密码不进日志
        XCTAssertFalse(entry.serverName?.contains("hunter2secret") ?? true)
        // 持久化：新 store 从同一 defaults 读回
        let reloaded = AppLogStore(defaults: defaults)
        XCTAssertEqual(reloaded.snapshot().count, 1)
        XCTAssertEqual(reloaded.snapshot()[0].operation, "ssh.execute")
    }

    func testCapAndClear() {
        let (store, _) = makeStore()
        for index in 0..<(AppLogStore.maxEntries + 5) {
            store.record(category: .app, level: .info,
                         operation: "app.launch", serverName: "s\(index)")
        }
        XCTAssertEqual(store.snapshot().count, AppLogStore.maxEntries)
        // 最旧的被挤掉
        XCTAssertEqual(store.snapshot().first?.serverName, "s5")
        store.clear()
        XCTAssertTrue(store.snapshot().isEmpty)
    }

    func testStatusProbeFailureThrottled() {
        let (store, _) = makeStore()
        let start = Date()
        store.record(category: .ssh, level: .error, operation: "ssh.status",
                     serverName: "a", success: false, errorCode: "timeout",
                     date: start)
        store.record(category: .ssh, level: .error, operation: "ssh.status",
                     serverName: "a", success: false, errorCode: "timeout",
                     date: start.addingTimeInterval(60))
        XCTAssertEqual(store.snapshot().count, 1)
        store.record(category: .ssh, level: .error, operation: "ssh.status",
                     serverName: "a", success: false, errorCode: "timeout",
                     date: start.addingTimeInterval(301))
        XCTAssertEqual(store.snapshot().count, 2)
    }

    func testExportRedactedAndLocalized() {
        let (store, _) = makeStore()
        store.record(category: .ai, level: .info, operation: "ai.chat",
                     success: true, durationMs: 42)
        let text = store.exportText(language: .en)
        XCTAssertTrue(text.contains("AI chat request"))
        XCTAssertTrue(text.contains("Success"))
        XCTAssertTrue(text.contains("42 ms"))
        let spanish = store.exportText(language: .es)
        XCTAssertTrue(spanish.contains("Solicitud de chat IA"))
    }

    func testErrorCodeOnlyNoMessage() {
        let error = NSError(domain: NSURLErrorDomain,
                            code: URLError.timedOut.rawValue,
                            userInfo: [NSLocalizedDescriptionKey:
                                        "token=supersecretvalue"])
        let code = AppLogStore.errorCode(for: error)
        XCTAssertTrue(code.contains("NSURLErrorDomain"))
        XCTAssertFalse(code.contains("supersecretvalue"))
    }

    func testLogLocalizationAllLanguages() {
        let keys = ["applog.title", "applog.desc", "applog.view",
                    "applog.count", "applog.empty", "applog.export",
                    "applog.clear", "applog.clearConfirmTitle",
                    "applog.clearConfirmMessage", "applog.filterAll",
                    "applog.server", "applog.success", "applog.failure",
                    "applog.errorCode", "applog.exportHeader",
                    "backup.m.applog"]
            + AppLogCategory.allCases.map { $0.titleKey }
            + AppLogLevel.allCases.map { $0.titleKey }
            + ["ssh.execute", "ssh.status", "ssh.terminal", "ai.chat",
               "ai.models", "ai.mcpList", "ai.mcpCall", "backup.export",
               "backup.importValidate", "backup.import", "app.launch",
               "app.exception"].map { "applog.op.\($0)" }
        for language in AppLanguage.allCases {
            for key in keys {
                XCTAssertNotEqual(L10n.t(key, language), key,
                                  "\(key) \(language)")
            }
        }
    }

    func testBackupIncludesAppLog() {
        XCTAssertTrue(BackupService.isBackupKey(AppLogStore.storageKey))
        XCTAssertTrue(BackupService.manifestKeys.contains("backup.m.applog"))
    }
}
