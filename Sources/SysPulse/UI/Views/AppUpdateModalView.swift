import SwiftUI
import AppKit

public struct AppUpdateModalView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var updater = AppUpdateManager.shared
    let theme: LiquidGlassTheme
    let onClose: () -> Void

    public init(theme: LiquidGlassTheme, onClose: @escaping () -> Void) {
        self.theme = theme
        self.onClose = onClose
    }

    private var isDark: Bool {
        colorScheme == .dark
    }

    private var softTealTint: Color {
        isDark ? Color(red: 0.34, green: 0.85, blue: 0.72) : Color(red: 0.04, green: 0.50, blue: 0.39)
    }

    private var softTealFill: Color {
        Color(red: 0.12, green: 0.68, blue: 0.54).opacity(isDark ? 0.24 : 0.14)
    }

    private var rowDivider: some View {
        Divider()
            .overlay(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Text("检查更新")
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)

                HStack {
                    Spacer()

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .pointingHandOnHover()
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Group {
                switch updater.state {
                case .idle, .checking:
                    checkingView
                case .upToDate(let currentVersion, let checkedAt):
                    upToDateView(currentVersion: currentVersion, checkedAt: checkedAt)
                case .updateAvailable(let release):
                    updateAvailableView(release: release)
                case .downloading(let release, let progress, let downloadedMB, let totalMB):
                    downloadingView(release: release, progress: progress, downloadedMB: downloadedMB, totalMB: totalMB)
                case .installing(let release, let statusMessage):
                    installingView(release: release, statusMessage: statusMessage)
                case .failed(let message):
                    failedView(message: message)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.22), value: updater.state.stateKey)
        }
    }

    // MARK: - Subviews for States

    private var checkingView: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView()
                .controlSize(.regular)
                .scaleEffect(1.1)
            Text("正在检查更新…")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(theme.primaryText)
            Text("正在查询 Rabbit-Spec/SysPulse-macOS 最新版本")
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(theme.secondaryText)
            Spacer()
        }
        .padding(24)
    }

    private func upToDateView(currentVersion: String, checkedAt: String) -> some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 12) {
                PowerGlassAppIconView(size: 64, forcedColorScheme: colorScheme)

                Text("SysPulse 已是最新版本")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)

                Text("当前版本 v\(currentVersion) · 上次检查 \(checkedAt)")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
            }

            Spacer()

            rowDivider
                .padding(.bottom, 16)

            HStack(spacing: 10) {
                secondaryCapsuleButton(title: "访问 GitHub 仓库", icon: "arrow.up.right.square") {
                    NSWorkspace.shared.open(AppUpdateManager.repoWebURL)
                }

                Spacer()

                primaryCapsuleButton(title: "重新检查", icon: "arrow.triangle.2.circlepath") {
                    updater.checkForUpdates(userInitiated: false, forceRefresh: true)
                }
            }
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 24)
    }

    private func updateAvailableView(release: GitHubReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("发现新版本 v\(release.version)")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.primaryText)

                        Text("v\(AppMetadata.version) → v\(release.version)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(softTealTint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(softTealFill))
                    }

                    Text("发布于 \(release.publishedAt)")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(theme.secondaryText)
                }

                Spacer()

                if let sizeText = release.formattedSize {
                    Text(sizeText)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 12)

            rowDivider

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    if !release.title.isEmpty && release.title != release.tagName && release.title != "v\(release.version)" {
                        Text(release.title)
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.primaryText)
                            .padding(.bottom, 2)
                    }

                    ChangelogMarkdownView(
                        markdown: release.releaseNotes,
                        theme: theme,
                        isDark: isDark
                    )
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(maxHeight: .infinity)

            rowDivider
                .padding(.bottom, 14)

            HStack(spacing: 10) {
                secondaryCapsuleButton(title: "在 GitHub 中查看", icon: "safari") {
                    NSWorkspace.shared.open(release.htmlURL)
                }

                Spacer()

                primaryCapsuleButton(title: "下载并安装", icon: "arrow.down.circle.fill") {
                    withAnimation(.snappy(duration: 0.25)) {
                        updater.downloadAndInstall(release)
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 24)
    }

    private func downloadingView(release: GitHubReleaseInfo, progress: Double, downloadedMB: Double, totalMB: Double) -> some View {
        VStack(spacing: 16) {
            Spacer()

            PowerGlassAppIconView(size: 56, forcedColorScheme: colorScheme)

            VStack(spacing: 5) {
                Text("正在下载 SysPulse v\(release.version)…")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)

                Text(String(format: "%.1f MB / %.1f MB (%.0f%%)", downloadedMB, totalMB, progress * 100))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
            }

            ProgressView(value: min(1.0, max(0.0, progress)))
                .progressViewStyle(.linear)
                .tint(softTealTint)
                .frame(maxWidth: 340)

            secondaryCapsuleButton(title: "取消下载", icon: nil) {
                updater.cancelDownload()
            }

            Spacer()
        }
        .padding(24)
    }

    private func installingView(release: GitHubReleaseInfo, statusMessage: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView()
                .controlSize(.regular)
                .scaleEffect(1.1)
            Text("正在安装 SysPulse v\(release.version)")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(theme.primaryText)
            Text(statusMessage)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(theme.secondaryText)
            Spacer()
        }
        .padding(24)
    }

    private func failedView(message: String) -> some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.14))
                        .frame(width: 54, height: 54)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.orange)
                }

                Text("检查或下载更新时遇到问题")
                    .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)

                Text(message)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }

            Spacer()

            rowDivider
                .padding(.bottom, 16)

            HStack(spacing: 10) {
                secondaryCapsuleButton(title: "前往 Releases 下载", icon: "arrow.up.right.square") {
                    NSWorkspace.shared.open(AppUpdateManager.releasesWebURL)
                }

                Spacer()

                primaryCapsuleButton(title: "重试", icon: "arrow.clockwise") {
                    updater.checkForUpdates(userInitiated: false, forceRefresh: true)
                }
            }
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 24)
    }

    private func primaryCapsuleButton(title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isDark ? Color.black : Color.white)
            .padding(.horizontal, 18)
            .frame(height: 32)
            .background(Capsule(style: .continuous).fill(isDark ? Color.white : Color(white: 0.15)))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    private func secondaryCapsuleButton(title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
            }
            .foregroundStyle(theme.primaryText)
            .padding(.horizontal, 15)
            .frame(height: 32)
            .background(
                Capsule(style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }
}

