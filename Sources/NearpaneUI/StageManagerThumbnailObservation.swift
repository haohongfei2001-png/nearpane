import AppKit

/// Public WindowServer geometry only. No screenshots, window titles, AX access,
/// input events or system preference changes are needed to leave thumbnails clear.
enum StageManagerThumbnailObservation {
    nonisolated static func read(menuBarScreenTop: CGFloat) -> [CGRect] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]] ?? []
        return rows.compactMap { row -> CGRect? in
            guard row[kCGWindowOwnerName as String] as? String == "WindowManager",
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let quartz = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  [quartz.minX, quartz.minY, quartz.width, quartz.height].allSatisfy(\.isFinite),
                  quartz.width > 0, quartz.height > 0 else { return nil }
            return CGRect(x: quartz.minX, y: menuBarScreenTop - quartz.maxY,
                          width: quartz.width, height: quartz.height)
        }.sorted { lhs, rhs in
            if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
            if lhs.minY != rhs.minY { return lhs.minY < rhs.minY }
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            return lhs.height < rhs.height
        }
    }
}
