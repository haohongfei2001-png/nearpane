import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct CompactRailPlacementTests {
    @Test func minimizedSelectorFitsDotAtTopAndBottomWithoutChangingTheSavedStrip() async throws {
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false, publicRelease: true)
        await host.start()
        defer { host.stop() }
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks]
        host.registry.restore(ids.map { ModulePreference(id: $0, enabled: true) })
        #expect(await host.setShowsDotShortcut(true))
        let rect = SurfaceRect(x: -1024, y: -65, width: 1024, height: 768)
        let screen = ScreenGeometry(id: "secondary", frame: rect, visibleFrame: rect)
        let selection = DualSurfaceSelection()
        for edge in [SurfaceEdge.top, .bottom] {
            var settings = DisplaySettings()
            settings.edge = edge
            settings.measures[.panelHeight] = .init(192)
            func placed(limit: Double? = nil, obstacles: [CGRect] = []) throws -> WorkbenchPlacement {
                let source = WorkbenchComposition(host: host, modules: nil, display: nil, selection: selection)
                return try #require(WorkbenchPlacement(screen: screen, settings: settings, edge: edge,
                    source: source, obstacles: obstacles, wasCompact: false, floating: false,
                    maximumPanelThickness: limit))
            }
            let ordinary = try placed()
            selection.setMinimized(true)
            let compact = try placed()
            #expect(compact.layout.compactButtonExtent == 182)
            #expect(compact.layout.buttonBoard?.height == 182)
            #expect(compact.frame.size == CGSize(width: 68, height: 182))
            #expect(compact.resizeGeometry.thickness == ordinary.resizeGeometry.thickness)
            #expect(edge == .top ? compact.frame.maxY == ordinary.frame.maxY : compact.frame.minY == ordinary.frame.minY)
            let limited = try placed(limit: 170)
            #expect(limited.frame.height == 124)
            let beyond = CGRect(x: -1016, y: edge == .top ? limited.frame.minY - 40 : limited.frame.maxY + 24,
                                width: 68, height: 16)
            #expect(try placed(limit: 170, obstacles: [beyond]).resizeGeometry.band == limited.resizeGeometry.band)
            let obstruction = CGRect(x: -1016, y: edge == .top ? 560 : 80, width: 68, height: 24)
            let shifted = try placed(obstacles: [obstruction])
            #expect(shifted.resizeGeometry.band.minX > obstruction.maxX)
            selection.toggle(BuiltinCatalog.memo, favoriteIDs: Set(ids))
            #expect(try placed().layout.buttonBoard?.height == 182)
            #expect(try placed().layout.workspaceViewport?.height == 182)
            #expect(try placed(limit: 170).layout.workspaceViewport?.height == 124)
            #expect(try placed(limit: 124).layout.workspaceViewport?.height == 124)
            for allowance in [0.0, 67, 100, 111, 112, 123] {
                let short = try placed(limit: allowance)
                #expect(short.layout.workspaceViewport == nil && short.frame.size == CGSize(width: 68, height: 68))
                #expect(selection.activeModuleID == BuiltinCatalog.memo)
            }
            #expect(try placed().layout.workspaceViewport?.height == 182)
            #expect(settings.measures[.panelHeight] == Measure(192))
            selection.closeDomain()
            #expect(try placed().frame == compact.frame)
            selection.setMinimized(false)
            #expect(try placed().frame == ordinary.frame)
        }
    }

    @Test func dotByItselfHasANonemptySurfaceOnEachEdge() throws {
        for edge in SurfaceEdge.allCases {
            for column in [nil, SurfaceEdge.right] {
                let layout = DualSurfaceLayout(width: 240, height: 420, enabledModuleIDs: [],
                    favoriteButtonCount: 0, activeModuleID: nil, showsDotShortcut: true,
                    edge: edge, viewport: .init(width: 240, height: 420, column: column))
                let board = try #require(layout.buttonBoard)
                #expect(board.width == layout.width && board.height == layout.height)
                #expect(min(layout.width, layout.height) >= 68)
                if column != nil { #expect(layout.width == 68 && layout.height == 240) }
            }
        }
    }

    private func event(_ type: NSEvent.EventType, panel: NSWindow, point: CGPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }

    @Test func temporaryThumbnailsCannotRescaleOrTrapTheSavedRailPosition() throws {
        let screen = CGRect(x: -800, y: -200, width: 800, height: 1250)
        let strip = CGRect(x: -68, y: screen.minY, width: 68, height: screen.height)
        let obstacle = CGRect(x: -78, y: 390, width: 78, height: 140)
        func travel(_ obstacles: [CGRect]) -> CompactRailTravel {
            let slots = StageManagerPanelPlacement.verticalSlots(for: strip, in: screen,
                avoiding: obstacles, minimumHeight: 128)
            return CompactRailTravel(band: strip, slots: slots, compactHeight: 128, height: 128, keyOffset: 0)
        }
        let plain = travel([])
        let split = travel([obstacle])
        #expect(split.slots.count == 2)
        for top: CGFloat in [938, 205] {
            let fraction = try #require(plain.fraction(top: top))
            #expect(split.fraction(top: top) == fraction)
            #expect(split.origin(for: fraction) == top - 128)
        }
        let blocked = try #require(plain.fraction(top: 500))
        let clamped = strip.offsetBy(dx: 0, dy: split.origin(for: blocked) - strip.minY)
        let frame = CGRect(origin: clamped.origin, size: CGSize(width: 68, height: 128))
        #expect(!frame.intersects(obstacle.insetBy(dx: 0, dy: -DesktopWorkArea.avoidanceClearance)))
        #expect(plain.origin(for: blocked) == 372)
    }

    @Test func ordinaryBoardMovesFromItsRimAndKeepsItsOwnPosition() async throws {
        _ = NSApplication.shared
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store)
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let screen = try #require(SystemScreens.geometry().first)
        let panel = try #require(controller.window as? EdgePanel)
        for edge in [SurfaceEdge.left, .right] {
            try #require(await host.updateDisplaySettings(id: screen.id) {
                $0.edge = edge
                $0.anchor = .top
                $0.dockedBoardFraction = nil
                $0.compactRailFraction = 0.37
            })
            func place() { controller.place(on: screen, primary: screen.id, content: .toolsOnly) }
            place()
            let before = panel.frame
            let from = CGPoint(x: before.midX, y: before.maxY - 4)
            let to = CGPoint(x: from.x, y: from.y - 78)
            panel.sendEvent(try event(.leftMouseDown, panel: panel, point: from))
            panel.sendEvent(try event(.leftMouseDragged, panel: panel, point: to))
            #expect(controller.isResizing)
            #expect(abs(panel.frame.maxY - before.maxY + 78) <= 1)
            panel.sendEvent(try event(.leftMouseUp, panel: panel, point: to))
            await Task.yield()
            #expect(await host.finishConfigurationSaving())
            let saved = try #require(store.value.displays[screen.id])
            #expect(saved.dockedBoardFraction != nil && saved.compactRailFraction == 0.37)
            place()
            #expect(abs(panel.frame.maxY - before.maxY + 78) <= 1)
            #expect(panel.frame.size == before.size && controller.domainSelection.activeModuleID == nil)
        }
    }

    @Test func movesFromKeyPaddingOnEachEdgeWithoutChangingTheOtherDisplayOrNormalAnchor() async throws {
        _ = NSApplication.shared
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        let screen = try #require(SystemScreens.geometry().first)
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { _ in })
        defer { panels.stop(); controller.close() }
        func ordinary() throws -> SurfaceRect {
            let frames = panels.committedPresentationFrames
            try #require(frames[screen.id] != nil)
            return try #require(PublicBoundaryPolicy.reservations(configuration: host.configuration,
                screens: [screen], presentationFrames: frames).first).ordinary
        }
        let panel = try #require(controller.window as? EdgePanel)
        let id = screen.id
        func place() { controller.place(on: screen, primary: id, content: .full) }
        #expect(await host.setSurfaceMinimized(true))
        for edge in SurfaceEdge.allCases {
            #expect(await host.updateDisplaySettings(id: id) {
                $0.edge = edge
                $0.anchor = .top
                $0.compactRailFraction = nil
                $0.fullscreenTools.verticalFraction = 0.23
            })
            place()
            controller.presentIfNeeded()
            let originalArea = try ordinary()
            let before = panel.frame
            let from = CGPoint(x: before.minX + 6, y: before.maxY - 26)
            let delta: CGFloat = edge == .bottom ? 86 : -86
            let to = CGPoint(x: from.x, y: from.y + delta)
            panel.sendEvent(try event(.leftMouseDown, panel: panel, point: from))
            panel.sendEvent(try event(.leftMouseDragged, panel: panel, point: to))
            #expect(controller.isResizing)
            #expect(controller.committedPresentation?.frame == before)
            #expect(panels.committedRailFrames[id] == nil)
            #expect(try ordinary() == originalArea)
            #expect(store.value.displays[id]?.compactRailFraction == nil)
            #expect(abs(panel.frame.maxY - before.maxY - delta) <= 1 && panel.frame.minX == before.minX)
            let moved = panel.frame
            panel.sendEvent(try event(.leftMouseUp, panel: panel, point: to))
            let settledRail = panels.committedRailFrames[id]
            if edge.isHorizontal {
                #expect(settledRail == SurfaceRect(x: moved.minX, y: moved.minY, width: moved.width, height: moved.height))
            } else { #expect(settledRail == nil) }
            #expect(try ordinary() == originalArea)
            await Task.yield()
            #expect(await host.finishConfigurationSaving())
            #expect(!controller.isResizing)
            #expect(controller.domainSelection.activeModuleID == nil)
            let saved = try #require(store.value.displays[id])
            #expect(saved.compactRailFraction != nil && saved.fullscreenTools.verticalFraction == 0.23)
            #expect(saved.anchor == .top && saved.edge == edge)
            #expect(store.value.displays["other"]?.compactRailFraction == nil)
            place()
            #expect(panel.frame == moved)
            #expect(try ordinary() == originalArea)
            #expect(await host.setSurfaceMinimized(false))
            place()
            #expect(panels.committedRailFrames[id] == nil)
            #expect(await host.setSurfaceMinimized(true))
            place()
            #expect(panel.frame == moved)
            #expect(panels.committedRailFrames[id] == settledRail)
            #expect(try ordinary() == originalArea)
            if edge.isHorizontal {
                #expect(await host.updateDisplaySettings(id: id) {
                    $0.compactRailFraction = edge == .top ? 1 : 0
                })
                place()
                #expect(abs(panel.frame.minY - before.minY) > 86)
                #expect(try ordinary() == originalArea)
            }
        }
    }

    @Test func installedFullscreenPanelSlidesAwayThenYieldsToARealDrag() async throws {
        _ = NSApplication.shared
        let screen = try #require(SystemScreens.geometry().first)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        var config = HostConfiguration()
        config.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.memo, BuiltinCatalog.tasks].contains($0.id))
        }
        let store = MemoryConfigurationStore(config)
        let host = modules.makeHost(store: store)
        await host.start()
        let controller = FullscreenToolPanelController(host: host, domains: modules)
        defer { controller.hide(); host.stop() }
        let session = UUID()
        func show(_ controls: [SurfaceRect]) {
            controller.show(on: screen, expanded: nil, presentationID: session, confirmedControls: controls,
                            open: { _ in }, close: {})
        }
        // Include an actual on-screen control footprint on the first frame
        // so mouse location and the order of async AX replies cannot matter.
        let safe = screen.visibleFrame
        let obstacle = SurfaceRect(x: safe.x + safe.width - 56, y: safe.y + safe.height - 175,
                                   width: 45, height: 94)
        show([obstacle])
        let panel = try #require(controller.window as? ToolPanel)
        let first = panel.frame
        #expect(first.maxY <= obstacle.y + 1)
        #expect(store.value.displays[screen.id]?.fullscreenTools.verticalFraction == nil)
        let start = CGPoint(x: first.minX + 5, y: first.maxY - 60)
        let end = CGPoint(x: start.x, y: start.y + 76)
        panel.sendEvent(try event(.leftMouseDown, panel: panel, point: start))
        panel.sendEvent(try event(.leftMouseDragged, panel: panel, point: end))
        panel.sendEvent(try event(.leftMouseUp, panel: panel, point: end))
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        let moved = panel.frame
        #expect(abs(moved.maxY - first.maxY - 76) <= 1)
        #expect(controller.domainSelection.activeModuleID == nil && !panel.isKeyWindow)
        #expect(store.value.displays[screen.id]?.fullscreenTools.verticalFraction != nil)
        #expect(store.value.displays[screen.id]?.compactRailFraction == nil)
        show([obstacle])
        #expect(panel.frame == moved && !controller.permitsAutomaticPlacement)
        controller.hide()
        show([obstacle])
        #expect(panel.frame.maxY <= obstacle.y + 1)
        // Use the actual retained fullscreen hosting tree and the same
        // contact offset as the disposable-browser integration scenario.
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        let tap = NSPoint(x: panel.frame.minX + 6, y: panel.frame.maxY - 91)
        let topID = try #require(config.modules.first(where: { $0.enabled })?.id)
        panel.sendEvent(try event(.leftMouseDown, panel: panel, point: tap))
        #expect(controller.domainSelection.activeModuleID == nil)
        panel.sendEvent(try event(.leftMouseUp, panel: panel, point: tap))
        #expect(controller.domainSelection.activeModuleID == topID && !panel.isKeyWindow)
        controller.hide()
        host.stop()
        await modules.finishStopping()
    }

    @Test func softObstaclesNeverEraseTravelOrMakeTheRailDisappear() throws {
        for side in [SurfaceEdge.left, .right] {
            let area = SurfaceRect(x: -1440, y: -380, width: 1440, height: 940)
            let screen = ScreenGeometry(id: "external", frame: area, visibleFrame: area)
            var settings = DisplaySettings()
            settings.edge = side
            let column = try #require(FullscreenColumn(screen: screen, settings: settings, buttons: 3, obstacles: []))
            let x = side == .left ? -1438.0 : -50.0
            let defaultPosition = column.automaticFraction(preferred: nil, controls: [])
            #expect(column.top(defaultPosition) == 484)
            let collision = SurfaceRect(x: x, y: 408, width: 42, height: 44)
            let adjusted = column.automaticFraction(preferred: nil, controls: [collision])
            #expect(column.top(adjusted) == 408)
            #expect(column.automaticFraction(preferred: nil, controls: [], previous: adjusted) == adjusted)
            let other = SurfaceRect(x: -720, y: 408, width: 42, height: 44)
            #expect(column.automaticFraction(preferred: nil, controls: [other]) == defaultPosition)
            let saturated = column.automaticFraction(preferred: 0.5, controls: [area])
            #expect(column.top(saturated) == column.top(0.5))
            #expect(column.fraction(at: 560) == 0 && column.fraction(at: -380) == 1)
            let lower = SurfaceRect(x: x, y: -379, width: 45, height: 80)
            #expect(column.top(column.automaticFraction(preferred: 1, controls: [lower])) == -59)
        }
    }
}
