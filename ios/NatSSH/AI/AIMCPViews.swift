import SwiftUI

// MARK: - MCP 服务器管理（设置页 AI 区）

struct AIMCPServersView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @State private var editing: AIMCPServerConfig?
    @State private var isAdding = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: GlassTheme.cardSpacing) {
                GlassCard {
                    Text(L10n.t("mcpv.intro", language))
                        .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if ai.mcpServers.isEmpty {
                    GlassCard {
                        Text(L10n.t("mcpv.empty", language))
                            .foregroundStyle(GlassTheme.readableSecondary)
                    }
                }
                ForEach(ai.mcpServers) { server in
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .foregroundStyle(server.isEnabled
                                                     ? GlassTheme.accent
                                                     : GlassTheme.readableSecondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(server.name).font(.headline)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(verbatim: server.url)
                                        .font(.caption)
                                        .foregroundStyle(GlassTheme.readableSecondary)
                                        .lineLimit(1).truncationMode(.middle)
                                        .minimumScaleFactor(0.85)
                                    if AIMCPValidation.usesPrivateHTTP(url: server.url) {
                                        Text(L10n.t("mcpv.privateHttpBadge", language))
                                            .font(.caption2)
                                            .foregroundStyle(GlassTheme.statusOrange)
                                    }
                                    Text(L10n.t(server.isEnabled ? "mcpv.enabledState" : "mcpv.disabledState", language))
                                        .font(.caption2)
                                        .foregroundStyle(GlassTheme.readableSecondary)
                                    if let short = server.toolFingerprintShort {
                                        Text(L10n.tf("mcpv.fingerprintConfirmed", language, short, server.toolNames?.count ?? 0))
                                            .font(.caption2)
                                            .foregroundStyle(GlassTheme.readableSecondary)
                                    } else {
                                        Text(L10n.t("mcpv.fingerprintNone", language))
                                            .font(.caption2)
                                            .foregroundStyle(GlassTheme.readableSecondary)
                                    }
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { server.isEnabled },
                                    set: { ai.setMCPServerEnabled(server, enabled: $0) }
                                ))
                                .labelsHidden()
                                .tint(GlassTheme.accent)
                                Button { editing = server } label: {
                                    Image(systemName: "square.and.pencil")
                                }
                                .buttonStyle(.glass)
                                .accessibilityLabel(L10n.t("mcpv.editServer", language))
                            }
                            if server.hasPendingToolList {
                                AIMCPToolListChangeWarning(server: server)
                            }
                        }
                    }
                }
                Text(L10n.t("mcpv.footerNote", language))
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, GlassTheme.pagePadding)
            .padding(.vertical, GlassTheme.cardSpacing)
        }
        .glassPage()
        .navigationTitle(L10n.t("settings.mcp", language))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isAdding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel(L10n.t("mcpv.addServer", language))
            }
        }
        .sheet(isPresented: $isAdding) {
            AIMCPServerEditView(
                server: AIMCPServerConfig(name: "", url: "https://"), isNew: true,
                initialToken: "")
        }
        .sheet(item: $editing) { server in
            // 已存令牌直接传进编辑页初始值，不靠 onAppear 回填（回填时机
            // 不可靠时令牌框为空、测试误用空令牌、保存还会覆盖已存令牌）。
            AIMCPServerEditView(server: server, isNew: false,
                                initialToken: ai.mcpToken(for: server))
        }
    }
}

