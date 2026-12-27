import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI
#if canImport(NearpaneTray)
@testable import NearpaneTray
#endif

@MainActor @Suite(.serialized)
struct BoardDragGestureTests {
    private func makePanel(width: CGFloat = 68, height: CGFloat = 188) -> EdgePanel {
        _ = NSApplication.shared
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = EdgePanel(contentRect: CGRect(origin: origin, size: CGSize(width: width, height: height)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = false
        panel.level = .floating
        panel.boardDrag.changed = { _, _ in }
        return panel
    }

    private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, in panel: NSPanel,
                       flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }

    @Test func paddingAndGapsAreDraggableButTheWorkspaceAndIconCentresStayNative() throws {
        let panel = makePanel(width: 316, height: 310)
        defer { panel.close() }
        let drag = panel.boardDrag
        let board = CGRect(x: 248, y: 10, width: 68, height: 280)
        func held(_ x: CGFloat, _ y: CGFloat, flags: NSEvent.ModifierFlags = []) throws -> Bool {
            drag.receive(try mouse(.leftMouseDown, x, y, in: panel, flags: flags), in: panel)
        }
        drag.configure(board: board, buttons: 3, in: panel)
        #expect(try !held(200, 256))
        #expect(try !held(260, 298))
        // In a 280 pt budget the four-key stop is 240 pt. Its three
        // centred keys start at y = 228 and advance by 58 pt.
        #expect(try !held(282, 228))
        #expect(try !held(282, 170))
        #expect(try !held(282, 112))
        #expect(try held(282, 199))
        #expect(try held(272, 50))
        #expect(try held(254, 242))
        #expect(try held(310, 242))
        #expect(try !held(254, 264, flags: .option))
        let editor = NSTextView(frame: CGRect(x: 250, y: 220, width: 42, height: 50))
        panel.contentView?.addSubview(editor)
        #expect(try !held(254, 264))
        editor.removeFromSuperview()
        drag.configure(board: board, buttons: 2, alignment: .bottom)
        #expect(try !held(282, 101))
        #expect(try held(282, 270))
        drag.configure(board: board, buttons: 1, alignment: .center)
        #expect(try !held(272, 150))
        drag.configure(board: CGRect(x: 248, y: 10, width: 68, height: 90), buttons: 4)
        #expect(try !held(282, 70))
        #expect(try held(254, 36))
        drag.configure(board: nil, buttons: 0)
        #expect(try !held(254, 36))
    }

    @Test func traySeamReceivesDownAndUpOnBothSidesOfTheBoardEdge() async throws {
        let panel = makePanel(width: 140, height: 140)
        defer { panel.orderOut(nil); panel.close() }
        let target = EventProbe(frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = target
        try await presentClickTarget(panel)
        let board = CGRect(x: 36, y: 36, width: 68, height: 68)
        for column: SurfaceEdge? in [.left, .right, nil] {
            let placement = TrayCollapsePlacement(board: .init(x: 36, y: 36, width: 68, height: 68),
                                                   column: column, horizontal: false)
            let button = placement.windowRect(height: panel.frame.height)
            panel.boardDrag.configure(board: board, buttons: 1, column: column != nil,
                                      collapseButton: button, in: panel)
            let overlap = button.intersection(board)
            #expect(min(overlap.width, overlap.height) == 6)
            for p in [CGPoint(x: overlap.midX, y: overlap.midY), CGPoint(x: button.midX, y: button.midY),
                      CGPoint(x: 2 * button.midX - overlap.midX, y: 2 * button.midY - overlap.midY)] {
                let before = target.releases
                panel.sendEvent(try mouse(.leftMouseDown, p.x, p.y, in: panel))
                panel.sendEvent(try mouse(.leftMouseUp, p.x, p.y, in: panel))
                #expect(target.downs.count == before + 1 && target.releases == before + 1)
            }
            panel.boardDrag.configure(board: board, buttons: 1, column: column != nil, in: panel)
            // A short scrolling grid protects its entire central icon lane.
            // Probe the genuine draggable rim beside that lane on a row.
            let down = try mouse(.leftMouseDown, column == nil ? board.minX + 3 : overlap.midX,
                                 overlap.midY, in: panel)
            #expect(panel.boardDrag.receive(down, in: panel), "Rim after clearing the collapse placement: \(down.locationInWindow)")
            panel.boardDrag.cancel()
        }
    }

    @Test func everyUnusedCaptureSlotCanStartADragWithoutTakingTheThreeModeButtons() throws {
        for count in 4...5 {
            let grid = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68)
            let height = CGFloat(grid.height)
            let panel = makePanel(width: grid.width, height: height)
            defer { panel.close() }
            let drag = panel.boardDrag
            let board = CGRect(x: 0, y: 0, width: grid.width, height: height)
            for camera in 0..<count {
                drag.configure(board: board, buttons: count, captureIndex: camera, in: panel)
                let first = min(max(0, camera - 1), count - 3)
                for slot in 0..<count {
                    let x = grid.frames[slot].x + 28
                    let y = height - grid.frames[slot].y - 28
                    let claimed = drag.receive(try mouse(.leftMouseDown, x, y, in: panel), in: panel)
                    #expect(claimed == !(first..<(first + 3)).contains(slot))
                    if claimed {
                        _ = drag.receive(try mouse(.leftMouseDragged, x, y + 12, in: panel), in: panel)
                        #expect(drag.isDragging)
                        _ = drag.receive(try mouse(.leftMouseUp, x, y + 12, in: panel), in: panel)
                    }
                }
            }
            drag.configure(board: board, buttons: count, in: panel)
            #expect(try !drag.receive(mouse(.leftMouseDown, 34, height - grid.frames[0].y - 28, in: panel), in: panel))
        }
    }

    #if canImport(NearpaneTray)
    @Test func captureAndLiveVoiceKeepNativeCentresRegardlessOfButtonOrder() throws {
        for count in 4...6 {
            let idle = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68)
            let gridHeight = CGFloat(idle.height)
            let panel = makePanel(width: idle.width, height: gridHeight)
            defer { panel.close() }
            let drag = panel.boardDrag
            let board = CGRect(x: 0, y: 0, width: idle.width, height: gridHeight)
            for camera in 0..<count {
                let grid = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68, captureIndex: camera, railViewportHeight: gridHeight)
                for voice in 0..<count where voice != camera {
                    drag.configure(board: board, buttons: count, captureIndex: camera, liveVoiceIndex: voice, in: panel)
                    for launch in TrayCapture.menuCases {
                        let keys = TrayCaptureModeBoard.keys(grid: grid, launch: launch, reservedSlot: voice)
                        try #require(keys.count == 3)
                        for (index, frame) in grid.frames.enumerated() {
                            let x = frame.x + 28
                        let y = gridHeight - frame.y - frame.height / 2
                            let claimed = drag.receive(try mouse(.leftMouseDown, x, y, in: panel), in: panel)
                            let empty = index != voice && !keys.contains { $0.frame == frame }
                            #expect(claimed == empty, "count \(count), camera \(camera), voice \(voice), slot \(index)")
                            _ = drag.receive(try mouse(.leftMouseUp, x, y, in: panel), in: panel)
                        }
                    }
                }
            }
        }
    }
    #endif

    @Test func followingTheWindowDoesNotDoubleTheDeltaAndReturningHomeCommitsOnce() throws {
        let panel = makePanel()
        defer { panel.close() }
        let start = panel.frame
        panel.boardDrag.configure(board: CGRect(origin: .zero, size: start.size), buttons: 3)
        var tops = [CGFloat]()
        var commits = [CGFloat]()
        panel.boardDrag.changed = { [weak panel] top, ended in
            tops.append(top)
            if ended { commits.append(top) }
            panel?.setFrameOrigin(CGPoint(x: start.minX, y: top - start.height))
        }
        func send(_ type: NSEvent.EventType, dy: CGFloat) throws {
            let point = panel.convertPoint(fromScreen: CGPoint(x: start.minX + 12, y: start.midY + dy))
            let event = try mouse(type, point.x, point.y, in: panel)
            #expect(panel.boardDrag.receive(event, in: panel))
        }
        try send(.leftMouseDown, dy: 0)
        try send(.leftMouseDragged, dy: -2)
        #expect(panel.boardDrag.isTracking && !panel.boardDrag.isDragging && tops.isEmpty)
        try send(.leftMouseDragged, dy: -23)
        #expect(panel.boardDrag.isDragging)
        try send(.leftMouseDragged, dy: -80)
        try send(.leftMouseUp, dy: 0)
        #expect(!panel.boardDrag.isTracking && !panel.boardDrag.isDragging && panel.frame == start)
        #expect(tops == [start.maxY - 23, start.maxY - 80, start.maxY])
        #expect(commits == [start.maxY])
    }

    @Test func cancelledOrReplacedControlsNeverInheritAStaleRelease() throws {
        let panel = makePanel()
        defer { panel.close() }
        let drag = panel.boardDrag
        let board = CGRect(origin: .zero, size: panel.frame.size)
        var cancellations = 0
        var changes = 0
        drag.cancelled = { cancellations += 1 }
        drag.changed = { _, _ in changes += 1 }
        func send(_ type: NSEvent.EventType, _ y: CGFloat) throws {
            let event = try mouse(type, 12, y, in: panel)
            #expect(drag.receive(event, in: panel))
        }
        drag.configure(board: board, buttons: 3)
        try send(.leftMouseDown, 95)
        drag.configure(board: board, buttons: 2)
        try send(.leftMouseUp, 95)
        #expect(changes == 0 && cancellations == 0)
        try send(.leftMouseDown, 95)
        try send(.leftMouseDragged, 70)
        drag.cancel()
        drag.cancel()
        try send(.leftMouseUp, 70)
        #expect(changes == 1 && cancellations == 1 && !drag.isDragging)
        try send(.leftMouseDown, 95)
        try send(.leftMouseUp, 103)
        #expect(changes == 2 && cancellations == 1)
    }

    @Test func noSecondDragFromAnEdgeTapAndSidewaysMovementCanTurnVertical() throws {
        let panel = makePanel()
        defer { panel.close() }
        let margin = PanelDragMargin(frame: CGRect(x: 62, y: 0, width: 6, height: 188))
        let root = try #require(panel.contentView)
        root.addSubview(margin)
        panel.boardDrag.configure(board: root.bounds, buttons: 3, in: panel)
        var commits = [CGFloat]()
        panel.boardDrag.changed = { value, ended in if ended { commits.append(value) } }
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws {
            let event = try mouse(type, x, y, in: panel)
            #expect(panel.boardDrag.receive(event, in: panel))
        }
        try send(.leftMouseDown, 65, 94)
        try send(.leftMouseUp, 65, 95)
        try send(.leftMouseDown, 12, 94)
        try send(.leftMouseDragged, 19, 93)
        try send(.leftMouseUp, 12, 93)
        #expect(commits.isEmpty)
        try send(.leftMouseDown, 12, 94)
        try send(.leftMouseDragged, 19, 93)
        try send(.leftMouseUp, 21, 74)
        #expect(commits == [panel.frame.maxY - 20])
    }

    private final class EventProbe: NSView {
        var downs = [NSEvent.EventType]()
        var releases = 0
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { downs.append(event.type) }
        override func mouseUp(with event: NSEvent) { releases += 1 }
    }

    private func presentClickTarget(_ panel: EdgePanel) async throws {
        // A WindowServer can decline to route mouse events to a panel
        // outside every display. Use a real screen and only app-local events.
        let screen = try #require(NSScreen.screens.first)
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: frame.minX + 92, y: frame.minY + 92))
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        try #require(panel.isVisible && panel.isOnActiveSpace && frame.contains(panel.frame))
    }

    private func click(in panel: NSPanel, x: CGFloat) throws {
        let down = try mouse(.leftMouseDown, x, 34, in: panel)
        let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: x, y: 33),
            modifierFlags: [], timestamp: down.timestamp + 0.02, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        // Deliver only this panel's events. Never consume input from another
        // window in the test process. Browser acceptance covers WindowServer.
        panel.sendEvent(down)
        panel.sendEvent(up)
    }

    @Test func iconCentreKeepsNativeInputAndUnboundPaddingNeverSynthesizesAPress() async throws {
        let panel = makePanel(height: 68)
        defer { panel.orderOut(nil); panel.close() }
        let target = EventProbe(frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = target
        panel.boardDrag.configure(board: target.bounds, buttons: 1, in: panel)
        try await presentClickTarget(panel)
        try click(in: panel, x: 34)
        #expect(target.downs == [.leftMouseDown] && target.releases == 1)
        try click(in: panel, x: 12)
        #expect(target.downs == [.leftMouseDown] && target.releases == 1)
    }

    @Test(arguments: [false, true])
    func ordinaryClickInPaddingStillOperatesOneRealSwiftUIButton(hovered: Bool) async throws {
        let panel = makePanel(height: 68)
        defer { panel.orderOut(nil); panel.close() }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        var clicks = 0
        let button = BoardKeyButton(id: "camera") { clicks += 1 } label: {
            Image(systemName: "camera").font(.system(size: 19, weight: .regular)).frame(width: 56, height: 56).contentShape(Rectangle())
        }.buttonStyle(SidebarKeyStyle(selected: false, hovered: hovered))
            .allowsWindowActivationEvents().frame(width: 68, height: 68)
        let host = NSHostingView(rootView: button)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: panel.frame.size)
        let container = NSView(frame: host.frame)
        container.addSubview(host)
        panel.contentView = container
        panel.boardDrag.configure(board: host.bounds, buttons: 1, in: panel)
        panel.boardDrag.changed = { _, _ in Issue.record("A tap moved the panel") }
        try await presentClickTarget(panel)
        try #require(host.window === panel)
        // Direct sendEvent bypasses the compositor. Check the hollow icon
        // centre and the draggable button rim against a transparent panel.
        for x: CGFloat in [34, 12, 32, 36, 56] {
            let screenPoint = panel.convertPoint(toScreen: NSPoint(x: x, y: 34))
            let owner = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
            #expect(owner == panel.windowNumber, "button x=\(x)")
        }
        // A 56 pt key centred in a 68 pt slot leaves 6 pt on both sides.
        // Even half a point beyond the key must stay available for dragging.
        for x: CGFloat in [5.5, 62.5] {
            #expect(BoardKeyTarget.tap(at: CGPoint(x: x, y: 34), in: panel) == nil)
        }
        for x: CGFloat in [6.5, 61.5] {
            #expect(BoardKeyTarget.tap(at: CGPoint(x: x, y: 34), in: panel) != nil)
        }
        let gap = NSPoint(x: 3, y: 34)
        #expect(BoardKeyTarget.tap(at: gap, in: panel) == nil)
        try #require(BoardKeyTarget.tap(at: CGPoint(x: 12, y: 34), in: panel) != nil)
        panel.sendEvent(try mouse(.leftMouseDown, 12, 34, in: panel))
        panel.boardDrag.cancel()
        panel.sendEvent(try mouse(.leftMouseUp, 12, 34, in: panel))
        #expect(clicks == 0)
        try click(in: panel, x: 12)
        #expect(clicks == 1)
        let point = CGPoint(x: 12, y: 34)
        let pending = try #require(BoardKeyTarget.tap(at: point, in: panel))
        panel.orderOut(nil)
        pending(point)
        #expect(clicks == 1)
    }
}
