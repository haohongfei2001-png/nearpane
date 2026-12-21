import AppKit
import NearpaneCore

/// Shared by the fullscreen and minimized panels. The icon centre belongs
/// directly to the button. In its padding, travel distinguishes a drag from
/// a click without shrinking the button or intercepting its accessibility action.
@MainActor final class BoardDragGesture {
    var changed: ((_ screenTop: CGFloat, _ ended: Bool) -> Void)?
    var cancelled: (() -> Void)?
    var isTracking: Bool { press != nil }
    var isDragging: Bool { press?.dragging == true }

    private struct Press {
        let down: NSEvent
        let frame: CGRect
        let pointer: CGPoint
        var dragging = false
        var movedSideways = false
    }

    private var press: Press?
    private var consumesPress = false
    private var board = CGRect.null
    private var centres = [CGRect]()
    private let cursor = BoardDragCursor(frame: .zero)

    /// AppKit window coordinates, excluding the workspace and the gutter.
    /// The visible board can be taller than the keys, or a shorter scroller.
    func configure(board rect: CGRect?, buttons: Int, alignment: PanelAnchor = .top,
                   column: Bool = true, thickness: Double? = nil, in panel: NSWindow? = nil) {
        guard let rect, !rect.isEmpty, buttons > 0 else {
            board = .null
            centres = []
            cursor.removeFromSuperview()
            cancel()
            return
        }
        let grid = WorkbenchButtonGrid(count: buttons, horizontal: false,
            thickness: column ? WorkbenchViewport.columnWidth : (thickness ?? rect.width))
        let spare = max(0, rect.height - grid.height)
        let inset = alignment == .top ? 0 : (alignment == .center ? spare / 2 : spare)
        let top = rect.maxY - inset
        let left = rect.midX - grid.width / 2
        let regions = grid.frames.map { key -> CGRect in
            let x = left + key.x + key.width / 2 - 16
            if grid.height > rect.height {
                // Unknown scroll offset. Keep each icon lane native even
                // halfway between rows. Both outer strips remain draggable.
                return CGRect(x: x, y: rect.minY, width: 32, height: rect.height)
            }
            return CGRect(x: x, y: top - key.y - key.height / 2 - 16, width: 32, height: 32)
        }
        // Never replay a click against a different key after a layout change.
        // A running drag can resize an expanded workspace on every frame.
        if !isDragging, board != rect || centres != regions { cancel() }
        board = rect
        centres = regions
        cursor.install(in: panel, board: rect, excluding: regions)
    }

    /// A swallowed down must not leak its eventual up into a replacement UI.
    /// A fresh down always starts a new sequence, even after a lost release.
    func cancel() {
        let moved = isDragging
        press = nil
        if moved { cancelled?() }
    }

    private func accepts(_ point: CGPoint, in panel: NSWindow) -> Bool {
        guard board.contains(point), !centres.contains(where: { $0.contains(point) }) else { return false }
        if let root = panel.contentView {
            var target = root.hitTest(root.convert(point, from: nil))
            while let view = target {
                if view is PanelResizeGrip || view is NSTextView || view is NSTextField || view is NSScroller {
                    return false
                }
                target = view.superview
            }
        }
        return true
    }

