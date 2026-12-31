import SwiftUI
import UIKit

/// Liquid Glass 主题层（iOS 26+ 原生 API）。
/// 统一尺度：页面边距 14、卡片间距 12、卡片圆角 24、卡内边距 14。
/// 全 App 固定小字体，布局只随语言文案长度自适应：横排优先、
/// 放不下才上下排，不为长语言预留空缺。
/// 原则：玻璃不叠玻璃——卡片是玻璃，卡内的输入框/代码块只用半透明填充，不再套 glassEffect。
/// 显示模式：日间 / 夜间 / 跟随系统，存 AppStorage("appearance")。
enum AppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    var title: String { L10n.c("appearance.\(rawValue)") }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum GlassTheme {
    static let pagePadding: CGFloat = 14
    static let cardSpacing: CGFloat = 12
    static let cardRadius: CGFloat = 24
    static let cardPadding: CGFloat = 14
    /// 人体工程学色彩（WCAG 对比度审计后）：日间加深、夜间柔化降饱和，
    /// 卡面各强度下正文 ≥4.5:1；主文字不用纯黑/纯白防眩光。
    static func uiColor(light: String, dark: String, alpha: CGFloat = 1) -> UIColor {
        UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light))
                .withAlphaComponent(alpha)
        }
    }
    static func adaptive(light: String, dark: String) -> Color {
        Color(uiColor: uiColor(light: light, dark: dark))
    }
    static let accent = adaptive(light: "#0066D6", dark: "#409CFF")
    static let accentUIColor = uiColor(light: "#0066D6", dark: "#409CFF")
    /// 压在 accent 实色/0.85 底上的文字：日间白字、夜间深字，
    /// 对蓝底分别约 5.42:1 / 6.69:1。
    static let onAccent = adaptive(light: "#FFFFFF", dark: "#07111F")
    static let readablePrimary = adaptive(light: "#1C1E24", dark: "#E8EAEE")
    static let readableSecondary = adaptive(light: "#55565C", dark: "#C7CBD1")
    static let statusBlue = adaptive(light: "#0B63CE", dark: "#5EA8FF")
    static let statusCyan = adaptive(light: "#0B6E8C", dark: "#6FD3E7")
    static let statusPurple = adaptive(light: "#8E44AD", dark: "#C792EA")
    static let codeBlue = adaptive(light: "#2456C8", dark: "#7CA8FF")
    static let codeBlueUIColor = uiColor(light: "#2456C8", dark: "#7CA8FF")
    /// 行内代码底：codeBlue 文字压 0.14 同色底，日夜都 ≥4.5:1。
    static let codeBlueBackgroundUIColor = uiColor(light: "#2456C8", dark: "#7CA8FF", alpha: 0.14)
    static let statusPink = adaptive(light: "#C2185B", dark: "#FF7A9C")
    // 橙/红日间再加深一档：压同色 0.12–0.18 浅底（警告框/状态条）时仍 ≥4.5:1
    static let statusOrange = adaptive(light: "#8A4B00", dark: "#FFB25E")
    static let statusRed = adaptive(light: "#B71C1C", dark: "#FF7A70")
    static let statusGreen = adaptive(light: "#146C2E", dark: "#66D98A")
    /// 状态阈值黄线色：日间压深成琥珀黄保证数字可读（对卡面 #F7F9FB 为 5.62:1），
    /// 夜间亮黄对卡面 #0F1C2B 为 11.93:1；绿/红同口径日间 6.19/6.23、夜间 9.71/6.77。
    static let statusYellow = adaptive(light: "#8A5A00", dark: "#FFD166")
    /// 实色按钮底（日夜同色，保证文字对比不随玻璃材质漂移）：
    /// 一键部署深蓝底 + 白字 6.87:1；橙底/红底/绿底 + 白字 5.02/6.47/5.95:1。
    static let deployBlue = Color(hex: "#0057B8")
    static let solidOrange = Color(hex: "#B45309")
    static let solidRed = Color(hex: "#B91C1C")
    static let solidGreen = Color(hex: "#177245")
    /// 实色按钮禁用态：灰底 + 次级文字，日夜都 ≥5.3:1，不靠整体透明度变灰。
    static let solidButtonDisabledFill = adaptive(light: "#D8DCE2", dark: "#2A3542")
    static let solidButtonDisabledText = adaptive(light: "#55565C", dark: "#C7CBD1")
    /// 深色代码/命令框（日夜同为深底）上的光标色，固定浅青保证看得见。
    static let codeCyan = Color(hex: "#6FD3E7")
    /// 浮层栏面（标签长条/展开栏）：近实色填充不用 backdrop 模糊，
    /// 展开/缩回动画与滚动合成时不逐帧重采样背景，避免卡顿。
    static let barSurface = adaptive(light: "#F7F9FB", dark: "#16222E")
}

