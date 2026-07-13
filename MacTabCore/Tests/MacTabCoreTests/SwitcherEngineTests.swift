import XCTest
@testable import MacTabCore

final class SwitcherEngineTests: XCTestCase {
    func testZeroCountReturnsNil() {
        XCTAssertNil(SwitcherEngine(count: 0))
    }
    func testInitialSelectionIsSecondItem() {
        XCTAssertEqual(SwitcherEngine(count: 3)?.selectedIndex, 1)
    }
    func testSingleItemSelectsIndexZero() {
        XCTAssertEqual(SwitcherEngine(count: 1)?.selectedIndex, 0)
    }
    func testNextWrapsAround() {
        var e = SwitcherEngine(count: 3)!
        e.next()            // 1 -> 2
        XCTAssertEqual(e.selectedIndex, 2)
        e.next()            // 2 -> 0
        XCTAssertEqual(e.selectedIndex, 0)
    }
    func testPreviousWrapsAround() {
        var e = SwitcherEngine(count: 3)!
        e.previous()        // 1 -> 0
        XCTAssertEqual(e.selectedIndex, 0)
        e.previous()        // 0 -> 2
        XCTAssertEqual(e.selectedIndex, 2)
    }
    func testSelectValidIndex() {
        var e = SwitcherEngine(count: 3)!
        e.select(2)
        XCTAssertEqual(e.selectedIndex, 2)
    }
    func testSelectOutOfRangeIgnored() {
        var e = SwitcherEngine(count: 3)!
        e.select(5)
        XCTAssertEqual(e.selectedIndex, 1)
        e.select(-1)
        XCTAssertEqual(e.selectedIndex, 1)
    }
}
