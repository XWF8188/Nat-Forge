import SwiftUI

struct ServerListView: View {
    var scrollSensor: TabBarScrollSensor
    @EnvironmentObject private var store: ServerStore
    @AppStorage("appearance") private var appearance: AppearanceMode = .system
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @State private var editingServer: ServerProfile?
    @State private var isAdding = false
    @State private var pendingDelete: ServerProfile?
    @State private var isReordering = false
    @State private var confirmResetCorrupt = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    if store.corruptionBlocked {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("服务器数据损坏，已停写保全原始数据。新增/修改/删除不会保存，请先导出原始数据或重置。",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(GlassTheme.statusRed)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 12) {
                                ShareLink(item: store.corruptRawDataText()) {
                                    Label("导出原始数据", systemImage: "square.and.arrow.up")
                                }
                                Button("重置服务器表", role: .destructive) {
                                    confirmResetCorrupt = true
                                }
                            }
                            .font(.footnote)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .themedGlassCard(cornerRadius: 16, shadow: false)
                    }
                    if store.servers.isEmpty {
                        emptyState
                            .padding(.top, 32)
                    } else {
                        LazyVStack(spacing: GlassTheme.cardSpacing) {
                            ForEach(store.servers) { server in
                                serverRow(server)
                            }
                        }
                    }
                }
            }
            .tabBarScrollSensor(scrollSensor)
            .padding(.horizontal, GlassTheme.pagePadding)
            .padding(.vertical, GlassTheme.cardSpacing)
            .glassPage()
            .navigationTitle("NatSSH")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker(L10n.t("settings.displayMode", language), selection: $appearance) {
                            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                                Label(L10n.t("appearance.\(mode.rawValue)", language),
                                      systemImage: mode.icon).tag(mode)
                            }
                        }
                    } label: {
                        Image(systemName: appearance.icon)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        withAnimation { isReordering.toggle() }
                    } label: {
                        Image(systemName: isReordering ? "checkmark" : "arrow.up.arrow.down")
                    }
                    .accessibilityLabel(L10n.t(isReordering ? "servers.sortDone" : "servers.sort", language))
                    .disabled(store.servers.count < 2)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isAdding = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .alert("未保存", isPresented: Binding(
                get: { store.unsavedNotice != nil },
                set: { if !$0 { store.unsavedNotice = nil } }
            )) {
                Button("知道了", role: .cancel) { store.unsavedNotice = nil }
            } message: {
                Text(store.unsavedNotice ?? "")
            }
            .confirmationDialog("重置服务器表？", isPresented: $confirmResetCorrupt,
                                titleVisibility: .visible) {
                Button("重置", role: .destructive) { store.resetCorruptedServers() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清损坏的当前数据解封，原始数据仍保留在备份中。重置后服务器列表为空，需重新添加。")
            }
            .sheet(isPresented: $isAdding) {
                ServerEditView(server: ServerProfile(), isNew: true)
            }
            .sheet(item: $editingServer) { server in
                ServerEditView(server: server, isNew: false)
            }
            .confirmationDialog(
                L10n.t("servers.deleteTitle", language),
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(L10n.t("common.delete", language), role: .destructive) {
                    if let server = pendingDelete {
                        store.delete(server)
                        ForgePresetStore.delete(server: server)
                    }
                    pendingDelete = nil
                }
                Button(L10n.t("common.cancel", language), role: .cancel) { pendingDelete = nil }
            } message: {
                Text(L10n.t("servers.deleteMsg", language))
            }
        }
    }

    private var emptyState: some View {
        GlassCard {
            VStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.largeTitle)
                    .foregroundStyle(GlassTheme.accent)
                Text(L10n.t("servers.empty", language))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.t("servers.emptyHint", language))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    private func serverRow(_ server: ServerProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                NavigationLink {
                    DeployView(server: server, scrollSensor: scrollSensor).id(server.id)  // 每台独立页面状态，防止串台
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "server.rack")
                            .font(.title3)
                            .foregroundStyle(GlassTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.displayName)
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(.primary)
                            Text(verbatim: "\(server.username)@\(server.host):\(server.port)")
                                .font(.subheadline)
                                .foregroundStyle(GlassTheme.readableSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .minimumScaleFactor(0.75)
                                .allowsTightening(true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.bold())
                            .foregroundStyle(GlassTheme.readableSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isReordering {
                    let index = store.servers.firstIndex(where: { $0.id == server.id }) ?? 0
                    Button {
                        withAnimation { store.move(server, by: -1) }
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.glass)
                    .disabled(index == 0)
                    .accessibilityLabel(L10n.t("servers.moveUp", language))
                    Button {
                        withAnimation { store.move(server, by: 1) }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.glass)
                    .disabled(index == store.servers.count - 1)
                    .accessibilityLabel(L10n.t("servers.moveDown", language))
                }

                Button {
                    editingServer = server
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.glass)
                .accessibilityLabel(L10n.t("servers.edit", language))

                Button(role: .destructive) {
                    pendingDelete = server
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(GlassTheme.statusRed)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(L10n.t("servers.delete", language))
            }

            GlassDivider()

            ServerStatusSection(server: server)
        }
        .padding(GlassTheme.cardPadding)
        .themedGlassCard(cornerRadius: GlassTheme.cardRadius)
        .contextMenu {
            Button {
                editingServer = server
            } label: {
                Label(L10n.t("common.edit", language), systemImage: "pencil")
            }
            Button(role: .destructive) {
                pendingDelete = server
            } label: {
                Label(L10n.t("common.delete", language), systemImage: "trash")
            }
        }
    }
}

