import SwiftUI
import WebKit
import CoreFoundation
import UIKit
import UniformTypeIdentifiers
import AVKit

// MARK: - 服务器标签（历史/Open Chats 行共用）

/// 一行聊天所属目标服务器的小标签：服务器名 / 快照名（已删除）/ 单独聊天。
struct AIServerLabelChip: View {
    var tag: AIHistoryGrouping.ServerTag

    var body: some View {
        Label(tag.text, systemImage: tag.isStandalone ? "bubble.left" : "server.rack")
            .font(.caption2.bold())
            .lineLimit(1).truncationMode(.middle)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tag.isDeleted
                                       ? Color.primary.opacity(0.07)
                                       : GlassTheme.accent.opacity(0.12)))
            .foregroundStyle(tag.isDeleted
                             ? GlassTheme.readableSecondary : GlassTheme.accent)
    }
}

// MARK: - 会话重命名弹窗（历史 / Open Chats / 当前聊天共用）

/// 弹窗输入新标题：预填现标题；空标题（纯空白）保存按钮禁用，
/// 说明里明说留空不保存、也不恢复默认标题。保存回调收到原始输入，
/// 归一化与空值拒绝由 AIConversationTitleLogic / AIStore 再把关一层。
struct AIConversationRenameAlert: ViewModifier {
    @Binding var target: AIConversation?
    @Binding var draft: String
    var language: AppLanguage
    var onSave: (AIConversation, String) -> Void

    func body(content: Content) -> some View {
        content.alert(L10n.t("chat.rename.current", language),
                      isPresented: Binding(
                        get: { target != nil },
                        set: { if !$0 { target = nil } })) {
            TextField(L10n.t("chat.rename.placeholder", language), text: $draft)
            Button(L10n.t("common.cancel", language), role: .cancel) {}
            Button(L10n.t("common.save", language)) {
                if let target { onSave(target, draft) }
            }
            .disabled(AIConversationTitleLogic.normalizedCustomTitle(draft) == nil)
        } message: {
            Text(L10n.t("chat.rename.emptyNote", language))
        }
    }
}

extension View {
    func aiConversationRenameAlert(target: Binding<AIConversation?>,
                                   draft: Binding<String>,
                                   language: AppLanguage,
                                   onSave: @escaping (AIConversation, String) -> Void)
        -> some View {
        modifier(AIConversationRenameAlert(target: target, draft: draft,
                                           language: language, onSave: onSave))
    }
}

// MARK: - Open Chats（多会话后台切换）

struct AIOpenChatsView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @EnvironmentObject private var serverStore: ServerStore
    @Environment(\.dismiss) private var dismiss
    var currentID: UUID
    var onPick: (AIConversation) -> Void
    var onNew: () -> Void
    /// 生成中/待确认徽标（引擎状态，聊天页传入）
    var badge: (UUID) -> String? = { _ in nil }
    /// 关闭会话时处理引擎（停流/切走当前会话）
    var onClose: (AIConversation) -> Void = { _ in }
    /// 重命名落库后同步内存引擎副本（防旧副本落盘覆盖新标题），参数为归一化后的标题
    var onRename: (AIConversation, String) -> Void = { _, _ in }
    @State private var renameTarget: AIConversation?
    @State private var renameDraft = ""
    /// 现存服务器 id → 显示名（行标签现名优先，删了用快照名）
    private var currentServerNames: [UUID: String] {
        Dictionary(uniqueKeysWithValues: serverStore.servers.map { ($0.id, $0.displayName) })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    if ai.openConversations.isEmpty {
                        GlassCard { Text(L10n.t("extras.openChats.empty", language)).foregroundStyle(GlassTheme.readableSecondary) }
                    }
                    ForEach(ai.openConversations, id: \.id) { (conversation: AIConversation) in
                        GlassCard {
                            openChatRow(conversation)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    onPick(conversation)
                                    dismiss()
                                }
                        }
                        // 卡片列表非 List，无左滑；长按菜单重命名/关闭
                        .contextMenu {
                            Button { beginRename(conversation) } label: {
                                Label(L10n.t("chat.rename", language),
                                      systemImage: "pencil")
                            }
                            Button { close(conversation) } label: {
                                Label(L10n.t("extras.closeChatA11y", language),
                                      systemImage: "xmark.circle")
                            }
                        }
                        .accessibilityAction(named: Text(L10n.t("chat.rename", language))) {
                            beginRename(conversation)
                        }
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(L10n.t("extras.openChats", language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { onNew(); dismiss() } label: { Image(systemName: "plus") }
                        .accessibilityLabel(L10n.t("chat.new", language))
                }
            }
            .aiConversationRenameAlert(target: $renameTarget, draft: $renameDraft,
                                       language: language) { conversation, raw in
                guard let title = AIConversationTitleLogic.normalizedCustomTitle(raw),
                      ai.renameConversation(id: conversation.id, title: title)
                else { return }
                onRename(conversation, title)
            }
        }
    }

    /// Open Chats 行：横排优先填满；长语言徽标（如法语待确认）
    /// 同排会挤标题时，ViewThatFits 自动改上下排兜底。
    @ViewBuilder
    private func openChatRow(_ conversation: AIConversation) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                chatIcon(conversation)
                VStack(alignment: .leading, spacing: 3) {
                    Text(conversation.title).font(.headline).lineLimit(1)
                    AIServerLabelChip(tag: AIHistoryGrouping.serverTag(
                        for: conversation, currentServerNames: currentServerNames))
                    metaText(conversation)
                }
                Spacer(minLength: 8)
                badgeView(conversation)
                currentView(conversation)
                closeButton(conversation)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    chatIcon(conversation)
                    Text(conversation.title).font(.headline).lineLimit(2)
                    Spacer(minLength: 8)
                    closeButton(conversation)
                }
                AIServerLabelChip(tag: AIHistoryGrouping.serverTag(
                    for: conversation, currentServerNames: currentServerNames))
                metaText(conversation)
                HStack(spacing: 8) {
                    badgeView(conversation)
                    currentView(conversation)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func chatIcon(_ conversation: AIConversation) -> some View {
        Image(systemName: conversation.id == currentID
              ? "bubble.left.fill" : "bubble.left")
            .foregroundStyle(GlassTheme.accent)
    }

    private func metaText(_ conversation: AIConversation) -> some View {
        Text(L10n.tf("extras.openChats.meta", language, conversation.messages.count, TokenUsage.format(conversation.usage.totalTokens), conversation.updatedAt.formatted(date: .omitted, time: .shortened)))
            .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
            .lineLimit(2).minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func badgeView(_ conversation: AIConversation) -> some View {
        if let badgeText = badge(conversation.id) {
            Text(badgeText)
                .font(.caption.bold())
                .lineLimit(2).minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(
                    badgeText == L10n.t("chat.badge.pending", language)
                        ? GlassTheme.statusOrange.opacity(0.14)
                        : GlassTheme.accent.opacity(0.12)))
                .foregroundStyle(badgeText == L10n.t("chat.badge.pending", language) ? GlassTheme.statusOrange : GlassTheme.accent)
        }
    }

    @ViewBuilder
    private func currentView(_ conversation: AIConversation) -> some View {
        if conversation.id == currentID {
            Text(L10n.t("extras.current", language)).font(.caption)
                .lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(GlassTheme.accent)
        }
    }

    private func closeButton(_ conversation: AIConversation) -> some View {
        Button {
            close(conversation)
        } label: { Image(systemName: "xmark.circle") }
        .buttonStyle(.glass)
        .accessibilityLabel(L10n.t("extras.closeChatA11y", language))
    }

    private func beginRename(_ conversation: AIConversation) {
        renameDraft = conversation.title
        renameTarget = conversation
    }

    private func close(_ conversation: AIConversation) {
        ai.closeChat(conversation.id)
        onClose(conversation)
    }
}

