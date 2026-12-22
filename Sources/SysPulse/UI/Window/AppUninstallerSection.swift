import SwiftUI
import AppKit

// MARK: - 应用卸载、CLI 工具与启动项管理视图

public struct AppUninstallerSection: View {
    @Bindable var uninstaller = AppUninstallerEngine.shared
    @Bindable var startupManager = StartupItemManager.shared
    @Bindable var protectionStore = CleanProtectionStore.shared
    @Bindable var navState = StudioWindowNavigationState.shared
    let theme: LiquidGlassTheme
    var canvasWidth: CGFloat = 1200
    var canvasHeight: CGFloat = 822
    @Environment(\.colorScheme) private var colorScheme
    @State private var pendingCliUninstallTool: CommandLineToolItem? = nil

    private var contentW: CGFloat { max(1152, canvasWidth - 48) }
    private var contentH: CGFloat { max(684, canvasHeight - 79 - 59) }
    private var reviewCardH: CGFloat { max(480, contentH - 52 - 14 - 78 - 14 - 32 - 14) }

    public init(theme: LiquidGlassTheme, canvasWidth: CGFloat = 1200, canvasHeight: CGFloat = 822) {
        self.theme = theme
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
    }

    public var body: some View {
        ZStack {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("软件管理")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.primaryText)

                    Text("管理已安装应用、命令行工具、启动项与卸载残留。")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(theme.secondaryText)
                }
                .frame(width: contentW, height: 52, alignment: .leading)

                primaryActionCard
                    .frame(width: contentW, height: 78)

                section2Group
                    .frame(width: contentW, height: 32)

