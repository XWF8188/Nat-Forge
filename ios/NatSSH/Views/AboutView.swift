import SwiftUI

// MARK: - 关于（关于 NatSSH / 隐私政策）
//
// 结构参照同类 App 的关于区（Wen 截图），隐私政策章节结构参照
// https://openminis.app/privacy-policy.html 的目录组织，正文按
// NatSSH 实际数据流原创，不照抄对方文本。
// 隐私正文 8 语全文（L10nPrivacy.swift）。

struct AboutSettingsSection: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans

    var body: some View {
        GlassCard(title: L10n.t("settings.about", language), shadow: false, collapseKey: "about") {
            aboutLink(L10n.t("about.app", language), icon: "info.circle") { AboutAppView() }
            GlassDivider()
            aboutLink(L10n.t("about.privacy", language), icon: "hand.raised") { PrivacyPolicyView() }
        }
    }

    private func aboutLink<Destination: View>(
        _ title: String, icon: String, @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack {
                Label(title, systemImage: icon)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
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

private var appVersionText: String {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    return "\(version) (\(build))"
}

struct AboutAppView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans

    var body: some View {
        ScrollView {
            LazyVStack(spacing: GlassTheme.cardSpacing) {
                // 图标与名称/版本横排填满，简介整行在下，不留大块空缺
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 14) {
                        appIcon
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("NatSSH")
                                .font(.title.bold())
                            Text(String(format: L10n.t("about.version", language), appVersionText))
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(GlassTheme.readableSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    Text(L10n.t("about.intro", language))
                        .font(.callout)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                GlassCard(title: L10n.t("about.links", language), shadow: false) {
                    VStack(spacing: 0) {
                        linkRow(L10n.t("about.homepage", language), icon: "globe",
                                url: "https://github.com/XWF8188/Nat-Forge")
                        GlassDivider()
                    }
                    Text(L10n.t("about.acknowledgements", language))
                        .font(.headline)
                    Text(L10n.t("about.ackBody", language))
                        .font(.callout)
                }
            }
            .padding(GlassTheme.pagePadding)
        }
        .glassPage()
        .navigationTitle(L10n.t("settings.about", language))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var appIcon: some View {
        if let icon = Bundle.main.appIconImage {
            Image(uiImage: icon)
                .resizable()
                .scaledToFill()
        } else {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(GlassTheme.accent.opacity(0.18))
                .overlay {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(GlassTheme.accent)
                }
        }
    }

    private func linkRow(_ title: String, icon: String, url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Label(title, systemImage: icon)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right.square")
                    .font(.footnote)
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
            // 整行可点：原来只有文字一行约 22pt，右侧空白与卡片
            // 内边距点不到，真机表现为很难点出
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private extension Bundle {
    /// 从包内 CFBundleIcons 读取 App 图标，读不到返回 nil 走占位。
    var appIconImage: UIImage? {
        guard let icons = infoDictionary?["CFBundleIcons"] as? [String: Any],
              let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
              let files = primary["CFBundleIconFiles"] as? [String],
              let name = files.last else { return nil }
        return UIImage(named: name)
    }
}

struct PrivacyPolicyView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans

    private func t(_ key: String) -> String { L10n.t(key, language) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: GlassTheme.cardSpacing) {
                GlassCard(title: t("about.privacy"), shadow: false) {
                    Text(t("privacy.effective"))
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                    Text(t("privacy.intro"))
                }
                section("privacy.s1t", ["privacy.s1a"])
                section("privacy.s2t", ["privacy.s2a"])
                section("privacy.s3t", ["privacy.s3a", "privacy.s3b", "privacy.s3d"])
                section("privacy.s4t", ["privacy.s4a", "privacy.s4b", "privacy.s4c"])
                section("privacy.s5t", ["privacy.s5a", "privacy.s5b"])
                section("privacy.s6t", ["privacy.s6a", "privacy.s6b", "privacy.s6c", "privacy.s6d"])
                section("privacy.s7t", ["privacy.s7a"])
                section("privacy.s8t", ["privacy.s8a"])
                section("privacy.s9t", ["privacy.s9a"])
                section("privacy.s10t", ["privacy.s10a"])
                section("privacy.s11t", ["privacy.s11a"])
            }
            .padding(GlassTheme.pagePadding)
        }
        .glassPage()
        .navigationTitle(t("about.privacy"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ titleKey: String, _ paragraphKeys: [String]) -> some View {
        GlassCard(title: t(titleKey), shadow: false) {
            ForEach(paragraphKeys, id: \.self) { key in
                Text(t(key))
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
