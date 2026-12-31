import XCTest
@testable import NatSSH

final class StatusThresholdTests: XCTestCase {

    func testDefaults() {
        XCTAssertEqual(StatusMetric.cpu.defaultYellow, 70)
        XCTAssertEqual(StatusMetric.cpu.defaultRed, 90)
        XCTAssertEqual(StatusMetric.memory.defaultYellow, 75)
        XCTAssertEqual(StatusMetric.memory.defaultRed, 90)
        XCTAssertEqual(StatusMetric.disk.defaultYellow, 80)
        XCTAssertEqual(StatusMetric.disk.defaultRed, 90)
    }

    func testLevelBoundariesCPUDefaults() {
        // 低于黄线绿、黄线到红线之间黄、达到红线红；恰等于线算进上一档
        XCTAssertEqual(StatusThresholds.level(percent: 0, yellow: 70, red: 90), .normal)
        XCTAssertEqual(StatusThresholds.level(percent: 69.9, yellow: 70, red: 90), .normal)
        XCTAssertEqual(StatusThresholds.level(percent: 70, yellow: 70, red: 90), .warning)
        XCTAssertEqual(StatusThresholds.level(percent: 89.9, yellow: 70, red: 90), .warning)
        XCTAssertEqual(StatusThresholds.level(percent: 90, yellow: 70, red: 90), .critical)
        XCTAssertEqual(StatusThresholds.level(percent: 100, yellow: 70, red: 90), .critical)
    }

    func testLevelBoundariesMemoryAndDiskDefaults() {
        let memory = StatusMetric.memory
        XCTAssertEqual(StatusThresholds.level(percent: 74.9, yellow: memory.defaultYellow,
                                              red: memory.defaultRed), .normal)
        XCTAssertEqual(StatusThresholds.level(percent: 75, yellow: memory.defaultYellow,
                                              red: memory.defaultRed), .warning)
        let disk = StatusMetric.disk
        XCTAssertEqual(StatusThresholds.level(percent: 79.9, yellow: disk.defaultYellow,
                                              red: disk.defaultRed), .normal)
        XCTAssertEqual(StatusThresholds.level(percent: 80, yellow: disk.defaultYellow,
                                              red: disk.defaultRed), .warning)
        XCTAssertEqual(StatusThresholds.level(percent: 90, yellow: disk.defaultYellow,
                                              red: disk.defaultRed), .critical)
    }

    func testSettingYellowPushesRed() {
        // 黄线拖过红线：红线自动让开到黄线上一格
        var pair = StatusThresholds.settingYellow(95, red: 90)
        XCTAssertEqual(pair.yellow, 95)
        XCTAssertEqual(pair.red, 96)
        // 没拖过：红线不动
        pair = StatusThresholds.settingYellow(60, red: 90)
        XCTAssertEqual(pair.yellow, 60)
        XCTAssertEqual(pair.red, 90)
        // 黄线最多 99，红线最多 100
        pair = StatusThresholds.settingYellow(100, red: 90)
        XCTAssertEqual(pair.yellow, 99)
        XCTAssertEqual(pair.red, 100)
        // 黄线最少 0
        pair = StatusThresholds.settingYellow(-5, red: 90)
        XCTAssertEqual(pair.yellow, 0)
        XCTAssertEqual(pair.red, 90)
    }

    func testSettingRedPushesYellow() {
        // 红线拖过黄线：黄线自动让开到红线下一格
        var pair = StatusThresholds.settingRed(60, yellow: 70)
        XCTAssertEqual(pair.yellow, 59)
        XCTAssertEqual(pair.red, 60)
        // 没拖过：黄线不动
        pair = StatusThresholds.settingRed(95, yellow: 70)
        XCTAssertEqual(pair.yellow, 70)
        XCTAssertEqual(pair.red, 95)
        // 红线最少 1，黄线最少 0
        pair = StatusThresholds.settingRed(0, yellow: 70)
        XCTAssertEqual(pair.yellow, 0)
        XCTAssertEqual(pair.red, 1)
        // 红线最多 100
        pair = StatusThresholds.settingRed(120, yellow: 70)
        XCTAssertEqual(pair.yellow, 70)
        XCTAssertEqual(pair.red, 100)
    }

    func testNormalizedRepairsInvalidStoredPair() {
        // 存量黄线 ≥ 红线：以红线为准，黄线退到下一格
        var pair = StatusThresholds.normalized(yellow: 95, red: 90)
        XCTAssertEqual(pair.yellow, 89)
        XCTAssertEqual(pair.red, 90)
        // 越界值钳回 0...100 且黄 < 红
        pair = StatusThresholds.normalized(yellow: -10, red: 200)
        XCTAssertEqual(pair.yellow, 0)
        XCTAssertEqual(pair.red, 100)
        pair = StatusThresholds.normalized(yellow: 100, red: 100)
        XCTAssertEqual(pair.yellow, 99)
        XCTAssertEqual(pair.red, 100)
        // 合法值原样保留
        pair = StatusThresholds.normalized(yellow: 70, red: 90)
        XCTAssertEqual(pair.yellow, 70)
        XCTAssertEqual(pair.red, 90)
    }

    func testLevelWithInvalidStoredPairDoesNotCrashAndStaysOrdered() {
        // 黄 95 / 红 90 被规范化为 89 / 90 后判定
        XCTAssertEqual(StatusThresholds.level(percent: 88.9, yellow: 95, red: 90), .normal)
        XCTAssertEqual(StatusThresholds.level(percent: 89, yellow: 95, red: 90), .warning)
        XCTAssertEqual(StatusThresholds.level(percent: 90, yellow: 95, red: 90), .critical)
    }

    func testParsePercentInput() {
        // 合法：0...100 整数，可带空白与尾随 %
        XCTAssertEqual(StatusThresholds.parsePercentInput("70"), 70)
        XCTAssertEqual(StatusThresholds.parsePercentInput(" 0 "), 0)
        XCTAssertEqual(StatusThresholds.parsePercentInput("100"), 100)
        XCTAssertEqual(StatusThresholds.parsePercentInput("85%"), 85)
        XCTAssertEqual(StatusThresholds.parsePercentInput(" 85 % "), 85)
        // 不合法：一律 nil（界面禁用保存，不钳制）
        XCTAssertNil(StatusThresholds.parsePercentInput(""))
        XCTAssertNil(StatusThresholds.parsePercentInput(" "))
        XCTAssertNil(StatusThresholds.parsePercentInput("101"))
        XCTAssertNil(StatusThresholds.parsePercentInput("-5"))
        XCTAssertNil(StatusThresholds.parsePercentInput("7.5"))
        XCTAssertNil(StatusThresholds.parsePercentInput("abc"))
        XCTAssertNil(StatusThresholds.parsePercentInput("7a"))
        XCTAssertNil(StatusThresholds.parsePercentInput("%"))
    }

    func testStorageKeysAreDistinctPerMetric() {
        let keys = StatusMetric.allCases.flatMap { [$0.yellowKey, $0.redKey] }
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertFalse(keys.contains(StatusThresholds.enabledKey))
    }
}
