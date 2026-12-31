import SwiftUI

/// 设置页「日志」分区：说明脱敏口径 + 条数，点进列表查看/导出/清空。
struct AppLogSettingsSection: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @ObservedObject private var store = AppLogStore.shared

    var body: some View {
        GlassCard(title: L10n.t("applog.title", language), shadow: false,
                  collapseKey: "appLog", defaultExpanded: false) {
            Text(L10n.t("applog.desc", language))
                .font(.footnote)
                .foregroundStyle(GlassTheme.readableSecondary)
            NavigationLink {
                AppLogListView()
            } label: {
                HStack(spacing: 8) {
                    Label(L10n.t("applog.view", language),
                          systemImage: "list.bullet.rectangle")
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(String(format: L10n.t("applog.count", language),
                                store.entries.count))
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .monospacedDigit()
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.right")
                        .font(.footnote)
                        .foregroundStyle(GlassTheme.readableSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct AppLogListView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    @ObservedObject private var store = AppLogStore.shared
    @State private var filter: AppLogCategory?
    @State private var showClearConfirm = false

    private var visibleEntries: [AppLogEntry] {
        // 最新在上
        store.entries.reversed().filter {
            filter == nil || $0.category == filter
        }
    }

    var body: some View {
        List {
            if visibleEntries.isEmpty {
                Text(L10n.t("applog.empty", language))
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
            ForEach(visibleEntries) { entry in
                row(entry)
            }
        }
        .navigationTitle(L10n.t("applog.title", language))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker(L10n.t("applog.title", language), selection: $filter) {
                        Text(L10n.t("applog.filterAll", language))
                            .tag(AppLogCategory?.none)
                        ForEach(AppLogCategory.allCases) { category in
                            Label(L10n.t(category.titleKey, language),
                                  systemImage: category.icon)
                                .tag(AppLogCategory?.some(category))
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(L10n.t("applog.filterAll", language))
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: store.exportText(language: language)) {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(store.entries.isEmpty)
                .accessibilityLabel(L10n.t("applog.export", language))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(store.entries.isEmpty)
                .accessibilityLabel(L10n.t("applog.clear", language))
            }
        }
        .confirmationDialog(
            L10n.t("applog.clearConfirmTitle", language),
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button(L10n.t("applog.clear", language), role: .destructive) {
                store.clear()
            }
            Button(L10n.t("common.cancel", language), role: .cancel) {}
        } message: {
            Text(L10n.t("applog.clearConfirmMessage", language))
        }
    }

    private func row(_ entry: AppLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // 级别 + 类别：长语言同排挤压时改上下排，不硬撑单行
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    levelText(entry)
                    Spacer(minLength: 8)
                    categoryText(entry)
                }
                VStack(alignment: .leading, spacing: 2) {
                    levelText(entry)
                    categoryText(entry)
                }
            }
            Text(AppLogStore.operationTitle(entry.operation,
                                            language: language))
                .font(.subheadline.bold())
            Text(detailLine(entry))
                .font(.caption)
                .foregroundStyle(GlassTheme.readableSecondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    private func levelText(_ entry: AppLogEntry) -> some View {
        Text(L10n.t(entry.level.titleKey, language))
            .font(.caption.bold())
            .lineLimit(2).minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(levelColor(entry.level))
    }

    private func categoryText(_ entry: AppLogEntry) -> some View {
        Text(L10n.t(entry.category.titleKey, language))
            .font(.caption)
            .lineLimit(2).minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(GlassTheme.readableSecondary)
    }

    private func detailLine(_ entry: AppLogEntry) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.localeID)
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        var parts = [formatter.string(from: entry.date)]
        if let serverName = entry.serverName {
            parts.append("\(L10n.t("applog.server", language)): \(serverName)")
        }
        if let success = entry.success {
            parts.append(L10n.t(success ? "applog.success" : "applog.failure",
                                language))
        }
        if let errorCode = entry.errorCode {
            parts.append("\(L10n.t("applog.errorCode", language)): \(errorCode)")
        }
        if let durationMs = entry.durationMs {
            parts.append("\(durationMs) ms")
        }
        if !entry.appVersion.isEmpty {
            parts.append("v\(entry.appVersion)")
        }
        return parts.joined(separator: " · ")
    }

    private func levelColor(_ level: AppLogLevel) -> Color {
        switch level {
        case .info: return GlassTheme.statusGreen
        case .warning: return GlassTheme.statusYellow
        case .error: return GlassTheme.statusRed
        }
    }
}
