import XCTest
@testable import MacTabCore

final class PanelLayoutTests: XCTestCase {
    func testPanelSizeClampsWidthAndHeight() {
        let layout = PanelLayout(
            maxWidthPercent: 50,
            verticalPositionPercent: 50,
            iconSize: 64,
            titleFontSize: 11
        )
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        // maxPanelWidth = 500; cellWidth = 88 -> cols = (500 - 24 + 4) / (88 + 4) = 480 / 92 = 5
        XCTAssertEqual(layout.columnsPerRow(screenWidth: 1000), 5)
        XCTAssertEqual(layout.columns(for: 3, screenWidth: 1000), 3)

        let oneRow = layout.panelSize(for: 3, in: screen)
        XCTAssertEqual(oneRow.width, 24 + 3 * 88 + 2 * 4)
        XCTAssertEqual(oneRow.height, 24 + layout.cellHeight + PanelLayout.footerHeight)

        let oneItem = layout.panelSize(for: 1, in: screen)
        XCTAssertEqual(oneItem.width, 220)

        // Many rows clamp to 80% visible height = 640
        let manyRows = layout.panelSize(for: 50, in: screen)
        XCTAssertLessThanOrEqual(manyRows.width, 500)
        XCTAssertEqual(manyRows.height, 640)
    }

    func testPanelOriginYStaysWithinVisibleFrame() {
        let layout = PanelLayout(
            maxWidthPercent: 90,
            verticalPositionPercent: 10,
            iconSize: 64,
            titleFontSize: 11
        )
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 1000)
        // 10% from top -> centerY = 1040 - 100 = 940; with height 300, desired origin = 790 -> clamped to 1040 - 300 = 740
        XCTAssertEqual(layout.panelOriginY(panelHeight: 300, in: visible), 740)

        let tallLayout = PanelLayout(
            maxWidthPercent: 90,
            verticalPositionPercent: 90,
            iconSize: 64,
            titleFontSize: 11
        )
        // 90% from top -> centerY = 1040 - 900 = 140; desired origin = -10 -> clamped to visible.minY = 40
        XCTAssertEqual(tallLayout.panelOriginY(panelHeight: 300, in: visible), 40)
    }
}