struct ServerEditView: View {
    @EnvironmentObject private var store: ServerStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans

    @State private var draft: ServerProfile
    @State private var portText: String
    @State private var password: String
    @State private var showPassword = false
    @State private var privateKey: String
    @State private var privateKeyPassphrase: String
    @State private var showPrivateKey = false
    @State private var showPassphrase = false
    @State private var errorMessage: String?
    @State private var showDeleteConfirm = false
    private let portFieldWidth: CGFloat = 80
    private let privateKeyEditorMinHeight: CGFloat = 110

    private let isNew: Bool
    /// 进编辑页时的原始服务器：删除按它执行，草稿里改过但未保存的
    /// host/端口不影响预设与主机密钥的清理对象。
    private let originalServer: ServerProfile

    init(server: ServerProfile, isNew: Bool) {
        self.isNew = isNew
        self.originalServer = server
        _draft = State(initialValue: server)
        _portText = State(initialValue: String(server.port))
        _password = State(initialValue: isNew ? "" : (KeychainStore.password(for: server.id) ?? ""))
        _privateKey = State(initialValue: isNew ? "" : (KeychainStore.privateKey(for: server.id) ?? ""))
        _privateKeyPassphrase = State(initialValue: isNew ? "" : (KeychainStore.privateKeyPassphrase(for: server.id) ?? ""))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: GlassTheme.cardSpacing) {
                    GlassCard(title: L10n.t("tab.servers", language)) {
                        VStack(spacing: 10) {
                            TextField(L10n.t("server.namePlaceholder", language), text: $draft.name)
                                .glassField()
                            TextField(L10n.t("server.hostPlaceholder", language), text: $draft.host)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .glassField()
                            portRow
                        }
                    }

                    GlassCard(
                        title: L10n.t("server.login", language),
                        footer: L10n.t("server.loginFooter", language)
                    ) {
                        VStack(spacing: 10) {
                            TextField(L10n.t("server.username", language), text: $draft.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .glassField()

                            // 密码与私钥可同时保存；优先顺序决定先试哪种，失败自动回退。
                            // 长语言分段放不下时改菜单行，放得下保持分段填满。
                            authPriorityPicker

                            HStack(spacing: 8) {
                                Group {
                                    if showPassword {
                                        TextField(L10n.t("server.sshPassword", language), text: $password)
                                    } else {
                                        SecureField(L10n.t("server.sshPassword", language), text: $password)
                                    }
                                }
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                Button {
                                    showPassword.toggle()
                                } label: {
                                    Image(systemName: showPassword ? "eye.slash" : "eye")
                                        .foregroundStyle(GlassTheme.readableSecondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L10n.t(showPassword ? "server.hidePassword" : "server.showPassword", language))
                            }
                            .glassField()

                            // 私钥默认隐藏，点开才显示/编辑，避免旁人瞥见
                            HStack(spacing: 8) {
                                Button {
                                    showPrivateKey = true
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "key")
                                            .foregroundStyle(GlassTheme.readableSecondary)
                                        Text(privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                             ? L10n.t("server.privateKeyEmpty", language)
                                             : L10n.t("server.privateKeySaved", language))
                                            .foregroundStyle(GlassTheme.readableSecondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button {
                                    showPrivateKey.toggle()
                                } label: {
                                    Image(systemName: showPrivateKey ? "eye.slash" : "eye")
                                        .foregroundStyle(GlassTheme.readableSecondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L10n.t(showPrivateKey ? "server.hidePrivateKey" : "server.showPrivateKey", language))
                            }
                            .glassField()

                            if showPrivateKey {
                                TextEditor(text: $privateKey)
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(minHeight: privateKeyEditorMinHeight)
                                    .scrollContentBackground(.hidden)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .glassField()
                                    .accessibilityLabel(L10n.t("server.privateKey", language))
                                Text(L10n.t("server.privateKeyHint", language))
                                    .font(.caption)
                                    .foregroundStyle(GlassTheme.readableSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Button(role: .destructive) {
                                        privateKey = ""
                                        privateKeyPassphrase = ""
                                    } label: {
                                        Label(L10n.t("server.clearPrivateKey", language), systemImage: "trash")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(GlassTheme.statusRed)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }

                            if !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                HStack(spacing: 8) {
                                    Group {
                                        if showPassphrase {
                                            TextField(L10n.t("server.privateKeyPassphrase", language), text: $privateKeyPassphrase)
                                        } else {
                                            SecureField(L10n.t("server.privateKeyPassphrase", language), text: $privateKeyPassphrase)
                                        }
                                    }
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    Button {
                                        showPassphrase.toggle()
                                    } label: {
                                        Image(systemName: showPassphrase ? "eye.slash" : "eye")
                                            .foregroundStyle(GlassTheme.readableSecondary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(L10n.t(showPassphrase ? "server.hidePassphrase" : "server.showPassphrase", language))
                                }
                                .glassField()
                            }
                        }
                    }

                    if !isNew {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label(L10n.t("servers.deleteThis", language), systemImage: "trash")
                                .lineLimit(2).minimumScaleFactor(0.85)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)
                        .foregroundStyle(GlassTheme.statusRed)
                    }

                    if let errorMessage {
                        GlassCard {
                            Label(errorMessage, systemImage: "exclamationmark.triangle")
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(GlassTheme.statusRed)
                        }
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(L10n.t(isNew ? "servers.add" : "servers.edit", language))
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(L10n.t("servers.deleteTitle", language), isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button(L10n.t("common.delete", language), role: .destructive) {
                    store.delete(originalServer)
                    ForgePresetStore.delete(server: originalServer)
                    dismiss()
                }
                Button(L10n.t("common.cancel", language), role: .cancel) {}
            } message: {
                Text(L10n.t("servers.deleteMsg", language))
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("common.cancel", language)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("common.save", language)) { save() }
                }
            }
        }
    }

    /// 端口行：横排优先，长标签放不下改上下排全宽。
    @ViewBuilder
    private var portRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(L10n.t("server.sshPort", language))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                portField.frame(width: portFieldWidth)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("server.sshPort", language))
                    .fixedSize(horizontal: false, vertical: true)
                portField.frame(maxWidth: .infinity)
            }
        }
    }

