import SwiftUI
import UIKit

extension Notification.Name {
    /// AI 聊天消息列表手势滚动开始（RootTabView 收到即缩回展开的标签栏）
    static let natsshChatScrollBegan = Notification.Name("natssh.chatScrollBegan")
    /// 部署页「问 AI」推入聊天页出现/消失（仍在服务器标签内，
    /// 出现即缩长条免盖输入栏，消失恢复完整栏）
    static let natsshAIChatAppeared = Notification.Name("natssh.aiChatAppeared")
    static let natsshAIChatDisappeared = Notification.Name("natssh.aiChatDisappeared")
    /// 终端页出现/消失：终端内取消标签栏，返回恢复
    static let natsshTerminalAppeared = Notification.Name("natssh.terminalAppeared")
    static let natsshTerminalDisappeared = Notification.Name("natssh.terminalDisappeared")
}


/// 非当前态直接 hidden：两栏常驻叠放时杜绝双栏同时可见的重影。
private struct HiddenWhenModifier: ViewModifier {
    var hidden: Bool
    func body(content: Content) -> some View {
        if hidden { content.hidden() } else { content }
    }
}

/// 服务器/部署/设置页标签栏滚动判定（纯逻辑，可单测）：
/// 上滑、下滑任一方向滚动累计超过阈值都缩成长条；停止滑动恢复完整栏
/// （传感器在滚动停稳/静止超时后展开，也可点按长条展开）。
/// anchorMin/anchorMax 记录展开后滚动到过的
/// 最低/最高位置，任一方向（含中途反向）的总行程达阈值即缩，防抖；
/// 非手势滚动（程序/布局变化）只同步 anchor，不翻转。
enum TabBarScrollLogic {
    static let collapseThreshold: Double = 28

    struct Decision: Equatable {
        var expanded: Bool
        var anchorMin: Double
        var anchorMax: Double
    }

    static func decide(expanded: Bool, anchorMin: Double?, anchorMax: Double?,
                       offset: Double, scrollable: Bool,
                       userScrolling: Bool) -> Decision {
        guard userScrolling, scrollable, expanded else {
            // 已缩起且仍在滚动时保持长条，停稳由传感器恢复；
            // 非手势/短内容不翻转。anchor 同步到当前位置。
            return Decision(expanded: expanded, anchorMin: offset, anchorMax: offset)
        }
        let low = min(anchorMin ?? offset, offset)
        let high = max(anchorMax ?? offset, offset)
        if high - low >= collapseThreshold {
            return Decision(expanded: false, anchorMin: offset, anchorMax: offset)
        }
        return Decision(expanded: true, anchorMin: low, anchorMax: high)
    }
}

/// 滚动传感器：引用类型，逐帧采样只改自身字段不触发视图重绘；
/// 仅状态翻转时回调根视图（一次动画）。服务器/部署/设置页共用一个，
/// 切标签时根视图 reset 同步展开状态。AI 页不挂传感器，逻辑不变。
final class TabBarScrollSensor {
    private(set) var expanded = true
    var onFlip: ((Bool) -> Void)?
    /// 手指按住但位置静止时，静止多久判定停止滑动并恢复完整栏
    var restoreDelay: TimeInterval = 0.35
    private var anchorMin: Double?
    private var anchorMax: Double?
    private var userScrolling = false
    private var restoreWork: DispatchWorkItem?

    func reset(expanded: Bool) {
        restoreWork?.cancel()
        restoreWork = nil
        self.expanded = expanded
        anchorMin = nil
        anchorMax = nil
        userScrolling = false
    }

    func phaseChanged(userScrolling: Bool, stopped: Bool = false) {
        self.userScrolling = userScrolling
        if stopped {
            // 滚动停稳（惯性结束）立即呈现完整栏
            restoreWork?.cancel()
            restoreWork = nil
            restoreIfCollapsed()
        }
    }

    func sample(offset: Double, distanceFromBottom: Double, scrollable: Bool) {
        let decision = TabBarScrollLogic.decide(
            expanded: expanded, anchorMin: anchorMin, anchorMax: anchorMax,
            offset: offset, scrollable: scrollable,
            userScrolling: userScrolling)
        anchorMin = decision.anchorMin
        anchorMax = decision.anchorMax
        if decision.expanded != expanded {
            expanded = decision.expanded
            onFlip?(expanded)
        }
        if userScrolling, scrollable, !expanded {
            scheduleRestore()
        }
    }

