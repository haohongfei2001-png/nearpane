import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DomainWorkspaceInteractionTests {
    @Test func nativeContentPressAndDragAdoptWithoutConsumingTheirEvents() throws {
        let fixture = WorkspaceInputFixture()
        defer { fixture.close() }
        try fixture.requireVisiblePanel()
        try fixture.click(fixture.outside)
        #expect(fixture.target.outside == 1 && !fixture.selection.manuallySelected)
        fixture.editor.string = "后台内容更新"
        try fixture.sendMouse(.mouseMoved, at: NSPoint(x: 70, y: 100))
        try fixture.sendMouse(.leftMouseDragged, at: NSPoint(x: 70, y: 120))
        #expect(!fixture.selection.manuallySelected)

        try fixture.click(fixture.inside)
        #expect(fixture.target.inside == 1 && fixture.selection.manuallySelected)
        #expect(!fixture.selection.presentAutomatically("music", favoriteIDs: ["files", "music"]))
        fixture.reset()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            try fixture.sendMouse(type, at: NSPoint(x: 170, y: 70))
        }
        #expect(fixture.drag.received == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        #expect(fixture.selection.manuallySelected)
        fixture.reset()
        fixture.observer.active = false // Covered by More or already removed.
        try fixture.click(fixture.inside)
        #expect(fixture.target.inside == 2 && !fixture.selection.manuallySelected)
    }

    @Test func aNativeEditorKeyAdoptsOnlyItsOwnWorkspace() throws {
        let fixture = WorkspaceInputFixture()
        defer { fixture.close() }
        fixture.panel.makeKey()
        #expect(fixture.panel.makeFirstResponder(fixture.editor))
        #expect(!fixture.selection.manuallySelected, "Programmatic focus alone is not content use.")
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.panel.windowNumber,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        NSApp.sendEvent(key)
        #expect(fixture.editor.string == "a" && fixture.selection.manuallySelected)
        fixture.reset()
        #expect(fixture.panel.makeFirstResponder(fixture.outsideEditor))
        NSApp.sendEvent(key)
        #expect(fixture.outsideEditor.string == "a" && !fixture.selection.manuallySelected)
    }

    @Test func nativeScrollMovementAdoptsWithoutChangingTheScrollReceiver() async throws {
        let fixture = WorkspaceInputFixture()
        defer { fixture.close() }
        // Native continuous scrolling uses a display-linked monitor. The
        // nonactivating test panel must belong to a real screen for that path.
        try fixture.requireVisiblePanel()
        fixture.editor.string = Array(repeating: "滚动中的正文", count: 80).joined(separator: "\n")
        fixture.editor.layoutManager?.ensureLayout(for: fixture.editor.textContainer!)
        fixture.editor.sizeToFit()
        fixture.panel.contentView?.layoutSubtreeIfNeeded()
        try #require(fixture.scroll.documentView === fixture.editor &&
            fixture.editor.frame.height > fixture.scroll.contentView.bounds.height + 80,
            "The laid-out text must provide an actual scrollable document before sending input")
        fixture.scroll.contentView.scroll(to: .zero)
        fixture.scroll.reflectScrolledClipView(fixture.scroll.contentView)
        let point = fixture.scroll.convert(NSPoint(x: 50, y: 35), to: nil)
        // The public mouse factory supplies AppKit's native window metadata.
        // A bare CG scroll event's under-mouse fields do not establish that
        // ownership when converted to NSEvent, even with a valid window number.
        let positioned = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
        let before = fixture.scroll.contentView.bounds.origin
        for (delta, phase, expected) in [(Int32(-40), Int64(1), NSEvent.Phase.began), (-40, 2, .changed), (0, 4, .ended)] {
            let payload = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
            payload.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            let cg = try #require(positioned.cgEvent?.copy())
            cg.type = .scrollWheel
            for field in [CGEventField.scrollWheelEventIsContinuous, .scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1] {
                cg.setIntegerValueField(field, value: payload.getIntegerValueField(field))
            }
            cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1,
                value: payload.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            let wheel = try fixture.positionedWheel(cg, at: point)
            try #require(wheel.window === fixture.panel && wheel.type == .scrollWheel,
                "The scroll fixture must have a real owning native window before testing adoption.")
            // Screen coordinates and a requested pixel delta can be quantized
            // differently by Quartz across macOS/display configurations.
            // Require the real native receiver, direction and touch phase;
            // the assertions below still require actual movement and adoption.
            let local = fixture.scroll.convert(wheel.locationInWindow, from: nil)
            try #require(fixture.scroll.bounds.contains(local))
            try #require(wheel.hasPreciseScrollingDeltas)
            try #require(delta == 0 ? wheel.scrollingDeltaY == 0 : wheel.scrollingDeltaY < 0)
            try #require(wheel.phase.contains(expected))
            NSApp.sendEvent(wheel)
            fixture.panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while fixture.scroll.contentView.bounds.origin == before, ContinuousClock.now < deadline {
            fixture.panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(15))
        }
        print("DOMAIN_SCROLL_NATIVE before=\(before) after=\(fixture.scroll.contentView.bounds.origin) " +
            "document=\(fixture.editor.frame.height) viewport=\(fixture.scroll.contentView.bounds.height)")
        #expect(fixture.scroll.contentView.bounds.origin != before)
        #expect(fixture.selection.manuallySelected)
    }
}

