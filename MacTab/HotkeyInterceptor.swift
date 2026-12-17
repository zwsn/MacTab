import AppKit
import CoreGraphics
import os

/// 专用高优先级后台线程运行 CGEventTap:
/// - 回调不经过主线程/MainActor,即使主线程在渲染窗口或打开设置页也不会拖慢系统按键流或触发 tapDisabledByTimeout;
/// - 通过 OSAllocatedUnfairLock 在微秒级决定吞掉或放行按键,并通过主队列异步派发语义事件给 SwitcherController。
nonisolated final class HotkeyInterceptor: @unchecked Sendable {
    enum Action: Sendable { case next, prev, moveLeft, moveRight, moveUp, moveDown, commit, cancel }

    var handler: (@MainActor @Sendable (Action) -> Void)?

    private struct TapState {
        var sessionActive = false
        var activePreset: HotkeyPreset?
        var cachedPreset: HotkeyPreset = HotkeyPreset.current
        var hasSwitchableWindows = true
        var swallowedKeyUps: Set<Int64> = []
        var tap: CFMachPort?
        var runLoop: CFRunLoop?
        var runLoopSource: CFRunLoopSource?
    }

    private let state = OSAllocatedUnfairLock(initialState: TapState())
    private var defaultsObserver: NSObjectProtocol?

    private static let keyCodeReturn: Int64 = 36
    private static let keyCodeTab: Int64 = 48
    private static let keyCodeEscape: Int64 = 53
    private static let keyCodeKeypadEnter: Int64 = 76
    private static let keyCodeLeft: Int64 = 123
    private static let keyCodeRight: Int64 = 124
    private static let keyCodeDown: Int64 = 125
    private static let keyCodeUp: Int64 = 126

    private static let primaryModifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl]

    private static let arrowActions: [Int64: Action] = [
        keyCodeLeft: .moveLeft, keyCodeRight: .moveRight,
        keyCodeUp: .moveUp, keyCodeDown: .moveDown,
    ]

    init() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: nil
        ) { [weak self] _ in
            let preset = HotkeyPreset.current
            self?.state.withLock { $0.cachedPreset = preset }
        }
    }

    deinit {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
        stop()
    }

    var isRunning: Bool {
        state.withLock {
            guard let tap = $0.tap else { return false }
            return CGEvent.tapIsEnabled(tap: tap)
        }
    }

    var isSessionActive: Bool {
        state.withLock { $0.sessionActive }
    }

    func setHasSwitchableWindows(_ hasWindows: Bool) {
        state.withLock { $0.hasSwitchableWindows = hasWindows }
    }

    /// 当会话由外部路径(点击面板条目、点按面板外、无窗口退出)结束时同步状态,防止残留按键拦截。
    func resetSession() {
        state.withLock {
            $0.sessionActive = false
            $0.activePreset = nil
        }
    }

    func start() {
        stop()
        let preset = HotkeyPreset.current
        state.withLock { $0.cachedPreset = preset }

        let ready = DispatchSemaphore(value: 0)

        let thread = Thread { [weak self] in
            guard let self else {
                ready.signal()
                return
            }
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
                ready.signal()
                return
            }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.state.withLock {
                $0.tap = tap
                $0.runLoopSource = source
                $0.runLoop = rl
            }
            NSLog("MacTab: event tap started on dedicated thread")
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "com.h3r4.MacTab.hotkeyTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func stop() {
        let cleanup: (CFMachPort?, CFRunLoopSource?, CFRunLoop?) = state.withLock {
            $0.sessionActive = false
            $0.activePreset = nil
            $0.swallowedKeyUps.removeAll()
            let t = $0.tap
            let s = $0.runLoopSource
            let rl = $0.runLoop
            $0.tap = nil
            $0.runLoopSource = nil
            $0.runLoop = nil
            return (t, s, rl)
        }
        if let tap = cleanup.0 {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl = cleanup.2 {
            let source = cleanup.1
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
                if let source {
                    CFRunLoopRemoveSource(rl, source, .commonModes)
                }
                CFRunLoopStop(rl)
            }
            CFRunLoopWakeUp(rl)
        }
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let commitIfReleased: Bool = state.withLock { s in
                if let tap = s.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                if s.sessionActive, let preset = s.activePreset {
                    let liveFlags = CGEventSource.flagsState(.combinedSessionState)
                    if !liveFlags.contains(preset.modifier) {
                        s.sessionActive = false
                        s.activePreset = nil
                        return true
                    }
                }
                return false
            }
            if commitIfReleased { dispatchAction(.commit) }
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

        enum Decision {
            case passThrough
            case swallow(Action?)
            case passWithAction(Action)
        }

        let decision: Decision = state.withLock { s in
            if type == .keyUp, s.swallowedKeyUps.remove(keyCode) != nil {
                return .swallow(nil)
            }

            switch type {
            case .keyDown where keyCode == Self.keyCodeTab:
                let preset = s.sessionActive ? (s.activePreset ?? s.cachedPreset) : s.cachedPreset
                let matchesModifier: Bool = if s.sessionActive {
                    flags.contains(preset.modifier)
                } else {
                    flags.intersection(Self.primaryModifiers) == preset.modifier
                }
                guard matchesModifier else { return .passThrough }
                guard s.sessionActive || s.hasSwitchableWindows else { return .passThrough }

                s.sessionActive = true
                s.activePreset = preset
                s.swallowedKeyUps.insert(Self.keyCodeTab)
                let action: Action = flags.contains(.maskShift) ? .prev : .next
                return .swallow(action)

            case .keyUp where keyCode == Self.keyCodeTab && s.sessionActive:
                return .swallow(nil)

            case .keyDown where s.sessionActive && Self.arrowActions[keyCode] != nil:
                s.swallowedKeyUps.insert(keyCode)
                return .swallow(Self.arrowActions[keyCode]!)

            case .keyUp where s.sessionActive && Self.arrowActions[keyCode] != nil:
                return .swallow(nil)

            case .keyDown where s.sessionActive && (keyCode == Self.keyCodeReturn || keyCode == Self.keyCodeKeypadEnter):
                s.sessionActive = false
                s.activePreset = nil
                s.swallowedKeyUps.insert(keyCode)
                return .swallow(.commit)

            case .keyDown where keyCode == Self.keyCodeEscape && s.sessionActive:
                s.sessionActive = false
                s.activePreset = nil
                s.swallowedKeyUps.insert(Self.keyCodeEscape)
                return .swallow(.cancel)

            case .flagsChanged where s.sessionActive:
                let preset = s.activePreset ?? s.cachedPreset
                if !flags.contains(preset.modifier) {
                    s.sessionActive = false
                    s.activePreset = nil
                    return .passWithAction(.commit)
                }
                return .passThrough

            default:
                return .passThrough
            }
        }

        switch decision {
        case .passThrough:
            return Unmanaged.passUnretained(event)
        case .swallow(let action):
            if let action { dispatchAction(action) }
            return nil
        case .passWithAction(let action):
            dispatchAction(action)
            return Unmanaged.passUnretained(event)
        }
    }

    private func dispatchAction(_ action: Action) {
        guard let handler else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                handler(action)
            }
        }
    }
}

private nonisolated func interceptorTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let interceptor = Unmanaged<HotkeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()
    return interceptor.handle(type: type, event: event)
}
