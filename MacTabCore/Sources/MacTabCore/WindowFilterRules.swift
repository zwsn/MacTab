import CoreGraphics
import Foundation

/// 窗口发现的纯过滤规则(供单元测试与 WindowDiscovery 共用)。
public enum WindowFilterRules {
    public static let minimumWindowWidth: CGFloat = 80
    public static let minimumWindowHeight: CGFloat = 60

    /// 评估 AX 窗口元素是否应作为可切换条目,并返回展示标题(无标题标准窗口回退到 App 名称)。
    public static func resolvedTitle(
        role: String?,
        subrole: String?,
        rawTitle: String?,
        size: CGSize?,
        isMinimized: Bool,
        appName: String?
    ) -> String? {
        guard role == "AXWindow" else { return nil }
        if !isMinimized, let size, (size.width < minimumWindowWidth || size.height < minimumWindowHeight) {
            return nil
        }

        let trimmed = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            return trimmed
        }

        // 部分原生/跨平台应用(如系统设置、网易云音乐、Chrome PWA)主窗口 kAXTitleAttribute 为空:
        // 若不保留其 AXUIElement 句柄,最小化后会退化为 appOnly 导致无法反最小化。
        guard subrole == "AXStandardWindow" || subrole == "AXDialog" else {
            return nil
        }
        let fallback = appName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fallback.isEmpty ? "未知应用" : fallback
    }

    /// 评估 CGWindowList 条目是否代表可能属于用户的普通窗口(用于跨 Space 兜底)。
    public static func isSubstantialUserWindow(
        layer: Int,
        bounds: CGRect,
        isOnscreen: Bool,
        primaryDisplayHeight: CGFloat
    ) -> Bool {
        guard layer == 0,
              bounds.width >= minimumWindowWidth,
              bounds.height >= minimumWindowHeight
        else { return false }

        // AppKit/SwiftUI 常驻一个未显示的 500x500 默认离屏窗口在 Cocoa 原点 (0, 0),
        // 对应 Quartz 坐标 (0, primaryHeight - 500)。无实际窗口的后台/菜单栏 App 也会带有此窗口。
        if !isOnscreen,
           bounds.width == 500,
           bounds.height == 500,
           abs(bounds.origin.x) < 1,
           primaryDisplayHeight > 500,
           abs(bounds.origin.y - (primaryDisplayHeight - 500)) < 1 {
            return false
        }
        return true
    }
}
