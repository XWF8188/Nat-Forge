import Foundation

/// 终端模拟器（v1.1.1 真 PTY）：解析 ANSI/VT 转义，维护屏幕行+光标+回滚。
/// 支持：SGR 颜色（16/256/真彩/粗体/反显）、CR/LF/BS/TAB、CSI 光标移动/
/// 清屏/清行/插入删除行列/滚动区、备用屏幕（vim/top）、OSC 剥离。
/// 边界明示：不是完整 xterm——鼠标上报、六图、复杂字符集切换不支持，
/// 宽字符按 1 列计（中文提示符可能错位一格），够日常 shell/vim/top 用。
struct TerminalColor: Equatable {
    var r: UInt8; var g: UInt8; var b: UInt8
    static let foreground = TerminalColor(r: 0xE6, g: 0xE6, b: 0xE6)
    static let background = TerminalColor(r: 0x0B, g: 0x0E, b: 0x14)
    static let palette: [TerminalColor] = [
        .init(r: 0x1C, g: 0x1C, b: 0x1E), .init(r: 0xFF, g: 0x5F, b: 0x57),
        .init(r: 0x5A, g: 0xF7, b: 0x8B), .init(r: 0xFE, g: 0xBC, b: 0x2E),
        .init(r: 0x57, g: 0x9C, b: 0xFF), .init(r: 0xC7, g: 0x92, b: 0xEA),
        .init(r: 0x4E, g: 0xC9, b: 0xD4), .init(r: 0xE6, g: 0xE6, b: 0xE6),
        .init(r: 0x6E, g: 0x6E, b: 0x73), .init(r: 0xFF, g: 0x8A, b: 0x80),
        .init(r: 0x8B, g: 0xFF, b: 0xB0), .init(r: 0xFF, g: 0xD9, b: 0x66),
        .init(r: 0x82, g: 0xB4, b: 0xFF), .init(r: 0xD9, g: 0xA8, b: 0xFF),
        .init(r: 0x7E, g: 0xE0, b: 0xEA), .init(r: 0xFF, g: 0xFF, b: 0xFF),
    ]
    static func xterm256(_ n: Int) -> TerminalColor {
        // 钳到 0...255：超界值（如 38;5;999）会让灰阶 UInt8 溢出/色块下标越界崩溃
        let n = min(max(n, 0), 255)
        if n < 16 { return palette[n] }
        if n >= 232 {
            let v = UInt8(8 + (n - 232) * 10)
            return .init(r: v, g: v, b: v)
        }
        let i = n - 16
        let steps: [UInt8] = [0, 95, 135, 175, 215, 255]
        return .init(r: steps[i / 36], g: steps[(i / 6) % 6], b: steps[i % 6])
    }
}

struct TerminalCell: Equatable {
    var char: Character = " "
    var fg: TerminalColor = .foreground
    var bg: TerminalColor = .background
    var bold = false
    static let blank = TerminalCell()
}

final class TerminalEmulator {
    private(set) var cols: Int
    private(set) var rows: Int
    private var screen: [[TerminalCell]]
    private var scrollback: [[TerminalCell]] = []
    private var savedScreen: [[TerminalCell]]?
    private var savedCursor = (row: 0, col: 0)
    private var cursorRow = 0
    private var cursorCol = 0
    private var scrollTop = 0
    private var scrollBottom: Int
    private var fg: TerminalColor = .foreground
    private var bg: TerminalColor = .background
    private var bold = false
    private var inverse = false
    private var pendingWrap = false
    private var escapeBuffer: [UInt8] = []
    private var inEscape = false
    private var utf8Buffer: [UInt8] = []
    let scrollbackLimit = 2000

    init(cols: Int = 80, rows: Int = 24) {
        self.cols = min(max(10, cols), 1000)
        self.rows = min(max(4, rows), 500)
        self.screen = Array(repeating: Array(repeating: TerminalCell.blank, count: self.cols), count: self.rows)
        self.scrollBottom = self.rows - 1
    }

