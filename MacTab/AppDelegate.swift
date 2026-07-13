import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!

    private let permissionGate = PermissionGate()
    let panelController = SwitcherPanelController()
    private let mruTracker = MRUTracker()
    private var switcherController: SwitcherController?
    private let hotkeyInterceptor = HotkeyInterceptor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        permissionGate.ensureTrusted { [weak self] in
            self?.startCoreServices()
        }
    }

    /// 辅助功能授权就绪后启动核心服务。
    func startCoreServices() {
        NSLog("MacTab: accessibility trusted, core services starting")
        let controller = SwitcherController(mru: mruTracker, panel: panelController)
        switcherController = controller
        hotkeyInterceptor.handler = { [weak controller] action in
            controller?.handle(action) ?? false
        }
        hotkeyInterceptor.start()
    }
}
