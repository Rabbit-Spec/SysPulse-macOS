import Foundation
import Observation
import UserNotifications

enum ClipboardCacheCheckInterval: Int, CaseIterable, Identifiable, Sendable {
    case thirtyMinutes = 1800
    case oneHour = 3600
    case manual = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .thirtyMinutes: return "30 分钟"
        case .oneHour: return "1 小时"
        case .manual: return "仅手动"
        }
    }

    var statusSummary: String {
        switch self {
        case .thirtyMinutes: return "每 30 分钟自动检查"
        case .oneHour: return "每 1 小时自动检查"
        case .manual: return "仅手动检查"
        }
    }

    var duration: Duration? {
        rawValue > 0 ? .seconds(rawValue) : nil
    }
}

@MainActor @Observable
final class ClipboardCacheMonitor {
    static let shared = ClipboardCacheMonitor()
    static let levelKey = "SP_ClipboardCache_LastAlertLevel"
    static let intervalKey = "SP_ClipboardCache_CheckIntervalSeconds"
    nonisolated static let notificationIdentifier = "com.rabbit.syspulse.clipboard-cache"

    private(set) var bytes: Int64?
    private(set) var directoryExists = false
    private(set) var fileCount = 0
    private(set) var topEntries: [ClipboardCacheUsage.Entry] = []
    private(set) var checkedAt: Date?
    private(set) var scanning = false
    private(set) var readFailed = false
    private(set) var deliveryFailed = false
    private(set) var notificationsAllowed: Bool?
    private(set) var checkInterval: ClipboardCacheCheckInterval

    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    private let customInterval: Duration?
    private let defaults: UserDefaults
    private let measureScan: @Sendable () throws -> ClipboardCacheUsage.ScanResult
    private let authorize: @MainActor (Bool) async -> Bool
    private let deliver: @MainActor (Int64, Int) async throws -> Void

    init(
        interval: Duration? = nil,
        defaults: UserDefaults = .standard,
        measureScan: @escaping @Sendable () throws -> ClipboardCacheUsage.ScanResult = { try ClipboardCacheUsage.scan() },
        authorize: @escaping @MainActor (Bool) async -> Bool = ClipboardCacheAlerts.allowed,
        deliver: @escaping @MainActor (Int64, Int) async throws -> Void = ClipboardCacheAlerts.post
    ) {
        self.customInterval = interval
        self.defaults = defaults
        if let raw = defaults.object(forKey: Self.intervalKey) as? Int,
           let saved = ClipboardCacheCheckInterval(rawValue: raw) {
            self.checkInterval = saved
        } else {
            self.checkInterval = .thirtyMinutes
        }
        self.measureScan = measureScan
        self.authorize = authorize
        self.deliver = deliver
    }

    convenience init(
        interval: Duration? = nil,
        defaults: UserDefaults = .standard,
        measure: @escaping @Sendable () throws -> Int64,
        authorize: @escaping @MainActor (Bool) async -> Bool = ClipboardCacheAlerts.allowed,
        deliver: @escaping @MainActor (Int64, Int) async throws -> Void = ClipboardCacheAlerts.post
    ) {
        self.init(
            interval: interval,
            defaults: defaults,
            measureScan: {
                ClipboardCacheUsage.ScanResult(
                    bytes: try measure(),
                    directoryExists: true,
                    fileCount: 0,
                    topEntries: []
                )
            },
            authorize: authorize,
            deliver: deliver
        )
    }

    var level: Int { ClipboardCacheUsage.level(bytes ?? 0) }
    var sizeText: String { bytes.map(ClipboardCacheUsage.formatted) ?? "—" }
    var stateText: String {
        if scanning { return "检查中" }
        if readFailed { return "读取失败" }
        if bytes == nil { return "待检查" }
        return level == 50 ? "占用过高" : (level == 10 ? "占用偏高" : "正常")
    }

    func setCheckInterval(_ interval: ClipboardCacheCheckInterval) {
        guard checkInterval != interval else { return }
        checkInterval = interval
        defaults.set(interval.rawValue, forKey: Self.intervalKey)
        if isRunning {
            rescheduleLoop()
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        // A pending system prompt must never block manual or periodic cache scans.
        permissionTask = Task { [weak self, authorize] in
            let allowed = await authorize(true)
            guard let self, !Task.isCancelled else { return }
            let needsRetry = allowed && notificationsAllowed == false && level > 0
            notificationsAllowed = allowed
            if needsRetry { refresh() }
        }
        if customInterval != nil || checkInterval != .manual || bytes == nil {
            refresh()
        }
        rescheduleLoop()
    }

    func stop() {
        isRunning = false
        permissionTask?.cancel()
        permissionTask = nil
        loop?.cancel()
        loop = nil
        scan?.cancel()
        scan = nil
        scanning = false
    }

    private func rescheduleLoop() {
        loop?.cancel()
        loop = nil
        guard let effectiveInterval = customInterval ?? checkInterval.duration else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: effectiveInterval) } catch { return }
                self?.refresh()
            }
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        scan = Task { [weak self, measureScan] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { scanning = false; scan = nil } }
            let worker = Task.detached(priority: .utility) { try measureScan() }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            checkedAt = Date()
            deliveryFailed = false
            switch result {
            case .failure:
                bytes = nil
                directoryExists = false
                fileCount = 0
                topEntries = []
                readFailed = true
                return
            case .success(let value):
                bytes = value.bytes
                directoryExists = value.directoryExists
                fileCount = value.fileCount
                topEntries = value.topEntries
                readFailed = false
            }
            let current = level
            let previous = defaults.integer(forKey: Self.levelKey)
            if current < previous { defaults.set(current, forKey: Self.levelKey) }
            let allowed = await authorize(false)
            guard !Task.isCancelled else { return }
            notificationsAllowed = allowed
            guard allowed, current > previous, let bytes else { return }
            do {
                try await deliver(bytes, current)
                if !Task.isCancelled { defaults.set(current, forKey: Self.levelKey) }
            } catch {
                if !Task.isCancelled { deliveryFailed = true }
            }
        }
    }
}

private enum ClipboardCacheAlerts {
    static let identifier = ClipboardCacheMonitor.notificationIdentifier

    @MainActor static func allowed(_ request: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let status: UNAuthorizationStatus = await withCheckedContinuation { continuation in
            center.getNotificationSettings { continuation.resume(returning: $0.authorizationStatus) }
        }
        switch status {
        case .authorized, .provisional:
            return true
        case .notDetermined where request && !Task.isCancelled:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return false
        }
    }

    @MainActor static func post(bytes: Int64, threshold: Int) async throws {
        let content = UNMutableNotificationContent()
        content.title = threshold == 50 ? "剪贴板缓存占用过高" : "剪贴板缓存提醒"
        content.body = "已占用 \(ClipboardCacheUsage.formatted(bytes))，达到 \(threshold) GB。请在 SysPulse 的模块中心查看。"
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try Task.checkCancellation()
        try await UNUserNotificationCenter.current().add(request)
    }
}