    func resize(cols newCols: Int, rows newRows: Int) {
        let c = min(max(10, newCols), 1000), r = min(max(4, newRows), 500)
        guard c != cols || r != rows else { return }
        screen = Self.resized(screen, cols: c, rows: r)
        // 备用屏幕的保存画面同步缩放：不缩放的话退出 vim 恢复旧尺寸，
        // 之后 put/清行按新 cols/rows 下标访问旧数组会越界崩溃
        if let saved = savedScreen {
            savedScreen = Self.resized(saved, cols: c, rows: r)
        }
        cols = c; rows = r
        scrollTop = 0; scrollBottom = r - 1
        cursorRow = min(cursorRow, r - 1); cursorCol = min(cursorCol, c - 1)
        savedCursor = (min(savedCursor.row, r - 1), min(savedCursor.col, c - 1))
    }

    private static func resized(_ grid: [[TerminalCell]],
                                cols: Int, rows: Int) -> [[TerminalCell]] {
        var next = Array(repeating: Array(repeating: TerminalCell.blank, count: cols),
                         count: rows)
        for row in 0..<min(rows, grid.count) {
            for col in 0..<min(cols, grid[row].count) {
                next[row][col] = grid[row][col]
            }
        }
        return next
    }

    /// 全部可见行（回滚+屏幕），尾部空行裁掉但保留光标行。
    var displayLines: [[TerminalCell]] {
        var lines = scrollback + screen
        let cursorLine = scrollback.count + cursorRow
        while lines.count > cursorLine + 1,
              lines.last?.allSatisfy({ $0.char == " " && $0.bg == .background }) == true {
            lines.removeLast()
        }
        return lines
    }

    var cursorDisplayLine: Int { scrollback.count + cursorRow }
    var cursorColumn: Int { cursorCol }

    func feed(_ data: Data) {
        for byte in data { feed(byte: byte) }
    }

    private func feed(byte: UInt8) {
        if inEscape {
            escapeBuffer.append(byte)
            if escapeComplete() {
                handleEscape(escapeBuffer)
                escapeBuffer = []
                inEscape = false
            } else if escapeBuffer.count > 1024 {
                escapeBuffer = []; inEscape = false
            }
            return
        }
        switch byte {
        case 0x1B:
            flushUTF8()
            inEscape = true
            escapeBuffer = []
        case 0x0D: // CR
            cursorCol = 0; pendingWrap = false
        case 0x0A, 0x0B, 0x0C: // LF/VT/FF
            lineFeed()
        case 0x08: // BS
            cursorCol = max(0, cursorCol - 1); pendingWrap = false
        case 0x09: // TAB
            cursorCol = min(cols - 1, (cursorCol / 8 + 1) * 8); pendingWrap = false
        case 0x07, 0x00:
            break
        default:
            if byte < 0x20 { break }
            utf8Buffer.append(byte)
            if let text = String(bytes: utf8Buffer, encoding: .utf8) {
                utf8Buffer = []
                for char in text { put(char) }
            } else if utf8Buffer.count > 4 {
                utf8Buffer = []
                put("�")
            }
        }
    }

    private func flushUTF8() {
        if !utf8Buffer.isEmpty {
            put("�")
            utf8Buffer = []
        }
    }

    private func put(_ char: Character) {
        if pendingWrap {
            cursorCol = 0
            lineFeed()
            pendingWrap = false
        }
        var cell = TerminalCell(char: char, fg: inverse ? bg : fg,
                                bg: inverse ? fg : bg, bold: bold)
        if cell.bg == .background && inverse { cell.bg = .foreground }
        screen[cursorRow][cursorCol] = cell
        if cursorCol == cols - 1 {
            pendingWrap = true
        } else {
            cursorCol += 1
        }
    }

    private func lineFeed() {
        pendingWrap = false
        if cursorRow == scrollBottom {
            let removed = screen.remove(at: scrollTop)
            if scrollTop == 0 && savedScreen == nil {
                scrollback.append(removed)
                if scrollback.count > scrollbackLimit {
                    scrollback.removeFirst(scrollback.count - scrollbackLimit)
                }
            }
            screen.insert(Array(repeating: TerminalCell.blank, count: cols), at: scrollBottom)
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
    }

    private func escapeComplete() -> Bool {
        guard let first = escapeBuffer.first else { return false }
        switch first {
        case UInt8(ascii: "["): // CSI ... final 0x40-0x7E
            guard escapeBuffer.count > 1, let last = escapeBuffer.last else { return false }
            return last >= 0x40 && last <= 0x7E
        case UInt8(ascii: "]"): // OSC ... BEL or ST
            if escapeBuffer.last == 0x07 { return true }
            return escapeBuffer.count > 1
                && escapeBuffer[escapeBuffer.count - 2] == 0x1B
                && escapeBuffer.last == UInt8(ascii: "\\")
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "#"):
            return escapeBuffer.count >= 2
        default:
            return true
        }
    }

