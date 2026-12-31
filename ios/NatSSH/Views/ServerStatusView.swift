import SwiftUI

/// 服务器实时状态区：前台列表每 20 秒、部署页每 15 秒自动 SSH 拉一次，
/// 低电量模式 60 秒，离线退避 30→60→120 秒；切后台立即停，
/// 回前台只探一次（未到期不重复），手动刷新立即探。
/// 首页卡片和部署页共用。探测失败且已有旧数据时标陈旧/可能离线，
/// 不冒充实时；从未成功过则直接显示错误。
struct ServerStatusSection: View {
    let server: ServerProfile
    var detailed: Bool = false

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    // 状态阈值（设置页「状态阈值」一节，UserDefaults 持久化，改完即时生效）
    @AppStorage(StatusThresholds.enabledKey) private var thresholdsEnabled = true
    @AppStorage(StatusMetric.cpu.yellowKey) private var cpuYellow = StatusMetric.cpu.defaultYellow
    @AppStorage(StatusMetric.cpu.redKey) private var cpuRed = StatusMetric.cpu.defaultRed
    @AppStorage(StatusMetric.memory.yellowKey) private var memoryYellow = StatusMetric.memory.defaultYellow
    @AppStorage(StatusMetric.memory.redKey) private var memoryRed = StatusMetric.memory.defaultRed
    @AppStorage(StatusMetric.disk.yellowKey) private var diskYellow = StatusMetric.disk.defaultYellow
    @AppStorage(StatusMetric.disk.redKey) private var diskRed = StatusMetric.disk.defaultRed
    @State private var status: ServerStatus?
    @State private var errorMessage: String?
    /// 最近一次探测失败、当前显示的是上次成功数据（可能已离线）
    @State private var isStale = false
    /// 已判定离线（拒绝/DNS 立即；超时等连续 2 次）
    @State private var isOffline = false
    @State private var consecutiveFailures = 0
    @State private var lastOnlineAt: Date?
    @State private var authError: String?
    @State private var loading = false
    @State private var localToken = 0

