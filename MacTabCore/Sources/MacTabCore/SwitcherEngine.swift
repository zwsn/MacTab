/// 切换会话中的选中索引状态机。初始选中第 2 项(即"上一个窗口"),与原生 Cmd+Tab 一致。
public struct SwitcherEngine {
    public let count: Int
    public private(set) var selectedIndex: Int

    public init?(count: Int) {
        guard count > 0 else { return nil }
        self.count = count
        self.selectedIndex = count > 1 ? 1 : 0
    }

    public mutating func next() {
        selectedIndex = (selectedIndex + 1) % count
    }

    public mutating func previous() {
        selectedIndex = (selectedIndex - 1 + count) % count
    }

    public mutating func select(_ index: Int) {
        guard (0..<count).contains(index) else { return }
        selectedIndex = index
    }
}
