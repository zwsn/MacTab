import AppKit
import MacTabCore

/// 协调者:把拦截器的语义事件变成 即时快照→排序→AppKit面板→激活 的零延迟会话。
@MainActor
final class SwitcherController {
    var onSessionEnded: (() -> Void)?
    var shouldPresentPanel: (() -> Bool)?

    private let registry: WindowRegistry
    private let mru: MRUTracker
    private let panel: SwitcherPanelController

    private var isActive = false
    private var engine: SwitcherEngine?
    private var sessionWindows: [SwitcherWindow] = []
    private var sessionColumns = 1
    private var iconCache: [pid_t: NSImage] = [:]

    init(registry: WindowRegistry, mru: MRUTracker, panel: SwitcherPanelController) {
        self.registry = registry
        self.mru = mru
        self.panel = panel

        panel.onItemHovered = { [weak self] index in
            guard let self, self.isActive else { return }
            self.engine?.select(index)
            self.panel.update(selectedIndex: self.engine?.selectedIndex ?? 0)
        }
        panel.onItemClicked = { [weak self] index in
            guard let self, self.isActive else { return }
            self.engine?.select(index)
            self.commit()
        }
        panel.onOutsideClicked = { [weak self] in
            guard let self, self.isActive else { return }
            self.endSession()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.iconCache.removeValue(forKey: app.processIdentifier)
            }
        }
    }

    func handle(_ action: HotkeyInterceptor.Action) {
        switch action {
        case .next:
            if isActive {
                engine?.next()
                panel.update(selectedIndex: engine?.selectedIndex ?? 0)
            } else {
                startSession(reverse: false)
            }

        case .prev:
            if isActive {
                engine?.previous()
                panel.update(selectedIndex: engine?.selectedIndex ?? 0)
            } else {
                startSession(reverse: true)
            }

        case .moveLeft, .moveRight, .moveUp, .moveDown:
            guard isActive else { return }
            move(action)
            panel.update(selectedIndex: engine?.selectedIndex ?? 0)

        case .commit:
            guard isActive else { return }
            commit()

        case .cancel:
            if isActive {
                endSession()
            }
        }
    }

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
        mru.promoteFrontmost()

        let discovered = registry.currentSnapshot()
        mru.syncMainWindows(from: discovered)
        let windows = mru.sorted(discovered)
        guard var engine = SwitcherEngine(count: windows.count) else {
            endSession()
            return
        }
        if reverse {
            engine.select(windows.count - 1)
        }

        let appearance = AppearanceSettings.current
        let screen = AppearanceSettings.targetScreen
        let screenWidth = screen?.visibleFrame.width ?? 1440
        let columns = appearance.columns(for: windows.count, screenWidth: screenWidth)

        self.engine = engine
        self.sessionWindows = windows
        self.sessionColumns = columns
        self.isActive = true

        guard shouldPresentPanel?() ?? true else { return }

        let items = windows.enumerated().map { index, window in
            SwitcherDisplayItem(
                id: index,
                icon: cachedIcon(for: window),
                shortTitle: displayTitle(window.title, maxCharacters: appearance.maxTitleChars),
                fullTitle: window.title,
                appName: window.app.localizedName ?? "未知应用",
                isMinimized: window.isMinimized,
                isHidden: window.isHidden,
                isOnCurrentSpace: window.isOnCurrentSpace
            )
        }

        panel.show(
            items: items,
            selectedIndex: engine.selectedIndex,
            appearance: appearance,
            columns: columns,
            screen: screen
        )
    }

    private func cachedIcon(for window: SwitcherWindow) -> NSImage {
        let pid = window.app.processIdentifier
        if let cached = iconCache[pid] {
            return cached
        }
        let icon = window.icon
        iconCache[pid] = icon
        return icon
    }

    private func commit() {
        guard let engine, engine.selectedIndex < sessionWindows.count else {
            endSession()
            return
        }
        let target = sessionWindows[engine.selectedIndex]
        endSession()
        WindowActivator.activate(target)
        mru.promote(target)
        registry.schedulePostCommitRefresh(for: target.app.processIdentifier)
    }

    private func endSession() {
        panel.hide()
        engine = nil
        sessionWindows = []
        isActive = false
        onSessionEnded?()
    }
}
