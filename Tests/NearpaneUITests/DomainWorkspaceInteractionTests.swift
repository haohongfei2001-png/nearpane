import AppKit
import CoreFoundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DomainWorkspaceInteractionTests {
    @Test func nativeContentPressAndDragAdoptWithoutConsumingTheirEvents() throws {
        let fixture = WorkspaceInputFixture()
        defer { fixture.close() }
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

    @Test func nativeScrollMovementAdoptsWithoutChangingTheScrollReceiver() throws {
        let fixture = WorkspaceInputFixture()
        defer { fixture.close() }
        fixture.editor.string = Array(repeating: "滚动中的正文", count: 80).joined(separator: "\n")
        fixture.editor.layoutManager?.ensureLayout(for: fixture.editor.textContainer!)
        fixture.scroll.contentView.scroll(to: .zero)
        fixture.scroll.reflectScrolledClipView(fixture.scroll.contentView)
        let point = fixture.scroll.convert(NSPoint(x: 50, y: 35), to: nil)
        let screen = fixture.panel.convertPoint(toScreen: point)
        let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
            wheelCount: 1, wheel1: -80, wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(fixture.panel.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(fixture.panel.windowNumber))
        let wheel = try #require(NSEvent(cgEvent: cg))
        try #require(wheel.window === fixture.panel && wheel.type == .scrollWheel,
            "The scroll fixture must have a real owning native window before testing adoption.")
        let before = fixture.scroll.contentView.bounds.origin
        NSApp.sendEvent(wheel)
        fixture.panel.contentView?.layoutSubtreeIfNeeded()
        #expect(fixture.scroll.contentView.bounds.origin != before)
        #expect(fixture.selection.manuallySelected)
    }
}

@MainActor private final class WorkspaceInputFixture {
    let panel: EdgePanel
    let selection = DualSurfaceSelection()
    let observer = DomainWorkspaceInteraction.ObserverView(frame: NSRect(x: 10, y: 10, width: 210, height: 220))
    let target = WorkspaceInputTarget()
    let inside = NSButton(title: "内容操作", target: nil, action: nil)
    let outside = NSButton(title: "工作板之外", target: nil, action: nil)
    let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 130, height: 80))
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 130, height: 600))
    let outsideEditor = NSTextView(frame: NSRect(x: 260, y: 20, width: 130, height: 80))
    let drag = WorkspaceDragWitness(frame: NSRect(x: 160, y: 20, width: 50, height: 80))

    init() {
        _ = NSApplication.shared
        panel = EdgePanel(contentRect: NSRect(x: 10_000, y: 10_000, width: 420, height: 260),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 260))
        panel.contentView = root
        root.addSubview(observer)
        inside.frame = NSRect(x: 20, y: 160, width: 130, height: 32)
        inside.target = target; inside.action = #selector(WorkspaceInputTarget.useInside)
        outside.frame = NSRect(x: 260, y: 160, width: 130, height: 32)
        outside.target = target; outside.action = #selector(WorkspaceInputTarget.useOutside)
        editor.isRichText = false
        editor.isVerticallyResizable = true
        scroll.documentView = editor
        root.addSubview(inside); root.addSubview(outside)
        root.addSubview(scroll); root.addSubview(outsideEditor); root.addSubview(drag)
        observer.used = { [selection] in selection.adoptCurrentDomain("files") }
        observer.active = true
        reset()
        panel.orderFront(nil)
        root.layoutSubtreeIfNeeded()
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
        let down = try event(.leftMouseDown, at: point), up = try event(.leftMouseUp, at: point)
        // AppKit's postEvent stops the current CFRunLoop. Give the native
        // event queue its own turn so it cannot stop Swift Testing's async main.
        try #require(Thread.isMainThread)
        var dispatched = false
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated {
                defer { CFRunLoopStop(CFRunLoopGetMain()) }
                NSApp.postEvent(up, atStart: true)
                NSApp.postEvent(down, atStart: true)
                while let next = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date(), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(next)
                }
                dispatched = true
            }
        }
        CFRunLoopRunInMode(.defaultMode, 1, false)
        try #require(dispatched, "Native mouse dispatch must finish inside its own run-loop turn")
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

@MainActor private final class WorkspaceDragWitness: NSView {
    var received: [NSEvent.EventType] = []
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { received.append(event.type) }
    override func mouseDragged(with event: NSEvent) { received.append(event.type) }
    override func mouseUp(with event: NSEvent) { received.append(event.type) }
}
