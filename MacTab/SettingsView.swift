import AppKit
import ApplicationServices
import Combine
import ServiceManagement
import SwiftUI

// MARK: - 主视图:常开侧边栏 + 卡片式详情

struct SettingsView: View {
    private enum Pane: String, CaseIterable {
        case general = "通用"
        case appearance = "外观"

        var icon: String {
            switch self {
            case .general: return "gearshape.fill"
            case .appearance: return "paintbrush.fill"
            }
        }
        var subtitle: String {
            switch self {
            case .general: return "快捷键、启动与权限。"
            case .appearance: return "自定义切换面板的布局与条目样式。"
            }
        }
    }

    @State private var pane: Pane = .general

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 150)
                .background(SidebarBackground())
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 640, height: 470)
        .navigationTitle("MacTab \(appVersion) Settings")
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Pane.allCases, id: \.self) { item in
                sidebarItem(item)
            }
            Spacer()
        }
        .padding(10)
        .padding(.top, 28)
    }

    private func sidebarItem(_ item: Pane) -> some View {
        let selected = pane == item
        return Button {
            pane = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 13))
                    .frame(width: 18)
                Text(item.rawValue)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Color.accentColor : Color.primary)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pane.rawValue)
                        .font(.system(size: 26, weight: .bold))
                    Text(pane.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                switch pane {
                case .general: GeneralSettingsPane()
                case .appearance: AppearanceSettingsPane()
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}

// MARK: - 通用

private struct GeneralSettingsPane: View {
    @AppStorage(HotkeyPreset.defaultsKey) private var hotkeyPresetRaw = HotkeyPreset.cmdTab.rawValue
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var accessibilityTrusted = AXIsProcessTrusted()

    private let trustPollTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var preset: HotkeyPreset {
        HotkeyPreset(rawValue: hotkeyPresetRaw) ?? .cmdTab
    }

    var body: some View {
        SettingsSection("快捷键") {
            SettingRow(
                icon: "keyboard.fill", tint: .blue,
                title: "切换窗口",
                subtitle: "按住修饰键按 Tab 循环,方向键移动,Enter 确认;松开切换,Esc 或点外部取消"
            ) {
                Menu {
                    ForEach(HotkeyPreset.allCases) { option in
                        Button {
                            hotkeyPresetRaw = option.rawValue
                        } label: {
                            if option == preset {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        KeyCap(preset == .cmdTab ? "⌘" : "⌥")
                        KeyCap("Tab")
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }

        SettingsSection("启动") {
            SettingRow(
                icon: "power", tint: .green,
                title: "登录时启动",
                subtitle: "登录后自动在菜单栏运行"
            ) {
                Toggle("", isOn: $launchAtLogin)
                    .toggleStyle(.switch)
                    .labelsHidden()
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
        }

        SettingsSection("权限") {
            SettingRow(
                icon: "hand.raised.fill", tint: accessibilityTrusted ? .green : .red,
                title: "辅助功能",
                subtitle: accessibilityTrusted ? "已授权,切换功能正常运行" : "未授权,切换功能不可用"
            ) {
                if accessibilityTrusted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.green)
                } else {
                    Button("打开系统设置") {
                        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .onReceive(trustPollTimer) { _ in
            let trusted = AXIsProcessTrusted()
            if trusted != accessibilityTrusted {
                accessibilityTrusted = trusted
            }
            if trusted {
                AppDelegate.shared?.ensureHotkeyTapActive()
            }
        }
    }
}

// MARK: - 外观

private struct AppearanceSettingsPane: View {
    @AppStorage(AppearanceSettings.maxWidthPercentKey) private var maxWidthPercent = 90.0
    @AppStorage(AppearanceSettings.verticalPositionPercentKey) private var verticalPositionPercent = 50.0
    @AppStorage(AppearanceSettings.iconSizeKey) private var iconSize = 64.0
    @AppStorage(AppearanceSettings.titleFontSizeKey) private var titleFontSize = 11.0
    @AppStorage(AppearanceSettings.maxTitleCharsKey) private var maxTitleChars = 5

    var body: some View {
        SettingsSection("面板") {
            SettingRow(
                icon: "arrow.left.and.right.square.fill", tint: .purple,
                title: "最大宽度",
                subtitle: "占屏幕宽度百分比,条目超出自动换行"
            ) {
                SliderControl(value: $maxWidthPercent, range: 30...100, step: 5, suffix: "%")
            }
            SettingRow(
                icon: "arrow.up.and.down.square.fill", tint: .indigo,
                title: "垂直位置",
                subtitle: "面板中心在屏幕高度中的位置,数值越小越靠上"
            ) {
                SliderControl(value: $verticalPositionPercent, range: 10...90, step: 5, suffix: "%")
            }
        }

        SettingsSection("条目") {
            SettingRow(
                icon: "app.fill", tint: .blue,
                title: "图标大小",
                subtitle: "窗口条目中 App 图标的边长"
            ) {
                SliderControl(value: $iconSize, range: 32...128, step: 4, suffix: "pt")
            }
            SettingRow(
                icon: "textformat.size", tint: .orange,
                title: "文字大小",
                subtitle: "图标下方窗口标题的字号"
            ) {
                SliderControl(value: $titleFontSize, range: 9...18, step: 1, suffix: "pt")
            }
            SettingRow(
                icon: "character.cursor.ibeam", tint: .teal,
                title: "最大文字数量",
                subtitle: "标题超出后截断为前 N-1 字加省略号"
            ) {
                HStack(spacing: 8) {
                    Text("\(maxTitleChars)")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                    Stepper("", value: $maxTitleChars, in: 2...20)
                        .labelsHidden()
                }
            }
        }

        Text("外观调整对下一次呼出面板生效。")
            .font(.caption)
            .foregroundStyle(.tertiary)
    }
}

// MARK: - 复用组件

/// 分区:小标题 + 卡片容器(行之间自动加分隔线)。
private struct SettingsSection<Content: View>: View {
    let header: String
    @ViewBuilder let content: Content

    init(_ header: String, @ViewBuilder content: () -> Content) {
        self.header = header
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(header)
                .font(.system(size: 11, weight: .semibold))
                .kerning(0.6)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            _VariadicView.Tree(CardLayout()) {
                content
            }
        }
    }

    private struct CardLayout: _VariadicView_MultiViewRoot {
        func body(children: _VariadicView.Children) -> some View {
            VStack(spacing: 0) {
                ForEach(children) { child in
                    child
                    if child.id != children.last?.id {
                        Divider().padding(.leading, 54)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }
}

/// 设置行:彩色圆角图标 + 标题/副标题 + 尾部控件。
private struct SettingRow<Control: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let control: Control

    init(icon: String, tint: Color, title: String, subtitle: String, @ViewBuilder control: () -> Control) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.18))
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: icon)
                        .font(.system(size: 14))
                        .foregroundStyle(tint)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            control
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// 滑杆 + 数值文本。
private struct SliderControl: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let suffix: String

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: $value, in: range, step: step)
                .frame(width: 140)
            Text("\(Int(value))\(suffix)")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
    }
}

/// 键帽样式的小徽章。
private struct KeyCap: View {
    let symbol: String

    init(_ symbol: String) { self.symbol = symbol }

    var body: some View {
        Text(symbol)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    )
            )
    }
}

/// 侧边栏原生毛玻璃背景。
private struct SidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