// MARK: - 已发送消息

struct AISentMessagesView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    var onPick: (String) -> Void

    private var filtered: [AISentMessage] {
        search.isEmpty ? ai.sentMessages
            : ai.sentMessages.filter { $0.text.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    if filtered.isEmpty {
                        GlassCard {
                            Text(L10n.t(ai.sentMessages.isEmpty ? "extras.sent.empty" : "extras.sent.noMatch", language))
                                .foregroundStyle(GlassTheme.readableSecondary)
                        }
                    }
                    ForEach(filtered) { message in
                        GlassCard {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(message.text).lineLimit(3)
                                    Text(message.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    ai.deleteSent(message)
                                } label: { Image(systemName: "trash") }
                                .buttonStyle(.glass)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onPick(message.text)
                                dismiss()
                            }
                        }
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(L10n.t("chat.sent", language))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: Text(L10n.t("extras.sent.search", language)))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Token 用量详情

struct AIUsageDetailView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @Environment(\.dismiss) private var dismiss
    var conversation: AIConversation
    /// 全局各模型累计（v1.1.3 起，跨会话、删会话不清）
    var modelStats: [ModelUsageStat] = []

    private var sortedStats: [ModelUsageStat] {
        ModelUsageStat.sortedForDisplay(modelStats)
    }
    private var allTotal: TokenUsage { ModelUsageStat.total(of: modelStats) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    GlassCard(title: L10n.t("extras.usage.session", language), collapseKey: "usageSession") {
                        VStack(spacing: 10) {
                            usageRows(conversation.usage)
                            GlassDivider()
                            HStack(spacing: 12) {
                                Text(L10n.t("extras.usage.context", language))
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Text(TokenUsage.exact(conversation.contextTokens)).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.85)
                                    .layoutPriority(1)
                            }
                            if conversation.usage.requestCount == 0 {
                                Text(L10n.t("extras.usage.zeroNote", language))
                                    .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    GlassCard(title: L10n.t("extras.usage.allTotal", language), collapseKey: "usageAllTotal") {
                        VStack(spacing: 10) {
                            usageRows(allTotal)
                        }
                    }
                    GlassCard(title: L10n.t("extras.usage.byModel", language), collapseKey: "usageByModel") {
                        VStack(spacing: 10) {
                            if sortedStats.isEmpty {
                                Text(L10n.t("extras.usage.modelEmpty", language))
                                    .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(sortedStats) { stat in
                                VStack(spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text(stat.model)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1).truncationMode(.middle)
                                            .layoutPriority(1)
                                        Spacer(minLength: 8)
                                        Text(stat.providerName)
                                            .font(.footnote)
                                            .foregroundStyle(GlassTheme.readableSecondary)
                                            .lineLimit(1).truncationMode(.tail)
                                            .minimumScaleFactor(0.85)
                                    }
                                    row(L10n.t("extras.usage.total", language), stat.usage.totalTokens)
                                    row(L10n.t("extras.usage.input", language), stat.usage.inputTokens)
                                    row(L10n.t("extras.usage.output", language), stat.usage.outputTokens)
                                    HStack {
                                        Text(L10n.t("extras.usage.requests", language))
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 8)
                                        Text("\(stat.usage.requestCount)").monospacedDigit()
                                            .lineLimit(1).minimumScaleFactor(0.85)
                                            .layoutPriority(1)
                                    }
                                }
                                if stat.id != sortedStats.last?.id {
                                    GlassDivider()
                                }
                            }
                        }
                    }
                    Text(L10n.t("extras.usage.sinceNote", language))
                        .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(L10n.t("extras.usage.title", language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func usageRows(_ usage: TokenUsage) -> some View {
        row(L10n.t("extras.usage.total", language), usage.totalTokens)
        GlassDivider()
        row(L10n.t("extras.usage.input", language), usage.inputTokens)
        row(L10n.t("extras.usage.cacheRead", language), usage.cachedInputTokens)
        row(L10n.t("extras.usage.cacheWrite", language), usage.cacheCreationTokens)
        row(L10n.t("extras.usage.output", language), usage.outputTokens)
        GlassDivider()
        HStack {
            Text(L10n.t("extras.usage.requests", language))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text("\(usage.requestCount)").monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.85)
                .layoutPriority(1)
        }
    }

    private func row(_ title: String, _ value: Int) -> some View {
        HStack(spacing: 12) {
            Text(title).lineLimit(2)
            Spacer(minLength: 8)
            Text(TokenUsage.exact(value)).monospacedDigit()
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
        }
    }
}

// MARK: - / 技能面板

struct AISkillPanelView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @Environment(\.dismiss) private var dismiss
    var memoryEnabled: Bool = false
    var thinkingEffort: AIReasoningEffort = .medium
    var onPickSkill: (AISkill) -> Void
    var onPickCommand: (String) -> Void
    var onRunCommand: (String) -> Void = { _ in }
    var onSetThinking: (AIReasoningEffort) -> Void = { _ in }

    @State private var localMemoryEnabled: Bool?
    @State private var localThinking: AIReasoningEffort?
    private let commandIconWidth: CGFloat = 24

    private var memoryOn: Bool { localMemoryEnabled ?? memoryEnabled }
    private var thinking: AIReasoningEffort { localThinking ?? thinkingEffort }

    private func commandRow(icon: String, title: String, detail: String,
                            active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.title3).foregroundStyle(active ? GlassTheme.accent : GlassTheme.readableSecondary)
                    .frame(width: commandIconWidth)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                        .foregroundStyle(active ? GlassTheme.accent : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 思考档位选择：分段优先；长语言分段放不下时改菜单行。
    @ViewBuilder
    private var thinkingPicker: some View {
        ViewThatFits(in: .horizontal) {
            thinkingSegmented
            thinkingMenuRow
        }
    }

    private var thinkingSelection: Binding<AIReasoningEffort> {
        Binding(
            get: { thinking.normalized },
            set: { localThinking = $0; onSetThinking($0) })
    }

    private var thinkingSegmented: some View {
        Picker(L10n.t("extras.thinking.title", language),
               selection: thinkingSelection) {
            Text(L10n.t("extras.thinking.low", language)).tag(AIReasoningEffort.low)
            Text(L10n.t("extras.thinking.medium", language)).tag(AIReasoningEffort.medium)
            Text(L10n.t("extras.thinking.high", language)).tag(AIReasoningEffort.high)
        }
        .pickerStyle(.segmented)
    }

    private var thinkingMenuRow: some View {
        HStack(spacing: 8) {
            Text(L10n.t("extras.thinking.title", language))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Picker(L10n.t("extras.thinking.title", language),
                   selection: thinkingSelection) {
                Text(L10n.t("extras.thinking.low", language)).tag(AIReasoningEffort.low)
                Text(L10n.t("extras.thinking.medium", language)).tag(AIReasoningEffort.medium)
                Text(L10n.t("extras.thinking.high", language)).tag(AIReasoningEffort.high)
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    Text(L10n.t("settings.skills", language)).font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(ai.skills, id: \.id) { (skill: AISkill) in
                        GlassCard {
                            HStack(spacing: 10) {
                                Image(systemName: "star.fill").foregroundStyle(GlassTheme.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(skill.name).font(.headline)
                                        .lineLimit(1).truncationMode(.tail)
                                    Text(skill.description)
                                        .font(.footnote).foregroundStyle(GlassTheme.readableSecondary).lineLimit(2)
                                    Text(L10n.t(skill.isEnabled ? "extras.skill.enabled" : "extras.skill.disabled", language))
                                        .font(.caption)
                                        .foregroundStyle(skill.isEnabled ? GlassTheme.readableSecondary : GlassTheme.statusOrange)
                                }
                                Spacer(minLength: 0)
                            }
                            .opacity(skill.isEnabled ? 1 : 0.55)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard skill.isEnabled else { return }
                                onPickSkill(skill)
                                dismiss()
                            }
                        }
                    }
                    Text(L10n.t("extras.slash.title", language)).font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    GlassCard {
                        VStack(alignment: .leading, spacing: 16) {
                            commandRow(icon: "trash", title: "/clear",
                                       detail: L10n.t("extras.cmd.clearDetail", language)) {
                                onRunCommand("/clear")
                                dismiss()
                            }
                            commandRow(icon: "arrow.down.right.and.arrow.up.left",
                                       title: "/compact",
                                       detail: L10n.t("extras.cmd.compactDetail", language)) {
                                onRunCommand("/compact")
                                dismiss()
                            }
                            commandRow(icon: "brain.head.profile", title: "/memory",
                                       detail: AIMemoryLogic.description(enabled: memoryOn),
                                       active: memoryOn) {
                                localMemoryEnabled = !memoryOn
                                onRunCommand("/memory")
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: "lightbulb.max")
                                        .font(.title3)
                                        .foregroundStyle(thinking == .off ? GlassTheme.readableSecondary : GlassTheme.accent)
                                        .frame(width: commandIconWidth)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("/thinking").font(.headline)
                                            .foregroundStyle(thinking == .off ? Color.primary : GlassTheme.accent)
                                        Text(L10n.t("extras.thinking.detail", language))
                                            .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                    }
                                    Spacer()
                                    if thinking != .off {
                                        Button(L10n.t("extras.thinking.off", language)) {
                                            localThinking = .off
                                            onSetThinking(.off)
                                        }
                                        .font(.footnote)
                                        .lineLimit(2).minimumScaleFactor(0.85)
                                        .multilineTextAlignment(.trailing)
                                    }
                                }
                                thinkingPicker
                            }
                            Divider()
                            ForEach(["/new " + L10n.t("chat.new", language),
                                     "/plan " + L10n.t("extras.cmd.plan", language),
                                     "/model " + L10n.t("settings.model", language),
                                     "/server " + L10n.t("extras.cmd.server", language),
                                     "/skills " + L10n.t("settings.skills", language),
                                     "/usage " + L10n.t("extras.cmd.usage", language),
                                     "/help " + L10n.t("extras.cmd.help", language)],
                                    id: \.self) { line in
                                Button(line) {
                                    onPickCommand(String(line.split(separator: " ").first ?? ""))
                                    dismiss()
                                }
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(L10n.t("extras.skillsAndCommands", language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
        }
    }
}

// MARK: - 记忆库

struct AIMemoryLibraryView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @EnvironmentObject private var ai: AIStore
    @Environment(\.dismiss) private var dismiss
    @State private var expandedMemoryIDs: Set<UUID> = []
    @AppStorage("deleteProtection.memory") private var protectMemory = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: GlassTheme.cardSpacing) {
                    if ai.memories.isEmpty {
                        GlassCard {
                            VStack(spacing: 8) {
                                Image(systemName: "brain.head.profile")
                                    .font(.largeTitle).foregroundStyle(GlassTheme.readableSecondary)
                                Text(L10n.t("extras.memory.emptyTitle", language)).font(.headline)
                                Text(L10n.t("extras.memory.emptyBody", language))
                                    .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Text(L10n.t("extras.memory.note", language))
                        .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !ai.memories.isEmpty {
                        ForEach(ai.memories, id: \.id) { (entry: AIMemoryEntry) in
                            let expanded = expandedMemoryIDs.contains(entry.id)
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Button {
                                        if expanded { expandedMemoryIDs.remove(entry.id) }
                                        else { expandedMemoryIDs.insert(entry.id) }
                                    } label: {
                                        HStack(alignment: .top, spacing: 10) {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(entry.content)
                                                    .lineLimit(expanded ? nil : 2)
                                                    .multilineTextAlignment(.leading)
                                                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                                    .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
                                            }
                                            Spacer(minLength: 0)
                                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                                .font(.caption.bold())
                                                .foregroundStyle(GlassTheme.readableSecondary)
                                                .frame(width: 44, height: 44)
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityValue(expanded ? "expanded" : "collapsed")
                                    if expanded {
                                        HStack {
                                            Spacer()
                                            Button(role: .destructive) {
                                                ai.deleteMemory(entry)
                                                expandedMemoryIDs.remove(entry.id)
                                            } label: {
                                                Label(L10n.t("common.delete", language),
                                                      systemImage: "trash")
                                                    .frame(minHeight: 44)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.glass)
                                            .disabled(protectMemory)
                                            .accessibilityLabel(L10n.t("extras.memory.deleteA11y", language))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.vertical, GlassTheme.cardSpacing)
            }
            .glassPage()
            .navigationTitle(L10n.t("settings.memory", language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
        }
    }
}

// MARK: - 内置浏览器（多标签）

struct AIBrowserTab: Identifiable, Equatable {
    var id: UUID = UUID()
    var url: URL
    var title: String { url.host ?? url.absoluteString }
}

/// 浏览器标签库：手动打开与 AI browser_open 打开的页面都进这里。
@MainActor
final class AIBrowserTabs: ObservableObject {
    static let shared = AIBrowserTabs()
    @Published private(set) var tabs: [AIBrowserTab] = []
    @Published var selectedID: UUID?

    var selectedTab: AIBrowserTab? { tabs.first { $0.id == selectedID } }

    /// 打开 URL：已有同址标签则选中它，否则新建标签并选中。
    func open(_ url: URL) {
        if let existing = tabs.first(where: { $0.url == url }) {
            selectedID = existing.id
            return
        }
        let tab = AIBrowserTab(url: url)
        tabs.append(tab)
        selectedID = tab.id
    }

    func close(_ tab: AIBrowserTab) {
        tabs.removeAll { $0.id == tab.id }
        if selectedID == tab.id {
            selectedID = tabs.last?.id
        }
    }

    func closeAll() {
        tabs = []
        selectedID = nil
    }
}

struct AIBrowserView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var browserTabs = AIBrowserTabs.shared
    /// 标签标题上限随字体缩放（标题尾部截断，地址类截断可接受）。
    private let tabTitleMaxWidth: CGFloat = 130
    @State private var urlText: String
    @State private var addressError: String?

    init(initialURL: String = "") {
        _urlText = State(initialValue: initialURL)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 地址栏 + 打开钮：长文案放不下改上下排，
                // 输入框不被按钮挤窄、按钮文字不截断
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        addressField
                        openButton
                    }
                    VStack(spacing: 8) {
                        addressField
                        openButton.frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, GlassTheme.pagePadding)
                .padding(.top, 10)
                if let addressError {
                    Label(addressError, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(GlassTheme.statusRed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, GlassTheme.pagePadding)
                        .padding(.top, 6)
                }
                Text(L10n.t("extras.browser.note", language))
                    .font(.caption).foregroundStyle(GlassTheme.readableSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, GlassTheme.pagePadding)
                    .padding(.vertical, 8)

                if !browserTabs.tabs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(browserTabs.tabs) { tab in
                                HStack(spacing: 6) {
                                    Image(systemName: "globe").font(.caption)
                                    Text(tab.title).lineLimit(1).truncationMode(.tail).frame(maxWidth: tabTitleMaxWidth)
                                    Button {
                                        browserTabs.close(tab)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                    }
                                    .accessibilityLabel(L10n.tf("extras.browser.closeTabA11y", language, tab.title))
                                }
                                .font(.subheadline)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 44)
                                .background(Capsule().fill(
                                    browserTabs.selectedID == tab.id
                                        ? GlassTheme.accent.opacity(0.35)
                                        : Color.primary.opacity(0.08)))
                                .contentShape(Capsule())
                                .onTapGesture {
                                    browserTabs.selectedID = tab.id
                                    urlText = tab.url.absoluteString
                                }
                            }
                        }
                        .padding(.horizontal, GlassTheme.pagePadding)
                    }
                    .padding(.bottom, 8)
                }

                if let tab = browserTabs.selectedTab {
                    AIWebView(url: tab.url)
                        .id(tab.id)
                } else {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "safari.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(.white)
                            .frame(width: 72, height: 72)
                            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(LinearGradient(
                                    colors: [Color(hex: "#0B63CE"), Color(hex: "#0B6E8C")],
                                    startPoint: .topLeading, endPoint: .bottomTrailing)))
                        Text(L10n.t("extras.browser.noTabs", language)).font(.title3.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(L10n.t("extras.browser.noTabsHint", language))
                            .font(.footnote).foregroundStyle(GlassTheme.readableSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                    Spacer()
                }
            }
            .glassPage()
            .navigationTitle(L10n.t("chat.browser", language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("extras.browser.closeAll", language)) { browserTabs.closeAll() }
                        .disabled(browserTabs.tabs.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
            .onAppear {
                if let tab = browserTabs.selectedTab {
                    urlText = tab.url.absoluteString
                } else if !urlText.isEmpty {
                    openFromAddressBar()
                }
            }
        }
    }

    private var addressField: some View {
        TextField("https://example.com", text: $urlText)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .glassField()
            .onSubmit { openFromAddressBar() }
    }

    private var openButton: some View {
        Button(L10n.t("extras.browser.open", language)) { openFromAddressBar() }
            .lineLimit(2).minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .buttonStyle(.glass)
    }

    private func openFromAddressBar() {
        // 地址栏是用户本人输入：允许私网/本机地址（看路由器后台等）；
        // AI browser_open 走默认校验，私网/回环/内嵌凭据一律拦截。
        switch AIBrowserURL.validate(urlText, allowPrivateNetwork: true) {
        case .success(let url):
            addressError = nil
            urlText = url.absoluteString
            browserTabs.open(url)
        case .failure(let error):
            addressError = error.message
        }
    }
}

struct AIWebView: UIViewRepresentable {
    var url: URL
    func makeUIView(context: Context) -> WKWebView { WKWebView() }
    func updateUIView(_ webView: WKWebView, context: Context) {
        if webView.url != url {
            webView.load(URLRequest(url: url))
        }
    }
}

/// AI browser_open 工具：用 WKWebView 真加载页面并运行 JavaScript，
/// 取渲染后的正文文本（innerText）交回助手；失败时回退抓 HTML 剥文本。
/// 地址栏 / browser_open 共用的 URL 校验：只许 http/https 且带主机名。
/// AI 发起的打开（allowPrivateNetwork=false，默认）另拦截回环/私网/
/// 链路本地/localhost/.local 等本机与内网目标和 URL 内嵌凭据，
/// 防模型（或被网页内容诱导）拿浏览器探内网服务；用户在地址栏
/// 手动输入时传 true，不拦私网。注意：这里只查字面主机名/IP，
/// 公网域名 DNS 解析到私网地址（rebinding）不在字面校验范围内。
enum AIBrowserURL {
    struct Failure: Error, Equatable { var message: String }
    static func validate(_ raw: String,
                         allowPrivateNetwork: Bool = false) -> Result<URL, Failure> {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(Failure(message: L10n.c("extras.url.empty"))) }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased() else {
            return .failure(Failure(message: L10n.cf("extras.url.invalid", raw)))
        }
        guard ["http", "https"].contains(scheme) else {
            return .failure(Failure(message: L10n.cf("extras.url.scheme", scheme)))
        }
        guard let host = url.host, !host.isEmpty else {
            return .failure(Failure(message: L10n.cf("extras.url.noHost", raw)))
        }
        if !allowPrivateNetwork, isBlockedForAI(url) {
            return .failure(Failure(message: L10n.cf("extras.url.invalid", host)))
        }
        return .success(url)
    }

    /// AI 打开/跳转的目标是否应拦截：内嵌凭据、非 http/https、
    /// 或主机是回环/私网/链路本地/localhost/.local 等非公网目标。
    static func isBlockedForAI(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return true }
        if url.user != nil || url.password != nil { return true }
        return isNonPublicHost(host)
    }

    /// 字面主机名/IP 是否非公网：localhost、*.localhost、*.local、
    /// *.home.arpa、回环/私网/链路本地/CGNAT/组播/保留段的
    /// IPv4（含整数/十六进制/八进制/少段等 inet_aton 变体写法）
    /// 与 IPv6（含 v4-mapped/NAT64 内嵌 IPv4）。
    static func isNonPublicHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespaces).lowercased()
        // 全角句点等 IDNA 分隔符归一、百分号编码解码，防变体写法绕过
        for dot in ["。", "．", "｡"] {
            host = host.replacingOccurrences(of: dot, with: ".")
        }
        host = host.removingPercentEncoding ?? host
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        while host.hasSuffix(".") { host.removeLast() }
        if let zone = host.firstIndex(of: "%") {
            host = String(host[..<zone])
        }
        guard !host.isEmpty else { return true }
        if host == "localhost" || host.hasSuffix(".localhost")
            || host.hasSuffix(".local") || host.hasSuffix(".home.arpa") {
            return true
        }
        if host.contains(":") {
            guard let groups = parseIPv6(host) else { return true }
            return isNonPublicIPv6(groups)
        }
        if let value = parseIPv4Value(host) {
            return isNonPublicIPv4(value)
        }
        // 形似数字 IP 却解析不了（如 999.1.1.1、1.2.3.4.5）：不放行，
        // 免得系统解析器按别的口径理解成内网地址。
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        if labels.allSatisfy({ label in
            let text = String(label)
            if text.hasPrefix("0x") {
                return text.count > 2 && text.dropFirst(2).allSatisfy({ $0.isHexDigit })
            }
            return !text.isEmpty && text.allSatisfy({ $0.isNumber })
        }) {
            return true
        }
        return false
    }

    private static func isNonPublicIPv4(_ value: UInt32) -> Bool {
        let a = value >> 24
        let b = (value >> 16) & 0xff
        switch a {
        case 0, 10, 127: return true                 // 本网段/私网/回环
        case 100: return (64...127).contains(b)      // CGNAT（含 Tailscale）
        case 169: return b == 254                    // 链路本地
        case 172: return (16...31).contains(b)       // 私网
        case 192:
            return b == 168                          // 私网
                || (value >> 8) == 0xC00000          // 192.0.0.0/24 特殊用途
                || (value >> 8) == 0xC00002          // 192.0.2.0/24 文档段
        case 198:
            return b == 18 || b == 19                // 基准测试段
                || (value >> 8) == 0xC63364          // 198.51.100.0/24 文档段
        case 203: return (value >> 8) == 0xCB0071    // 203.0.113.0/24 文档段
        default: return a >= 224                     // 组播 + 保留 + 广播
        }
    }

    /// inet_aton 口径解析 IPv4：1–4 段，每段可十进制/八进制(0 前缀)/
    /// 十六进制(0x 前缀)，少段时末段占剩余字节。非数字主机名返回 nil。
    private static func parseIPv4Value(_ host: String) -> UInt32? {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(labels.count) else { return nil }
        var parts: [UInt32] = []
        for label in labels {
            guard let part = parseIPv4Part(String(label)) else { return nil }
            parts.append(part)
        }
        for part in parts.dropLast() where part > 255 { return nil }
        let lastLimit: UInt32 = parts.count == 4 ? 255
            : parts.count == 3 ? 0xffff
            : parts.count == 2 ? 0xffffff : 0xffffffff
        guard let last = parts.last, last <= lastLimit else { return nil }
        var value: UInt32 = 0
        for (index, part) in parts.dropLast().enumerated() {
            value |= part << UInt32(24 - index * 8)
        }
        return value | last
    }

    private static func parseIPv4Part(_ label: String) -> UInt32? {
        guard !label.isEmpty else { return nil }
        if label.hasPrefix("0x") {
            let digits = String(label.dropFirst(2))
            guard !digits.isEmpty,
                  digits.allSatisfy({ $0.isHexDigit }) else { return nil }
            return UInt32(digits, radix: 16)
        }
        guard label.allSatisfy({ $0.isNumber }) else { return nil }
        if label.count > 1, label.hasPrefix("0") {
            guard label.allSatisfy({ ("0"..."7").contains($0) }) else { return nil }
            return UInt32(label, radix: 8)
        }
        return UInt32(label, radix: 10)
    }

    /// 解析 IPv6 为 8 组 16 位（含 :: 压缩与尾部内嵌 IPv4）；失败返回 nil。
    private static func parseIPv6(_ host: String) -> [UInt16]? {
        var text = host
        var tailGroups: [UInt16] = []
        if text.contains(".") {
            guard let colon = text.lastIndex(of: ":") else { return nil }
            let v4Text = String(text[text.index(after: colon)...])
            guard let value = parseIPv4Value(v4Text),
                  v4Text.split(separator: ".").count == 4 else { return nil }
            tailGroups = [UInt16(value >> 16), UInt16(value & 0xffff)]
            text = String(text[..<colon])
            if text.hasSuffix(":") { text += ":" }   // "::ffff:1.2.3.4" 切尾后补回 ::
        }
        let halves = text.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }
        func groups(_ part: String) -> [UInt16]? {
            if part.isEmpty { return [] }
            var out: [UInt16] = []
            for label in part.split(separator: ":", omittingEmptySubsequences: false) {
                guard !label.isEmpty, label.count <= 4,
                      label.allSatisfy({ $0.isHexDigit }),
                      let value = UInt16(label, radix: 16) else { return nil }
                out.append(value)
            }
            return out
        }
        guard let head = groups(halves[0]) else { return nil }
        if halves.count == 1 {
            let all = head + tailGroups
            return all.count == 8 ? all : nil
        }
        guard let tail = groups(halves[1]) else { return nil }
        let known = head + tail + tailGroups
        guard known.count < 8 else { return nil }
        return head + Array(repeating: 0, count: 8 - known.count) + tail + tailGroups
    }

    private static func isNonPublicIPv6(_ g: [UInt16]) -> Bool {
        guard g.count == 8 else { return true }
        if g.allSatisfy({ $0 == 0 }) { return true }              // :: 未指定
        if g[0..<7].allSatisfy({ $0 == 0 }), g[7] == 1 { return true }  // ::1 回环
        if (g[0] & 0xffc0) == 0xfe80 { return true }              // fe80::/10 链路本地
        if (g[0] & 0xfe00) == 0xfc00 { return true }              // fc00::/7 唯一本地
        if (g[0] & 0xff00) == 0xff00 { return true }              // ff00::/8 组播
        if g[0] == 0x2001, g[1] == 0x0db8 { return true }        // 文档段
        // v4-mapped ::ffff:a.b.c.d 与 NAT64 64:ff9b::a.b.c.d：按内嵌 IPv4 判
        let embedded = (UInt32(g[6]) << 16) | UInt32(g[7])
        if g[0..<5].allSatisfy({ $0 == 0 }), g[5] == 0xffff {
            return isNonPublicIPv4(embedded)
        }
        if g[0] == 0x0064, g[1] == 0xff9b, g[2..<6].allSatisfy({ $0 == 0 }) {
            return isNonPublicIPv4(embedded)
        }
        return false
    }

    /// 回传文本截断并标注（先由调用方脱敏，这里只截断标注）。
    static func truncated(_ text: String, limit: Int = 8000) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit))
            + "\n" + L10n.cf("extras.browser.truncated", text.count, limit)
    }
}

