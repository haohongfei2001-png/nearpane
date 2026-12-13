import Foundation
import NearpaneCore

/// AppKit screen coordinates. WindowManager owns its thumbnails; only our
/// available viewport changes. Always supply the configured, unshortened band,
/// never the result of the previous layout or a transient content measurement.
enum StageManagerPanelPlacement {
    private static let clearance = CGFloat(DesktopWorkArea.avoidanceClearance)

    static func verticalBand(for desired: CGRect, in visible: CGRect, avoiding thumbnails: [CGRect],
                             anchor: PanelAnchor = .top, minimumHeight: CGFloat = 68) -> CGRect {
        guard valid(desired), valid(visible) else { return desired }
        let rails = obstacles(in: visible, thumbnails: thumbnails)
        guard !rails.isEmpty else { return desired }

        let minimum = min(desired.height, max(1, minimumHeight))
        func reference(_ rect: CGRect) -> CGFloat {
            switch anchor {
            case .top: rect.maxY
            case .bottom: rect.minY
            case .center: rect.midY
            }
        }
        let origin = reference(desired)
        func anchored(_ gaps: [CGRect]) -> CGRect? {
            for gap in gaps where gap.height >= minimum {
                switch anchor {
                case .top, .bottom:
                    if reference(gap) == origin { return gap }
                case .center:
                    let half = min(gap.maxY - origin, origin - gap.minY)
                    if half * 2 >= minimum {
                        return CGRect(x: desired.minX, y: origin - half, width: desired.width, height: half * 2)
                    }
                }
            }
            return nil
        }

        // Preserve the configured anchor, even if that costs visible rows.
        // Relax cosmetic clearance before sacrificing a complete hit target.
        let spaced = gaps(in: desired, rails: rails, clearance: clearance)
        if let band = anchored(spaced) { return band }
        let tight = gaps(in: desired, rails: rails, clearance: 0)
        if let band = anchored(tight) { return band }

        // Only an obstruction *at the anchor* can require a different slot.
        // Stay on the same edge, prefer the nearest usable gap, and restore
        // directly from the original settings when that obstruction goes away.
        for slots in [spaced, tight] {
            let usable = slots.filter { $0.height >= minimum }
            if let closest = usable.min(by: { abs(reference($0) - origin) < abs(reference($1) - origin) }) {
                return closest
            }
        }
        return tight.max { $0.height < $1.height }
            ?? CGRect(x: desired.minX, y: origin, width: desired.width, height: 0)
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

    private static func obstacles(in visible: CGRect, thumbnails: [CGRect]) -> [CGRect] {
        let quarter = visible.width / 4
        return thumbnails.compactMap { value -> CGRect? in
            guard valid(value), value.width <= quarter, value.height <= visible.height / 2,
                  visible.contains(CGPoint(x: value.midX, y: value.midY)) else { return nil }
            // An icon may extend past the physical edge. Its centre identifies
            // the display, but only the visible portion obstructs the panel.
            let clipped = value.intersection(visible)
            guard !clipped.isEmpty,
                  clipped.maxX <= visible.minX + quarter || clipped.minX >= visible.maxX - quarter else { return nil }
            return clipped
        }.sorted { $0.minY < $1.minY }
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width > 0 && rect.size.height > 0 && rect.maxX.isFinite && rect.maxY.isFinite
    }

    private static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX < b.maxX && a.maxX > b.minX && a.minY < b.maxY && a.maxY > b.minY
    }
}
