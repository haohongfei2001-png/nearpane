import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Native, unordered NSPanels. Dispatch local mouse events to the actual hit
/// receiver, never post system input or start an AX worker on the user's desktop.
@MainActor @Suite(.serialized)
struct PanelResizeGripTests {
    @Test(arguments: SurfaceEdge.allCases)
    func returningToOriginalThicknessBeforeTheFirstSaveKeepsTheLastRelease(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        let initial = window.frame
        let metric: DisplayMetric = edge.isHorizontal ? .panelHeight : .panelWidth
        let original = edge.isHorizontal ? initial.height : initial.width
        // Deliberately avoid yielding until both releases have been accepted.
        for delta: CGFloat in [32, -32] {
            let drag = try gesture(window, edge)
            try drag(.leftMouseDown, 0)
            try drag(.leftMouseDragged, delta)
            try drag(.leftMouseUp, delta)
        }
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame == initial)
        let saved = try await store.load()
        let size = try #require(saved.displays[main.id]?.measures[metric])
        #expect(size == Measure(Double(original)))
        #expect(size.value == Double(original))
        let reopened = HostSession(store: store, provider: UnavailableDesktopProvider(), includeSampleModules: false)
        await reopened.start()
        defer { reopened.stop() }
        let extent = edge.isHorizontal ? main.visibleFrame.height : main.visibleFrame.width
        let settings = reopened.panelPresentationSettings(on: main.id)
        #expect(settings.committedPanelThickness(in: extent, edge: edge) == Double(original))
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func compactHeightGripTracksTheActualWorkspaceEdge(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        try #require(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelHeight] = .init(192) })
        try #require(await host.setSurfaceMinimized(true))
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        controller.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        func hit(_ height: CGFloat) -> CGPoint {
            CGPoint(x: 60, y: edge == .top ? window.frame.height - height + 2 : height - 2)
        }
        try #require(window.frame.height == 182)
        let start = hit(182)
        let drag = try gesture(window, edge, at: start)
        #expect(content.hitTest(innerPoint(window, edge)) is PanelResizeGrip)
        try drag(.leftMouseDown, 0)
        for delta: CGFloat in [8, 16, 32] {
            try drag(.leftMouseDragged, delta)
            let stop: CGFloat = delta < 29 ? 182 : 240
            #expect(window.frame.height == stop)
            let live = hit(stop)
            #expect(content.hitTest(live) is PanelResizeGrip)
            #expect(!(content.hitTest(CGPoint(x: window.frame.width - 12, y: live.y)) is PanelResizeGrip))
        }
        try drag(.leftMouseUp, 32)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(store.value.displays[main.id]?.measures[.panelHeight]?.value == 240)
        #expect(content.hitTest(hit(240)) is PanelResizeGrip)
    }

