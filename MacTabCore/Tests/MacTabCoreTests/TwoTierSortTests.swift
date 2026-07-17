import XCTest
@testable import MacTabCore

private struct Win: Equatable {
    let app: String
    let id: String
}

final class TwoTierSortTests: XCTestCase {
    private func sort(
        _ items: [Win],
        appOrder: MRUOrder<String> = MRUOrder(),
        itemOrder: MRUOrder<String> = MRUOrder()
    ) -> [Win] {
        mruTwoTierSorted(items, appOrder: appOrder, itemOrder: itemOrder, appID: \.app, itemID: \.id)
    }

    func testAllUnknownKeepsOriginalOrderAndGroupsByApp() {
        let items = [Win(app: "A", id: "a1"), Win(app: "B", id: "b1"), Win(app: "A", id: "a2")]
        // 未知 App 按首次出现顺序,组内保持原顺序,同 App 窗口聚在一起
        XCTAssertEqual(sort(items), [
            Win(app: "A", id: "a1"), Win(app: "A", id: "a2"), Win(app: "B", id: "b1"),
        ])
    }

    func testAppLevelMRUDominates() {
        // 使用顺序 A -> B -> C,期望 C, B, A
        var appOrder = MRUOrder<String>()
        appOrder.promote("A")
        appOrder.promote("B")
        appOrder.promote("C")
        let items = [Win(app: "A", id: "a1"), Win(app: "B", id: "b1"), Win(app: "C", id: "c1")]
        XCTAssertEqual(sort(items, appOrder: appOrder).map(\.app), ["C", "B", "A"])
    }

    func testUnknownAppsComeAfterKnownInEncounterOrder() {
        var appOrder = MRUOrder<String>()
        appOrder.promote("C")
        let items = [Win(app: "A", id: "a1"), Win(app: "B", id: "b1"), Win(app: "C", id: "c1")]
        XCTAssertEqual(sort(items, appOrder: appOrder).map(\.app), ["C", "A", "B"])
    }

    func testWindowLevelMRUWithinGroup() {
        var appOrder = MRUOrder<String>()
        appOrder.promote("A")
        var itemOrder = MRUOrder<String>()
        itemOrder.promote("a3")
        let items = [
            Win(app: "A", id: "a1"), Win(app: "A", id: "a2"), Win(app: "A", id: "a3"),
            Win(app: "B", id: "b1"),
        ]
        XCTAssertEqual(sort(items, appOrder: appOrder, itemOrder: itemOrder), [
            Win(app: "A", id: "a3"), Win(app: "A", id: "a1"), Win(app: "A", id: "a2"),
            Win(app: "B", id: "b1"),
        ])
    }

    func testWindowMRUNeverBreaksAppGrouping() {
        // b1 是全局最近使用的窗口,但 App 级 A 在前:b1 不能插到 A 组前面
        var appOrder = MRUOrder<String>()
        appOrder.promote("B")
        appOrder.promote("A")
        var itemOrder = MRUOrder<String>()
        itemOrder.promote("b1")
        let items = [Win(app: "A", id: "a1"), Win(app: "B", id: "b1")]
        XCTAssertEqual(sort(items, appOrder: appOrder, itemOrder: itemOrder).map(\.id), ["a1", "b1"])
    }

    func testInterleavedInputStaysGrouped() {
        var appOrder = MRUOrder<String>()
        appOrder.promote("B")
        let items = [
            Win(app: "A", id: "a1"), Win(app: "B", id: "b1"),
            Win(app: "A", id: "a2"), Win(app: "B", id: "b2"),
        ]
        XCTAssertEqual(sort(items, appOrder: appOrder).map(\.id), ["b1", "b2", "a1", "a2"])
    }
}
