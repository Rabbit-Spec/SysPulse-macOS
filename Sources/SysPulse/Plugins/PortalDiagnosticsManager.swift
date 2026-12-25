import Foundation
import Observation
import Darwin
import SystemConfiguration

struct PortalEnvCheckItem: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let status: PortalDiagSeverity
    let summary: String
    let detail: String
}

private struct ProbePS5Response: Decodable, Sendable {
    let ip: String?
    let ddp_ok: Int?
    let state: String?
    let tcp9295_ok: Int?
    let host_name: String?
    let host_type: String?
    let rtt_ms: Double?
}

@MainActor @Observable
final class PortalDiagnosticsManager {
    static let shared = PortalDiagnosticsManager()

    private(set) var envItems: [PortalEnvCheckItem] = PortalDiagnosticsManager.defaultEnvItems()
    private(set) var isCheckingEnv = false

    private(set) var isTracing = false
    private(set) var remainingSeconds = 60
    private(set) var totalWindowSeconds = 60
    private(set) var traceSteps: [PortalDiagStep] = PortalDiagEvaluator.emptySteps()
    private(set) var traceVerdict: PortalDiagVerdict?
    private(set) var traceStatusMessage: String?
    private(set) var recentEvents: [String] = []

    @ObservationIgnored private var activeFunnel: PortalDiagFunnel?
    @ObservationIgnored private var startedEngineForDiagnostics = false
    @ObservationIgnored private var suspendedAutoWatchForDiagnostics = false
    @ObservationIgnored private var isRestartingForTwoWayDiag = false
    @ObservationIgnored private var traceStartedAtTs: Int64 = 0
    @ObservationIgnored private var relaunchTask: Task<Void, Never>?
    @ObservationIgnored private var traceTimerTask: Task<Void, Never>?
    @ObservationIgnored private var envCheckTask: Task<Void, Never>?

    private static let baseWindowSeconds = 60
    private static let maxWindowSeconds = 80
    private static let maxRecentEvents = 30

    private init() {}

