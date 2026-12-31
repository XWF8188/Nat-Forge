import XCTest
@testable import NatSSH

@MainActor
final class ThemeBlueTests: XCTestCase {

    func testDefaultAccentIsSystemBlue() {
        XCTAssertEqual(ThemeManager.defaultAccentHex, "#007AFF")
        XCTAssertEqual(ThemeManager.migratedAccentHex(saved: nil, migrationDone: false),
                       "#007AFF")
    }

    func testLegacyDefaultPurpleMigratesOnlyOnce() {
        XCTAssertEqual(
            ThemeManager.migratedAccentHex(saved: "#7359F2", migrationDone: false),
            "#007AFF")
        XCTAssertEqual(
            ThemeManager.migratedAccentHex(saved: "#7359f2", migrationDone: false),
            "#007AFF")
        // 迁移完成后用户手动选回旧紫色，应尊重其选择。
        XCTAssertEqual(
            ThemeManager.migratedAccentHex(saved: "#7359F2", migrationDone: true),
            "#7359F2")
    }

    func testCustomAccentIsPreserved() {
        XCTAssertEqual(
            ThemeManager.migratedAccentHex(saved: "#34C759", migrationDone: false),
            "#34C759")
    }

    func testDefaultPresetRestoresOriginalBackground() {
        XCTAssertEqual(ThemeManager.defaultPresetID, "catppuccin-macchiato")
        XCTAssertEqual(ThemeManager.migratedPresetID(saved: nil, migrationDone: false),
                       "catppuccin-macchiato")
        XCTAssertEqual(
            ThemeManager.migratedPresetID(saved: "ocean",
                                          migrationDone: false),
            "catppuccin-macchiato")
    }

    func testOtherPresetAndClearedPresetArePreserved() {
        XCTAssertEqual(
            ThemeManager.migratedPresetID(saved: "dracula", migrationDone: false),
            "dracula")
        XCTAssertNil(
            ThemeManager.migratedPresetID(saved: "none", migrationDone: false))
        // 背景恢复完成后用户手动再选 Ocean，应尊重其选择。
        XCTAssertEqual(
            ThemeManager.migratedPresetID(saved: "ocean",
                                          migrationDone: true),
            "ocean")
    }
}
