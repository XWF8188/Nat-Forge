import SwiftUI
import UIKit

/// SSH 执行页：实时日志滚动显示，装完/查完提取节点配置行供复制。
/// 日志区是深色玻璃，可读性优先；配置行玻璃化。
struct RunLogView: View {
    let server: ServerProfile
    let request: RunRequest

    @Environment(\.dismiss) private var dismiss

    @State private var logText: String = ""
    @State private var isRunning = true
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var links: [String] = []
    @State private var runTask: Task<Void, Never>?
    @State private var copiedAll = false

    var body: some View {
        NavigationStack {
            VStack(spacing: GlassTheme.cardSpacing) {
                logArea
                if !links.isEmpty {
                    linksArea
                }
                if let statusMessage {
                    Label(
                        statusMessage,
                        systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .font(.footnote)
                    .foregroundStyle(statusIsError ? .red : .green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(
                        .regular.tint((statusIsError ? Color.red : Color.green).opacity(0.18)),
                        in: .rect(cornerRadius: 18)
                    )
                }
            }
            .padding(.horizontal, GlassTheme.pagePadding)
            .padding(.vertical, GlassTheme.cardSpacing)
            .glassPage()
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isRunning {
                        Button("断开", role: .destructive) {
                            runTask?.cancel()
                        }
                    } else {
                        Button("关闭") { dismiss() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if isRunning {
                        ProgressView()
                    } else if !links.isEmpty {
                        Button(copiedAll ? "已复制全部" : "复制全部配置") {
                            UIPasteboard.general.string = links.joined(separator: "\n")
                            copiedAll = true
                        }
                    }
                }
            }
            .interactiveDismissDisabled(isRunning)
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
                Text(logText.isEmpty ? "准备中…" : logText)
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
                RoundedRectangle(cornerRadius: GlassTheme.cardRadius, style: .continuous)
                    .fill(Color.black.opacity(0.55))
            )
            .glassEffect(.regular, in: .rect(cornerRadius: GlassTheme.cardRadius))
            .onChange(of: logText) { _, _ in
                proxy.scrollTo("logBottom", anchor: .bottom)
            }
        }
    }

    private var linksArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("节点配置（\(links.count) 条，点一条复制）")
                .font(.subheadline.bold())
            ScrollView {
                GlassEffectContainer(spacing: 8) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(links, id: \.self) { link in
                            Button {
                                UIPasteboard.general.string = link
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "doc.on.doc")
                                        .font(.caption)
                                        .foregroundStyle(GlassTheme.accent)
                                    Text(link)
                                        .font(.system(.caption, design: .monospaced))
                                        .multilineTextAlignment(.leading)
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
                        }
                    }
                }
            }
            .frame(maxHeight: 190)
        }
    }

    private func start() async {
        guard let password = KeychainStore.password(for: server.id), !password.isEmpty else {
            isRunning = false
            statusIsError = true
            statusMessage = "这台服务器还没存密码。回服务器列表点编辑按钮，把 SSH 密码填上再来。"
            return
        }

        let stream = SSHService.run(
            server: server,
            password: password,
            command: request.command,
            secretToken: request.secretToken
        )
        let task = Task { @MainActor in
            for await event in stream {
                switch event {
                case .log(let text):
                    logText += stripANSI(text)
                case .notice(let text):
                    logText += "[\(text)]\n"
                case .finished:
                    isRunning = false
                    statusIsError = false
                    statusMessage = links.isEmpty
                        ? "执行完成。"
                        : "执行完成。节点配置在上面，点一条复制，或点右上角复制全部。"
                case .failed(let message):
                    isRunning = false
                    statusIsError = true
                    statusMessage = message
                }
                links = NodeLineExtractor.extract(from: logText)
                if !isRunning, !statusIsError {
                    statusMessage = links.isEmpty
                        ? "执行完成。"
                        : "执行完成。节点配置在上面，点一条复制，或点右上角复制全部。"
                }
            }
            if isRunning {
                isRunning = false
            }
            links = NodeLineExtractor.extract(from: logText)
        }
        runTask = task
        await task.value
        // 点「断开」取消时循环直接退出，不会收到事件，这里兜底收尾
        if isRunning {
            isRunning = false
            if statusMessage == nil {
                statusIsError = true
                statusMessage = "已断开。注意：服务器上的脚本可能还在继续跑，断开只是关掉这边的连接。"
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

/// 从安装/查看输出里提取可直接导入客户端的配置行：
/// 分享链接（vless://、tuic://、hysteria2://、anytls://、tt://）
/// 与 Surge 策略行（形如 名称 = masque, ...）。
enum NodeLineExtractor {
    private static let linkSchemes = ["vless://", "tuic://", "hysteria2://", "hy2://", "anytls://", "tt://"]
    private static let surgeTypes = [
        "masque", "trust-tunnel", "hysteria2", "tuic-v5", "vless", "anytls",
    ]

    static func extract(from log: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for rawLine in log.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let isLink = linkSchemes.contains { line.contains($0) }
            let isSurgeLine = surgeTypes.contains { line.contains(" = \($0),") || line.contains("=\($0),") }
            guard isLink || isSurgeLine else { continue }
            // 链接行只取链接本身（去掉行首说明文字）
            var candidate = line
            if isLink, let scheme = linkSchemes.first(where: { line.contains($0) }),
               let range = line.range(of: scheme) {
                candidate = String(line[range.lowerBound...])
                    .split(separator: " ").first.map(String.init) ?? line
                // 过滤空地址：scheme 后没有主机/凭据内容的候选不要
                // （如单独一行的 tt://、hysteria2://、anytls://）
                guard isUsableLink(candidate, scheme: scheme) else { continue }
            }
            if seen.insert(candidate).inserted {
                result.append(candidate)
            }
        }
        return result
    }

    /// scheme 后须有实际内容：含字母数字，且带 @（凭据）、.（主机）
    /// 或 ? 后有参数（如 tt://?AAEC... 深链）。
    static func isUsableLink(_ candidate: String, scheme: String) -> Bool {
        let rest = String(candidate.dropFirst(scheme.count))
        guard rest.count >= 4, rest.contains(where: { $0.isLetter || $0.isNumber }) else {
            return false
        }
        if rest.contains("@") || rest.contains(".") { return true }
        if let q = rest.firstIndex(of: "?") {
            return rest[rest.index(after: q)...].contains { $0.isLetter || $0.isNumber }
        }
        return false
    }
}
