import Foundation
#if canImport(CReadOnlySpaces)
import CReadOnlySpaces
#endif

// Used only by the acceptance readers while the system's verified fullscreen-left menu is active.
enum NativeSplitMembership {
    static func space(window: UInt32, home: UInt64, original: [UInt64], source: Bool, managedKind: (UInt64) -> Int?) -> UInt64? {
        guard let forward = NPReadWindowSpacesIncludingHidden(window) as? [UInt64] else { return nil }
        let split = resolve(window: window, home: home, original: original, forward: forward, source: source, managedKind: managedKind,
                            rawKind: { Int(NPReadCatalogSpaceType($0)) }, members: { NPReadCatalogSpaceWindowNumbers($0) as? [UInt32] })
        guard (NPReadWindowSpacesIncludingHidden(window) as? [UInt64]) == forward else { return nil }
        return split
    }

    static func inventoryReturned(original: [UInt64], opening: [UInt64]?, closing: [UInt64]?, home: UInt64, departed: UInt64,
                                  originallyHeld: Set<UInt64>, currentlyHeld: Set<UInt64>) -> Bool {
        guard let opening, let closing, home > 0, departed > 0, home != departed,
              original.contains(home), !original.contains(0), !original.contains(departed), opening == closing,
              opening.contains(home), !opening.contains(departed), !opening.contains(0),
              originallyHeld.isDisjoint(with: [home, departed]), currentlyHeld.isDisjoint(with: [home, departed]) else { return false }
        let before = Set(original), now = Set(opening)
        let retained = before.intersection(now)
        return before.subtracting(now).isSubset(of: originallyHeld) && now.subtracting(before).isSubset(of: currentlyHeld) &&
            original.filter { retained.contains($0) }.sorted() == opening.filter { retained.contains($0) }.sorted()
    }

    static func resolve(window: UInt32, home: UInt64, original: [UInt64], forward: [UInt64], source: Bool,
                        managedKind: (UInt64) -> Int?, rawKind: (UInt64) -> Int, members: (UInt64) -> [UInt32]?) -> UInt64? {
        guard !forward.isEmpty, forward.count <= (source ? 2 : 1), Set(forward).count == forward.count,
              original.contains(home), forward.allSatisfy({ $0 > 0 && !original.contains($0) }),
              let homeMembers = members(home), !homeMembers.contains(window) else { return nil }
        let full = forward.filter { managedKind($0) == 4 && rawKind($0) == 4 }
        guard full.count == 1, let split = full.first, let fullMembers = members(split),
              fullMembers.filter({ $0 == window }).count == 1 else { return nil }
        if let companion = forward.first(where: { $0 != split }) {
            guard managedKind(companion) == nil, rawKind(companion) == 3, members(companion) == [window] else { return nil }
        }
        return split
    }
}
