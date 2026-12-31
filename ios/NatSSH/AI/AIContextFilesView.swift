import SwiftUI
import PhotosUI
import UIKit

/// 人格与规则文件：IDENTITY / SOUL / USER / AGENTS。
/// 文件内容只保存在 App 本地；启用后每次请求注入系统提示词。
struct AIContextFilesView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @State private var status: String?
    @State private var filePicker = AIFilePickerPresenter()
    @State private var pendingImports: [(AIContextFileKind, String)] = []
    @State private var pendingIgnored = 0
    @State private var showImportConfirm = false
    @State private var assistantAvatarItem: PhotosPickerItem?
    @State private var userAvatarItem: PhotosPickerItem?
    @State private var assistantNameDraft = ""
    @State private var userNameDraft = ""
    @State private var assistantNameInitial = ""
    @State private var userNameInitial = ""
    @AppStorage("deleteProtection.context") private var protectContext = false

    private var totalTokens: Int {
        AIContextFileLogic.enabledEstimatedTokens(ai.contextFiles)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassTheme.cardSpacing) {
                Text(L10n.t("aiset.context.note", language))
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .top, spacing: GlassTheme.cardSpacing) {
                    profileCard(isAssistant: true)
                    profileCard(isAssistant: false)
                }

                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text")
                                .foregroundStyle(GlassTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.tf("aiset.enabledCount", language,
                                             ai.enabledContextFiles.count,
                                             ai.contextFiles.count))
                                    .font(.headline)
                                Text(L10n.tf("aiset.context.total", language, totalTokens))
                                    .font(.caption)
                                    .foregroundStyle(GlassTheme.readableSecondary)
                            }
                            Spacer()
                            Button {
                                importFiles()
                            } label: {
                                Label(L10n.t("aiset.context.import", language),
                                      systemImage: "square.and.arrow.down")
                                    .lineLimit(2)
                                    .multilineTextAlignment(.trailing)
                            }
                            .buttonStyle(.glass)
                            .disabled(protectContext)
                        }
                        if protectContext {
                            Label(L10n.t("settings.deleteProtectionLocked", language),
                                  systemImage: "lock.shield")
                                .font(.footnote)
                                .foregroundStyle(GlassTheme.readableSecondary)
                        }
                        if totalTokens > 12_000 {
                            Label(L10n.t("aiset.context.totalWarning", language),
                                  systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(GlassTheme.statusOrange)
                        }
                        if let status {
                            Text(status)
                                .font(.footnote)
                                .foregroundStyle(GlassTheme.readableSecondary)
                        }
                    }
                }

                ForEach(AIContextFileLogic.normalized(ai.contextFiles)) { file in
                    contextFileCard(file)
                }
            }
            .padding(.horizontal, GlassTheme.pagePadding)
            .padding(.vertical, GlassTheme.cardSpacing)
        }
        .glassPage()
        .onAppear {
            assistantNameDraft = ai.assistantDisplayName
            userNameDraft = ai.userDisplayName
            assistantNameInitial = assistantNameDraft
            userNameInitial = userNameDraft
        }
        .onDisappear {
            saveNameDraft(isAssistant: true)
            saveNameDraft(isAssistant: false)
        }
        .navigationTitle(L10n.t("aiset.context.title", language))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L10n.t("aiset.context.overwriteTitle", language),
               isPresented: $showImportConfirm) {
            Button(L10n.t("aiset.context.import", language), role: .destructive) {
                finishImport(pendingImports, ignored: pendingIgnored)
                pendingImports = []
            }
            Button(L10n.t("common.cancel", language), role: .cancel) {
                pendingImports = []
            }
        } message: {
            Text(L10n.tf("aiset.context.overwriteBody", language,
                         pendingImports.map(\.0.fileName).joined(separator: ", ")))
        }
    }


    @ViewBuilder
    private func profileCard(isAssistant: Bool) -> some View {
        let avatarData = isAssistant ? ai.profiles.assistantAvatarData
                                     : ai.profiles.userAvatarData
        let displayName = isAssistant ? ai.assistantDisplayName : ai.userDisplayName
        GlassCard {
            VStack(spacing: 8) {
                PhotosPicker(selection: isAssistant ? $assistantAvatarItem
                                                   : $userAvatarItem,
                             matching: .images) {
                    avatarImage(data: avatarData,
                                fallback: isAssistant ? "sparkles" : "person.fill",
                                size: 56)
                        .frame(width: 64, height: 64)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                Text(displayName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(L10n.t(isAssistant ? "aiset.profile.assistant"
                                        : "aiset.profile.user", language))
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .lineLimit(1)
                TextField(L10n.t("aiset.profile.namePlaceholder", language),
                          text: isAssistant ? $assistantNameDraft : $userNameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .onSubmit { saveNameDraft(isAssistant: isAssistant) }
                PhotosPicker(selection: isAssistant ? $assistantAvatarItem
                                                   : $userAvatarItem,
                             matching: .images) {
                    Label(L10n.t("aiset.profile.choose", language),
                          systemImage: "photo")
                        .font(.footnote)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.glass)
                if avatarData != nil {
                    Button(role: .destructive) {
                        var profiles = ai.profiles
                        if isAssistant { profiles.assistantAvatarData = nil }
                        else { profiles.userAvatarData = nil }
                        ai.updateProfiles(profiles)
                    } label: {
                        Text(L10n.t("aiset.profile.remove", language))
                            .font(.footnote)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .onChange(of: isAssistant ? assistantAvatarItem : userAvatarItem) { _, item in
            guard let item else { return }
            Task { await loadAvatar(item, isAssistant: isAssistant) }
        }
    }

    @ViewBuilder
    private func avatarImage(data: Data?, fallback: String, size: CGFloat) -> some View {
        if let data, let image = AIAvatarImageCache.image(for: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            Image(systemName: fallback)
                .font(.title2)
                .foregroundStyle(GlassTheme.accent)
                .frame(width: size, height: size)
                .background(Circle().fill(GlassTheme.accent.opacity(0.14)))
        }
    }

    private func saveNameDraft(isAssistant: Bool) {
        let draft = isAssistant ? assistantNameDraft : userNameDraft
        let initial = isAssistant ? assistantNameInitial : userNameInitial
        guard draft != initial else { return }
        let value = String(draft.trimmingCharacters(in: .whitespaces).prefix(40))
        ai.updateProfileName(isAssistant: isAssistant, value: value)
        if isAssistant { assistantNameInitial = ai.assistantDisplayName }
        else { userNameInitial = ai.userDisplayName }
    }

    private func loadAvatar(_ item: PhotosPickerItem, isAssistant: Bool) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = AIAvatarImageCache.image(for: data) else { return }
        let maxSide: CGFloat = 256
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let target = CGSize(width: max(1, image.size.width * scale),
                            height: max(1, image.size.height * scale))
        let resized = UIGraphicsImageRenderer(size: target).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return }
        var profiles = ai.profiles
        if isAssistant { profiles.assistantAvatarData = jpeg }
        else { profiles.userAvatarData = jpeg }
        ai.updateProfiles(profiles)
    }

    @ViewBuilder
    private func contextFileCard(_ file: AIContextFile) -> some View {
        let isPrimary = file.kind == .identity || file.kind == .soul
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: file.kind.icon)
                        .font(isPrimary ? .title2 : .title3)
                        .foregroundStyle(GlassTheme.accent)
                        .frame(width: isPrimary ? 36 : 30,
                               height: isPrimary ? 36 : 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.kind.fileName)
                            .font(.headline)
                            .lineLimit(1)
                        if let summary = AIContextFileLogic.summary(file.content) {
                            Text(summary)
                                .font(isPrimary ? .subheadline : .footnote)
                                .foregroundStyle(.primary)
                                .lineLimit(isPrimary ? 2 : 1)
                                .truncationMode(.tail)
                        }
                        Text("\(L10n.t(file.kind.titleKey, language)) · \(L10n.t(file.kind.detailKey, language))")
                            .font(.footnote)
                            .foregroundStyle(GlassTheme.readableSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(file.isEmpty
                             ? L10n.t("aiset.context.empty", language)
                             : L10n.tf("aiset.context.meta", language,
                                       file.content.count,
                                       AIContextFileLogic.estimatedTokens(file.content)))
                            .font(.caption)
                            .foregroundStyle(GlassTheme.readableSecondary)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { file.isEnabled },
                        set: { ai.updateContextFile(kind: file.kind, isEnabled: $0) }
                    ))
                    .labelsHidden()
                    .tint(GlassTheme.accent)
                    .accessibilityLabel(file.kind.fileName)
                }

                HStack(spacing: 10) {
                    Spacer()
                    NavigationLink {
                        AIContextFileEditorView(kind: file.kind)
                    } label: {
                        Label(L10n.t("common.edit", language),
                              systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.glass)

                    if file.isEmpty {
                        Button {
                            ai.updateContextFile(kind: file.kind,
                                                 content: file.kind.template,
                                                 isEnabled: true)
                        } label: {
                            Label(L10n.t("aiset.context.template", language),
                                  systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
            .frame(minHeight: isPrimary ? 132 : 112, alignment: .top)
        }
    }

    private func importFiles() {
        filePicker.present { urls in
            var imported: [(AIContextFileKind, String)] = []
            var seen: Set<AIContextFileKind> = []
            var ignored = 0
            for url in urls {
                guard let kind = AIContextFileLogic.kind(
                    forFilename: url.lastPathComponent),
                      seen.insert(kind).inserted else {
                    ignored += 1
                    continue
                }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let size = (try? url.resourceValues(
                    forKeys: [.fileSizeKey]).fileSize) ?? Int.max
                guard size <= AIContextFileLogic.maxImportBytes,
                      let data = try? Data(contentsOf: url),
                      let text = AIAttachmentLoader.decodeText(data),
                      text.count <= AIContextFileLogic.maxCharactersPerFile,
                      !text.contains("\0") else {
                    ignored += 1
                    continue
                }
                imported.append((kind, text))
            }
            let overwrites = imported.filter { kind, _ in
                ai.contextFiles.first { $0.kind == kind }?.isEmpty == false
            }
            if overwrites.isEmpty {
                finishImport(imported, ignored: ignored)
            } else {
                pendingImports = imported
                pendingIgnored = ignored
                showImportConfirm = true
            }
        }
    }

    private func finishImport(_ imported: [(AIContextFileKind, String)],
                              ignored: Int) {
        let count = ai.importContextFiles(imported)
        status = L10n.tf("aiset.context.importResult", language, count, ignored)
    }

}

private struct AIContextFileEditorView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @Environment(\.dismiss) private var dismiss
    let kind: AIContextFileKind
    @State private var content = ""
    @State private var loaded = false
    @State private var showClearConfirm = false
    @AppStorage("deleteProtection.context") private var protectContext = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GlassTheme.cardSpacing) {
                Text(L10n.t(kind.detailKey, language))
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                GlassCard {
                    TextEditor(text: $content)
                        .frame(minHeight: 420)
                        .scrollContentBackground(.hidden)
                        .glassField()
                }

                Text(L10n.tf("aiset.context.meta", language,
                             content.count,
                             AIContextFileLogic.estimatedTokens(content)))
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
                if content.count > AIContextFileLogic.maxCharactersPerFile {
                    Label(L10n.tf("aiset.context.limitWarning", language,
                                  AIContextFileLogic.maxCharactersPerFile),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(GlassTheme.statusRed)
                }

                HStack(spacing: 10) {
                    Button {
                        content = content.trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty
                            ? kind.template
                            : content + "\n\n" + kind.template
                    } label: {
                        Label(L10n.t("aiset.context.template", language),
                              systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.glass)

                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label(L10n.t("chat.clear", language),
                              systemImage: "trash")
                    }
                    .buttonStyle(.glass)
                    .disabled(protectContext)
                    Spacer()
                }
            }
            .padding(.horizontal, GlassTheme.pagePadding)
            .padding(.vertical, GlassTheme.cardSpacing)
        }
        .glassPage()
        .navigationTitle(kind.fileName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.t("common.save", language)) {
                    save()
                    dismiss()
                }
                .disabled(content.count > AIContextFileLogic.maxCharactersPerFile)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            content = ai.contextFiles.first { $0.kind == kind }?.content ?? ""
        }
        .onDisappear {
            if loaded { save() }
        }
        .alert(L10n.t("aiset.context.clearTitle", language),
               isPresented: $showClearConfirm) {
            Button(L10n.t("chat.clear", language), role: .destructive) {
                content = ""
                ai.resetContextFile(kind: kind)
            }
            Button(L10n.t("aiset.gotIt", language), role: .cancel) {}
        } message: {
            Text(L10n.t("aiset.context.clearBody", language))
        }
    }

    private func save() {
        guard content.count <= AIContextFileLogic.maxCharactersPerFile else { return }
        ai.updateContextFile(kind: kind, content: content)
    }
}