enum AIBrowserTool {
    static func fetchText(urlString: String) async -> String {
        let url: URL
        switch AIBrowserURL.validate(urlString) {
        case .success(let valid): url = valid
        case .failure(let error): return L10n.cf("extras.browser.invalidURL", error.message)
        }
        // AI 打开的页面进浏览器标签列表，用户可在浏览器页查看
        await MainActor.run { AIBrowserTabs.shared.open(url) }
        if let rendered = await AIBrowserRenderer.shared.renderText(url: url),
           !rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "[\(url.absoluteString)]\n" + AIBrowserURL.truncated(rendered)
        }
        do {
            var req = URLRequest(url: url)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 30
            // ephemeral 不落 Cookie/缓存；重定向逐跳复查，跳到私网/内嵌
            // 凭据地址直接拒绝（公网跨域重定向正常跟随）。
            let session = URLSession(configuration: .ephemeral,
                                     delegate: AIBrowserRedirectGuard(),
                                     delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: req)
            if let finalURL = response.url, AIBrowserURL.isBlockedForAI(finalURL) {
                return L10n.cf("extras.browser.invalidURL", finalURL.host ?? "")
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let html = String(decoding: data.prefix(400_000), as: UTF8.self)
            let plain = stripHTML(html)
            return "[\(url.absoluteString) HTTP \(status)]\n" + AIBrowserURL.truncated(plain)
        } catch {
            return L10n.cf("extras.browser.fetchFailed", error.localizedDescription)
        }
    }

