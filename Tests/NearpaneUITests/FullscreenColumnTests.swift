import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct FullscreenColumnTests {
    @Test func returningToTheOriginalPixelStillEndsTheGestureButAClickDoesNotMove() throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: .init(x: 100, y: 300, width: 68, height: 180),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let grip = ColumnDragMargin(frame: .init(x: 62, y: 0, width: 6, height: 180))
        panel.contentView?.addSubview(grip)
        var finished = [CGFloat]()
        grip.changed = { value, ended in if ended { finished.append(value) } }
        func mouse(_ type: NSEvent.EventType, _ y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 65, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        grip.mouseDown(with: try mouse(.leftMouseDown, 100))
        grip.mouseUp(with: try mouse(.leftMouseUp, 100))
        #expect(finished.isEmpty)
        grip.mouseDown(with: try mouse(.leftMouseDown, 100))
        grip.mouseDragged(with: try mouse(.leftMouseDragged, 75))
        grip.mouseDragged(with: try mouse(.leftMouseDragged, 100))
        grip.mouseUp(with: try mouse(.leftMouseUp, 100))
        #expect(finished == [panel.frame.maxY])
    }

    @Test func sharedBoardPreservesItsAnchorWhenDraggedExpandedOrResized() throws {
        let screen = ScreenGeometry(id: "other", frame: .init(x: -1440, y: 100, width: 1440, height: 900),
            visibleFrame: .init(x: -1440, y: 140, width: 1440, height: 832))
        let ids = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.files]
        for edge in SurfaceEdge.allCases {
            var settings = DisplaySettings()
            settings.edge = edge
            for fraction in [0.0, 0.5, 1.0] {
                settings.fullscreenTools.verticalFraction = fraction
                let restored = try JSONDecoder().decode(DisplaySettings.self, from: JSONEncoder().encode(settings))
                let column = try #require(FullscreenColumn(screen: screen, settings: restored, buttons: ids.count, obstacles: []))
                #expect(restored.fullscreenTools.verticalFraction == fraction)
                #expect(column.fraction(at: column.bounds.maxY + 50) == 0)
                #expect(column.fraction(at: column.bounds.minY - 50) == 1)
                let viewport = column.viewport(at: fraction)
                var last: CGRect?
                for active in [nil, BuiltinCatalog.memo, BuiltinCatalog.tasks, nil] {
                    let layout = DualSurfaceLayout(width: 240, height: 832, enabledModuleIDs: ids,
                        favoriteButtonCount: 3, activeModuleID: active, notesHeight: 4000, viewport: viewport)
                    let frame = column.frame(for: layout, at: fraction)
                    let board = try #require(layout.buttonBoard)
                    #expect(column.bounds.contains(frame))
                    #expect(frame.width == (active == nil ? 68 : 316))
                    let anchor = CGRect(x: frame.minX + board.x, y: frame.maxY - 68, width: 68, height: 68)
                    if let last { #expect(anchor == last) }
                    last = anchor
                }
            }
        }
    }

    @Test func cutoutIsReservedForTheOpenWorkspaceEvenWhileClosed() throws {
        let screen = ScreenGeometry(id: "notch", frame: .init(width: 960, height: 800),
            visibleFrame: .init(width: 960, height: 800))
        let column = try #require(FullscreenColumn(screen: screen, settings: .init(), buttons: 4,
            obstacles: [.init(x: 720, y: 750, width: 45, height: 50)]))
        #expect(column.top(0) == 750)
        #expect(column.viewport(at: 1).height >= 248)
        let old = try JSONDecoder().decode(FullscreenToolSettings.self, from: Data(#"{"enabled":false}"#.utf8))
        #expect(!old.enabled && old.verticalFraction == nil)
    }

    /// A nonactivating panel mounted on a real screen, using isolated modules.
    /// This exercises the production presenter without changing another app's
    /// fullscreen Space, desktop reservations, settings or first responder.
    @Test func nativePanelRetainsItsHostAndSavesOnlyTheDraggedDisplay() async throws {
        _ = NSApplication.shared
        let screen = try #require(SystemScreens.geometry().first)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        var config = HostConfiguration()
        config.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.memo, BuiltinCatalog.tasks].contains($0.id))
        }
        var settings = DisplaySettings()
        settings.edge = .right
        config.displays[screen.id] = settings
        let store = MemoryConfigurationStore(config)
        let host = modules.makeHost(store: store)
        await host.start()
        let controller = FullscreenToolPanelController(host: host, domains: modules)
        defer { controller.hide(); host.stop() }
        let session = UUID()
        func show(_ tool: FullscreenToolKind?) {
            controller.show(on: screen, expanded: tool, presentationID: session, open: { _ in }, close: {})
        }
        show(nil)
        let panel = try #require(controller.window)
        let container = try #require(panel.contentView)
        let margin = try #require(container.subviews.compactMap { $0 as? ColumnDragMargin }.first)
        let start = panel.frame
        try #require(panel.isVisible && !panel.isKeyWindow && start.width == 68)
        let origin = CGPoint(x: start.maxX - 3, y: start.maxY - 26)
        func drag(_ type: NSEvent.EventType, by distance: CGFloat) throws {
            let position = panel.convertPoint(fromScreen: CGPoint(x: origin.x, y: origin.y - distance))
            let event = try #require(NSEvent.mouseEvent(with: type, location: position, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: margin.mouseDown(with: event)
            case .leftMouseDragged: margin.mouseDragged(with: event)
            default: margin.mouseUp(with: event)
            }
        }
        try drag(.leftMouseDown, by: 0)
        try drag(.leftMouseDragged, by: 106)
        let moved = panel.frame
        #expect(abs(start.maxY - moved.maxY - 106) <= 1 && start.maxX == moved.maxX)
        #expect(store.value.displays[screen.id]?.fullscreenTools.verticalFraction == nil)
        try drag(.leftMouseUp, by: 106)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(store.value.displays[screen.id]?.fullscreenTools.verticalFraction != nil)
        for tool in [FullscreenToolKind.notes, .tasks, .notes] {
            show(tool)
            try await Task.sleep(for: .milliseconds(40))
            #expect(panel.frame.maxX == moved.maxX && panel.frame.maxY == moved.maxY)
            #expect(panel.frame.width == 316 && controller.domainSelection.activeModuleID == tool.moduleID)
            #expect(panel.contentView === container && controller.window === panel && !panel.isKeyWindow)
        }
        show(nil)
        #expect(panel.frame == moved && modules.selectedDomainID == nil)
        controller.hide()
        show(nil)
        #expect(controller.window?.frame == moved)
        controller.hide()
        host.stop()
        await modules.finishStopping()
    }
}
