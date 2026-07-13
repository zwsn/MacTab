import SwiftUI

@main
struct MacTabApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("MacTab", systemImage: "macwindow.on.rectangle") {
            SettingsLink { Text("设置…") }
            Divider()
            Button("打印窗口列表(调试)") { AppDelegate.shared.debugDumpWindows() }
            Button("测试面板(调试)") { AppDelegate.shared.debugShowPanel() }
            Divider()
            Button("退出 MacTab") { NSApp.terminate(nil) }
        }
        Settings { SettingsView() }
    }
}
