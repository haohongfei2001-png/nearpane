import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct SelectorScrollTests {
    @Test func scrolledCameraAndVoiceUseOnlyTheirVisibleSlotsForDragging() throws {
        _ = NSApplication.shared
        let panel = EdgePanel(contentRect: CGRect(x: 0, y: 0, width: 240, height: 240),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let drag = panel.boardDrag
        drag.changed = { _, _ in }
        for vertical in [false, true] {
            let board = CGRect(x: 0, y: 0, width: vertical ? 68 : 240, height: vertical ? 240 : 68)
            // Six keys, two scrolled out, camera is the second visible key.
            // The trailing gap becomes a native key only for an in-view pause action.
            for voice in [nil, 0, 5] as [Int?] {
                drag.configure(board: board, buttons: 6, captureIndex: 3,
                               liveVoiceIndex: voice, firstVisible: 2, column: vertical)
                for slot in 0..<4 {
                    let centre = CGFloat(33 + slot * 58)
                    let point = vertical ? CGPoint(x: 34, y: 240 - centre) : CGPoint(x: centre, y: 34)
                    let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                    let claimed = drag.receive(event, in: panel)
                    #expect(claimed == (slot == 3 && voice != 5))
                    drag.cancel()
                }
            }
        }
        let compact = SelectorSlots(entries: 6, length: 124, firstVisible: 12)
        #expect(compact.count == 2 && compact.start == 4)
        #expect(compact.camera(5) == 1 && compact.voice(4) == nil)
        let menuOnly = SelectorSlots(entries: 0, length: 124, firstVisible: 2)
        #expect(menuOnly.start == 0 && menuOnly.camera(nil) == 0 && menuOnly.voice(0) == nil)
    }


    @Test(arguments: [false, true])
    func ordinaryWheelReachesEveryToolWithoutChangingTheTask(vertical: Bool) async throws {
        _ = NSApplication.shared
        let ids = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice,
                   BuiltinCatalog.screenshots, BuiltinCatalog.clock]
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false)
        let selection = DualSurfaceSelection(activeModuleID: ids[0])
        let size = vertical ? CGSize(width: 68, height: 124) : CGSize(width: 240, height: 68)
        let screen = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let panel = EdgePanel(contentRect: .init(origin: .init(x: screen.maxX + 512, y: screen.maxY + 512), size: size),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        defer { panel.orderOut(nil); panel.close() }
        let root = NSHostingView(rootView: DomainButtonBoard(
            host: host, selection: selection, preferences: ids.map { .init(id: $0, enabled: true) },
            edge: vertical ? .top : .right, thickness: size.width, settings: .init(),
            modules: nil, captureSessionActive: false)
            .frame(width: size.width, height: size.height).environment(\.accessibilityEnabled, true))
        root.sizingOptions = []
        root.frame = CGRect(origin: .zero, size: size)
        panel.contentView = root
        panel.orderFront(nil)
        let original = panel.frame
        func scrollView(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = scrollView(child) { return scroll }
            }
            return nil
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while panel.boardDrag.wheelTarget?.enclosingScrollView == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
            root.layoutSubtreeIfNeeded()
        }
        let scroll = try #require(scrollView(root))
        let clip = scroll.contentView
        let point = NSPoint(x: size.width / 2, y: size.height / 2)
        func wheelEvent(_ delta: Int32, at location: NSPoint, precise: Bool = false) throws -> NSEvent {
            let screenPoint = panel.convertPoint(toScreen: location)
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1,
                                             wheel1: delta, wheel2: 0, wheel3: 0))
            event.location = CGPoint(x: screenPoint.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenPoint.y)
            if precise { event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }
            return try #require(NSEvent(cgEvent: event))
        }
        func wheel(_ delta: Int32) throws {
            panel.sendEvent(try wheelEvent(delta, at: point))
            root.layoutSubtreeIfNeeded()
        }
        func offset() -> CGFloat { vertical ? clip.bounds.minY : clip.bounds.minX }

        let trackpad = try wheelEvent(-12, at: point, precise: true)
        let outside = try wheelEvent(-1, at: .init(x: -12, y: 10))
        #expect(trackpad.hasPreciseScrollingDeltas)
        #expect(!panel.boardDrag.receive(trackpad, in: panel))
        #expect(!panel.boardDrag.receive(outside, in: panel))
        #expect(abs(offset()) < 1)
        try wheel(-1)
        #expect(abs(offset() - 58) < 1)
        for _ in 0..<3 { try wheel(-1) }
        #expect(abs(offset() - (vertical ? 174 : 58)) < 1)
        #expect(selection.activeModuleID == ids.first)
        let last = vertical ? CGPoint(x: 34, y: 33) : CGPoint(x: 207, y: 34)
        let tap = try #require(BoardKeyTarget.tap(at: last, in: panel))
        tap(last)
        #expect(selection.activeModuleID == ids.last)
        for _ in 0..<4 { try wheel(1) }
        #expect(abs(offset()) < 1)
        tap(last) // A release against a different key must not toggle either tool.
        #expect(selection.activeModuleID == ids.last)
        #expect(panel.frame == original)
    }
}