// The fixture sends individual phases on this thread. AppKit's concurrent
// tracker may wait inside the first send for a future event from that same
// thread. Use synchronous document scrolling for this in-process fixture.
@MainActor private final class WorkspaceInputEditor: NSTextView {
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
}

@MainActor private final class WorkspaceInputFixture {
    let panel: EdgePanel
    let selection = DualSurfaceSelection()
    let observer = DomainWorkspaceInteraction.ObserverView(frame: NSRect(x: 10, y: 10, width: 210, height: 220))
    let target = WorkspaceInputTarget()
    let inside = WorkspaceActionWitness()
    let outside = WorkspaceActionWitness()
    let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 130, height: 80))
    let editor = WorkspaceInputEditor(frame: NSRect(x: 0, y: 0, width: 130, height: 600))
    let outsideEditor = NSTextView(frame: NSRect(x: 260, y: 20, width: 130, height: 80))
    let drag = WorkspaceDragWitness(frame: NSRect(x: 160, y: 20, width: 50, height: 80))

    init() {
        _ = NSApplication.shared
        panel = EdgePanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 260))
        panel.contentView = root
        root.addSubview(observer)
        inside.frame = NSRect(x: 20, y: 160, width: 130, height: 32)
        inside.clicked = { [target] in target.useInside() }
        outside.frame = NSRect(x: 260, y: 160, width: 130, height: 32)
        outside.clicked = { [target] in target.useOutside() }
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        editor.isRichText = false
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        scroll.documentView = editor
        root.addSubview(inside); root.addSubview(outside)
        root.addSubview(scroll); root.addSubview(outsideEditor); root.addSubview(drag)
        observer.used = { [selection] in selection.adoptCurrentDomain("files") }
        observer.active = true
        reset()
        panel.center()
        panel.orderFront(nil)
        root.layoutSubtreeIfNeeded()
    }

    func requireVisiblePanel() throws {
        let screen = try #require(panel.screen, "Native pointer input requires a real screen")
        try #require(screen.visibleFrame.contains(panel.frame) && panel.isVisible)
    }

    func reset() {
        selection.closeDomain()
        selection.presentAutomatically("files", favoriteIDs: ["files", "music"])
    }
    func close() {
        observer.dismantle()
        panel.orderOut(nil)
        panel.close()
    }
    func click(_ view: NSView) throws {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let root = try #require(panel.contentView)
        let hit = try #require(root.hitTest(root.convert(point, from: nil)))
        try #require(hit === view || hit.isDescendant(of: view), "The click must hit the actual intended control.")
        // The monitor contract is event delivery, not NSButton's private
        // tracking loop, which can consult the physical mouse location or
        // discard synthetic up events on a different WindowServer build.
        // A native press/release receiver witnesses both events synchronously.
        try sendMouse(.leftMouseDown, at: point)
        try sendMouse(.leftMouseUp, at: point)
    }

    func positionedWheel(_ cg: CGEvent, at desired: NSPoint) throws -> NSEvent {
        let original = try #require(NSEvent(cgEvent: cg))
        try #require(original.window === panel)
        func matches(_ event: NSEvent) -> Bool {
            event.window === panel &&
                abs(event.locationInWindow.x - desired.x) <= 0.5 &&
                abs(event.locationInWindow.y - desired.y) <= 0.5
        }
        if matches(original) { return original }
        // Converting a synthesized CG event back to NSEvent can retain a
        // screen-origin translation on some AppKit versions. Calibrate only
        // the fixture's public CG position against the resulting public
        // window coordinates. Do not change the monitor or delivery path,
        // fake its window ownership, or post input to the system desktop.
        let base = cg.location
        let dx = desired.x - original.locationInWindow.x
        let dy = desired.y - original.locationInWindow.y
        for yDirection: CGFloat in [-1, 1] {
            let candidate = try #require(cg.copy())
            candidate.location = CGPoint(x: base.x + dx, y: base.y + yDirection * dy)
            let corrected = try #require(NSEvent(cgEvent: candidate))
            if matches(corrected) {
                print("DOMAIN_WHEEL_FIXTURE translated from=\(original.locationInWindow) to=\(corrected.locationInWindow)")
                return corrected
            }
        }
        try #require(matches(original), "Could not construct native wheel at \(desired), got \(original.locationInWindow), CG \(base).")
        return original
    }

    func sendMouse(_ type: NSEvent.EventType, at point: NSPoint) throws { NSApp.sendEvent(try event(type, at: point)) }
    private func event(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
}

@MainActor private final class WorkspaceInputTarget: NSObject {
    var inside = 0, outside = 0
    @objc func useInside() { inside += 1 }
    @objc func useOutside() { outside += 1 }
}

/// Witness a native click independently of NSButton's modal tracking. Real
/// product control behavior is covered separately by NativeActionButtonTests
/// and the native application workbench scenarios.
@MainActor private final class WorkspaceActionWitness: NSView {
    var clicked: (() -> Void)?
    private var pressed = false
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = false }
        guard pressed, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        clicked?()
    }
}

@MainActor private final class WorkspaceDragWitness: NSView {
    var received: [NSEvent.EventType] = []
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { received.append(event.type) }
    override func mouseDragged(with event: NSEvent) { received.append(event.type) }
    override func mouseUp(with event: NSEvent) { received.append(event.type) }
}