    /// Call before super.sendEvent. Only the original down of an actual tap
    /// is deferred, then handed back to the same panel for native tracking.
    func receive(_ event: NSEvent, in panel: NSWindow, replay: (NSEvent) -> Void) -> Bool {
        switch event.type {
        case .leftMouseDown:
            cancel()
            consumesPress = false
            guard changed != nil, !panel.ignoresMouseEvents,
                  event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty,
                  accepts(event.locationInWindow, in: panel) else { return false }
            press = Press(down: event, frame: panel.frame,
                          pointer: panel.convertPoint(toScreen: event.locationInWindow))
            consumesPress = true
            return true
        case .leftMouseDragged, .leftMouseUp:
            guard consumesPress else { return false }
            let ended = event.type == .leftMouseUp
            if ended { consumesPress = false }
            guard var held = press, let changed, !panel.ignoresMouseEvents,
                  held.down.windowNumber == panel.windowNumber,
                  held.dragging || held.frame == panel.frame else { cancel(); return true }
            let pointer = panel.convertPoint(toScreen: event.locationInWindow)
            let dy = pointer.y - held.pointer.y
            if held.dragging || abs(dy) >= 4 {
                held.dragging = true
                press = ended ? nil : held
                changed(held.frame.maxY + dy, ended)
            } else if held.movedSideways || abs(pointer.x - held.pointer.x) >= 4 {
                // A sideways movement disqualifies a click, but the user can
                // still turn a diagonal start into vertical movement.
                held.movedSideways = true
                press = ended ? nil : held
            } else if ended {
                press = nil
                // The outer grip has no click action. Replaying a small wobble
                // there would start a second drag with a different threshold.
                if let root = panel.contentView,
                   root.hitTest(root.convert(held.down.locationInWindow, from: nil)) is PanelDragMargin {
                    return true
                }
                // AppKit sets currentEvent when dequeuing. Calling
                // super.sendEvent(down) directly here leaves SwiftUI
                // tracking a press while the current event is a release.
                // Take only our own event. Never redirect another window's
                // input or expose a release if the press was withdrawn.
                NSApp.postEvent(held.down, atStart: true)
                let mode = RunLoop.current.currentMode ?? .default
                guard let down = NSApp.nextEvent(matching: .leftMouseDown, until: .distantPast,
                                                 inMode: mode, dequeue: true) else { return true }
                // AppKit may rewrap NSEvent as it traverses the queue.
                guard down.windowNumber == held.down.windowNumber,
                      down.eventNumber == held.down.eventNumber,
                      down.timestamp == held.down.timestamp,
                      down.locationInWindow == held.down.locationInWindow else {
                    NSApp.postEvent(down, atStart: true)
                    return true
                }
                // A native button may consume the release in a nested
                // tracking loop during mouseDown. Queue it exactly once.
                NSApp.postEvent(event, atStart: true)
                replay(down)
            }
            return true
        case .keyDown where event.keyCode == 53 && press != nil:
            cancel()
            return true
        case .scrollWheel, .beginGesture, .magnify, .swipe, .rotate, .rightMouseDown, .otherMouseDown:
            cancel()
            return false
        default:
            return false
        }
    }
}

/// Cursor rectangles are scoped to this panel. No global cursor changes or
/// mouse tracking monitors, and the view itself never receives a mouse event.
private final class BoardDragCursor: NSView {
    private var exclusions = [CGRect]()

    func install(in panel: NSWindow?, board: CGRect, excluding centres: [CGRect]) {
        guard let root = panel?.contentView else { removeFromSuperview(); return }
        let rect = root.convert(board, from: nil)
        let local = centres.map { $0.offsetBy(dx: -board.minX, dy: -board.minY) }
        guard root !== superview || frame != rect || exclusions != local else { return }
        if root !== superview {
            removeFromSuperview()
            setAccessibilityElement(false)
            root.addSubview(self, positioned: .below, relativeTo: root.subviews.first { $0 is PanelDragMargin })
        }
        frame = rect
        exclusions = local
        panel?.invalidateCursorRects(for: self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resetCursorRects() {
        var pieces = [visibleRect]
        for protected in exclusions {
            pieces = pieces.flatMap { part -> [CGRect] in
                let cut = part.intersection(protected)
                guard !cut.isEmpty else { return [part] }
                return [
                    CGRect(x: part.minX, y: part.minY, width: part.width, height: cut.minY - part.minY),
                    CGRect(x: part.minX, y: cut.maxY, width: part.width, height: part.maxY - cut.maxY),
                    CGRect(x: part.minX, y: cut.minY, width: cut.minX - part.minX, height: cut.height),
                    CGRect(x: cut.maxX, y: cut.minY, width: part.maxX - cut.maxX, height: cut.height)
                ].filter { !$0.isEmpty }
            }
        }
        for piece in pieces where !piece.isEmpty { addCursorRect(piece, cursor: .openHand) }
    }
}
