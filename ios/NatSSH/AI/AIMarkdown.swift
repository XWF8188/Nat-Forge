import SwiftUI
import WebKit
import UIKit

// MARK: - Markdown 块解析（纯逻辑，可单测）

enum AIMarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list(items: [String], ordered: Bool)
    case quote(String)
    case code(language: String, code: String)
    case table(headers: [String], rows: [[String]])
    case rule
}

enum AIMarkdownParser {
    /// 解析缓存：同一消息正文只解析一次，滚动/流式重绘不重解析
    private static let cache = NSCache<NSString, NSArray>()
    static func parse(_ text: String) -> [AIMarkdownBlock] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) as? [AIMarkdownBlock] { return hit }
        let blocks = parseUncached(text)
        cache.setObject(blocks as NSArray, forKey: key)
        return blocks
    }

    private static func parseUncached(_ text: String) -> [AIMarkdownBlock] {
        var blocks: [AIMarkdownBlock] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        var paragraph: [String] = []

        func flushParagraph() {
            let joined = paragraph.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            paragraph = []
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 代码围栏
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let language = String(trimmed.dropFirst(3))
                    .trimmingCharacters(in: .whitespaces).lowercased()
                var codeLines: [String] = []
                i += 1
                while i < lines.count,
                      !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                i += 1   // 跳过结束围栏（流式未闭合时 i 越界也安全）
                blocks.append(.code(language: language,
                                    code: codeLines.joined(separator: "\n")))
                continue
            }

            // 表格：当前行含 | 且下一行是分隔行 |---|---|
            if trimmed.contains("|"), i + 1 < lines.count,
               isTableSeparator(lines[i + 1]) {
                flushParagraph()
                let headers = tableCells(line)
                var rows: [[String]] = []
                i += 2
                while i < lines.count,
                      lines[i].contains("|"),
                      !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    rows.append(tableCells(lines[i]))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            // 分隔线
            if ["---", "***", "___"].contains(trimmed) {
                flushParagraph()
                blocks.append(.rule)
                i += 1
                continue
            }

            // 标题
            if let heading = headingLine(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            // 引用
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    quoteLines.append(String(t.dropFirst())
                        .trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }

            // 列表（连续同类行合并）
            if let item = listItem(trimmed) {
                flushParagraph()
                var items = [item.text]
                let ordered = item.ordered
                i += 1
                while i < lines.count,
                      let next = listItem(lines[i].trimmingCharacters(in: .whitespaces)),
                      next.ordered == ordered {
                    items.append(next.text)
                    i += 1
                }
                blocks.append(.list(items: items, ordered: ordered))
                continue
            }

            paragraph.append(line)
            i += 1
        }
        flushParagraph()
        return blocks
    }

    static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") || t.hasPrefix("-") else { return false }
        let cells = tableCells(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let c = cell.replacingOccurrences(of: ":", with: "")
            return !c.isEmpty && c.allSatisfy { $0 == "-" }
        }
    }

    static func tableCells(_ line: String) -> [String] {
        var cells = line.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if cells.first == "" { cells.removeFirst() }
        if cells.last == "" { cells.removeLast() }
        return cells
    }

    private static func headingLine(_ trimmed: String) -> (level: Int, text: String)? {
        var level = 0
        for ch in trimmed {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level),
              trimmed.dropFirst(level).hasPrefix(" ") else { return nil }
        return (level, String(trimmed.dropFirst(level + 1))
            .trimmingCharacters(in: .whitespaces))
    }

    private static func listItem(_ trimmed: String) -> (text: String, ordered: Bool)? {
        for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) {
            return (String(trimmed.dropFirst(2)), false)
        }
        // 有序：1. / 2) 等
        let digits = trimmed.prefix(while: { $0.isNumber })
        if !digits.isEmpty {
            let rest = trimmed.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return (String(rest.dropFirst(2)), true)
            }
        }
        return nil
    }
}

// MARK: - 行内样式（行内代码蓝色高亮底）

enum AIInlineMarkdown {
    // 只在主线程 UI 调用；存 AttributedString 本体避免转 NS 丢 SwiftUI 样式
    private static var attrCache: [String: AttributedString] = [:]
    static func attributed(_ text: String, baseFont: Font = .body) -> AttributedString {
        if let hit = attrCache[text] { return hit }
        let result = attributedUncached(text, baseFont: baseFont)
        if attrCache.count > 500 { attrCache.removeAll() }
        attrCache[text] = result
        return result
    }

    private static func attributedUncached(_ text: String, baseFont: Font = .body) -> AttributedString {
        var attr = (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in attr.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                attr[run.range].foregroundColor = GlassTheme.codeBlue
                attr[run.range].backgroundColor = GlassTheme.codeBlue.opacity(0.14)
                attr[run.range].font = .system(.callout, design: .monospaced)
            }
        }
        return attr
    }
}

// MARK: - 复制按钮