    /// 本轮轮询间隔：低电量 60 秒；离线退避 30→60→120 秒；
    /// 在线列表 20 秒、部署页 15 秒。
    private var currentInterval: TimeInterval {
        Self.interval(detailed: detailed, isOffline: isOffline,
                      consecutiveFailures: consecutiveFailures)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 状态徽标行固定占位：loading/在线/离线/陈旧/认证四态同高，
            // 刷新不改变卡高、不跳位（录屏重影叠字根因修复）
            HStack(spacing: 6) {
                if isOffline {
                    Text(L10n.t("status.offline", language))
                        .font(.caption.bold())
                        .foregroundStyle(GlassTheme.statusRed)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(GlassTheme.statusRed.opacity(0.18), in: Capsule())
                    if let lastOnlineAt {
                        Text(L10n.tf("status.lastOnline", language, Self.timeText(lastOnlineAt)))
                            .font(.caption)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(GlassTheme.readableSecondary)
                    }
                } else if let authError, !detailed {
                    Image(systemName: "lock.trianglebadge.exclamationmark")
                        .foregroundStyle(GlassTheme.statusOrange)
                    Text(authError)
                        .font(.caption.bold())
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(GlassTheme.statusOrange)
                } else if isStale, !detailed {
                    Image(systemName: "wifi.slash")
                        .foregroundStyle(GlassTheme.statusOrange)
                    Text(L10n.t("status.stale", language))
                        .font(.caption.bold())
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(GlassTheme.statusOrange)
                } else if status != nil, !isStale, authError == nil {
                    Text(L10n.t("status.online", language))
                        .font(.caption.bold())
                        .foregroundStyle(GlassTheme.statusGreen)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(GlassTheme.statusGreen.opacity(0.18), in: Capsule())
                } else {
                    // loading 占位与徽标同高，内容到达不撑高卡片
                    Text(L10n.t("status.online", language))
                        .font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 24)
            if detailed, let authError {
                HStack(spacing: 6) {
                    Image(systemName: "lock.trianglebadge.exclamationmark")
                    Text(authError).fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption.bold())
                .foregroundStyle(GlassTheme.statusOrange)
            }
            if let status {
                // 卡片固定同排高度不跳位；部署页长语言放不下才上下排
                Group {
                if detailed {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            statusRings(status)
                            Spacer(minLength: 0)
                            networkStack(status)
                            Spacer(minLength: 0)
                            refreshButton
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                statusRings(status)
                                Spacer(minLength: 0)
                            }
                            HStack(spacing: 8) {
                                networkStack(status)
                                Spacer(minLength: 0)
                                refreshButton
                            }
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        statusRings(status)
                        Spacer(minLength: 0)
                        networkStack(status)
                        refreshButton
                    }
                    .frame(height: 66)
                }
                }
                .opacity(isOffline ? 0.45 : (isStale ? 0.55 : 1))
                if detailed, isStale, !isOffline {
                    HStack(spacing: 6) {
                        Image(systemName: "wifi.slash")
                        Text(L10n.t("status.stale", language))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption.bold())
                    .foregroundStyle(GlassTheme.statusOrange)
                }
                Text(detailLine(status))
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .lineLimit(detailed ? nil : 2)
                    .frame(height: detailed ? nil : 32, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: detailed)
                if detailed {
                    Text(L10n.tf("status.detailLine", language, ServerStatus.formatKB(status.memUsedKB), ServerStatus.formatKB(status.memTotalKB), ServerStatus.formatKB(status.diskUsedKB), ServerStatus.formatKB(status.diskTotalKB), ServerStatus.formatBytes(Double(status.netTxTotalBytes)), ServerStatus.formatBytes(Double(status.netRxTotalBytes))))
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(GlassTheme.readableSecondary)
                }
            } else if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(GlassTheme.statusOrange)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    refreshButton
                }
                .frame(height: detailed ? nil : 106, alignment: .topLeading)
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L10n.t("status.loading", language))
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .frame(height: detailed ? nil : 106, alignment: .topLeading)
            }
        }
        // 数据更新不触发整表重排动画，滑动时不重影跳位
        .transaction { $0.animation = nil }
        .onChange(of: server) { _, _ in
            // 服务器字段（host/端口/账号/优先顺序）变化：旧状态作废，
            // 不拿上一台/旧地址的数据冒充新配置的实时状态
            status = nil
            errorMessage = nil
            isStale = false
            isOffline = false
            consecutiveFailures = 0
            authError = nil
            lastOnlineAt = Self.loadLastOnline(server: server)
        }
        .onAppear {
            lastOnlineAt = Self.loadLastOnline(server: server)
            // 滑动进出屏幕只复用缓存/快照显示，不触发探测：
            // 先恢复同台内存快照（在线/离线/陈旧/认证原样），
            // 无快照才用持久化缓存（刚探测过的不标陈旧）。
            if status == nil, errorMessage == nil {
                if let snap = Self.snapshot(server: server) {
                    status = snap.status
                    errorMessage = snap.errorMessage
                    isStale = snap.isStale
                    isOffline = snap.isOffline
                    authError = snap.authError
                    consecutiveFailures = snap.consecutiveFailures
                    if let t = snap.lastOnlineAt { lastOnlineAt = t }
                } else if let cached = Self.loadCachedStatus(server: server) {
                    status = cached
                    isStale = !Self.probedRecently(server: server)
                }
            }
        }
        .task(id: "\(server.id)-\(server.host)-\(server.port)-\(server.username)-\(server.authPriority.rawValue)-\(localToken)-\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            // 探测触发口径：只由定时轮询、手动刷新、回前台且距上次
            // 探测超过间隔触发。卡片滑动重建/回前台未到期时，先等到
            // 下一个定时点，不立即重探；手动刷新（localToken>0）立即探。
            var first = true
            while !Task.isCancelled {
                if first, localToken == 0 {
                    let wait = Self.secondsUntilDue(server: server, detailed: detailed)
                    if wait > 0 {
                        try? await Task.sleep(for: .seconds(wait))
                        if Task.isCancelled { break }
                    } else if !detailed {
                        // 从未探测：列表多台错峰首探，部署页不延迟
                        let stagger = Double(abs(server.id.hashValue % 150)) / 100.0
                        try? await Task.sleep(for: .seconds(stagger))
                        if Task.isCancelled { break }
                    }
                }
                let start = ContinuousClock.now
                await load(force: first && localToken > 0, interval: Self.effectiveInterval(server: server, detailed: detailed))
                first = false
                if Task.isCancelled { break }
                let elapsed = ContinuousClock.now - start
                // 轮询不重叠堆积：探测再久，下一轮至少间隔 2 秒
                let wait = max(Duration.seconds(currentInterval) - elapsed, .seconds(2))
                try? await Task.sleep(for: wait)
            }
        }
    }

    /// 总开关关时返回 nil，圆环恢复固定色、不做阈值变色。
    private func level(percent: Double, yellow: Int, red: Int) -> StatusLevel? {
        guard thresholdsEnabled else { return nil }
        return StatusThresholds.level(percent: percent, yellow: yellow, red: red)
    }

    @ViewBuilder
    private func statusRings(_ status: ServerStatus) -> some View {
        // 离线时圆环变灰，旧数据不冒充在线
        StatusRing(label: "CPU", percent: status.cpuPercent,
                   fixedColor: isOffline ? .gray : GlassTheme.statusBlue,
                   level: isOffline ? nil : level(percent: status.cpuPercent, yellow: cpuYellow, red: cpuRed))
        StatusRing(label: L10n.t("status.memory", language), percent: status.memPercent,
                   fixedColor: isOffline ? .gray : GlassTheme.statusPurple,
                   level: isOffline ? nil : level(percent: status.memPercent, yellow: memoryYellow, red: memoryRed))
        StatusRing(label: L10n.t("status.disk", language), percent: status.diskPercent,
                   fixedColor: isOffline ? .gray : GlassTheme.statusPink,
                   level: isOffline ? nil : level(percent: status.diskPercent, yellow: diskYellow, red: diskRed))
    }

    private func networkStack(_ status: ServerStatus) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("↑ \(ServerStatus.formatBytes(status.netTxBytesPerSec))/s")
                .font(.subheadline.bold())
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(GlassTheme.statusPink)
            Text("↓ \(ServerStatus.formatBytes(status.netRxBytesPerSec))/s")
                .font(.subheadline.bold())
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(GlassTheme.statusCyan)
            Text(L10n.t("status.network", language))
                .font(.caption)
                .lineLimit(2).minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(GlassTheme.readableSecondary)
        }
        .frame(height: 66, alignment: .topLeading)
        .layoutPriority(1)
    }

    private var refreshButton: some View {
        Button {
            localToken += 1
        } label: {
            if loading {
                ProgressView()
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .buttonStyle(.glass)
        .frame(width: 44, height: 44)
        .accessibilityLabel(L10n.t("status.refresh", language))
    }

    private func detailLine(_ status: ServerStatus) -> String {
        var parts: [String] = []
        if !status.osName.isEmpty { parts.append(status.osName) }
        if status.cores > 0 { parts.append(L10n.tf("status.cores", language, status.cores)) }
        parts.append(L10n.tf("status.uptime", language, status.uptimeText))
        parts.append(L10n.tf("status.load", language, status.load1, status.load5, status.load15))
        return parts.joined(separator: " · ")
    }

    /// 同台探测登记（全 App 共享，列表卡与部署页同台只探一次）：
    /// 上次探测开始时间 + 在途标记 + 最近快照。滑动重建卡片靠它
    /// 判断未到期不重探、复用缓存显示。只在主线程访问（View 任务）。
    private struct ProbeSnapshot {
        var status: ServerStatus?
        var errorMessage: String?
        var isStale = false
        var isOffline = false
        var authError: String?
        var consecutiveFailures = 0
        var lastOnlineAt: Date?
    }
    @MainActor private static var lastProbeStart: [String: Date] = [:]
    @MainActor private static var probeInFlight: Set<String> = []
    @MainActor private static var snapshots: [String: ProbeSnapshot] = [:]
    /// 轮询间隔（秒）：列表 20 / 部署页 15 / 低电量 60 /
    /// 离线退避 30→60→120。闸门略短于间隔，避免正点被误挡跳一轮。
    private static func interval(detailed: Bool, isOffline: Bool,
                                 consecutiveFailures: Int) -> TimeInterval {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return 60 }
        if isOffline {
            if consecutiveFailures <= 2 { return 30 }
            if consecutiveFailures == 3 { return 60 }
            return 120
        }
        return detailed ? 15 : 20
    }
    /// 同台共享口径：以快照的离线状态算间隔，列表/部署页一致退避。
    @MainActor private static func effectiveInterval(server: ServerProfile, detailed: Bool) -> TimeInterval {
        let snap = snapshots[probeKey(server: server)]
        return interval(detailed: detailed, isOffline: snap?.isOffline ?? false,
                        consecutiveFailures: snap?.consecutiveFailures ?? 0)
    }

    private static func probeKey(server: ServerProfile) -> String {
        "\(server.id).\(server.host).\(server.port).\(server.username).\(server.authPriority.rawValue)"
    }
    @MainActor private static func snapshot(server: ServerProfile) -> ProbeSnapshot? {
        snapshots[probeKey(server: server)]
    }
    @MainActor private static func probedRecently(server: ServerProfile) -> Bool {
        guard let t = lastProbeStart[probeKey(server: server)] else { return false }
        return Date().timeIntervalSince(t) < effectiveInterval(server: server, detailed: false)
    }
    /// 距下一次定时探测还差几秒；从未探测或已到期返回 0。
    /// 回前台/卡片重建靠它判断未到期不重复探。
    @MainActor private static func secondsUntilDue(server: ServerProfile, detailed: Bool) -> TimeInterval {
        guard let t = lastProbeStart[probeKey(server: server)] else { return 0 }
        return max(effectiveInterval(server: server, detailed: detailed) - Date().timeIntervalSince(t), 0)
    }
    @MainActor private func saveSnapshot() {
        Self.snapshots[Self.probeKey(server: server)] = ProbeSnapshot(
            status: status, errorMessage: errorMessage, isStale: isStale,
            isOffline: isOffline, authError: authError,
            consecutiveFailures: consecutiveFailures, lastOnlineAt: lastOnlineAt)
    }

    @MainActor private func load(force: Bool = false, interval: TimeInterval) async {
        let key = Self.probeKey(server: server)
        // 同台去重：已有探测在途（列表/部署页/滑动重建）不重叠再探；
        // 未到期（距上次开始不足间隔）且非手动刷新不重探。
        if Self.probeInFlight.contains(key) { return }
        if !force, let t = Self.lastProbeStart[key],
           Date().timeIntervalSince(t) < interval - 0.5 { return }
        Self.probeInFlight.insert(key)
        Self.lastProbeStart[key] = Date()
        defer { Self.probeInFlight.remove(key) }
        if status == nil { loading = true }
        defer { loading = false }
        do {
            let fresh = try await SSHService.fetchStatus(server: server)
            if Task.isCancelled { return }
            if fresh != status { status = fresh }
            errorMessage = nil
            isStale = false
            isOffline = false
            consecutiveFailures = 0
            authError = nil
            lastOnlineAt = Date()
            Self.saveLastOnline(server: server, date: lastOnlineAt!)
            Self.saveCachedStatus(server: server, status: fresh)
            saveSnapshot()
        } catch let error as SSHService.StatusError {
            if Task.isCancelled { return }
            handleFailure(message: error.message, kind: error.kind)
        } catch {
            if Task.isCancelled { return }
            handleFailure(message: L10n.tf("status.readFailed", language, error.localizedDescription),
                          kind: .offlineSuspect)
        }
    }

    /// 离线口径：连接拒绝/DNS 立即离线；超时等连续 2 次才离线；
    /// 认证失败只报认证错误、不误报离线。
    @MainActor private func handleFailure(message: String, kind: SSHFailureKind) {
        switch kind {
        case .authentication:
            authError = message
            isOffline = false
            consecutiveFailures = 0
            if status != nil { isStale = true }
        case .offlineImmediate:
            authError = nil
            consecutiveFailures += 1
            isOffline = true
            isStale = status != nil
            if status == nil { errorMessage = message }
        case .offlineSuspect, .other:
            authError = nil
            consecutiveFailures += 1
            if consecutiveFailures >= 2 { isOffline = true }
            isStale = status != nil
            if status == nil { errorMessage = message }
        }
        saveSnapshot()
    }

    private static func lastOnlineKey(server: ServerProfile) -> String {
        "status.lastOnline.\(server.id).\(server.host).\(server.port).\(server.username)"
    }
    private static func loadLastOnline(server: ServerProfile) -> Date? {
        let t = UserDefaults.standard.double(forKey: lastOnlineKey(server: server))
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }
    private static func saveLastOnline(server: ServerProfile, date: Date) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: lastOnlineKey(server: server))
    }
    private static func cachedStatusKey(server: ServerProfile) -> String {
        "status.cached.\(server.id).\(server.host).\(server.port).\(server.username)"
    }
    private static func loadCachedStatus(server: ServerProfile) -> ServerStatus? {
        guard let data = UserDefaults.standard.data(forKey: cachedStatusKey(server: server)) else { return nil }
        return try? JSONDecoder().decode(ServerStatus.self, from: data)
    }
    private static func saveCachedStatus(server: ServerProfile, status: ServerStatus) {
        if let data = try? JSONEncoder().encode(status) {
            UserDefaults.standard.set(data, forKey: cachedStatusKey(server: server))
        }
    }
    private static func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .short; f.timeStyle = .short
        return f.string(from: date)
    }
}

