import ApplicationServices
import CoreGraphics
import Foundation

/// 封装 HIServices / SkyLight 底层 WindowServer 能力(全部通过 dlsym 安全加载并自带降级判断):
/// - `_AXUIElementGetWindow`: 获取 AX 窗口对应的精确 CGWindowID。
/// - `SLSCopyManagedDisplaySpaces` / `SLSCopySpacesForWindows`: 准确判断窗口所属 Space(含全屏/跨桌面,自动排除无 Space 的幽灵窗)。
/// - `_AXUIElementCreateWithRemoteToken`: 发现其他 Space 或隐藏态下未出现在 kAXWindows 中的真实 AXWindow。
/// - `_SLPSSetFrontProcessWithOptions` / `SLPSPostEventRecordTo`: 按精确 CGWindowID 切到目标窗口(跨 Space 不闪烁同 App 其他窗口)。
nonisolated enum SkyLightBridge {
    private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias AXRemoteTokenFn = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private typealias MainConnFn = @convention(c) () -> UInt32
    private typealias CopyManagedDisplaySpacesFn = @convention(c) (UInt32) -> CFArray?
    private typealias CopySpacesForWindowsFn = @convention(c) (UInt32, Int32, CFArray) -> CFArray?
    private typealias GetProcessForPIDFn = @convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus
    private typealias SLPSSetFrontFn = @convention(c) (UnsafeMutableRawPointer, CGWindowID, UInt32) -> CGError
    private typealias SLPSPostEventFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>) -> CGError

    private struct Symbols: @unchecked Sendable {
        let axGetWindow: AXGetWindowFn?
        let axCreateFromToken: AXRemoteTokenFn?
        let mainConnectionID: MainConnFn?
        let copyManagedDisplaySpaces: CopyManagedDisplaySpacesFn?
        let copySpacesForWindows: CopySpacesForWindowsFn?
        let getProcessForPID: GetProcessForPIDFn?
        let slpsSetFrontProcess: SLPSSetFrontFn?
        let slpsPostEvent: SLPSPostEventFn?

        init() {
            let mainHandle = dlopen(nil, RTLD_LAZY)
            let hiServices = dlopen(
                "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/HIServices",
                RTLD_LAZY
            )
            let skyLight = dlopen(
                "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                RTLD_LAZY
            )

            axGetWindow = hiServices
                .flatMap { dlsym($0, "_AXUIElementGetWindow") }
                .map { unsafeBitCast($0, to: AXGetWindowFn.self) }
            axCreateFromToken = hiServices
                .flatMap { dlsym($0, "_AXUIElementCreateWithRemoteToken") }
                .map { unsafeBitCast($0, to: AXRemoteTokenFn.self) }
            mainConnectionID = skyLight
                .flatMap { dlsym($0, "SLSMainConnectionID") }
                .map { unsafeBitCast($0, to: MainConnFn.self) }
            copyManagedDisplaySpaces = skyLight
                .flatMap { dlsym($0, "SLSCopyManagedDisplaySpaces") }
                .map { unsafeBitCast($0, to: CopyManagedDisplaySpacesFn.self) }
            copySpacesForWindows = skyLight
                .flatMap { dlsym($0, "SLSCopySpacesForWindows") }
                .map { unsafeBitCast($0, to: CopySpacesForWindowsFn.self) }
            getProcessForPID = mainHandle
                .flatMap { dlsym($0, "GetProcessForPID") }
                .map { unsafeBitCast($0, to: GetProcessForPIDFn.self) }
            slpsSetFrontProcess = skyLight
                .flatMap { dlsym($0, "_SLPSSetFrontProcessWithOptions") }
                .map { unsafeBitCast($0, to: SLPSSetFrontFn.self) }
            slpsPostEvent = skyLight
                .flatMap { dlsym($0, "SLPSPostEventRecordTo") }
                .map { unsafeBitCast($0, to: SLPSPostEventFn.self) }
        }
    }

    private static let symbols = Symbols()

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let fn = symbols.axGetWindow else { return nil }
        var wid: CGWindowID = 0
        guard fn(element, &wid) == .success, wid != 0 else { return nil }
        return wid
    }

    /// 返回当前所有显示器各自正在显示的 Space ID 集合。
    static func currentSpaceIDs() -> Set<Int>? {
        guard let mainConn = symbols.mainConnectionID,
              let copySpaces = symbols.copyManagedDisplaySpaces,
              let displays = copySpaces(mainConn()) as? [[String: Any]]
        else { return nil }

        var ids = Set<Int>()
        for display in displays {
            if let current = display["Current Space"] as? [String: Any],
               let spaceID = current["ManagedSpaceID"] as? Int {
                ids.insert(spaceID)
            }
        }
        return ids
    }

    /// 查询窗口所属的 Space ID 列表(包含其他桌面与全屏空间)。若底层符号不可用则返回 nil。
    static func spaces(for windowID: CGWindowID) -> [Int]? {
        guard let mainConn = symbols.mainConnectionID,
              let copySpacesForWins = symbols.copySpacesForWindows
        else { return nil }
        let cid = mainConn()
        let arr = copySpacesForWins(cid, 0x7, [NSNumber(value: windowID)] as CFArray) as? [Int]
        return arr ?? []
    }

    /// 通过 Remote Token 探测恢复尚未出现在当前 Space `kAXWindows` 中的目标窗口 AXUIElement。
    /// 仅在后台为缺失的已知 Space CGWindowID 调用(探测到匹配元素的 `AXWindow` 父节点即提前退出)。
    static func discoverAXWindow(pid: pid_t, matching targetWindowID: CGWindowID) -> AXUIElement? {
        guard let axCreate = symbols.axCreateFromToken,
              let axGetWin = symbols.axGetWindow
        else { return nil }

        var token = Data(count: 20)
        token.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        token.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        token.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f636f)) { Data($0) })

        for elemID: UInt64 in 0..<250 {
            token.replaceSubrange(12..<20, with: withUnsafeBytes(of: elemID) { Data($0) })
            guard let element = axCreate(token as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(element, 0.05)

            var wid: CGWindowID = 0
            guard axGetWin(element, &wid) == .success, wid == targetWindowID else { continue }

            // 命中的可能是窗口本身,也可能是窗口内的子控件;沿 kAXParentAttribute 向上找 AXWindow
            var current: AXUIElement? = element
            for _ in 0..<6 {
                guard let node = current else { break }
                AXUIElementSetMessagingTimeout(node, 0.08)
                if WindowDiscovery.copyString(node, kAXRoleAttribute) == kAXWindowRole {
                    var nodeWID: CGWindowID = 0
                    if axGetWin(node, &nodeWID) == .success, nodeWID == targetWindowID {
                        return node
                    }
                    return node
                }
                var parentRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parentRef) == .success,
                      let parentRef, CFGetTypeID(parentRef) == AXUIElementGetTypeID()
                else { break }
                current = (parentRef as! AXUIElement)
            }
        }
        return nil
    }

    /// 通过 SkyLight WindowServer 直接聚焦指定 CGWindowID(用于跨 Space/多窗口精确聚焦)。
    @discardableResult
    static func focusWindow(pid: pid_t, windowID: CGWindowID) -> Bool {
        guard windowID != 0,
              let getPSN = symbols.getProcessForPID,
              let setFront = symbols.slpsSetFrontProcess,
              let postEvent = symbols.slpsPostEvent
        else { return false }

        var psn = [UInt32](repeating: 0, count: 2)
        guard getPSN(pid, &psn) == noErr else { return false }

        // 0x200 = kCPSUserGenerated
        let frontErr = setFront(&psn, windowID, 0x200)

        var bytes1 = [UInt8](repeating: 0, count: 0xf8)
        bytes1[0x04] = 0xf8
        bytes1[0x08] = 0x01
        bytes1[0x3a] = 0x10
        withUnsafeBytes(of: windowID) { raw in
            bytes1.replaceSubrange(0x3c..<0x40, with: raw)
        }
        bytes1.withUnsafeMutableBytes { buf in
            let ptr = buf.baseAddress!.assumingMemoryBound(to: UInt8.self)
            ptr.advanced(by: 0x20).withMemoryRebound(to: UInt32.self, capacity: 4) { p in
                p[0] = 0xffffffff
                p[1] = 0xffffffff
                p[2] = 0xffffffff
                p[3] = 0xffffffff
            }
        }

        var bytes2 = bytes1
        bytes2[0x08] = 0x02

        let err1 = postEvent(&psn, &bytes1)
        let err2 = postEvent(&psn, &bytes2)
        return frontErr == .success && err1 == .success && err2 == .success
    }
}
