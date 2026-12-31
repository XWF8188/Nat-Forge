import XCTest
@testable import NatSSH

final class TabBarScrollTests: XCTestCase {

    private func decide(expanded: Bool, anchorMin: Double?, anchorMax: Double?,
                        offset: Double, scrollable: Bool = true,
                        user: Bool = true) -> TabBarScrollLogic.Decision {
        TabBarScrollLogic.decide(expanded: expanded, anchorMin: anchorMin,
                                 anchorMax: anchorMax, offset: offset,
                                 scrollable: scrollable, userScrolling: user)
    }

    func testScrollUpCollapsesAfterThreshold() {
        // 上滑累计未达阈值不缩，anchor 记录到过的位置区间
        var d = decide(expanded: true, anchorMin: 100, anchorMax: 100, offset: 120)
        XCTAssertTrue(d.expanded)
        XCTAssertEqual(d.anchorMin, 100)
        XCTAssertEqual(d.anchorMax, 120)
        // 累计达 28 缩长条
        d = decide(expanded: true, anchorMin: d.anchorMin, anchorMax: d.anchorMax,
                   offset: 128)
        XCTAssertFalse(d.expanded)
    }

    func testScrollDownAlsoCollapsesAfterThreshold() {
        // 下滑同样缩：未达阈值不缩，达 28 缩长条
        var d = decide(expanded: true, anchorMin: 300, anchorMax: 300, offset: 280)
        XCTAssertTrue(d.expanded)
        XCTAssertEqual(d.anchorMin, 280)
        XCTAssertEqual(d.anchorMax, 300)
        d = decide(expanded: true, anchorMin: d.anchorMin, anchorMax: d.anchorMax,
                   offset: 272)
        XCTAssertFalse(d.expanded)
    }

    func testDirectionReversalAccumulatesRange() {
        // 先上滑 20 再反向下滑动，总行程区间达 28 也缩
        var d = decide(expanded: true, anchorMin: 100, anchorMax: 100, offset: 120)
        XCTAssertTrue(d.expanded)
        d = decide(expanded: true, anchorMin: d.anchorMin, anchorMax: d.anchorMax,
                   offset: 92)
        XCTAssertFalse(d.expanded)
    }

    func testCollapsedStaysCollapsedWhileScrollingEitherWayAndAtEdges() {
        // 已缩起且仍在滚动：上滑、下滑、划到顶、划到底都保持长条，
        // 停止滑动由传感器恢复（见下）
        XCTAssertFalse(decide(expanded: false, anchorMin: 300, anchorMax: 300,
                              offset: 900).expanded)
        XCTAssertFalse(decide(expanded: false, anchorMin: 300, anchorMax: 300,
                              offset: 100).expanded)
        XCTAssertFalse(decide(expanded: false, anchorMin: 300, anchorMax: 300,
                              offset: 0).expanded)
    }

    func testNonUserScrollAndShortContentNeverFlip() {
        // 程序/布局滚动只同步 anchor，不缩
        let d = decide(expanded: true, anchorMin: 0, anchorMax: 0,
                       offset: 500, user: false)
        XCTAssertTrue(d.expanded)
        XCTAssertEqual(d.anchorMin, 500)
        XCTAssertEqual(d.anchorMax, 500)
        // 内容不满一屏不翻转
        let s = decide(expanded: true, anchorMin: 0, anchorMax: 0,
                       offset: 100, scrollable: false)
        XCTAssertTrue(s.expanded)
    }

    func testSensorCollapsesScrollingAndRestoresWhenStopped() {
        let sensor = TabBarScrollSensor()
        sensor.restoreDelay = 60  // 本用例只验停稳立即恢复，不等静止计时
        var flips: [Bool] = []
        sensor.onFlip = { flips.append($0) }
        sensor.phaseChanged(userScrolling: true)
        sensor.sample(offset: 100, distanceFromBottom: 500, scrollable: true)
        sensor.sample(offset: 200, distanceFromBottom: 400, scrollable: true)
        sensor.sample(offset: 260, distanceFromBottom: 340, scrollable: true)
        XCTAssertEqual(flips, [false])
        XCTAssertFalse(sensor.expanded)
        // 仍在滚动（含划到底、反向下滑）保持长条
        sensor.sample(offset: 900, distanceFromBottom: 0, scrollable: true)
        sensor.sample(offset: 500, distanceFromBottom: 400, scrollable: true)
        XCTAssertEqual(flips, [false])
        XCTAssertFalse(sensor.expanded)
        // 停止滑动（停稳）立即恢复完整栏
        sensor.phaseChanged(userScrolling: false, stopped: true)
        XCTAssertEqual(flips, [false, true])
        XCTAssertTrue(sensor.expanded)
        // 恢复后再次下滑滚动，累计达阈值再缩；停稳再恢复
        sensor.phaseChanged(userScrolling: true)
        sensor.sample(offset: 500, distanceFromBottom: 400, scrollable: true)
        XCTAssertEqual(flips, [false, true])
        sensor.sample(offset: 470, distanceFromBottom: 430, scrollable: true)
        XCTAssertEqual(flips, [false, true, false])
        sensor.phaseChanged(userScrolling: false, stopped: true)
        XCTAssertEqual(flips, [false, true, false, true])
        XCTAssertTrue(sensor.expanded)
    }

    func testSensorRestoresAfterStationaryTimeout() {
        // 手指按住不动（无新采样）超过静止延时，也判定停止滑动恢复
        let sensor = TabBarScrollSensor()
        sensor.restoreDelay = 0.05
        var flips: [Bool] = []
        sensor.onFlip = { flips.append($0) }
        sensor.phaseChanged(userScrolling: true)
        sensor.sample(offset: 100, distanceFromBottom: 500, scrollable: true)
        sensor.sample(offset: 200, distanceFromBottom: 400, scrollable: true)
        XCTAssertEqual(flips, [false])
        let restored = expectation(description: "stationary restore")
        sensor.onFlip = { expanded in
            flips.append(expanded)
            if expanded { restored.fulfill() }
        }
        wait(for: [restored], timeout: 2)
        XCTAssertEqual(flips, [false, true])
        XCTAssertTrue(sensor.expanded)
    }

    func testManualCollapseStaysUntilScrollThenStop() {
        // 点当前标签手动缩回（reset）不被计时自动恢复；
        // 之后滚动再停稳才恢复
        let sensor = TabBarScrollSensor()
        sensor.restoreDelay = 0.05
        var flips: [Bool] = []
        sensor.onFlip = { flips.append($0) }
        sensor.reset(expanded: false)
        let runLoop = expectation(description: "wait past restore delay")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            runLoop.fulfill()
        }
        wait(for: [runLoop], timeout: 2)
        XCTAssertEqual(flips, [])
        XCTAssertFalse(sensor.expanded)
    }
}
