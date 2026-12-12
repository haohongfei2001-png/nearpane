import AppKit

/// Public WindowServer geometry only. No screenshots, window titles, AX access,
/// input events or system preference changes are needed to leave thumbnails clear.
struct StageManagerThumbnailObservation {
    private var previous = [CGRect]()
    private var screens = [CGRect]()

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
        guard displays == screens, !previous.isEmpty, previous != frames else { return frames }
        let missing = previous.filter { !frames.contains($0) }
        return missing.isEmpty ? frames : (frames + missing).sorted(by: Self.precedes)
    }

    private nonisolated static func precedes(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
        if lhs.minY != rhs.minY { return lhs.minY < rhs.minY }
        if lhs.width != rhs.width { return lhs.width < rhs.width }
        return lhs.height < rhs.height
    }
}
