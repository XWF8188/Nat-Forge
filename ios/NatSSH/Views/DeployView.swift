import SwiftUI
import UIKit

/// 一次 SSH 执行请求（部署 / 查看节点 / 卸载共用日志页）。
struct RunRequest: Identifiable {
    let id = UUID()
    let title: String
    let command: String
    /// Cloudflare Tunnel token：只在内存里传给日志页，用完即弃，
    /// 不进命令预览、不进日志、不存预设。
    var secretToken: String? = nil
}

/// 部署页：UDP/TCP 分组选协议 → 填参数（字段与站点生成器一致）→
/// 预览命令 → 二次确认 → SSH 执行。附带查看节点与卸载入口。
struct DeployView: View {
    let server: ServerProfile
    /// 与服务器列表共用标签栏滚动传感器：部署页上滑下滑滚动都缩长条、点长条展开
    var scrollSensor: TabBarScrollSensor
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @State private var loadedServerID: UUID?
    @State private var confirmResetParams = false

    @State private var config: ForgeConfig
    @State private var confirmDeploy = false
    @State private var showTokenAlert = false
    @State private var pendingToken = ""
    @State private var confirmUninstallAll = false
    @State private var confirmUninstallCurrent = false
    @State private var runRequest: RunRequest?
    @State private var copiedPreview = false
    @State private var errorMessage: String?
    @State private var presetCorrupt = false
    @State private var confirmResetPreset = false

    init(server: ServerProfile, scrollSensor: TabBarScrollSensor) {
        self.server = server
        self.scrollSensor = scrollSensor
        var loaded = ForgePresetStore.load(server: server)
        loaded.applyServerDefaultNames(serverName: server.displayName)
        loaded.fillGeneratedFields(for: loaded.selectedProtocol)
        _config = State(initialValue: loaded)
    }

