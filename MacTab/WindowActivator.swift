import AppKit
import ApplicationServices

enum WindowActivator {
    private nonisolated final class GenerationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64 = 0

        func next() -> UInt64 {
            lock.lock()
            value &+= 1
            let current = value
            lock.unlock()
            return current
        }

        func current() -> UInt64 {
            lock.lock()
            let current = value
            lock.unlock()
            return current
        }
    }

    private nonisolated static let generation = GenerationBox()

    /// 激活目标窗口:
    /// - 自身窗口直接通过 AppKit deminiaturize + makeKeyAndOrderFront(避免自进程 AX 死锁)。
    /// - 其他 App 的操作放后台执行,结合 SkyLight WindowServer 精确单窗聚焦 + AX 反最小化/Raise + LaunchServices reopen 兜底。
    static func activate(_ window: SwitcherWindow) {
        let gen = generation.next()
        let pid = window.app.processIdentifier
        if pid == ProcessInfo.processInfo.processIdentifier {
            activateSelf(window)
            return
        }

        let app = window.app
        let wasHiddenHint = app.isHidden
        if wasHiddenHint {
            app.unhide()
        }

        Task.detached(priority: .userInitiated) {
            await activateExternal(window, pid: pid, wasHiddenHint: wasHiddenHint, gen: gen)
        }
    }

    private static func activateSelf(_ window: SwitcherWindow) {
        NSApp.activate(ignoringOtherApps: true)
        let candidate = NSApp.windows.first {
            $0.level == .normal && !($0 is NSPanel) && $0.title == window.title
        } ?? NSApp.windows.first {
            $0.level == .normal && !($0 is NSPanel) && $0.canBecomeMain
        }
        guard let nsWindow = candidate else { return }
        if nsWindow.isMiniaturized {
            nsWindow.deminiaturize(nil)
        }
        nsWindow.makeKeyAndOrderFront(nil)
        nsWindow.orderFrontRegardless()
    }

    private static func appState(_ app: NSRunningApplication) -> (terminated: Bool, hidden: Bool, active: Bool, url: URL?) {
        (app.isTerminated, app.isHidden, app.isActive, app.bundleURL ?? app.executableURL)
    }

    @discardableResult
    private static func activateRunningApp(_ app: NSRunningApplication) -> Bool {
        if app.isHidden {
            app.unhide()
        }
        return app.activate()
    }

    private nonisolated static func activateExternal(
        _ window: SwitcherWindow,
        pid: pid_t,
        wasHiddenHint: Bool,
        gen: UInt64
    ) async {
        let app = window.app
        let initial = await appState(app)
        guard !initial.terminated, generation.current() == gen else { return }

        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, WindowDiscovery.axMessagingTimeout)

        let wasHidden = wasHiddenHint || initial.hidden || (WindowDiscovery.copyBool(axApp, kAXHiddenAttribute) == true)
        if wasHidden {
            _ = await MainActor.run {
                if app.isHidden { app.unhide() }
            }
            AXUIElementSetAttributeValue(axApp, kAXHiddenAttribute as CFString, kCFBooleanFalse)
            await waitUntilUnhidden(axApp: axApp, app: app, gen: gen)
        }
        guard !(await appState(app)).terminated, generation.current() == gen else { return }

        switch window.target {
        case .axWindow(let handle):
            await activateAXWindow(
                handle.element,
                windowID: window.windowID,
                app: app,
                pid: pid,
                axApp: axApp,
                wasMinimizedHint: window.isMinimized,
                wasHidden: wasHidden,
                gen: gen
            )
        case .appOnly:
            await activateAppOnly(app: app, pid: pid, axApp: axApp, windowID: window.windowID, gen: gen)
        }
    }

    private nonisolated static func activateAXWindow(
        _ element: AXUIElement,
        windowID: CGWindowID?,
        app: NSRunningApplication,
        pid: pid_t,
        axApp: AXUIElement,
        wasMinimizedHint: Bool,
        wasHidden: Bool,
        gen: UInt64
    ) async {
        AXUIElementSetMessagingTimeout(element, WindowDiscovery.axMessagingTimeout)
        let liveMinimized = WindowDiscovery.copyBool(element, kAXMinimizedAttribute) ?? false
        let wasMinimized = wasMinimizedHint || liveMinimized

        if wasMinimized {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)

        if let wid = windowID, !wasMinimized, SkyLightBridge.focusWindow(pid: pid, windowID: wid) {
            // SkyLight 精确切到指定 windowID 后稍作校验,未激活再补 AppKit 兜底
        } else {
            await activateApp(app, axApp: axApp)
        }

        if wasMinimized || wasHidden {
            for _ in 0..<6 {
                try? await Task.sleep(nanoseconds: 55_000_000)
                guard !(await appState(app)).terminated, generation.current() == gen else { return }
                let stillMin = WindowDiscovery.copyBool(element, kAXMinimizedAttribute)
                if stillMin == false {
                    break
                }
                if stillMin == true {
                    AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
            }

            let state = await appState(app)
            guard !state.terminated, generation.current() == gen else { return }
            if (WindowDiscovery.copyBool(element, kAXMinimizedAttribute) == true || !WindowDiscovery.hasOnscreenWindow(pid: pid)) {
                await reopenApplication(url: state.url)
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        } else {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }

        let finalState = await appState(app)
        guard !finalState.terminated, generation.current() == gen else { return }
        if let wid = windowID, !wasMinimized {
            _ = SkyLightBridge.focusWindow(pid: pid, windowID: wid)
        }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        if !finalState.active {
            await activateApp(app, axApp: axApp)
        }
    }

    private nonisolated static func activateAppOnly(
        app: NSRunningApplication,
        pid: pid_t,
        axApp: AXUIElement,
        windowID: CGWindowID?,
        gen: UInt64
    ) async {
        if let wid = windowID {
            _ = SkyLightBridge.focusWindow(pid: pid, windowID: wid)
        }
        await activateApp(app, axApp: axApp)
        try? await Task.sleep(nanoseconds: 90_000_000)
        let state = await appState(app)
        guard !state.terminated, generation.current() == gen else { return }

        if WindowDiscovery.hasOnscreenWindow(pid: pid) {
            return
        }

        if let minimizedWindow = findFirstMinimizedWindow(axApp: axApp) {
            AXUIElementSetMessagingTimeout(minimizedWindow, WindowDiscovery.axMessagingTimeout)
            AXUIElementSetAttributeValue(minimizedWindow, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementSetAttributeValue(minimizedWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(minimizedWindow, kAXRaiseAction as CFString)
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !(await appState(app)).terminated, generation.current() == gen else { return }
            AXUIElementSetAttributeValue(minimizedWindow, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(minimizedWindow, kAXRaiseAction as CFString)
            await activateApp(app, axApp: axApp)
            if WindowDiscovery.hasOnscreenWindow(pid: pid) {
                return
            }
        }

        let latestState = await appState(app)
        guard !latestState.terminated, generation.current() == gen else { return }
        await reopenApplication(url: latestState.url)
    }

    private nonisolated static func waitUntilUnhidden(axApp: AXUIElement, app: NSRunningApplication, gen: UInt64) async {
        for _ in 0..<8 {
            guard generation.current() == gen else { return }
            let hiddenAppKit = await appState(app).hidden
            if !hiddenAppKit && WindowDiscovery.copyBool(axApp, kAXHiddenAttribute) != true {
                return
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    private nonisolated static func findFirstMinimizedWindow(axApp: AXUIElement) -> AXUIElement? {
        var candidates: [AXUIElement] = []
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
           let wins = value as? [AXUIElement] {
            candidates.append(contentsOf: wins)
        }
        var mainVal: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &mainVal) == .success,
           let mainVal, CFGetTypeID(mainVal) == AXUIElementGetTypeID() {
            let mainEl = mainVal as! AXUIElement
            if !candidates.contains(where: { CFEqual($0, mainEl) }) {
                candidates.append(mainEl)
            }
        }
        for el in candidates {
            AXUIElementSetMessagingTimeout(el, WindowDiscovery.axMessagingTimeout)
            if WindowDiscovery.copyBool(el, kAXMinimizedAttribute) == true {
                return el
            }
        }
        return nil
    }

    private nonisolated static func activateApp(_ app: NSRunningApplication, axApp: AXUIElement) async {
        let activated = await activateRunningApp(app)
        if !activated {
            AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
    }

    private nonisolated static func reopenApplication(url: URL?) async {
        guard let url else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
                continuation.resume()
            }
        }
    }
}
