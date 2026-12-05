import Foundation

/// Hidden entries keep their position so enabling one restores it to the same place.
struct OrderedNavigationItems<Item: RawRepresentable & Hashable> where Item.RawValue == String {
    private(set) var order: [Item]
    private(set) var visible: Set<Item>

    init(candidates: [Item], initiallyVisible: [Item], stored: [String: [String]]? = nil) {
        let previousOrder = stored?["order"]?.compactMap(Item.init(rawValue:)) ?? initiallyVisible
        let enabled = stored?["visible"]?.compactMap(Item.init(rawValue:)) ?? initiallyVisible
        let allowed = Set(candidates)
        var seen = Set<Item>()
        order = (previousOrder + candidates).filter { allowed.contains($0) && seen.insert($0).inserted }
        visible = allowed.intersection(enabled)
    }

    var storedValue: [String: [String]] {
        ["order": order.map(\.rawValue), "visible": order.filter(visible.contains).map(\.rawValue)]
    }

    var visibleItems: [Item] { order.filter(visible.contains) }

    mutating func setVisible(_ item: Item, _ enabled: Bool) {
        if enabled { visible.insert(item) } else { visible.remove(item) }
    }

    /// Keep temporarily unavailable features in their slots when editing a filtered list.
    mutating func reorder(_ items: [Item]) {
        let moving = Set(items)
        var reordered = items.makeIterator()
        for index in order.indices where moving.contains(order[index]) {
            if let next = reordered.next() { order[index] = next }
        }
    }
}
