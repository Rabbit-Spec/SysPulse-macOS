import Foundation
import Synchronization

// Test with synthetic byte counts, an isolated preference domain and a private temporary directory.
@main struct ClipboardCacheTests {
    @MainActor
    static func main() async throws {
        let fm = FileManager.default
        let name = "ClipboardCacheTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let temp = fm.temporaryDirectory.appendingPathComponent(name)
        let dir = temp.appendingPathComponent("shared-pasteboard")
        let archive = dir.appendingPathComponent("archives")
        defer {
            defaults.removePersistentDomain(forName: name)
            try? fm.removeItem(at: temp)
        }
        let missing = try ClipboardCacheUsage.scan(at: dir)
        precondition(missing.bytes == 0 && !missing.directoryExists)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        let empty = try ClipboardCacheUsage.scan(at: dir)
        precondition(empty.bytes == 0 && empty.directoryExists)
        let sample = archive.appendingPathComponent("sample")
        try Data(repeating: 33, count: 8192).write(to: sample)
        let allocated = try ClipboardCacheUsage.allocatedBytes(at: dir)
        precondition(allocated > 0)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("skip"), withDestinationURL: sample)
        let afterSymlink = try ClipboardCacheUsage.allocatedBytes(at: dir)
        precondition(allocated == afterSymlink)
        try fm.linkItem(at: sample, to: archive.appendingPathComponent("sample-hardlink"))
        let scanned = try ClipboardCacheUsage.scan(at: dir)
        precondition(scanned.bytes == allocated && scanned.fileCount == 1 && scanned.topEntries.count == 1)
        precondition(["archives/sample", "archives/sample-hardlink"].contains(scanned.topEntries[0].relativePath))
        do { _ = try ClipboardCacheUsage.allocatedBytes(at: sample); fatalError("Expected ENOTDIR") }
        catch POSIXError.ENOTDIR {}
        print("PASS directory states, nested file, symlink, hardlink deduplication and invalid path")

        let value = Mutex<Int64>(0)
        let ticks = Mutex<Int>(0)
        var alerts: [Int] = []
        @MainActor final class NotificationState {
            var permission = true
            var failPost = false
        }
        let state = NotificationState()
        let monitor = ClipboardCacheMonitor(interval: .milliseconds(75), defaults: defaults, measure: {
            ticks.withLock { $0 += 1 }
            let n = value.withLock { $0 }
            if n < 0 { throw POSIXError(.EACCES) }
            return n
        }, authorize: { _ in state.permission }, deliver: { _, level in
            if state.failPost { throw POSIXError(.EIO) }
            alerts.append(level)
        })
        func check(_ n: Int64) async throws {
            value.withLock { $0 = n }
            monitor.refresh()
            for _ in 0..<500 {
                if !monitor.scanning { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            fatalError("scan timeout")
        }
        for n: Int64 in [0, 9_999_999_999, 10_000_000_000, 11_000_000_000, 49_999_999_999,
                          50_000_000_000, 51_000_000_000, 26_000_000_000, 50_000_000_000, 0, 436_000_000_000] {
            try await check(n)
        }
        precondition(alerts == [10, 50, 50, 50])
        try await check(-1)
        precondition(monitor.readFailed && monitor.bytes == nil)
        try await check(436_000_000_000)
        precondition(!monitor.readFailed && alerts.count == 4)
        try await check(0)
        state.permission = false
        try await check(10_000_000_000)
        precondition(monitor.notificationsAllowed == false && alerts.count == 4)
        state.permission = true
        state.failPost = true
        try await check(10_000_000_000)
        precondition(monitor.deliveryFailed && alerts.count == 4)
        state.failPost = false
        try await check(10_000_000_000)
        precondition(!monitor.deliveryFailed && alerts == [10, 50, 50, 50, 10])
        print("PASS threshold crossing, de-duplication, recovery, denial and retry")
        let count = ticks.withLock { $0 }
        monitor.start()
        monitor.start()
        for _ in 0..<100 {
            if ticks.withLock({ $0 }) >= count + 3 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        monitor.stop()
        let stopped = ticks.withLock { $0 }
        precondition(stopped >= count + 3)
        try await Task.sleep(for: .milliseconds(225))
        precondition(ticks.withLock { $0 } == stopped && alerts.count == 5)
        monitor.start()
        try await Task.sleep(for: .milliseconds(120))
        monitor.stop()
        precondition(ticks.withLock { $0 } > stopped && alerts.count == 5)
        print("PASS periodic monitoring, stop, resume and persisted alert band")
        let delayedChecks = Mutex<Int>(0)
        let pending = ClipboardCacheMonitor(interval: .milliseconds(80), defaults: defaults, measure: {
            delayedChecks.withLock { $0 += 1 }
            return 53_248
        }, authorize: { request in
            if request { try? await Task.sleep(for: .seconds(30)) }
            return false
        }, deliver: { _, _ in fatalError("unexpected notification") })
        pending.start()
        for _ in 0..<100 {
            if delayedChecks.withLock({ $0 }) >= 2 && !pending.scanning { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(delayedChecks.withLock { $0 } >= 2 && pending.bytes == 53_248 && !pending.scanning)
        pending.stop()
        print("PASS a pending permission prompt does not stall sampling")

        let manualTicks = Mutex<Int>(0)
        let configured = ClipboardCacheMonitor(defaults: defaults, measure: {
            manualTicks.withLock { $0 += 1 }
            return 4096
        }, authorize: { _ in false }, deliver: { _, _ in })
        precondition(configured.checkInterval == .thirtyMinutes)
        configured.setCheckInterval(.manual)
        let reloaded = ClipboardCacheMonitor(defaults: defaults, measure: {
            manualTicks.withLock { $0 += 1 }
            return 4096
        }, authorize: { _ in false }, deliver: { _, _ in })
        precondition(reloaded.checkInterval == .manual)
        reloaded.start()
        for _ in 0..<100 {
            if manualTicks.withLock({ $0 }) >= 1 && !reloaded.scanning { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(120))
        reloaded.stop()
        precondition(manualTicks.withLock { $0 } == 1)
        // Wake/restart while already holding data in manual mode must not trigger another scan.
        reloaded.start()
        try await Task.sleep(for: .milliseconds(100))
        reloaded.stop()
        precondition(manualTicks.withLock { $0 } == 1)
        print("PASS configurable check interval persistence and manual mode")
    }
}