    private func handleEscape(_ bytes: [UInt8]) {
        guard let first = bytes.first else { return }
        switch first {
        case UInt8(ascii: "["):
            handleCSI(Array(bytes.dropFirst()))
        case UInt8(ascii: "7"):
            savedCursor = (cursorRow, cursorCol)
        case UInt8(ascii: "8"):
            cursorRow = min(savedCursor.row, rows - 1)
            cursorCol = min(savedCursor.col, cols - 1)
        case UInt8(ascii: "M"): // RI 反向换行
            if cursorRow == scrollTop {
                screen.remove(at: scrollBottom)
                screen.insert(Array(repeating: TerminalCell.blank, count: cols), at: scrollTop)
            } else if cursorRow > 0 { cursorRow -= 1 }
        case UInt8(ascii: "c"): // RIS 全复位
            screen = Array(repeating: Array(repeating: TerminalCell.blank, count: cols), count: rows)
            cursorRow = 0; cursorCol = 0
            fg = .foreground; bg = .background; bold = false; inverse = false
        default:
            break // OSC/字符集等忽略
        }
    }

    private func handleCSI(_ bytes: [UInt8]) {
        guard let final = bytes.last else { return }
        var paramBytes = Array(bytes.dropLast())
        var privateMode = false
        if paramBytes.first == UInt8(ascii: "?") {
            privateMode = true
            paramBytes.removeFirst()
        }
        let paramText = String(decoding: paramBytes, as: UTF8.self)
        // 参数钳到 0...10000：恶意/损坏输出给天文数字时，
        // 光标加法溢出、插删行循环天文次数都会崩或卡死
        let params = paramText.isEmpty ? [] : paramText
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { min(max(Int($0) ?? 0, 0), 10_000) }
        func p(_ index: Int, _ fallback: Int) -> Int {
            index < params.count && params[index] != 0 ? params[index] : fallback
        }
        pendingWrap = false
        switch Character(UnicodeScalar(final)) {
        case "A": cursorRow = max(0, cursorRow - p(0, 1))
        case "B": cursorRow = min(rows - 1, cursorRow + p(0, 1))
        case "C", "a": cursorCol = min(cols - 1, cursorCol + p(0, 1))
        case "D": cursorCol = max(0, cursorCol - p(0, 1))
        case "E": cursorRow = min(rows - 1, cursorRow + p(0, 1)); cursorCol = 0
        case "F": cursorRow = max(0, cursorRow - p(0, 1)); cursorCol = 0
        case "G", "`": cursorCol = min(cols - 1, max(0, p(0, 1) - 1))
        case "H", "f":
            cursorRow = min(rows - 1, max(0, p(0, 1) - 1))
            cursorCol = min(cols - 1, max(0, p(1, 1) - 1))
        case "d": cursorRow = min(rows - 1, max(0, p(0, 1) - 1))
        case "J":
            switch params.first ?? 0 {
            case 0:
                clearRange(row: cursorRow, from: cursorCol, to: cols - 1)
                for row in (cursorRow + 1)..<rows { clearRow(row) }
            case 1:
                for row in 0..<cursorRow { clearRow(row) }
                clearRange(row: cursorRow, from: 0, to: cursorCol)
            default:
                for row in 0..<rows { clearRow(row) }
                if (params.first ?? 0) == 3 { scrollback = [] }
            }
        case "K":
            switch params.first ?? 0 {
            case 0: clearRange(row: cursorRow, from: cursorCol, to: cols - 1)
            case 1: clearRange(row: cursorRow, from: 0, to: cursorCol)
            default: clearRow(cursorRow)
            }
        case "L":
            for _ in 0..<min(p(0, 1), rows) where cursorRow <= scrollBottom {
                screen.remove(at: scrollBottom)
                screen.insert(Array(repeating: TerminalCell.blank, count: cols), at: cursorRow)
            }
        case "M":
            for _ in 0..<min(p(0, 1), rows) where cursorRow <= scrollBottom {
                screen.remove(at: cursorRow)
                screen.insert(Array(repeating: TerminalCell.blank, count: cols), at: scrollBottom)
            }
        case "P":
            let count = p(0, 1)
            for col in cursorCol..<cols {
                screen[cursorRow][col] = col + count < cols
                    ? screen[cursorRow][col + count] : .blank
            }
        case "@":
            let count = p(0, 1)
            for col in stride(from: cols - 1, through: cursorCol, by: -1) {
                screen[cursorRow][col] = col - count >= cursorCol
                    ? screen[cursorRow][col - count] : .blank
            }
        case "S":
            for _ in 0..<min(p(0, 1), rows) {
                let removed = screen.remove(at: scrollTop)
                if scrollTop == 0 && savedScreen == nil {
                    scrollback.append(removed)
                    if scrollback.count > scrollbackLimit {
                        scrollback.removeFirst(scrollback.count - scrollbackLimit)
                    }
                }
                screen.insert(Array(repeating: TerminalCell.blank, count: cols), at: scrollBottom)
            }
        case "T":
            for _ in 0..<min(p(0, 1), rows) {
                screen.remove(at: scrollBottom)
                screen.insert(Array(repeating: TerminalCell.blank, count: cols), at: scrollTop)
            }
        case "X":
            clearRange(row: cursorRow, from: cursorCol,
                       to: min(cols - 1, cursorCol + p(0, 1) - 1))
        case "r":
            scrollTop = min(rows - 1, max(0, p(0, 1) - 1))
            scrollBottom = min(rows - 1, max(scrollTop, p(1, rows) - 1))
            cursorRow = 0; cursorCol = 0
        case "s":
            savedCursor = (cursorRow, cursorCol)
        case "u":
            cursorRow = min(savedCursor.row, rows - 1)
            cursorCol = min(savedCursor.col, cols - 1)
        case "m":
            applySGR(params.isEmpty ? [0] : params)
        case "h", "l":
            if privateMode {
                let entering = final == UInt8(ascii: "h")
                for mode in params where [47, 1047, 1049].contains(mode) {
                    if entering, savedScreen == nil {
                        savedScreen = screen
                        savedCursor = (cursorRow, cursorCol)
                        screen = Array(repeating: Array(repeating: TerminalCell.blank, count: cols), count: rows)
                        cursorRow = 0; cursorCol = 0
                    } else if !entering, let saved = savedScreen {
                        // 兜底：保存画面尺寸与当前不一致时先缩放再恢复，防下标越界
                        screen = Self.resized(saved, cols: cols, rows: rows)
                        savedScreen = nil
                        cursorRow = min(savedCursor.row, rows - 1)
                        cursorCol = min(savedCursor.col, cols - 1)
                    }
                }
            }
        default:
            break
        }
    }