                appReviewItemsCard
                    .frame(width: contentW, height: reviewCardH)
            }
            .frame(width: contentW, height: contentH)
            .padding(.horizontal, 24)
            .padding(.top, 35)
            .padding(.bottom, 24)
            .onAppear {
                if uninstaller.installedApps.isEmpty && !uninstaller.isScanning {
                    uninstaller.startScan()
                }
                if startupManager.items.isEmpty && !startupManager.isScanning {
                    startupManager.startScan()
                }
            }

            if startupManager.isBtmSheetPresented {
                btmReportOverlay
            }
        }
        .alert(
            "请使用官方卸载程序",
            isPresented: Binding(
                get: { uninstaller.officialUninstallerAlertApp != nil },
                set: { if !$0 { uninstaller.officialUninstallerAlertApp = nil } }
            ),
            presenting: uninstaller.officialUninstallerAlertApp
        ) { app in
            Button("在访达中显示", role: .none) {
                NSWorkspace.shared.selectFile(app.bundleURL.path, inFileViewerRootedAtPath: app.bundleURL.deletingLastPathComponent().path)
                uninstaller.officialUninstallerAlertApp = nil
            }
            Button("好", role: .cancel) {
                uninstaller.officialUninstallerAlertApp = nil
            }
        } message: { app in
            Text(app.officialUninstallerMessage ?? "请运行应用自带的官方卸载程序。")
        }
        .alert(
            "确认卸载命令行工具",
            isPresented: Binding(
                get: { pendingCliUninstallTool != nil },
                set: { if !$0 { pendingCliUninstallTool = nil } }
            ),
            presenting: pendingCliUninstallTool
        ) { tool in
            Button("取消", role: .cancel) {
                pendingCliUninstallTool = nil
            }
            Button("卸载 \(tool.name)", role: .destructive) {
                uninstaller.uninstallCommandLineTool(tool)
                pendingCliUninstallTool = nil
            }
        } message: { tool in
            Text("将卸载 \(tool.displayTitle)（\(tool.formattedSize)）：\n\(tool.installURL.path)")
        }
    }

    // MARK: - 1. 扫描状态与主操作卡片

    private var primaryActionCard: some View {
        cardContainer {
            HStack(spacing: 0) {
                AnimatedModuleArtworkBadgeView(
                    size: 58,
                    isActive: uninstaller.isScanning || uninstaller.isUninstalling || startupManager.isScanning,
                    accentColor: Color(red: 0.45, green: 0.65, blue: 0.98)
                ) {
                    UninstallerArtworkIconView(size: 58, forcedColorScheme: colorScheme)
                }
                .padding(.leading, 24)
                .padding(.trailing, 20)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 8) {
                        Text(primaryStatusTitle)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.primaryText)

                        if uninstaller.isScanning || uninstaller.isUninstalling || startupManager.isScanning {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }

                    Text(primaryStatusSubtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }

                Spacer()

                actionButtonsGroup
                    .padding(.trailing, 22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var primaryStatusTitle: String {
        if uninstaller.selectedTab == .startupItems {
            if startupManager.isScanning { return "正在检索后台自启项与 LaunchAgents…" }
            let alerts = startupManager.issuesCount
            return alerts > 0
                ? "已发现 \(startupManager.allGroups.count) 款应用的 \(startupManager.items.count) 项启动服务，含 \(alerts) 项缺失/异常"
                : "共检测到 \(startupManager.allGroups.count) 款应用的 \(startupManager.items.count) 项自启服务（\(startupManager.enabledGroupsCount) 款已启用）"
        }
        if uninstaller.selectedTab == .commandLineTools {
            let cliBytes = uninstaller.commandLineTools.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return "已发现 \(uninstaller.commandLineTools.count) 项命令行工具，共占用 \(uninstaller.formatBytes(cliBytes))"
        }
        switch uninstaller.status {
        case .idle:
            return uninstaller.lastUninstallDescription
        case .scanning:
            return "正在全面排查应用、CLI 与残留…"
        case .completed:
            if uninstaller.selectedTab == .orphanedResidues {
                let resCount = uninstaller.visibleOrphanedResidues.count
                let resBytes = uninstaller.visibleOrphanedResidues.reduce(Int64(0)) { $0 + $1.sizeBytes }
                return uninstaller.selectedBytes > 0
                    ? "已发现 \(resCount) 项无主残留，当前选中释放 \(uninstaller.formattedSelectedBytes)"
                    : "已发现 \(resCount) 项无主残留，共占用 \(uninstaller.formatBytes(resBytes))"
            }
            return "已发现 \(uninstaller.installedApps.count) 款应用，当前选中释放 \(uninstaller.formattedSelectedBytes)"
        case .uninstalling:
            return "正在安全卸载选定项目…"
        case .finished(let freed, _):
            return "卸载完成！已释放 \(uninstaller.formatBytes(freed))"
        }
    }

    private var primaryStatusSubtitle: String {
        if uninstaller.selectedTab == .startupItems {
            return startupManager.statusMessage.isEmpty ? "支持实时禁用用户自启代理、清理失效 Plist 或调用系统设置登录项。" : startupManager.statusMessage
        }
        if uninstaller.selectedTab == .commandLineTools {
            return uninstaller.statusMessage.isEmpty ? "覆盖 Homebrew Cellar、~/.local/bin、/usr/local/bin 与 uv/pipx 独立环境。" : uninstaller.statusMessage
        }
        switch uninstaller.status {
        case .idle:
            return "扫描不会删除任何内容，系统核心与白名单目录受永久保护。"
        case .scanning(_, let currentApp):
            return currentApp.isEmpty ? "正在分析应用足迹、共享群组与沙盒残留…" : currentApp
        case .completed:
            if !uninstaller.statusMessage.isEmpty {
                return uninstaller.statusMessage
            }
            return "已选中 \(uninstaller.selectedItemIDs.count) 项，支持展开逐项复核或单独清理应用数据。"
        case .uninstalling(_, let currentApp):
            return currentApp.isEmpty ? "正在注销自启代理并安全清理文件…" : currentApp
        case .finished:
            return "应用及关联残留已彻底清理，系统空间已恢复清爽。"
        }
    }

    private var actionButtonsGroup: some View {
        HStack(spacing: 10) {
            if uninstaller.selectedTab == .startupItems {
                Button {
                    startupManager.loadPrivilegedBtmDump()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 11, weight: .bold))
                        Text("系统 BTM 诊断")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(Color.orange)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .disabled(startupManager.isBusy)

                Button {
                    startupManager.openSystemLoginItemsSettings()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text("系统登录项设置")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(theme.pillFill).overlay(Capsule().strokeBorder(theme.cardBorder, lineWidth: 0.8)))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()

                Button {
                    startupManager.startScan()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                        Text("刷新启动项")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(theme.pillFill).overlay(Capsule().strokeBorder(theme.cardBorder, lineWidth: 0.8)))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .disabled(startupManager.isScanning)
            } else {
                switch uninstaller.status {
                case .idle:
                    scanButton
                    optionsButton
                case .scanning:
                    Button {
                        uninstaller.cancelScan()
                    } label: {
                        Text("取消")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.secondaryText)
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                            .background(Capsule().fill(theme.pillFill).overlay(Capsule().strokeBorder(theme.cardBorder, lineWidth: 0.8)))
                    }
                    .buttonStyle(.plain)
                    .pointingHandOnHover()
                case .completed, .finished:
                    if !uninstaller.lastRemainingSystemExtensions.isEmpty && uninstaller.selectedTab == .installedApps {
                        Button {
                            startupManager.openSystemLoginItemsSettings()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .accessibilityHidden(true)
                                Text("系统扩展设置")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Capsule().fill(Color.orange.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .pointingHandOnHover()
                        .help("检测到残留系统扩展（\(uninstaller.lastRemainingSystemExtensions.joined(separator: "、"))），前往系统设置移除或重启生效")
                    }

                    Button {
                        uninstaller.startScan()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .bold))
                            Text("重新扫描")
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(theme.secondaryText)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Capsule().fill(theme.pillFill).overlay(Capsule().strokeBorder(theme.cardBorder, lineWidth: 0.8)))
                    }
                    .buttonStyle(.plain)
                    .pointingHandOnHover()

                    if uninstaller.selectedBytes > 0 {
                        Button {
                            uninstaller.executeUninstall()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 12, weight: .bold))
                                Text("立即卸载 (\(uninstaller.formattedSelectedBytes))")
                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                            .background(
                                Capsule()
                                    .fill(LinearGradient(
                                        colors: colorScheme == .dark
                                            ? [Color(red: 0.14, green: 0.48, blue: 0.98), Color(red: 0.24, green: 0.58, blue: 0.99)]
                                            : [Color(red: 0.08, green: 0.42, blue: 0.92), Color(red: 0.18, green: 0.52, blue: 0.96)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ))
                                    .shadow(color: Color.blue.opacity(colorScheme == .dark ? 0.32 : 0.25), radius: 4, y: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                        .pointingHandOnHover()
                    }
                    optionsButton
                case .uninstalling:
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    private var scanButton: some View {
        Button {
            uninstaller.startScan()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "eye.fill").font(.system(size: 12, weight: .bold))
                Text("扫描").font(.system(size: 13, weight: .bold, design: .rounded))
            }
            .foregroundStyle(theme.primaryText)
            .padding(.horizontal, 18)
            .frame(height: 34)
            .background(
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                    .overlay(Capsule().strokeBorder(colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12), lineWidth: 0.8))
            )
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    private var optionsButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                navState.openModal(tab: .cleaner)
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(theme.secondaryText)
                .frame(width: 34, height: 34)
                .background(Circle().fill(theme.pillFill).overlay(Circle().strokeBorder(theme.cardBorder, lineWidth: 0.8)))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    // MARK: - 2. 顶部 4 子视图切换栏

    private var section2Group: some View {
        HStack(spacing: 8) {
            StudioSegmentedTrack {
                ForEach(UninstallerSubTab.allCases) { tab in
                    subTabPill(tab)
                }
            }
            Spacer()
        }
        .frame(width: contentW, height: 32, alignment: .leading)
    }

    private func subTabPill(_ tab: UninstallerSubTab) -> some View {
        let isSelected = (uninstaller.selectedTab == tab)
        let badgeCount: Int = {
            switch tab {
            case .installedApps: return uninstaller.installedApps.count
            case .commandLineTools: return uninstaller.commandLineTools.count
            case .orphanedResidues: return uninstaller.visibleOrphanedResidues.count
            case .startupItems: return startupManager.allGroups.count
            }
        }()
        let hasIssueBadge = (tab == .startupItems && startupManager.issuesCount > 0)

        return StudioSegmentPill(
            title: tab.rawValue,
            icon: tab.iconName,
            badge: badgeCount > 0 ? "\(badgeCount)" : nil,
            badgeTint: hasIssueBadge ? .orange : nil,
            isSelected: isSelected,
            accentColor: .blue
        ) {
            uninstaller.selectedTab = tab
            if tab == .startupItems && startupManager.items.isEmpty && !startupManager.isScanning {
                startupManager.startScan()
            }
        }
    }

    private func startupFilterPill(_ filter: StartupFilterOption) -> some View {
        let isSelected = (startupManager.selectedFilter == filter)
        let count = startupManager.count(for: filter)
        let tint: Color = (filter == .issues) ? .orange : .blue

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                startupManager.selectedFilter = filter
            }
        } label: {
            HStack(spacing: 5) {
                Text(filter.rawValue)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? tint : theme.secondaryText)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(isSelected ? tint : theme.secondaryText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule(style: .continuous).fill(isSelected ? tint.opacity(0.16) : theme.pillFill))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? tint.opacity(0.13) : Color.clear)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? tint.opacity(0.36) : (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)),
                                lineWidth: 0.7
                            )
                    )
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    private func categoryPill(_ cat: AppCategoryFilter) -> some View {
        let isSelected = (uninstaller.selectedCategory == cat)
        let count = uninstaller.categoryCount(cat)
        let bytes = uninstaller.categoryBytes(cat)
        let tint = cat.themeColor

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                uninstaller.selectedCategory = cat
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: cat.iconName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isSelected ? tint : tint.opacity(0.75))
                Text(cat.displayName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? tint : theme.secondaryText)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(isSelected ? tint : theme.secondaryText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule(style: .continuous).fill(isSelected ? tint.opacity(0.16) : theme.pillFill))
                }
                if bytes > 0 {
                    Text(uninstaller.formatBytes(bytes))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isSelected ? tint.opacity(0.92) : theme.secondaryText.opacity(0.85))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? tint.opacity(0.13) : Color.clear)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? tint.opacity(0.36) : (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)),
                                lineWidth: 0.7
                            )
                    )
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    // MARK: - 3. 主列表工作区卡片 (4 模式统一对齐列)

    private var appReviewItemsCard: some View {
        cardContainer {
            VStack(spacing: 0) {
                if uninstaller.selectedTab == .installedApps {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AppCategoryFilter.allCases) { cat in
                                categoryPill(cat)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)

                    Divider().overlay(theme.dividerColor)
                } else if uninstaller.selectedTab == .startupItems {
                    HStack(spacing: 8) {
                        ForEach(StartupFilterOption.allCases) { filter in
                            startupFilterPill(filter)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)

                    Divider().overlay(theme.dividerColor)
                }

                toolbarHeader
                    .padding(.horizontal, 16)
                    .frame(height: 44)

                Divider().overlay(theme.dividerColor)

                if isCurrentTabScanningEmpty {
                    scanningPlaceholderView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isCurrentTabEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "tray")
                            .font(.system(size: 28))
                            .foregroundStyle(theme.secondaryText.opacity(0.6))
                        Text(activeSearchQueryEmpty ? "当前分类暂无项目" : "未找到匹配结果")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.secondaryText)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 4) {
                            switch uninstaller.selectedTab {
                            case .installedApps:
                                ForEach(uninstaller.filteredDisplayItems) { item in
                                    uninstallerRow(item: item)
                                }
                            case .commandLineTools:
                                ForEach(CommandLineToolSource.allCases) { source in
                                    let groupTools = uninstaller.filteredCommandLineTools.filter { $0.source == source }
                                    if !groupTools.isEmpty {
                                        let isCollapsed = uninstaller.collapsedCliSources.contains(source)
                                        let groupBytes = groupTools.reduce(Int64(0)) { $0 + $1.sizeBytes }
                                        Button {
                                            uninstaller.toggleCliSourceCollapsed(source)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(theme.secondaryText)
                                                    .frame(width: 14)
                                                    .accessibilityHidden(true)
                                                Text(source.rawValue)
                                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                                    .foregroundStyle(theme.primaryText)
                                                Text("\(groupTools.count)")
                                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                                    .foregroundStyle(Color.mint)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(Color.mint.opacity(0.12)))
                                                Spacer()
                                                Text(uninstaller.formatBytes(groupBytes))
                                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(theme.secondaryText)
                                            }
                                            .padding(.horizontal, 16)
                                            .frame(height: 30)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .pointingHandOnHover()

                                        if !isCollapsed {
                                            ForEach(groupTools) { tool in
                                                CliToolRowView(
                                                    tool: tool,
                                                    theme: theme,
                                                    onUninstall: { pendingCliUninstallTool = tool },
                                                    locateAction: { url in
                                                        NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: url.deletingLastPathComponent().path)
                                                    }
                                                )
                                            }
                                        }
                                    }
                                }
                            case .orphanedResidues:
                                ForEach(uninstaller.visibleOrphanedResidues) { res in
                                    uninstallerRow(item: .residue(res))
                                }
                            case .startupItems:
                                ForEach(startupManager.filteredGroups) { group in
                                    startupAppGroupRow(group)
                                }
                            }
                        }
                        .padding(.vertical, 7)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(width: contentW, height: reviewCardH, alignment: .top)
        }
    }

    private var isCurrentTabScanningEmpty: Bool {
        switch uninstaller.selectedTab {
        case .installedApps:
            return uninstaller.isScanning && uninstaller.installedApps.isEmpty
        case .commandLineTools:
            return uninstaller.isScanning && uninstaller.commandLineTools.isEmpty
        case .orphanedResidues:
            return uninstaller.isScanning && uninstaller.visibleOrphanedResidues.isEmpty
        case .startupItems:
            return startupManager.isScanning && startupManager.allGroups.isEmpty
        }
    }

    private var isCurrentTabEmpty: Bool {
        switch uninstaller.selectedTab {
        case .installedApps:
            return uninstaller.filteredDisplayItems.isEmpty
        case .commandLineTools:
            return uninstaller.filteredCommandLineTools.isEmpty
        case .orphanedResidues:
            return uninstaller.visibleOrphanedResidues.isEmpty
        case .startupItems:
            return startupManager.filteredGroups.isEmpty
        }
    }

    private var activeSearchQueryEmpty: Bool {
        uninstaller.selectedTab == .startupItems
            ? startupManager.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            : uninstaller.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var scanningPlaceholderView: some View {
        let scanMeta: (progress: Double?, currentText: String) = {
            if uninstaller.selectedTab == .startupItems {
                let text = startupManager.statusMessage.isEmpty ? "正在读取 LaunchAgents、LaunchDaemons 与系统登录项…" : startupManager.statusMessage
                return (nil, text)
            }
            if case .scanning(let progress, let currentApp) = uninstaller.status {
                return (min(max(progress, 0.02), 1.0), currentApp.isEmpty ? "正在扫描应用目录、沙盒容器与命令行工具…" : currentApp)
            }
            return (0.05, "正在准备扫描…")
        }()

        return VStack(spacing: 16) {
            Spacer()

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text(uninstaller.selectedTab == .startupItems ? "正在扫描启动项与后台服务…" : "正在扫描应用、命令行工具与残留…")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.primaryText)

                    if let progress = scanMeta.progress {
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.blue)
                    }
                }

                if let progress = scanMeta.progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(theme.gaugeTrack)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.14, green: 0.48, blue: 0.98), Color.blue],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(10, geo.size.width * progress))
                                .animation(.easeOut(duration: 0.2), value: progress)
                        }
                    }
                    .frame(maxWidth: 360)
                    .frame(height: 5.5)
                } else {
                    ProgressView()
                        .controlSize(.regular)
                        .padding(.vertical, 2)
                }

                Text(scanMeta.currentText)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 480)
            }

            HStack(spacing: 10) {
                scanCountPill(title: "已安装应用", count: uninstaller.installedApps.count, tint: .blue)
                scanCountPill(title: "命令行工具", count: uninstaller.commandLineTools.count, tint: .mint)
                scanCountPill(title: "卸载残留", count: uninstaller.visibleOrphanedResidues.count, tint: .purple)
                scanCountPill(title: "启动项", count: startupManager.allGroups.count, tint: .orange)
            }

            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private func scanCountPill(title: String, count: Int, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(count > 0 ? tint : theme.secondaryText.opacity(0.35))
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(theme.secondaryText)
            Text("\(count)")
                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                .foregroundStyle(count > 0 ? theme.primaryText : theme.secondaryText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(theme.pillFill)
                .overlay(Capsule().strokeBorder(theme.cardBorder.opacity(0.8), lineWidth: 0.6))
        )
    }

    private var toolbarHeader: some View {
        HStack(spacing: 16) {
            if uninstaller.selectedTab == .installedApps {
                let displayItems = uninstaller.filteredDisplayItems
                let selectableCount = displayItems.filter { !$0.isSystemApp }.count
                let selectedInCurrent = displayItems.filter { uninstaller.isItemSelected($0.id) && !$0.isSystemApp }.count

                Button {
                    if selectedInCurrent == selectableCount && selectableCount > 0 {
                        uninstaller.deselectAll()
                    } else {
                        uninstaller.selectAll()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: (selectedInCurrent == selectableCount && selectableCount > 0)
                              ? "checkmark.circle.fill"
                              : (selectedInCurrent == 0 ? "circle" : "minus.circle.fill"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(selectedInCurrent == 0 ? theme.secondaryText : Color.blue)
                        Text("全部 (\(displayItems.count))")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.primaryText)
                    }
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
            } else if uninstaller.selectedTab == .orphanedResidues {
                let residues = uninstaller.visibleOrphanedResidues
                let totalRes = residues.count
                let selectedRes = residues.filter { uninstaller.isItemSelected($0.id) }.count

                Button {
                    if selectedRes == totalRes && totalRes > 0 {
                        uninstaller.deselectAllResidues()
                    } else {
                        uninstaller.selectAllResidues()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: (selectedRes == totalRes && totalRes > 0)
                              ? "checkmark.circle.fill"
                              : (selectedRes == 0 ? "circle" : "minus.circle.fill"))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(selectedRes == 0 ? theme.secondaryText : Color.purple)
                        Text("全部无主残留 (\(totalRes))")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(theme.primaryText)
                    }
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
            } else if uninstaller.selectedTab == .commandLineTools {
                Text("共 \(uninstaller.filteredCommandLineTools.count) 项已识别命令行工具")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)
            } else {
                let groups = startupManager.filteredGroups
                let totalServices = groups.reduce(0) { $0 + $1.items.count }
                Text("共 \(groups.count) 款应用（\(totalServices) 项启动服务）")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.secondaryText)
                if uninstaller.selectedTab == .startupItems {
                    TextField("搜索服务 Label、应用名或可执行路径…", text: $startupManager.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !startupManager.searchQuery.isEmpty {
                        Button { startupManager.searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    TextField("搜索名称、Bundle ID 或命令行工具…", text: $uninstaller.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !uninstaller.searchQuery.isEmpty {
                        Button { uninstaller.searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(width: 260)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.pillFill))

            Spacer()

            if uninstaller.selectedTab == .installedApps {
                Menu {
                    ForEach(AppSortOption.allCases) { opt in
                        Button {
                            uninstaller.toggleSort(option: opt)
                        } label: {
                            HStack {
                                Text(opt.rawValue)
                                if uninstaller.sortOption == opt { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(uninstaller.sortOption.rawValue)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                        Image(systemName: uninstaller.sortOrder == .descending ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(theme.pillFill))
                }
                .menuStyle(.borderlessButton)
                .pointingHandOnHover()
            } else if uninstaller.selectedTab == .orphanedResidues && !uninstaller.ignoredOrphanPaths.isEmpty {
                StudioActionPill(
                    title: "恢复已忽略残留 (\(uninstaller.ignoredOrphanPaths.count))",
                    isActive: true,
                    activeTint: .blue
                ) {
                    uninstaller.clearIgnoredOrphans()
                }
            }
        }
    }

    // MARK: - App & Residue Rows

    @ViewBuilder
    private func uninstallerRow(item: UninstallerRowItem) -> some View {
        let isSelected = uninstaller.isItemSelected(item.id)

        switch item {
        case .app(let app):
            let isExpanded = uninstaller.expandedAppIDs.contains(app.id)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    if app.isSystemApp {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.secondaryText.opacity(0.4))
                            .frame(width: 20, height: 20)
                    } else if app.officialUninstallerMessage != nil {
                        Button {
                            uninstaller.officialUninstallerAlertApp = app
                        } label: {
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.orange)
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.plain)
                        .pointingHandOnHover()
                        .help(app.officialUninstallerMessage ?? "请使用官方卸载程序")
                    } else {
                        Button {
                            uninstaller.toggleSelection(for: app.id)
                        } label: {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.blue : theme.secondaryText)
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.plain)
                        .pointingHandOnHover()
                    }

                    NativeAppIconThumbnail(bundleURL: app.bundleURL)
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(app.name)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(theme.primaryText)
                                .lineLimit(1)

                            if app.isRunning {
                                Text("活跃中")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.green.opacity(0.15)))
                            }

                            if app.installSource == .appStore {
                                Text("App Store")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(.blue)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.blue.opacity(0.14)))
                            } else if app.installSource == .homebrew || app.caskMatch != nil {
                                Text("Homebrew")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.orange.opacity(0.14)))
                            }

                            if app.isUnused && !app.isSystemApp {
                                Text("长期未使用")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.orange.opacity(0.15)))
                            }
                        }

                        HStack(spacing: 6) {
                            Text("v\(app.version)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(theme.secondaryText)
                            Text("·").foregroundStyle(theme.secondaryText.opacity(0.5))
                            Text(app.formattedLastUsed)
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.secondaryText)
                            Text("·").foregroundStyle(theme.secondaryText.opacity(0.5))
                            Text(app.bundleID)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(theme.secondaryText.opacity(0.75))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // 固定右对齐控制列（保证所有行完全纵向对齐）
                    Text("\(app.components.count) 项关联")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.blue)
                        .frame(width: 82, height: 22)
                        .background(Capsule().fill(Color.blue.opacity(0.12)))

                    Text(app.formattedTotalSize)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.primaryText)
                        .frame(width: 82, alignment: .trailing)

                    if app.isSystemApp {
                        Text("系统原生")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.purple)
                            .frame(width: 82, height: 22)
                            .background(Capsule().fill(Color.purple.opacity(0.12)))
                    } else if app.officialUninstallerMessage != nil {
                        Button {
                            uninstaller.officialUninstallerAlertApp = app
                        } label: {
                            Text("官方卸载")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.orange)
                                .frame(width: 82, height: 22)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .pointingHandOnHover()
                    } else {
                        Text("可安全卸载")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color(red: 0.25, green: 0.85, blue: 0.55))
                            .frame(width: 82, height: 22)
                            .background(Capsule().fill(Color(red: 0.25, green: 0.85, blue: 0.55).opacity(0.12)))
                    }

                    Button {
                        uninstaller.toggleAppExpanded(app.id)
                    } label: {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .pointingHandOnHover()

                    uninstallerLocateButton(for: app.bundleURL)
                }
                .padding(.horizontal, 16)
                .frame(height: 50)

                // 展开抽屉：逐项关联证据 + 仅清数据模式
                if isExpanded {
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Text("本体 \(app.formattedBinarySize) · 数据与关联项 \(app.formattedDataSize)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(theme.secondaryText)

                            Spacer()

                            if !app.isSystemApp && app.dataSizeBytes > 1024 * 64 {
                                Button {
                                    uninstaller.clearDataOnly(for: app)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 10, weight: .bold))
                                        Text("仅清理数据 (保留本体)")
                                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    }
                                    .foregroundStyle(Color.orange)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3.5)
                                    .background(Capsule().fill(Color.orange.opacity(0.14)))
                                }
                                .buttonStyle(.plain)
                                .pointingHandOnHover()
                            }
                        }

                        if !app.uninstallWarnings.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(app.uninstallWarnings, id: \.self) { warning in
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.orange)
                                            .padding(.top, 1)
                                        Text(warning)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Color.orange)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.08))
                            )
                        }

                        ForEach(app.components) { comp in
                            let isProtected = !comp.isSafeToTrash || protectionStore.isProtected(path: comp.path.path)
                            let included = uninstaller.isComponentIncluded(comp)
                            HStack(spacing: 8) {
                                if comp.type == .appBundle {
                                    Image(systemName: "app.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.blue)
                                        .frame(width: 16)
                                } else {
                                    Button {
                                        uninstaller.toggleComponentIncluded(comp)
                                    } label: {
                                        Image(systemName: included ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 11))
                                            .foregroundStyle(included ? Color.blue : theme.secondaryText)
                                            .frame(width: 16)
                                    }
                                    .buttonStyle(.plain)
                                }

                                Text(comp.type.rawValue)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(theme.primaryText)
                                    .frame(width: 72, alignment: .leading)

                                Text(comp.path.path)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(theme.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Text(comp.confidence.rawValue)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(comp.confidence == .auto ? Color.green : Color.orange)
                                    .frame(width: 54, height: 18)
                                    .background(Capsule().fill((comp.confidence == .auto ? Color.green : Color.orange).opacity(0.13)))

                                Text(comp.formattedSize)
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.blue)
                                    .frame(width: 74, alignment: .trailing)

                                if isProtected {
                                    Text("清理保护")
                                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Color.orange)
                                        .frame(width: 60, height: 18)
                                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                                } else {
                                    Button {
                                        protectionStore.addPath(comp.path.path)
                                    } label: {
                                        Text("清理保护")
                                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                            .foregroundStyle(Color.blue)
                                            .frame(width: 60, height: 18)
                                            .background(Capsule().fill(Color.blue.opacity(0.10)))
                                    }
                                    .buttonStyle(.plain)
                                    .pointingHandOnHover()
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 3.5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.pillFill))
                        }
                    }
                    .padding(.horizontal, 48)
                    .padding(.bottom, 6)
                }
            }
            .modifier(LocalRowHoverHighlightModifier())
            .contentShape(Rectangle())
            .contextMenu {
                if !app.isSystemApp && app.dataSizeBytes > 0 {
                    Button {
                        uninstaller.clearDataOnly(for: app)
                    } label: {
                        Label("仅清理数据（保留应用本体）", systemImage: "sparkles")
                    }
                }
                Button {
                    uninstaller.toggleAppExpanded(app.id)
                } label: {
                    Label(isExpanded ? "收起关联文件" : "展开关联文件", systemImage: "list.bullet.indent")
                }
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([app.bundleURL])
                } label: {
                    Label("在访达中显示", systemImage: "folder")
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(app.bundleID, forType: .string)
                } label: {
                    Label("复制 Bundle ID", systemImage: "doc.on.doc")
                }
            }

        case .residue(let res):
            HStack(spacing: 12) {
                Button {
                    uninstaller.toggleSelection(for: res.id)
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.purple : theme.secondaryText)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()

                Image(systemName: res.componentType.iconName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.purple)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.purple.opacity(0.15)))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(res.originalAppName)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(theme.primaryText)
                            .lineLimit(1)

                        Text(res.componentType.rawValue)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Color.purple)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.purple.opacity(0.15)))

                        Text(res.evidenceLabel)
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.secondaryText)
                    }

                    Text(res.path.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.secondaryText.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(res.confidence.rawValue)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(res.confidence == .auto ? Color(red: 0.95, green: 0.45, blue: 0.45) : Color.orange)
                    .frame(width: 82, height: 22)
                    .background(Capsule().fill((res.confidence == .auto ? Color(red: 0.95, green: 0.45, blue: 0.45) : Color.orange).opacity(0.12)))

                Text(res.formattedSize)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.purple)
                    .frame(width: 82, alignment: .trailing)

                Button {
                    uninstaller.muteOrphanedResidue(res)
                } label: {
                    Text("忽略此项")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 82, height: 22)
                        .background(Capsule().fill(theme.pillFill))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()

                Color.clear.frame(width: 22, height: 22)

                uninstallerLocateButton(for: res.path)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .modifier(LocalRowHoverHighlightModifier())
            .contentShape(Rectangle())
        }
    }

    // MARK: - 启动项管理行（按应用聚合 + 可展开明细）

    private func startupAppGroupRow(_ group: StartupAppGroup) -> some View {
        let isExpanded = startupManager.expandedGroupIDs.contains(group.id)
        let statusColor: Color = {
            if group.hasAlert { return .red }
            if group.isOnlySystemSettingsManaged { return theme.secondaryText }
            if !group.isEnabled { return .gray }
            if group.isPartiallyEnabled { return .orange }
            if group.hasRunning { return .green }
            return .cyan
        }()

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let appURL = group.bundleURL {
                    NativeAppIconThumbnail(bundleURL: appURL)
                        .frame(width: 24, height: 24)
                } else {
                    Image(systemName: group.items.first?.kind.iconName ?? "bolt.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(group.hasAlert ? Color.red : Color.orange)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill((group.hasAlert ? Color.red : Color.orange).opacity(0.14)))
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(group.appName)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(theme.primaryText)
                            .lineLimit(1)

                        Text("\(group.items.count) 项服务")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.blue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.blue.opacity(0.12)))

                        if group.hasDaemon {
                            Text("含守护进程")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.purple)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.purple.opacity(0.13)))
                        }
                    }

                    Text(group.subtitleSummary)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(group.hasAlert ? Color.red : theme.secondaryText.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(group.kindBadgeText)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 96, height: 22)
                    .background(Capsule().fill(theme.pillFill))

                Text(group.statusBadgeText)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(statusColor)
                    .frame(width: 108, height: 22)
                    .background(Capsule().fill(statusColor.opacity(0.13)))

                Group {
                    if group.isOnlySystemSettingsManaged {
                        Button {
                            startupManager.openSystemLoginItemsSettings()
                        } label: {
                            Text("系统设置")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(theme.secondaryText)
                                .frame(width: 56, height: 22)
                                .background(Capsule().fill(theme.pillFill))
                        }
                        .buttonStyle(.plain)
                    } else if group.isProtectedSecurityGroup && group.isEnabled {
                        HStack(spacing: 3) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 9.5))
                            Text("保护")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.orange)
                        .frame(width: 56, height: 22)
                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                        .help("安全与厂商防护服务禁止停用或移除")
                    } else {
                        Toggle("", isOn: Binding(
                            get: { group.isEnabled },
                            set: { _ in startupManager.toggleGroup(group) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .tint(.blue)
                        .disabled(startupManager.isBusy)
                        .frame(width: 56)
                    }
                }

                Button {
                    startupManager.toggleGroupExpanded(group.id)
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 26, height: 22)
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()

                uninstallerLocateButton(for: group.bundleURL ?? group.items[0].plistURL)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)

            if isExpanded {
                VStack(spacing: 4) {
                    ForEach(group.items) { subItem in
                        startupSubItemRow(subItem)
                    }
                }
                .padding(.horizontal, 48)
                .padding(.bottom, 8)
            }
        }
        .modifier(LocalRowHoverHighlightModifier())
    }

    private func startupSubItemRow(_ item: StartupItem) -> some View {
        let statusColor: Color = {
            switch item.runtimeStatus {
            case .running: return .green
            case .loadedIdle: return .blue
            case .disabled: return .gray
            case .missingBinary, .errorExit: return .red
            }
        }()

        return HStack(spacing: 8) {
            Text(item.kind.rawValue)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(item.kind == .launchDaemon ? Color.purple : Color.blue)
                .frame(width: 86, height: 20)
                .background(Capsule().fill((item.kind == .launchDaemon ? Color.purple : Color.blue).opacity(0.12)))

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.label)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                Text(item.plistURL.path)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(theme.secondaryText.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(item.runtimeStatus.label)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(statusColor)
                .frame(width: 96, height: 18)
                .background(Capsule().fill(statusColor.opacity(0.13)))

            if item.kind == .embeddedLoginItem || item.policy == .systemSettings {
                Button {
                    startupManager.openSystemLoginItemsSettings()
                } label: {
                    Text("系统设置")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 52, height: 18)
                        .background(Capsule().fill(theme.pillFill))
                }
                .buttonStyle(.plain)
            } else if item.policy == .securityProtected && item.isEnabled {
                Text("安全保护")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .frame(width: 52, height: 18)
                    .background(Capsule().fill(Color.orange.opacity(0.14)))
            } else {
                Toggle("", isOn: Binding(
                    get: { item.isEnabled },
                    set: { _ in startupManager.toggleItem(item) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .tint(.cyan)
                .disabled(startupManager.isBusy)
                .frame(width: 52)
            }

            if item.kind != .embeddedLoginItem && item.policy != .systemSettings && item.policy != .securityProtected {
                Button {
                    startupManager.trashStartupItem(item)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(red: 0.95, green: 0.45, blue: 0.45))
                        .frame(width: 24, height: 18)
                        .background(Capsule().fill(Color(red: 0.95, green: 0.45, blue: 0.45).opacity(0.12)))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
                .accessibilityLabel("移出启动配置 \(item.label)")
                .help("注销服务并移入废纸篓")
            } else {
                Color.clear.frame(width: 24, height: 18)
            }

            uninstallerLocateButton(for: item.plistURL)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.pillFill))
    }

    // MARK: - BTM 系统诊断弹窗

    private var btmReportOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Label("macOS Background Task Management (BTM) 注册快照", systemImage: "shield.lefthalf.filled")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.primaryText)

                    Spacer()

                    if !startupManager.btmRecords.isEmpty {
                        Picker("视图", selection: $startupManager.showStructuredBtmView) {
                            Text("结构化列表 (\(startupManager.btmRecords.count))").tag(true)
                            Text("原始日志").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 230)
                    }

                    Button {
                        startupManager.isBtmSheetPresented = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }

                if startupManager.showStructuredBtmView && !startupManager.btmRecords.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(startupManager.btmRecords) { record in
                                btmStructuredRow(record)
                            }
                        }
                        .padding(12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 12).fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.black.opacity(0.05)))
                } else {
                    ScrollView([.vertical, .horizontal], showsIndicators: true) {
                        Text(startupManager.btmRawReport)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.secondaryText)
                            .textSelection(.enabled)
                            .padding(12)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 12).fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.black.opacity(0.05)))
                }
            }
            .padding(20)
            .frame(width: 800, height: 540)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(colorScheme == .dark ? Color(red: 0.14, green: 0.15, blue: 0.18) : Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.studioCardBorder, lineWidth: 1))
            )
        }
    }

    private func btmStructuredRow(_ record: BTMDiagnosticRecord) -> some View {
        let dispLower = record.disposition.lowercased()
        let isEnabled = dispLower.contains("enabled")
        let dispColor: Color = isEnabled ? .green : .orange
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(record.name)
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)

                Text(record.type)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.blue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.blue.opacity(0.14)))

                Text(record.disposition)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(dispColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(dispColor.opacity(0.14)))

                Spacer()
            }

            HStack(spacing: 8) {
                Text(record.identifier)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
                if !record.parentIdentifier.isEmpty {
                    Text("· 上级：\(record.parentIdentifier)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.secondaryText.opacity(0.8))
                        .lineLimit(1)
                }
            }

            if record.urlPath != "—" {
                Text(record.urlPath)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(theme.secondaryText.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
        )
    }

    private func uninstallerLocateButton(for url: URL) -> some View {
        Button {
            NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: url.deletingLastPathComponent().path)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 10.5, weight: .bold))
                Text("定位")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
            }
            .foregroundStyle(theme.secondaryText)
            .frame(width: 60, height: 22)
            .background(Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    // MARK: - 通用卡片容器

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.studioCardFill))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.studioCardBorder, lineWidth: 0.8))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - CLI Row & Native App Icon Helper

private struct LocalRowHoverHighlightModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isHovered ? (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)) : Color.clear)
            )
            .onHover { hovering in isHovered = hovering }
    }
}

private struct CliToolRowView: View {
    let tool: CommandLineToolItem
    let theme: LiquidGlassTheme
    let onUninstall: () -> Void
    let locateAction: (URL) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false
    @State private var cliImg: NSImage? = nil

    var body: some View {
        let isBlocked = (tool.dependentFormulaCount > 0 || tool.isPinnedOrProtected)

        HStack(spacing: 12) {
            if let cliImg {
                Image(nsImage: cliImg)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 26, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.blue)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.blue.opacity(0.14)))
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(tool.displayTitle)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)

                    if tool.isRunning {
                        Text("正在运行")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.green.opacity(0.15)))
                    }

                    if tool.dependentFormulaCount > 0 {
                        Text("被 \(tool.dependentFormulaCount) 个包依赖")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                    }

                    if tool.isPinnedOrProtected {
                        Text("已受保护")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                    }
                }

                HStack(spacing: 6) {
                    Text("v\(tool.version)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                    Text("·").foregroundStyle(theme.secondaryText.opacity(0.5))
                    Text(tool.installURL.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.secondaryText.opacity(0.8))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(tool.source.rawValue)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.mint)
                .frame(width: 96, height: 22)
                .background(Capsule().fill(Color.mint.opacity(0.12)))

            Text(tool.formattedSize)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(theme.primaryText)
                .frame(width: 82, alignment: .trailing)

            Button(action: onUninstall) {
                Text(isBlocked ? "受保护" : "卸载")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(isBlocked ? theme.secondaryText : Color(red: 0.95, green: 0.45, blue: 0.45))
                    .frame(width: 68, height: 22)
                    .background(Capsule().fill(isBlocked ? theme.pillFill : Color(red: 0.95, green: 0.45, blue: 0.45).opacity(0.14)))
            }
            .buttonStyle(.plain)
            .disabled(isBlocked)
            .pointingHandOnHover()

            Button {
                locateAction(tool.installURL)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 10.5, weight: .bold))
                        .accessibilityHidden(true)
                    Text("定位")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                }
                .foregroundStyle(theme.secondaryText)
                .frame(width: 60, height: 22)
                .background(Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .pointingHandOnHover()
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovered ? (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)) : Color.clear)
        )
        .onHover { hovering in isHovered = hovering }
        .task(id: tool.name) {
            if let hit = CommandLineToolIconStore.shared.cachedIcon(forToolName: tool.name) {
                cliImg = hit
            } else {
                cliImg = await CommandLineToolIconStore.shared.loadIconAsync(forToolName: tool.name)
            }
        }
    }
}

private actor AsyncAppIconLoader {
    static let shared = AsyncAppIconLoader()
    private var activeCount = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func decodeIcon(for path: String) async -> NSImage {
        if activeCount >= 6 {
            await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }
        activeCount += 1
        defer {
            activeCount -= 1
            if !waiters.isEmpty {
                let next = waiters.removeFirst()
                next.resume()
            }
        }
        let raw = NSWorkspace.shared.icon(forFile: path)
        return AppIconManager.downsampledUIImage(from: raw, maxPixelSize: 64)
    }
}

private struct NativeAppIconThumbnail: View {
    let bundleURL: URL

    @MainActor
    private static let iconCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 1024
        return c
    }()

    @State private var loadedImage: NSImage? = nil

    var body: some View {
        Group {
            if let img = loadedImage ?? Self.iconCache.object(forKey: bundleURL.path as NSString) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
            }
        }
        .task(id: bundleURL.path) {
            let path = bundleURL.path
            let key = path as NSString
            if let hit = Self.iconCache.object(forKey: key) {
                loadedImage = hit
                return
            }
            let decoded = await AsyncAppIconLoader.shared.decodeIcon(for: path)
            Self.iconCache.setObject(decoded, forKey: key)
            loadedImage = decoded
        }
    }
}
