import XCTest
@testable import MacTabCore

final class MRUOrderTests: XCTestCase {
    func testUnknownItemsKeepOriginalOrder() {
        let mru = MRUOrder<String>()
        XCTAssertEqual(mru.sorted(["a", "b", "c"], id: { $0 }), ["a", "b", "c"])
    }
    func testPromotedItemsComeFirstMostRecentFirst() {
        var mru = MRUOrder<String>()
        mru.promote("b")
        mru.promote("c") // c 最近, b 其次
        XCTAssertEqual(mru.sorted(["a", "b", "c", "d"], id: { $0 }), ["c", "b", "a", "d"])
    }
    func testRePromoteMovesToFront() {
        var mru = MRUOrder<String>()
        mru.promote("a")
        mru.promote("b")
        mru.promote("a")
        XCTAssertEqual(mru.sorted(["a", "b"], id: { $0 }), ["a", "b"])
    }
    func testRemoveForgetsItem() {
        var mru = MRUOrder<String>()
        mru.promote("b")
        mru.remove("b")
        XCTAssertEqual(mru.sorted(["a", "b"], id: { $0 }), ["a", "b"])
    }
    func testRecencyIdsAbsentFromItemsAreIgnored() {
        var mru = MRUOrder<String>()
        mru.promote("zombie")
        XCTAssertEqual(mru.sorted(["a", "b"], id: { $0 }), ["a", "b"])
    }
}
