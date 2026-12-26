import AppKit
import NearpaneCore

/// AX work runs off the main thread. Only the mouse-down actually received by
/// a live resize grip belongs to us. A new press, including one in another app
/// after a lost mouse-up, immediately stops the exception.
final class PanelResizePointer: @unchecked Sendable {
    static let shared = PanelResizePointer()
    private let lock = NSLock()
    private var press: UInt32?

    func begin(_ number: UInt32) { lock.withLock { press = number } }
    func end(_ number: UInt32) {
        lock.withLock { if press == number { press = nil } }
    }
    func owns(_ number: UInt32) -> Bool { lock.withLock { press == number } }
    static var currentPress: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }
    static var otherDrag: Bool {
        let number = currentPress
        return CGEventSource.buttonState(.combinedSessionState, button: .left) &&
            (!shared.owns(number) || currentPress != number)
    }
}

/// The panel is borderless with a clear background. A hitTest in its NSView
/// tree alone can't retain a down over a transparent pixel or a gap between
/// cards. Give only the narrow drag margin a nonzero backing, including when
/// the SwiftUI material behind it is being replaced during a layout change.
@MainActor class PanelDragMargin: NSView {
    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.5, alpha: 0.012).setFill()
        dirtyRect.fill()
    }
}

/// A thin hit band inside the window. Use global pointer deltas:
/// the window origin itself follows the pointer on the right and top edges.
@MainActor final class PanelResizeGrip: PanelDragMargin {
    var changed: ((CGFloat, CGFloat, Bool) -> Void)?
    var activityChanged: ((Bool) -> Void)?
    private var edge = SurfaceEdge.right
    private var range: ClosedRange<Double> = 0...0
    private var thickness: Double = 0
    private var moved = false
    private var notebookEdge = false
    private var drag: (point: CGPoint, start: Double, press: UInt32)?
    private var pointerTracking: NSTrackingArea?
    private var hovered = false {
        didSet { if oldValue != hovered { needsDisplay = true } }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerTracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerTracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    func configure(size: CGSize, workspace: SurfaceRect?, edge: SurfaceEdge, thickness: Double,
                   range newRange: ClosedRange<Double>, enabled: Bool) {
        if self.edge != edge { cancelDrag() }
        self.edge = edge
        self.thickness = thickness
        range = newRange
        isHidden = !enabled && drag == nil
        let band = 5.0
        let next: CGRect
        if edge.isHorizontal, let workspace {
            // The vertical selector may extend beyond the content. Keep the
            // hit band on the moving workspace edge and off the selector.
            let y = size.height - workspace.y - (edge == .top ? workspace.height : band)
            next = CGRect(x: workspace.x, y: y, width: workspace.width, height: band)
        } else if edge.isHorizontal {
            next = CGRect(x: 0, y: edge == .top ? 0 : size.height - band, width: size.width, height: band)
        } else {
            next = CGRect(x: edge == .right ? 0 : size.width - band, y: 0, width: band, height: size.height)
        }
        if frame != next {
            frame = next
            window?.invalidateCursorRects(for: self)
        }
    }

    func configureNotebook(frame next: CGRect, height: Double, range: ClosedRange<Double>, fromBottom: Bool) {
        let direction: SurfaceEdge = fromBottom ? .top : .bottom
        if edge != direction { cancelDrag() }
        edge = direction
        notebookEdge = true
        thickness = height
        self.range = range
        isHidden = false
        if frame != next {
            frame = next
            window?.invalidateCursorRects(for: self)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // Only the paint changes. The hit band never expands into the editor.
        let ink = dragging ? NSColor.controlAccentColor : NSColor.labelColor
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        guard notebookEdge || dragging || highContrast || hovered else { return }
        ink.withAlphaComponent(dragging || highContrast ? 0.9 : hovered ? 0.63 : 0.26).setFill()
        let length: CGFloat = notebookEdge ? 16 : 26
        let size = edge.isHorizontal ? CGSize(width: length, height: 2) : CGSize(width: 2, height: length)
        let rect = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: edge.isHorizontal ? .resizeUpDown : .resizeLeftRight)
    }

    var dragging: Bool { drag != nil }
    func cancelDrag() {
        guard let drag else { return }
        PanelResizePointer.shared.end(drag.press)
        self.drag = nil
        needsDisplay = true
        activityChanged?(false)
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { hovered = false; cancelDrag() }
        super.viewWillMove(toWindow: newWindow)
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        moved = false
        let press = PanelResizePointer.currentPress
        drag = (window.convertPoint(toScreen: event.locationInWindow), thickness, press)
        needsDisplay = true
        PanelResizePointer.shared.begin(press)
        activityChanged?(true)
    }
    override func mouseDragged(with event: NSEvent) { update(event, ended: false) }
    override func mouseUp(with event: NSEvent) { update(event, ended: true) }
    private func update(_ event: NSEvent, ended: Bool) {
        guard let drag, let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let delta = edge.isHorizontal ? point.y - drag.point.y : point.x - drag.point.x
        let direction = edge == .right || edge == .top ? -1.0 : 1.0
        let value = min(range.upperBound, max(range.lowerBound, (drag.start + direction * delta).rounded()))
        if ended { cancelDrag() }
        if delta != 0 { moved = true }
        guard moved && (ended || value != thickness) else { return }
        changed?(value, drag.start, ended)
    }
}
