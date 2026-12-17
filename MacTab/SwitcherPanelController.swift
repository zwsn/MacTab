import AppKit

/// 承载 SwitcherPanelView 的无边框非激活面板:不抢焦点、悬浮于所有窗口和 Space 之上。
/// 全 AppKit 同步渲染与尺寸定位,0ms 弹出无闪烁。
@MainActor
final class SwitcherPanelController {
    var onItemClicked: ((Int) -> Void)?
    var onItemHovered: ((Int) -> Void)?
    var onOutsideClicked: (() -> Void)?

    private var panel: NSPanel?
    private var panelView: SwitcherPanelView?
    nonisolated(unsafe) private var outsideClickMonitor: Any?

    private var openingMouseLocation: NSPoint = .zero
    private var mouseMovedSinceOpen = false

    deinit {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// 启动时静默预热面板与图层资源。
    func prewarm() {
        _ = ensurePanel()
    }

    func show(
        items: [SwitcherDisplayItem],
        selectedIndex: Int,
        appearance: AppearanceSettings,
        columns: Int,
        screen: NSScreen?
    ) {
        let (panel, view) = ensurePanel()
        let visibleFrame = (screen ?? AppearanceSettings.targetScreen)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = appearance.panelSize(for: items.count, in: visibleFrame)
        let origin = CGPoint(
            x: visibleFrame.midX - size.width / 2,
            y: appearance.panelOriginY(panelHeight: size.height, in: visibleFrame)
        )

        openingMouseLocation = NSEvent.mouseLocation
        mouseMovedSinceOpen = false

        view.configure(
            items: items,
            selectedIndex: selectedIndex,
            appearance: appearance,
            columns: columns,
            size: size
        )

        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        installOutsideClickMonitor()
        panel.orderFrontRegardless()
    }

    func update(selectedIndex: Int) {
        panelView?.select(index: selectedIndex)
    }

    func hide() {
        removeOutsideClickMonitor()
        panel?.orderOut(nil)
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) {
                self.onOutsideClicked?()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    private func ensurePanel() -> (NSPanel, SwitcherPanelView) {
        if let panel, let panelView {
            return (panel, panelView)
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 140),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true

        let view = SwitcherPanelView(frame: panel.contentRect(forFrameRect: panel.frame))
        view.onItemClicked = { [weak self] index in
            self?.onItemClicked?(index)
        }
        view.onItemHovered = { [weak self] index in
            guard let self else { return }
            if !self.mouseMovedSinceOpen {
                let current = NSEvent.mouseLocation
                let dist = hypot(current.x - self.openingMouseLocation.x, current.y - self.openingMouseLocation.y)
                guard dist >= 3 else { return }
                self.mouseMovedSinceOpen = true
            }
            self.onItemHovered?(index)
        }

        panel.contentView = view
        self.panel = panel
        self.panelView = view
        return (panel, view)
    }
}