struct AICopyButton: View {
    var text: String
    var label: String? = nil
    var iconOnly: Bool = false
    @State private var copied = false
    /// 纯图标复制钮热区随 caption 缩放。
    private let iconButtonSize: CGFloat = 36

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                copied = false
            }
        } label: {
            if iconOnly {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption)
                    .frame(width: iconButtonSize, height: iconButtonSize)
                    .contentShape(Rectangle())
            } else {
                Label(copied ? L10n.c("md.copied") : (label ?? L10n.c("md.copy")),
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(copied ? GlassTheme.statusGreen : GlassTheme.accent)
        .accessibilityLabel(copied ? L10n.c("md.copied") : (label ?? L10n.c("md.copy")))
    }
}

// MARK: - Markdown 渲染（最终回复）
//
// 连续文本块（标题/段落/列表/引用）合并成单个 UITextView 富文本：
// 每块一个视图时选择被锁在单段内，只能小段复制（Wen 真机反馈）。
// 合并后可跨段落拖选，长按菜单「全选」选整段文本；代码块/表格
// 仍是独立卡片（自带复制/全屏），选择不跨卡片，整篇复制按钮保留。

enum AIMarkdownTextRun {
    private static let cache = NSCache<NSString, NSAttributedString>()

    static func attributed(text: String, segmentIndex: Int,
                           blocks: [AIMarkdownBlock]) -> NSAttributedString {
        // 缓存键用原文+分段序号，不 stringify 全部 blocks
        // ——长消息每次 body 求值拼整篇字符串是首帧/滚动
        // 的隐形成本；序号防同文多段撞键串内容
        let key = "\(AIFont.body().pointSize)|\(segmentIndex)|\(text)"
            as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let result = build(blocks)
        cache.setObject(result, forKey: key)
        return result
    }

    private static func build(_ blocks: [AIMarkdownBlock]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var first = true
        func appendParagraph(_ content: NSAttributedString,
                             spacingAfter: CGFloat,
                             spacingBefore: CGFloat = 0,
                             headIndent: CGFloat = 0) {
            if !first { result.append(NSAttributedString(string: "\n")) }
            first = false
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = spacingAfter
            style.paragraphSpacingBefore = spacingBefore
            style.headIndent = headIndent
            style.lineSpacing = 2
            let piece = NSMutableAttributedString(attributedString: content)
            piece.addAttribute(.paragraphStyle, value: style,
                               range: NSRange(location: 0, length: piece.length))
            result.append(piece)
        }
        for (blockIndex, block) in blocks.enumerated() {
            let isLastBlock = blockIndex == blocks.count - 1
            switch block {
            case .heading(let level, let text):
                appendParagraph(
                    AIInlineMarkdown.nsAttributed(
                        text,
                        baseFont: level <= 1 ? AIFont.title3Bold()
                            : (level == 2 ? AIFont.headline() : AIFont.subheadlineBold()),
                        baseColor: .label),
                    spacingAfter: isLastBlock ? 0 : 8, spacingBefore: first ? 0 : 6)
            case .paragraph(let text):
                appendParagraph(
                    AIInlineMarkdown.nsAttributed(text, baseFont: AIFont.body(),
                                                  baseColor: .label),
                    spacingAfter: isLastBlock ? 0 : 10)
            case .list(let items, let ordered):
                for (index, item) in items.enumerated() {
                    let line = NSMutableAttributedString(
                        string: ordered ? "\(index + 1).  " : "•  ",
                        attributes: [.font: UIFont.boldSystemFont(
                                        ofSize: AIFont.body().pointSize),
                                     .foregroundColor: GlassTheme.accentUIColor])
                    line.append(AIInlineMarkdown.nsAttributed(
                        item, baseFont: AIFont.body(), baseColor: .label))
                    appendParagraph(line,
                                    spacingAfter: index == items.count - 1 ? (isLastBlock ? 0 : 10) : 5,
                                    headIndent: 18)
                }
            case .quote(let text):
                let line = NSMutableAttributedString(
                    string: "▎ ",
                    attributes: [.font: AIFont.body(),
                                 .foregroundColor: GlassTheme.accentUIColor])
                line.append(AIInlineMarkdown.nsAttributed(
                    text, baseFont: AIFont.footnoteItalic(),
                    baseColor: UIColor(GlassTheme.readableSecondary)))
                appendParagraph(line, spacingAfter: isLastBlock ? 0 : 10, headIndent: 14)
            case .code, .table, .rule:
                break   // 非文本块不进合并视图，调用方已分段
            }
        }
        return result
    }
}

struct AIMarkdownView: View, Equatable {
    var text: String

    private enum Segment {
        case textRun([AIMarkdownBlock])
        case code(language: String, code: String)
        case table(headers: [String], rows: [[String]])
        case rule
    }

