import AppKit
import NearpaneCore

/// Shared by the fullscreen and minimized panels. The icon centre belongs
/// directly to the button. In its padding, travel distinguishes a drag from
/// a click without shrinking the button or intercepting its accessibility action.
@MainActor final class BoardDragGesture {
    static let minimumTravel: CGFloat = 4
    var changed: ((_ screenTop: CGFloat, _ ended: Bool) -> Void)?
    var cancelled: (() -> Void)?
    var isTracking: Bool { press != nil }
    var isDragging: Bool { press?.dragging == true }

    weak var wheelTarget: SelectorWheel.Anchor?

    private func stepSelector(_ event: NSEvent, in panel: NSWindow) -> Bool {
        guard !event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty, event.phase.isEmpty,
              event.modifierFlags.intersection([.control, .option, .command]).isEmpty,
              let target = wheelTarget, target.window === panel, !target.isHiddenOrHasHiddenAncestor,
              let scroll = target.enclosingScrollView, let document = scroll.documentView else { return false }
        let clip = scroll.contentView
        let point = event.window == nil ? panel.convertPoint(fromScreen: event.locationInWindow) : event.locationInWindow
        guard clip.visibleRect.contains(clip.convert(point, from: nil)) else { return false }
        let vertical = target.vertical
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        let limit = vertical ? document.frame.height - clip.bounds.height : document.frame.width - clip.bounds.width
        guard delta != 0, limit > 0 else { return false }
        var origin = clip.bounds.origin
        let step = WorkbenchButtonGrid.railPitch
        let index = ((vertical ? origin.y : origin.x) / step).rounded()
        let next = min(limit, max(0, (index + (delta < 0 ? 1 : -1)) * step))
        if vertical { origin.y = next } else { origin.x = next }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
        return true
    }

    private struct Press {
        let windowNumber: Int
        let tap: (@MainActor (CGPoint) -> Void)?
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
    func configure(board rect: CGRect?, buttons: Int, captureIndex: Int? = nil,
                   liveVoiceIndex: Int? = nil, firstVisible: Int = 0, alignment: PanelAnchor = .top,
                   column: Bool = true, thickness: Double? = nil, transposedLength: Double? = nil,
                   collapseButton: CGRect? = nil, in panel: NSWindow? = nil) {
        guard let rect, !rect.isEmpty, buttons > 0 else {
            board = .null
            centres = []
            cursor.removeFromSuperview()
            cancel()
            return
        }
        let slots = SelectorSlots(entries: buttons, length: column ? rect.height : rect.width, firstVisible: firstVisible)
        let voice = slots.voice(liveVoiceIndex)
        let grid = WorkbenchButtonGrid(count: captureIndex == nil ? buttons : slots.count, horizontal: false,
            thickness: column ? WorkbenchViewport.columnWidth : (thickness ?? rect.width),
            captureIndex: captureIndex.map { slots.camera($0) },
            transposedLength: transposedLength, railViewportHeight: column ? rect.height : nil)
        let spare = max(0, rect.height - grid.height)
        let inset = alignment == .top ? 0 : (alignment == .center ? spare / 2 : spare)
        let top = rect.maxY - inset
        let left = rect.midX - grid.width / 2
        let modes = grid.captureSlots(reserving: voice)
        let occupied = grid.frames.indices.filter { grid.captureSlot == nil || $0 == voice || modes.contains($0) }
        var regions = occupied.map { index -> CGRect in
            let key = grid.frames[index]
            let x = left + key.x + key.width / 2 - 16
            if grid.width > rect.width {
                return CGRect(x: rect.minX, y: top - key.y - key.height / 2 - 16, width: rect.width, height: 32)
            }
            if grid.height > rect.height {
                // Unknown scroll offset. Keep each icon lane native even
                // halfway between rows. Both outer strips remain draggable.
                return CGRect(x: x, y: rect.minY, width: 32, height: rect.height)
            }
            return CGRect(x: x, y: top - key.y - key.height / 2 - 16, width: 32, height: 32)
        }
        if let collapseButton, collapseButton.intersects(rect) {
            // Part of the native gutter button sits on the draggable rim.
            regions.append(collapseButton.intersection(rect))
        }
        // Never complete a click against a different key after a layout change.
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

    /// Claim only the rim and whitespace. An icon-centre press always
    /// continues through the original native event route.
    func receive(_ event: NSEvent, in panel: NSWindow) -> Bool {
        switch event.type {
        case .leftMouseDown:
            cancel()
            consumesPress = false
            guard changed != nil, !panel.ignoresMouseEvents,
                  event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty,
                  accepts(event.locationInWindow, in: panel) else { return false }
            press = Press(windowNumber: panel.windowNumber,
                          tap: BoardKeyTarget.tap(at: event.locationInWindow, in: panel),
                          frame: panel.frame,
                          pointer: panel.convertPoint(toScreen: event.locationInWindow))
            consumesPress = true
            return true
        case .leftMouseDragged, .leftMouseUp:
            guard consumesPress else { return false }
            let ended = event.type == .leftMouseUp
            if ended { consumesPress = false }
            guard var held = press, let changed, !panel.ignoresMouseEvents,
                  held.windowNumber == panel.windowNumber,
                  held.dragging || held.frame == panel.frame else { cancel(); return true }
            let pointer = panel.convertPoint(toScreen: event.locationInWindow)
            let dy = pointer.y - held.pointer.y
            if held.dragging || abs(dy) >= Self.minimumTravel {
                held.dragging = true
                press = ended ? nil : held
                changed(held.frame.maxY + dy, ended)
            } else if held.movedSideways || abs(pointer.x - held.pointer.x) >= Self.minimumTravel {
                // A sideways movement disqualifies a click, but the user can
                // still turn a diagonal start into vertical movement.
                held.movedSideways = true
                press = ended ? nil : held
            } else if ended {
                press = nil
                held.tap?(event.locationInWindow)
            }
            return true
        case .keyDown where event.keyCode == 53 && press != nil:
            cancel()
            return true
        case .scrollWheel:
            cancel()
            return stepSelector(event, in: panel)
        case .beginGesture, .magnify, .swipe, .rotate, .rightMouseDown, .otherMouseDown:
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