    private func scheduleRestore() {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.restoreWork = nil
            self?.restoreIfCollapsed()
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay,
                                      execute: work)
    }

    private func restoreIfCollapsed() {
        guard !expanded else { return }
        expanded = true
        anchorMin = nil
        anchorMax = nil
        onFlip?(true)
    }
}

private struct TabBarScrollSample: Equatable {
    var offset: Double
    var distanceFromBottom: Double
    var scrollable: Bool
}

extension View {
    /// 给 ScrollView 挂标签栏滚动感知（服务器/部署/设置页用）
    func tabBarScrollSensor(_ sensor: TabBarScrollSensor) -> some View {
        onScrollGeometryChange(for: TabBarScrollSample.self) { geo in
            TabBarScrollSample(
                offset: Double(geo.contentOffset.y),
                distanceFromBottom: Double(geo.contentSize.height
                    - geo.contentOffset.y - geo.containerSize.height),
                scrollable: geo.contentSize.height > geo.containerSize.height + 40)
        } action: { _, sample in
            sensor.sample(offset: sample.offset,
                          distanceFromBottom: sample.distanceFromBottom,
                          scrollable: sample.scrollable)
        }
        .onScrollPhaseChange { _, phase in
            sensor.phaseChanged(userScrolling: phase == .interacting
                                || phase == .decelerating,
                                stopped: phase == .idle)
        }
    }
}

/// 标签栏底部预留高度（终端页据此给快捷栏留位，避免被浮层遮挡）：
/// 完整栏 76 / 长条 30 / 键盘弹出（非 AI 页栏隐藏）0。
private struct TabBarBottomReserveKey: EnvironmentKey {
    static let defaultValue: CGFloat = 76
}

extension EnvironmentValues {
    var natsshTabBarBottomReserve: CGFloat {
        get { self[TabBarBottomReserveKey.self] }
        set { self[TabBarBottomReserveKey.self] = newValue }
    }
}

/// ui-rework 分支：底部三标签（服务器 / AI 聊天 / 设置），主题来自移植的 APP 主题系统。
struct RootTabView: View {
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @State private var selectedTab = 0
    /// 自定义标签栏（系统栏全隐藏，tabBarMinimizeBehavior 只能缩圆图标，
    /// 达不到长条效果）：AI 页进页即缩长条、点按展开、3.5 秒自动再缩；
    /// 服务器/部署/设置页默认完整栏，上滑下滑任一方向滚动都缩长条，
    /// 停止滑动恢复完整栏（也可点长条展开）。点当前标签立即缩回。
    @State private var tabExpanded = true
    @State private var aiTabCollapseTask: Task<Void, Never>?
    @State private var scrollSensor = TabBarScrollSensor()
    /// 键盘弹出时服务器/设置页隐藏标签栏（同系统栏行为，免遮终端快捷栏）；
    /// AI 页保持原样（长条在输入栏下方）。
    @State private var keyboardVisible = false
    /// 部署页推入的聊天页是否在前（展开后同样 3.5 秒自动再缩）
    @State private var pushedAIChatVisible = false
    @State private var terminalVisible = false
    /// 标签栏固定小字体尺寸；单项宽度按当前语言最长标签自适应
    /// （短语言窄、德语 Einstellungen 宽），不留空缺不压截。
    private var tabItemWidth: CGFloat {
        let longest = ["tab.servers", "tab.ai", "tab.settings"]
            .map { L10n.t($0, language).count }.max() ?? 3
        return min(max(72, 58 + CGFloat(longest) * 4.5), 112)
    }
    private let tabItemHeight: CGFloat = 48
    private let tabIconSize: CGFloat = 20
    private let collapsedBarWidth: CGFloat = 240
    private let collapsedBarHeight: CGFloat = 22

