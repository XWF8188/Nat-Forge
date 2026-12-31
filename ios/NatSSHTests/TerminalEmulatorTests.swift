import XCTest
@testable import NatSSH

final class TerminalEmulatorTests: XCTestCase {
    private func text(_ emulator: TerminalEmulator) -> String {
        emulator.displayLines.map {
            String($0.map(\.char)).trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }

    func testPlainTextAndPrompt() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("root@host:~# ls\r\nfile.txt\r\nroot@host:~# ".utf8))
        XCTAssertTrue(text(emulator).contains("root@host:~# ls"))
        XCTAssertTrue(text(emulator).contains("file.txt"))
    }

    func testSGRColorAndReset() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("\u{1B}[31mred\u{1B}[0m plain".utf8))
        let line = emulator.displayLines[0]
        XCTAssertEqual(line[0].fg, .palette[1])
        XCTAssertEqual(line[4].fg, .foreground)
    }

    func testClearScreenAndCursorHome() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("old\r\nold2\u{1B}[2J\u{1B}[Hnew".utf8))
        XCTAssertTrue(text(emulator).hasPrefix("new"))
        XCTAssertFalse(text(emulator).contains("old"))
    }

    func testCarriageReturnOverwrite() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("progress 10%\rprogress 100%".utf8))
        XCTAssertTrue(text(emulator).contains("progress 100%"))
        XCTAssertFalse(text(emulator).contains("10%"))
    }

    func testAlternateScreenRestores() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("shell\r\n\u{1B}[?1049hvim screen\u{1B}[?1049l".utf8))
        XCTAssertTrue(text(emulator).contains("shell"))
        XCTAssertFalse(text(emulator).contains("vim"))
    }

    func testScrollback() {
        let emulator = TerminalEmulator(cols: 40, rows: 4)
        for index in 0..<10 {
            emulator.feed(Data("line\(index)\r\n".utf8))
        }
        XCTAssertTrue(text(emulator).contains("line0"))
        XCTAssertTrue(text(emulator).contains("line9"))
    }

    func test256Color() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("\u{1B}[38;5;196mX".utf8))
        XCTAssertEqual(emulator.displayLines[0][0].fg, .xterm256(196))
    }

    func testResize() {
        let emulator = TerminalEmulator(cols: 80, rows: 24)
        emulator.feed(Data("hello".utf8))
        emulator.resize(cols: 40, rows: 10)
        XCTAssertEqual(emulator.cols, 40)
        XCTAssertTrue(text(emulator).contains("hello"))
    }

    func testHostileCSIParamsDoNotCrash() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("\u{1B}[38;5;257mX\u{1B}[999999999999999999B\u{1B}[100000000L\u{1B}[100000000M".utf8))
        XCTAssertTrue(text(emulator).contains("X"))
    }

    func testAlternateScreenResizeThenRestore() {
        let emulator = TerminalEmulator(cols: 40, rows: 6)
        emulator.feed(Data("main\u{1B}[?1049halt".utf8))
        emulator.resize(cols: 80, rows: 24)
        emulator.feed(Data("\u{1B}[?1049lX".utf8))
        XCTAssertTrue(text(emulator).contains("main"))
    }
}
