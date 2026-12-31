import XCTest
@testable import NatSSH

@MainActor
final class CommandSnippetTests: XCTestCase {
    func testStoreCRUDAndPersistence() {
        let suite = "snippets-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CommandSnippetStore(defaults: defaults)
        store.add(title: " 查看节点 ", command: " agsbx list ")
        store.add(title: "", command: "ls")
        store.add(title: "空命令", command: "  ")
        XCTAssertEqual(store.snippets.count, 1)
        XCTAssertEqual(store.snippets[0].title, "查看节点")
        XCTAssertEqual(store.snippets[0].command, "agsbx list")

        var edited = store.snippets[0]
        edited.command = "cat ~/agsbx/sh.txt"
        store.update(edited)
        let reloaded = CommandSnippetStore(defaults: defaults)
        XCTAssertEqual(reloaded.snippets.first?.command, "cat ~/agsbx/sh.txt")

        reloaded.delete(edited)
        XCTAssertTrue(CommandSnippetStore(defaults: defaults).snippets.isEmpty)
    }

    func testPayloadInsertDoesNotExecute() {
        let insert = String(decoding: CommandSnippetStore.payload(
            command: "ls -la\npwd", execute: false), as: UTF8.self)
        XCTAssertTrue(insert.hasPrefix("\u{1B}[200~"))
        XCTAssertTrue(insert.hasSuffix("\u{1B}[201~"))
        XCTAssertFalse(insert.hasSuffix("\r"))
        let execute = String(decoding: CommandSnippetStore.payload(
            command: "ls", execute: true), as: UTF8.self)
        XCTAssertTrue(execute.hasSuffix("\u{1B}[201~\r"))
    }

    func testSnippetsInBackupAllowlist() {
        XCTAssertTrue(BackupService.isBackupKey(CommandSnippetStore.defaultsKey))
        XCTAssertTrue(BackupService.manifestKeys.contains("backup.m.snippets"))
        XCTAssertTrue(BackupService.manifestLines(.zhHans).contains("终端命令片段"))
        XCTAssertTrue(BackupService.manifestLines(.es).contains("Fragmentos de comandos del terminal"))
    }
}