    var body: some View {
        TabView(selection: $selectedTab) {
            ServerListView(scrollSensor: scrollSensor)
                // 浮层栏不占布局：滚动内容底部留白，最后一张卡可滚到栏上方
                .contentMargins(.bottom, tabItemHeight + 20, for: .scrollContent)
                .toolbar(.hidden, for: .tabBar)
                .tabItem { Label(L10n.t("tab.servers", language), systemImage: "server.rack") }
                .tag(0)
            NavigationStack {
                AIChatView()
            }
            // 只给缩起长条预留固定高度；展开栏是 overlay 浮层不占布局。
            // 若预留高度随展开变化，弹簧动画会让消息列表+输入栏逐帧重排
            // （LazyVStack 重测、UITextView 改高），正是缩回卡顿主因。
            .padding(.bottom, collapsedBarHeight + 8)
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label(L10n.t("tab.ai", language), systemImage: "bubble.left.and.bubble.right") }
            .tag(1)
            AppSettingsView(scrollSensor: scrollSensor)
                .contentMargins(.bottom, tabItemHeight + 20, for: .scrollContent)
                .toolbar(.hidden, for: .tabBar)
                .tabItem { Label(L10n.t("tab.settings", language), systemImage: "gearshape") }
                .tag(2)
        }
        .overlay(alignment: .bottom) {
            if !terminalVisible, selectedTab == 1 || !keyboardVisible {
                // 两栏常驻叠放，展开/缩回只动 offset+opacity（transform），
                // 不触发布局重排；动画只挂在浮层上，不挂整个 TabView。
                ZStack(alignment: .bottom) {
                    collapsedTabBar
                        .modifier(HiddenWhenModifier(hidden: tabExpanded))
                        .opacity(tabExpanded ? 0 : 1)
                        .offset(y: tabExpanded ? 16 : 0)
                        .allowsHitTesting(!tabExpanded)
                    expandedTabBar
                        .modifier(HiddenWhenModifier(hidden: !tabExpanded))
                        .opacity(tabExpanded ? 1 : 0)
                        .offset(y: tabExpanded ? 0 : tabItemHeight + 20)
                        .allowsHitTesting(tabExpanded)
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.9),
                           value: tabExpanded)
            }
        }
        .environment(\.natsshTabBarBottomReserve, bottomReserve)
        // 聊天一开始手势滚动就立即平滑缩回（一次性动画，不逐帧跟手），
        // 并取消 3.5 秒计时，避免计时在滚动中途触发与手势抢帧。
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshChatScrollBegan)) { _ in
            if tabExpanded { collapseTabBar() }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshAIChatAppeared)) { _ in
            pushedAIChatVisible = true
            collapseTabBar()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshAIChatDisappeared)) { _ in
            pushedAIChatVisible = false
            // 推入聊天返回：取消展开后的自动再缩计时，
            // 免得回部署页几秒后标签栏被旧计时缩掉
            aiTabCollapseTask?.cancel()
            aiTabCollapseTask = nil
            // 返回部署页恢复完整栏（AI 标签内不走此路径）
            if selectedTab != 1 {
                tabExpanded = true
                scrollSensor.reset(expanded: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshTerminalAppeared)) { _ in
            terminalVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshTerminalDisappeared)) { _ in
            terminalVisible = false
            if selectedTab != 1 {
                tabExpanded = true
                scrollSensor.reset(expanded: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .natsshOpenBackupFile)) { _ in
            selectedTab = 2
        }
        .onChange(of: selectedTab) { _, tab in
            // 进 AI 页默认缩成长条；服务器/设置页默认完整栏
            aiTabCollapseTask?.cancel()
            tabExpanded = tab != 1
            scrollSensor.reset(expanded: tabExpanded)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        // 选中气泡跟随强调蓝（日间 #0066D6 / 夜间 #409CFF），气泡呈浅蓝半透，
        // 与标签栏玻璃协调；不设 tint 时系统默认灰气泡，与栏体色差突兀。
        .tint(GlassTheme.accent)
        // 主题系统的日夜必须跟随 App 实际外观（日间/夜间/跟随系统），
        // 否则卡面按夜间色、文字按日间色，会黑卡黑字。
        .onAppear {
            // 冷启动锁定打开备份：内容页解锁后才挂载，挂载时检查收件箱，
            // 有待导入文件直接跳设置页（取走再放回，消费仍归备份分区）
            if let data = BackupImportInbox.shared.take() {
                BackupImportInbox.shared.store(data)
                selectedTab = 2
            }
            syncTheme()
            scrollSensor.onFlip = { expanded in
                // 传感器只在服务器/部署/设置页翻转；AI 页不响应
                if selectedTab != 1 { tabExpanded = expanded }
            }
        }
        .onChange(of: colorScheme) { _, _ in syncTheme() }
    }

    /// 缩起状态：贴底长条（玻璃胶囊 + 中央把手线），点按展开
    private var collapsedTabBar: some View {
        Button {
            expandTabBar()
        } label: {
            Capsule()
                .fill(GlassTheme.barSurface.opacity(0.94))
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                }
                .overlay {
                    Capsule()
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: min(collapsedBarWidth * 0.24, 72), height: 5)
                }
                .frame(width: min(collapsedBarWidth, 300), height: collapsedBarHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 6)
        .accessibilityLabel(L10n.t("tab.expand", language))
    }

    /// 展开状态：完整三标签，可切换；点当前 AI 标签立即缩回
    private var expandedTabBar: some View {
        HStack(spacing: 4) {
            tabBarItem(0, title: L10n.t("tab.servers", language), icon: "server.rack")
            tabBarItem(1, title: L10n.t("tab.ai", language), icon: "bubble.left.and.bubble.right")
            tabBarItem(2, title: L10n.t("tab.settings", language), icon: "gearshape")
        }
        .padding(6)
        .background(GlassTheme.barSurface.opacity(0.94), in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
        .padding(.bottom, 8)
    }

    private func tabBarItem(_ tab: Int, title: String, icon: String) -> some View {
        let selected = selectedTab == tab
        return Button {
            if tab == selectedTab {
                collapseTabBar()
            } else {
                // 切页状态由 onChange(selectedTab) 统一复位
                selectedTab = tab
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: tabIconSize))
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected ? GlassTheme.accent : GlassTheme.readableSecondary)
            .frame(width: tabItemWidth, height: tabItemHeight)
            .background {
                if selected {
                    Capsule().fill(GlassTheme.accent.opacity(0.16))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var bottomReserve: CGFloat {
        if terminalVisible { return 0 }
        if selectedTab != 1, keyboardVisible { return 0 }
        // 展开/缩起预留高，终端快捷栏不被遮
        return tabExpanded ? tabItemHeight + 24 : collapsedBarHeight + 8
    }

    private func expandTabBar() {
        tabExpanded = true
        scrollSensor.reset(expanded: true)
        aiTabCollapseTask?.cancel()
        // 只有 AI 页（含部署页推入的聊天页）展开后自动再缩；
        // 服务器/部署/设置页滚动缩、停稳恢复
        if selectedTab == 1 || pushedAIChatVisible {
            aiTabCollapseTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                if !Task.isCancelled { tabExpanded = false }
            }
        }
    }

    private func collapseTabBar() {
        aiTabCollapseTask?.cancel()
        tabExpanded = false
        scrollSensor.reset(expanded: false)
    }

    private func syncTheme() {
        let target: AppTheme = colorScheme == .dark ? .dark : .light
        if themeManager.selectedTheme != target {
            themeManager.selectedTheme = target
        }
    }
}

struct AppSettingsView: View {
    var scrollSensor: TabBarScrollSensor
    @AppStorage("appearance") private var appearance: AppearanceMode = .system
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @AppStorage("deleteProtection.memory") private var protectMemory = false
    @AppStorage("deleteProtection.skills") private var protectSkills = false
    @AppStorage("deleteProtection.context") private var protectContext = false
    @AppStorage("deleteProtection.mcp") private var protectMCP = false
    @Environment(ThemeManager.self) private var themeManager
    /// 显示模式选择：分段优先填满，长语言放不下切菜单行。
    @ViewBuilder
    private var appearancePicker: some View {
        ViewThatFits(in: .horizontal) {
            Picker(L10n.t("settings.displayMode", language), selection: $appearance) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Label(L10n.t("appearance.\(mode.rawValue)", language),
                          systemImage: mode.icon).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            appearanceMenuRow
        }
    }

    private var appearanceMenuRow: some View {
        HStack(spacing: 8) {
            Text(L10n.t("settings.displayMode", language))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Picker(L10n.t("settings.displayMode", language), selection: $appearance) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Label(L10n.t("appearance.\(mode.rawValue)", language),
                          systemImage: mode.icon).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    GlassCard(title: L10n.t("settings.appearance", language), shadow: false,
                              collapseKey: "appearance") {
                        appearancePicker
                        AdaptiveToggle(L10n.t("settings.liquidGlass", language), isOn: Binding(
                            get: { themeManager.liquidGlassEnabled },
                            set: { themeManager.liquidGlassEnabled = $0 }
                        ))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(L10n.t("settings.glassIntensity", language))
                                Spacer()
                                Text("\(Int((themeManager.glassIntensity * 100).rounded()))%")
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(GlassTheme.readableSecondary)
                            }
                            HStack(spacing: 8) {
                                Button {
                                    themeManager.setGlassIntensity(
                                        themeManager.glassIntensity - 0.05)
                                } label: {
                                    Image(systemName: "minus")
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(themeManager.glassIntensity <= 0)
                                .accessibilityLabel("-5%")
                                Slider(value: Binding(
                                    get: { themeManager.glassIntensity },
                                    set: {
                                        themeManager.setGlassIntensity(
                                            $0, preview: true)
                                    }
                                ), in: 0...1, step: 0.01) { editing in
                                    if !editing {
                                        themeManager.setGlassIntensity(
                                            themeManager.glassIntensity)
                                    }
                                }
                                .frame(minHeight: 44)
                                Button {
                                    themeManager.setGlassIntensity(
                                        themeManager.glassIntensity + 0.05)
                                } label: {
                                    Image(systemName: "plus")
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(themeManager.glassIntensity >= 1)
                                .accessibilityLabel("+5%")
                            }
                        }
                        .onDisappear {
                            // 拖动中切页也强制落盘，避免预览标志残留
                            themeManager.setGlassIntensity(
                                themeManager.glassIntensity)
                        }
                        // 液态玻璃关时卡面是实色，强度不起作用，滑杆禁用防误以为有效
                        .disabled(!themeManager.liquidGlassEnabled)
                        .opacity(themeManager.liquidGlassEnabled ? 1 : 0.45)
                    }
                    StatusThresholdSettingsSection()
                    AppExtrasSettingsSections()
                    BackupSettingsSection()
                    AppLogSettingsSection()
                    GlassCard(title: L10n.t("settings.ai", language), shadow: false,
                              collapseKey: "ai") {
                        VStack(spacing: 0) {
                        SettingsModelEntryRow()
                        GlassDivider()
                        settingsLink(L10n.t("settings.chat", language), icon: "bubble.left") { AIChatSettingsView() }
                        GlassDivider()
                        settingsLink(L10n.t("settings.persona", language), icon: "person.crop.circle") { AIContextFilesView() }
                        GlassDivider()
                        settingsLink(L10n.t("settings.skills", language), icon: "wand.and.stars") { AISkillsView() }
                        GlassDivider()
                        settingsLink(L10n.t("settings.memory", language), icon: "brain") { AIMemoryLibraryView() }
                        GlassDivider()
                        settingsLink(L10n.t("settings.mcp", language), icon: "puzzlepiece.extension") { AIMCPServersView() }
                        GlassDivider()
                        VStack(alignment: .leading, spacing: 8) {
                            Label(L10n.t("settings.deleteProtection", language),
                                  systemImage: "lock.shield")
                                .font(.headline)
                            Text(L10n.t("settings.deleteProtectionNote", language))
                                .font(.footnote)
                                .foregroundStyle(GlassTheme.readableSecondary)
                            AdaptiveToggle(L10n.t("settings.memory", language),
                                           isOn: $protectMemory)
                            AdaptiveToggle(L10n.t("settings.skills", language),
                                           isOn: $protectSkills)
                            AdaptiveToggle(L10n.t("settings.persona", language),
                                           isOn: $protectContext)
                            AdaptiveToggle(L10n.t("settings.mcp", language),
                                           isOn: $protectMCP)
                        }
                        .padding(.vertical, 8)
                        }
                    }
                    AboutSettingsSection()
                    Text(versionText)
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .frame(maxWidth: .infinity)
                }
                .padding(GlassTheme.pagePadding)
            }
            .tabBarScrollSensor(scrollSensor)
            .glassPage()
            .navigationTitle(L10n.t("tab.settings", language))
        }
    }

    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "NatSSH v\(version) (\(build))"
    }

    private func settingsLink<Destination: View>(
        _ title: String, icon: String, @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack {
                Label(title, systemImage: icon)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}


/// 设置里模型设置入口：点行进入完整页，右侧箭头折叠/展开当前模型摘要，状态记住。
private struct SettingsModelEntryRow: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @AppStorage("settingsSectionExpanded.settingsModelEntry")
    private var expanded = false
    @EnvironmentObject private var ai: AIStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                NavigationLink {
                    AIModelSettingsView()
                } label: {
                    HStack {
                        Label(L10n.t("settings.model", language), systemImage: "cpu")
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if let model = ai.activeProvider?.selectedModel, !model.isEmpty {
                            Text(model)
                                .font(.footnote)
                                .foregroundStyle(GlassTheme.readableSecondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                        expanded.toggle()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("settings.model", language))
            }
            if expanded {
                HStack(spacing: 8) {
                    if let provider = ai.activeProvider {
                        Text(provider.name)
                            .lineLimit(1).truncationMode(.tail)
                        Text(provider.selectedModel.isEmpty
                             ? "—" : provider.selectedModel)
                            .foregroundStyle(GlassTheme.readableSecondary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        if !provider.selectedModel.isEmpty {
                            Text(L10n.t("aiset.inUse", language))
                                .font(.caption)
                                .foregroundStyle(GlassTheme.accent)
                        }
                    } else {
                        Text(L10n.t("aiset.emptyProviders", language))
                            .foregroundStyle(GlassTheme.readableSecondary)
                        Spacer(minLength: 8)
                    }
                }
                .font(.footnote)
                .padding(.bottom, 10)
            }
        }
    }
}
