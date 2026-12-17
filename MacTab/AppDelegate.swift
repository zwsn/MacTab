import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!

    private let permissionGate = PermissionGate()
    let panelController = SwitcherPanelController()
    private let windowRegistry = WindowRegistry()
    private let mruTracker = MRUTracker()
    private var switcherController: SwitcherController?
    private let hotkeyInterceptor = HotkeyInterceptor()
    private var hasStartedCoreServices = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        permissionGate.ensureTrusted { [weak self] in
            self?.startCoreServices()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyInterceptor.stop()
        windowRegistry.stop()
    }

    /// 辅助功能授权就绪后启动核心服务。
    func startCoreServices() {
        guard !hasStartedCoreServices else {
            ensureHotkeyTapActive()
            return
        }
        hasStartedCoreServices = true
        NSLog("MacTab: accessibility trusted, core services starting")

        let controller = SwitcherController(registry: windowRegistry, mru: mruTracker, panel: panelController)
        controller.onSessionEnded = { [weak self] in
            self?.hotkeyInterceptor.resetSession()
        }
        controller.shouldPresentPanel = { [weak self] in
            self?.hotkeyInterceptor.isSessionActive ?? true
        }
        switcherController = controller

        windowRegistry.onHasWindowsChanged = { [weak self] hasWindows in
            self?.hotkeyInterceptor.setHasSwitchableWindows(hasWindows)
        }
        hotkeyInterceptor.handler = { [weak controller] action in
            controller?.handle(action)
        }

        panelController.prewarm()
        windowRegistry.start()
        hotkeyInterceptor.start()
    }

    /// 当设置页检测到辅助功能权限被重新授予时,若事件拦截未处于启用状态则自动重连。
    func ensureHotkeyTapActive() {
        guard AXIsProcessTrusted() else { return }
        if !hasStartedCoreServices {
            startCoreServices()
        } else if !hotkeyInterceptor.isRunning {
            hotkeyInterceptor.start()
        }
    }
}