/// 全局固定背景：蓝/紫/粉光晕渐变，滚动时不跟滚，给玻璃提供折射内容。
/// 深色/浅色各一套（colorScheme 适配），浅色是淡彩光晕，深色是深蓝紫光晕。
struct GlassBackground: View {
    var body: some View {
        LiquidGlassBackdrop()
    }

}

/// 玻璃卡片：一个模块一个框，标题在框内顶部。
/// 传 collapseKey 时标题行带箭头、点按折叠/展开（带动画），
/// 展开状态存 UserDefaults，下次进页面保持上次的样子；
/// 首次（无记录）用 defaultExpanded。不传则与原来完全一致、不可折叠。
struct GlassCard<Content: View>: View {
    var title: String?
    var footer: String?
    var shadow: Bool = true
    var collapseKey: String?
    var content: Content

    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @State private var expanded: Bool
    private let defaultExpandedValue: Bool

    init(title: String? = nil, footer: String? = nil, shadow: Bool = true,
         collapseKey: String? = nil, defaultExpanded: Bool = true,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.shadow = shadow
        self.collapseKey = collapseKey
        self.defaultExpandedValue = defaultExpanded
        self.content = content()
        if let collapseKey,
           let saved = UserDefaults.standard.object(
               forKey: "settingsSectionExpanded.\(collapseKey)") as? Bool {
            _expanded = State(initialValue: saved)
        } else {
            _expanded = State(initialValue: defaultExpanded)
        }
    }

    private var isCollapsible: Bool { collapseKey != nil }
    private var showsContent: Bool { !isCollapsible || expanded }

    private func toggleCollapse() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
            expanded.toggle()
        }
        if let collapseKey {
            UserDefaults.standard.set(
                expanded, forKey: "settingsSectionExpanded.\(collapseKey)")
        }
    }

    private func collapseLabel(_ title: String) -> String {
        let key = expanded ? "settings.collapseSection" : "settings.expandSection"
        return title + "，" + L10n.t(key, language)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                if isCollapsible {
                    Button {
                        toggleCollapse()
                    } label: {
                        HStack(spacing: 8) {
                            Text(title)
                                .font(.headline)
                                .lineLimit(3)
                                .minimumScaleFactor(0.85)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.down")
                                .font(.footnote.bold())
                                .foregroundStyle(GlassTheme.readableSecondary)
                                .rotationEffect(.degrees(expanded ? 0 : -90))
                        }
                        // 折叠整卡有覆盖层可点，标题行 32 高足够，不撑空缺
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(collapseLabel(title))
                } else {
                    Text(title)
                        .font(.headline)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if showsContent {
                content
                if let footer {
                    Text(footer)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, GlassTheme.cardPadding)
        .padding(.vertical, showsContent ? GlassTheme.cardPadding : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedGlassCard(cornerRadius: GlassTheme.cardRadius, shadow: shadow)
        // 折叠时整卡可点（含内边距与玻璃面）：覆盖层在最上，
        // 折叠状态无内部控件，不会挡任何操作；展开时不挂此层
        .overlay {
            if isCollapsible && !expanded {
                Color.clear
                    .contentShape(RoundedRectangle(
                        cornerRadius: GlassTheme.cardRadius, style: .continuous))
                    .onTapGesture { toggleCollapse() }
                    .accessibilityHidden(true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshBackupRestored)) { _ in
            // 备份恢复热生效：已挂载卡片按恢复后的 defaults 重读折叠状态，
            // 键不存在回落到本卡默认值，不等重进页面
            guard let collapseKey else { return }
            let saved = UserDefaults.standard.object(
                forKey: "settingsSectionExpanded.\(collapseKey)") as? Bool
            expanded = saved ?? defaultExpandedValue
        }
    }
}

/// 卡内输入框底：半透明填充 + 细边框（不是玻璃，避免玻璃叠玻璃）。
struct GlassFieldModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10), lineWidth: 1)
            )
    }
}

