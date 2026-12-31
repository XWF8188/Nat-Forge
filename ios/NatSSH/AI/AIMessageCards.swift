import SwiftUI
import UIKit

// MARK: - 思考卡（灰色斜体小字，可折叠，默认折叠）

struct AIReasoningView: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    var text: String
    var isStreaming: Bool = false
    @State private var expanded = AIToolCardLogic.defaultExpanded

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 折叠按钮与复制按钮平级（不嵌套 Button）：折叠时也能整篇复制思考全文；
            // 流式生成中复制的是已生成部分，标签明说不冒充整篇
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain")
                            .font(.caption)
                        Text(L10n.t(isStreaming ? "chat.thinking" : "cards.reasoning", language))
                            .font(.caption.bold())
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(L10n.tf("cards.lines", language, AIToolCardLogic.lineCount(text)))
                            .font(.caption)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        Spacer()
                    }
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                AICopyButton(text: text, label: L10n.t(isStreaming ? "cards.copyGenerated" : "cards.copyFull", language), iconOnly: true)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold())
                        .foregroundStyle(GlassTheme.readableSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t(expanded ? "cards.reasoning.collapse" : "cards.reasoning.expand", language))
            }
            if expanded {
                AISelectableText(text: text, font: AIFont.footnoteItalic(),
                                 color: UIColor(GlassTheme.readableSecondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - 工具卡片（运行脚本 + 工具输出，NeoServer 样式 / Liquid Glass 主题）

struct AIToolCardsView: View {
    var message: AIMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let command = message.toolCommand, !command.isEmpty {
                AIScriptCard(toolName: message.toolName,
                             sourceLabel: message.toolSource,
                             command: command,
                             durationSeconds: message.toolDurationSeconds,
                             succeeded: message.toolSucceeded ?? true)
            }
            AIToolOutputCard(output: message.content,
                             succeeded: message.toolSucceeded ?? true)
        }
    }
}

/// 「运行脚本 x.xs」卡：绿色终端图标+成功勾，折叠显示脚本前两行，
/// 展开显示「脚本」区 + 复制 + 等宽代码块。默认折叠。
struct AIScriptCard: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    var toolName: String?
    /// MCP 工具来源（「MCP · 服务器名 / 工具名」），非 MCP 为 nil
    var sourceLabel: String? = nil
    var command: String
    var durationSeconds: Double?
    var succeeded: Bool
    @State private var expanded = AIToolCardLogic.defaultExpanded
    /// 工具图标框（固定小字体）。
    private let iconSize: CGFloat = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: sourceLabel == nil
                              ? "terminal.fill" : "puzzlepiece.extension.fill")
                            .font(.body)
                            .foregroundStyle(.white)
                            .frame(width: iconSize, height: iconSize)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(GlassTheme.solidGreen))
                        Image(systemName: succeeded
                              ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(succeeded ? GlassTheme.statusGreen : GlassTheme.statusRed)
                            .background(Circle().fill(Color(.systemBackground)))
                            .offset(x: 4, y: 4)
                    }
                    Text(sourceLabel ?? AIToolCardLogic.scriptTitle(toolName: toolName))
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    let duration = AIToolCardLogic.durationText(durationSeconds)
                    if !duration.isEmpty {
                        Text(duration)
                            .font(.caption)
                            .foregroundStyle(GlassTheme.readableSecondary)
                            .monospacedDigit()
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold())
                        .foregroundStyle(GlassTheme.readableSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                HStack {
                    Text(L10n.t(sourceLabel != nil ? "cards.params"
                         : (toolName == "browser_open" ? "cards.url" : "cards.script"), language))
                        .font(.caption.bold())
                        .foregroundStyle(GlassTheme.readableSecondary)
                    Spacer()
                    AICopyButton(text: command)
                }
                AISelectableText(text: command, font: AIFont.monoCallout(),
                                 color: UIColor.white.withAlphaComponent(0.92))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(red: 0.07, green: 0.07, blue: 0.12)))
            } else {
                AISelectableText(text: AIToolCardLogic.preview(command),
                                 font: AIFont.monoCaption(), color: UIColor(GlassTheme.readableSecondary),
                                 maxLines: AIToolCardLogic.previewLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(GlassTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedGlassCard(cornerRadius: GlassTheme.cardRadius, shadow: false)
    }
}

/// 「工具输出 · 行数」卡：左竖线，折叠/展开，复制按钮，等宽灰字。默认折叠。
struct AIToolOutputCard: View {
    @AppStorage("appLanguage") private var language: AppLanguage = .zhHans
    var output: String
    var succeeded: Bool
    @State private var expanded = AIToolCardLogic.defaultExpanded

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill((succeeded ? GlassTheme.statusGreen : GlassTheme.statusRed).opacity(0.55))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet")
                                .font(.caption.bold())
                            Text(L10n.t("cards.toolOutput", language))
                                .font(.subheadline.bold())
                                .lineLimit(2).minimumScaleFactor(0.85)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            Text("· \(AIToolCardLogic.lineCount(output))")
                                .font(.caption)
                                .foregroundStyle(GlassTheme.readableSecondary)
                                .monospacedDigit()
                        }
                        .foregroundStyle(.primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    // 折叠时也可见：整篇复制工具输出全文（不是折叠预览那两行）
                    AICopyButton(text: output, label: L10n.t("cards.copyFull", language))
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.bold())
                            .foregroundStyle(GlassTheme.readableSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t(expanded ? "cards.toolOutput.collapse" : "cards.toolOutput.expand", language))
                }
                AISelectableText(text: expanded ? output : AIToolCardLogic.preview(output),
                                 font: AIFont.monoCaption(),
                                 color: UIColor(GlassTheme.readableSecondary),
                                 maxLines: expanded ? 0 : AIToolCardLogic.previewLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(GlassTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .themedGlassCard(cornerRadius: GlassTheme.cardRadius, shadow: false)
    }
}
