import SwiftUI
import AppKit

enum ClipboardCacheAccent {
    /// 琥珀铜（呼应剪贴板图标的黄铜夹与木框配色，且与现有 8 个模块主题色错开）
    static let color = Color(red: 0.78, green: 0.56, blue: 0.24)
    static let light = Color(red: 0.88, green: 0.70, blue: 0.38)
}

private extension ClipboardCacheMonitor {
    var statusTint: Color {
        if readFailed || level >= 50 { return .red }
        if scanning || level >= 10 || deliveryFailed { return .orange }
        return bytes == nil ? .secondary : .green
    }

    var summaryLine: String {
        if scanning { return "正在扫描共享剪贴板缓存目录元数据…" }
        if readFailed { return "无法读取缓存目录，请授予 SysPulse 完全磁盘访问权限后重试" }
        guard let checkedAt else { return "等待首次检查（\(checkInterval.statusSummary)）" }
        let timeText = checkedAt.formatted(date: .omitted, time: .standard)
        return "上次检查 \(timeText) · 共 \(fileCount) 个归档文件"
    }
}

struct ClipboardCacheDetailView: View {
    let theme: LiquidGlassTheme
    private let monitor = ClipboardCacheMonitor.shared
    private let toggles = FeatureToggleManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var openError = false
    @State private var actionErrorMessage: String?
    @State private var hoveredTile: TreemapTile?

    private static let summaryTileID = UUID(uuidString: "00000000-0000-0000-0000-00000000C11B")!

    private struct TreemapTile: Identifiable, Equatable {
        let id: UUID
        let title: String
        let relativePath: String
        let bytes: Int64
        let share: Double
        let modifiedAt: Date?
        let entryURL: URL?
        let isSummary: Bool
        let accent: Color

        var sizeText: String { ClipboardCacheUsage.formatted(bytes) }
        var shareText: String { String(format: "%.1f%%", share * 100.0) }
    }

    var body: some View {
        VStack(spacing: 12) {
            headerSummaryCard
            usageOverviewCard
            topEntriesCard
            bottomInfoRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(theme.primaryText)
        .onAppear {
            guard toggles.enablePluginClipboardCache, (monitor.checkInterval != .manual || monitor.bytes == nil) else { return }
            monitor.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard toggles.enablePluginClipboardCache, monitor.checkInterval != .manual else { return }
            monitor.refresh()
        }
        .onChange(of: monitor.checkedAt) { _, _ in
            hoveredTile = nil
        }
    }

    // MARK: - 顶部概览与操作卡片

    private var headerSummaryCard: some View {
        HStack(spacing: 14) {
            PluginArtworkIconView(
                kind: .clipboardCache,
                size: 56,
                forcedColorScheme: colorScheme
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("剪贴板缓存监控")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.primaryText)

                    Text("v\(PluginModuleType.clipboardCache.version)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(ClipboardCacheAccent.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ClipboardCacheAccent.color.opacity(0.14)))

                    Text("10 GB / 50 GB 分级提醒")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(ClipboardCacheAccent.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ClipboardCacheAccent.color.opacity(0.16)))

                    statusPill(text: monitor.stateText, tint: monitor.statusTint)
                }

                Text(monitor.summaryLine)
                    .font(.system(size: 11.5))
                    .foregroundStyle(monitor.readFailed ? Color.orange : theme.secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 10) {
                Button {
                    monitor.refresh()
                } label: {
                    HStack(spacing: 6) {
                        if monitor.scanning {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        Text(monitor.scanning ? "检查中…" : "立即刷新")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(theme.pillFill)
                            .overlay(Capsule().strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
                    )
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .disabled(monitor.scanning)
                .opacity(monitor.scanning ? 0.65 : 1.0)

                Button {
                    openDirectory()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11.5, weight: .bold))
                        Text("打开缓存目录")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ClipboardCacheAccent.color))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .disabled(!monitor.directoryExists)
                .opacity(monitor.directoryExists ? 1.0 : 0.45)
                .help(monitor.directoryExists ? "在访达中查看共享剪贴板缓存目录" : "缓存目录尚未生成或不可访问")
            }
        }
        .padding(16)
        .background(theme.studioCardFill, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
    }

    // MARK: - 占用与阈值卡片

    private var usageOverviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(monitor.sizeText)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.primaryText)

                statusPill(text: monitor.stateText, tint: monitor.statusTint)

