import AppKit
import NearpaneCore
#if canImport(CReadOnlySpaces)
import CReadOnlySpaces
#endif

// These read-only membership proofs cannot authorize input, selection, or a window move.
enum NativeSplitMembership {
    static func space(window: UInt32, home: UInt64, original: [UInt64], source: Bool, managedKind: (UInt64) -> Int?) -> UInt64? {
        guard let forward = NPReadWindowSpacesIncludingHidden(window) as? [UInt64] else { return nil }
        let split = resolve(window: window, home: home, original: original, forward: forward, source: source, managedKind: managedKind,
                            rawKind: { Int(NPReadCatalogSpaceType($0)) }, members: { NPReadCatalogSpaceWindowNumbers($0) as? [UInt32] })
        guard (NPReadWindowSpacesIncludingHidden(window) as? [UInt64]) == forward else { return nil }
        return split
    }

    /// macOS can leave the ordinary desktop current while presenting one tile in a new
    /// type-4 Space and an unlisted type-3 companion. A completed pair has a separate reader.
    struct PickerCatalog {
        let scope: StageGroupScope
        var presented: PickerSource?
        private var previous: Set<UInt64>
        private(set) var appeared = Set<UInt64>()

        init(scope: StageGroupScope, fullscreen: Set<UInt64>) {
            self.scope = scope
            previous = fullscreen
        }

        mutating func update(fullscreen: Set<UInt64>) {
            appeared.formIntersection(fullscreen)
            appeared.formUnion(fullscreen.subtracting(previous))
            previous = fullscreen
            if let presented, !appeared.contains(presented.space) { self.presented = nil }
        }
    }

    struct PickerSource: Equatable {
        let window: NativeSpaceWindow
        let space: UInt64

        /// Read failure does not dismiss a witnessed picker. A fresh forward
        /// exclusion on both sides of the reverse read proves this pane left it.
        func departed(forward: () -> [UInt64]?, members: () -> [UInt32]?) -> Bool {
            guard let opening = forward(), !opening.contains(space),
                  let reverse = members(), !reverse.contains(window.number) else { return false }
            return forward() == opening
        }

        func departed() -> Bool {
            departed(forward: { NPReadWindowSpacesIncludingHidden(window.number) as? [UInt64] },
                     members: { NPReadCatalogSpaceWindowNumbers(space) as? [UInt32] })
        }
    }

    static func pane(_ frame: CGRect, on display: CGRect) -> Bool {
        let tolerance = 2.0
        return !frame.isEmpty && frame.width < display.width - tolerance &&
            abs(frame.minY - display.minY) <= tolerance && abs(frame.maxY - display.maxY) <= tolerance &&
            ((abs(frame.minX - display.minX) <= tolerance && frame.maxX < display.maxX) ||
             (abs(frame.maxX - display.maxX) <= tolerance && frame.minX > display.minX))
    }

    @MainActor static func pickerSource(on screen: DisplayObservation, home: UInt64, appeared: Set<UInt64>,
                                         kinds: [UInt64: Int], registered: [NativeSpaceWindow]) -> PickerSource? {
        guard !appeared.isEmpty, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let originals = registered.filter { $0.pid == pid }
        guard !originals.isEmpty, let image = try? OrdinaryProcessImage.read(pid) else { return nil }
        let display = CGRect(x: screen.frame.x, y: screen.frame.y, width: screen.frame.width, height: screen.frame.height)
        for window in originals where window.birth == image.launch {
            var number = window.number
            guard let visible = NPReadVisibleWindowDescriptions(&number, 1) as? [[String: Any]], visible.count == 1,
                  let row = visible.first, row[kCGWindowNumber as String] as? UInt32 == number,
                  row[kCGWindowOwnerPID as String] as? Int32 == pid, row[kCGWindowLayer as String] as? Int == 0,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  pane(frame, on: display),
                  let forward = NPReadWindowSpacesIncludingHidden(number) as? [UInt64], forward.count == 2,
                  let native = resolve(window: number, home: home, original: [home], forward: forward, source: true,
                                       managedKind: { kinds[$0] }, rawKind: { Int(NPReadCatalogSpaceType($0)) },
                                       members: { NPReadCatalogSpaceWindowNumbers($0) as? [UInt32] }),
                  appeared.contains(native), NPReadWindowSpacesIncludingHidden(number) as? [UInt64] == forward,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { continue }
            return PickerSource(window: window, space: native)
        }
        return nil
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
