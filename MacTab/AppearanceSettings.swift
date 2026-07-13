import AppKit
import Foundation

/// 外观设置(UserDefaults 持久化)。面板布局数学的唯一来源:视图与控制器共用,保证行列导航一致。
struct AppearanceSettings {
    static let maxWidthPercentKey = "appearanceMaxWidthPercent"
    static let iconSizeKey = "appearanceIconSize"
    static let titleFontSizeKey = "appearanceTitleFontSize"
    static let maxTitleCharsKey = "appearanceMaxTitleChars"

    var maxWidthPercent: Double
    var iconSize: Double
    var titleFontSize: Double
    var maxTitleChars: Int

    static var current: AppearanceSettings {
        let d = UserDefaults.standard
        return AppearanceSettings(
            maxWidthPercent: (d.object(forKey: maxWidthPercentKey) as? Double ?? 90).clamped(to: 30...100),
            iconSize: (d.object(forKey: iconSizeKey) as? Double ?? 64).clamped(to: 32...128),
            titleFontSize: (d.object(forKey: titleFontSizeKey) as? Double ?? 11).clamped(to: 9...18),
            maxTitleChars: Int((Double(d.object(forKey: maxTitleCharsKey) as? Int ?? 5)).clamped(to: 2...20))
        )
    }

    static let cellSpacing: CGFloat = 4
    static let containerPadding: CGFloat = 12

    var cellWidth: CGFloat { iconSize + 24 }
    var cellHeight: CGFloat { iconSize + titleFontSize + 21 }

    /// 面板允许的最大内容宽度(按主屏可见宽度百分比)。
    var maxPanelWidth: CGFloat {
        (NSScreen.main?.visibleFrame.width ?? 1440) * maxWidthPercent / 100
    }

    /// 一行最多可容纳的条目数(至少 1)。
    var columnsPerRow: Int {
        let usable = maxPanelWidth - Self.containerPadding * 2
        return max(1, Int((usable + Self.cellSpacing) / (cellWidth + Self.cellSpacing)))
    }

    /// 实际列数:条目不足一行时收紧到条目数。
    func columns(for itemCount: Int) -> Int {
        min(max(itemCount, 1), columnsPerRow)
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
