import AppKit
import Testing
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct ArchiveSelectionInputTests {
    @Test func onlyPointerEventsInTheVisibleOwningArchiveCarryModifiers() throws {
        _ = NSApplication.shared
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let other = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 150),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        other.isReleasedWhenClosed = false
        let surface = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 150))
        window.contentView = surface
        window.orderFront(nil)
        other.orderFront(nil)
        defer { window.orderOut(nil); other.orderOut(nil); window.close(); other.close() }
        func mouse(_ owner: NSWindow, _ flags: NSEvent.ModifierFlags, point: CGPoint = CGPoint(x: 20, y: 20),
                   type: NSEvent.EventType = .leftMouseUp) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: owner.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        }
        #expect(ArchiveSelectionInput.modifiers(for: nil, in: surface).isEmpty)
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(window, [.command]), in: surface) == .command)
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(window, [.shift, .option]), in: surface) == .shift)
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(window, [.command, .shift]), in: surface) == [.command, .shift])
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(other, [.command]), in: surface).isEmpty)
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(window, [.command], point: CGPoint(x: 250, y: 20)), in: surface).isEmpty)
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(window, [.command], type: .rightMouseUp), in: surface).isEmpty)
        surface.isHidden = true
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(window, [.command]), in: surface).isEmpty)
        surface.isHidden = false
        window.orderOut(nil)
        #expect(ArchiveSelectionInput.modifiers(for: try mouse(window, [.command]), in: surface).isEmpty)
    }
}
