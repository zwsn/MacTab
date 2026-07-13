import SwiftUI

@main
struct MacTabApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("MacTab", systemImage: "macwindow.on.rectangle") {
            MenuContent()
        }
        Settings { SettingsView() }
    }
}

private struct MenuContent: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("设置…") {
            // LSUIElement 应用不会随窗口打开自动激活:先激活自己再开窗,并延迟重试置前
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
            for delay in [0.05, 0.2, 0.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    NSApp.activate(ignoringOtherApps: true)
                    let settingsWindow = NSApp.windows.first {
                        $0.identifier?.rawValue.contains("Settings") == true
                            || $0.title.contains("Settings") || $0.title.contains("设置")
                    }
                    settingsWindow?.makeKeyAndOrderFront(nil)
                    settingsWindow?.orderFrontRegardless()
                }
            }
        }
        Divider()
        Button("打印窗口列表(调试)") { AppDelegate.shared.debugDumpWindows() }
        Button("测试面板(调试)") { AppDelegate.shared.debugShowPanel() }
        Divider()
        Button("退出 MacTab") { NSApp.terminate(nil) }
    }
}
