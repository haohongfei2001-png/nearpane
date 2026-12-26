import AppKit

/// Public WindowServer geometry only. No screenshots, window titles, AX access,
/// input events or system preference changes are needed to leave thumbnails clear.
struct StageManagerThumbnailObservation {
    private var previous = [CGRect]()
    private var screens = [CGRect]()
    private var reserved = [CGRect]()

    /// Give each WindowManager thumbnail room to magnify under the pointer.
    /// Consume a slot only once and never inherit one from a moved display.
    mutating func placementFrames(_ frames: [CGRect], on displays: [CGRect]) -> [CGRect] {
        var unused = reserved
        let next = frames.map { frame -> CGRect in
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            guard let display = displays.first(where: { $0.contains(centre) }),
                  frame.width <= display.width / 4, frame.height <= display.height / 2,
                  frame.maxX <= display.minX + display.width / 4 ||
                  frame.minX >= display.maxX - display.width / 4 else { return frame }
            let clipped = frame.intersection(display)
            if screens.contains(display), let i = unused.indices.first(where: {
                let slot = unused[$0]
                return slot.contains(clipped) && slot.width - clipped.width <= 64
                    && slot.height - clipped.height <= 64
            }) {
                return unused.remove(at: i)
            }
            let quarter = display.width / 4
            let side = CGRect(x: centre.x > display.midX ? display.maxX - quarter : display.minX,
                              y: display.minY, width: quarter, height: display.height)
            let pad = min(16, max(0, (display.height / 2 - frame.height) / 2))
            return clipped.insetBy(dx: -16, dy: -pad).intersection(side)
        }.sorted(by: Self.precedes)
        let settled = coalesced(next, on: displays)
        reserved = settled
        return settled
    }

    nonisolated static func read(menuBarScreenTop: CGFloat) -> [CGRect]? {
        // A failed WindowServer read is not evidence of an empty edge.
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]] else { return nil }
        return frames(in: rows, menuBarScreenTop: menuBarScreenTop)
    }

    nonisolated static func frames(in rows: [[String: Any]], menuBarScreenTop: CGFloat) -> [CGRect] {
        rows.compactMap { row -> CGRect? in
            guard row[kCGWindowOwnerName as String] as? String == "WindowManager",
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let quartz = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  [quartz.minX, quartz.maxY, quartz.width, quartz.height].allSatisfy(\.isFinite),
                  quartz.size.width > 0, quartz.size.height > 0 else { return nil }
            return CGRect(x: quartz.minX, y: menuBarScreenTop - quartz.maxY,
                          width: quartz.width, height: quartz.height)
        }.sorted(by: precedes)
    }

    /// During a stage switch the outgoing thumbnails can disappear one read
    /// before their replacements arrive. Respect new obstacles immediately;
    /// release missing ones after a second observation on the same displays.
    /// Retain only the last raw read so old obstructions never accumulate.
    mutating func coalesced(_ frames: [CGRect], on displays: [CGRect]) -> [CGRect] {
        defer { previous = frames; screens = displays }
        guard !previous.isEmpty, previous != frames else { return frames }
        // Display enumeration can change during a stage switch. Releasing
        // every rail at once lets a panel jump over thumbnails on the
        // unchanged screen. Never carry stale geometry onto a moved display.
        let unchanged = displays.filter { screens.contains($0) }
        let missing = previous.filter { old in
            !frames.contains(old) && unchanged.contains { screen in
                screen.contains(CGPoint(x: old.midX, y: old.midY))
            }
        }
        return missing.isEmpty ? frames : (frames + missing).sorted(by: Self.precedes)
    }

    private nonisolated static func precedes(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
        if lhs.minY != rhs.minY { return lhs.minY < rhs.minY }
        if lhs.width != rhs.width { return lhs.width < rhs.width }
        return lhs.height < rhs.height
    }
}
