import AppKit
import Foundation
import MacTabCore

/// 外观设置(UserDefaults 持久化)。面板布局数学委托给 MacTabCore.PanelLayout,保证视图与控制器一致。
struct AppearanceSettings {
    static let maxWidthPercentKey = "appearanceMaxWidthPercent"
    static let verticalPositionPercentKey = "appearanceVerticalPositionPercent"
    static let iconSizeKey = "appearanceIconSize"
    static let titleFontSizeKey = "appearanceTitleFontSize"
    static let maxTitleCharsKey = "appearanceMaxTitleChars"

    var maxWidthPercent: Double
    var verticalPositionPercent: Double
    var iconSize: Double
    var titleFontSize: Double
    var maxTitleChars: Int

    static var current: AppearanceSettings {
        let d = UserDefaults.standard
        return AppearanceSettings(
            maxWidthPercent: ((d.object(forKey: maxWidthPercentKey) as? NSNumber)?.doubleValue ?? 90).clamped(to: 30...100),
            verticalPositionPercent: ((d.object(forKey: verticalPositionPercentKey) as? NSNumber)?.doubleValue ?? 50).clamped(to: 10...90),
            iconSize: ((d.object(forKey: iconSizeKey) as? NSNumber)?.doubleValue ?? 64).clamped(to: 32...128),
            titleFontSize: ((d.object(forKey: titleFontSizeKey) as? NSNumber)?.doubleValue ?? 11).clamped(to: 9...18),
            maxTitleChars: Int(((d.object(forKey: maxTitleCharsKey) as? NSNumber)?.doubleValue ?? 5).clamped(to: 2...20))
        )
    }

    static var targetScreen: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.main
            ?? NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.screens.first
    }

    static let cellSpacing: CGFloat = PanelLayout.cellSpacing
    static let containerPadding: CGFloat = PanelLayout.containerPadding

    var layout: PanelLayout {
        PanelLayout(
            maxWidthPercent: maxWidthPercent,
            verticalPositionPercent: verticalPositionPercent,
            iconSize: iconSize,
            titleFontSize: titleFontSize
        )
    }

    var cellWidth: CGFloat { layout.cellWidth }
    var cellHeight: CGFloat { layout.cellHeight }

    func maxPanelWidth(screenWidth: CGFloat) -> CGFloat {
        layout.maxPanelWidth(screenWidth: screenWidth)
    }

    func panelOriginY(panelHeight: CGFloat, in visibleFrame: CGRect) -> CGFloat {
        layout.panelOriginY(panelHeight: panelHeight, in: visibleFrame)
    }

    func panelSize(for itemCount: Int, in visibleFrame: CGRect) -> CGSize {
        layout.panelSize(for: itemCount, in: visibleFrame)
    }

    func columns(for itemCount: Int, screenWidth: CGFloat) -> Int {
        layout.columns(for: itemCount, screenWidth: screenWidth)
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
