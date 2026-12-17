import AppKit
import MacTabCore

struct SwitcherDisplayItem {
    let id: Int
    let icon: NSImage
    let shortTitle: String
    let fullTitle: String
    let appName: String
    let isMinimized: Bool
    let isHidden: Bool
    let isOnCurrentSpace: Bool
}

/// 纯 AppKit 切换器主视图:
/// - 同步布局与高亮(0ms 帧内完成,无 SwiftUI 异步渲染闪烁与差量卡顿)
/// - 底部单行状态栏展示完整 `App 名 · 窗口标题` 与状态标签(已最小化/已隐藏/其他桌面)
/// - 单元格角标提示最小化/隐藏/跨桌面状态
@MainActor
final class SwitcherPanelView: NSView {
    var onItemClicked: ((Int) -> Void)?
    var onItemHovered: ((Int) -> Void)?

    private let backdropView = NSVisualEffectView()
    private let borderLayer = CALayer()
    private let scrollView = NSScrollView()
    private let gridView = FlippedGridView()
    private let dividerLayer = CALayer()
    private let footerLabel = NSTextField(labelWithString: "")

    private var cellPool: [SwitcherCellView] = []
    private var items: [SwitcherDisplayItem] = []
    private var selectedIndex: Int = 0
    private var appearanceSettings = AppearanceSettings.current
    private var columns: Int = 1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        wantsLayer = true
        layer?.cornerRadius = 24
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        backdropView.material = .hudWindow
        backdropView.blendingMode = .behindWindow
        backdropView.state = .active
        backdropView.autoresizingMask = [.width, .height]
        backdropView.frame = bounds
        addSubview(backdropView)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = gridView
        addSubview(scrollView)

        dividerLayer.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        layer?.addSublayer(dividerLayer)

        footerLabel.alignment = .center
        footerLabel.lineBreakMode = .byTruncatingMiddle
        footerLabel.usesSingleLineMode = true
        footerLabel.maximumNumberOfLines = 1
        footerLabel.cell?.truncatesLastVisibleLine = true
        addSubview(footerLabel)

        borderLayer.cornerRadius = 24
        borderLayer.cornerCurve = .continuous
        borderLayer.borderWidth = 0.75
        borderLayer.borderColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        layer?.addSublayer(borderLayer)
    }

    override func layout() {
        super.layout()
        backdropView.frame = bounds
        borderLayer.frame = bounds

        let footerH = PanelLayout.footerHeight
        scrollView.frame = NSRect(x: 0, y: footerH, width: bounds.width, height: max(0, bounds.height - footerH))
        dividerLayer.frame = CGRect(x: 16, y: footerH - 0.5, width: max(0, bounds.width - 32), height: 0.5)
        footerLabel.frame = NSRect(x: 16, y: 6, width: max(0, bounds.width - 32), height: footerH - 12)
    }

    func configure(
        items: [SwitcherDisplayItem],
        selectedIndex: Int,
        appearance: AppearanceSettings,
        columns: Int,
        size: NSSize
    ) {
        self.items = items
        self.selectedIndex = selectedIndex
        self.appearanceSettings = appearance
        self.columns = max(1, columns)

        frame = NSRect(origin: .zero, size: size)
        layoutSubtreeIfNeeded()

        let gridHeight = appearance.layout.gridHeight(for: items.count, columns: self.columns)
        gridView.frame = NSRect(x: 0, y: 0, width: size.width, height: gridHeight)

        ensureCellPool(count: items.count)
        let padding = AppearanceSettings.containerPadding
        let spacing = AppearanceSettings.cellSpacing
        let cellW = appearance.cellWidth
        let cellH = appearance.cellHeight
        let isSingleRow = items.count <= self.columns
        let singleRowContentWidth = padding * 2 + CGFloat(items.count) * cellW + CGFloat(max(0, items.count - 1)) * spacing
        let startX = isSingleRow ? padding + max(0, (size.width - singleRowContentWidth) / 2) : padding

        for (index, item) in items.enumerated() {
            let row = index / self.columns
            let col = index % self.columns
            let cellFrame = NSRect(
                x: startX + CGFloat(col) * (cellW + spacing),
                y: padding + CGFloat(row) * (cellH + spacing),
                width: cellW,
                height: cellH
            )
            let cell = cellPool[index]
            cell.isHidden = false
            cell.frame = cellFrame
            cell.configure(item: item, appearance: appearance, selected: index == selectedIndex)
            cell.onHover = { [weak self] in
                self?.onItemHovered?(index)
            }
            cell.onClick = { [weak self] in
                self?.onItemClicked?(index)
            }
        }
        for index in items.count..<cellPool.count {
            cellPool[index].isHidden = true
        }

        updateFooter()
        scrollToSelected(animated: false)
    }

    func select(index newIndex: Int) {
        guard (0..<items.count).contains(newIndex) else { return }
        let oldIndex = selectedIndex
        selectedIndex = newIndex
        if (0..<items.count).contains(oldIndex) {
            cellPool[oldIndex].setSelected(false)
        }
        cellPool[newIndex].setSelected(true)
        updateFooter()
        scrollToSelected(animated: true)
    }

    private func ensureCellPool(count: Int) {
        while cellPool.count < count {
            let cell = SwitcherCellView()
            gridView.addSubview(cell)
            cellPool.append(cell)
        }
    }

    private func scrollToSelected(animated: Bool) {
        guard (0..<items.count).contains(selectedIndex) else { return }
        let targetRect = cellPool[selectedIndex].frame.insetBy(dx: 0, dy: -AppearanceSettings.containerPadding)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.08
                ctx.allowsImplicitAnimation = true
                scrollView.contentView.scrollToVisible(targetRect)
            }
        } else {
            gridView.scrollToVisible(targetRect)
        }
    }

    private func updateFooter() {
        guard (0..<items.count).contains(selectedIndex) else {
            footerLabel.stringValue = ""
            return
        }
        let item = items[selectedIndex]
        let attributed = NSMutableAttributedString()

        let appAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        attributed.append(NSAttributedString(string: item.appName, attributes: appAttrs))
        if !item.fullTitle.isEmpty && item.fullTitle != item.appName {
            attributed.append(NSAttributedString(string: " · \(item.fullTitle)", attributes: titleAttrs))
        }

        var tags: [String] = []
        if item.isMinimized { tags.append("已最小化") }
        if item.isHidden { tags.append("已隐藏") }
        if !item.isOnCurrentSpace { tags.append("其他桌面") }
        if !tags.isEmpty {
            let tagAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]
            attributed.append(NSAttributedString(string: "  [\(tags.joined(separator: " · "))]", attributes: tagAttrs))
        }

        footerLabel.attributedStringValue = attributed
    }
}