// MARK: - Rich Markdown Renderer for GitHub Release Notes

struct ChangelogMarkdownView: View {
    let markdown: String
    let theme: LiquidGlassTheme
    let isDark: Bool

    private enum MarkdownBlock: Identifiable {
        case heading(id: Int, level: Int, text: String)
        case bullet(id: Int, indentLevel: Int, text: String)
        case numbered(id: Int, indentLevel: Int, prefix: String, text: String)
        case quote(id: Int, text: String)
        case codeBlock(id: Int, code: String)
        case divider(id: Int)
        case paragraph(id: Int, text: String)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .bullet(let id, _, _),
                 .numbered(let id, _, _, _),
                 .quote(let id, _),
                 .codeBlock(let id, _),
                 .divider(let id),
                 .paragraph(let id, _):
                return id
            }
        }
    }

    private var parsedBlocks: [MarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var inCodeBlock = false
        var codeBuffer: [String] = []
        var nextId = 0

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    nextId += 1
                    blocks.append(.codeBlock(id: nextId, code: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll()
                    inCodeBlock = false
                } else {
                    inCodeBlock = true
                }
                continue
            }

            if inCodeBlock {
                codeBuffer.append(line)
                continue
            }

            if trimmed.isEmpty {
                continue
            }

            // Horizontal divider
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                nextId += 1
                blocks.append(.divider(id: nextId))
                continue
            }

            // Heading (#, ##, ###, ####)
            if trimmed.hasPrefix("#") {
                var level = 0
                for ch in trimmed {
                    if ch == "#" {
                        level += 1
                    } else {
                        break
                    }
                }
                let rest = String(trimmed.dropFirst(level)).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty && level <= 6 {
                    nextId += 1
                    blocks.append(.heading(id: nextId, level: level, text: rest))
                    continue
                }
            }

            // Count leading indentation spaces/tabs
            var leadingSpaces = 0
            for ch in line {
                if ch == " " {
                    leadingSpaces += 1
                } else if ch == "\t" {
                    leadingSpaces += 2
                } else {
                    break
                }
            }
            let indentLevel = min(3, leadingSpaces / 2)

            // Unordered list item (- , * , + , • )
            if let bulletContent = Self.extractBulletContent(from: trimmed) {
                nextId += 1
                blocks.append(.bullet(id: nextId, indentLevel: indentLevel, text: bulletContent))
                continue
            }

            // Ordered list item (1. , 2. , etc.)
            if let (numPrefix, numContent) = Self.extractNumberedContent(from: trimmed) {
                nextId += 1
                blocks.append(.numbered(id: nextId, indentLevel: indentLevel, prefix: numPrefix, text: numContent))
                continue
            }

            // Blockquote (> )
            if trimmed.hasPrefix(">") {
                let quoteText = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !quoteText.isEmpty {
                    nextId += 1
                    blocks.append(.quote(id: nextId, text: quoteText))
                    continue
                }
            }

            // Normal paragraph
            nextId += 1
            blocks.append(.paragraph(id: nextId, text: trimmed))
        }

        if !codeBuffer.isEmpty {
            nextId += 1
            blocks.append(.codeBlock(id: nextId, code: codeBuffer.joined(separator: "\n")))
        }

        return blocks
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(parsedBlocks) { block in
                switch block {
                case .heading(_, let level, let text):
                    renderHeading(level: level, text: text)

                case .bullet(_, let indentLevel, let text):
                    renderBullet(indentLevel: indentLevel, text: text)

                case .numbered(_, let indentLevel, let prefix, let text):
                    renderNumbered(indentLevel: indentLevel, prefix: prefix, text: text)

                case .quote(_, let text):
                    renderQuote(text: text)

                case .codeBlock(_, let code):
                    renderCodeBlock(code: code)

                case .divider:
                    Divider()
                        .overlay(theme.dividerColor.opacity(0.6))
                        .padding(.vertical, 4)

                case .paragraph(_, let text):
                    renderInlineMarkdown(text, baseFontSize: 12.5, defaultWeight: .regular)
                        .lineSpacing(3.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private func renderHeading(level: Int, text: String) -> some View {
        let fontSize: CGFloat = level == 1 ? 14.5 : (level == 2 ? 13.5 : 12.8)
        VStack(alignment: .leading, spacing: 4) {
            renderInlineMarkdown(text, baseFontSize: fontSize, defaultWeight: .bold)
                .foregroundStyle(theme.primaryText)
        }
        .padding(.top, level <= 2 ? 6 : 3)
        .padding(.bottom, 1)
    }

    @ViewBuilder
    private func renderBullet(indentLevel: Int, text: String) -> some View {
        let isTopLevel = indentLevel == 0
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(isTopLevel ? "•" : "◦")
                .font(.system(size: isTopLevel ? 13 : 12, weight: .bold, design: .rounded))
                .foregroundStyle(isTopLevel ? Color.cyan : theme.secondaryText)

            renderInlineMarkdown(
                text,
                baseFontSize: isTopLevel ? 12.5 : 12.0,
                defaultWeight: .regular,
                secondaryLevel: !isTopLevel
            )
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(indentLevel) * 15)
    }

    @ViewBuilder
    private func renderNumbered(indentLevel: Int, prefix: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(prefix)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.cyan)

            renderInlineMarkdown(text, baseFontSize: 12.5, defaultWeight: .regular)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(indentLevel) * 15)
    }

    @ViewBuilder
    private func renderQuote(text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.cyan.opacity(0.75))
                .frame(width: 3)

            renderInlineMarkdown(text, baseFontSize: 12.0, defaultWeight: .regular, secondaryLevel: true)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
        )
    }

    @ViewBuilder
    private func renderCodeBlock(code: String) -> some View {
        Text(code)
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(theme.primaryText.opacity(0.92))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isDark ? Color.black.opacity(0.28) : Color.black.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(theme.cardBorder, lineWidth: 0.6)
                    )
            )
    }

    private func renderInlineMarkdown(
        _ rawText: String,
        baseFontSize: CGFloat,
        defaultWeight: Font.Weight = .regular,
        secondaryLevel: Bool = false
    ) -> Text {
        let baseColor = secondaryLevel ? theme.primaryText.opacity(0.84) : theme.primaryText.opacity(0.94)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)

        if var attributed = try? AttributedString(markdown: rawText, options: options) {
            for run in attributed.runs {
                let intent = run.inlinePresentationIntent ?? []
                if intent.contains(.code) {
                    attributed[run.range].font = .system(size: baseFontSize - 0.5, weight: .semibold, design: .monospaced)
                    attributed[run.range].foregroundColor = isDark
                        ? Color(red: 0.36, green: 0.88, blue: 0.98)
                        : Color(red: 0.04, green: 0.48, blue: 0.72)
                    attributed[run.range].backgroundColor = isDark
                        ? Color.cyan.opacity(0.16)
                        : Color.cyan.opacity(0.11)
                } else if intent.contains(.stronglyEmphasized) {
                    attributed[run.range].font = .system(size: baseFontSize, weight: .bold, design: .rounded)
                    attributed[run.range].foregroundColor = theme.primaryText
                } else if intent.contains(.emphasized) {
                    attributed[run.range].font = .system(size: baseFontSize, weight: defaultWeight, design: .rounded).italic()
                    attributed[run.range].foregroundColor = baseColor
                } else {
                    attributed[run.range].font = .system(size: baseFontSize, weight: defaultWeight, design: .rounded)
                    attributed[run.range].foregroundColor = baseColor
                }
            }
            return Text(attributed)
        }

        return Text(rawText)
            .font(.system(size: baseFontSize, weight: defaultWeight, design: .rounded))
            .foregroundColor(baseColor)
    }

    private static func extractBulletContent(from trimmed: String) -> String? {
        for prefix in ["- ", "* ", "+ ", "• "] {
            if trimmed.hasPrefix(prefix) {
                let content = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                return content.isEmpty ? nil : content
            }
        }
        return nil
    }

    private static func extractNumberedContent(from trimmed: String) -> (String, String)? {
        guard let dotIndex = trimmed.firstIndex(of: ".") else { return nil }
        let numberPart = trimmed[..<dotIndex]
        guard !numberPart.isEmpty, numberPart.count <= 3, numberPart.allSatisfy(\.isNumber) else {
            return nil
        }
        let afterDot = trimmed[trimmed.index(after: dotIndex)...]
        guard afterDot.first == " " else { return nil }
        let content = String(afterDot).trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return ("\(numberPart).", content)
    }
}