    @Test func earlierReleaseCannotEndTheNextWorkspaceHeightPreview() async throws {
        let (host, store, controller) = await fixture(.right)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        controller.resizeNotebook(to: 190, from: 144, ended: true)
        controller.resizeNotebook(to: 222, from: 190, ended: false)
        for _ in 0..<40 where store.value.displays[main.id]?.notebookHeight != 190 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await host.finishConfigurationSaving())
        await Task.yield()
        #expect(store.value.displays[main.id]?.notebookHeight == 190)
        #expect(host.panelPresentationSettings(on: main.id).preferredNotebookHeight == 222)
        controller.resizeNotebook(to: 190, from: 190, ended: true)
        #expect(host.panelPresentationSettings(on: main.id).preferredNotebookHeight == 190)
    }

    @Test func lostReleaseCannotAuthorizeTheNextApplicationDrag() {
        let pointer = PanelResizePointer()
        pointer.begin(41)
        #expect(pointer.owns(41))
        #expect(!pointer.owns(42))
        pointer.begin(43)
        pointer.end(41)
        #expect(pointer.owns(43))
        pointer.end(43)
        #expect(!pointer.owns(43))
    }

    @Test func notebookGripWithdrawsAStaleDragWhenNoResizeRangeRemains() async throws {
        let (host, store, controller) = await fixture(.right)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let panel = try #require(controller.window)
        let layout = DualSurfaceLayout(width: 340, height: 320, enabledModuleIDs: [BuiltinCatalog.memo],
            favoriteButtonCount: 1, activeModuleID: BuiltinCatalog.memo, notesHeight: 160, edge: .right)
        let notes = try #require(layout.content.frame(for: BuiltinCatalog.memo))
        let size = panel.frame.size
        controller.configureNotebookGrip(layout: layout, viewport: .init(width: 340, height: 320),
            size: size, enabled: true, anchor: .top)
        let view = try #require(panel.contentView)
        let grip = try #require(view.subviews.compactMap { $0 as? PanelResizeGrip }
            .first { $0.frame.width == notes.width - 20 && $0.frame.height == 5 && !$0.isHidden })
        let start = view.convert(CGPoint(x: grip.frame.midX, y: grip.frame.midY), to: nil)
        func mouse(_ type: NSEvent.EventType, _ y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: start.x, y: start.y + y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        grip.mouseDown(with: try mouse(.leftMouseDown, 0))
        #expect(grip.dragging)
        grip.mouseDragged(with: try mouse(.leftMouseDragged, -50))
        try #require(grip.dragging)
        #expect(host.panelPresentationSettings(on: main.id).preferredNotebookHeight == 210)
        let other = layout.content.contentHeight - notes.height
        controller.configureNotebookGrip(layout: layout, viewport: .init(width: 340, height: other + 112),
            size: size, enabled: true, anchor: .top)
        #expect(!grip.dragging && grip.isHidden && grip.superview == nil)
        #expect(host.panelPresentationSettings(on: main.id).preferredNotebookHeight == 144)
        grip.mouseUp(with: try mouse(.leftMouseUp, 60))
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(try await store.load().displays[main.id]?.notebookHeight == nil)
    }

    private let main = ScreenGeometry(id: "grip-main", frame: .init(width: 1440, height: 900),
        visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840), backingScale: 2)
    private let other = ScreenGeometry(id: "grip-other", frame: .init(x: -1280, y: 60, width: 1280, height: 960),
        visibleFrame: .init(x: -1280, y: 84, width: 1280, height: 912), backingScale: 1)

    private func fixture(_ edge: SurfaceEdge) async -> (HostSession, MemoryConfigurationStore, EdgeWindowController) {
        _ = NSApplication.shared
        var configuration = HostConfiguration()
        configuration.preferredDisplayID = main.id
        configuration.edge = edge
        let enabled = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.screenshots]
        configuration.modules = BuiltinCatalog.productManifests.map {
            ModulePreference(id: $0.id, enabled: enabled.contains($0.id), pinned: false)
        }
        let store = MemoryConfigurationStore(configuration)
        let host = HostSession(store: store, provider: UnavailableDesktopProvider(), includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        return (host, store, controller)
    }

    private func innerPoint(_ window: NSWindow, _ edge: SurfaceEdge) -> CGPoint {
        let size = window.frame.size
        switch edge {
        case .left: return CGPoint(x: size.width - 2, y: size.height / 2)
        case .right: return CGPoint(x: 2, y: size.height / 2)
        case .top: return CGPoint(x: size.width / 2, y: 2)
        case .bottom: return CGPoint(x: size.width / 2, y: size.height - 2)
        }
    }

    private func gesture(_ window: NSWindow, _ edge: SurfaceEdge, at point: CGPoint? = nil) throws -> (NSEvent.EventType, CGFloat) throws -> Void {
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        let hit = point ?? innerPoint(window, edge)
        let grip = try #require(content.hitTest(hit) as? PanelResizeGrip)
        let start = window.convertPoint(toScreen: hit)
        return { type, increase in
            var point = start
            switch edge {
            case .left: point.x += increase
            case .right: point.x -= increase
            case .top: point.y -= increase
            case .bottom: point.y += increase
            }
            // The moving panel changes local coordinates between press, drag and up.
            let event = try #require(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: point),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            switch type {
            case .leftMouseDown: grip.mouseDown(with: event)
            case .leftMouseDragged: grip.mouseDragged(with: event)
            case .leftMouseUp: grip.mouseUp(with: event)
            default: Issue.record("Unexpected local resize event")
            }
        }
    }

    private func checkBoundary(_ window: NSWindow, _ screen: ScreenGeometry, _ host: HostSession) throws {
        let rect = window.frame
        let live = SurfaceRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        let screens = [main, other]
        var presentation = PublicBoundaryPresentation()
        presentation.commit([screen.id: live], screens: screens, configuration: host.configuration, fullscreenDisplays: [])
        let reservations = try presentation.reservations(configuration: host.configuration, screens: screens)
        #expect(reservations.map(\.displayID) == [screen.id])
        let boundary = try #require(reservations.first)
        let inset = host.configuration.edge == .top ? 0 : WorkbenchVisualPolicy.outerEdgeInset
        let expected = (host.configuration.edge.isHorizontal ? live.height + inset : live.width + inset)
            + DesktopWorkArea.avoidanceClearance
        let actual = host.configuration.edge.isHorizontal
            ? boundary.usable.height - boundary.ordinary.height : boundary.usable.width - boundary.ordinary.width
        #expect(abs(expected - actual) <= 1)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func ordinaryWindowNegotiationKeepsTheDragPreviewAndSavesTheRequestedWidth(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        #expect(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelWidth] = Measure(420) })
        controller.ordinaryWindowThicknessLimit = 300
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        let window = try #require(controller.window)
        #expect(window.frame.width == 300)
        let original = store.value
        let click = try gesture(window, edge)
        try click(.leftMouseDown, 0)
        try click(.leftMouseUp, 0)
        await Task.yield()
        #expect(store.value == original)
        let committed = try #require(controller.committedPresentation?.frame)
        let drag = try gesture(window, edge)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, 40)
        #expect(window.frame.width == 340 && controller.committedPresentation?.frame == committed)
        #expect(store.value == original)
        // Another application's demand changes during the same physical
        // gesture. The preview continues; only release commits a new budget.
        controller.ordinaryWindowThicknessLimit = 280
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame.width == 340 && controller.committedPresentation?.frame == committed)
        try drag(.leftMouseUp, 40)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(store.value.displays[main.id]?.measures[.panelWidth] == Measure(340))
        #expect(window.frame.width == 280 && controller.committedPresentation?.frame == window.frame)
        controller.ordinaryWindowThicknessLimit = nil
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame.width == 340)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func constrainedTwoLaneRailKeepsAllKeysAndTheReleasedWorkspaceWidth(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        try #require(await host.setShowsDotShortcut(true))
        try #require(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelWidth] = Measure(240) })
        let window = try #require(controller.window)
        func fit(_ allowance: Double?) {
            controller.ordinaryWindowThicknessLimit = allowance
            controller.place(on: main, primary: main.id, content: .toolsOnly)
        }
        controller.domainSelection.closeDomain()
        fit(100)
        #expect(window.frame.width == 68)
        try #require(await host.setSurfaceMinimized(true))
        fit(nil)
        let original = store.value
        for allowance in [68.0, 100, 127, 128] {
            fit(allowance)
            #expect(window.frame.width == (allowance < 128 ? 68 : 128))
        }
        controller.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        fit(100)
        #expect(window.frame.width == 68 && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        fit(nil)
        #expect(window.frame.width == 376 && store.value == original)
        fit(360)
        #expect(window.frame.width == 360)
        let drag = try gesture(window, edge)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, 20)
        #expect(window.frame.width == 380 && store.value == original)
        try drag(.leftMouseUp, 20)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        fit(360)
        #expect(window.frame.width == 360)
        #expect(store.value.displays[main.id]?.measures[.panelWidth] == Measure(244))
        fit(nil)
        #expect(window.frame.width == 380)
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func heightNegotiationKeepsButtonEntryAndRestoresSelectionAndRequestedSize(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        #expect(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelHeight] = Measure(240) })
        let original = store.value
        controller.ordinaryWindowThicknessLimit = 100
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let outer = edge == .top ? window.frame.maxY : window.frame.minY
        #expect(window.frame.height == WorkbenchViewport.columnWidth && store.value == original)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        controller.ordinaryWindowThicknessLimit = 30
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame.height == WorkbenchViewport.columnWidth && store.value == original)
        #expect((edge == .top ? window.frame.maxY : window.frame.minY) == outer)
        controller.ordinaryWindowThicknessLimit = 160
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame.height == 160 && store.value == original)
        let committed = try #require(controller.committedPresentation?.frame)
        let drag = try gesture(window, edge)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, 40)
        #expect(window.frame.height == 200 && controller.committedPresentation?.frame == committed)
        controller.ordinaryWindowThicknessLimit = 150
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame.height == 200 && store.value == original)
        try drag(.leftMouseUp, 40)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(store.value.displays[main.id]?.measures[.panelHeight] == Measure(200))
        #expect(window.frame.height == 150)
        controller.ordinaryWindowThicknessLimit = nil
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame.height == 200)
        #expect((edge == .top ? window.frame.maxY : window.frame.minY) == outer)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        try checkBoundary(window, main, host)
    }

    @Test(arguments: SurfaceEdge.allCases)
    func innerEdgeChangesLiveAndCommitsOnlyTheChangedAxisOnRelease(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let editor = NSTextView(frame: .init(x: 16, y: 16, width: 140, height: 40))
        content.addSubview(editor)
        editor.string = "原位保留当前选区"
        editor.setSelectedRange(NSRange(location: 2, length: 3))
        try #require(window.makeFirstResponder(editor))
        defer { window.makeFirstResponder(nil) }
        func anchor(_ frame: CGRect) -> CGFloat {
            switch edge {
            case .left: frame.minX
            case .right: frame.maxX
            case .top: frame.maxY
            case .bottom: frame.minY
            }
        }
        let initial = window.frame
        let original = store.value
        var settledFrames = [CGRect]()
        controller.placementDidSettle = { settledFrames.append(window.frame) }
        let click = try gesture(window, edge)
        try click(.leftMouseDown, 0)
        try click(.leftMouseUp, 0)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(store.value == original && window.frame == initial)
        #expect(settledFrames.isEmpty)
        let thickness = edge.isHorizontal ? initial.height : initial.width
        let drag = try gesture(window, edge)
        try drag(.leftMouseDown, 0)
        for distance: CGFloat in [17, 48, 32] {
            try drag(.leftMouseDragged, distance)
            #expect(anchor(window.frame) == anchor(initial))
            #expect((edge.isHorizontal ? window.frame.height : window.frame.width) == thickness + distance)
            #expect(store.value == original)
            try checkBoundary(window, main, host)
        }
        // The last drag frame may already have been processed while pressed.
        let held = window.frame
        #expect(settledFrames.isEmpty)
        try drag(.leftMouseUp, 32)
        #expect(settledFrames == [held])
        // A repeated mouse-up must not settle a finished gesture twice.
        try drag(.leftMouseUp, 32)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(settledFrames == [held])
        let metric: DisplayMetric = edge.isHorizontal ? .panelHeight : .panelWidth
        #expect(store.value.displays[main.id]?.measures[metric] == Measure(Double(thickness) + 32))
        #expect(store.value.displays[main.id]?.measures[edge.isHorizontal ? .panelWidth : .panelHeight] == nil)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        #expect(window.firstResponder === editor && editor.selectedRange() == NSRange(location: 2, length: 3))
        #expect(editor.string == "原位保留当前选区")
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test func crossingAButtonRowThresholdKeepsTheGrabbedEdgeUnderThePointerUntilRelease() async throws {
        let (host, store, controller) = await fixture(.right)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        // Four full-size keys fit at 240 pt. Start just below that threshold,
        // then cross it in both directions while the user still holds the grip.
        #expect(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelWidth] = Measure(232) })
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        try #require(window.frame.width == 232)
        let short = ScreenGeometry(id: main.id, frame: main.frame,
            visibleFrame: .init(x: 0, y: 620, width: 1440, height: 250), backingScale: main.backingScale)
        let normalWidth = window.frame.width
        controller.place(on: short, primary: short.id, content: .toolsOnly)
        let column = window.frame
        try #require(column.width == normalWidth + CGFloat(128 + DualSurfacePolicy.boardGap))
        let drag = try gesture(window, .right)
        try drag(.leftMouseDown, 0)
        for distance: CGFloat in [2, 7, 8, 10, 4, 60] {
            try drag(.leftMouseDragged, distance)
            #expect(window.frame.minX == column.minX - distance && window.frame.maxX == column.maxX)
            #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        }
        var extraFits = 0
        controller.placementDidSettle = { extraFits += 1 }
        let held = window.frame
        try drag(.leftMouseUp, 60)
        // Switching out of the column already changes the placement on release.
        #expect(window.frame != held && extraFits == 0)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(window.frame.width == normalWidth + 60 && window.frame.maxX == column.maxX)
        #expect(store.value.displays[main.id]?.measures[.panelWidth] == Measure(Double(normalWidth) + 60))
        #expect(!store.value.surfaceMinimized && !window.isVisible)
    }

    @Test(arguments: SurfaceEdge.allCases)
    func hidingDuringResizeDiscardsThePreviewAndIgnoresALateRelease(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        let initial = window.frame
        let original = store.value
        let thickness = edge.isHorizontal ? initial.height : initial.width
        var settledFrames = [CGRect]()
        controller.placementDidSettle = { settledFrames.append(window.frame) }

        let abandoned = try gesture(window, edge)
        try abandoned(.leftMouseDown, 0)
        try abandoned(.leftMouseDragged, 48)
        #expect(controller.isResizing)
        #expect((edge.isHorizontal ? window.frame.height : window.frame.width) == thickness + 48)
        #expect(controller.committedPresentation?.frame == initial && store.value == original)

        // Capture exposure, permission handoff and host withdrawal all share
        // this path. No mouse-up is required to release the frozen geometry.
        controller.hide()
        #expect(!controller.isResizing && !window.isVisible)
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame == initial && controller.committedPresentation?.frame == initial)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)

        try abandoned(.leftMouseUp, 48)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(store.value == original && window.frame == initial && settledFrames.isEmpty)

        // The same mounted grip remains usable; only the new completed
        // gesture may replace the saved size and publish its reservation.
        let next = try gesture(window, edge)
        try next(.leftMouseDown, 0)
        try next(.leftMouseDragged, 24)
        let completed = window.frame
        try next(.leftMouseUp, 24)
        try next(.leftMouseUp, 24)
        controller.hide()
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        let metric: DisplayMetric = edge.isHorizontal ? .panelHeight : .panelWidth
        #expect(store.value.displays[main.id]?.measures[metric] == Measure(Double(thickness) + 24))
        #expect(store.value.displays[main.id]?.measures[edge.isHorizontal ? .panelWidth : .panelHeight] == nil)
        #expect(settledFrames == [completed] && window.frame == completed)
        #expect(controller.committedPresentation?.frame == completed && !controller.isResizing)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test func switchingScaleAndOriginPublishesCompleteBackingWithoutAnotherLayoutTick() async throws {
        let (host, store, controller) = await fixture(.right)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        let root = try #require(window.contentView)
        let saved = store.value
        for _ in 0..<8 {
            for screen in [other, main] {
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                let frame = window.frame
                #expect(controller.window === window && window.contentView === root)
                #expect(root.bounds.size == frame.size)
                #expect(root.subviews.filter { !($0 is PanelDragMargin) }.contains { $0.frame == root.bounds })
                #expect(abs(frame.maxX - screen.visibleFrame.x - screen.visibleFrame.width) <= 1)
                #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
            }
        }
        #expect(saved == store.value)
    }

    @Test func changingDisplaysCancelsAnOldDragAndTheMinimizedRailKeepsTheExpandedWidth() async throws {
        let (host, store, controller) = await fixture(.right)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        var extraFits = 0
        controller.placementDidSettle = { extraFits += 1 }
        let old = try gesture(window, .right)
        try old(.leftMouseDown, 0)
        try old(.leftMouseDragged, 70)
        #expect(await host.setPlacement(edge: .left, displayID: other.id))
        controller.place(on: other, primary: other.id, content: .toolsOnly)
        let migrated = store.value
        try old(.leftMouseUp, 70)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(store.value == migrated && extraFits == 0)
        #expect(await host.setSurfaceMinimized(true))
        controller.place(on: other, primary: other.id, content: .toolsOnly)
        let rail = window.frame
        #expect(rail.width == CGFloat(WorkbenchViewport.columnWidth))
        #expect(!(window.contentView?.hitTest(innerPoint(window, .left)) is PanelResizeGrip))
        try checkBoundary(window, other, host)
        controller.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: other, primary: other.id, content: .toolsOnly)
        let open = window.frame
        let drag = try gesture(window, .left)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, 52)
        try drag(.leftMouseUp, 52)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        let width = open.width - CGFloat(WorkbenchViewport.columnInset) + 52
        #expect(store.value.displays[other.id]?.measures[.panelWidth] == Measure(Double(width)))
        #expect(store.value.displays[main.id]?.measures[.panelWidth] == nil)
        #expect(window.frame.minX == rail.minX && window.frame.width == open.width + 52)
        try checkBoundary(window, other, host)
        controller.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: other, primary: other.id, content: .toolsOnly)
        #expect(window.frame.size == rail.size && store.value.surfaceMinimized)
        try checkBoundary(window, other, host)
        #expect(await host.setSurfaceMinimized(false))
        controller.place(on: other, primary: other.id, content: .toolsOnly)
        #expect(window.frame.width == width && window.frame.minX == rail.minX)
        #expect(!window.isVisible && !window.isKeyWindow)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func systemThumbnailsWaitForReleaseWhileTheGrabbedEdgeFollowsThePointer(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        let original = store.value
        let initialWidth = window.frame.width
        let drag = try gesture(window, edge)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, 20)
        let held = window.frame
        let obstacle = CGRect(x: edge == .left ? held.minX : held.maxX - 110,
            y: held.maxY - 240, width: 110, height: 140)
        for frames in [[obstacle], [], [obstacle]] {
            controller.nativeStageThumbnailFrames = frames
            controller.place(on: main, primary: main.id, content: .toolsOnly)
            #expect(window.frame == held)
        }
        try drag(.leftMouseDragged, 12)
        #expect(window.frame.width == initialWidth + 12)
        #expect(window.frame.maxY == held.maxY)
        #expect(edge == .left ? window.frame.minX == held.minX : window.frame.maxX == held.maxX)
        #expect(store.value == original)
        try drag(.leftMouseUp, 12)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(controller.hasPlacement && !window.frame.intersects(obstacle))
        #expect(window.frame.maxY == held.maxY)
        #expect(store.value.displays[main.id]?.measures[.panelWidth] == Measure(Double(initialWidth) + 12))
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
    }

    @Test func aChangedSafeAreaCancelsTheFrozenDragWithoutSavingItsPreview() async throws {
        let (host, store, controller) = await fixture(.right)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let window = try #require(controller.window)
        let initial = window.frame
        let original = store.value
        let drag = try gesture(window, .right)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, 48)
        let constrained = ScreenGeometry(id: main.id, frame: main.frame,
            visibleFrame: .init(x: 0, y: 30, width: 224, height: 840), backingScale: main.backingScale)
        controller.place(on: constrained, primary: main.id, content: .toolsOnly)
        #expect(window.frame.minX >= 0 && window.frame.maxX <= 224)
        try drag(.leftMouseUp, 48)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(store.value == original)
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame == initial)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func resizingAConstrainedColumnCommitsItsVisibleWidthWithoutJumpingOnRelease(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        #expect(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelWidth] = Measure(420) })
        #expect(await host.setSurfaceMinimized(true))
        let screen = ScreenGeometry(id: main.id, frame: main.frame,
            visibleFrame: .init(x: 0, y: 30, width: 430, height: 840), backingScale: main.backingScale)
        controller.place(on: screen, primary: main.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: screen, primary: main.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let initial = window.frame
        let original = store.value
        #expect(initial.width == 402)
        let click = try gesture(window, edge)
        try click(.leftMouseDown, 0)
        try click(.leftMouseUp, 0)
        #expect(store.value == original && window.frame == initial)
        let drag = try gesture(window, edge)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, -12)
        let preview = window.frame
        #expect(preview.width == initial.width - 12 && store.value == original)
        try drag(.leftMouseUp, -12)
        #expect(window.frame == preview)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(window.frame == preview)
        #expect(store.value.displays[main.id]?.measures[.panelWidth] == Measure(314))
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame.width == preview.width)
    }

    @Test func aTemporaryStageWidthUsesVisibleDragCoordinatesAndDoesNotSaveAnUnchangedResult() async throws {
        let (host, store, controller) = await fixture(.right)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        #expect(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelWidth] = Measure(420) })
        #expect(await host.setSurfaceMinimized(true))
        controller.nativeStageThumbnailFrames = [.init(x: 1098, y: 720, width: 90, height: 150)]
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let initial = window.frame
        let original = store.value
        try #require(Double(initial.width) == 168 + WorkbenchViewport.columnInset)
        #expect(Double(initial.maxY) == main.visibleFrame.y + main.visibleFrame.height)
        let drag = try gesture(window, .right)
        try drag(.leftMouseDown, 0)
        try drag(.leftMouseDragged, 8)
        #expect(window.frame.width == initial.width + 8)
        try drag(.leftMouseDragged, 0)
        #expect(window.frame == initial)
        try drag(.leftMouseUp, 0)
        let limit = try gesture(window, .right)
        try limit(.leftMouseDown, 0)
        try limit(.leftMouseDragged, -12)
        #expect(window.frame == initial)
        try limit(.leftMouseUp, -12)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
        #expect(window.frame == initial && store.value == original)
        controller.nativeStageThumbnailFrames = []
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(Double(window.frame.width) == 420 + WorkbenchViewport.columnInset)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func narrowExpandedColumnLeavesRealDesktopSpaceAndRestoresTheSavedWidth(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        #expect(await host.updateDisplaySettings(id: main.id) { $0.measures[.panelWidth] = Measure(420) })
        #expect(await host.setSurfaceMinimized(true))
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let expanded = window.frame
        let original = store.value
        #expect(Double(expanded.width) == 420 + WorkbenchViewport.columnInset)
        for width in [224.0, 430.0] {
            let screen = ScreenGeometry(id: main.id, frame: main.frame,
                visibleFrame: .init(x: 0, y: 30, width: width, height: 840), backingScale: main.backingScale)
            controller.place(on: screen, primary: main.id, content: .toolsOnly)
            let frame = window.frame
            #expect(frame.width + DesktopWorkArea.avoidanceClearance + PanelSizeMetrics.minimumSide <= width)
            #expect(edge == .left ? frame.minX == 0 : Double(frame.maxX) == width)
            var presentation = PublicBoundaryPresentation()
            presentation.commit([main.id: .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)],
                screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
            let reservation = try #require(presentation.reservations(configuration: host.configuration, screens: [screen]).first)
            #expect(reservation.ordinary.width >= PanelSizeMetrics.minimumSide)
            #expect(store.value == original)
        }
        controller.place(on: main, primary: main.id, content: .toolsOnly)
        #expect(window.frame == expanded)
        #expect(store.value == original && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
    }
}
