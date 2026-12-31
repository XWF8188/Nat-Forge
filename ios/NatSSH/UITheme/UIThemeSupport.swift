import SwiftUI
import UIKit

// 本目录主题系统移植自 pxx917144686/APP（Unlicense 许可证，允许复制/修改/商用）。
// 出处：https://github.com/pxx917144686/APP
// 适配说明：切断对方业务/语言/图标资源依赖，本文件补齐其工程内的基础扩展。

extension Color {
    init(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        var rgb: UInt64 = 0
        Scanner(string: value).scanHexInt64(&rgb)
        let r, g, b, a: Double
        switch value.count {
        case 8:
            r = Double((rgb >> 24) & 0xFF) / 255
            g = Double((rgb >> 16) & 0xFF) / 255
            b = Double((rgb >> 8) & 0xFF) / 255
            a = Double(rgb & 0xFF) / 255
        default:
            r = Double((rgb >> 16) & 0xFF) / 255
            g = Double((rgb >> 8) & 0xFF) / 255
            b = Double(rgb & 0xFF) / 255
            a = 1
        }
        self.init(red: r, green: g, blue: b, opacity: a)
    }
}

extension String {
    /// 对方工程的本地化扩展：映射到 L10n 词条，跟随界面语言。
    var localized: String {
        switch self {
        case "a11y_on": return L10n.c("common.on")
        case "a11y_off": return L10n.c("common.off")
        case "searching": return L10n.c("common.searching")
        case "search_return_to_complete": return L10n.c("common.searchReturn")
        case "light_mode": return L10n.c("appearance.light")
        case "dark_mode": return L10n.c("appearance.dark")
        case "search": return L10n.c("common.search")
        default: return self
        }
    }
}

// MARK: - 补齐移植组件引用的基础类型（最小等价实现）


extension Color {
    /// 输出 "#RRGGBB"（大写），与对方工程的持久化格式一致。
    func toHex() -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let clamp = { (v: CGFloat) in Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", clamp(r), clamp(g), clamp(b))
    }
}

enum AppMotion {
    enum Mass {
        case small, medium, large
        var release: Animation {
            switch self {
            case .small: return .spring(response: 0.24, dampingFraction: 0.62)
            case .medium: return .spring(response: 0.32, dampingFraction: 0.68)
            case .large: return .spring(response: 0.44, dampingFraction: 0.78)
            }
        }
        var press: Animation {
            switch self {
            case .small: return .easeOut(duration: 0.07)
            case .medium: return .easeOut(duration: 0.09)
            case .large: return .easeOut(duration: 0.11)
            }
        }
    }
    static func emphasize(duration: Double = 0.45) -> Animation {
        .timingCurve(0.32, 0.72, 0, 1, duration: duration)
    }
    static let quick = Animation.easeInOut(duration: 0.15)
    static let standard = Animation.spring(response: 0.24, dampingFraction: 0.78)
    static let gentle = Animation.spring(response: 0.28, dampingFraction: 0.86)
    static let pill = Animation.spring(response: 0.42, dampingFraction: 0.86)
    static let internalShift = Animation.easeInOut(duration: 0.3)
}

extension Font {
    /// 对方工程的统一字体入口；我们用系统字体等价。
    static func app(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

extension Color {
    /// WCAG 相对亮度 0...1。
    var relativeLuminance: Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ v: CGFloat) -> Double {
            let d = Double(min(max(v, 0), 1))
            return d <= 0.03928 ? d / 12.92 : pow((d + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }
    /// 亮色背景判定（相对亮度 > 0.5）。
    var isLight: Bool { relativeLuminance > 0.5 }
}

/// 对方工程的音效入口占位：空实现，不发声。
enum SoundEffects {
    enum Effect {
        case rise, fall, pop, dismiss, tap
    }
    static func play(_ effect: Effect) {}
}

enum Haptics {
    @MainActor static func soft() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }
}

/// 滚动速度跟踪：offset 变化率超阈值判定快速滚动，停稳后复位。
@MainActor
final class ScrollVelocityTracker: ObservableObject {
    @Published private(set) var isFast = false
    private var lastOffset: CGFloat?
    private var lastTime: TimeInterval = 0
    private var resetTask: Task<Void, Never>?

    func update(offset: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastOffset = offset; lastTime = now }
        guard let last = lastOffset, now > lastTime else { return }
        let velocity = abs(offset - last) / CGFloat(now - lastTime)
        if velocity > 1200 { isFast = true }
        resetTask?.cancel()
        resetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            self?.isFast = false
        }
    }
}

struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

enum AppPrewarmer {
    @MainActor static func scheduleVisualCachePrewarm() {}
}

enum AppFontFamily: String, CaseIterable {
    case yahei
    case system
}

enum AppFontResolver {
    @MainActor static var activeFamily: AppFontFamily = .yahei
    @MainActor static var activeCustomFamily: String?
    @MainActor static func applyUIKitFonts() {}
}
