import Foundation

/// Temporary viewport placement derived from the user's original frame each
/// time. The system owns its thumbnail rail; this function moves only our panel.
enum StageManagerPanelPlacement {
    static func frame(_ desired: CGRect, in visible: CGRect, avoiding thumbnails: [CGRect], horizontal: Bool) -> CGRect {
        guard valid(desired), valid(visible) else { return desired }
        let quarter = visible.width / 4
        let rails = thumbnails.compactMap { value -> CGRect? in
            guard valid(value), value.width <= quarter, value.height <= visible.height / 2,
                  visible.contains(CGPoint(x: value.midX, y: value.midY)) else { return nil }
            // Real system thumbnails can extend a few points beyond the edge.
            // Their centre identifies the screen; only the visible part blocks it.
            let clipped = value.intersection(visible)
            guard !clipped.isEmpty,
                  clipped.maxX <= visible.minX + quarter || clipped.minX >= visible.maxX - quarter else { return nil }
            return clipped
        }
        let obstacles = rails.map { $0.insetBy(dx: -8, dy: -8) }
        guard obstacles.contains(where: { overlaps(desired, $0) }) else { return desired }

        let xs = positions(desired.minX, length: desired.width, lower: visible.minX, upper: visible.maxX,
            edges: obstacles.map { ($0.minX, $0.maxX) })
        let ys = positions(desired.minY, length: desired.height, lower: visible.minY, upper: visible.maxY,
            edges: obstacles.map { ($0.minY, $0.maxY) })
        let alongEdge = horizontal
            ? xs.map { CGRect(x: $0, y: desired.minY, width: desired.width, height: desired.height) }
            : ys.map { CGRect(x: desired.minX, y: $0, width: desired.width, height: desired.height) }
        if let result = nearest(alongEdge, to: desired, in: visible, avoiding: obstacles) { return result }

        // A closest free translation lies at the original coordinate or an
        // obstacle/screen boundary on each axis. Keep both dimensions intact.
        let translated = xs.flatMap { x in
            ys.map { CGRect(x: x, y: $0, width: desired.width, height: desired.height) }
        }
        if let result = nearest(translated, to: desired, in: visible, avoiding: obstacles) { return result }

        // Only an otherwise unplaceable viewport may lose width. This is not a
        // content scale: callers retain the normal sizes of controls and text.
        guard desired.height <= visible.height else { return desired }
        let y = min(max(desired.minY, visible.minY), visible.maxY - desired.height)
        // A wide thumbnail elsewhere on this display must not narrow a
        // horizontal board. The obstacles already include the 8 pt clearance.
        let band = obstacles.filter { $0.maxY > y && $0.minY < y + desired.height }
        let left = band.filter { $0.midX < visible.midX }.map(\.maxX).max() ?? visible.minX
        let right = band.filter { $0.midX >= visible.midX }.map(\.minX).min() ?? visible.maxX
        guard right > left else { return desired }
        let width = min(desired.width, right - left)
        return CGRect(x: min(max(desired.minX, left), right - width), y: y, width: width, height: desired.height)
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width > 0 && rect.size.height > 0 && rect.maxX.isFinite && rect.maxY.isFinite
    }

    private static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX < b.maxX && a.maxX > b.minX && a.minY < b.maxY && a.maxY > b.minY
    }

    private static func positions(_ original: CGFloat, length: CGFloat, lower: CGFloat, upper: CGFloat,
                                  edges: [(CGFloat, CGFloat)]) -> [CGFloat] {
        guard length <= upper - lower else { return [] }
        let values = [original, lower, upper - length] + edges.flatMap { [$0.0 - length, $0.1] }
        return Set(values.map { min(max($0, lower), upper - length) }).sorted()
    }

    private static func nearest(_ candidates: [CGRect], to desired: CGRect, in visible: CGRect,
                                avoiding obstacles: [CGRect]) -> CGRect? {
        var result: CGRect?
        var distance = CGFloat.infinity
        for candidate in candidates where visible.contains(candidate) && !obstacles.contains(where: { overlaps(candidate, $0) }) {
            let dx = candidate.minX - desired.minX, dy = candidate.minY - desired.minY
            let score = dx * dx + dy * dy
            if result == nil || score < distance { result = candidate; distance = score }
        }
        return result
    }
}
