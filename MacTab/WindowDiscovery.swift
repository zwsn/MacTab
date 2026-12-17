import AppKit
import ApplicationServices
import CoreGraphics
import MacTabCore

/// AXUIElement 的 Hashable 包装。同一窗口多次获取的 AXUIElement 满足 CFEqual/CFHash 一致。
nonisolated final class WindowHandle: Hashable, @unchecked Sendable {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element }
    static func == (lhs: WindowHandle, rhs: WindowHandle) -> Bool { CFEqual(lhs.element, rhs.element) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

/// 窗口唯一身份:优先用全局唯一的 CGWindowID(跨 Space、跨 Remote Token 与 kAXWindows 稳定一致),
/// 无法取得 CGWindowID 时回退到 AXUIElement 或 App PID。
nonisolated enum WindowIdentity: Hashable, Sendable {
    case windowID(CGWindowID)
    case ax(WindowHandle)
    case app(pid_t)
}

nonisolated struct SwitcherWindow: @unchecked Sendable {
    enum Target: Sendable {
        case axWindow(WindowHandle)
        case appOnly           // App 有空间窗口但尚未拿到 AX 引用时的兜底
    }
    let app: NSRunningApplication
    let target: Target
    let windowID: CGWindowID?
    let title: String
    let isMinimized: Bool
    let isMain: Bool
    let isHidden: Bool
    let isOnCurrentSpace: Bool

    var identity: WindowIdentity {
        if let windowID, windowID != 0 {
            return .windowID(windowID)
        }
        switch target {
        case .axWindow(let handle): return .ax(handle)
        case .appOnly: return .app(app.processIdentifier)
        }
    }

    var icon: NSImage { app.icon ?? NSImage(size: NSSize(width: 64, height: 64)) }
}

nonisolated struct WindowServerEntry: Sendable {
    let pid: pid_t
    let windowID: CGWindowID
    let bounds: CGRect
    let isOnscreen: Bool
    let spaces: [Int]?
}

nonisolated enum WindowDiscovery {
    /// 单次 AX 跨进程调用的超时上限。
    static let axMessagingTimeout: Float = 0.25

    private static let discoveryQueue = DispatchQueue(
        label: "com.h3r4.MacTab.windowDiscovery",
        qos: .userInteractive,
        attributes: .concurrent
    )

    private static let appAttributes = [
        kAXWindowsAttribute,
        kAXMainWindowAttribute,
        kAXFocusedWindowAttribute,
    ] as CFArray

    private static let windowAttributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXMinimizedAttribute,
        kAXMainAttribute,
        kAXSizeAttribute,
    ] as CFArray

    /// 对所有常规 App 执行并行快照协调:
    /// 1) 当前 Space 的可见/最小化窗口直接通过 AX 批量读取;
    /// 2) 切到其他 Space/全屏的已有窗口通过 CGWindowID + SkyLight Space 校验保留其真实 AX 引用;
    /// 3) 可选在后台探测启动前已在其他 Space/隐藏态存在的窗口(Remote Token),补全真实标题与句柄;
    /// 4) 仍无法拿到 AX 引用的空间窗口生成 appOnly 兜底。
    static func snapshot(
        of runningApps: [NSRunningApplication],
        existingByPID: [pid_t: [SwitcherWindow]] = [:],
        probeMissingSpaceWindows: Bool = false,
        deadline: TimeInterval = 0.25
    ) -> (byPID: [pid_t: [SwitcherWindow]], ordered: [SwitcherWindow]) {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let eligibleApps = runningApps.filter {
            ($0.activationPolicy == .regular || $0.processIdentifier == selfPID) && !$0.isTerminated
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var freshAXByIndex = [[SwitcherWindow]?](repeating: nil, count: eligibleApps.count)
        var cgEntriesByPID: [pid_t: [WindowServerEntry]] = [:]
        var currentSpaces: Set<Int>?

        group.enter()
        discoveryQueue.async {
            let entries = windowServerEntries()
            let curSpaces = SkyLightBridge.currentSpaceIDs()
            lock.lock()
            cgEntriesByPID = entries
            currentSpaces = curSpaces
            lock.unlock()
            group.leave()
        }

        for (index, app) in eligibleApps.enumerated() {
            group.enter()
            discoveryQueue.async {
                let isSelf = app.processIdentifier == selfPID
                let wins = discoverAXWindows(of: app, isSelf: isSelf, currentSpaces: nil)
                lock.lock()
                freshAXByIndex[index] = wins
                lock.unlock()
                group.leave()
            }
        }

        _ = group.wait(timeout: .now() + deadline)

        lock.lock()
        let resolvedAX = freshAXByIndex
        let serverMap = cgEntriesByPID
        let curSpaces = currentSpaces
        lock.unlock()

        var byPID: [pid_t: [SwitcherWindow]] = [:]
        var ordered: [SwitcherWindow] = []
        ordered.reserveCapacity(eligibleApps.count * 2)

        for (index, app) in eligibleApps.enumerated() {
            let pid = app.processIdentifier
            let isSelf = pid == selfPID
            let serverEntries = serverMap[pid] ?? []
            let serverByWID = Dictionary(uniqueKeysWithValues: serverEntries.map { ($0.windowID, $0) })

            var appWindows: [SwitcherWindow] = []
            let baseAX = resolvedAX[index] ?? existingByPID[pid] ?? []

            for w in baseAX {
                let onCurrent = resolveIsOnCurrentSpace(
                    windowID: w.windowID,
                    isMinimized: w.isMinimized,
                    serverByWID: serverByWID,
                    currentSpaces: curSpaces
                )
                appWindows.append(SwitcherWindow(
                    app: app,
                    target: w.target,
                    windowID: w.windowID,
                    title: w.title,
                    isMinimized: w.isMinimized,
                    isMain: w.isMain,
                    isHidden: app.isHidden,
                    isOnCurrentSpace: onCurrent
                ))
            }

            var seenWIDs = Set(appWindows.compactMap(\.windowID))

            // 保留已缓存但当前被移至其他 Space / 全屏的窗口(在 WindowServer 中依然存活于某个 Space)
            if let existing = existingByPID[pid] {
                for prev in existing {
                    guard case .axWindow(let handle) = prev.target,
                          let wid = prev.windowID,
                          !seenWIDs.contains(wid),
                          let entry = serverByWID[wid]
                    else { continue }

                    if let refreshed = refreshSingleWindow(handle.element, app: app, isSelf: isSelf, knownWID: wid, serverEntry: entry, currentSpaces: curSpaces) {
                        appWindows.append(refreshed)
                        seenWIDs.insert(wid)
                    }
                }
            }

            // 后台启动/切 Space 时探测尚未出现在 kAXWindows 中的真实窗口(其他 Space 或隐藏态窗口)
            if probeMissingSpaceWindows && !isSelf {
                let missingEntries = serverEntries.filter { !seenWIDs.contains($0.windowID) }
                for entry in missingEntries.prefix(4) {
                    guard let el = SkyLightBridge.discoverAXWindow(pid: pid, matching: entry.windowID),
                          let recovered = refreshSingleWindow(el, app: app, isSelf: false, knownWID: entry.windowID, serverEntry: entry, currentSpaces: curSpaces)
                    else { continue }
                    appWindows.append(recovered)
                    seenWIDs.insert(entry.windowID)
                }
            }

            if appWindows.isEmpty && !isSelf && !serverEntries.isEmpty {
                let anyOnCurrent = serverEntries.contains {
                    isEntryOnCurrentSpace($0, currentSpaces: curSpaces)
                }
                appWindows.append(SwitcherWindow(
                    app: app,
                    target: .appOnly,
                    windowID: serverEntries.first?.windowID,
                    title: app.localizedName ?? "未知应用",
                    isMinimized: false,
                    isMain: false,
                    isHidden: app.isHidden,
                    isOnCurrentSpace: anyOnCurrent
                ))
            }

            if !appWindows.isEmpty {
                byPID[pid] = appWindows
                ordered.append(contentsOf: appWindows)
            }
        }
        return (byPID, ordered)
    }

    /// 刷新单个 App 的窗口列表(用于 AXObserver 回调或激活通知,通常耗时 < 1.5ms)。
    static func discoverSingleApp(
        _ app: NSRunningApplication,
        existing: [SwitcherWindow],
        probeMissing: Bool = false
    ) -> [SwitcherWindow] {
        guard !app.isTerminated else { return [] }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let isSelf = app.processIdentifier == selfPID
        let pid = app.processIdentifier
        let curSpaces = SkyLightBridge.currentSpaceIDs()
        let serverEntries = windowServerEntries(forPID: pid)[pid] ?? []
        let serverByWID = Dictionary(uniqueKeysWithValues: serverEntries.map { ($0.windowID, $0) })

        var appWindows = discoverAXWindows(of: app, isSelf: isSelf, currentSpaces: curSpaces, serverByWID: serverByWID)
        var seenWIDs = Set(appWindows.compactMap(\.windowID))

        for prev in existing {
            guard case .axWindow(let handle) = prev.target,
                  let wid = prev.windowID,
                  !seenWIDs.contains(wid),
                  let entry = serverByWID[wid]
            else { continue }
            if let refreshed = refreshSingleWindow(handle.element, app: app, isSelf: isSelf, knownWID: wid, serverEntry: entry, currentSpaces: curSpaces) {
                appWindows.append(refreshed)
                seenWIDs.insert(wid)
            }
        }

        if probeMissing && !isSelf {
            let missingEntries = serverEntries.filter { !seenWIDs.contains($0.windowID) }
            for entry in missingEntries.prefix(4) {
                guard let el = SkyLightBridge.discoverAXWindow(pid: pid, matching: entry.windowID),
                      let recovered = refreshSingleWindow(el, app: app, isSelf: false, knownWID: entry.windowID, serverEntry: entry, currentSpaces: curSpaces)
                else { continue }
                appWindows.append(recovered)
                seenWIDs.insert(entry.windowID)
            }
        }

        if appWindows.isEmpty && !isSelf && !serverEntries.isEmpty {
            let anyOnCurrent = serverEntries.contains { isEntryOnCurrentSpace($0, currentSpaces: curSpaces) }
            appWindows.append(SwitcherWindow(
                app: app,
                target: .appOnly,
                windowID: serverEntries.first?.windowID,
                title: app.localizedName ?? "未知应用",
                isMinimized: false,
                isMain: false,
                isHidden: app.isHidden,
                isOnCurrentSpace: anyOnCurrent
            ))
        }
        return appWindows
    }

    private static func discoverAXWindows(
        of app: NSRunningApplication,
        isSelf: Bool,
        currentSpaces: Set<Int>?,
        serverByWID: [CGWindowID: WindowServerEntry] = [:]
    ) -> [SwitcherWindow] {
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, axMessagingTimeout)

        var appValues: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(axApp, appAttributes, [], &appValues)

        var elements: [AXUIElement] = []
        var mainWindowElement: AXUIElement?
        if err == .success, let arr = appValues as? [AnyObject] {
            if let wins = arr.first as? [AXUIElement] {
                elements.append(contentsOf: wins)
            }
            if arr.count > 1, CFGetTypeID(arr[1]) == AXUIElementGetTypeID() {
                let el = arr[1] as! AXUIElement
                mainWindowElement = el
                if !elements.contains(where: { CFEqual($0, el) }) {
                    elements.append(el)
                }
            }
            if arr.count > 2, CFGetTypeID(arr[2]) == AXUIElementGetTypeID() {
                let el = arr[2] as! AXUIElement
                if !elements.contains(where: { CFEqual($0, el) }) {
                    elements.append(el)
                }
            }
        } else {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
               let wins = value as? [AXUIElement] {
                elements = wins
            }
        }

        var discovered: [SwitcherWindow] = []
        discovered.reserveCapacity(elements.count)
        for element in elements {
            let wid = SkyLightBridge.windowID(of: element)
            let isMainHint = mainWindowElement.map { CFEqual($0, element) } ?? false
            if let win = buildSwitcherWindow(
                element: element,
                app: app,
                isSelf: isSelf,
                knownWID: wid,
                isMainHint: isMainHint,
                serverEntry: wid.flatMap { serverByWID[$0] },
                currentSpaces: currentSpaces
            ) {
                discovered.append(win)
            }
        }
        return discovered
    }

    private static func refreshSingleWindow(
        _ element: AXUIElement,
        app: NSRunningApplication,
        isSelf: Bool,
        knownWID: CGWindowID,
        serverEntry: WindowServerEntry,
        currentSpaces: Set<Int>?
    ) -> SwitcherWindow? {
        buildSwitcherWindow(
            element: element,
            app: app,
            isSelf: isSelf,
            knownWID: knownWID,
            isMainHint: false,
            serverEntry: serverEntry,
            currentSpaces: currentSpaces
        )
    }

    private static func buildSwitcherWindow(
        element: AXUIElement,
        app: NSRunningApplication,
        isSelf: Bool,
        knownWID: CGWindowID?,
        isMainHint: Bool,
        serverEntry: WindowServerEntry?,
        currentSpaces: Set<Int>?
    ) -> SwitcherWindow? {
        AXUIElementSetMessagingTimeout(element, axMessagingTimeout)
        var values: CFArray?
        let wErr = AXUIElementCopyMultipleAttributeValues(element, windowAttributes, [], &values)

        let role: String?
        let subrole: String?
        let rawTitle: String?
        let minimized: Bool
        let attrMain: Bool
        let size: CGSize?

        if wErr == .success, let arr = values as? [AnyObject] {
            role = arr.count > 0 ? arr[0] as? String : nil
            subrole = arr.count > 1 ? arr[1] as? String : nil
            rawTitle = arr.count > 2 ? arr[2] as? String : nil
            minimized = (arr.count > 3 ? arr[3] as? Bool : nil) ?? false
            attrMain = (arr.count > 4 ? arr[4] as? Bool : nil) ?? false
            if arr.count > 5, CFGetTypeID(arr[5]) == AXValueGetTypeID() {
                var cgSize = CGSize.zero
                size = AXValueGetValue(arr[5] as! AXValue, .cgSize, &cgSize) ? cgSize : nil
            } else {
                size = nil
            }
        } else {
            role = copyString(element, kAXRoleAttribute)
            subrole = copyString(element, kAXSubroleAttribute)
            rawTitle = copyString(element, kAXTitleAttribute)
            minimized = copyBool(element, kAXMinimizedAttribute) ?? false
            attrMain = copyBool(element, kAXMainAttribute) ?? false
            size = copySize(element, kAXSizeAttribute)
        }

        if isSelf && (rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return nil
        }

        guard let title = WindowFilterRules.resolvedTitle(
            role: role,
            subrole: subrole,
            rawTitle: rawTitle,
            size: size,
            isMinimized: minimized,
            appName: app.localizedName
        ) else { return nil }

        let onCurrent: Bool
        if let serverEntry, let currentSpaces {
            onCurrent = isEntryOnCurrentSpace(serverEntry, currentSpaces: currentSpaces)
        } else if let knownWID, let currentSpaces, let winSpaces = SkyLightBridge.spaces(for: knownWID) {
            onCurrent = winSpaces.isEmpty ? !minimized : winSpaces.contains { currentSpaces.contains($0) }
        } else {
            onCurrent = true
        }

        return SwitcherWindow(
            app: app,
            target: .axWindow(WindowHandle(element)),
            windowID: knownWID,
            title: title,
            isMinimized: minimized,
            isMain: attrMain || isMainHint,
            isHidden: app.isHidden,
            isOnCurrentSpace: onCurrent
        )
    }

    private static func resolveIsOnCurrentSpace(
        windowID: CGWindowID?,
        isMinimized: Bool,
        serverByWID: [CGWindowID: WindowServerEntry],
        currentSpaces: Set<Int>?
    ) -> Bool {
        if let windowID, let entry = serverByWID[windowID] {
            return isEntryOnCurrentSpace(entry, currentSpaces: currentSpaces)
        }
        return true
    }

    private static func isEntryOnCurrentSpace(_ entry: WindowServerEntry, currentSpaces: Set<Int>?) -> Bool {
        guard let currentSpaces, let spaces = entry.spaces, !spaces.isEmpty else { return true }
        return spaces.contains { currentSpaces.contains($0) }
    }

    /// 枚举 CGWindowList(.optionAll) 中的实质性普通窗口(按 PID 分组)。
    /// 利用 SkyLight spaces 过滤无所属 Space 的幽灵窗(AutoFill、500x500 离屏容器等);不读 kCGWindowName。
    private static func windowServerEntries(forPID filterPID: pid_t? = nil) -> [pid_t: [WindowServerEntry]] {
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        var byPID: [pid_t: [WindowServerEntry]] = [:]

        for entry in info {
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t else { continue }
            if let filterPID, pid != filterPID { continue }
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  let wid = entry[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            let isOnscreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false

            guard WindowFilterRules.isSubstantialUserWindow(
                layer: layer,
                bounds: bounds,
                isOnscreen: isOnscreen,
                primaryDisplayHeight: primaryHeight
            ) else { continue }

            let spaces = SkyLightBridge.spaces(for: wid)
            if let spaces, spaces.isEmpty {
                // 不属于任何 Space(未上屏/关闭缓存/AutoFill 弹窗等)的离屏窗口不作为可切窗口
                continue
            }

            byPID[pid, default: []].append(WindowServerEntry(
                pid: pid,
                windowID: wid,
                bounds: bounds,
                isOnscreen: isOnscreen,
                spaces: spaces
            ))
        }
        return byPID
    }

    /// 检查某个进程当前是否已有在屏上的普通窗口(仅读 layer/bounds,不读 kCGWindowName)。
    static func hasOnscreenWindow(pid: pid_t) -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for entry in info {
            guard let entryPID = entry[kCGWindowOwnerPID as String] as? pid_t, entryPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= WindowFilterRules.minimumWindowWidth,
                  bounds.height >= WindowFilterRules.minimumWindowHeight
            else { continue }
            return true
        }
        return false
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

    static func copySize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }
}
