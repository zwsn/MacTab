/// 窗口最近使用(MRU)顺序。recency[0] 为最近使用。
public struct MRUOrder<ID: Hashable> {
    private var recency: [ID] = []

    public init() {}

    public mutating func promote(_ id: ID) {
        recency.removeAll { $0 == id }
        recency.insert(id, at: 0)
    }

    public mutating func remove(_ id: ID) {
        recency.removeAll { $0 == id }
    }

    public func sorted<T>(_ items: [T], id: (T) -> ID) -> [T] {
        var rank: [ID: Int] = [:]
        for (i, entry) in recency.enumerated() { rank[entry] = i }
        return items.enumerated().sorted { a, b in
            switch (rank[id(a.element)], rank[id(b.element)]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
    }
}
