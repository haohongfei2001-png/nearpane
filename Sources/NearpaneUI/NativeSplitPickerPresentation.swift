import AppKit
import CReadOnlySpaces
import NearpaneCore

extension NativeSplitMembership {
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
}