extension StatusLevel {
    /// 阈值等级色（日夜自适应，对比度见 GlassTheme.statusYellow 注释）。
    var color: Color {
        switch self {
        case .normal: return GlassTheme.statusGreen
        case .warning: return GlassTheme.statusYellow
        case .critical: return GlassTheme.statusRed
        }
    }
}

/// 百分比圆环：线条与百分比数字永远同色。阈值开启时是等级色（绿/黄/红），
/// 等级变化时颜色渐变过渡；阈值关闭（level 为 nil）恢复固定色
/// （CPU 蓝 / 内存紫 / 硬盘粉红）。纯色线条而非渐变，颜色动画才能真插值。
struct StatusRing: View {
    let label: String
    let percent: Double
    let fixedColor: Color
    var level: StatusLevel? = nil

    /// 线条与数字共用的颜色：阈值色优先，否则固定色。
    private var mainColor: Color { level?.color ?? fixedColor }
    private let ringSize: CGFloat = 48
    private let labelWidth: CGFloat = 54

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.12), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: min(max(percent / 100, 0), 1))
                    .stroke(mainColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: mainColor.opacity(0.35), radius: 2)
                Text("\(Int(percent.rounded()))%")
                    .font(.caption.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(mainColor)
            }
            .frame(width: ringSize, height: ringSize)
            .animation(.easeInOut(duration: 0.4), value: percent)
            .animation(.easeInOut(duration: 0.45), value: level)
            Text(label)
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: labelWidth)
                .foregroundStyle(GlassTheme.readableSecondary)
        }
    }
}

