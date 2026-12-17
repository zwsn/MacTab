import CoreGraphics
import Foundation

nonisolated enum HotkeyPreset: String, CaseIterable, Identifiable, Sendable {
    case cmdTab
    case optionTab

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cmdTab: return "⌘ Command + Tab(接管系统切换)"
        case .optionTab: return "⌥ Option + Tab"
        }
    }

    var modifier: CGEventFlags {
        switch self {
        case .cmdTab: return .maskCommand
        case .optionTab: return .maskAlternate
        }
    }

    static let defaultsKey = "hotkeyPreset"

    static var current: HotkeyPreset {
        HotkeyPreset(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .cmdTab
    }
}
