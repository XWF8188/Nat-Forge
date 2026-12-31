import SwiftUI
import UIKit

/// 真 PTY 交互终端（v1.1.1，参照 Termius）：全屏深色、登录 banner 与
/// root@host:~# 提示符由服务器 shell 自己输出，键盘输入字节直达 PTY，
/// Ctrl+C 真 SIGINT、vim/top 可用、窗口尺寸同步服务器。
/// 长按选择复制（UITextView 原生选择+全选菜单）。
/// 名实边界：真实 shell 不做危险命令拦截（与 Termius 一致，敲什么执行什么）；
/// ANSI 解析见 TerminalEmulator（宽字符按 1 列、鼠标上报不支持）。
@MainActor
final class PTYTerminalSession: ObservableObject {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case ended(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var version = 0
    let emulator = TerminalEmulator(cols: 80, rows: 24)

    private var connection: SSHService.TerminalConnection?
    /// 连接代次：每次 connect/disconnect 递增，旧连接的迟到回调
    /// （onData/onNotice/onEnd）凭代次不符直接丢弃，不串到新连接。
    private var generation = 0
    private var pendingPublish = false

    deinit {
        // 视图已消失但会话被释放时兜底断开 PTY，不留悬空 SSH 连接
        connection?.close()
    }
    private(set) var serverID: UUID?

    func connect(server: ServerProfile, cols: Int, rows: Int) {
        disconnect(silent: true)
        generation += 1
        let currentGeneration = generation
        serverID = server.id
        emulator.resize(cols: cols, rows: rows)
        state = .connecting
        feedNotice(L10n.cf("term.connecting", server.displayName))
        connection = SSHService.openTerminal(
            server: server, cols: cols, rows: rows,
            onData: { [weak self] data in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == currentGeneration else { return }
                    emulator.feed(data)
                    schedulePublish()
                }
            },
            onNotice: { [weak self] notice in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == currentGeneration else { return }
                    if notice == L10n.c("svc.connected") {
                        state = .connected
                    } else {
                        feedNotice(notice)
                    }
                }
            },
            onEnd: { [weak self] message in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == currentGeneration else { return }
                    state = .ended(message ?? L10n.c("term.ended"))
                    feedNotice(message ?? L10n.c("term.endedReconnect"))
                }
            })
    }

    func send(_ data: Data) {
        guard state == .connected else { return }
        connection?.send(data)
    }

    func send(text: String) {
        send(Data(text.utf8))
    }

    func resize(cols: Int, rows: Int) {
        emulator.resize(cols: cols, rows: rows)
        connection?.resize(cols: cols, rows: rows)
        schedulePublish()
    }

    func disconnect(silent: Bool = false) {
        generation += 1
        connection?.close()
        connection = nil
        if !silent { state = .idle }
    }

    private func feedNotice(_ text: String) {
        emulator.feed(Data("\r\n[\(text)]\r\n".utf8))
        schedulePublish()
    }

    private func schedulePublish() {
        guard !pendingPublish else { return }
        pendingPublish = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            self?.pendingPublish = false
            self?.version += 1
        }
    }
}