    private func clearRow(_ row: Int) {
        screen[row] = Array(repeating: TerminalCell.blank, count: cols)
    }

    private func clearRange(row: Int, from: Int, to: Int) {
        guard from <= to else { return }
        for col in max(0, from)...min(cols - 1, to) {
            screen[row][col] = .blank
        }
    }

    private func applySGR(_ params: [Int]) {
        var index = 0
        while index < params.count {
            let code = params[index]
            switch code {
            case 0: fg = .foreground; bg = .background; bold = false; inverse = false
            case 1: bold = true
            case 7: inverse = true
            case 22: bold = false
            case 27: inverse = false
            case 30...37: fg = .palette[code - 30]
            case 39: fg = .foreground
            case 40...47: bg = .palette[code - 40]
            case 49: bg = .background
            case 90...97: fg = .palette[code - 90 + 8]
            case 100...107: bg = .palette[code - 100 + 8]
            case 38, 48:
                let isFg = code == 38
                if index + 2 < params.count, params[index + 1] == 5 {
                    let color = TerminalColor.xterm256(params[index + 2])
                    if isFg { fg = color } else { bg = color }
                    index += 2
                } else if index + 4 < params.count, params[index + 1] == 2 {
                    let color = TerminalColor(
                        r: UInt8(clamping: params[index + 2]),
                        g: UInt8(clamping: params[index + 3]),
                        b: UInt8(clamping: params[index + 4]))
                    if isFg { fg = color } else { bg = color }
                    index += 4
                }
            default:
                break
            }
            index += 1
        }
    }
}
