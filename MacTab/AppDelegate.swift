import AppKit
import MacTabCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!

    private let permissionGate = PermissionGate()
    let panelController = SwitcherPanelController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        permissionGate.ensureTrusted { [weak self] in
            self?.startCoreServices()
        }
    }

    /// 辅助功能授权就绪后启动核心服务。Task 9 在此接线事件拦截与切换控制。
    func startCoreServices() {
        NSLog("MacTab: accessibility trusted, core services starting")
    }

    /// 菜单调试项。
    func debugDumpWindows() {
        for w in WindowDiscovery.snapshot() {
            let kind: String
            switch w.target {
            case .axWindow: kind = w.isMinimized ? "min" : "ax"
            case .appOnly: kind = "app-only"
            }
            NSLog("MacTab window: [%@] %@ — %@", kind, w.app.localizedName ?? "?", w.title)
        }
    }
    /// 菜单调试项:显示面板 3 秒预览。
    func debugShowPanel() {
        let windows = WindowDiscovery.snapshot()
        let items = windows.enumerated().map { index, w in
            SwitcherDisplayItem(id: index, icon: w.icon, title: displayTitle(w.title))
        }
        guard !items.isEmpty else { return }
        panelController.show(items: items, selectedIndex: items.count > 1 ? 1 : 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.panelController.hide()
        }
    }
}