                if monitor.bytes != nil && !monitor.readFailed {
                    Text("\(monitor.fileCount) 个文件")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(theme.pillFill))
                }

                Spacer()

                Text(monitor.checkInterval.statusSummary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText)
            }

            if let bytes = monitor.bytes {
                VStack(spacing: 6) {
                    thresholdBar(bytes: bytes)
                    thresholdScale
                }
            }

            if monitor.readFailed {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange)
                    Text("无法读取共享剪贴板缓存目录，请在系统设置中为 SysPulse 授予「完全磁盘访问权限」后刷新。")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange)
                    Spacer()
                    secondaryPillButton(title: "完全磁盘访问设置", systemImage: "lock.shield") {
                        SystemPermissionManager.shared.openFullDiskAccessSettings()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.orange.opacity(0.10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.8))
                )
            } else if monitor.bytes == 0 && !monitor.directoryExists {
                Text("系统尚未生成缓存目录，生成后会自动纳入统计。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.secondaryText)
            }

            if openError {
                Text("访达未能打开缓存目录，请刷新后重试。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.orange)
            }

            if let actionErrorMessage {
                Text(actionErrorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.orange)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.studioCardFill, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
    }

    private func thresholdBar(bytes: Int64) -> some View {
        let ratio = min(max(Double(bytes) / 50_000_000_000.0, 0), 1.0)
        let barGradient: LinearGradient = {
            if monitor.level >= 50 {
                return LinearGradient(colors: [.orange, .red], startPoint: .leading, endPoint: .trailing)
            }
            if monitor.level >= 10 {
                return LinearGradient(colors: [ClipboardCacheAccent.color, .orange], startPoint: .leading, endPoint: .trailing)
            }
            return LinearGradient(colors: [ClipboardCacheAccent.light, ClipboardCacheAccent.color], startPoint: .leading, endPoint: .trailing)
        }()

        return GeometryReader { proxy in
            let w = proxy.size.width
            let fillW = ratio > 0 ? max(w * ratio, 6) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(theme.pillFill)
                if fillW > 0 {
                    Capsule()
                        .fill(barGradient)
                        .frame(width: min(fillW, w))
                }
                Rectangle()
                    .fill(Color.orange.opacity(0.85))
                    .frame(width: 1.5, height: 12)
                    .offset(x: max(0, w * 0.2 - 0.75))
            }
        }
        .frame(height: 8)
        .accessibilityLabel("占 50 GB 警告阈值的比例")
    }

    private var thresholdScale: some View {
        GeometryReader { proxy in
            if proxy.size.width >= 280 {
                let reminderX = min(max(proxy.size.width * 0.2, 82), proxy.size.width - 102)
                ZStack(alignment: .leading) {
                    HStack {
                        Text("0 GB")
                        Spacer()
                        Text("警告 50 GB").foregroundStyle(.red)
                    }
                    Text("提醒 10 GB")
                        .foregroundStyle(.orange)
                        .position(x: reminderX, y: 8)
                }
            } else {
                HStack {
                    Text("0 GB")
                    Spacer()
                    Text("提醒 10 GB").foregroundStyle(.orange)
                    Spacer()
                    Text("50 GB").foregroundStyle(.red)
                }
            }
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .foregroundStyle(theme.secondaryText)
        .frame(height: 16)
    }

    // MARK: - 缓存大文件（Squarified Treemap）

    private var treemapTiles: [TreemapTile] {
        let positiveEntries = monitor.topEntries.filter { $0.bytes > 0 }
        guard !positiveEntries.isEmpty else { return [] }

        let topSum = positiveEntries.reduce(Int64(0)) { $0 + $1.bytes }
        let totalBytes = max(monitor.bytes ?? topSum, topSum, 1)

        var tiles: [TreemapTile] = []
        var mergedSmallCount = 0
        var mergedSmallBytes: Int64 = 0

        for (idx, entry) in positiveEntries.enumerated() {
            let share = Double(entry.bytes) / Double(totalBytes)
            // 仅保留前 3 名以及占比 >= 0.8% 的条目作为独立色块，避免极小长尾文件压成不可读毛刺。
            if idx < 3 || share >= 0.008 {
                let accent: Color = idx < 3 ? ClipboardCacheAccent.color : ClipboardCacheAccent.light
                tiles.append(
                    TreemapTile(
                        id: entry.tileID,
                        title: entry.url.lastPathComponent,
                        relativePath: entry.relativePath,
                        bytes: entry.bytes,
                        share: share,
                        modifiedAt: entry.modifiedAt,
                        entryURL: entry.url,
                        isSummary: false,
                        accent: accent
                    )
                )
            } else {
                mergedSmallCount += 1
                mergedSmallBytes += entry.bytes
            }
        }

        let unlistedCount = max(0, monitor.fileCount - positiveEntries.count)
        let unlistedBytes = max(Int64(0), (monitor.bytes ?? 0) - topSum)
        let otherCount = unlistedCount + mergedSmallCount
        let otherBytes = unlistedBytes + mergedSmallBytes
        if otherCount > 0 && otherBytes > 0 {
            tiles.append(
                TreemapTile(
                    id: Self.summaryTileID,
                    title: "其他 \(otherCount) 个文件",
                    relativePath: "其余占比极小或未单独展开的缓存文件",
                    bytes: otherBytes,
                    share: Double(otherBytes) / Double(totalBytes),
                    modifiedAt: nil,
                    entryURL: nil,
                    isSummary: true,
                    accent: .secondary
                )
            )
        }
        return tiles
    }

    private var topEntriesCard: some View {
        let tiles = treemapTiles

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("缓存大文件", systemImage: "square.grid.3x2.fill")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)

                if monitor.fileCount > 0 {
                    Text("前 \(monitor.topEntries.count) / \(monitor.fileCount) 项")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(ClipboardCacheAccent.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ClipboardCacheAccent.color.opacity(0.14)))
                }

                Spacer(minLength: 10)

                if let tile = hoveredTile {
                    HStack(spacing: 6) {
                        Text(tile.relativePath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let modifiedAt = tile.modifiedAt {
                            Text("· \(modifiedAt.formatted(date: .numeric, time: .shortened))")
                        }
                        Text("· \(tile.sizeText) (\(tile.shareText))")
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.primaryText)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
                } else {
                    Text("仅统计元数据 · 点击色块在访达中定位")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.secondaryText)
                }
            }

            if monitor.readFailed {
                Text("授权完全磁盘访问权限并刷新后，此处将按体积占比展示最大的归档文件。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.secondaryText)
                    .padding(.vertical, 6)
                Spacer(minLength: 0)
            } else if tiles.isEmpty {
                let emptyText: String = {
                    if monitor.bytes == nil { return "等待扫描完成后展示缓存大文件。" }
                    if monitor.fileCount > 0 { return "当前缓存文件均为 0 B，无法生成面积分布图。" }
                    return "当前缓存目录内没有普通文件。"
                }()
                Text(emptyText)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.secondaryText)
                    .padding(.vertical, 6)
                Spacer(minLength: 0)
            } else {
                GeometryReader { proxy in
                    let bounds = CGRect(origin: .zero, size: proxy.size)
                    let rects = computeRects(for: tiles, in: bounds)
                    ZStack(alignment: .topLeading) {
                        ForEach(tiles) { tile in
                            if let rect = rects[tile.id], rect.width >= 3, rect.height >= 3 {
                                TreemapTileCell(
                                    tile: tile,
                                    rect: rect,
                                    theme: theme,
                                    colorScheme: colorScheme,
                                    isHovered: hoveredTile?.id == tile.id,
                                    onHoverChange: { hovering in
                                        if hovering {
                                            hoveredTile = tile
                                        } else if hoveredTile?.id == tile.id {
                                            hoveredTile = nil
                                        }
                                    },
                                    onSelect: {
                                        if let url = tile.entryURL {
                                            NSWorkspace.shared.activateFileViewerSelecting([url])
                                        } else {
                                            openDirectory()
                                        }
                                    },
                                    onCopyPath: tile.entryURL.map { url in
                                        { copyPath(url.path) }
                                    },
                                    onMoveToTrash: tile.entryURL.map { url in
                                        { moveToTrash(url) }
                                    }
                                )
                            }
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.studioCardFill, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
    }

    private func computeRects(for tiles: [TreemapTile], in bounds: CGRect) -> [UUID: CGRect] {
        let inputs = tiles.map { SquarifiedTreemapLayout.InputItem(id: $0.id, weight: Double(max(1, $0.bytes))) }
        let rawRects = SquarifiedTreemapLayout.layout(items: inputs, in: bounds)
        return rawRects.mapValues { r in
            let x = r.minX.rounded()
            let y = r.minY.rounded()
            let w = max(1, r.maxX.rounded() - x)
            let h = max(1, r.maxY.rounded() - y)
            return CGRect(x: x, y: y, width: w, height: h)
        }
    }

    private struct TreemapTileCell: View {
        let tile: TreemapTile
        let rect: CGRect
        let theme: LiquidGlassTheme
        let colorScheme: ColorScheme
        let isHovered: Bool
        let onHoverChange: (Bool) -> Void
        let onSelect: () -> Void
        let onCopyPath: (() -> Void)?
        let onMoveToTrash: (() -> Void)?

        var body: some View {
            let tileW = max(2, rect.width - 4)
            let tileH = max(2, rect.height - 4)
            let showTitle = tileW >= 62 && tileH >= 28
            let showSize = tileW >= 78 && tileH >= 44
            let showShare = tileW >= 120 && tileH >= 64

            Button(action: onSelect) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    tile.accent.opacity(isHovered ? (colorScheme == .dark ? 0.56 : 0.42) : (colorScheme == .dark ? 0.36 : 0.25)),
                                    tile.accent.opacity(isHovered ? (colorScheme == .dark ? 0.40 : 0.28) : (colorScheme == .dark ? 0.22 : 0.14))
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isHovered ? tile.accent.opacity(0.95) : tile.accent.opacity(0.35),
                                    lineWidth: 1.0
                                )
                        )

                    if showTitle {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Image(systemName: tile.isSummary ? "square.stack.3d.down.right" : "doc.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(tile.accent)
                                    .accessibilityHidden(true)
                                Text(tile.title)
                                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(theme.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            if showSize {
                                HStack(spacing: 6) {
                                    Text(tile.sizeText)
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(theme.primaryText.opacity(0.9))
                                    if showShare {
                                        Text(tile.shareText)
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(theme.secondaryText)
                                    }
                                }
                            }
                        }
                        .padding(7)
                    }
                }
                .frame(width: tileW, height: tileH)
            }
            .buttonStyle(.plain)
            .frame(width: tileW, height: tileH)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .pointingHandOnHover()
            .help("\(tile.relativePath) · \(tile.sizeText) (\(tile.shareText))")
            .onHover(perform: onHoverChange)
            .contextMenu {
                if tile.isSummary {
                    Button("在访达中打开缓存目录") {
                        onSelect()
                    }
                } else {
                    Button("在访达中显示") {
                        onSelect()
                    }
                    if let onCopyPath {
                        Button("复制完整路径") {
                            onCopyPath()
                        }
                    }
                    if let onMoveToTrash {
                        Divider()
                        Button("移入废纸篓", role: .destructive) {
                            onMoveToTrash()
                        }
                    }
                }
            }
            .offset(x: rect.minX + 2, y: rect.minY + 2)
        }
    }

    // MARK: - 底部双列说明卡片

    private var bottomInfoRow: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("桌面通知与轮询策略", systemImage: "bell.badge")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    Spacer()
                    statusPill(text: notificationText, tint: notificationTint)
                    secondaryPillButton(title: "通知设置", systemImage: "gearshape") {
                        SystemPermissionManager.shared.openNotificationSettings()
                    }
                }

                HStack(spacing: 8) {
                    Text("检查周期")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(ClipboardCacheCheckInterval.allCases) { option in
                            let selected = monitor.checkInterval == option
                            Button {
                                monitor.setCheckInterval(option)
                            } label: {
                                Text(option.title)
                                    .font(.system(size: 11, weight: selected ? .bold : .medium, design: .rounded))
                                    .foregroundStyle(selected ? Color.white : theme.secondaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(selected ? ClipboardCacheAccent.color : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                            .pointingHandOnHover()
                        }
                    }
                    .padding(3)
                    .background(
                        Capsule()
                            .fill(theme.pillFill)
                            .overlay(Capsule().strokeBorder(theme.studioCardBorder, lineWidth: 0.7))
                    )
                }

                Text("每次升到新档位（10 GB / 50 GB）时提醒一次；单次检查直接跨过 50 GB 时只发出高占用警告，回落后再次上升可重新提醒。")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.primaryText)

                Text("SysPulse 退出或 Mac 睡眠时暂停检查，唤醒亮屏或重新启动后自动恢复，无常驻独立后台进程。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.studioCardFill, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))

            VStack(alignment: .leading, spacing: 10) {
                Label("监控目录与只读边界", systemImage: "folder")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))

                Text("~/Library/Group Containers/group.com.apple.coreservices.useractivityd/shared-pasteboard")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
                    )

                Text("统计整个目录及 archives 子目录的磁盘分配大小并按硬链接去重。仅读取文件元数据，不解析或展示剪贴板内容，也不自动删除文件。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.studioCardFill, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 组件辅助

    private func statusPill(text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.12)))
    }

    private func secondaryPillButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(theme.primaryText)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                Capsule()
                    .fill(theme.pillFill)
                    .overlay(Capsule().strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
            )
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    private var notificationText: String {
        if monitor.deliveryFailed { return "发送失败" }
        guard let allowed = monitor.notificationsAllowed else { return "待检查" }
        return allowed ? "已允许" : "未开启"
    }

    private var notificationTint: Color {
        if monitor.deliveryFailed { return .orange }
        guard let allowed = monitor.notificationsAllowed else { return .secondary }
        return allowed ? .green : .orange
    }

    private func openDirectory() {
        openError = !NSWorkspace.shared.open(ClipboardCacheUsage.directory)
    }

    private func copyPath(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
    }

    private func moveToTrash(_ url: URL) {
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                }.value
                hoveredTile = nil
                actionErrorMessage = nil
                monitor.refresh()
            } catch {
                actionErrorMessage = "无法移入废纸篓：\(error.localizedDescription)"
            }
        }
    }
}
