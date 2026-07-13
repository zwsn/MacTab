import AppKit
import MacTabCore

/// 协调者:把拦截器的语义事件变成 发现→排序→面板→激活 的完整会话。
@MainActor
final class SwitcherController {
    private let mru: MRUTracker
    private let panel: SwitcherPanelController

    private var engine: SwitcherEngine?
    private var sessionWindows: [SwitcherWindow] = []
    private var sessionColumns = 1

    init(mru: MRUTracker, panel: SwitcherPanelController) {
        self.mru = mru
        self.panel = panel
        panel.onItemHovered = { [weak self] index in
            guard let self, self.engine != nil else { return }
            self.engine?.select(index)
            self.panel.update(selectedIndex: self.engine?.selectedIndex ?? 0)
        }
        panel.onItemClicked = { [weak self] index in
            guard let self, self.engine != nil else { return }
            self.engine?.select(index)
            self.commit()
        }
    }

    /// HotkeyInterceptor.handler。返回值 = 会话是否活跃。
    func handle(_ action: HotkeyInterceptor.Action) -> Bool {
        switch action {
        case .next:
            if engine == nil { return begin(reverse: false) }
            engine?.next()
            panel.update(selectedIndex: engine?.selectedIndex ?? 0)
            return true
        case .prev:
            if engine == nil { return begin(reverse: true) }
            engine?.previous()
            panel.update(selectedIndex: engine?.selectedIndex ?? 0)
            return true
        case .moveLeft, .moveRight, .moveUp, .moveDown:
            guard engine != nil else { return false }
            move(action)
            panel.update(selectedIndex: engine?.selectedIndex ?? 0)
            return true
        case .commit:
            guard engine != nil else { return false }
            commit()
            return false
        case .cancel:
            endSession()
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

    private func begin(reverse: Bool) -> Bool {
        // 保证 index 0 = 当前焦点窗口
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            mru.promoteFocusedWindow(of: frontmost)
        }
        let windows = mru.sorted(WindowDiscovery.snapshot())
        guard var engine = SwitcherEngine(count: windows.count) else { return false }
        if reverse {
            engine.select(windows.count - 1)
        }
        self.engine = engine
        self.sessionWindows = windows
        let appearance = AppearanceSettings.current
        self.sessionColumns = appearance.columns(for: windows.count)

        let items = windows.enumerated().map { index, w in
            SwitcherDisplayItem(id: index, icon: w.icon, title: displayTitle(w.title, maxCharacters: appearance.maxTitleChars))
        }
        panel.show(items: items, selectedIndex: engine.selectedIndex)
        return true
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
    }
}
