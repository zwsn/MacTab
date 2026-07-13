import AppKit
import ApplicationServices
import SwiftUI

/// 辅助功能权限门:未授权时弹引导窗口并轮询,授权后回调。
@MainActor
final class PermissionGate {
    private var timer: Timer?
    private var window: NSWindow?

    func ensureTrusted(onTrusted: @escaping () -> Void) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            onTrusted()
            return
        }
        showOnboardingWindow()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AXIsProcessTrusted() else { return }
                self.timer?.invalidate()
                self.timer = nil
                self.window?.close()
                self.window = nil
                onTrusted()
            }
        }
    }

    private func showOnboardingWindow() {
        let view = VStack(spacing: 16) {
            Image(systemName: "hand.raised.square")
                .font(.system(size: 40))
            Text("MacTab 需要「辅助功能」权限")
                .font(.headline)
            Text("用于拦截切换快捷键、枚举并激活其他 App 的窗口。\n授权后本窗口会自动关闭。")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("打开系统设置") {
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                NSWorkspace.shared.open(url)
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(width: 380)

        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "MacTab 权限引导"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = window
    }
}
