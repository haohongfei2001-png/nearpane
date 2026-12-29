import Foundation

/// A projection of acquisition order. Use, failure and retry do not affect
/// membership. Stop at the fourth match even for a large retained history.
struct TraySequence {
    static let defaultCapacity = 4
    private(set) var defaultIDs: [UUID] = [] // oldest to newest

    mutating func update(chronology: [UUID], eligible: Set<UUID>) {
        defaultIDs = Array(chronology.reversed().lazy.filter { eligible.contains($0) }
            .prefix(Self.defaultCapacity).reversed())
    }

    mutating func reset() { defaultIDs.removeAll() }
}
