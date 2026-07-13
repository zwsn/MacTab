import AppKit
import CoreGraphics

/// CGEventTap 拦截切换快捷键。
/// 会话协议:修饰键+Tab 触发 next(+Shift 为 prev)并吞掉按键;会话中松开修饰键 → commit;Esc → cancel。
@MainActor
final class HotkeyInterceptor {
    enum Action { case next, prev, moveLeft, moveRight, moveUp, moveDown, commit, cancel }

    /// 返回值表示会话是否活跃(next/prev 无窗口可切时返回 false)。
    var handler: ((Action) -> Bool)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var sessionActive = false

    private static let keyCodeTab: Int64 = 48
    private static let keyCodeEscape: Int64 = 53
    private static let keyCodeLeft: Int64 = 123
    private static let keyCodeRight: Int64 = 124
    private static let keyCodeDown: Int64 = 125
    private static let keyCodeUp: Int64 = 126

    private static let arrowActions: [Int64: Action] = [
        keyCodeLeft: .moveLeft, keyCodeRight: .moveRight,
        keyCodeUp: .moveUp, keyCodeDown: .moveDown,
    ]

    func start() {
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: interceptorTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            NSLog("MacTab: failed to create event tap (accessibility permission missing?)")
            return
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        NSLog("MacTab: event tap started")
    }

    /// 返回 nil 表示吞掉事件;返回事件本体表示放行。
    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // tap 被系统禁用(超时/安全输入)时自动重启
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        let preset = HotkeyPreset.current
        let flags = event.flags
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        switch type {
        case .keyDown where keyCode == Self.keyCodeTab && flags.contains(preset.modifier):
            let action: Action = flags.contains(.maskShift) ? .prev : .next
            sessionActive = handler?(action) ?? false
            if sessionActive { return nil }
            // 无窗口可切:cmdTab 预设下放行给系统切换器,避免快捷键完全失效
            return Unmanaged.passUnretained(event)

        case .keyUp where keyCode == Self.keyCodeTab && sessionActive:
            return nil

        case .keyDown where sessionActive && Self.arrowActions[keyCode] != nil:
            sessionActive = handler?(Self.arrowActions[keyCode]!) ?? false
            return nil

        case .keyUp where sessionActive && Self.arrowActions[keyCode] != nil:
            return nil

        case .keyDown where keyCode == Self.keyCodeEscape && sessionActive:
            sessionActive = false
            _ = handler?(.cancel)
            return nil

        case .flagsChanged where sessionActive && !flags.contains(preset.modifier):
            sessionActive = false
            _ = handler?(.commit)
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }
}

/// C 回调:tap 挂在主 RunLoop 上,事件到达时必然在主线程。
private nonisolated func interceptorTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let interceptor = Unmanaged<HotkeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()
    return MainActor.assumeIsolated {
        interceptor.handle(type: type, event: event)
    }
}
