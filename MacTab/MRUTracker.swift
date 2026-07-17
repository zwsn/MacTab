import AppKit
import ApplicationServices
import MacTabCore

/// 维护窗口级 MRU:监听 App 激活提升其焦点窗口;切换器 commit 时显式提升目标窗口。
@MainActor
final class MRUTracker {
    private var order = MRUOrder<WindowIdentity>()

    init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.promoteFocusedWindow(of: app)
            }
        }
    }

    func promote(_ identity: WindowIdentity) {
        order.promote(identity)
    }

    func sorted(_ windows: [SwitcherWindow]) -> [SwitcherWindow] {
        order.sorted(windows, id: \.identity)
    }

    /// 把 app 当前焦点窗口提升为最近使用。
    func promoteFocusedWindow(of app: NSRunningApplication) {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, WindowDiscovery.axMessagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return }
        let element = value as! AXUIElement
        order.promote(.ax(WindowHandle(element)))
    }
}
