import Foundation
import NearpaneCore

/// AppKit screen coordinates. WindowManager owns its thumbnails; only our
/// available viewport changes. Always supply the configured, unshortened band,
/// never the result of the previous layout or a transient content measurement.
enum StageManagerPanelPlacement {
    private static let clearance = CGFloat(DesktopWorkArea.avoidanceClearance)

    /// Try the original anchor with the complete avoidance gap. Callers can
    /// try a narrower viewport before choosing another usable edge slot.
    static func anchoredVerticalBand(for desired: CGRect, in visible: CGRect, avoiding thumbnails: [CGRect],
                                     anchor: PanelAnchor = .top, minimumHeight: CGFloat = 68) -> CGRect? {
        guard valid(desired), valid(visible), desired.height >= max(1, minimumHeight) else { return nil }
        let rails = obstacles(in: visible, thumbnails: thumbnails)
        return anchoredBand(in: gaps(in: desired, rails: rails, clearance: clearance),
                            for: desired, anchor: anchor, minimumHeight: minimumHeight)
    }

    static func verticalBand(for desired: CGRect, in visible: CGRect, avoiding thumbnails: [CGRect],
                             anchor: PanelAnchor = .top, minimumHeight: CGFloat = 68) -> CGRect {
        guard valid(desired), valid(visible) else { return desired }
        let rails = obstacles(in: visible, thumbnails: thumbnails)
        guard !rails.isEmpty else { return desired }

        let minimum = min(desired.height, max(1, minimumHeight))
        let origin = reference(desired, anchor: anchor)

        // Clearance is part of the usable geometry, not cosmetic padding.
        // A target that only fits with zero clearance is not an available slot.
        let spaced = gaps(in: desired, rails: rails, clearance: clearance)
        if let band = anchoredBand(in: spaced, for: desired, anchor: anchor, minimumHeight: minimumHeight) { return band }

        // Only an obstruction *at the anchor* can require a different slot.
        // Stay on the same edge, prefer the nearest usable gap, and restore
        // directly from the original settings when that obstruction goes away.
        let usable = spaced.filter { $0.height >= minimum }
        if let closest = usable.min(by: {
            abs(reference($0, anchor: anchor) - origin) < abs(reference($1, anchor: anchor) - origin)
        }) {
            return closest
        }
        return spaced.max { $0.height < $1.height }
            ?? CGRect(x: desired.minX, y: origin, width: desired.width, height: 0)
    }

    /// Manual placement can reach both sides of a thumbnail. Keep the same
    /// clearance as automatic placement, without locking the rail to one gap.
    static func verticalSlots(for desired: CGRect, in visible: CGRect, avoiding thumbnails: [CGRect],
                              minimumHeight: CGFloat) -> [CGRect] {
        guard valid(desired), valid(visible), minimumHeight > 0 else { return [] }
        return gaps(in: desired, rails: obstacles(in: visible, thumbnails: thumbnails), clearance: clearance)
            .filter { $0.height >= minimumHeight }
    }

    /// A horizontal board keeps its configured thickness and edge. Only
    /// thumbnails crossing that strip can reduce the available horizontal span.
    static func availableWidth(for desired: CGRect, in visible: CGRect, avoiding thumbnails: [CGRect]) -> CGRect {
        guard valid(desired), valid(visible) else { return desired }
        var left = desired.minX, right = desired.maxX
        for rail in obstacles(in: visible, thumbnails: thumbnails) {
            let padded = rail.insetBy(dx: -clearance, dy: -clearance)
            guard overlaps(padded, desired) else { continue }
            if rail.midX < visible.midX { left = max(left, padded.maxX) }
            else { right = min(right, padded.minX) }
        }
        return CGRect(x: min(left, desired.maxX), y: desired.minY,
                      width: max(0, right - left), height: desired.height)
    }

    private static func reference(_ rect: CGRect, anchor: PanelAnchor) -> CGFloat {
        switch anchor {
        case .top: rect.maxY
        case .bottom: rect.minY
        case .center: rect.midY
        }
    }

    private static func anchoredBand(in gaps: [CGRect], for desired: CGRect, anchor: PanelAnchor,
                                     minimumHeight: CGFloat) -> CGRect? {
        let minimum = min(desired.height, max(1, minimumHeight))
        let origin = reference(desired, anchor: anchor)
        for gap in gaps where gap.height >= minimum {
            switch anchor {
            case .top, .bottom:
                if reference(gap, anchor: anchor) == origin { return gap }
            case .center:
                let half = min(gap.maxY - origin, origin - gap.minY)
                if half * 2 >= minimum {
                    return CGRect(x: desired.minX, y: origin - half, width: desired.width, height: half * 2)
                }
            }
        }
        return nil
    }

    private static func gaps(in desired: CGRect, rails: [CGRect], clearance: CGFloat) -> [CGRect] {
        var bottom = desired.minY, result = [CGRect]()
        func append(upTo top: CGFloat) {
            guard top > bottom else { return }
            result.append(CGRect(x: desired.minX, y: bottom, width: desired.width, height: top - bottom))
        }
        // Overlapping icon and thumbnail frames are parts of one obstruction.
        // Merge their occupied spans. Counting rows would charge each twice.
        for rail in rails {
            let expanded = rail.insetBy(dx: -clearance, dy: -clearance)
            guard overlaps(expanded, desired) else { continue }
            append(upTo: expanded.minY)
            bottom = max(bottom, expanded.maxY)
        }
        append(upTo: desired.maxY)
        return result
    }

    static let hoverMargin: CGFloat = 16

    private static func obstacles(in visible: CGRect, thumbnails: [CGRect]) -> [CGRect] {
        thumbnails.compactMap { thumbnail($0, in: visible, padding: hoverMargin) }.sorted { $0.minY < $1.minY }
    }

    /// New windows must fit the edge region. A previously accepted slot can
    /// include the reserved hover margin, even on the smallest display.
    static func thumbnail(_ value: CGRect, in visible: CGRect, padding: CGFloat = 0) -> CGRect? {
        let quarter = visible.width / 4
        guard valid(value), value.width <= quarter + 2 * padding, value.height <= visible.height / 2 + 2 * padding,
              visible.contains(CGPoint(x: value.midX, y: value.midY)) else { return nil }
        // An icon may extend past the physical edge. Its centre identifies
        // the display, but only the visible portion obstructs the panel.
        let clipped = value.intersection(visible)
        guard !clipped.isEmpty,
              clipped.maxX <= visible.minX + quarter + padding ||
              clipped.minX >= visible.maxX - quarter - padding else { return nil }
        return clipped
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width > 0 && rect.size.height > 0 && rect.maxX.isFinite && rect.maxY.isFinite
    }

    private static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX < b.maxX && a.maxX > b.minX && a.minY < b.maxY && a.maxY > b.minY
    }
}