    private static func defaultEnvItems() -> [PortalEnvCheckItem] {
        [
            PortalEnvCheckItem(id: "route_topology", title: "路由与网段拓扑", status: .pending, summary: "待检查", detail: ""),
            PortalEnvCheckItem(id: "host_guard", title: "权限与提权状态", status: .pending, summary: "待检查", detail: ""),
            PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .pending, summary: "待检查", detail: ""),
            PortalEnvCheckItem(id: "portal_mac", title: "Portal 与 MAC 校验", status: .pending, summary: "待检查", detail: ""),
            PortalEnvCheckItem(id: "link_mtu", title: "网卡链路与 MTU", status: .pending, summary: "待检查", detail: ""),
            PortalEnvCheckItem(id: "ipv6_warn", title: "IPv6 双栈预警", status: .pending, summary: "待检查", detail: "")
        ]
    }

    // MARK: - 上半区：基础环境检查（只读、固定 2×3）

    func runEnvironmentCheck(manager: PSPortalPluginManager) {
        envCheckTask?.cancel()
        isCheckingEnv = true
        envItems = Self.defaultEnvItems().map {
            PortalEnvCheckItem(id: $0.id, title: $0.title, status: .active, summary: "检查中…", detail: "")
        }

        let iface = manager.selectedInterface
        let ps5IP = manager.ps5IP.trimmingCharacters(in: .whitespacesAndNewlines)
        let portalIP = manager.portalIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedPS5MAC = manager.ps5MAC.lowercased()
        let savedPortalMAC = manager.portalMAC.lowercased()
        let savedGatewayMAC = manager.homeGatewayMAC.lowercased()
        let enginePath = manager.preferredProbeEnginePath

        envCheckTask = Task.detached(priority: .userInitiated) { [weak self] in
            let routeItem = Self.checkRouteTopology(
                iface: iface,
                ps5IP: ps5IP,
                portalIP: portalIP,
                savedGatewayMAC: savedGatewayMAC
            )
            let guardItem = Self.checkHostGuard(stagedEnginePath: enginePath)
            let ps5Item = Self.checkPS5Probe(ps5IP: ps5IP, iface: iface, enginePath: enginePath)
            var arpSnapshot = PSPortalPluginManager.collectPortalScanArpSnapshot(
                targetIface: iface,
                activeIfaceNames: iface.isEmpty ? [] : [iface],
                localIP: "",
                gatewayIP: ""
            )
            // macOS 内核不会将 BPF 原始帧收到的 ARP 回复写入系统表；仅对缺失的目标单播 IP 发 1 字节 UDP/9 触发内核解析
            let missingIPs = [ps5IP, portalIP].filter {
                PSPortalPluginManager.isValidUnicastIPv4($0) && arpSnapshot[$0] == nil
            }
            if !missingIPs.isEmpty {
                Self.nudgeKernelARP(for: missingIPs, interfaceName: iface)
                try? await Task.sleep(for: .milliseconds(250))
                arpSnapshot = PSPortalPluginManager.collectPortalScanArpSnapshot(
                    targetIface: iface,
                    activeIfaceNames: iface.isEmpty ? [] : [iface],
                    localIP: "",
                    gatewayIP: ""
                )
            }
            let macItem = Self.checkPortalAndPS5MAC(
                ps5IP: ps5IP,
                portalIP: portalIP,
                savedPS5MAC: savedPS5MAC,
                savedPortalMAC: savedPortalMAC,
                arpSnapshot: arpSnapshot
            )
            let mtuItem = Self.checkLinkAndMTU(iface: iface)
            let ipv6Item = Self.checkIPv6Neighbors(
                ps5IP: ps5IP,
                portalIP: portalIP,
                savedPS5MAC: savedPS5MAC,
                savedPortalMAC: savedPortalMAC,
                arpSnapshot: arpSnapshot
            )

            guard !Task.isCancelled else { return }
            let results = [routeItem, guardItem, ps5Item, macItem, mtuItem, ipv6Item]
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.envItems = results
                self.isCheckingEnv = false
                self.envCheckTask = nil
            }
        }
    }

    // MARK: - 下半区：连接过程诊断（9 条避坑全落地）

    func startTrace(manager: PSPortalPluginManager) {
        guard !isTracing else { return }
        if manager.isStreamActive {
            traceStatusMessage = "当前正在串流，请先断开 PS Portal 再开始诊断。"
            return
        }
        if let cd = manager.cooldownRemainingSeconds, cd > 0 {
            traceStatusMessage = "引擎处于冷却期（剩余 \(cd)s），请稍候再开始诊断。"
            return
        }
        let ps5 = manager.ps5IP.trimmingCharacters(in: .whitespacesAndNewlines)
        let portal = manager.portalIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ps5.isEmpty, !portal.isEmpty,
              PSPortalPluginManager.isValidUnicastIPv4(ps5),
              PSPortalPluginManager.isValidUnicastIPv4(portal),
              ps5 != portal else {
            traceVerdict = PortalDiagVerdict(
                severity: .fail,
                code: "invalid_config",
                title: "设备 IP 配置不完整",
                detail: "请填写合法且不同的 PS5 IP 与 PS Portal IP。",
                suggestion: "在主界面补全并保存 IP 后再开始诊断。"
            )
            return
        }
        guard manager.isPS5OnDirectLAN() else {
            traceVerdict = PortalDiagVerdict(
                severity: .fail,
                code: "route_mismatch",
                title: "目标设备不在当前局域网子网",
                detail: "所选网卡 \(manager.selectedInterface) 与 PS5 IP \(ps5) 不在同一二层网段。",
                suggestion: "请切换为连接家用局域网的网卡后重试。"
            )
            return
        }

        // 新一轮诊断严禁读取历史 latestFunnel
        activeFunnel = nil
        traceVerdict = nil
        traceStatusMessage = nil
        traceSteps = PortalDiagEvaluator.emptySteps()
        totalWindowSeconds = Self.baseWindowSeconds
        remainingSeconds = Self.baseWindowSeconds
        traceStartedAtTs = Int64(Date().timeIntervalSince1970)
        isTracing = true

        relaunchTask?.cancel()
        relaunchTask = nil
        suspendedAutoWatchForDiagnostics = false
        isRestartingForTwoWayDiag = false

        if !manager.isRunning {
            startedEngineForDiagnostics = true
            manager.startEngineForDiagnostics()
            if case .error(let msg) = manager.engineState {
                handleEngineError(code: "launch_failed", message: msg, manager: manager)
                return
            }
        } else if manager.autoWatchEnabled && manager.relayMode == .twoWayTelemetry {
            // 自动监听默认以 oneway 启动，切双向验证诊断需先停旧进程再按 twoway 拉起
            suspendedAutoWatchForDiagnostics = true
            startedEngineForDiagnostics = true
            isRestartingForTwoWayDiag = true
            traceStatusMessage = "正在切换为双向验证进程以执行诊断…"
            manager.stopRelay()
            relaunchTask = Task { @MainActor [weak self, weak manager] in
                guard let self, let manager else { return }
                for _ in 0..<30 {
                    if !manager.isRunning && !manager.isStopping { break }
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, self.isTracing else {
                        self.isRestartingForTwoWayDiag = false
                        return
                    }
                }
                self.isRestartingForTwoWayDiag = false
                self.traceStatusMessage = nil
                guard self.isTracing else { return }
                manager.startEngineForDiagnostics()
                if case .error(let msg) = manager.engineState {
                    self.handleEngineError(code: "launch_failed", message: msg, manager: manager)
                }
                self.relaunchTask = nil
            }
        } else {
            startedEngineForDiagnostics = false
        }

        traceTimerTask?.cancel()
        traceTimerTask = Task { @MainActor [weak self, weak manager] in
            while let self, !Task.isCancelled, self.isTracing {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, self.isTracing else { break }
                if self.remainingSeconds > 1 {
                    self.remainingSeconds -= 1
                } else {
                    self.remainingSeconds = 0
                    if let manager {
                        self.stopTrace(manager: manager, userInitiated: false)
                    } else {
                        self.isTracing = false
                    }
                    break
                }
            }
        }
    }

    func stopTrace(manager: PSPortalPluginManager, userInitiated: Bool) {
        guard isTracing else { return }
        relaunchTask?.cancel()
        relaunchTask = nil
        isRestartingForTwoWayDiag = false
        traceTimerTask?.cancel()
        traceTimerTask = nil
        isTracing = false

        if !userInitiated {
            let eval = PortalDiagEvaluator.evaluate(funnel: activeFunnel, timedOut: true)
            traceSteps = eval.steps
            traceVerdict = eval.verdict
        } else {
            traceStatusMessage = "已手动停止诊断。"
        }

        restoreEngineStateAfterTrace(manager: manager, streamSucceeded: false)
    }

    private func restoreEngineStateAfterTrace(manager: PSPortalPluginManager, streamSucceeded: Bool) {
        let shouldRestoreAutoWatch = suspendedAutoWatchForDiagnostics
        let shouldStopTempEngine = startedEngineForDiagnostics
        suspendedAutoWatchForDiagnostics = false
        startedEngineForDiagnostics = false

        guard !streamSucceeded else { return }
        if shouldStopTempEngine {
            manager.stopRelay()
        }
        if shouldRestoreAutoWatch {
            Task { @MainActor [weak manager] in
                for _ in 0..<30 {
                    guard let manager else { return }
                    if !manager.isRunning && !manager.isStopping { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                manager?.ensureAutoWatchRunning(reason: "诊断结束恢复自动监听")
            }
        }
    }

    func recordEvent(_ rawLine: String) {
        recentEvents.append(rawLine)
        if recentEvents.count > Self.maxRecentEvents {
            recentEvents.removeFirst(recentEvents.count - Self.maxRecentEvents)
        }
    }

    func ingestFunnel(_ funnel: PortalDiagFunnel, rawLine: String, manager: PSPortalPluginManager) {
        guard isTracing, !isRestartingForTwoWayDiag else { return }
        if funnel.ts > 0 && funnel.ts < traceStartedAtTs {
            return
        }
        // 弱触发噪音直接忽略，不产出结论也不结束诊断
        if funnel.weak == 1 && funnel.result == "weak_idle" {
            return
        }

        activeFunnel = funnel
        let eval = PortalDiagEvaluator.evaluate(funnel: funnel, timedOut: false)
        if eval.ignore { return }
        traceSteps = eval.steps

        // 真实活动续期（剩余 < 20s 时最多顺延至总时长 80s）
        if funnel.hasMeaningfulActivity && remainingSeconds < 20 && totalWindowSeconds < Self.maxWindowSeconds {
            let canAdd = Self.maxWindowSeconds - totalWindowSeconds
            let delta = min(20 - remainingSeconds, canAdd)
            if delta > 0 {
                totalWindowSeconds += delta
                remainingSeconds += delta
            }
        }

        // burst_progress 只刷 6 步格子，不产 verdict、不进 30 条事件环
        if funnel.phase == "burst_progress" {
            return
        }

        recordEvent(rawLine)

        guard let verdict = eval.verdict else { return }
        traceVerdict = verdict
        traceTimerTask?.cancel()
        traceTimerTask = nil
        isTracing = false

        // 停服状态下临时拉起诊断，若成功连上串流绝不停服
        let succeeded = (funnel.result == "streaming" || funnel.result == "direct_released")
        restoreEngineStateAfterTrace(manager: manager, streamSucceeded: succeeded)
        if succeeded,
           !isCheckingEnv,
           envItems.first(where: { $0.id == "portal_mac" })?.status == .warn {
            runEnvironmentCheck(manager: manager)
        }
    }

    func handleEngineError(code: String, message: String, manager: PSPortalPluginManager) {
        guard isTracing else { return }
        relaunchTask?.cancel()
        relaunchTask = nil
        isRestartingForTwoWayDiag = false
        traceTimerTask?.cancel()
        traceTimerTask = nil
        isTracing = false
        let title: String = {
            switch code {
            case "perm_denied": return "权限不足，无法启动诊断"
            case "mac_conflict": return "检测到设备 MAC 地址冲突"
            default: return "引擎启动或运行失败"
            }
        }()
        traceVerdict = PortalDiagVerdict(
            severity: .fail,
            code: code,
            title: title,
            detail: message,
            suggestion: code == "perm_denied"
                ? "请先在主界面点击「启动画质增强」完成管理员权限配置。"
                : "请检查网络配置后重试，或点击「复制诊断信息」排查。"
        )
        restoreEngineStateAfterTrace(manager: manager, streamSucceeded: false)
    }

    func handleEngineTerminated(exitCode: Int32, manager: PSPortalPluginManager) {
        guard isTracing, !isRestartingForTwoWayDiag else { return }
        relaunchTask?.cancel()
        relaunchTask = nil
        traceTimerTask?.cancel()
        traceTimerTask = nil
        isTracing = false
        let shouldRestoreAutoWatch = suspendedAutoWatchForDiagnostics
        suspendedAutoWatchForDiagnostics = false
        startedEngineForDiagnostics = false
        let detail = exitCode == 2
            ? "引擎检测到当前网卡与目标设备不在同一子网（退出码 2）。"
            : "引擎进程异常退出（退出码 \(exitCode)）。"
        traceVerdict = PortalDiagVerdict(
            severity: .fail,
            code: exitCode == 2 ? "route_mismatch" : "engine_exited",
            title: exitCode == 2 ? "网段不匹配，诊断已中止" : "引擎异常退出，诊断已中止",
            detail: detail,
            suggestion: exitCode == 2
                ? "请确认所选网卡与 PS5 / Portal 位于同一局域网。"
                : "请检查权限与系统日志后重试，或复制诊断信息。"
        )
        if shouldRestoreAutoWatch && exitCode != 2 {
            Task { @MainActor [weak manager] in
                try? await Task.sleep(for: .milliseconds(400))
                manager?.ensureAutoWatchRunning(reason: "诊断结束恢复自动监听")
            }
        }
    }

    func clearResultsOnConfigChange() {
        if !isTracing {
            activeFunnel = nil
            traceVerdict = nil
            traceStatusMessage = nil
            traceSteps = PortalDiagEvaluator.emptySteps()
        }
    }

    func exportSanitizedDiagnosticReport(manager: PSPortalPluginManager) -> String {
        var lines: [String] = []
        let now = Date().formatted(date: .numeric, time: .standard)
        lines.append("=== SysPulse PS Portal 连接诊断报告 ===")
        lines.append("生成时间: \(now)")
        lines.append("模块版本: v\(PluginModuleType.psPortal.version)")
        lines.append("运行模式: \(manager.relayMode.shortLabel) (\(manager.relayMode.rawValue))")
        lines.append("目标码率: \(manager.targetBitrate.shortTag)")
        lines.append("网卡接口: \(manager.selectedInterface)")
        lines.append("PS5 IP/MAC: \(manager.ps5IP) / \(manager.ps5MAC.isEmpty ? "-" : manager.ps5MAC)")
        lines.append("Portal IP/MAC: \(manager.portalIP) / \(manager.portalMAC.isEmpty ? "-" : manager.portalMAC)")
        lines.append("家庭网关 MAC: \(manager.homeGatewayMAC.isEmpty ? "-" : manager.homeGatewayMAC)")
        lines.append("")
        lines.append("[基础环境检查]")
        for item in envItems {
            lines.append("- \(item.title): [\(item.status.rawValue)] \(item.summary)")
        }
        lines.append("")
        lines.append("[连接过程诊断]")
        for step in traceSteps {
            lines.append("- \(step.title): [\(step.status.rawValue)] \(step.value)")
        }
        if let v = traceVerdict {
            lines.append("结论: [\(v.severity.rawValue)] \(v.code) | \(v.title)")
            lines.append("详情: \(v.detail)")
            lines.append("建议: \(v.suggestion)")
        }
        if !recentEvents.isEmpty {
            lines.append("")
            lines.append("[最近关键事件 (\(recentEvents.count))]")
            lines.append(contentsOf: recentEvents)
        }
        let tailLogs = manager.logs.suffix(20)
        if !tailLogs.isEmpty {
            lines.append("")
            lines.append("[最近日志 (\(tailLogs.count))]")
            lines.append(contentsOf: tailLogs.map(\.text))
        }
        return PortalDiagSanitizer.sanitize(lines.joined(separator: "\n"))
    }

    // MARK: - 6 项只读环境检查实现

    nonisolated private static func checkRouteTopology(
        iface: String,
        ps5IP: String,
        portalIP: String,
        savedGatewayMAC: String
    ) -> PortalEnvCheckItem {
        guard !iface.isEmpty, let subnet = ActiveInterfaceInfo.ipv4SubnetInfo(for: iface) else {
            return PortalEnvCheckItem(id: "route_topology", title: "路由与网段拓扑", status: .fail, summary: "网卡无有效 IPv4", detail: "所选网卡 \(iface) 未获取局域网地址。")
        }
        guard let ps5Addr = ipv4UInt32(ps5IP), let portalAddr = ipv4UInt32(portalIP) else {
            return PortalEnvCheckItem(id: "route_topology", title: "路由与网段拓扑", status: .fail, summary: "设备 IP 未填写", detail: "请先在主界面填写合法的 PS5 与 Portal IP。")
        }
        let ps5Same = (ps5Addr & subnet.mask) == (subnet.ip & subnet.mask)
        let portalSame = (portalAddr & subnet.mask) == (subnet.ip & subnet.mask)
        if !ps5Same || !portalSame {
            return PortalEnvCheckItem(id: "route_topology", title: "路由与网段拓扑", status: .fail, summary: "不在同一子网", detail: "请确认 PS5、Portal 与网卡 \(iface) 位于同一二层网段。")
        }
        let (gwIP, _) = NetworkDetailModel.detectGatewayAndInterface()
        let curGwMAC = PSPortalPluginManager.resolveGatewayMAC(gatewayIP: gwIP, interfaceName: iface)?.lowercased() ?? ""
        if !savedGatewayMAC.isEmpty && !curGwMAC.isEmpty && curGwMAC != savedGatewayMAC {
            return PortalEnvCheckItem(id: "route_topology", title: "路由与网段拓扑", status: .warn, summary: "网关与已保存不一致", detail: "当前网关 \(gwIP)，可能已切换网络环境。")
        }
        return PortalEnvCheckItem(id: "route_topology", title: "路由与网段拓扑", status: .pass, summary: "\(iface) 同网段正常", detail: "网关 \(gwIP.isEmpty ? "-" : gwIP)")
    }

    nonisolated private static func checkHostGuard(stagedEnginePath: String) -> PortalEnvCheckItem {
        let hasSudo = FileManager.default.isExecutableFile(atPath: PSPortalPluginManager.privilegedEnginePath) &&
            PSPortalPluginManager.checkPasswordlessSudo()
        if !hasSudo {
            return PortalEnvCheckItem(id: "host_guard", title: "权限与提权状态", status: .fail, summary: "未配置免密提权", detail: "请返回主界面点击「启动画质增强」完成管理员授权。")
        }
        let synced = PSPortalPluginManager.isPrivilegedEngineReady(stagedPath: stagedEnginePath)
        if !synced {
            return PortalEnvCheckItem(id: "host_guard", title: "权限与提权状态", status: .warn, summary: "引擎待同步更新", detail: "已授免密权限，下次启动会自动更新特权副本。")
        }
        return PortalEnvCheckItem(id: "host_guard", title: "权限与提权状态", status: .pass, summary: "BPF 免密就绪", detail: "可无感读取与转发局域网握手包。")
    }

    nonisolated private static func checkPS5Probe(ps5IP: String, iface: String, enginePath: String) -> PortalEnvCheckItem {
        guard PSPortalPluginManager.isValidUnicastIPv4(ps5IP) else {
            return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .fail, summary: "PS5 IP 无效", detail: "请填写有效的 PS5 IPv4 地址。")
        }
        if FileManager.default.isExecutableFile(atPath: enginePath) {
            let args = iface.isEmpty ? ["--probe-ps5", ps5IP] : ["--probe-ps5", ps5IP, iface]
            if let out = runQuickStdout(executable: enginePath, arguments: args, timeoutSeconds: 2.0),
               let line = out.split(whereSeparator: \.isNewline).last,
               let data = String(line).data(using: .utf8),
               let resp = try? JSONDecoder().decode(ProbePS5Response.self, from: data) {
                switch resp.state {
                case "standby":
                    return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .pass, summary: "休眠待机（可唤醒）", detail: "休眠态下不探测 TCP/9295。")
                case "awake":
                    if resp.tcp9295_ok == 1 {
                        return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .pass, summary: "开机在线 · 9295 畅通", detail: resp.host_name ?? "")
                    }
                    return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .warn, summary: "开机但 9295 不通", detail: "请在 PS5 设置中确认「远程游玩」已开启。")
                case "invalid_ip":
                    return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .fail, summary: "PS5 IP 无效", detail: "")
                default:
                    return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .fail, summary: "未响应 DDP 探测", detail: "请检查 PS5 是否开机/待机且 IP 正确。")
                }
            }
        }
        // 回退现有 Swift DDP 探针
        let ddp = LanDeviceSnifferEngine.probePlayStationDDP(
            targetIPs: [ps5IP],
            broadcastIPs: [],
            interfaceName: iface,
            timeoutMs: 450
        )
        if let hit = ddp[ps5IP] {
            if hit.isStandby {
                return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .pass, summary: "休眠待机（可唤醒）", detail: "已通过 DDP 回退探针确认。")
            }
            return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .pass, summary: "在线（DDP 响应）", detail: "已通过 DDP 回退探针确认。")
        }
        return PortalEnvCheckItem(id: "ps5_probe", title: "PS5 远程游玩验活", status: .fail, summary: "未响应 DDP 探测", detail: "请检查 PS5 电源与远程游玩设置。")
    }

    nonisolated private static func checkPortalAndPS5MAC(
        ps5IP: String,
        portalIP: String,
        savedPS5MAC: String,
        savedPortalMAC: String,
        arpSnapshot: [String: (ip: String, mac: String, ifName: String)]
    ) -> PortalEnvCheckItem {
        if let ps5Entry = arpSnapshot[ps5IP], !savedPS5MAC.isEmpty, ps5Entry.mac.lowercased() != savedPS5MAC {
            return PortalEnvCheckItem(id: "portal_mac", title: "Portal 与 MAC 校验", status: .warn, summary: "PS5 MAC 与记录不符", detail: "建议重新核对 PS5 IP。")
        }
        guard let portalEntry = arpSnapshot[portalIP] else {
            // Portal 锁屏休眠不回 ARP 属常态，绝不标 fail
            return PortalEnvCheckItem(id: "portal_mac", title: "Portal 与 MAC 校验", status: .warn, summary: "Portal 待唤醒验证", detail: "ARP 缓存暂未记录 Portal（休眠常态）。")
        }
        if !savedPortalMAC.isEmpty && portalEntry.mac.lowercased() != savedPortalMAC {
            return PortalEnvCheckItem(id: "portal_mac", title: "Portal 与 MAC 校验", status: .warn, summary: "Portal MAC 与记录不符", detail: "建议核对 Portal IP 是否发生变更。")
        }
        return PortalEnvCheckItem(id: "portal_mac", title: "Portal 与 MAC 校验", status: .pass, summary: "ARP 与 MAC 一致", detail: "PS5 与 Portal 均未发现地址冲突。")
    }

    nonisolated private static func checkLinkAndMTU(iface: String) -> PortalEnvCheckItem {
        guard !iface.isEmpty else {
            return PortalEnvCheckItem(id: "link_mtu", title: "网卡链路与 MTU", status: .warn, summary: "未选择网卡", detail: "")
        }
        let mtu = readInterfaceMTU(iface)
        let isWiFi = isWiFiInterface(iface)
        if mtu > 0 && mtu < 1500 {
            return PortalEnvCheckItem(id: "link_mtu", title: "网卡链路与 MTU", status: .warn, summary: "MTU \(mtu) 偏低", detail: "可能触发 IP 分片，建议设为 1500。")
        }
        if isWiFi {
            return PortalEnvCheckItem(id: "link_mtu", title: "网卡链路与 MTU", status: .warn, summary: "Wi-Fi · MTU \(mtu > 0 ? "\(mtu)" : "?")", detail: "无线中继可能引入抖动，建议接有线或先试 65 Mbps。")
        }
        return PortalEnvCheckItem(id: "link_mtu", title: "网卡链路与 MTU", status: .pass, summary: "有线 · MTU \(mtu > 0 ? "\(mtu)" : "?")", detail: "链路条件良好。")
    }

    nonisolated private static func checkIPv6Neighbors(
        ps5IP: String,
        portalIP: String,
        savedPS5MAC: String,
        savedPortalMAC: String,
        arpSnapshot: [String: (ip: String, mac: String, ifName: String)]
    ) -> PortalEnvCheckItem {
        var targetMACs = Set<String>()
        if !savedPS5MAC.isEmpty { targetMACs.insert(savedPS5MAC) }
        if !savedPortalMAC.isEmpty { targetMACs.insert(savedPortalMAC) }
        if let m = arpSnapshot[ps5IP]?.mac.lowercased(), !m.isEmpty { targetMACs.insert(m) }
        if let m = arpSnapshot[portalIP]?.mac.lowercased(), !m.isEmpty { targetMACs.insert(m) }
        guard !targetMACs.isEmpty else {
            return PortalEnvCheckItem(id: "ipv6_warn", title: "IPv6 双栈预警", status: .pass, summary: "未发现全局 IPv6", detail: "暂无可核对的目标设备 MAC。")
        }
        guard let output = runQuickStdout(executable: "/usr/sbin/ndp", arguments: ["-an"], timeoutSeconds: 2.0) else {
            return PortalEnvCheckItem(id: "ipv6_warn", title: "IPv6 双栈预警", status: .pass, summary: "跳过邻居检查", detail: "未能读取 ndp 表。")
        }
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2 else { continue }
            let ipToken = parts[0].components(separatedBy: "%").first ?? parts[0]
            guard let macToken = LanOuiDatabase.normalizeMAC(parts[1])?.lowercased(),
                  targetMACs.contains(macToken) else { continue }
            let lowerIP = ipToken.lowercased()
            if !lowerIP.hasPrefix("fe80:") && lowerIP.contains(":") {
                return PortalEnvCheckItem(id: "ipv6_warn", title: "IPv6 双栈预警", status: .warn, summary: "检测到全局 IPv6", detail: "目标设备存在非 fe80:: 邻居，可能绕过 IPv4 引导。")
            }
        }
        return PortalEnvCheckItem(id: "ipv6_warn", title: "IPv6 双栈预警", status: .pass, summary: "未发现全局 IPv6", detail: "未检测到目标设备的公网/ULA IPv6 邻居。")
    }

    // MARK: - 系统工具辅助

    nonisolated private static func nudgeKernelARP(for ips: [String], interfaceName: String) {
        let ifIndex: UInt32 = interfaceName.isEmpty ? 0 : if_nametoindex(interfaceName)
        var byte: UInt8 = 0
        for ip in ips {
            var dst = sockaddr_in()
            dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dst.sin_family = sa_family_t(AF_INET)
            dst.sin_port = UInt16(9).bigEndian // RFC 863 Discard，不触碰 9295/9296 串流端口
            guard ip.withCString({ inet_pton(AF_INET, $0, &dst.sin_addr) }) == 1 else { continue }
            let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { continue }
            if ifIndex != 0 {
                var idx = ifIndex
                setsockopt(sock, IPPROTO_IP, IP_BOUND_IF, &idx, socklen_t(MemoryLayout<UInt32>.size))
            }
            withUnsafePointer(to: &dst) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    _ = sendto(sock, &byte, 1, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            close(sock)
        }
    }

    nonisolated private static func ipv4UInt32(_ ip: String) -> UInt32? {
        var addr = in_addr()
        guard ip.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    nonisolated private static func readInterfaceMTU(_ iface: String) -> Int {
        let sock = socket(AF_INET, SOCK_DGRAM, 0)
        guard sock >= 0 else { return -1 }
        defer { close(sock) }
        var ifr = ifreq()
        let utf8 = Array(iface.utf8)
        let copyLen = min(utf8.count, Int(IFNAMSIZ) - 1)
        withUnsafeMutableBytes(of: &ifr.ifr_name) { dst in
            for i in 0..<copyLen { dst[i] = utf8[i] }
        }
        let siocGifMtu = UInt(0xC000_0000) | (UInt(MemoryLayout<ifreq>.size & 0x1FFF) << 16) | (UInt(0x69) << 8) | 51
        guard ioctl(sock, siocGifMtu, &ifr) == 0 else { return -1 }
        return Int(ifr.ifr_ifru.ifru_mtu)
    }

    nonisolated private static func isWiFiInterface(_ iface: String) -> Bool {
        if let scList = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for item in scList {
                if let bsd = SCNetworkInterfaceGetBSDName(item) as String?, bsd == iface,
                   let type = SCNetworkInterfaceGetInterfaceType(item) as String? {
                    return type == (kSCNetworkInterfaceTypeIEEE80211 as String)
                }
            }
        }
        return false
    }

    nonisolated private static func runQuickStdout(executable: String, arguments: [String], timeoutSeconds: Double) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        final class DataBox: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            func append(_ chunk: Data) {
                lock.lock()
                data.append(chunk)
                lock.unlock()
            }
            func snapshot() -> Data {
                lock.lock()
                defer { lock.unlock() }
                return data
            }
        }

        let box = DataBox()
        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }

        do {
            try proc.run()
        } catch {
            return nil
        }

        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let handle = outPipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                box.append(chunk)
            }
            readGroup.leave()
        }

        let waited = sem.wait(timeout: .now() + timeoutSeconds)
        if waited == .timedOut {
            proc.terminate()
            if sem.wait(timeout: .now() + 0.3) == .timedOut {
                kill(proc.processIdentifier, SIGKILL)
            }
            _ = readGroup.wait(timeout: .now() + 0.2)
            return nil
        }
        _ = readGroup.wait(timeout: .now() + 0.5)
        return String(data: box.snapshot(), encoding: .utf8)
    }
}
