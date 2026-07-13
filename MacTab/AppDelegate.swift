import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!

    private let permissionGate = PermissionGate()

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
    /// 菜单调试项:Task 7 实现。
    func debugShowPanel() {}
}