    static func stripHTML(_ html: String) -> String {
        var text = html
        for pattern in [#"(?is)<script.*?</script>"#, #"(?is)<style.*?</style>"#,
                        #"(?is)<noscript.*?</noscript>"#, #"(?s)<[^>]+>"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }
}

/// browser_open 回退抓取的重定向守卫：每一跳都复查目标，
/// 跳到回环/私网/链路本地/.local 或内嵌凭据地址就拒绝跟随。
final class AIBrowserRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url, AIBrowserURL.isBlockedForAI(url) {
            completionHandler(nil)
        } else {
            completionHandler(request)
        }
    }
}

/// 后台 WKWebView 渲染器：加载页面、等 JS 跑完、取 document.body.innerText。
@MainActor
final class AIBrowserRenderer: NSObject, WKNavigationDelegate {
    static let shared = AIBrowserRenderer()
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<String?, Never>?
    private var timeoutTask: Task<Void, Never>?

    func renderText(url: URL) async -> String? {
        finish(nil)   // 上一个未完成的先收尾，避免 continuation 泄漏
        let config = WKWebViewConfiguration()
        // AI 渲染用非持久数据仓：Cookie/localStorage/缓存不落盘、
        // 不与手动浏览器共享登录态，渲染完即弃。
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844),
                             configuration: config)
        view.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15"
        view.navigationDelegate = self
        webView = view
        return await withCheckedContinuation { cont in
            continuation = cont
            timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                self.finish(nil)
            }
            view.load(URLRequest(url: url, timeoutInterval: 25))
        }
    }

    private func finish(_ text: String?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.stopLoading()
        webView = nil
        continuation?.resume(returning: text)
        continuation = nil
    }

    /// 导航守卫：初始地址已校验，但页面重定向/JS 跳转可能去私网，
    /// 每一跳复查；非 http/https（如 file:/自定义 scheme）同样拒绝。
    /// 注：子资源请求（img/fetch）不走导航代理，字面校验拦不住，
    /// 非持久数据仓至少保证不带手动浏览器的登录态去请求。
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url,
           AIBrowserURL.isBlockedForAI(url) {
            decisionHandler(.cancel)
            // 只有主框架被拦才收尾整次渲染；子框架（如私网 iframe）
            // 取消该框架即可，不误杀主页面。
            if webView === self.webView,
               navigationAction.targetFrame?.isMainFrame ?? true {
                finish(nil)
            }
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 给页面 JS 一点时间渲染动态内容，再取正文
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard self.webView === webView else { return }
            let result = try? await webView.evaluateJavaScript(
                "document.body ? document.body.innerText : ''")
            self.finish(result as? String)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(nil)
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        finish(nil)
    }
}

