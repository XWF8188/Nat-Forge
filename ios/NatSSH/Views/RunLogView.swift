import SwiftUI
import UIKit

/// SSH 执行页：实时日志滚动显示，结束后提取节点链接。
/// 日志区是深色玻璃，可读性优先；链接行玻璃化。
struct RunLogView: View {
    let server: ServerProfile
    let title: String
    let command: String
    /// Cloudflare Tunnel token：只在内存里传给 SSH 秘密通道，用完即弃，
    /// 不进命令、不进日志、不存预设。
    var secretToken: String? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans

    @State private var logText: String = ""
    @State private var isRunning = true
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var links: [String] = []
    @State private var runTask: Task<Void, Never>?
    @State private var copiedAll = false
    @State private var copiedLog = false
    @State private var alreadyExists = false
    @State private var showNodes = false
    /// SSH 执行中切后台保活（系统给的后台时间有限，长部署仍可能被挂起）
    @State private var backgroundKeeper = BackgroundTaskKeeper()
    /// 链接区最大高（区内可滚）。
    private let linksMaxHeight: CGFloat = 320

    var body: some View {
        NavigationStack {
            VStack(spacing: GlassTheme.cardSpacing) {
                logArea
                if !links.isEmpty {
                    linksArea
                }
                if alreadyExists {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(L10n.t("log.alreadyExists", language),
                              systemImage: "info.circle.fill")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(L10n.t("log.viewNodes", language)) {
                            showNodes = true
                        }
                        .buttonStyle(.glass)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.regular.tint(GlassTheme.accent.opacity(0.16)),
                                 in: .rect(cornerRadius: 18))
                }
                if let statusMessage {
                    Label(
                        statusMessage,
                        systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .font(.footnote)
                    .foregroundStyle(statusIsError ? GlassTheme.statusRed : GlassTheme.statusGreen)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(
                        .regular.tint((statusIsError ? GlassTheme.statusRed : GlassTheme.statusGreen).opacity(0.18)),
                        in: .rect(cornerRadius: 18)
                    )
                }
            }
            .padding(.horizontal, GlassTheme.pagePadding)
            .padding(.vertical, GlassTheme.cardSpacing)
            .glassPage()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isRunning {
                        Button(L10n.t("log.disconnect", language), role: .destructive) {
                            runTask?.cancel()
                        }
                    } else {
                        Button(L10n.t("log.close", language)) { dismiss() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 12) {
                    if isRunning {
                        ProgressView()
                    } else if !logText.isEmpty {
                        Button {
                            UIPasteboard.general.string = logText
                            copiedLog = true
                        } label: {
                            Image(systemName: copiedLog ? "checkmark" : "doc.text")
                        }
                        .accessibilityLabel(copiedLog ? L10n.t("log.copiedLog", language) : L10n.t("log.copyLog", language))
                    }
                    if !isRunning, !links.isEmpty {
                        Button {
                            UIPasteboard.general.string = links.joined(separator: "\n")
                            copiedAll = true
                        } label: {
                            Image(systemName: copiedAll ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityLabel(copiedAll ? L10n.t("log.copiedAll", language) : L10n.t("log.copyAll", language))
                    }
                    }
                }
            }
            .interactiveDismissDisabled(isRunning)
            .sheet(isPresented: $showNodes) {
                RunLogView(server: server, title: L10n.t("log.viewNodes", language),
                           command: ForgeCommandBuilder.infoCommand(code: "all"))
            }
            .task {
                await start()
            }
            .onDisappear {
                runTask?.cancel()
            }
        }
    }

    private var logArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(logText.isEmpty ? L10n.t("log.preparing", language) : logText)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Color(red: 0.62, green: 1.0, blue: 0.72))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
                Color.clear
                    .frame(height: 1)
                    .id("logBottom")
            }
            .background(
                // 终端深色底日夜一致，亮绿字对比才稳（日间半透明黑会发灰）。
                RoundedRectangle(cornerRadius: GlassTheme.cardRadius, style: .continuous)
                    .fill(Color(red: 0.04, green: 0.05, blue: 0.09))
            )
            .onChange(of: logText) { _, _ in
                proxy.scrollTo("logBottom", anchor: .bottom)
            }
        }
    }

    private var linksArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tf("log.linksTitle", language, links.count))
                .font(.subheadline.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(links, id: \.self) { link in
                        Button {
                            UIPasteboard.general.string = link
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                                    .foregroundStyle(Color(red: 0.45, green: 0.75, blue: 1.0))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(LinkExtractor.annotate(link))
                                        .font(.caption.bold())
                                        .foregroundStyle(Color(red: 0.45, green: 0.75, blue: 1.0))
                                        .multilineTextAlignment(.leading)
                                    Text(link)
                                        .font(.system(.caption, design: .monospaced))
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .foregroundStyle(Color.white.opacity(0.92))
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // 实底卡（与日志区一致的深色）：双层玻璃
                        // （GlassEffectContainer + themedGlassCard）真机上
                        // 内容不渲染、卡片高度撑大，改实底保可读。
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(red: 0.04, green: 0.05, blue: 0.09))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                    }
                }
            }
            .frame(maxHeight: linksMaxHeight)
        }
    }

    private func start() async {
        backgroundKeeper.begin(name: "SSHRun")
        defer { backgroundKeeper.end() }
        // 凭据（密码/私钥双套+回退）由 SSHService 从 Keychain 读，没存会在日志里明说
        let stream = SSHService.run(server: server, command: command, secretToken: secretToken)
        let task = Task { @MainActor in
            var lastLinkExtract = ContinuousClock.now - .seconds(2)
            for await event in stream {
                switch event {
                case .log(let text):
                    logText += stripANSI(text)
                case .notice(let text):
                    logText += "[\(text)]\n"
                case .finished:
                    links = LinkExtractor.extract(from: logText)
                    isRunning = false
                    statusIsError = false
                    statusMessage = links.isEmpty
                        ? L10n.t("log.done", language)
                        : L10n.t("log.doneLinks", language)
                case .failed(let message, _, let exitCode):
                    isRunning = false
                    if AlreadyInstalledDetector.isAlreadyInstalled(log: logText, exitCode: exitCode) {
                        // 已装过是防重复的预期结果，不是故障：中性提示，
                        // 不红字误报，免得用户误卸载正常实例
                        alreadyExists = true
                        statusMessage = nil
                    } else {
                        statusIsError = true
                        statusMessage = message
                    }
                }
                // 链接提取扫全文，每块都跑是 O(n²)；节流到约 1 秒一次，结束时再全量提取
                if ContinuousClock.now - lastLinkExtract >= .seconds(1) {
                    lastLinkExtract = ContinuousClock.now
                    links = LinkExtractor.extract(from: logText)
                }
            }
            if isRunning {
                isRunning = false
            }
            links = LinkExtractor.extract(from: logText)
        }
        runTask = task
        await task.value
        // 点「断开」取消时循环直接退出，不会收到事件，这里兜底收尾
        if isRunning {
            isRunning = false
            if statusMessage == nil {
                statusIsError = true
                statusMessage = L10n.t("log.disconnected", language)
            }
        }
    }

    /// 去掉脚本输出里的 ANSI 颜色控制码，日志才看得清。
    private func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(
            of: "\u{1B}\\[[0-9;]*[A-Za-z]",
            with: "",
            options: .regularExpression
        )
    }
}