    private var proto: ForgeProtocol { ForgeCatalog.protocol(id: config.selectedProtocol) }
    private var needsToken: Bool { proto.needsTunnelToken(config: config) }
    private var previewCommand: String {
        ForgeCommandBuilder.deployCommand(protocolID: config.selectedProtocol, config: config)
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: GlassTheme.cardSpacing) {
                if presetCorrupt {
                    GlassCard(shadow: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("本台部署预设数据损坏，坏键已停写保全，参数修改可能未保存。请先导出原始数据或重置坏键。",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(GlassTheme.statusRed)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 12) {
                                ShareLink(item: ForgePresetStore.corruptRawDataText(server: server)) {
                                    Label("导出原始数据", systemImage: "square.and.arrow.up")
                                }
                                Button("重置坏键", role: .destructive) {
                                    confirmResetPreset = true
                                }
                            }
                            .font(.footnote)
                        }
                    }
                }
                serverCard
                statusCard
                protocolCard
                formCard
                previewCard
                actionCard
                if let errorMessage {
                    GlassCard(shadow: false) {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .padding(.horizontal, GlassTheme.pagePadding)
            .padding(.vertical, GlassTheme.cardSpacing)
        }
        .tabBarScrollSensor(scrollSensor)
        .glassPage()
        .navigationTitle(server.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: config) { _, newValue in
            // 页面状态还没按本台服务器载入时不保存，防止复用的旧状态串写到新服务器
            guard loadedServerID == server.id else { return }
            if !ForgePresetStore.save(newValue, server: server) {
                presetCorrupt = true
                errorMessage = "预设数据损坏，本次参数修改未保存。请先导出原始数据或重置坏键。"
            }
        }
        .onDisappear {
            scrollSensor.reset(expanded: scrollSensor.expanded)
            guard loadedServerID == server.id else { return }
            _ = ForgePresetStore.save(config, server: server)
        }
        .onAppear {
            scrollSensor.reset(expanded: scrollSensor.expanded)
            // 每次进入都按本台服务器重新载入预设，绝不沿用上一台的页面状态
            var loaded = ForgePresetStore.load(server: server)
            loaded.applyServerDefaultNames(serverName: server.displayName)
            loaded.fillGeneratedFields(for: loaded.selectedProtocol)
            config = loaded
            presetCorrupt = ForgePresetStore.hasCorruption(server: server)
            loadedServerID = server.id
        }
        .fullScreenCover(item: $runRequest) { request in
            RunLogView(server: server, title: request.title,
                       command: request.command, secretToken: request.secretToken)
        }
        .confirmationDialog("重置损坏的预设键？", isPresented: $confirmResetPreset,
                            titleVisibility: .visible) {
            Button("重置坏键", role: .destructive) {
                ForgePresetStore.resetCorrupted(server: server)
                presetCorrupt = ForgePresetStore.hasCorruption(server: server)
                if !presetCorrupt { errorMessage = nil }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只清损坏的键解封，原始数据仍保留在备份中，好键不动。")
        }
        .confirmationDialog(L10n.t("deploy.resetTitle", language),
                            isPresented: $confirmResetParams, titleVisibility: .visible) {
            Button(L10n.t("deploy.resetButton", language), role: .destructive) {
                var fresh = ForgeConfig()
                fresh.applyServerDefaultNames(serverName: server.displayName)
                fresh.fillGeneratedFields(for: fresh.selectedProtocol)
                config = fresh
                errorMessage = nil
                copiedPreview = false
            }
            Button(L10n.t("deploy.cancel", language), role: .cancel) {}
        } message: {
            Text(L10n.t("deploy.resetMessage", language))
        }
        .confirmationDialog("确定要一键部署吗？", isPresented: $confirmDeploy, titleVisibility: .visible) {
            Button("部署 \(proto.name)") {
                if needsToken {
                    pendingToken = ""
                    showTokenAlert = true
                } else {
                    startDeploy(token: nil)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("服务器：\(server.displayName)（\(server.username)@\(server.host):\(server.port)）\n协议：\(proto.name)\n将 SSH 登录这台服务器执行预览里的安装命令。端口被占用或已有实例时脚本会停下报错，不会擅自换端口。")
        }
        .alert("输入 Cloudflare Tunnel token", isPresented: $showTokenAlert) {
            SecureField("粘贴 Tunnel token", text: $pendingToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("开始部署") {
                let token = pendingToken.trimmingCharacters(in: .whitespaces)
                pendingToken = ""
                if token.isEmpty {
                    errorMessage = "固定隧道需要 Cloudflare Tunnel token，未输入，已取消部署。"
                } else {
                    startDeploy(token: token)
                }
            }
            Button("取消", role: .cancel) { pendingToken = "" }
        } message: {
            Text("在 Cloudflare Zero Trust 后台建 Tunnel 时复制的那串。只在本次部署时通过加密通道送到服务器，不进命令、不进日志、不保存。")
        }
        .confirmationDialog("卸载当前协议？", isPresented: $confirmUninstallCurrent, titleVisibility: .visible) {
            Button("卸载 \(proto.name)", role: .destructive) {
                runRequest = RunRequest(
                    title: "卸载 \(proto.name)",
                    command: ForgeCommandBuilder.uninstallCommand(protocolID: proto.id)
                )
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("服务器：\(server.displayName)（\(server.host)）\n删除 \(proto.name) 的服务与文件。注意：MASQUE 删的是系统级 volto 路径（/etc/volto、/usr/local/bin/volto 与 volto 用户组），若这台机器的 volto 不是 Nat-Forge 装的也会一并删除。Cloudflare Tunnel 与 NAT 端口映射需去各自后台删。")
        }
        .confirmationDialog("卸载全部协议？", isPresented: $confirmUninstallAll, titleVisibility: .visible) {
            Button("全部卸载", role: .destructive) {
                runRequest = RunRequest(
                    title: "卸载全部协议",
                    command: ForgeCommandBuilder.uninstallCommand(protocolID: "all")
                )
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("服务器：\(server.displayName)（\(server.host)）\n删除全部七个协议的服务与文件，并一并清理旧版 Snell 残留（共 8 项）。MASQUE 删的是系统级 volto 路径（/etc/volto 等），非 Nat-Forge 装的 volto 也会一并删除。")
        }
    }

    // MARK: - 卡片

    private var serverCard: some View {
        GlassCard(shadow: false) {
            VStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(L10n.t("deploy.serverAddress", language))
                            .font(.headline)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        Text("\(server.username)@\(server.host):" + String(server.port))
                            .foregroundStyle(GlassTheme.readableSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .minimumScaleFactor(0.75)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("deploy.serverAddress", language))
                            .font(.headline)
                        Text("\(server.username)@\(server.host):" + String(server.port))
                            .foregroundStyle(GlassTheme.readableSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .minimumScaleFactor(0.75)
                    }
                }
                AdaptiveButtonPair(spacing: 8) {
                    NavigationLink {
                        AIChatView(preselectedServer: server, collapsesTabBar: true)
                    } label: {
                        Label(L10n.t("deploy.askAI", language), systemImage: "sparkles")
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(GlassTheme.accent)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.glass)
                    .tint(GlassTheme.accent)
                } second: {
                    NavigationLink {
                        TerminalView(fixedServer: server)
                    } label: {
                        Label(L10n.t("deploy.terminal", language), systemImage: "terminal")
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(GlassTheme.accent)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.glass)
                    .tint(GlassTheme.accent)
                }
            }
        }
    }

    private var statusCard: some View {
        GlassCard(title: L10n.t("deploy.serverStatus", language), shadow: false) {
            ServerStatusSection(server: server, detailed: true)
        }
    }

    private var protocolCard: some View {
        GlassCard(title: "选协议", shadow: false) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(ForgeProtocol.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.rawValue).font(.subheadline.bold())
                        Text(group.hint)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        GlassEffectContainer(spacing: 8) {
                            VStack(spacing: 8) {
                                ForEach(ForgeCatalog.protocols(in: group)) { item in
                                    protocolRow(item)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func protocolRow(_ item: ForgeProtocol) -> some View {
        let selected = item.id == config.selectedProtocol
        return Button {
            config.selectedProtocol = item.id
            config.fillGeneratedFields(for: item.id)
            errorMessage = nil
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? GlassTheme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(item.desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Text(item.transport)
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(GlassTheme.accent.opacity(selected ? 0.25 : 0.12)))
                    .foregroundStyle(GlassTheme.accent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassEffect(
            selected ? .regular.tint(GlassTheme.accent.opacity(0.18)).interactive() : .regular.interactive(),
            in: .rect(cornerRadius: 16)
        )
    }

    @ViewBuilder
    private var formCard: some View {
        GlassCard(title: "\(proto.name) 参数", shadow: false) {
            VStack(alignment: .leading, spacing: 10) {
                switch config.selectedProtocol {
                case "masque": masqueForm
                case "trusttunnel": trustTunnelForm
                case "hysteria2": hysteria2Form
                case "tuic": tuicForm
                case "vless": vlessForm
                case "vless-ws": vlessWSForm
                default: anyTLSForm
                }
            }
        }
    }

    private var previewCard: some View {
        GlassCard(
            title: "命令预览",
            footer: "参数与 Nat-Forge 站点生成器一致；执行形态为先下载到临时文件再运行（站点为管道执行）。命令里没有密码和 token：密码服务器自动生成，Tunnel token 部署时弹窗输入、隐藏送达。", shadow: false
        ) {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(previewCommand)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                }
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                )
                .foregroundStyle(Color(red: 0.62, green: 1.0, blue: 0.72))
                Button {
                    UIPasteboard.general.string = previewCommand
                    copiedPreview = true
                } label: {
                    Label(copiedPreview ? "已复制" : "复制命令", systemImage: "doc.on.doc")
                }
                .buttonStyle(.glass)
            }
        }
    }

    private var actionCard: some View {
        GlassCard(shadow: false) {
            VStack(spacing: 10) {
                Button {
                    if let problem = config.validationError(for: config.selectedProtocol) {
                        errorMessage = problem
                    } else {
                        errorMessage = nil
                        confirmDeploy = true
                    }
                } label: {
                    Label("一键部署 \(proto.name)", systemImage: "bolt.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)

                HStack(spacing: 10) {
                    Menu {
                        Button("全部协议") {
                            runRequest = RunRequest(
                                title: "查看节点信息",
                                command: ForgeCommandBuilder.infoCommand(code: "all")
                            )
                        }
                        Button("只看 \(proto.name)") {
                            runRequest = RunRequest(
                                title: "查看 \(proto.name) 节点",
                                command: ForgeCommandBuilder.infoCommand(code: proto.id)
                            )
                        }
                    } label: {
                        Label("查看节点", systemImage: "list.bullet.rectangle")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)

                    Menu {
                        Button("卸载 \(proto.name)", role: .destructive) {
                            confirmUninstallCurrent = true
                        }
                        Button("卸载全部协议", role: .destructive) {
                            confirmUninstallAll = true
                        }
                    } label: {
                        Label("卸载", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .foregroundStyle(.red)
                }
                Button(role: .destructive) {
                    confirmResetParams = true
                } label: {
                    Label(L10n.t("deploy.resetButton", language), systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glass)
                Text("查看节点会打印这台机器已装协议的客户端配置（含密码，只存在服务器本机，别外发）。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func startDeploy(token: String?) {
        runRequest = RunRequest(
            title: "部署 \(proto.name)",
            command: previewCommand,
            secretToken: token
        )
    }

    // MARK: - 表单字段（与站点表单一一对应）

    private func field(_ label: String, text: Binding<String>, hint: String? = nil,
                       keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline)
            TextField(label, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .glassField()
            if let hint {
                Text(hint).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// 带「生成」置换按钮的字段（样式与 ArgoSSH 的 UUID 生成一致）：
    /// 点一下随机生成新值填入，字段为空时同样生成。
    private func regeneratingField(_ label: String, text: Binding<String>, hint: String? = nil,
                                   regenerate: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline)
            HStack(spacing: 10) {
                TextField(label, text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                    .glassField()
                Button("生成") { regenerate() }
                    .buttonStyle(.glass)
            }
            if let hint {
                Text(hint).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var masqueForm: some View {
        Group {
            field("节点名称", text: $config.masque.name, hint: "Surge 里显示的策略名。留空或旧默认名会自动用「服务器名-协议名」；已部署节点改名需卸载重装。")
            field("MASQUE 用户名", text: $config.masque.username, hint: "密码由服务器自动生成，装完打印。")
            field("UDP 公网端口", text: $config.masque.publicPort,
                  hint: "Surge 连的端口。NAT 小鸡填商家面板映射的外侧 UDP 端口。", keyboard: .numberPad)
            field("UDP 内部端口", text: $config.masque.internalPort,
                  hint: "volto 实际监听端口。无 NAT 时与公网端口相同；NAT 时填映射的内侧端口。", keyboard: .numberPad)
            field("服务器公网 IP / 域名（可选）", text: $config.masque.serverHost,
                  hint: "留空则用安装器探测到的 IP。NAT 机器探测到的可能是内网地址，建议填商家面板给的公网 IP。")
        }
    }

    private var trustTunnelForm: some View {
        Group {
            field("节点名称", text: $config.trusttunnel.name, hint: "Surge / 官方 App 里显示的名字。留空或旧默认名会自动用「服务器名-协议名」；已部署节点改名需卸载重装。")
            field("TrustTunnel 用户名", text: $config.trusttunnel.username, hint: "密码由服务器自动生成，装完打印。")
            field("公网端口（TCP+UDP）", text: $config.trusttunnel.publicPort,
                  hint: "客户端连的端口。NAT 小鸡填商家面板映射的外侧端口，TCP 与 UDP 两个映射都要建。", keyboard: .numberPad)
            field("内部端口（TCP+UDP）", text: $config.trusttunnel.internalPort,
                  hint: "endpoint 实际监听端口。无 NAT 时与公网端口相同；NAT 时填映射的内侧端口。", keyboard: .numberPad)
            field("服务器公网 IP / 域名（可选）", text: $config.trusttunnel.serverHost,
                  hint: "填了会一并导出官方 tt:// 深链；NAT 机器建议填商家面板给的公网 IP。")
        }
    }

    private var hysteria2Form: some View {
        Group {
            field("节点名称", text: $config.hysteria2.name, hint: "Surge 里显示的策略名；密码服务器自动生成。留空或旧默认名会自动用「服务器名-协议名」；已部署节点改名需卸载重装。")
            VStack(alignment: .leading, spacing: 4) {
                Text("端口模式").font(.subheadline)
                Picker("端口模式", selection: $config.hysteria2.mode) {
                    Text("单端口（默认，NAT 小鸡用这个）").tag("single")
                    Text("端口跳跃（每 30 秒换端口，需整段 UDP）").tag("hop")
                }
                .pickerStyle(.menu)
                .glassField()
                Text("跳跃需要一整段 UDP 端口直达服务器；NAT 小鸡通常只有单个映射，只能单端口。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if config.hysteria2.mode == "hop" {
                field("UDP 公网端口段", text: $config.hysteria2.publicRange,
                      hint: "客户端每 30 秒在段内换端口。独立 IP 需在防火墙放行整段 UDP。")
                field("UDP 内部端口段", text: $config.hysteria2.internalRange,
                      hint: "服务端监听的端口段，与公网段等长；无 NAT 时两者相同。需系统有 nftables/iptables。")
            } else {
                field("UDP 公网端口", text: $config.hysteria2.publicPort,
                      hint: "客户端连的端口。NAT 小鸡填商家面板映射的外侧 UDP 端口。", keyboard: .numberPad)
                field("UDP 内部端口", text: $config.hysteria2.internalPort,
                      hint: "服务端监听端口。无 NAT 与公网相同；NAT 填映射的内侧端口。", keyboard: .numberPad)
            }
            field("服务器公网 IP / 域名（可选）", text: $config.hysteria2.serverHost,
                  hint: "NAT 机器建议填商家面板给的公网 IP。")
            VStack(alignment: .leading, spacing: 4) {
                Text("混淆 obfs（可选）").font(.subheadline)
                Picker("混淆 obfs", selection: $config.hysteria2.obfs) {
                    Text("不开（默认，兼容性最好）").tag("")
                    Text("salamander（QUIC 被封时用）").tag("salamander")
                }
                .pickerStyle(.menu)
                .glassField()
                Text("开了就不再是标准 HTTP/3 形态；密码自动生成并带进客户端配置。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var tuicForm: some View {
        Group {
            field("节点名称", text: $config.tuic.name, hint: "Surge 里显示的策略名；UUID 与密码服务器自动生成。留空或旧默认名会自动用「服务器名-协议名」；已部署节点改名需卸载重装。")
            field("服务器公网 IP / 域名（可选）", text: $config.tuic.serverHost,
                  hint: "NAT 机器建议填商家面板给的公网 IP。")
            field("UDP 公网端口", text: $config.tuic.publicPort,
                  hint: "客户端连的端口。NAT 小鸡填商家面板映射的外侧 UDP 端口，只需一个 UDP 映射。", keyboard: .numberPad)
            field("UDP 内部端口", text: $config.tuic.internalPort,
                  hint: "服务端监听端口。无 NAT 与公网相同；NAT 填映射的内侧端口。", keyboard: .numberPad)
            Text("TUIC v5 证书为自签+指纹 pin，不用 skip-cert-verify；另输出 tuic:// / Clash / sing-box 配置。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var vlessForm: some View {
        Group {
            field("节点名称", text: $config.vless.name, hint: "客户端里显示的名字，自己起。留空或旧默认名会自动用「服务器名-协议名」；已部署节点改名需卸载重装。")
            field("隧道域名", text: $config.vless.domain,
                  hint: "先在 Cloudflare Zero Trust 建 Tunnel 并绑定这个主机名，ingress 指向 http://127.0.0.1:内部端口。")
            field("Xray 内部端口", text: $config.vless.internalPort,
                  hint: "只监听 127.0.0.1，选没被占用的；须与 Cloudflare ingress 端口一致。NAT 机器不用做端口映射。", keyboard: .numberPad)
            regeneratingField("XHTTP 路径（留空自动生成）", text: $config.vless.path,
                  hint: "生成后会显示在命令里，客户端配置自动带上。") {
                config.vless.path = "/xhttp-" + ForgeCommandBuilder.randomHex(bytes: 8)
            }
            regeneratingField("UUID（留空自动生成）", text: $config.vless.uuid,
                  hint: "启用 VLESS Encryption（enc）；Tunnel token 部署时弹窗输入。") {
                config.vless.uuid = UUID().uuidString.lowercased()
            }
        }
    }

    private var vlessWSForm: some View {
        Group {
            field("节点名称", text: $config.vlessWS.name, hint: "客户端里显示的名字，自己起。留空或旧默认名会自动用「服务器名-协议名」；已部署节点改名需卸载重装。")
            VStack(alignment: .leading, spacing: 4) {
                Text("隧道模式").font(.subheadline)
                Picker("隧道模式", selection: $config.vlessWS.mode) {
                    Text("固定隧道（自有域名，长期用）").tag("fixed")
                    Text("临时隧道（免账号，域名重启会变）").tag("quick")
                }
                .pickerStyle(.menu)
                .glassField()
                Text("固定需 CF 账号+域名；临时免账号，域名重启会变。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if config.vlessWS.mode == "fixed" {
                field("隧道域名", text: $config.vlessWS.domain,
                      hint: "CF Zero Trust 建 Tunnel 绑定此主机名，ingress 指向内部端口。")
            }
            field("Xray 内部端口", text: $config.vlessWS.internalPort,
                  hint: "只监听 127.0.0.1，可自定义；固定模式须与 ingress 端口一致，临时模式随意。", keyboard: .numberPad)
            regeneratingField("WS 路径（留空自动生成）", text: $config.vlessWS.path,
                  hint: "生成后显示在命令里，客户端配置自动带上。") {
                config.vlessWS.path = "/ws-" + ForgeCommandBuilder.randomHex(bytes: 8)
            }
            regeneratingField("UUID（留空自动生成）", text: $config.vlessWS.uuid,
                  hint: "启用 VLESS Encryption（enc）；Tunnel token 部署时弹窗输入。") {
                config.vlessWS.uuid = UUID().uuidString.lowercased()
            }
        }
    }

    private var anyTLSForm: some View {
        Group {
            field("节点名称", text: $config.anytls.name, hint: "Surge 里显示的策略名；密码服务器自动生成。留空或旧默认名会自动用「服务器名-协议名」；已部署节点改名需卸载重装。")
            field("服务器公网 IP / 域名（可选）", text: $config.anytls.serverHost,
                  hint: "NAT 机器建议填商家面板给的公网 IP。")
            field("TCP 公网端口", text: $config.anytls.publicPort,
                  hint: "客户端连的端口。NAT 小鸡填商家面板映射的外侧 TCP 端口，只需一个 TCP 映射。", keyboard: .numberPad)
            field("TCP 内部端口", text: $config.anytls.internalPort,
                  hint: "服务端监听端口。无 NAT 与公网相同；NAT 填映射的内侧端口。", keyboard: .numberPad)
            Text("注意：AnyTLS 服务端自带自签证书且每次重启指纹变化，客户端只能 skip-cert-verify（不验证服务端身份，有中间人风险）；密码在本机进程参数里 ps 可见。介意请用其他协议。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