/// 可选择复制、键盘直达 PTY 的终端文本视图。
struct TerminalTextView: UIViewRepresentable {
    let session: PTYTerminalSession
    @Binding var ctrlArmed: Bool
    /// 终端字号固定小档（见 TerminalView.terminalFontSize）；
    /// 列/行数按字宽重算并同步 PTY，不横向溢出。
    var fontSize: CGFloat = 11.5
    var onSizeChange: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session, ctrlArmed: $ctrlArmed, onSizeChange: onSizeChange)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.isEditable = true
        textView.isSelectable = true
        textView.delegate = context.coordinator
        textView.backgroundColor = UIColor(
            red: 0x0B / 255, green: 0x0E / 255, blue: 0x14 / 255, alpha: 1)
        textView.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.textColor = .white
        // 深色终端上选区高亮与手柄用亮紫，系统默认色太暗看不清阴影
        textView.tintColor = UIColor(red: 0x9D / 255, green: 0x8C / 255, blue: 1, alpha: 1)
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.keyboardType = .asciiCapable
        textView.keyboardAppearance = .dark
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        textView.alwaysBounceVertical = true
        context.coordinator.textView = textView
        DispatchQueue.main.async { textView.becomeFirstResponder() }
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.onSizeChange = onSizeChange
        // 字号档位在终端打开期间被改时即时跟随（富文本在下方重建）
        if textView.font?.pointSize != fontSize {
            textView.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        }
        let size = textView.bounds.size
        if size.width > 0, size.height > 0 {
            let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            let charWidth = ("M" as NSString).size(withAttributes: [.font: font]).width
            let lineHeight = font.lineHeight * 1.15
            let cols = max(20, Int((size.width - 16) / charWidth))
            let rows = max(6, Int((size.height - 16) / lineHeight))
            if cols != context.coordinator.lastCols || rows != context.coordinator.lastRows {
                context.coordinator.lastCols = cols
                context.coordinator.lastRows = rows
                DispatchQueue.main.async { onSizeChange(cols, rows) }
            }
        }
        let attributed = TerminalRenderer.attributedString(for: session.emulator, fontSize: fontSize)
        guard attributed != textView.attributedText else { return }
        let selection = textView.selectedRange
        let hadSelection = selection.length > 0
        textView.attributedText = attributed
        if hadSelection {
            let location = min(selection.location, max(0, attributed.length - selection.length))
            textView.selectedRange = NSRange(location: location, length: selection.length)
        } else {
            let bottom = NSRange(location: max(0, attributed.length - 1), length: 0)
            textView.scrollRangeToVisible(bottom)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let session: PTYTerminalSession
        var ctrlArmed: Binding<Bool>
        var onSizeChange: (Int, Int) -> Void
        weak var textView: UITextView?
        var lastCols = 0
        var lastRows = 0

        init(session: PTYTerminalSession, ctrlArmed: Binding<Bool>,
             onSizeChange: @escaping (Int, Int) -> Void) {
            self.session = session
            self.ctrlArmed = ctrlArmed
            self.onSizeChange = onSizeChange
        }

        func textView(_ textView: UITextView,
                      shouldChangeTextIn range: NSRange,
                      replacementText text: String) -> Bool {
            if text.isEmpty {
                // 退格
                session.send(Data([0x7F]))
                return false
            }
            if ctrlArmed.wrappedValue, text.count == 1,
               let scalar = text.unicodeScalars.first {
                let value = scalar.value
                if (97...122).contains(value) {
                    session.send(Data([UInt8(value - 96)]))
                } else if (65...90).contains(value) {
                    session.send(Data([UInt8(value - 64)]))
                } else {
                    session.send(text: text)
                }
                ctrlArmed.wrappedValue = false
                return false
            }
            // 回车发 CR（PTY 行规程转 NL），其余原样
            session.send(text: text.replacingOccurrences(of: "\n", with: "\r"))
            return false
        }
    }
}

enum TerminalRenderer {
    static func attributedString(for emulator: TerminalEmulator,
                                 fontSize: CGFloat = 11.5) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let lines = emulator.displayLines
        let cursorLine = emulator.cursorDisplayLine
        for (index, line) in lines.enumerated() {
            var cells = line
            while cells.last?.char == " ", cells.last?.bg == .background,
                  cells.count > 1 {
                cells.removeLast()
            }
            if index == cursorLine {
                while cells.count <= emulator.cursorColumn {
                    cells.append(.blank)
                }
                var cursor = cells[emulator.cursorColumn]
                if cursor.char == " " { cursor.char = "█" }
                cursor.fg = TerminalColor(r: 0x8B, g: 0xFF, b: 0xB0)
                cells[emulator.cursorColumn] = cursor
            }
            for cell in cells {
                let font = UIFont.monospacedSystemFont(
                    ofSize: fontSize, weight: cell.bold ? .bold : .regular)
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: uiColor(cell.fg),
                ]
                // 默认背景不写 backgroundColor 属性：不透明背景会盖住
                // UITextView 选区高亮，导致选择只有手柄没有阴影。
                // 只有 ANSI 显式背景色（如 vim/top 高亮行）才写。
                if cell.bg != .background {
                    attributes[.backgroundColor] = uiColor(cell.bg)
                }
                result.append(NSAttributedString(
                    string: String(cell.char), attributes: attributes))
            }
            if index < lines.count - 1 {
                result.append(NSAttributedString(string: "\n"))
            }
        }
        return result
    }

    private static func uiColor(_ color: TerminalColor) -> UIColor {
        UIColor(red: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255,
                blue: CGFloat(color.b) / 255, alpha: 1)
    }
}

