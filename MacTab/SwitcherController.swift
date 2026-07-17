import AppKit
import MacTabCore

/// 协调者:把拦截器的语义事件变成 发现→排序→面板→激活 的完整会话。
///
/// 窗口枚举是逐 App 的同步 AX IPC,不能在事件 tap 回调里做(会阻塞全系统键盘事件流)。
/// 因此会话分三相:idle → starting(后台枚举中,按键挂起累积)→ active(面板可见)。
/// starting 期间收到的 next/prev/commit/cancel 在枚举完成后统一重放。
@MainActor
final class SwitcherController {
    private enum Phase { case idle, starting, active }

    private let mru: MRUTracker
    private let panel: SwitcherPanelController

    private var phase: Phase = .idle
    private var engine: SwitcherEngine?
    private var sessionWindows: [SwitcherWindow] = []
    private var sessionColumns = 1

    // starting 期间的挂起意图
    private var startReverse = false
    private var pendingSteps = 0
    private var pendingCommit = false
    private var sessionGeneration = 0

    init(mru: MRUTracker, panel: SwitcherPanelController) {
        self.mru = mru
        self.panel = panel
        panel.onItemHovered = { [weak self] index in
            guard let self, self.phase == .active else { return }
            self.engine?.select(index)
            self.panel.update(selectedIndex: self.engine?.selectedIndex ?? 0)
        }
        panel.onItemClicked = { [weak self] index in
            guard let self, self.phase == .active else { return }
            self.engine?.select(index)
            self.commit()
        }
    }

    /// HotkeyInterceptor.handler。返回值 = 会话是否活跃。必须立即返回,不做任何阻塞调用。
    func handle(_ action: HotkeyInterceptor.Action) -> Bool {
        switch action {
        case .next:
            switch phase {
            case .idle: startSession(reverse: false)
            case .starting: pendingSteps += 1
            case .active:
                engine?.next()
                panel.update(selectedIndex: engine?.selectedIndex ?? 0)
            }
            return true

        case .prev:
            switch phase {
            case .idle: startSession(reverse: true)
            case .starting: pendingSteps -= 1
            case .active:
                engine?.previous()
                panel.update(selectedIndex: engine?.selectedIndex ?? 0)
            }
            return true

        case .moveLeft, .moveRight, .moveUp, .moveDown:
            switch phase {
            case .idle:
                return false
            case .starting:
                if action == .moveLeft { pendingSteps -= 1 }
                if action == .moveRight { pendingSteps += 1 }
                // 上下移动依赖列数,枚举完成前无法解释,忽略
                return true
            case .active:
                move(action)
                panel.update(selectedIndex: engine?.selectedIndex ?? 0)
                return true
            }

        case .commit:
            switch phase {
            case .idle:
                return false
            case .starting:
                pendingCommit = true
            case .active:
                commit()
            }
            return false

        case .cancel:
            switch phase {
            case .idle:
                break
            case .starting:
                sessionGeneration += 1   // 丢弃在途的枚举结果
                phase = .idle
            case .active:
                endSession()
            }
            return false
        }
    }

    /// 方向键行列导航:左右水平环绕移动,上下跨行移动(越界忽略,select 自带保护)。
    private func move(_ action: HotkeyInterceptor.Action) {
        guard let current = engine?.selectedIndex else { return }
        switch action {
        case .moveLeft: engine?.previous()
        case .moveRight: engine?.next()
        case .moveUp: engine?.select(current - sessionColumns)
        case .moveDown: engine?.select(current + sessionColumns)
        default: break
        }
    }

    private func startSession(reverse: Bool) {
        phase = .starting
        startReverse = reverse
        pendingSteps = 0
        pendingCommit = false
        sessionGeneration += 1
        let generation = sessionGeneration

        // 保证 index 0 = 当前焦点窗口(单次 IPC,已被 AX 超时兜底)
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            mru.promoteFocusedWindow(of: frontmost)
        }

        let apps = NSWorkspace.shared.runningApplications
        Task { [weak self] in
            let started = Date()
            let discovered = await Task.detached(priority: .userInitiated) {
                WindowDiscovery.snapshot(of: apps)
            }.value
            #if DEBUG
            NSLog("MacTab: snapshot took %.1f ms (%d windows)",
                  Date().timeIntervalSince(started) * 1000, discovered.count)
            #endif
            self?.finishStart(discovered, generation: generation)
        }
    }

    private func finishStart(_ discovered: [SwitcherWindow], generation: Int) {
        guard phase == .starting, generation == sessionGeneration else { return }

        let windows = mru.sorted(discovered)
        guard var engine = SwitcherEngine(count: windows.count) else {
            phase = .idle
            return
        }
        if startReverse {
            engine.select(windows.count - 1)
        }
        // 重放枚举期间累积的按键
        var steps = pendingSteps
        while steps > 0 { engine.next(); steps -= 1 }
        while steps < 0 { engine.previous(); steps += 1 }

        self.engine = engine
        self.sessionWindows = windows
        let appearance = AppearanceSettings.current
        self.sessionColumns = appearance.columns(for: windows.count)
        self.phase = .active

        // 修饰键已在枚举期间松开(快速 Cmd+Tab):直接切换,不显示面板
        if pendingCommit {
            commit()
            return
        }

        let items = windows.enumerated().map { index, w in
            SwitcherDisplayItem(id: index, icon: w.icon, title: displayTitle(w.title, maxCharacters: appearance.maxTitleChars))
        }
        panel.show(items: items, selectedIndex: engine.selectedIndex)
    }

    private func commit() {
        guard let engine, engine.selectedIndex < sessionWindows.count else {
            endSession()
            return
        }
        let target = sessionWindows[engine.selectedIndex]
        endSession()
        WindowActivator.activate(target)
        mru.promote(target.identity)
    }

    private func endSession() {
        panel.hide()
        engine = nil
        sessionWindows = []
        phase = .idle
    }
}
