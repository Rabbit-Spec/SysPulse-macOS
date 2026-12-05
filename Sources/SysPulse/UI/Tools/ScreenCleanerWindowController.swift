import AppKit
import ApplicationServices
import SwiftUI

private func screenCleanerEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let refcon {
            let controller = Unmanaged<ScreenCleanerWindowController>.fromOpaque(refcon).takeUnretainedValue()
            if let tap = controller.activeEventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
        return Unmanaged.passUnretained(event)
    }

    if type == .keyDown {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if keyCode == 53 { // Escape
            Task { @MainActor in
                ScreenCleanerWindowController.shared.closeCleaner()
            }
            return nil
        }
    }

    // Swallow all keyboard, modifier, and NX_SYSDEFINED (brightness/volume/media) events
    return nil
}

@MainActor
public final class ScreenCleanerWindowController: NSWindowController {
    public static let shared = ScreenCleanerWindowController()

    private var overlayWindows: [NSWindow] = []
    private var localEventMonitor: Any?
    nonisolated(unsafe) fileprivate var activeEventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private init() {
        let window = Self.makeBlackoutWindow(frame: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900))
        super.init(window: window)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makeBlackoutWindow(frame: NSRect) -> NSWindow {
        let win = NSWindow(
            contentRect: frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = true
        win.backgroundColor = .black
        win.level = .screenSaver
        win.ignoresMouseEvents = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.isReleasedWhenClosed = false
        return win
    }

    public func startCleaning() {
        closeCleaner()

        let hasAccessibility = AXIsProcessTrusted()
        installEventTapIfAuthorized(hasAccessibility: hasAccessibility)
        let isFullLockActive = (activeEventTap != nil)

        let screens = NSScreen.screens
        let primaryScreen = NSScreen.main ?? screens.first
        let cleanerRootView = ScreenCleanerView(isFullKeyboardLocked: isFullLockActive) { [weak self] in
            self?.closeCleaner()
        }

        if let mainWindow = self.window {
            if let primaryScreen {
                mainWindow.setFrame(primaryScreen.frame, display: true)
            }
            mainWindow.contentView = NSHostingView(rootView: cleanerRootView)
            mainWindow.makeKeyAndOrderFront(nil)
            overlayWindows.append(mainWindow)
        }

        for screen in screens where screen !== primaryScreen {
            let extraWindow = Self.makeBlackoutWindow(frame: screen.frame)
            extraWindow.orderFrontRegardless()
            overlayWindows.append(extraWindow)
        }

        NSApp.activate(ignoringOtherApps: true)

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            if event.type == .keyDown && event.keyCode == 53 { // Escape
                self?.closeCleaner()
            }
            // Swallow local keyboard events so macOS does not emit error beeps
            return nil
        }
    }

    public func closeCleaner() {
        if let tap = activeEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = activeEventTap {
            CFMachPortInvalidate(tap)
            activeEventTap = nil
        }
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
        for win in overlayWindows {
            win.orderOut(nil)
        }
        overlayWindows.removeAll()
        SystemPermissionManager.shared.checkAccessibilityPermission()
    }

    private func installEventTapIfAuthorized(hasAccessibility: Bool) {
        guard hasAccessibility else { return }

        let keyDownMask = CGEventMask(1) << CGEventType.keyDown.rawValue
        let keyUpMask = CGEventMask(1) << CGEventType.keyUp.rawValue
        let flagsMask = CGEventMask(1) << CGEventType.flagsChanged.rawValue
        // NX_SYSDEFINED (rawValue 14) carries brightness, volume, and media key events
        let sysDefinedMask = CGEventMask(1) << 14
        let mask = keyDownMask | keyUpMask | flagsMask | sysDefinedMask

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: screenCleanerEventTapCallback,
            userInfo: refcon
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.activeEventTap = tap
        self.runLoopSource = source
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}

public struct ScreenCleanerView: View {
    public var isFullKeyboardLocked: Bool = false
    public var onExit: () -> Void

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                Image(systemName: "sparkles")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(Color.cyan)
                    .symbolEffect(.pulse, options: .repeating)

                VStack(spacing: 8) {
                    Text("清洁屏幕模式已开启")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)

                    Text(
                        isFullKeyboardLocked
                            ? "全局键盘与亮度/音量等功能键已锁定，可放心擦拭屏幕与键盘。"
                            : "已锁定普通按键；在设置 → 工具中开启「清洁屏幕无障碍权限」可同时拦截亮度与音量键。"
                    )
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
                }

                Button(action: onExit) {
                    Text("按 Esc 退出")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .pointingHandOnHover()
            }
        }
    }
}
