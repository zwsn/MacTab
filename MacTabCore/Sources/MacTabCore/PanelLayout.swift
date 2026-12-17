import CoreGraphics
import Foundation

/// 面板网格与窗口几何的纯计算逻辑(与 UI/控制器共用,保证导航与渲染一致)。
public struct PanelLayout: Equatable, Sendable {
    public static let cellSpacing: CGFloat = 4
    public static let containerPadding: CGFloat = 12
    public static let footerHeight: CGFloat = 32

    public let maxWidthPercent: Double
    public let verticalPositionPercent: Double
    public let iconSize: Double
    public let titleFontSize: Double

    public init(
        maxWidthPercent: Double,
        verticalPositionPercent: Double,
        iconSize: Double,
        titleFontSize: Double
    ) {
        self.maxWidthPercent = maxWidthPercent
        self.verticalPositionPercent = verticalPositionPercent
        self.iconSize = iconSize
        self.titleFontSize = titleFontSize
    }

    public var cellWidth: CGFloat { iconSize + 24 }
    public var cellHeight: CGFloat { iconSize + titleFontSize + 21 }

    public func maxPanelWidth(screenWidth: CGFloat) -> CGFloat {
        screenWidth * maxWidthPercent / 100
    }

    public func columnsPerRow(screenWidth: CGFloat) -> Int {
        let usable = maxPanelWidth(screenWidth: screenWidth) - Self.containerPadding * 2
        return max(1, Int((usable + Self.cellSpacing) / (cellWidth + Self.cellSpacing)))
    }

    public func columns(for itemCount: Int, screenWidth: CGFloat) -> Int {
        min(max(itemCount, 1), columnsPerRow(screenWidth: screenWidth))
    }

    public func gridHeight(for itemCount: Int, columns: Int) -> CGFloat {
        let count = max(itemCount, 1)
        let cols = max(columns, 1)
        let rows = (count + cols - 1) / cols
        return Self.containerPadding * 2
            + CGFloat(rows) * cellHeight
            + CGFloat(max(0, rows - 1)) * Self.cellSpacing
    }

    public func panelSize(for itemCount: Int, in visibleFrame: CGRect, includeFooter: Bool = true) -> CGSize {
        let count = max(itemCount, 1)
        let cols = columns(for: count, screenWidth: visibleFrame.width)
        let contentWidth = Self.containerPadding * 2
            + CGFloat(cols) * cellWidth
            + CGFloat(max(0, cols - 1)) * Self.cellSpacing
        let footer = includeFooter ? Self.footerHeight : 0
        let contentHeight = gridHeight(for: count, columns: cols) + footer
        let minWidth: CGFloat = includeFooter ? min(220, maxPanelWidth(screenWidth: visibleFrame.width)) : 0
        return CGSize(
            width: min(max(contentWidth, minWidth), maxPanelWidth(screenWidth: visibleFrame.width)),
            height: min(contentHeight, visibleFrame.height * 0.8)
        )
    }

    public func panelOriginY(panelHeight: CGFloat, in visibleFrame: CGRect) -> CGFloat {
        let centerY = visibleFrame.maxY - visibleFrame.height * verticalPositionPercent / 100
        let desiredOriginY = centerY - panelHeight / 2
        return max(visibleFrame.minY, min(desiredOriginY, visibleFrame.maxY - panelHeight))
    }
}
