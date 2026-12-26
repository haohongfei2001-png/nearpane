import AppKit
import NearpaneCore

/// A per-display vertical travel range. Selection never changes the reference
/// used to interpret a stored fraction. Screen coordinates increase upwards.
struct FullscreenColumn {
    let side: SurfaceEdge
    let bounds: CGRect
    let travel: CGFloat
    let workspaceWidth: CGFloat
    let defaultFraction: CGFloat
    let railHeight: CGFloat
    let railWidth: CGFloat

    static func reservedButtonCount(visible: Int, selectorIDs: [String]) -> Int {
        // Reserve travel, not a visible placeholder. Starting or pausing audio
        // cannot move the camera under the pointer during a capture session.
        guard selectorIDs.contains(BuiltinCatalog.screenshots) else { return visible }
        return max(3, visible)
    }

    init?(screen: ScreenGeometry, settings: DisplaySettings, buttons: Int, obstacles: [SurfaceRect],
          musicOnly: Bool = false) {
        guard buttons > 0 || musicOnly, settings.fullscreenTools.enabled else { return nil }
        let safe = screen.visibleFrame
        let inset = FullscreenRailMetrics.edgeInset
        let usable = CGRect(x: safe.x, y: safe.y, width: safe.width, height: safe.height).insetBy(dx: inset, dy: inset)
        guard usable.width > WorkbenchViewport.columnInset, usable.height >= WorkbenchViewport.columnWidth else { return nil }
        let corner = settings.fullscreenTools.corner
        let edge = settings.edge ?? .right
        let left = edge == .left || (edge.isHorizontal && (corner == .topLeft || corner == .bottomLeft))
        let top = edge == .top || (!edge.isHorizontal && (corner == .topLeft || corner == .topRight))
        side = left ? .left : .right
        defaultFraction = top ? 0 : 1
        let length = WorkbenchVisualPolicy.width(in: safe.width, settings: settings)
        railWidth = WorkbenchButtonGrid(count: buttons, horizontal: false, thickness: length).height
        let insetForKeys = musicOnly ? 0 : railWidth + DualSurfacePolicy.boardGap
        let width = min(usable.width, WorkbenchVisualPolicy.width(in: safe.width, settings: settings) + insetForKeys)
        workspaceWidth = width - insetForKeys
        let strip = CGRect(x: left ? usable.minX : usable.maxX - width, y: usable.minY, width: width, height: usable.height)
        // Probe the *expanded* width even when collapsed. Opening the board
        // beside a notch/control must not shift the button the user just hit.
        var ranges = [strip]
        for obstacle in obstacles {
            let rect = CGRect(x: obstacle.x, y: obstacle.y, width: obstacle.width, height: obstacle.height)
            guard !rect.isEmpty else { continue }
            ranges = ranges.flatMap { band -> [CGRect] in
                guard band.intersects(rect) else { return [band] }
                return [
                    CGRect(x: band.minX, y: band.minY, width: width, height: max(0, rect.minY - band.minY)),
                    CGRect(x: band.minX, y: rect.maxY, width: width, height: max(0, band.maxY - rect.maxY))
                ].filter { $0.height >= WorkbenchViewport.columnWidth }
            }
        }
        guard let best = ranges.max(by: { $0.height < $1.height }) else { return nil }
        bounds = best
        railHeight = buttons == 0 ? 0 : WorkbenchButtonGrid.railLength(available: best.height,
            manual: settings.notebookHeight)
        travel = max(0, best.height - (buttons == 0 ? settings.preferredNotebookHeight : railHeight))
    }