    private var portField: some View {
        TextField("22", text: $portText)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .glassField()
    }

    @ViewBuilder
    private var authPriorityPicker: some View {
        ViewThatFits(in: .horizontal) {
            Picker(L10n.t("server.authPriority", language), selection: $draft.authPriority) {
                Text(L10n.t("server.privateKeyFirst", language))
                    .tag(SSHAuthPriority.privateKeyFirst)
                Text(L10n.t("server.passwordFirst", language))
                    .tag(SSHAuthPriority.passwordFirst)
            }
            .pickerStyle(.segmented)
            authPriorityMenuRow
        }
    }

    private var authPriorityMenuRow: some View {
        HStack(spacing: 8) {
            Text(L10n.t("server.authPriority", language))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Picker(L10n.t("server.authPriority", language), selection: $draft.authPriority) {
                Text(L10n.t("server.privateKeyFirst", language))
                    .tag(SSHAuthPriority.privateKeyFirst)
                Text(L10n.t("server.passwordFirst", language))
                    .tag(SSHAuthPriority.passwordFirst)
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    private func save() {
        var server = draft
        server.host = server.host.trimmingCharacters(in: .whitespaces)
        server.username = server.username.trimmingCharacters(in: .whitespaces)
        guard let port = Int(portText.trimmingCharacters(in: .whitespaces)) else {
            errorMessage = L10n.t("server.portError", language)
            return
        }
        server.port = port
        if let problem = server.validationError {
            errorMessage = problem
            return
        }
        let trimmedKey = privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if password.isEmpty, trimmedKey.isEmpty {
            errorMessage = L10n.t("server.credentialError", language)
            return
        }
        // 私钥保存前先解析校验：格式/口令不对当场明说，不存一把用不了的钥匙
        var keyInfo: SSHPrivateKeyInfo?
        if !trimmedKey.isEmpty {
            do {
                keyInfo = try SSHPrivateKeyParser.inspect(
                    privateKey: trimmedKey,
                    passphrase: privateKeyPassphrase.isEmpty ? nil : privateKeyPassphrase)
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? L10n.t("server.privateKeyParseFailed", language)
                return
            }
        }
        if isNew {
            store.add(server)
        } else {
            store.update(server)
        }
        // 两套独立保存：清空哪套就删哪套（另一套还在时）；私钥删了口令一并删，
        // 无口令私钥不存口令，避免留一个用不上的口令误导自己。
        KeychainStore.savePassword(password, for: server.id)
        KeychainStore.savePrivateKey(trimmedKey, for: server.id)
        if trimmedKey.isEmpty || keyInfo?.isEncrypted == false {
            KeychainStore.deletePrivateKeyPassphrase(for: server.id)
        } else {
            KeychainStore.savePrivateKeyPassphrase(privateKeyPassphrase, for: server.id)
        }
        SSHPrivateKeyParser.clearCache()
        dismiss()
    }
}
