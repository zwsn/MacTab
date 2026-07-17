/// 两级 MRU 排序:先按 App 级 MRU 对分组排序(未知 App 按首次出现顺序排后),
/// 组内再按条目级 MRU 排序(未知条目保持原顺序)。同一 App 的条目始终连续。
public func mruTwoTierSorted<T, AppID: Hashable, ItemID: Hashable>(
    _ items: [T],
    appOrder: MRUOrder<AppID>,
    itemOrder: MRUOrder<ItemID>,
    appID: (T) -> AppID,
    itemID: (T) -> ItemID
) -> [T] {
    var appIDs: [AppID] = []
    var groups: [AppID: [T]] = [:]
    for item in items {
        let app = appID(item)
        if groups[app] == nil {
            appIDs.append(app)
            groups[app] = []
        }
        groups[app]!.append(item)
    }
    return appOrder.sorted(appIDs, id: { $0 }).flatMap { app in
        itemOrder.sorted(groups[app] ?? [], id: itemID)
    }
}