extension View {
    func glassField() -> some View {
        modifier(GlassFieldModifier())
    }

    /// 页面骨架：固定光晕背景 + 内容滚动，导航栏透明让玻璃工具栏自己呈现。
    func glassPage() -> some View {
        ZStack {
            // 不透明底防三页常驻透影；渐变背景延伸到屏幕顶（状态栏+
            // 标题区不断层），只裁内容防横向溢出重影，背景不裁剪
            GlassTheme.adaptive(light: "#E4EEF5", dark: "#06101A")
                .ignoresSafeArea()
            GlassBackground()
                .ignoresSafeArea()
            self
                .clipped()
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .foregroundStyle(GlassTheme.readablePrimary)
    }
}

/// 卡内行分隔线，与玻璃协调的淡线。
struct GlassDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

/// 实色胶囊按钮：自定义背景保证底色/字色真生效（玻璃 prominent 的
/// tint 会被材质冲淡、夜间浅色底白字不达标）。禁用态换灰底灰字，
/// 不用整体 opacity 把文字一起冲淡。标签自己负责 frame(maxWidth:)。
struct SolidCapsuleButtonStyle: ButtonStyle {
    var fill: Color
    var foreground: Color

    func makeBody(configuration: Configuration) -> some View {
        SolidCapsuleButtonBody(configuration: configuration,
                               fill: fill, foreground: foreground)
    }

    private struct SolidCapsuleButtonBody: View {
        let configuration: Configuration
        let fill: Color
        let foreground: Color
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                // 3 行兜底：长语言先换行长高，不截断关键文字
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(minHeight: 24)
                .foregroundStyle(isEnabled ? foreground : GlassTheme.solidButtonDisabledText)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule(style: .continuous)
                        .fill(isEnabled ? fill : GlassTheme.solidButtonDisabledFill)
                )
                .contentShape(Capsule(style: .continuous))
                .opacity(configuration.isPressed ? 0.82 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

/// 自适应开关行：标签强制换行不截断（8 语长文案时
/// 开关不挤压文字，与部署页 deployToggle 同口径）。空标签的纯开关
/// （列表行右侧）仍用系统 Toggle，不走这里。
struct AdaptiveToggle<Label: View>: View {
    @Binding var isOn: Bool
    var label: Label

    init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        _isOn = isOn
        self.label = label()
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            label
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension AdaptiveToggle where Label == Text {
    init(_ title: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Text(title) }
    }
}

/// 双按钮组：固定小字体下只按语言文案实际宽度自适应。
/// 短文案并排等宽填满一行、不留空缺；长文案（德/法/西等）
/// 并排会挤压时才上下排全宽。两个按钮标签须自带
/// frame(maxWidth: .infinity) 以便两种排法都填满。
struct AdaptiveButtonPair<First: View, Second: View>: View {
    var spacing: CGFloat = 10
    var first: First
    var second: Second

    init(spacing: CGFloat = 10,
         @ViewBuilder first: () -> First,
         @ViewBuilder second: () -> Second) {
        self.spacing = spacing
        self.first = first()
        self.second = second()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) {
                first
                second
            }
            VStack(spacing: spacing) {
                first
                second
            }
        }
    }
}
