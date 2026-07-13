import AppKit
import ApplicationServices

enum WindowActivator {
    /// 激活目标:反最小化 → 取消隐藏 → AXRaise → 激活 App。appOnly 条目只激活 App(系统自动跳到其 Space)。
    static func activate(_ window: SwitcherWindow) {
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
}
