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
        let insetForKeys = musicOnly ? 0 : WorkbenchViewport.columnInset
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
        let selector = DualSurfacePolicy.buttonBoardExtent(itemCount: buttons, horizontal: false,
            showsOverflow: false, thickness: WorkbenchViewport.columnWidth)
        travel = max(0, best.height - max(selector, 144))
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
        .init(width: workspaceWidth, height: top(fraction) - bounds.minY, column: side)
    }

    func frame(for layout: DualSurfaceLayout, at fraction: Double?) -> CGRect {
        .init(x: side == .left ? bounds.minX : bounds.maxX - layout.width,
              y: top(fraction) - layout.height, width: layout.width, height: layout.height)
    }
}

/// Only the screen-facing padding is draggable. The button rectangles and
/// inner vertical scrolling remain untouched, including in a short viewport.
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
        if delta != 0 { moved = true }
        // Returning exactly to the starting point must still finish the drag,
        // otherwise a transient fraction masks future position preferences.
        if moved { changed?(origin.top + delta, ended) }
    }
    func cancel() { origin = nil }
}
