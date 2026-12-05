import SwiftUI
import AppKit

// MARK: - 极简设置弹窗内容视图（通用 / 工具 / 菜单栏）

public struct StudioSettingsModalView: View {
    public let activeTab: StudioModalTab
    @Bindable var toggles: FeatureToggleManager
    let theme: LiquidGlassTheme

    @Bindable private var permissions = SystemPermissionManager.shared
    @Bindable private var cleaner = SystemCleanerEngine.shared
    @Bindable private var uninstaller = AppUninstallerEngine.shared
    @Bindable private var store = CleanProtectionStore.shared
    @Bindable private var updater = AppUpdateManager.shared
    @Bindable private var keepAwake = KeepAwakeController.shared

    @Environment(\.colorScheme) private var colorScheme

    public init(activeTab: StudioModalTab, toggles: FeatureToggleManager, theme: LiquidGlassTheme) {
        self.activeTab = activeTab
        self.toggles = toggles
        self.theme = theme
    }

    public var body: some View {
        Group {
            if activeTab == .general && store.showingProtectionList {
                CleanProtectionListView(
                    store: store,
                    theme: theme,
                    onBack: {
                        withAnimation(.spring(duration: 0.22, bounce: 0.0)) {
                            store.showingProtectionList = false
                        }
                    }
                )
                .padding(.top, 12)
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            } else {
                VStack(spacing: 0) {
                    switch activeTab {
                    case .general:
                        generalSettingsList
                    case .tools:
                        toolsSettingsList
                    case .menuBar:
                        menuBarSettingsList
                    case .about:
                        EmptyView()
                    }
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .leading).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))
            }
        }
        .animation(.spring(duration: 0.22, bounce: 0.0), value: store.showingProtectionList)
        .onAppear {
            permissions.checkAllPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.checkAllPermissions()
        }
    }

    // MARK: - 通用

    private var generalSettingsList: some View {
        VStack(spacing: 0) {
            settingRow(
                title: "磁盘访问权限",
                subtitle: "开启后可深度扫描系统日志、缓存与卸载残留"
            ) {
                tccPermissionPill(
                    authorized: permissions.fullDiskAccessStatus.isAuthorized,
                    authorizedLabel: "已授权",
                    actionLabel: "打开系统设置"
                ) {
                    permissions.openFullDiskAccessSettings(expectAuthorized: !permissions.fullDiskAccessStatus.isAuthorized)
                }
            }

            rowDivider

            settingRow(
                title: "登录时自动启动",
                subtitle: "登录后自动启动并恢复菜单栏监控与断电保护"
            ) {
                Toggle("", isOn: Binding(
                    get: { permissions.launchAtLoginStatus.isAuthorized },
                    set: { permissions.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "缓存删除方式",
                subtitle: "仅影响智能清理缓存，个人文件与卸载始终移到废纸篓"
            ) {
                Menu {
                    Button {
                        cleaner.deleteMode = .permanent
                        uninstaller.deleteMode = .permanent
                    } label: {
                        HStack {
                            Text("永久删除")
                            if cleaner.deleteMode == .permanent { Image(systemName: "checkmark") }
                        }
                    }
                    Button {
                        cleaner.deleteMode = .moveToTrash
                        uninstaller.deleteMode = .moveToTrash
                    } label: {
                        HStack {
                            Text("移到废纸篓")
                            if cleaner.deleteMode == .moveToTrash { Image(systemName: "checkmark") }
                        }
                    }
                } label: {
                    menuCapsuleLabel(cleaner.deleteMode == .permanent ? "永久删除" : "移到废纸篓")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "进入清理页时自动扫描",
                subtitle: "首次进入且无扫描结果时自动开始扫描"
            ) {
                Toggle("", isOn: $cleaner.autoScanOnEnter)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "不清理的项目",
                subtitle: "清理保护名单（当前 \(store.ruleCount) 条规则），对所有清理生效"
            ) {
                softActionPill(title: "管理", isTinted: true) {
                    withAnimation(.spring(duration: 0.22, bounce: 0.0)) {
                        store.showingProtectionList = true
                    }
                }
            }

            rowDivider

            settingRow(
                title: "自动检查更新",
                subtitle: "每日早晚各静默检查 1 次更新并启用 ETag 缓存"
            ) {
                Toggle("", isOn: $updater.autoUpdateCheckEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "桌面通知权限",
                subtitle: "UPS 断电告警、低电量倒计时与清理完成提醒"
            ) {
                tccPermissionPill(
                    authorized: permissions.notificationStatus.isAuthorized,
                    authorizedLabel: "已授权",
                    actionLabel: "打开系统设置"
                ) {
                    if permissions.notificationStatus == .notDetermined {
                        permissions.requestNotificationPermission()
                    } else {
                        permissions.openNotificationSettings(expectAuthorized: !permissions.notificationStatus.isAuthorized)
                    }
                }
            }
        }
    }

    // MARK: - 工具

    private var toolsSettingsList: some View {
        VStack(spacing: 0) {
            settingRow(
                title: "常亮模式",
                subtitle: keepAwake.currentBehavior.detailText
            ) {
                Menu {
                    ForEach(KeepAwakeBehavior.allCases) { beh in
                        Button {
                            keepAwake.setBehavior(beh)
                        } label: {
                            HStack {
                                Text(beh.rawValue)
                                if keepAwake.currentBehavior == beh { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    menuCapsuleLabel(keepAwake.currentBehavior.rawValue)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "清洁屏幕无障碍权限",
                subtitle: "清洁屏幕时拦截亮度、音量等系统功能键，退出后恢复"
            ) {
                tccPermissionPill(
                    authorized: permissions.accessibilityStatus.isAuthorized,
                    authorizedLabel: "已授权",
                    actionLabel: "打开系统设置"
                ) {
                    permissions.openAccessibilitySettings(expectAuthorized: !permissions.accessibilityStatus.isAuthorized)
                }
            }

            rowDivider

            settingRow(
                title: "废纸篓卸载残留监控",
                subtitle: "拖入废纸篓时自动检测并提示清理应用残留"
            ) {
                Toggle("", isOn: $toggles.enableTrashRemnantWatch)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "蓝牙访问权限",
                subtitle: "读取 AirPods、妙控键鼠等蓝牙外设电量"
            ) {
                tccPermissionPill(
                    authorized: permissions.bluetoothStatus.isAuthorized,
                    authorizedLabel: "已授权",
                    actionLabel: "打开系统设置"
                ) {
                    if permissions.bluetoothStatus.isAuthorized {
                        permissions.openBluetoothSettings(expectAuthorized: false)
                    } else {
                        permissions.requestBluetoothPermission()
                    }
                }
            }

            rowDivider

            settingRow(
                title: "外置磁盘安全推出权限",
                subtitle: "市电断开时向系统发送安全推出外置硬盘指令"
            ) {
                tccPermissionPill(
                    authorized: permissions.automationStatus.isAuthorized,
                    authorizedLabel: "已授权",
                    actionLabel: "打开系统设置"
                ) {
                    if permissions.automationStatus.isAuthorized {
                        permissions.openAutomationSettings(expectAuthorized: false)
                    } else {
                        permissions.requestAutomationPermission()
                    }
                }
            }

            rowDivider

            settingRow(
                title: "风扇控制助手",
                subtitle: "手动降温与强冷模式所需特权助手，可随时安装或移除"
            ) {
                if permissions.fanHelperStatus.isAuthorized {
                    softActionPill(title: "已安装 · 移除", isTinted: false) {
                        permissions.revokeFanHelperPermission()
                    }
                } else {
                    softActionPill(title: "安装", isTinted: true) {
                        permissions.requestFanHelperPermission()
                    }
                }
            }

            rowDivider

            settingRow(
                title: "系统优化助手",
                subtitle: "深度例行维护与内存释放所需特权助手，可随时安装或移除"
            ) {
                if permissions.optimizerHelperStatus.isAuthorized {
                    softActionPill(title: "已安装 · 移除", isTinted: false) {
                        permissions.revokeOptimizerHelperPermission()
                    }
                } else {
                    softActionPill(title: "安装", isTinted: true) {
                        permissions.requestOptimizerHelperPermission()
                    }
                }
            }
        }
    }

    // MARK: - 菜单栏

    private var menuBarSettingsList: some View {
        VStack(spacing: 0) {
            settingRow(
                title: "CPU 与 GPU 负载",
                subtitle: "在菜单栏显示 CPU 与 GPU 实时负载"
            ) {
                Toggle("", isOn: $toggles.menuBarShowCpuGpu)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "内存与处理器温度",
                subtitle: "在菜单栏显示内存占用与处理器温度"
            ) {
                Toggle("", isOn: $toggles.menuBarShowMemTemp)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "实时网络速率",
                subtitle: "在菜单栏显示当前上传与下载速率"
            ) {
                Toggle("", isOn: $toggles.menuBarShowNetworkSpeed)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .pointingHandOnHover()
            }

            rowDivider

            settingRow(
                title: "整机功耗监控",
                subtitle: "在菜单栏显示整机峰值与实时功耗"
            ) {
                Toggle("", isOn: $toggles.menuBarShowSystemWatts)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .pointingHandOnHover()
            }
        }
    }

    // MARK: - 通用扁平设置行与右侧控件

    private var rowDivider: some View {
        Divider()
            .overlay(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
    }

    private func settingRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(theme.primaryText)

                Text(subtitle)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            control()
        }
        .padding(.vertical, 13)
    }

    private func softActionPill(title: String, isTinted: Bool, action: @escaping () -> Void) -> some View {
        let fg: Color = isTinted
            ? (colorScheme == .dark ? Color(red: 0.34, green: 0.85, blue: 0.72) : Color(red: 0.04, green: 0.50, blue: 0.39))
            : theme.secondaryText
        let bg: Color = isTinted
            ? Color(red: 0.12, green: 0.68, blue: 0.54).opacity(colorScheme == .dark ? 0.24 : 0.14)
            : (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))

        return Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(fg)
                .padding(.horizontal, 13)
                .frame(height: 26)
                .background(Capsule(style: .continuous).fill(bg))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
    }

    private func tccPermissionPill(
        authorized: Bool,
        authorizedLabel: String,
        actionLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        softActionPill(
            title: authorized ? authorizedLabel : actionLabel,
            isTinted: !authorized,
            action: action
        )
    }

    private func menuCapsuleLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(theme.primaryText)
                .lineLimit(1)

            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(
            Capsule(style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.06))
        )
        .contentShape(Capsule(style: .continuous))
    }
}
