import SwiftUI

/// 命令片段：常用命令存本机，终端内点按插入（不自动回车），
/// 长按可直接执行/编辑/删除。纳入备份与恢复（terminal.snippets.v1）。
struct CommandSnippet: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var command: String
}

@MainActor
final class CommandSnippetStore: ObservableObject {
    static let defaultsKey = "terminal.snippets.v1"
    @Published private(set) var snippets: [CommandSnippet] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([CommandSnippet].self, from: data) {
            snippets = decoded
        }
    }

    /// 备份恢复后热刷新。
    func reloadFromDefaults() {
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([CommandSnippet].self, from: data) {
            snippets = decoded
        } else {
            snippets = []
        }
    }

    func add(title: String, command: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !c.isEmpty else { return }
        snippets.append(CommandSnippet(title: t, command: c))
        save()
    }

    func update(_ snippet: CommandSnippet) {
        let t = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = snippet.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !c.isEmpty,
              let index = snippets.firstIndex(where: { $0.id == snippet.id }) else { return }
        snippets[index].title = t
        snippets[index].command = c
        save()
    }

    func delete(_ snippet: CommandSnippet) {
        snippets.removeAll { $0.id == snippet.id }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        snippets.move(fromOffsets: source, toOffset: destination)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(snippets) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    /// 插入终端的字节：括号粘贴包裹，多行命令不会逐行误执行，
    /// 插入后由用户检查再回车。执行则在粘贴后补回车。
    static func payload(command: String, execute: Bool) -> Data {
        let body = command.replacingOccurrences(of: "\r\n", with: "\n")
        var text = "\u{1B}[200~\(body)\u{1B}[201~"
        if execute { text += "\r" }
        return Data(text.utf8)
    }
}

struct CommandSnippetListView: View {
    @ObservedObject var store: CommandSnippetStore
    var isConnected: Bool
    var onInsert: (CommandSnippet, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @State private var editing: CommandSnippet?
    @State private var adding = false
    @State private var search = ""

    private var visible: [CommandSnippet] {
        guard !search.isEmpty else { return store.snippets }
        return store.snippets.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || $0.command.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.snippets.isEmpty {
                    ContentUnavailableView(
                        L10n.t("snip.emptyTitle", language),
                        systemImage: "chevron.left.forwardslash.chevron.right",
                        description: Text(L10n.t("snip.emptyDesc", language)))
                } else {
                    List {
                        ForEach(visible) { snippet in
                            Button {
                                onInsert(snippet, false)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(snippet.title)
                                        .font(.headline)
                                        .lineLimit(2)
                                        .foregroundStyle(.primary)
                                    Text(snippet.command)
                                        .font(.subheadline.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.middle)
                                        .minimumScaleFactor(0.85)
                                }
                                .padding(.vertical, 4)
                            }
                            .contextMenu {
                                Button {
                                    onInsert(snippet, false)
                                    dismiss()
                                } label: { Label(L10n.t("snip.insert", language), systemImage: "text.insert") }
                                Button {
                                    onInsert(snippet, true)
                                    dismiss()
                                } label: { Label(L10n.t("snip.insertRun", language), systemImage: "play.fill") }
                                Button { editing = snippet } label: {
                                    Label(L10n.t("snip.edit", language), systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    store.delete(snippet)
                                } label: { Label(L10n.t("snip.delete", language), systemImage: "trash") }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { store.delete(snippet) } label: {
                                    Label(L10n.t("snip.delete", language), systemImage: "trash")
                                }
                                Button { editing = snippet } label: {
                                    Label(L10n.t("snip.edit", language), systemImage: "pencil")
                                }
                            }
                        }
                        .onMove { source, destination in
                            if search.isEmpty { store.move(from: source, to: destination) }
                        }
                    }
                    .searchable(text: $search, prompt: L10n.t("snip.search", language))
                }
            }
            .navigationTitle(L10n.t("snip.title", language))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !store.snippets.isEmpty { EditButton() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel(L10n.t("snip.add", language))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("snip.done", language)) { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(isConnected
                     ? L10n.t("snip.hintConnected", language)
                     : L10n.t("snip.hintDisconnected", language))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
            }
            .sheet(isPresented: $adding) {
                CommandSnippetEditor(title: "", command: "") { t, c in
                    store.add(title: t, command: c)
                }
            }
            .sheet(item: $editing) { snippet in
                CommandSnippetEditor(title: snippet.title, command: snippet.command) { t, c in
                    var updated = snippet
                    updated.title = t
                    updated.command = c
                    store.update(updated)
                }
            }
        }
    }
}

struct CommandSnippetEditor: View {
    @State var title: String
    @State var command: String
    var onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    /// 命令编辑区最小高（固定小字体）。
    private let editorMinHeight: CGFloat = 96

    private var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L10n.t("snip.titleSection", language)) {
                    TextField(L10n.t("snip.titlePlaceholder", language), text: $title)
                }
                Section(L10n.t("snip.commandSection", language)) {
                    TextEditor(text: $command)
                        .font(.body.monospaced())
                        .frame(minHeight: editorMinHeight)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                Section {
                    Text(L10n.t("snip.editorNote", language))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(L10n.t("snip.title", language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("snip.cancel", language)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("snip.save", language)) {
                        onSave(title, command)
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
        }
    }
}
