import SwiftUI
import UIKit

// MARK: - 可滑动选择复制的文本（UITextView）
//
// SwiftUI Text 的 textSelection 在真机上长按拖动选不中（卡片/玻璃背景
// 手势冲突），改用 UITextView：isSelectable=true、isEditable=false、
// 不自滚动，高度按内容自适应。长按出选择手柄，可拖动选部分文字复制。

struct AISelectableText: UIViewRepresentable {
    var attributed: NSAttributedString
    /// 0 = 不限行；折叠预览用 2
    var maxLines: Int = 0

    init(attributed: NSAttributedString, maxLines: Int = 0) {
        self.attributed = attributed
        self.maxLines = maxLines
    }

    init(text: String, font: UIFont, color: UIColor, maxLines: Int = 0) {
        // 身份缓存：每帧新建富文本会让 updateUIView 对长文
        // 做深比较，缓存命中返回同一对象直接跳过。
        self.attributed = AIInlineMarkdown.plainAttributed(
            text, font: font, color: color)
        self.maxLines = maxLines
    }

    /// Markdown 行内样式（粗体/斜体/行内代码蓝高亮/链接）转富文本
    init(markdownInline text: String, baseFont: UIFont, baseColor: UIColor, maxLines: Int = 0) {
        self.attributed = AIInlineMarkdown.nsAttributed(text, baseFont: baseFont, baseColor: baseColor)
        self.maxLines = maxLines
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.dataDetectorTypes = []
        textView.linkTextAttributes = [
            .foregroundColor: GlassTheme.accentUIColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        // 不抢外层滚动：拖动选择靠长按，普通滑动交给聊天 ScrollView
        textView.panGestureRecognizer.isEnabled = false
        textView.delegate = context.coordinator
        return textView
    }

    /// 缓存上次富文本与测量结果：滚动重绘时不做富文本深比较、不反复排版测量
    final class Coordinator: NSObject, UITextViewDelegate {
        var lastAttributed: NSAttributedString?
        var lastMaxLines: Int = -1
        var cachedWidth: CGFloat = -1
        var cachedSize: CGSize = .zero

        /// 选择菜单加「全选」：非编辑 UITextView 系统菜单通常只有复制，
        /// 长文只能拖手柄小段选。点了直接选中本视图全文（整条消息
        /// 的文本块已合并为单个视图，见 AIMarkdownView），再点复制。
        func textView(_ textView: UITextView,
                      editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            let total = (textView.text as NSString).length
            guard total > 0, range.length < total else {
                return UIMenu(children: suggestedActions)
            }
            let selectAll = UIAction(
                title: L10n.c("cards.selectAll"),
                image: UIImage(systemName: "textformat.abc.dottedunderline")) { _ in
                textView.becomeFirstResponder()
                textView.selectAll(nil)
            }
            let rest = suggestedActions.filter { element in
                if let action = element as? UIAction {
                    return !action.identifier.rawValue.lowercased().contains("selectall")
                }
                return true
            }
            return UIMenu(children: [selectAll] + rest)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateUIView(_ textView: UITextView, context: Context) {
        if textView.textContainer.maximumNumberOfLines != maxLines {
            textView.textContainer.maximumNumberOfLines = maxLines
            textView.textContainer.lineBreakMode = maxLines > 0 ? .byTruncatingTail : .byWordWrapping
            context.coordinator.cachedWidth = -1
        }
        // 同一对象（缓存命中）直接跳过；内容没变不重设，不打断选择
        if context.coordinator.lastAttributed !== attributed {
            if context.coordinator.lastAttributed != attributed {
                textView.attributedText = attributed
                context.coordinator.cachedWidth = -1
            }
            context.coordinator.lastAttributed = attributed
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.bounds.width
        guard width > 0, width.isFinite else { return nil }
        let coordinator = context.coordinator
        if coordinator.cachedWidth == width, coordinator.lastMaxLines == maxLines {
            return coordinator.cachedSize
        }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        // 短文本按实际宽度收缩（用户气泡不被撑满），长文本换行占满
        let result = CGSize(width: min(ceil(size.width), width), height: ceil(size.height))
        coordinator.cachedWidth = width
        coordinator.lastMaxLines = maxLines
        coordinator.cachedSize = result
        return result
    }
}

// MARK: - 行内 Markdown → NSAttributedString

extension AIInlineMarkdown {
    /// 行内富文本缓存：同一文本+字号+颜色只解析一次，返回同一对象供身份比较
    private static let nsCache = NSCache<NSString, NSAttributedString>()

    /// 纯文本富文本缓存：与行内共用同一缓存表（键带 plain
    /// 前缀区分），返回同一对象供身份比较跳过深比较。
    static func plainAttributed(_ text: String, font: UIFont,
                                color: UIColor) -> NSAttributedString {
        let key = "plain|\(font.fontName)|\(font.pointSize)|\(color)|\(text)" as NSString
        if let hit = nsCache.object(forKey: key) { return hit }
        let result = NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: color])
        nsCache.setObject(result, forKey: key)
        return result
    }

    static func nsAttributed(_ text: String, baseFont: UIFont, baseColor: UIColor) -> NSAttributedString {
        let key = "\(baseFont.fontName)|\(baseFont.pointSize)|\(baseColor)|\(text)" as NSString
        if let hit = nsCache.object(forKey: key) { return hit }
        let result = nsAttributedUncached(text, baseFont: baseFont, baseColor: baseColor)
        nsCache.setObject(result, forKey: key)
        return result
    }

    private static func nsAttributedUncached(_ text: String, baseFont: UIFont, baseColor: UIColor) -> NSAttributedString {
        guard let attr = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return NSAttributedString(string: text,
                                      attributes: [.font: baseFont, .foregroundColor: baseColor])
        }
        let result = NSMutableAttributedString()
        for run in attr.runs {
            let piece = String(attr[run.range].characters)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: baseColor,
            ]
            let intent = run.inlinePresentationIntent
            if let intent, intent.contains(.code) {
                attributes[.font] = UIFont.monospacedSystemFont(
                    ofSize: max(baseFont.pointSize - 1.5, 11), weight: .regular)
                attributes[.foregroundColor] = GlassTheme.codeBlueUIColor
                attributes[.backgroundColor] = GlassTheme.codeBlueBackgroundUIColor
            } else if let intent {
                var traits: UIFontDescriptor.SymbolicTraits = []
                if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
                if intent.contains(.emphasized) { traits.insert(.traitItalic) }
                if !traits.isEmpty,
                   let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits) {
                    attributes[.font] = UIFont(descriptor: descriptor, size: baseFont.pointSize)
                }
                if intent.contains(.strikethrough) {
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            if let link = run[AttributeScopes.FoundationAttributes.LinkAttribute.self] {
                attributes[.link] = link
            }
            result.append(NSAttributedString(string: piece, attributes: attributes))
        }
        return result
    }
}

// MARK: - 常用字体（与 SwiftUI 字号对齐，固定小字体）

enum AIFont {
    /// 全 App 固定小字体：UIKit 内容大小类别固定 .small，
    /// 与 SwiftUI 的 dynamicTypeSize(.small) 对齐（SwiftUI 环境
    /// 传不到 UIKit 的 preferredFont，不固定则聊天可选文本
    /// 会跟系统字号走、与全 App 不一致）。
    private static var traits: UITraitCollection {
        UITraitCollection(preferredContentSizeCategory: .small)
    }

    private static func preferred(_ style: UIFont.TextStyle) -> UIFont {
        .preferredFont(forTextStyle: style, compatibleWith: traits)
    }

    static func body() -> UIFont { preferred(.body) }
    static func headline() -> UIFont { preferred(.headline) }
    static func title3Bold() -> UIFont {
        .systemFont(ofSize: preferred(.title3).pointSize, weight: .bold)
    }
    static func subheadlineBold() -> UIFont {
        .systemFont(ofSize: preferred(.subheadline).pointSize, weight: .bold)
    }
    static func footnoteItalic() -> UIFont {
        let base = preferred(.footnote)
        if let descriptor = base.fontDescriptor.withSymbolicTraits(.traitItalic) {
            return UIFont(descriptor: descriptor, size: base.pointSize)
        }
        return base
    }
    static func monoCallout() -> UIFont {
        .monospacedSystemFont(ofSize: preferred(.callout).pointSize,
                              weight: .regular)
    }
    static func monoCaption() -> UIFont {
        .monospacedSystemFont(ofSize: preferred(.caption1).pointSize,
                              weight: .regular)
    }
}