    private var segments: [Segment] {
        var result: [Segment] = []
        var run: [AIMarkdownBlock] = []
        func flush() {
            if !run.isEmpty { result.append(.textRun(run)); run = [] }
        }
        for block in AIMarkdownParser.parse(text) {
            switch block {
            case .heading, .paragraph, .list, .quote:
                run.append(block)
            case .code(let language, let code):
                flush(); result.append(.code(language: language, code: code))
            case .table(let headers, let rows):
                flush(); result.append(.table(headers: headers, rows: rows))
            case .rule:
                flush(); result.append(.rule)
            }
        }
        flush()
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                segmentView(segment, index: index)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func segmentView(_ segment: Segment, index: Int) -> some View {
        switch segment {
        case .textRun(let blocks):
            AISelectableText(attributed: AIMarkdownTextRun.attributed(
                text: text, segmentIndex: index, blocks: blocks))
                .frame(maxWidth: .infinity, alignment: .leading)
        case .code(let language, let code):
            AICodeBlockView(language: language, code: code)
        case .table(let headers, let rows):
            AITableView(headers: headers, rows: rows)
        case .rule:
            GlassDivider()
        }
    }
}

// MARK: - 表格

struct AITableView: View {
    var headers: [String]
    var rows: [[String]]

    private var columnCount: Int {
        max(headers.count, rows.map(\.count).max() ?? 0)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(0..<columnCount, id: \.self) { col in
                        cell(col < headers.count ? headers[col] : "", header: true)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    GridRow {
                        ForEach(0..<columnCount, id: \.self) { col in
                            cell(col < row.count ? row[col] : "",
                                 header: false, alternate: rowIndex % 2 == 1)
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(GlassTheme.accent.opacity(0.35), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private func cell(_ text: String, header: Bool, alternate: Bool = false) -> some View {
        Text(AIInlineMarkdown.attributed(text))
            .font(header ? .subheadline.bold() : .subheadline)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(header ? GlassTheme.accent.opacity(0.20)
                        : (alternate ? Color.primary.opacity(0.05) : Color.clear))
            .overlay(Rectangle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
    }
}

// MARK: - 代码块（深色等宽卡 + 复制；mermaid 全屏渲染）

struct AICodeBlockView: View {
    var language: String
    var code: String
    @State private var showMermaid = false

    private var isMermaid: Bool { language == "mermaid" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? L10n.c("md.code") : language)
                    .font(.caption.bold())
                    .lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                if isMermaid {
                    Button {
                        showMermaid = true
                    } label: {
                        Label(L10n.c("md.fullscreen"), systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption)
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .multilineTextAlignment(.trailing)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(GlassTheme.accent)
                }
                AICopyButton(text: code)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            AISelectableText(text: code, font: AIFont.monoCallout(),
                             color: UIColor.white.withAlphaComponent(0.92))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(red: 0.07, green: 0.07, blue: 0.12)))
        .sheet(isPresented: $showMermaid) {
            AIMermaidView(code: code)
        }
    }
}

// MARK: - Mermaid 全屏（WKWebView + CDN 渲染，离线回退源码）

struct AIMermaidView: View {
    @Environment(\.dismiss) private var dismiss
    var code: String
    @State private var showSource = false
    /// 源码区最大高随字体缩放（区内可滚）。
    private let sourceMaxHeight: CGFloat = 220

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AIMermaidWebView(code: code)
                if showSource {
                    ScrollView {
                        AISelectableText(text: code, font: AIFont.monoCallout(),
                                         color: .label)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .frame(maxHeight: sourceMaxHeight)
                }
                Text(L10n.c("md.mermaidNote"))
                    .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, GlassTheme.pagePadding)
                    .padding(.vertical, 8)
            }
            .navigationTitle(L10n.c("md.flowchart"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.c("md.done")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 14) {
                        AICopyButton(text: code, iconOnly: true)
                        Button(showSource ? L10n.c("md.hideSource") : L10n.c("md.source")) {
                            showSource.toggle()
                        }
                    }
                }
            }
        }
    }
}

struct AIMermaidWebView: UIViewRepresentable {
    var code: String

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        // 代码经 JSON 编码进 JS 字符串，避免引号/反斜杠破页面
        let json = (try? JSONSerialization.data(withJSONObject: [code]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        let msgsJSON = (try? JSONSerialization.data(
            withJSONObject: [L10n.c("md.rendering"), L10n.c("md.renderFailed")]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\",\"\"]"
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>body{margin:0;background:transparent;font-family:-apple-system}
        #diagram{display:flex;justify-content:center;padding:12px}
        #diagram svg{max-width:100%;height:auto}</style></head>
        <body><div id="diagram"></div>
        <script type="module">
        import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs';
        mermaid.initialize({startOnLoad:false, theme:'dark', securityLevel:'loose'});
        const code = \(json)[0];
        const msgs = \(msgsJSON);
        document.getElementById('diagram').textContent = msgs[0];
        try {
          const {svg} = await mermaid.render('graph', code);
          document.getElementById('diagram').innerHTML = svg;
        } catch (e) {
          document.getElementById('diagram').textContent = msgs[1] + e.message;
        }
        </script></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://cdn.jsdelivr.net"))
    }
}