// MARK: - 相机

struct AICameraPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    var onImage: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: AICameraPicker
        init(_ parent: AICameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImage(image)
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - 附件加载

/// 图片附件编码纯逻辑：真像素封顶与体积降级步进。
/// 旧实现用 UIGraphicsImageRenderer 默认 format（scale=屏幕倍率 3x），
/// target 是 point 尺寸，相机大图实际输出约 4704px、JPEG 数 MB，
/// 服务商拒收换成 [Unsupported Image]；相册截图内容平坦体积小才没事。
enum AIImageEncodingLogic {
    /// 输出最长边真像素上限
    static let maxPixelSide = 1568
    /// JPEG 字节上限，base64 后约 2MB，不超服务商常见限制
    static let maxJPEGBytes = 1_500_000

    /// 目标像素尺寸：长边封顶、不放大、宽高比不变、最小 1px。
    /// 入参为方向校正后的源像素（UIImage.size 已含 orientation 交换）。
    static func targetPixelSize(sourceWidth: Int, sourceHeight: Int,
                                maxSide: Int = maxPixelSide) -> (width: Int, height: Int) {
        let w = max(1, sourceWidth), h = max(1, sourceHeight)
        let long = max(w, h)
        guard long > maxSide else { return (w, h) }
        let ratio = Double(maxSide) / Double(long)
        return (max(1, Int((Double(w) * ratio).rounded())),
                max(1, Int((Double(h) * ratio).rounded())))
    }

    struct Attempt: Equatable {
        var maxSide: Int
        var quality: Double
    }

    /// 编码步进：先封顶 0.8 质量，超体积逐级降质量/尺寸。
    /// 小图不放大，步进长边不超过源长边。
    static func attempts(sourceLongSide: Int) -> [Attempt] {
        let base = min(maxPixelSide, max(1, sourceLongSide))
        let raw: [(Double, Double)] = [(1, 0.8), (1, 0.65), (0.8, 0.65),
                                       (0.64, 0.6), (0.5, 0.55)]
        var result: [Attempt] = []
        for (fraction, quality) in raw {
            let side = max(1, Int((Double(base) * fraction).rounded()))
            let attempt = Attempt(maxSide: side, quality: quality)
            if result.last != attempt { result.append(attempt) }
        }
        return result
    }

    /// 当前步进编码结果是否可接受；最后一步无论大小都接受（已尽力降级）。
    static func accepts(byteCount: Int, attemptIndex: Int, attemptCount: Int) -> Bool {
        byteCount <= maxJPEGBytes || attemptIndex >= attemptCount - 1
    }
}

enum AIAttachmentLoader {
    /// 图片压缩到最长边 1568 真像素后 JPEG base64，随消息发给视觉模型。
    /// 相机/相册/文件图片统一此路径；renderer format scale=1，
    /// 输出像素即 target，不被屏幕倍率放大。超体积逐级降级。
    static func imageAttachment(_ image: UIImage, name: String = "photo.jpg") -> AIAttachment? {
        // image.size 为方向校正后的 point 尺寸，乘 image.scale 得源像素
        let sourceWidth = Int((image.size.width * image.scale).rounded())
        let sourceHeight = Int((image.size.height * image.scale).rounded())
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        let attempts = AIImageEncodingLogic.attempts(
            sourceLongSide: max(sourceWidth, sourceHeight))
        for (index, attempt) in attempts.enumerated() {
            let target = AIImageEncodingLogic.targetPixelSize(
                sourceWidth: sourceWidth, sourceHeight: sourceHeight,
                maxSide: attempt.maxSide)
            let targetSize = CGSize(width: target.width, height: target.height)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
            // draw(in:) 按 imageOrientation 校正方向，输出不再带旋转标记
            let resized = renderer.image { context in
                // opaque 画布默认黑底：透明图（PNG 截图/贴纸）
                // 先填白再画，透明区不变成黑块；不透明照片
                // 全覆盖画布，填白无影响
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: targetSize))
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            guard let data = resized.jpegData(
                compressionQuality: CGFloat(attempt.quality)) else { continue }
            if AIImageEncodingLogic.accepts(
                byteCount: data.count, attemptIndex: index,
                attemptCount: attempts.count) {
                return AIAttachment(kind: .image, name: name, mimeType: "image/jpeg",
                                    base64: data.base64EncodedString())
            }
        }
        return nil
    }

    /// 文本解码依次试 UTF-8、UTF-16、GB18030（兼容 GBK 中文文件），都不行算二进制。
    static func decodeText(_ data: Data) -> String? {
        let slice = data.prefix(200_000)
        if let text = String(data: slice, encoding: .utf8) { return text }
        // UTF-16 只认 BOM，免得把 GBK 字节误解成 UTF-16 乱码
        if slice.starts(with: [0xFF, 0xFE]) || slice.starts(with: [0xFE, 0xFF]),
           let text = String(data: slice, encoding: .utf16) { return text }
        let gb18030 = String.Encoding(rawValue:
            CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: slice, encoding: gb18030)
    }

}


