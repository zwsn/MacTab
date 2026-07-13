import AppKit
import ApplicationServices

enum WindowActivator {
    /// 激活目标:反最小化 → 取消隐藏 → AXRaise → 激活 App。appOnly 条目只激活 App(系统自动跳到其 Space)。
    /// 自身窗口走 AppKit 专用路径:NSRunningApplication.activate() 对自身进程无效。
    static func activate(_ window: SwitcherWindow) {
        if window.app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            activateSelf(window)
            return
        }
        if window.app.isHidden {
            window.app.unhide()
        }
        switch window.target {
        case .axWindow(let handle):
            if window.isMinimized {
                AXUIElementSetAttributeValue(handle.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
            AXUIElementPerformAction(handle.element, kAXRaiseAction as CFString)
        case .appOnly:
            break
        }
        window.app.activate()
    }

    private static func activateSelf(_ window: SwitcherWindow) {
        NSApp.activate(ignoringOtherApps: true)
        guard case .axWindow(let handle) = window.target,
              let title = WindowDiscovery.copyString(handle.element, kAXTitleAttribute as String),
              let nsWindow = NSApp.windows.first(where: { $0.title == title })
        else { return }
        if nsWindow.isMiniaturized {
            nsWindow.deminiaturize(nil)
        }
        nsWindow.makeKeyAndOrderFront(nil)
    }
}
