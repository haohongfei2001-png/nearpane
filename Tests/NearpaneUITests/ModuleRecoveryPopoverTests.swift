import AppKit
import NearpaneCore
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct ModuleRecoveryPopoverTests {
    @Test func oneNativeClickReachesTheNextTargetAndDismissesRecovery() async throws {
        _ = NSApplication.shared
        let panel = EdgePanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 220))
        panel.contentView = root
        let anchor = ModuleRecoveryPopover<Text>.Anchor(frame: NSRect(x: 280, y: 100, width: 120, height: 100))
        let witness = RecoveryClickWitness(frame: NSRect(x: 290, y: 110, width: 90, height: 36))
        root.addSubview(anchor)
        root.addSubview(witness)
        panel.center()
        panel.orderFront(nil)
        defer { anchor.dismantle(); panel.orderOut(nil); panel.close() }
        let screen = try #require(panel.screen)
        try #require(panel.isVisible && screen.visibleFrame.contains(panel.frame))
        var dismissed: [String] = []
        func open(_ id: String) async throws {
            anchor.update(id: id, edge: .right,
                content: AnyView(Text("模块恢复提示").frame(width: 160, height: 56)),
                dismiss: { dismissed.append($0) })
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while !anchor.isPresenting && ContinuousClock.now < deadline {
                root.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(anchor.isPresenting, "The native recovery notice must actually be presented.")
        }
        func click(_ point: NSPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
                try #require(event.window === panel)
                NSApp.sendEvent(event)
            }
        }
        func expectDismissed(_ id: String) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while anchor.isPresenting && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!anchor.isPresenting)
            #expect(dismissed.last == id)
        }
        // This fixture verifies native dispatch independently of SwiftUI's
        // private button tracking loop. It never posts events to the desktop.
        try await open("music")
        let point = witness.convert(NSPoint(x: witness.bounds.midX, y: witness.bounds.midY), to: nil)
        try #require(root.hitTest(root.convert(point, from: nil)) === witness)
        try click(point)
        try await expectDismissed("music")
        #expect(witness.received == [.leftMouseDown, .leftMouseUp])
        #expect(witness.clicks == 1)
        // Clicking blank space closes only the notice, not a domain.
        try await open("capture")
        try click(NSPoint(x: 40, y: 40))
        try await expectDismissed("capture")
        #expect(witness.clicks == 1)
        #expect(dismissed == ["music", "capture"])
    }
}

@MainActor private final class RecoveryClickWitness: NSView {
    var received: [NSEvent.EventType] = []
    var clicks = 0
    private var pressed = false
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        received.append(.leftMouseDown)
        pressed = true
    }
    override func mouseUp(with event: NSEvent) {
        received.append(.leftMouseUp)
        if pressed { clicks += 1 }
        pressed = false
    }
}