/// 设置页「状态阈值」一节：总开关 + CPU/内存/硬盘各一条黄线一条红线（滑杆 0–100）。
/// 拖动时黄线永远低于红线（拖过头另一条自动让开，见 StatusThresholds）。
/// 与圆环读同一批 UserDefaults 键，改完服务器卡与部署页即时变色。
struct StatusThresholdSettingsSection: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @AppStorage(StatusThresholds.enabledKey) private var enabled = true
    @AppStorage(StatusMetric.cpu.yellowKey) private var cpuYellow = StatusMetric.cpu.defaultYellow
    @AppStorage(StatusMetric.cpu.redKey) private var cpuRed = StatusMetric.cpu.defaultRed
    @AppStorage(StatusMetric.memory.yellowKey) private var memoryYellow = StatusMetric.memory.defaultYellow
    @AppStorage(StatusMetric.memory.redKey) private var memoryRed = StatusMetric.memory.defaultRed
    @AppStorage(StatusMetric.disk.yellowKey) private var diskYellow = StatusMetric.disk.defaultYellow
    @AppStorage(StatusMetric.disk.redKey) private var diskRed = StatusMetric.disk.defaultRed
    /// 正在手输的阈值（点百分比弹出）；nil 表示没在编辑，取消不改任何值。
    @State private var editing: ThresholdEditTarget?
    @State private var editDraft = ""
    private let sliderLabelWidth: CGFloat = 104
    private let sliderValueWidth: CGFloat = 48

    /// 一次手输的目标：哪个指标的哪条线。标题在点按时拼好存下。
    private struct ThresholdEditTarget: Identifiable {
        let metric: StatusMetric
        let isYellow: Bool
        let title: String
        var id: String { "\(metric.rawValue)-\(isYellow ? "yellow" : "red")" }
    }

    var body: some View {
        GlassCard(title: L10n.t("settings.statusThresholds", language), shadow: false,
                  collapseKey: "statusThresholds", defaultExpanded: false) {
            AdaptiveToggle(isOn: $enabled) {
                Label(L10n.t("thresholds.enable", language), systemImage: "gauge.with.dots.needle.67percent")
            }
            .tint(GlassTheme.accent)
            Text(L10n.t("thresholds.enableDesc", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            Text(L10n.t("thresholds.desc", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            // 图例三项：长语言同排放不下改竖排，不缩字硬挤
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    legendDot(color: GlassTheme.statusGreen, key: "thresholds.normal")
                    legendDot(color: GlassTheme.statusYellow, key: "thresholds.high")
                    legendDot(color: GlassTheme.statusRed, key: "thresholds.critical")
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    legendDot(color: GlassTheme.statusGreen, key: "thresholds.normal")
                    legendDot(color: GlassTheme.statusYellow, key: "thresholds.high")
                    legendDot(color: GlassTheme.statusRed, key: "thresholds.critical")
                }
            }

            GlassDivider()
            metricBlock(metric: .cpu, title: "CPU", descKey: "thresholds.cpuDesc",
                        yellow: $cpuYellow, red: $cpuRed)
            GlassDivider()
            metricBlock(metric: .memory, title: L10n.t("thresholds.memory", language),
                        descKey: "thresholds.memoryDesc",
                        yellow: $memoryYellow, red: $memoryRed)
            GlassDivider()
            metricBlock(metric: .disk, title: L10n.t("thresholds.disk", language),
                        descKey: "thresholds.diskDesc",
                        yellow: $diskYellow, red: $diskRed)

            Text(L10n.t("thresholds.pushNote", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
        }
        // 点百分比手输：数字键盘，输入不合法（空/非整数/超 100）时「保存」禁用；
        // 保存走与拖滑杆同一套 settingYellow/settingRed，黄<红自动让开并同步滑杆。
        .alert(editing?.title ?? "", isPresented: Binding(
            get: { editing != nil },
            set: { if !$0 { editing = nil } }
        )) {
            TextField("0–100", text: $editDraft)
                .keyboardType(.numberPad)
            Button(L10n.t("common.cancel", language), role: .cancel) { editing = nil }
            Button(L10n.t("common.save", language)) { applyEdit() }
                .disabled(StatusThresholds.parsePercentInput(editDraft) == nil)
        } message: {
            Text(L10n.t("thresholds.editHint", language))
        }
    }

    /// 保存手输值：按目标指标/线别写回，另一条线按黄<红规则自动让开。
    private func applyEdit() {
        guard let target = editing,
              let value = StatusThresholds.parsePercentInput(editDraft) else { return }
        let pair: (yellow: Int, red: Int)
        switch target.metric {
        case .cpu:
            pair = target.isYellow
                ? StatusThresholds.settingYellow(value, red: cpuRed)
                : StatusThresholds.settingRed(value, yellow: cpuYellow)
            cpuYellow = pair.yellow; cpuRed = pair.red
        case .memory:
            pair = target.isYellow
                ? StatusThresholds.settingYellow(value, red: memoryRed)
                : StatusThresholds.settingRed(value, yellow: memoryYellow)
            memoryYellow = pair.yellow; memoryRed = pair.red
        case .disk:
            pair = target.isYellow
                ? StatusThresholds.settingYellow(value, red: diskRed)
                : StatusThresholds.settingRed(value, yellow: diskYellow)
            diskYellow = pair.yellow; diskRed = pair.red
        }
        editing = nil
    }

    private func legendDot(color: Color, key: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(L10n.t(key, language))
                .font(.footnote)
                .lineLimit(2).minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(GlassTheme.readableSecondary)
        }
    }

    /// 一个指标：标题 + 灰色说明 + 黄线滑杆 + 红线滑杆。
    /// 总开关关时整块禁用变淡（值保留，重新开启还是原来调好的线）。
    private func metricBlock(metric: StatusMetric, title: String, descKey: String,
                             yellow: Binding<Int>, red: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.bold())
            Text(L10n.t(descKey, language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            sliderRow(metric: metric, metricTitle: title, isYellow: true,
                      labelKey: "thresholds.yellow", tint: GlassTheme.statusYellow,
                      value: yellow.wrappedValue,
                      binding: yellowBinding(yellow: yellow, red: red))
            sliderRow(metric: metric, metricTitle: title, isYellow: false,
                      labelKey: "thresholds.red", tint: GlassTheme.statusRed,
                      value: red.wrappedValue,
                      binding: redBinding(yellow: yellow, red: red))
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }

    @ViewBuilder
    private func sliderRow(metric: StatusMetric, metricTitle: String, isYellow: Bool,
                           labelKey: String, tint: Color, value: Int,
                           binding: Binding<Double>) -> some View {
        // 只按语言文案长度自适应：长标签改标签行+滑杆全宽，
        // 短标签同排紧凑填满，不预留空缺。
        if L10n.t(labelKey, language).count > 14 {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    sliderLabel(labelKey)
                    Spacer(minLength: 8)
                    sliderValueButton(metric: metric, metricTitle: metricTitle,
                                      isYellow: isYellow, labelKey: labelKey,
                                      value: value)
                }
                sliderControl(labelKey: labelKey, tint: tint,
                              value: value, binding: binding)
            }
        } else {
            HStack(spacing: 10) {
                sliderLabel(labelKey)
                    .frame(minWidth: 48, maxWidth: sliderLabelWidth, alignment: .leading)
                    .layoutPriority(1)
                sliderControl(labelKey: labelKey, tint: tint,
                              value: value, binding: binding)
                sliderValueButton(metric: metric, metricTitle: metricTitle,
                                  isYellow: isYellow, labelKey: labelKey,
                                  value: value)
            }
        }
    }

    private func sliderLabel(_ labelKey: String) -> some View {
        Text(L10n.t(labelKey, language))
            .font(.subheadline)
            .lineLimit(2).minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func sliderControl(labelKey: String, tint: Color, value: Int,
                               binding: Binding<Double>) -> some View {
        Slider(value: binding, in: 0...100, step: 1)
            .tint(tint)
            .accessibilityLabel(L10n.t(labelKey, language))
            .accessibilityValue("\(value)%")
    }

    /// 百分比可点：弹出数字输入直接改（总开关关时整块 disabled，点不动）。
    private func sliderValueButton(metric: StatusMetric, metricTitle: String,
                                   isYellow: Bool, labelKey: String,
                                   value: Int) -> some View {
        Button {
            editDraft = "\(value)"
            editing = ThresholdEditTarget(
                metric: metric, isYellow: isYellow,
                title: "\(metricTitle) · \(L10n.t(labelKey, language))")
        } label: {
            Text("\(value)%")
                .font(.subheadline)
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(GlassTheme.accent)
                .frame(width: sliderValueWidth, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(metricTitle) \(L10n.t(labelKey, language)) \(value)%")
    }

    /// 拖黄线：写回时把红线一并修正（拖过红线时红线自动让开）。
    private func yellowBinding(yellow: Binding<Int>, red: Binding<Int>) -> Binding<Double> {
        Binding(
            get: { Double(yellow.wrappedValue) },
            set: { newValue in
                let pair = StatusThresholds.settingYellow(Int(newValue.rounded()), red: red.wrappedValue)
                yellow.wrappedValue = pair.yellow
                red.wrappedValue = pair.red
            }
        )
    }

    /// 拖红线：写回时把黄线一并修正（拖过黄线时黄线自动让开）。
    private func redBinding(yellow: Binding<Int>, red: Binding<Int>) -> Binding<Double> {
        Binding(
            get: { Double(red.wrappedValue) },
            set: { newValue in
                let pair = StatusThresholds.settingRed(Int(newValue.rounded()), yellow: yellow.wrappedValue)
                yellow.wrappedValue = pair.yellow
                red.wrappedValue = pair.red
            }
        )
    }
}