struct TerminalView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    /// 终端等宽字号固定原小档 11.5pt（与全 App 固定小字体一致）；
    /// 列/行数按字宽重算，不挤压不溢出。
    private var terminalFontSize: CGFloat { 11.5 }
    /// 顶栏服务器名胶囊上限随字体缩放（名称中间/尾部截断让位，
    /// 断开按钮不被挤出屏）；快捷键最小高随 caption 缩放。
    private let serverNameMaxWidth: CGFloat = 150
    private let shortcutKeyMinHeight: CGFloat = 32
    @StateObject private var store = ServerStore()
    @StateObject private var session = PTYTerminalSession()
    @State private var selectedID: UUID?
    @State private var ctrlArmed = false
    @StateObject private var snippets = CommandSnippetStore()
    @State private var showingSnippets = false
    @State private var cols = 80
    @State private var rows = 24
    @State private var didInsertInitialCommand = false

    @Environment(\.natsshTabBarBottomReserve) private var tabBarBottomReserve

    var fixedServer: ServerProfile?
    /// 进入终端后只填入、不自动回车的一次性命令（证书申请入口）。
    var initialCommand: String?

    private var server: ServerProfile? {
        if let fixedServer { return fixedServer }
        return store.servers.first { $0.id == selectedID } ?? store.servers.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if server == nil {
                Spacer()
                Text(L10n.t("term.noServer", language))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, GlassTheme.pagePadding)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                TerminalTextView(session: session, ctrlArmed: $ctrlArmed,
                                 fontSize: terminalFontSize) { newCols, newRows in
                    cols = newCols; rows = newRows
                    if session.state == .connected || session.state == .connecting {
                        session.resize(cols: newCols, rows: newRows)
                    }
                }
                shortcutBar
            }
        }
        // 给自定义标签栏浮层留位，快捷栏不被遮挡；栏缩长条/键盘弹出时回收
        .padding(.bottom, tabBarBottomReserve)
        .animation(.spring(response: 0.32, dampingFraction: 0.9),
                   value: tabBarBottomReserve)
        .background(Color(red: 0x0B / 255, green: 0x0E / 255, blue: 0x14 / 255))
        .navigationTitle(L10n.t("term.title", language))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if let server { session.connect(server: server, cols: cols, rows: rows) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(L10n.t("term.reconnect", language))
            }
        }
        .onAppear {
            NotificationCenter.default.post(name: .natsshTerminalAppeared, object: nil)
        }
        .onDisappear {
            NotificationCenter.default.post(name: .natsshTerminalDisappeared, object: nil)
        }
        .sheet(isPresented: $showingSnippets) {
            CommandSnippetListView(
                store: snippets,
                isConnected: session.state == .connected) { snippet, execute in
                session.send(CommandSnippetStore.payload(
                    command: snippet.command, execute: execute))
            }
        }
        .onAppear {
            if session.state == .idle, let server {
                session.connect(server: server, cols: cols, rows: rows)
            }
        }
        .onDisappear {
            // 离开终端页即断开 PTY，不留后台 shell；回来 onAppear 重连
            session.disconnect()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshBackupRestored)) { _ in
            // 备份恢复热刷新：本页自有 store 与命令片段重读 defaults
            store.reloadFromDefaults()
            snippets.reloadFromDefaults()
        }
        .onChange(of: selectedID) { _, _ in
            if let server { session.connect(server: server, cols: cols, rows: rows) }
        }
        .onChange(of: session.state) { _, newState in
            guard newState == .connected, !didInsertInitialCommand,
                  let initialCommand, !initialCommand.isEmpty else { return }
            didInsertInitialCommand = true
            session.send(text: initialCommand)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if fixedServer == nil, !store.servers.isEmpty {
                Menu {
                    ForEach(store.servers) { item in
                        Button(item.displayName) { selectedID = item.id }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(session.state == .connected ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(server?.displayName ?? L10n.t("term.selectServer", language))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: serverNameMaxWidth)
                            .foregroundStyle(.white)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.white.opacity(0.12), in: Capsule())
                }
            } else if let server {
                HStack(spacing: 6) {
                    Circle()
                        .fill(session.state == .connected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(server.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: serverNameMaxWidth)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.white.opacity(0.12), in: Capsule())
            }
            Spacer(minLength: 4)
            Button { showingSnippets = true } label: {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            .accessibilityLabel(L10n.t("term.snippets", language))
            if session.state == .connected {
                Button(L10n.t("term.disconnect", language)) { session.disconnect() }
                    .font(.caption)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(minHeight: 44)
                    .layoutPriority(1)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var shortcutBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key("Esc") { session.send(Data([0x1B])) }
                key(L10n.t("term.paste", language)) {
                    if let text = UIPasteboard.general.string {
                        session.send(text: text)
                    }
                }
                key("Ctrl", highlighted: ctrlArmed) { ctrlArmed.toggle() }
                key("Ctrl C") { session.send(Data([0x03])) }
                key("Tab") { session.send(Data([0x09])) }
                key("Shift Tab") { session.send(text: "\u{1B}[Z") }
                key("/") { session.send(text: "/") }
                key("-") { session.send(text: "-") }
                key("|") { session.send(text: "|") }
                key("~") { session.send(text: "~") }
                key("←") { session.send(text: "\u{1B}[D") }
                key("↑") { session.send(text: "\u{1B}[A") }
                key("↓") { session.send(text: "\u{1B}[B") }
                key("→") { session.send(text: "\u{1B}[C") }
                key(L10n.t("term.clear", language)) { session.send(Data([0x0C])) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        // 横向滚动不吃根视图给纵向列表的底部留白
        .contentMargins(.bottom, 0, for: .scrollContent)
        .background(Color.white.opacity(0.06))
    }

    private func key(_ title: String, highlighted: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.monospaced())
            .lineLimit(1).minimumScaleFactor(0.85)
            .foregroundStyle(highlighted ? Color.black : Color.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(minHeight: shortcutKeyMinHeight)
            .background(highlighted ? Color.green : Color.white.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 7))
            .buttonStyle(.plain)
    }
}
