import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct FullscreenColumnTests {
    @Test func spaceChangeCanSettleAfterOcclusionWithoutMistakingAVisiblePanelForAnExcludedOne() {
        #expect(!ExcludedSidebarPresentation.missingFromActiveSpace(28, numbers: nil))
        #expect(!ExcludedSidebarPresentation.missingFromActiveSpace(0, numbers: []))
        #expect(!ExcludedSidebarPresentation.missingFromActiveSpace(28, numbers: [28, 31]))
        #expect(!ExcludedSidebarPresentation.missingFromActiveSpace(28, numbers: []))
        #expect(ExcludedSidebarPresentation.missingFromActiveSpace(28, numbers: [31]))
    }

    @Test func excludedSidebarCannotJumpDisplaysOrFollowAnOldDisplayConfiguration() {
        var fallback = ExcludedSidebarPresentation()
        let secondary = CGRect(x: -800, y: 0, width: 800, height: 1280)
        let main = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let pid = getpid() + 1
        var time = 0.0
        func check(_ display: String, _ screen: CGRect, _ window: CGRect, initial: Bool = false,
                   advance: Double = 0.2) -> Bool {
            time += advance
            let row: [String: Any] = [
                kCGWindowNumber as String: 67, kCGWindowOwnerPID as String: pid,
                kCGWindowLayer as String: 0, kCGWindowAlpha as String: 1,
                kCGWindowBounds as String: window.dictionaryRepresentation
            ]
            return fallback.resolve(rows: [row], bounds: screen, front: pid,
                ordinaryPanel: initial ? 13 : nil, display: display, now: time)
        }
        #expect(!check("left", secondary, secondary, initial: true))
        #expect(!check("left", secondary, secondary)) // A pending hint cannot maintain a withdrawn board.
        #expect(!check("left", secondary, secondary, initial: true))
        #expect(!check("left", secondary, main, initial: true))
        #expect(!check("left", secondary, secondary.insetBy(dx: 0, dy: 12), initial: true))
        #expect(!check("left", secondary, secondary, initial: true))
        #expect(fallback.needsConfirmation)
        #expect(!check("left", secondary, secondary, initial: true, advance: 0.01))
        #expect(check("left", secondary, secondary, initial: true))
        #expect(check("left", secondary, secondary))
        #expect(!check("reconnected", secondary, secondary))
        #expect(!fallback.tracking)
        #expect(!check("left", secondary, secondary, initial: true))
        #expect(fallback.needsConfirmation)
        #expect(!check("left", secondary, secondary, initial: true, advance: 0.01))
        #expect(check("left", secondary, secondary, initial: true))
        #expect(!check("left", main, main))
        #expect(!check("left", secondary, secondary))
    }

    @Test func aMissingOrdinaryPanelCanPresentOwnToolsWithoutInventingAWindowWitness() {
        let bounds = CGRect(x: 0, y: 0, width: 1024, height: 768)
        func row(_ number: Int, _ owner: Int32, _ rect: CGRect, layer: Int = 0) -> [String: Any] {
            [kCGWindowNumber as String: NSNumber(value: number),
             kCGWindowOwnerPID as String: NSNumber(value: owner),
             kCGWindowLayer as String: NSNumber(value: layer),
             kCGWindowAlpha as String: NSNumber(value: 1),
             kCGWindowBounds as String: ["X": rect.minX, "Y": rect.minY, "Width": rect.width, "Height": rect.height]]
        }
        let front: Int32 = getpid() + 1
        let ordinary = row(28, getpid(), CGRect(x: 778, y: 35, width: 240, height: 416), layer: 3)
        let maximized = row(478, front, CGRect(x: 0, y: 25, width: 1024, height: 743))
        let content = row(478, front, bounds)
        let toolbar = row(486, front, CGRect(x: 0, y: -32, width: 1024, height: 32))
        var fallback = ExcludedSidebarPresentation()
        var time = 0.0
        func check(_ rows: [[String: Any]]?, continuing: Bool = false) -> Bool {
            time += 0.2
            return fallback.resolve(rows: rows, bounds: bounds, front: front,
                ordinaryPanel: continuing ? nil : 28, display: "single", now: time)
        }
        #expect(!check(nil))
        #expect(!check([maximized]))
        #expect(!check([ordinary, content]))
        #expect(!check([row(478, front, bounds, layer: 3)]))
        #expect(!check([row(478, front + 1, bounds)]))
        #expect(!check([content, row(479, front, bounds)]))
        #expect(!check([content], continuing: true))

        let host = HostSession(store: MemoryConfigurationStore(), publicRelease: true)
        let presentation = FullscreenPresentation(host: host, domains: nil)
        var management = [String]()
        presentation.management = { _, state, _ in management.append(state) }
        let screen = ScreenGeometry(id: "single", frame: .init(width: 1024, height: 768),
            visibleFrame: .init(width: 1024, height: 768))
        func sample(_ hint: Bool) -> Bool {
            presentation.sample(screen: screen, override: nil, now: Date(), uptime: 100,
                appFullscreenDisplay: hint ? screen.id : nil)
        }
        #expect(!sample(false))
        // A native transition may replace a full-size animation window
        // with a different window number before the actual app is ready.
        #expect(!sample(check([row(510, front, bounds)])))
        #expect(!sample(check([toolbar, content])))
        #expect(sample(check([toolbar, content])))
        #expect(sample(check([content], continuing: true)))
        #expect(!sample(check([maximized], continuing: true)))
        #expect(!check([content], continuing: true))
        #expect(!check([content]))
        #expect(check([content]))
        #expect(!check([row(479, front, bounds)], continuing: true))
        #expect(!check([content]))
        #expect(check([content]))
        #expect(!check([ordinary, content], continuing: true))
        #expect(management.allSatisfy { $0 == "unknown" })
    }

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
        grip.mouseDragged(with: try mouse(.leftMouseDragged, 103))
        grip.mouseUp(with: try mouse(.leftMouseUp, 102))
        #expect(finished.isEmpty)
        grip.mouseDown(with: try mouse(.leftMouseDown, 100))
        grip.mouseDragged(with: try mouse(.leftMouseDragged, 75))
        grip.mouseDragged(with: try mouse(.leftMouseDragged, 100))
        grip.mouseUp(with: try mouse(.leftMouseUp, 100))
        #expect(finished == [panel.frame.maxY])
    }

    @Test func liveVoiceAndCaptureShareOneTravelRangeAtEverySavedPosition() throws {
        let bounds = SurfaceRect(x: -1440, y: 100, width: 1440, height: 840)
        let screen = ScreenGeometry(id: "second", frame: bounds, visibleFrame: bounds)
        let voice = BuiltinCatalog.voice, camera = BuiltinCatalog.screenshots
        #expect(FullscreenColumn.reservedButtonCount(visible: 1, selectorIDs: [camera]) == 3)
        #expect(FullscreenColumn.reservedButtonCount(visible: 1, selectorIDs: [voice]) == 1)
        for ids in [[voice, camera], [camera, voice], [BuiltinCatalog.tasks, voice, camera]] {
            let index = try #require(ids.firstIndex(of: camera))
            for edge in SurfaceEdge.allCases {
                var settings = DisplaySettings()
                settings.edge = edge
                let idle = try #require(FullscreenColumn(screen: screen, settings: settings,
                    buttons: FullscreenColumn.reservedButtonCount(visible: ids.count, selectorIDs: ids), obstacles: []))
                let active = try #require(FullscreenColumn(screen: screen, settings: settings,
                    buttons: 3, obstacles: []))
                for fraction in [0.0, 0.5, 1.0] {
                    func cameraY(_ column: FullscreenColumn, capturing: Bool) throws -> CGFloat {
                        let viewport = column.viewport(at: fraction)
                        let layout = DualSurfaceLayout(width: viewport.width, height: viewport.height,
                            settings: settings, enabledModuleIDs: ids, favoriteButtonCount: ids.count,
                            activeModuleID: capturing ? camera : nil, captureSessionActive: capturing,
                            captureButtonIndex: index, viewport: viewport)
                        let frame = column.frame(for: layout, at: fraction)
                        let board = try #require(layout.buttonBoard)
                        #expect(column.bounds.contains(frame))
                        let grid = WorkbenchButtonGrid(count: ids.count, horizontal: false,
                            thickness: board.width, captureIndex: capturing ? index : nil,
                            transposedLength: viewport.selectorLength)
                        let key = grid.frames[grid.captureSlot ?? index]
                        return frame.maxY - board.y - key.y - key.height / 2
                    }
                    let before = try cameraY(idle, capturing: false)
                    let after = try cameraY(active, capturing: true)
                    #expect(before == after)
                }
            }
        }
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
                    #expect(column.side == .left ? frame.minX == screen.visibleFrame.x
                        : frame.maxX == screen.visibleFrame.x + screen.visibleFrame.width)
                    let anchor = CGRect(x: frame.minX + board.x, y: frame.maxY - board.height, width: board.width, height: board.height)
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
        #expect(column.viewport(at: 1).height >= 196)
        let old = try JSONDecoder().decode(FullscreenToolSettings.self, from: Data(#"{"enabled":false}"#.utf8))
        #expect(!old.enabled && old.verticalFraction == nil)
    }

    @Test func dockReflowKeepsExpandedContentButRejectsAnOldDesktopReturn() async throws {
        let app = NSApplication.shared
        let screen = try #require(SystemScreens.geometry().first)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        var config = HostConfiguration()
        config.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.memo, BuiltinCatalog.tasks].contains($0.id))
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        let view = FullscreenPresentation(host: host, domains: modules)
        defer { view.hide(); host.stop() }
        let session = UUID(), start = ProcessInfo.processInfo.systemUptime
        let window = ManagedWindowID(pid: getpid(), launch: 1, number: 7, element: UUID())
        var events = [String]()
        view.management = { _, event, _ in events.append(event) }
        view.updateTopology([screen], uptime: start)
        let native = FullscreenDisplaySample(session: session, revision: 1, validUntil: start + 12,
            observation: .native(window: window), beganUptime: start)
        try #require(view.sample(screen: screen, override: native, now: Date(), uptime: start))
        // Exercise the real panel without drawing over the desktop or accepting input.
        let prior = Set(app.windows.map { ObjectIdentifier($0) })
        view.present(on: screen, allowed: true, concealedForCapture: true)
        let panel = try #require(app.windows.compactMap { $0 as? ToolPanel }.first {
            !prior.contains(ObjectIdentifier($0))
        })
        let rootView = try #require(panel.contentView)
        let collapsedWidth = panel.frame.width
        try #require(view.toggleMinimization())
        view.present(on: screen, allowed: true, concealedForCapture: true)
        let expandedWidth = panel.frame.width
        try #require(expandedWidth > collapsedWidth)

        var usable = screen.visibleFrame
        usable.x += 32
        usable.width -= 64
        let inset = ScreenGeometry(id: screen.id, frame: screen.frame, visibleFrame: usable,
            rotationDegrees: screen.rotationDegrees, backingScale: screen.backingScale)
        let stale = FullscreenDisplaySample(session: session, revision: 2, validUntil: start + 12,
            observation: .ordinary(workspace: nil), beganUptime: start)
        for (index, area) in [inset, screen, inset, screen].enumerated() {
            let tick = start + Double(index + 1)
            view.updateTopology([area], uptime: tick)
            #expect(view.isVisible && !view.isCollapsed && panel.contentView === rootView)
            #expect(view.sample(screen: area, override: stale, now: Date(), uptime: tick))
            view.present(on: area, allowed: true, concealedForCapture: true)
            #expect(panel.isVisible && panel.alphaValue == 0 && panel.ignoresMouseEvents)
            #expect(panel.contentView === rootView && panel.frame.width == expandedWidth)
            #expect(panel.frame.minX >= area.visibleFrame.x && panel.frame.maxX <= area.visibleFrame.x + area.visibleFrame.width)
        }
        #expect(events == ["hold", "unknown"])
        view.updateTopology([], uptime: start + 5)
        #expect(!view.isVisible && !panel.isVisible && panel.contentView == nil)
        host.stop()
        await modules.finishStopping()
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
        // Reflow retires the old hit geometry without letting automatic
        // toolbar avoidance override the position the user just chose.
        var usable = screen.visibleFrame
        usable.y += 32
        usable.height -= 32
        let inset = ScreenGeometry(id: screen.id, frame: screen.frame, visibleFrame: usable,
            rotationDegrees: screen.rotationDegrees, backingScale: screen.backingScale)
        controller.show(on: inset, expanded: .notes, presentationID: session, open: { _ in }, close: {})
        #expect(!controller.permitsAutomaticPlacement && panel.contentView === container)
        show(nil)
        #expect(panel.frame == moved && modules.selectedDomainID == nil)
        controller.hide()
        show(nil)
        #expect(controller.window?.frame == moved)
        // Alternate a collapsed rail and expanded panel in fresh sessions.
        // Inspect the very first layout, before a run-loop turn could conceal
        // a stale frame. Never switch the user's Space or focus another app.
        let displays = SystemScreens.geometry()
        for pass in 0..<3 {
            for target in displays {
                let expanded: FullscreenToolKind? = pass == 1 ? nil : .notes
                controller.show(on: target, expanded: expanded, presentationID: UUID(),
                    concealedForCapture: true, open: { _ in }, close: {})
                let current = try #require(controller.window)
                let rootView = try #require(current.contentView)
                let hosted = try #require(rootView.subviews.first { !($0 is ColumnDragMargin) })
                #expect(current.isVisible && current.alphaValue == 0 && current.ignoresMouseEvents)
                #expect(rootView.frame.size == current.frame.size)
                #expect(hosted.frame == rootView.bounds)
                #expect(current.frame.height == 240)
                #expect(current.frame.width == (expanded == nil ? 68 : 316))
                #expect(!current.isKeyWindow)
            }
        }
        controller.hide()
        host.stop()
        await modules.finishStopping()
    }
}