/// 工具清单变化警告：新旧工具名对照 + 接受/拒绝。确认前该服务器工具不放行。
struct AIMCPToolListChangeWarning: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    let server: AIMCPServerConfig

    private func namesText(_ names: [String]?) -> String {
        guard let names, !names.isEmpty else { return L10n.t("mcpv.noTools", language) }
        return names.joined(separator: L10n.t("mcpv.listSeparator", language))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L10n.t("mcpv.listChangedTitle", language),
                  systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.bold())
                .foregroundStyle(GlassTheme.statusRed)
            Text(L10n.tf("mcpv.confirmedList", language, server.toolFingerprintShort ?? L10n.t("mcpv.notRecorded", language), namesText(server.toolNames)))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            Text(L10n.tf("mcpv.newList", language, server.pendingToolFingerprint.map { AIMCPToolFingerprint.short($0) } ?? "—", namesText(server.pendingToolNames)))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            Text(L10n.t("mcpv.listChangedNote", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            AdaptiveButtonPair(spacing: 8) {
                Button { ai.acceptPendingMCPTools(server) } label: {
                    Text(L10n.t("mcpv.acceptList", language))
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.glass)
            } second: {
                Button(role: .destructive) {
                    ai.rejectPendingMCPTools(server, disable: true)
                } label: {
                    Text(L10n.t("mcpv.rejectDisable", language))
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AIMCPServerEditView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @Environment(\.dismiss) private var dismiss
    @State var server: AIMCPServerConfig
    @AppStorage("deleteProtection.mcp") private var protectMCP = false
    let isNew: Bool
    @State private var token: String
    /// 用户是否真编辑过令牌框（手动输入/清空、改地址自动清空都算）。
    /// 没编辑过时框里为空不删已存令牌：测试用已存令牌、保存不覆盖。
    @State private var tokenEdited = false
    @State private var showToken = false
    @State private var status: String?
    @State private var statusIsError = false
    @State private var busy = false
    @State private var confirmDelete = false
    /// 打开编辑页时的地址：地址一改就清空已加载令牌（令牌只属于原确切地址）。
    @State private var originalURL: String
    @State private var tokenClearedNotice = false

    init(server: AIMCPServerConfig, isNew: Bool, initialToken: String) {
        _server = State(initialValue: server)
        self.isNew = isNew
        _token = State(initialValue: initialToken)
        _originalURL = State(initialValue: server.url)
    }

    /// Keychain 里现存令牌（新服务器为 ""）。
    private var storedToken: String { isNew ? "" : ai.mcpToken(for: server) }

    /// 测试连接实际用的令牌：没编辑过令牌框且框里为空时用已存令牌。
    private var effectiveToken: String {
        AIMCPTokenEditLogic.effectiveToken(field: token, stored: storedToken,
                                           fieldEdited: tokenEdited)
    }

    /// 库里现存配置（指纹/pending 以库里为准，编辑页快照可能已过期）。
    private var storedServer: AIMCPServerConfig? {
        ai.mcpServers.first { $0.id == server.id }
    }

    private var validationError: String? {
        AIMCPValidation.error(name: server.name, url: server.url,
                              existing: ai.mcpServers, excludingID: server.id)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    GlassCard(title: L10n.t("settings.mcp", language)) {
                        VStack(spacing: 10) {
                            TextField(L10n.t("mcpv.namePlaceholder", language), text: $server.name)
                                .glassField()
                            Text(L10n.t("mcpv.nameNote", language))
                                .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            TextField(L10n.t("mcpv.urlPlaceholder", language),
                                      text: $server.url)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .glassField()
                                .onChange(of: server.url) { _, newURL in
                                    // 令牌只属于原确切地址：地址一改就清空已加载令牌
                                    if newURL != originalURL, !token.isEmpty {
                                        token = ""
                                        tokenClearedNotice = true
                                    }
                                }
                            Text(L10n.t("mcpv.urlNote", language))
                                .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if AIMCPValidation.usesPrivateHTTP(url: server.url) {
                                Label(L10n.t("mcpv.privateHttpWarning", language),
                                      systemImage: "exclamationmark.triangle")
                                    .font(.footnote).foregroundStyle(GlassTheme.statusOrange)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            HStack(spacing: 8) {
                                if showToken {
                                    TextField(L10n.t("mcpv.tokenPlaceholder", language), text: $token)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .glassField()
                                } else {
                                    SecureField(L10n.t("mcpv.tokenPlaceholder", language), text: $token)
                                        .glassField()
                                }
                                Button { showToken.toggle() } label: {
                                    Image(systemName: showToken ? "eye.slash" : "eye")
                                }
                                .buttonStyle(.glass)
                                .accessibilityLabel(L10n.t(showToken ? "mcpv.hideToken" : "mcpv.showToken", language))
                            }
                            .onChange(of: token) { _, newValue in
                                // 回填已存令牌（值与已存一致）不算用户编辑
                                if newValue != storedToken { tokenEdited = true }
                            }
                            if !isNew, !storedToken.isEmpty, !tokenEdited {
                                Text(L10n.t("mcpv.tokenLoadedNote", language))
                                    .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if tokenClearedNotice {
                                Label(L10n.t("mcpv.tokenClearedWarning", language),
                                      systemImage: "exclamationmark.triangle")
                                    .font(.footnote).foregroundStyle(GlassTheme.statusRed)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Text(L10n.t("mcpv.tokenNote", language))
                                .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            AdaptiveToggle(L10n.t("mcpv.enableToggle", language), isOn: $server.isEnabled)
                                .tint(GlassTheme.accent)
                            Text(L10n.t("mcpv.disableNote", language))
                                .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if let stored = storedServer {
                        GlassCard(title: L10n.t("mcpv.fingerprintCard", language)) {
                            VStack(alignment: .leading, spacing: 8) {
                                if let short = stored.toolFingerprintShort {
                                    Text(L10n.tf("mcpv.fingerprintDetail", language, short, stored.toolNames?.count ?? 0, (stored.toolNames ?? []).joined(separator: L10n.t("mcpv.listSeparator", language))))
                                        .font(.footnote)
                                        .foregroundStyle(GlassTheme.readableSecondary)
                                } else {
                                    Text(L10n.t("mcpv.fingerprintNoneNote", language))
                                        .font(.footnote)
                                        .foregroundStyle(GlassTheme.readableSecondary)
                                }
                                if stored.hasPendingToolList {
                                    AIMCPToolListChangeWarning(server: stored)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    GlassCard(title: L10n.t("aiset.testConnection", language)) {
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                Task { await test() }
                            } label: {
                                Label(L10n.t("aiset.testConnection", language),
                                      systemImage: "bolt.horizontal.circle")
                                    .lineLimit(2).minimumScaleFactor(0.85)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.glass)
                            .disabled(busy || validationError != nil)
                            Text(L10n.t("mcpv.testNote", language))
                                .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                            if busy { ProgressView() }
                            if let status {
                                Text(status)
                                    .font(.footnote)
                                    .foregroundStyle(statusIsError
                                                     ? GlassTheme.statusRed
                                                     : GlassTheme.readableSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    if let error = validationError {
                        GlassCard {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(GlassTheme.statusRed)
                        }
                    }
                    if !isNew {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label(L10n.t("mcpv.deleteServer", language), systemImage: "trash")
                                .lineLimit(2).minimumScaleFactor(0.85)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .disabled(protectMCP)
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(isNew ? L10n.t("mcpv.addServer", language)
                                   : (server.name.isEmpty ? L10n.t("settings.mcp", language) : server.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("common.cancel", language)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("common.save", language)) { save() }
                        .disabled(validationError != nil)
                }
            }
            .confirmationDialog(L10n.t("mcpv.deleteTitle", language), isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button(L10n.t("common.delete", language), role: .destructive) {
                    ai.deleteMCPServer(server)
                    dismiss()
                }
                Button(L10n.t("common.cancel", language), role: .cancel) {}
            } message: {
                Text(L10n.t("mcpv.deleteBody", language))
            }
            .onAppear {
                // 兜底回填：初始值没带上已存令牌时补一次（不算用户编辑，
                // 保存仍走「未编辑不覆盖」规则）。
                if token.isEmpty, !tokenEdited {
                    let stored = storedToken
                    if !stored.isEmpty {
                        token = stored
                        tokenEdited = false
                    }
                }
            }
        }
    }

    private func test() async {
        busy = true
        defer { busy = false }
        var candidate = server
        candidate.name = server.name.trimmingCharacters(in: .whitespaces)
        candidate.url = server.url.trimmingCharacters(in: .whitespaces)
        do {
            let tools = try await ai.testMCPServer(candidate, token: effectiveToken)
            statusIsError = false
            status = tools.isEmpty
                ? L10n.t("mcpv.testOkEmpty", language)
                : L10n.tf("mcpv.testOk", language, tools.count,
                          tools.map(\.name).joined(
                              separator: L10n.t("mcpv.listSeparator", language)))
            if storedServer?.hasPendingToolList == true {
                statusIsError = true
                status = (status ?? "") + L10n.t("mcpv.testMismatchSuffix", language)
            }
        } catch {
            statusIsError = true
            status = L10n.tf("mcpv.testFailed", language, error.localizedDescription)
        }
    }

    private func save() {
        if let error = ai.upsertMCPServer(server) {
            statusIsError = true
            status = error
            return
        }
        // 没编辑过令牌框且框里为空时不动 Keychain，防空值覆盖已存令牌；
        // 用户真清空过（tokenEdited）才按空保存=删除令牌。
        if let toPersist = AIMCPTokenEditLogic.tokenToPersist(
            field: token, stored: storedToken, fieldEdited: tokenEdited) {
            ai.setMCPToken(toPersist, for: server)
        }
        dismiss()
    }
}
