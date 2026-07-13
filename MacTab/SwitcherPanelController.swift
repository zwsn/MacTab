import AppKit
import SwiftUI

/// 承载 SwitcherView 的无边框非激活面板:不抢焦点、悬浮于所有窗口和 Space 之上。
@MainActor
final class SwitcherPanelController {
    var onItemClicked: ((Int) -> Void)? {
        didSet { model.onItemClicked = onItemClicked }
    }
    var onItemHovered: ((Int) -> Void)? {
        didSet { model.onItemHovered = onItemHovered }
    }

    private let model = SwitcherViewModel()
    private var panel: NSPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(items: [SwitcherDisplayItem], selectedIndex: Int) {
        model.items = items
        model.selectedIndex = selectedIndex
        model.appearance = AppearanceSettings.current

        let panel = self.panel ?? makePanel()
        self.panel = panel

        let hosting = NSHostingController(rootView: SwitcherView(model: model))
        panel.contentViewController = hosting
        var size = hosting.view.fittingSize
        if let screen = NSScreen.main {
            size.width = min(size.width, model.appearance.maxPanelWidth)
            size.height = min(size.height, screen.visibleFrame.height * 0.8)
        }
        panel.setContentSize(size)

        if let screen = NSScreen.main {
            panel.setFrameOrigin(CGPoint(
                x: screen.visibleFrame.midX - size.width / 2,
                y: screen.visibleFrame.midY - size.height / 2
            ))
        }
        panel.orderFrontRegardless()
    }

    func update(selectedIndex: Int) {
        model.selectedIndex = selectedIndex
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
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
        return panel
    }
}
