import XCTest
@testable import MacTabCore

final class WindowFilterRulesTests: XCTestCase {
    func testStandardUntitledWindowFallsBackToAppName() {
        let title = WindowFilterRules.resolvedTitle(
            role: "AXWindow",
            subrole: "AXStandardWindow",
            rawTitle: "",
            size: CGSize(width: 754, height: 890),
            isMinimized: false,
            appName: "系统设置"
        )
        XCTAssertEqual(title, "系统设置")
    }

    func testMinimizedUntitledDialogFallsBackToAppName() {
        let title = WindowFilterRules.resolvedTitle(
            role: "AXWindow",
            subrole: "AXDialog",
            rawTitle: nil,
            size: nil,
            isMinimized: true,
            appName: "网易云音乐"
        )
        XCTAssertEqual(title, "网易云音乐")
    }

    func testTinyHelperWindowIsRejectedWhenNotMinimized() {
        let title = WindowFilterRules.resolvedTitle(
            role: "AXWindow",
            subrole: "AXDialog",
            rawTitle: "Status",
            size: CGSize(width: 1, height: 1),
            isMinimized: false,
            appName: "Typeless"
        )
        XCTAssertNil(title)
    }

    func testNonWindowRoleIsRejected() {
        let title = WindowFilterRules.resolvedTitle(
            role: "AXScrollArea",
            subrole: "AXDesktop",
            rawTitle: "Desktop",
            size: CGSize(width: 2560, height: 1440),
            isMinimized: false,
            appName: "访达"
        )
        XCTAssertNil(title)
    }

    func testOffscreenAppKitDefault500x500BackingWindowIsFiltered() {
        XCTAssertFalse(WindowFilterRules.isSubstantialUserWindow(
            layer: 0,
            bounds: CGRect(x: 0, y: 940, width: 500, height: 500),
            isOnscreen: false,
            primaryDisplayHeight: 1440
        ))
        // Real window of same size elsewhere or onscreen is kept
        XCTAssertTrue(WindowFilterRules.isSubstantialUserWindow(
            layer: 0,
            bounds: CGRect(x: 200, y: 300, width: 500, height: 500),
            isOnscreen: false,
            primaryDisplayHeight: 1440
        ))
        XCTAssertTrue(WindowFilterRules.isSubstantialUserWindow(
            layer: 0,
            bounds: CGRect(x: 0, y: 940, width: 500, height: 500),
            isOnscreen: true,
            primaryDisplayHeight: 1440
        ))
    }
}
