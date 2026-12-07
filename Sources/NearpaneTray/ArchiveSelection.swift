import Foundation

/// Identity-based selection shared by both archives. Sorting/filtering changes
/// the visible range, never which surviving records the user selected.
struct ArchiveSelection {
    var ids: Set<UUID> = []
    var anchor: UUID?

    mutating func select(_ id: UUID, in order: [UUID], extending: Bool, toggling: Bool) {
        if extending, let anchor, let start = order.firstIndex(of: anchor), let end = order.firstIndex(of: id) {
            let range = Set(order[min(start, end)...max(start, end)])
            ids = toggling ? ids.union(range) : range
        } else if toggling {
            if !ids.insert(id).inserted { ids.remove(id) }
            anchor = id
        } else {
            ids = [id]
            anchor = id
        }
    }

    mutating func retain(_ existing: Set<UUID>) {
        ids.formIntersection(existing)
        if let anchor, !existing.contains(anchor) { self.anchor = nil }
    }
}
