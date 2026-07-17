import AppKit
import ApplicationServices

/// AXUIElement 的 Hashable 包装。同一窗口多次获取的 AXUIElement 满足 CFEqual/CFHash 一致。
nonisolated final class WindowHandle: Hashable {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }
    static func == (lhs: WindowHandle, rhs: WindowHandle) -> Bool { CFEqual(lhs.element, rhs.element) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

nonisolated enum WindowIdentity: Hashable {
    case ax(WindowHandle)
    case app(pid_t)
}

nonisolated struct SwitcherWindow {
    enum Target {
        case axWindow(WindowHandle)
        case appOnly           // App 的窗口都在其他 Space(AX 不可见)时的兜底
    }
    let app: NSRunningApplication
    let target: Target
    let title: String
    let isMinimized: Bool

    var identity: WindowIdentity {
        switch target {
        case .axWindow(let handle): return .ax(handle)
        case .appOnly: return .app(app.processIdentifier)
        }
    }
    var icon: NSImage { app.icon ?? NSImage(size: NSSize(width: 64, height: 64)) }
}

nonisolated enum WindowDiscovery {
    /// 单次 AX 跨进程调用的超时上限。忙碌 App 最多拖这么久即被跳过,
    /// 避免系统默认 6 秒超时造成秒级卡死。
    static let axMessagingTimeout: Float = 0.25

    /// 枚举给定常规 App 的可见窗口(含最小化、隐藏 App 的窗口)。
    /// AX 看不到任何窗口、但窗口服务器显示其有窗口的 App,生成 appOnly 兜底条目(其他 Space)。
    /// 每个 AX 调用都是到目标 App 的同步 IPC,可能阻塞——必须在后台线程调用,不要在主线程/事件 tap 内。
    static func snapshot(of runningApps: [NSRunningApplication]) -> [SwitcherWindow] {
        let pidsWithAnyWindow = windowServerPIDs()
        var result: [SwitcherWindow] = []

        let selfPID = ProcessInfo.processInfo.processIdentifier
        for app in runningApps
        where (app.activationPolicy == .regular || app.processIdentifier == selfPID) && !app.isTerminated {
            let isSelf = app.processIdentifier == selfPID
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, axMessagingTimeout)
            var value: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value)
            let axWindows = (err == .success ? value as? [AXUIElement] : nil) ?? []

            var appended = false
            for element in axWindows {
                AXUIElementSetMessagingTimeout(element, axMessagingTimeout)
                guard copyString(element, kAXRoleAttribute) == kAXWindowRole else { continue }
                let title = copyString(element, kAXTitleAttribute) ?? ""
                guard !title.isEmpty else { continue }
                let minimized = copyBool(element, kAXMinimizedAttribute) ?? false
                result.append(SwitcherWindow(
                    app: app,
                    target: .axWindow(WindowHandle(element)),
                    title: title,
                    isMinimized: minimized
                ))
                appended = true
            }
            // 兜底:AX 一个窗口都看不到,但窗口服务器里有它的窗口(在其他 Space)。
            // 自身进程不做兜底(切换面板等无标题辅助窗口不应产生条目)。
            if !appended && !isSelf && pidsWithAnyWindow.contains(app.processIdentifier) {
                result.append(SwitcherWindow(
                    app: app,
                    target: .appOnly,
                    title: app.localizedName ?? "未知应用",
                    isMinimized: false
                ))
            }
        }
        return result
    }

    /// 通过 CGWindowList(.optionAll,跨所有 Space)找出拥有普通窗口的进程。
    /// 只读 PID/layer/bounds,不读 kCGWindowName,因此不需要屏幕录制权限。
    private static func windowServerPIDs() -> Set<pid_t> {
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var pids = Set<pid_t>()
        for entry in info {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? Double,
                  let height = bounds["Height"] as? Double,
                  width >= 80, height >= 60
            else { continue }
            pids.insert(pid)
        }
        return pids
    }

    static func copyString(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func copyBool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? Bool
    }
}
