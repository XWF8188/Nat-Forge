import SwiftUI
import UIKit

@main
struct NatSSHApp: App {
    init() {
        AppLog.success(.app, operation: "app.launch")
        // v1.1.4 移除桌面小组件、v1.0.1 移除文字大小选择：
        // 清掉旧版残留配置，不再备份/恢复。
        for key in ["widget.serverName", "widget.host", "widget.port",
                    "settingsSectionExpanded.widget", "appTextSize"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // 未选中标签用次要色（日间 #55565C / 夜间 #C7CBD1），与选中强调蓝拉开层级；
        // 只改图标文字色，不动标签栏玻璃背景与选中气泡（气泡由 RootTabView 的 tint 驱动）。
        UITabBar.appearance().unselectedItemTintColor = UIColor { traits in
            UIColor(Color(hex: traits.userInterfaceStyle == .dark ? "#C7CBD1" : "#55565C"))
        }
    }
    @StateObject private var serverStore = ServerStore()
    @StateObject private var aiStore = AIStore()
    @StateObject private var lockManager = AppLockManager()
    @AppStorage("appearance") private var appearance: AppearanceMode = .system
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @AppStorage("faceIDLockEnabled") private var faceIDEnabled = false
    @Environment(\.scenePhase) private var scenePhase
    /// 锁定期间外部打开了备份文件：解锁后再通知跳转设置页，
    /// 冷启动锁定（内容页未挂载）时通知不会丢。
    @State private var pendingBackupOpen = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                // 首次解锁前不渲染内容页：首帧只有锁定页，面容弹窗不和
                // 服务器列表/背景图渲染抢主线程（提速）；解锁过一次后保持
                // 挂载，再锁不丢导航/聊天状态。
                if lockManager.hasEnteredContent {
                    RootTabView()
                        .environmentObject(serverStore)
                        .environmentObject(aiStore)
                        .environment(ThemeManager.shared)
                }
                // 面容锁定全屏盖住内容；非活跃（切后台/弹窗）时先上隐私遮罩，
                // 防 App 切换器快照泄露（仅开启面容解锁时）。无动画直显。
                if lockManager.isLocked {
                    AppLockView(lockManager: lockManager)
                } else if faceIDEnabled, scenePhase != .active {
                    AppPrivacyCover()
                }
            }
            .onAppear { lockManager.startUnlock() }
            .preferredColorScheme(appearance.colorScheme)
            // 全 App 固定小字体为标准大小（已移除文字大小选择，
            // 覆盖系统动态字体，长语言布局按此档自适应）
            .dynamicTypeSize(.small)
            // 语言切换即时生效：locale 驱动系统控件/日期格式，文案走 L10n 查表
            .environment(\.locale, Locale(identifier: language.localeID))
            .onChange(of: scenePhase) { _, phase in
                lockManager.handleScenePhase(phase)
                // 进后台立即 flush 最新落盘快照并保活写完：
                // 发送后切后台被杀不丢消息。
                if phase != .active {
                    aiStore.flushPendingSave()
                }
            }
            .onChange(of: lockManager.isLocked) { _, locked in
                if locked {
                    // 锁定层盖不住已呈现的 sheet/fullScreenCover（独立层级）：
                    // 用独立高层级 window 覆盖，不 dismiss 任何页面，
                    // 运行中的部署/查看日志页保留，解锁后原样继续看。
                    LockCoverWindow.show(lockManager: lockManager)
                } else {
                    LockCoverWindow.hide()
                }
                if !locked, pendingBackupOpen {
                    pendingBackupOpen = false
                    NotificationCenter.default.post(
                        name: .natsshOpenBackupFile, object: nil)
                }
            }
            // Files 里点备份文件用 NatSSH 打开：拷贝读入收件箱，
            // 切到设置页后由备份分区弹出导入页（锁定中也不丢）。
            .onOpenURL { url in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                // 先查大小再读：超限文件不整份读进内存（备份正常远小于此）
                let maxBackupBytes = 50 * 1024 * 1024
                let fileSize = (try? url.resourceValues(
                    forKeys: [.fileSizeKey]))?.fileSize
                if let fileSize, fileSize > maxBackupBytes {
                    AppLog.record(.app, .warning, operation: "app.exception",
                                  success: false, errorCode: "openURLTooLarge")
                    return
                }
                if let data = try? Data(contentsOf: url),
                   data.count <= maxBackupBytes {
                    BackupImportInbox.shared.store(data)
                    if lockManager.isLocked {
                        // 锁定中先记下，解锁后由 onChange(isLocked) 补发
                        pendingBackupOpen = true
                    } else {
                        NotificationCenter.default.post(
                            name: .natsshOpenBackupFile, object: nil)
                    }
                } else {
                    AppLog.record(.app, .warning, operation: "app.exception",
                                  success: false, errorCode: "openURLReadFailed")
                }
            }
        }
    }
}


/// 面容锁定独立覆盖窗口：层级高于 sheet/fullScreenCover，
/// 锁定只遮盖不关闭页面，运行日志不丢；解锁即撤下。
/// 静态实现，真机待验（面容弹窗与覆盖窗的层级关系）。
@MainActor
enum LockCoverWindow {
    private static var window: UIWindow?

    static func show(lockManager: AppLockManager) {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes
                  .compactMap({ $0 as? UIWindowScene }).first else { return }
        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        cover.rootViewController = UIHostingController(
            rootView: AppLockView(lockManager: lockManager))
        cover.isHidden = false
        window = cover
    }

    static func hide() {
        window?.isHidden = true
        window = nil
    }
}
