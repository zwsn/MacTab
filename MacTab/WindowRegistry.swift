import AppKit
import ApplicationServices
import Foundation

/// 事件驱动的持久窗口注册表:
/// - 专用后台线程运行 AXObserver RunLoop,实时监听各 App 的窗口创建/销毁/最小化/反最小化/标题与焦点变化;
/// - 配合 NSWorkspace 通知(激活/启动/退出/隐藏/Space 切换)与 SkyLight 跨 Space 兜底,
///   保证内存中随时维持一份最新窗口快照:呼出切换器时 0ms 直接读取,不再每次临时阻塞扫描。
nonisolated final class WindowRegistry: @unchecked Sendable {
    var onHasWindowsChanged: ((Bool) -> Void)?

    private let lock = NSLock()
    private var windowsByPID: [pid_t: [SwitcherWindow]] = [:]
    private var orderedWindows: [SwitcherWindow] = []
    private var hasInitialized = false

    private var observersByPID: [pid_t: AXObserver] = [:]
    private var pendingRefreshPIDs: Set<pid_t> = []

    private var observerRunLoop: CFRunLoop?
    private let runLoopReady = DispatchSemaphore(value: 0)
    private let workQueue = DispatchQueue(
        label: "com.h3r4.MacTab.windowRegistry.work",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private var periodicTimer: DispatchSourceTimer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var started = false

    private static let observedNotifications: [String] = [
        kAXWindowCreatedNotification,
        kAXUIElementDestroyedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
        kAXTitleChangedNotification,
        kAXMainWindowChangedNotification,
        kAXFocusedWindowChangedNotification,
        kAXApplicationHiddenNotification,
        kAXApplicationShownNotification,
    ]

    func start() {
        lock.lock()
        guard !started else {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.runObserverLoop()
        }
        thread.name = "com.h3r4.MacTab.axObserver"
        thread.qualityOfService = .userInitiated
        thread.start()
        runLoopReady.wait()

        installWorkspaceObservers()
        startPeriodicReconcile()
        scheduleFullReconcile(probeMissing: true)
    }

    func stop() {
        lock.lock()
        guard started else {
            lock.unlock()
            return
        }
        started = false
        let timer = periodicTimer
        periodicTimer = nil
        let wsObservers = workspaceObservers
        workspaceObservers.removeAll()
        let runLoop = observerRunLoop
        lock.unlock()

        timer?.cancel()
        for obs in wsObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let runLoop {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                self?.removeAllAXObservers()
                CFRunLoopStop(runLoop)
            }
            CFRunLoopWakeUp(runLoop)
        }
    }

    /// 0ms 即时读取内存中的最新窗口快照。若刚启动尚在首轮初始化,则同步做一次快速兜底发现。
    func currentSnapshot() -> [SwitcherWindow] {
        lock.lock()
        let initialized = hasInitialized
        let current = orderedWindows
        lock.unlock()

        if initialized {
            return current
        }
        let apps = NSWorkspace.shared.runningApplications
        let res = WindowDiscovery.snapshot(of: apps, deadline: 0.12)
        applyFullSnapshot(byPID: res.byPID, ordered: res.ordered)
        return res.ordered
    }

    /// 激活/切换动作结束后异步刷新指定 App(及其可能变化的窗口状态)。
    func schedulePostCommitRefresh(for pid: pid_t) {
        for delay in [0.08, 0.35] {
            workQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.refreshPID(pid, probeMissing: true)
            }
        }
    }

    func scheduleFullReconcile(probeMissing: Bool = false) {
        workQueue.async { [weak self] in
            self?.refreshAll(probeMissingSpaceWindows: probeMissing)
        }
    }

    // MARK: - Observer Loop

    private func runObserverLoop() {
        let rl = CFRunLoopGetCurrent()
        lock.lock()
        observerRunLoop = rl
        lock.unlock()

        // 保持 RunLoop 存活直到显式 stop()
        var context = CFRunLoopSourceContext()
        let dummySource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context)
        CFRunLoopAddSource(rl, dummySource, .commonModes)
        runLoopReady.signal()
        CFRunLoopRun()
    }

    private func installWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated

        workspaceObservers.append(nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: queue
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.attachObserverIfEligible(for: app)
            self?.workQueue.asyncAfter(deadline: .now() + 0.25) {
                self?.refreshPID(app.processIdentifier, probeMissing: false)
            }
        })

        workspaceObservers.append(nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: queue
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.handleTerminate(pid: app.processIdentifier)
        })

        for name in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ] {
            workspaceObservers.append(nc.addObserver(forName: name, object: nil, queue: queue) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.attachObserverIfEligible(for: app)
                self?.scheduleDebouncedRefresh(for: app.processIdentifier)
            })
        }

        workspaceObservers.append(nc.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: queue
        ) { [weak self] _ in
            self?.workQueue.asyncAfter(deadline: .now() + 0.08) {
                self?.refreshAll(probeMissingSpaceWindows: true)
            }
        })
    }

    private func startPeriodicReconcile() {
        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        timer.schedule(deadline: .now() + 3.0, repeating: 3.0)
        timer.setEventHandler { [weak self] in
            self?.refreshAll(probeMissingSpaceWindows: false)
        }
        timer.resume()
        lock.lock()
        periodicTimer = timer
        lock.unlock()
    }

    private func refreshAll(probeMissingSpaceWindows: Bool) {
        let apps = NSWorkspace.shared.runningApplications
        let selfPID = ProcessInfo.processInfo.processIdentifier
        for app in apps where (app.activationPolicy == .regular || app.processIdentifier == selfPID) && !app.isTerminated {
            attachObserverIfEligible(for: app)
        }

        lock.lock()
        let existing = windowsByPID
        lock.unlock()

        let result = WindowDiscovery.snapshot(
            of: apps,
            existingByPID: existing,
            probeMissingSpaceWindows: probeMissingSpaceWindows,
            deadline: 0.30
        )
        applyFullSnapshot(byPID: result.byPID, ordered: result.ordered)
    }

    private func applyFullSnapshot(byPID: [pid_t: [SwitcherWindow]], ordered: [SwitcherWindow]) {
        lock.lock()
        windowsByPID = byPID
        orderedWindows = ordered
        hasInitialized = true
        let hasWindows = !ordered.isEmpty
        lock.unlock()
        onHasWindowsChanged?(hasWindows)
    }

    private func refreshPID(_ pid: pid_t, probeMissing: Bool) {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            handleTerminate(pid: pid)
            return
        }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard app.activationPolicy == .regular || pid == selfPID else { return }

        lock.lock()
        let existing = windowsByPID[pid] ?? []
        lock.unlock()

        let updated = WindowDiscovery.discoverSingleApp(app, existing: existing, probeMissing: probeMissing)

        lock.lock()
        if updated.isEmpty {
            windowsByPID.removeValue(forKey: pid)
        } else {
            windowsByPID[pid] = updated
        }
        rebuildOrderedWindowsLocked()
        let hasWindows = !orderedWindows.isEmpty
        lock.unlock()
        onHasWindowsChanged?(hasWindows)
    }

    private func handleTerminate(pid: pid_t) {
        detachObserver(for: pid)
        lock.lock()
        windowsByPID.removeValue(forKey: pid)
        rebuildOrderedWindowsLocked()
        let hasWindows = !orderedWindows.isEmpty
        lock.unlock()
        onHasWindowsChanged?(hasWindows)
    }

    private func rebuildOrderedWindowsLocked() {
        var result: [SwitcherWindow] = []
        for app in NSWorkspace.shared.runningApplications {
            if let wins = windowsByPID[app.processIdentifier] {
                result.append(contentsOf: wins)
            }
        }
        orderedWindows = result
    }

    // MARK: - AXObserver Registration

    private func attachObserverIfEligible(for app: NSRunningApplication) {
        let pid = app.processIdentifier
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard (app.activationPolicy == .regular || pid == selfPID), !app.isTerminated else { return }

        lock.lock()
        let alreadyAttached = observersByPID[pid] != nil
        let rl = observerRunLoop
        lock.unlock()
        guard !alreadyAttached, let rl else { return }

        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            self?.registerObserverOnRunLoop(pid: pid, runLoop: rl)
        }
        CFRunLoopWakeUp(rl)
    }

    private func registerObserverOnRunLoop(pid: pid_t, runLoop: CFRunLoop) {
        lock.lock()
        if observersByPID[pid] != nil {
            lock.unlock()
            return
        }
        lock.unlock()

        var observer: AXObserver?
        guard AXObserverCreate(pid, registryObserverCallback, &observer) == .success,
              let observer
        else { return }

        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, WindowDiscovery.axMessagingTimeout)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for notification in Self.observedNotifications {
            _ = AXObserverAddNotification(observer, axApp, notification as CFString, refcon)
        }
        CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(observer), .commonModes)

        lock.lock()
        observersByPID[pid] = observer
        lock.unlock()
    }

    private func detachObserver(for pid: pid_t) {
        lock.lock()
        let observer = observersByPID.removeValue(forKey: pid)
        let rl = observerRunLoop
        lock.unlock()
        guard let observer, let rl else { return }

        CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) {
            CFRunLoopRemoveSource(rl, AXObserverGetRunLoopSource(observer), .commonModes)
        }
        CFRunLoopWakeUp(rl)
    }

    private func removeAllAXObservers() {
        lock.lock()
        let all = Array(observersByPID.values)
        observersByPID.removeAll()
        let rl = observerRunLoop
        lock.unlock()
        guard let rl else { return }
        for obs in all {
            CFRunLoopRemoveSource(rl, AXObserverGetRunLoopSource(obs), .commonModes)
        }
    }

    fileprivate func handleAXEvent(for pid: pid_t) {
        scheduleDebouncedRefresh(for: pid)
    }

    private func scheduleDebouncedRefresh(for pid: pid_t) {
        lock.lock()
        let inserted = pendingRefreshPIDs.insert(pid).inserted
        lock.unlock()
        guard inserted else { return }

        workQueue.asyncAfter(deadline: .now() + 0.025) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingRefreshPIDs.remove(pid)
            self.lock.unlock()
            self.refreshPID(pid, probeMissing: false)
        }
    }
}

private nonisolated func registryObserverCallback(
    observer: AXObserver,
    element: AXUIElement,
    notification: CFString,
    refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    var pid: pid_t = 0
    AXUIElementGetPid(element, &pid)
    guard pid > 0 else { return }
    let registry = Unmanaged<WindowRegistry>.fromOpaque(refcon).takeUnretainedValue()
    registry.handleAXEvent(for: pid)
}
