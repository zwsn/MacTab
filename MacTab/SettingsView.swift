import AppKit
import ApplicationServices
import Combine
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    private enum Pane: String, CaseIterable, Identifiable {
        case general = "通用"
        case appearance = "外观"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .appearance: return "paintbrush"
            }
        }
    }

    @State private var pane: Pane? = .general

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { pane in
                Label(pane.rawValue, systemImage: pane.icon).tag(pane)
            }
            .navigationSplitViewColumnWidth(150)
        } detail: {
            switch pane ?? .general {
            case .general: GeneralSettingsPane()
            case .appearance: AppearanceSettingsPane()
            }
        }
        .frame(width: 580, height: 420)
    }
}

private struct GeneralSettingsPane: View {
    @AppStorage(HotkeyPreset.defaultsKey) private var hotkeyPresetRaw = HotkeyPreset.cmdTab.rawValue
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var accessibilityTrusted = AXIsProcessTrusted()

    private let trustPollTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("快捷键") {
                Picker("切换窗口", selection: $hotkeyPresetRaw) {
                    ForEach(HotkeyPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)
                Text("按住修饰键按 Tab 循环选择(方向键可移动),加 Shift 反向;松开修饰键切换;Esc 取消。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("启动") {
                Toggle("登录时启动", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enable in
                        do {
                            if enable {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                        } catch {
                            NSLog("MacTab: launch-at-login toggle failed: %@", error.localizedDescription)
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
            Section("权限") {
                HStack {
                    Image(systemName: accessibilityTrusted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(accessibilityTrusted ? .green : .red)
                    Text(accessibilityTrusted ? "辅助功能:已授权" : "辅助功能:未授权(功能不可用)")
                    Spacer()
                    if !accessibilityTrusted {
                        Button("打开系统设置") {
                            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(trustPollTimer) { _ in
            accessibilityTrusted = AXIsProcessTrusted()
        }
    }
}

private struct AppearanceSettingsPane: View {
    @AppStorage(AppearanceSettings.maxWidthPercentKey) private var maxWidthPercent = 90.0
    @AppStorage(AppearanceSettings.iconSizeKey) private var iconSize = 64.0
    @AppStorage(AppearanceSettings.titleFontSizeKey) private var titleFontSize = 11.0
    @AppStorage(AppearanceSettings.maxTitleCharsKey) private var maxTitleChars = 5

    var body: some View {
        Form {
            Section("面板") {
                LabeledContent("最大宽度(屏幕百分比)") {
                    HStack {
                        Slider(value: $maxWidthPercent, in: 30...100, step: 5)
                        Text("\(Int(maxWidthPercent))%")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Text("窗口条目超过最大宽度时自动换行显示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("条目") {
                LabeledContent("图标大小") {
                    HStack {
                        Slider(value: $iconSize, in: 32...128, step: 4)
                        Text("\(Int(iconSize))pt")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("文字大小") {
                    HStack {
                        Slider(value: $titleFontSize, in: 9...18, step: 1)
                        Text("\(Int(titleFontSize))pt")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Stepper("最大文字显示数量:\(maxTitleChars) 个字符", value: $maxTitleChars, in: 2...20)
                Text("标题超过上限时截断为前 N-1 个字符加省略号。设置对下一次呼出面板生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