    /// Automatic placement only. Unlike screen cutouts, application controls
    /// are soft obstacles: never hide the strip or restrict the user's drag.
    /// A saved position is an aim point on the *whole* travel, not on the gap
    /// left over by whichever app happened to be in front at save time.
    func automaticFraction(preferred: Double?, controls: [SurfaceRect], previous: Double? = nil,
                           occupiedHeight: CGFloat? = nil) -> CGFloat {
        guard travel > 0, railHeight > 0 else { return defaultFraction }
        let height = min(bounds.height, max(railHeight, occupiedHeight ?? 0))
        let minTop = max(bounds.minY + height, bounds.maxY - travel)
        let maxTop = bounds.maxY
        let topInset = min(76, (maxTop - minTop) * 0.24)
        let bottomInset = min(60, (maxTop - minTop) * 0.20)
        let preferredY = preferred.map { top($0) }
            ?? (defaultFraction == 0 ? maxTop - topInset : minTop + bottomInset)
        let aim = min(maxTop, max(minTop, preferredY.rounded()))
        let width = min(bounds.width, railWidth)
        let strip = CGRect(x: side == .left ? bounds.minX : bounds.maxX - width, y: bounds.minY,
                           width: width, height: bounds.height)
        var blocked: [CGRect] = []
        var candidates = [aim, maxTop, minTop]
        for control in controls {
            guard control.geometry.isValid else { continue }
            let overlap = strip.intersection(CGRect(x: control.x, y: control.y,
                                                    width: control.width, height: control.height))
            guard !overlap.isNull, !overlap.isEmpty else { continue }
            blocked.append(overlap)
            // Each legal interval ends at an obstacle edge. Include both
            // sides even when a bottom toolbar is adjacent to a floating one.
            candidates += [floor(overlap.minY), ceil(overlap.maxY + height)]
        }
        func obstruction(_ y: CGFloat) -> CGFloat {
            let box = CGRect(x: strip.minX, y: y - height, width: strip.width, height: height)
            return blocked.reduce(0) { total, rect in
                let hit = box.intersection(rect)
                return total + (hit.isNull ? 0 : hit.width * hit.height)
            }
        }
        // Once an unobstructed spot is found, removing transient controls must
        // not pull the target back out from under a returning pointer.
        if let previous, top(previous) >= minTop, obstruction(top(previous)) == 0 { return previous }
        var best = aim
        var least = obstruction(aim)
        for y in candidates where y >= minTop && y <= maxTop {
            let score = obstruction(y)
            if score < least || (score == least && (abs(y - aim), -y) < (abs(best - aim), -best)) {
                least = score
                best = y
            }
        }
        return min(1, max(0, (maxTop - best) / travel))
    }

    func fraction(at top: CGFloat) -> CGFloat {
        guard travel > 0 else { return defaultFraction }
        let offset = bounds.maxY - top
        if offset <= 8 { return 0 }
        if offset >= travel - 8 { return 1 }
        return offset / travel
    }

    func top(_ fraction: Double?) -> CGFloat {
        let value = fraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? defaultFraction
        return bounds.maxY - (value * travel).rounded()
    }

    func viewport(at fraction: Double?) -> WorkbenchViewport {
        .init(width: workspaceWidth, height: railHeight > 0 ? railHeight : top(fraction) - bounds.minY, column: side)
    }

    func frame(for layout: DualSurfaceLayout, at fraction: Double?) -> CGRect {
        .init(x: side == .left ? bounds.minX : bounds.maxX - layout.width,
              y: top(fraction) - layout.height, width: layout.width, height: layout.height)
    }
}

/// Native cursor strip for the outer rim. BoardDragGesture also handles
/// whitespace between controls without intercepting scrolling or text edits.
@MainActor final class ColumnDragMargin: PanelDragMargin {
    var changed: ((CGFloat, Bool) -> Void)?
    private var origin: (top: CGFloat, pointer: CGFloat)?
    private var moved = false
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        moved = false
        origin = (window.frame.maxY, window.convertPoint(toScreen: event.locationInWindow).y)
    }
    override func mouseDragged(with event: NSEvent) { move(event, ended: false) }
    override func mouseUp(with event: NSEvent) { move(event, ended: true) }
    private func move(_ event: NSEvent, ended: Bool) {
        guard let window, let origin else { return }
        if ended { self.origin = nil }
        let delta = window.convertPoint(toScreen: event.locationInWindow).y - origin.pointer
        if abs(delta) >= BoardDragGesture.minimumTravel { moved = true }
        // Returning exactly to the starting point must still finish the drag,
        // otherwise a transient fraction masks future position preferences.
        if moved { changed?(origin.top + delta, ended) }
    }
    func cancel() { origin = nil }
}