private final class FlippedGridView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class SwitcherCellView: NSView {
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?

    private let iconView = NSImageView()
    private let badgeContainer = NSView()
    private let badgeIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isSelectedState = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous

        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        badgeContainer.wantsLayer = true
        badgeContainer.layer?.cornerRadius = 8
        badgeContainer.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        badgeContainer.layer?.borderWidth = 0.5
        badgeContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        badgeContainer.isHidden = true
        addSubview(badgeContainer)

        badgeIcon.contentTintColor = .white
        badgeIcon.imageScaling = .scaleProportionallyDown
        badgeContainer.addSubview(badgeIcon)

        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.maximumNumberOfLines = 1
        addSubview(titleLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func configure(item: SwitcherDisplayItem, appearance: AppearanceSettings, selected: Bool) {
        iconView.image = item.icon
        let iconSize = appearance.iconSize
        let iconX = (bounds.width - iconSize) / 2
        let iconY: CGFloat = 9
        iconView.frame = NSRect(x: iconX, y: iconY, width: iconSize, height: iconSize)

        let symbolName: String? = if item.isMinimized {
            "minus"
        } else if item.isHidden {
            "eye.slash.fill"
        } else if !item.isOnCurrentSpace {
            "macwindow.on.rectangle"
        } else {
            nil
        }

        if let symbolName, let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            badgeContainer.isHidden = false
            badgeContainer.frame = NSRect(x: iconX + iconSize - 17, y: iconY + iconSize - 17, width: 16, height: 16)
            badgeIcon.image = img
            badgeIcon.frame = NSRect(x: 3, y: 3, width: 10, height: 10)
        } else {
            badgeContainer.isHidden = true
        }

        titleLabel.stringValue = item.shortTitle
        titleLabel.font = NSFont.systemFont(ofSize: appearance.titleFontSize, weight: .regular)
        let labelH = ceil(appearance.titleFontSize + 5)
        titleLabel.frame = NSRect(x: 4, y: iconY + iconSize + 4, width: max(0, bounds.width - 8), height: labelH)

        setSelected(selected)
    }

    func setSelected(_ selected: Bool) {
        isSelectedState = selected
        if selected {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
            titleLabel.textColor = .labelColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            titleLabel.textColor = .secondaryLabelColor
        }
    }

    override func mouseMoved(with event: NSEvent) {
        onHover?()
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onClick?()
        }
    }
}
