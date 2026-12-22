import Foundation

/// One immutable acquisition order, with a small, temporary presentation move.
/// Visibility folds items in this sequence; it never creates a second history
/// region, inserts a camera between images, or changes a record's timestamps.
struct TraySequence {
    static let defaultCapacity = 4
    private(set) var defaultIDs: [UUID] = [] // oldest to newest
    private var knownIDs = Set<UUID>()
    private var initialized = false
    private var displaced: UUID?
    private var restoreAfter: UUID?

    mutating func update(chronology: [UUID], eligible: Set<UUID>, capacity: Int = TraySequence.defaultCapacity) {
        let existing = Set(chronology)
        let previous = defaultIDs
        let arrivals = existing.subtracting(knownIDs)
        knownIDs = existing
        if !initialized {
            defaultIDs = Array(chronology.filter { eligible.contains($0) }.suffix(capacity))
            initialized = true
        } else {
            // Using one image does not pull an older image back into the board.
            // Only a real arrival can enter the current visible end.
            let retained = Set(defaultIDs).union(arrivals)
            defaultIDs = Array(chronology.filter { retained.contains($0) && eligible.contains($0) }.suffix(capacity))
        }
        let visible = Set(defaultIDs)
        if let restoreAfter, !visible.contains(restoreAfter) {
            // This is the owner's 1 → 2 exit: restore the entire original order,
            // even if 3 is still visible in the folded presentation.
            displaced = nil
            self.restoreAfter = nil
            return
        }
        if let displaced, !existing.contains(displaced) {
            self.displaced = nil
            restoreAfter = nil
        }
        guard displaced == nil else { return }
        let departed = previous.filter { !visible.contains($0) && existing.contains($0) }
        guard departed.count == 1, let id = departed.first,
              let position = previous.firstIndex(of: id), position > 0 else { return }
        let predecessor = previous[position - 1]
        guard visible.contains(predecessor) else { return }
        displaced = id
        restoreAfter = predecessor
    }

    func displayOrder(chronology: [UUID]) -> [UUID] {
        guard let displaced, let firstVisible = defaultIDs.first,
              let from = chronology.firstIndex(of: displaced),
              let to = chronology.firstIndex(of: firstVisible), from > to else { return chronology }
        var result = chronology
        result.remove(at: from)
        result.insert(displaced, at: to)
        return result
    }

    mutating func retainAfterFailure(_ id: UUID, chronology: [UUID], eligible: Set<UUID>) {
        retainAfterFailures([id], chronology: chronology, eligible: eligible)
    }

    mutating func retainAfterFailures(_ ids: Set<UUID>, chronology: [UUID], eligible: Set<UUID>) {
        let restored = ids.intersection(eligible)
        guard !restored.isEmpty else { return }
        let retained = Set(defaultIDs).union(restored)
        // A lazy prefix of four still traverses the whole history when
        // only one or two items are eligible. Stop once all survivors are found.
        let limit = min(Self.defaultCapacity, retained.count)
        var newest: [UUID] = []
        newest.reserveCapacity(limit)
        for id in chronology.reversed() where retained.contains(id) {
            newest.append(id)
            if newest.count == limit { break }
        }
        defaultIDs = Array(newest.reversed())
        if let id = displaced, restored.contains(id) { displaced = nil; restoreAfter = nil }
    }

    mutating func reset() { self = Self() }
}