// MARK: - 文件选择器（UIKit 直接呈现，拷贝模式多选）

/// UIDocumentPicker asCopy 多选：不用 SwiftUI fileImporter
///（真机出现过点文件没反应，同备份导入旧坑）。
final class AIFilePickerPresenter: NSObject, UIDocumentPickerDelegate {
    private static var retained: AIFilePickerPresenter?
    private var onPick: (([URL]) -> Void)?
    private var presenting = false

    func present(onPick: @escaping ([URL]) -> Void) {
        guard !presenting, let top = Self.topViewController() else { return }
        presenting = true
        self.onPick = onPick
        Self.retained = self
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController,
                        didPickDocumentsAt urls: [URL]) {
        finish(controller) { [weak self] in
            self?.onPick?(urls)
            self?.onPick = nil
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(controller) { [weak self] in self?.onPick = nil }
    }

    private func finish(_ controller: UIDocumentPickerViewController,
                        then: @escaping () -> Void) {
        let complete = { [weak self] in
            self?.presenting = false
            Self.retained = nil
            then()
        }
        if let coordinator = controller.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in complete() }
        } else if controller.presentingViewController != nil {
            controller.dismiss(animated: true, completion: complete)
        } else {
            complete()
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
            ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

// MARK: - 附件大图（附加能力；消息内已直接显示真实内容）

struct AIAttachmentPreviewView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @Environment(\.dismiss) private var dismiss
    let attachment: AIAttachment

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if attachment.kind == .image,
                       !AIAttachmentLoader.isSensitiveAttachment(attachment),
                       let base64 = attachment.base64 {
                        AIAttachmentBase64ImageView(
                            base64: base64,
                            cacheKey: "\(attachment.id.uuidString)-preview",
                            maxWidth: UIScreen.main.bounds.width - 28,
                            maxHeight: UIScreen.main.bounds.height * 0.78,
                            maxPixelSize: 2400)
                            .clipShape(RoundedRectangle(cornerRadius: 16,
                                                        style: .continuous))
                    } else {
                        AIAttachmentDirectView(attachment: attachment,
                                               language: language)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassPage()
            .navigationTitle(attachment.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.t("chat.done", language)) { dismiss() }
                }
            }
        }
    }
}
