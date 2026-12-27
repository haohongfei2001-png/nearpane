import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Production NSPanel integration with synthetic AppKit thumbnail rectangles.
/// This does not claim that the operating system moved its Stage Manager UI.
@MainActor @Suite(.serialized)
struct NativeStagePanelPlacementTests {
    @Test func magnifyingThumbnailsDoNotResizeOrRemountTheExpandedPanel() async throws {
        _ = NSApplication.shared
        let (host, store) = await makeHost(edge: .right, minimized: true)
        let controller = EdgeWindowController(host: host)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let screen = fixtureScreen
        func place() { controller.place(on: screen, primary: screen.id, content: .toolsOnly) }
        place()
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
        place()
        let initial = try #require(controller.requestedFrame)
        let saved = store.value
        var observation = StageManagerThumbnailObservation()
        let thumb = CGRect(x: visibleFrame.maxX - 138, y: initial.maxY - 272, width: 112, height: 112)
        func update(_ frames: [CGRect]) {
            controller.nativeStageThumbnailFrames = observation.placementFrames(frames, on: [visibleFrame])
            place()
        }
        update([thumb])
        let settled = try #require(controller.requestedFrame)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let native = window.frame
        try #require(settled.height < initial.height && settled.width > WorkbenchViewport.columnWidth)
        for step in 0..<64 {
            let delta = CGFloat(abs(15 - (step % 31)))
            let hover = thumb.insetBy(dx: -delta, dy: -delta)
            update(step == 32 ? [] : [hover])
            #expect(controller.requestedFrame == settled && window.frame == native)
            #expect(window.contentView === content && !settled.intersects(hover))
        }
        update([])
        #expect(controller.requestedFrame == settled)
        update([])
        #expect(controller.requestedFrame == initial)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo && store.value == saved)
    }

    @Test func aBlockedWorkspaceKeepsTheSelectorAndRestoresTheSelectedDomainWithoutSavingGeometry() async throws {
        _ = NSApplication.shared
        let (host, store) = await makeHost(edge: .right)
        let bounds = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: fixtureScreen.id, frame: bounds, visibleFrame: bounds)
        let controller = EdgeWindowController(host: host)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let original = window.frame, saved = store.value

        // Every full workspace intersects these real-sized edge slots, but
        // the 68 pt selector fits beside them with the complete 8 pt clearance.
        controller.nativeStageThumbnailFrames = [0.0, 300, 600].map {
            CGRect(x: 1220, y: $0, width: 144, height: 300)
        }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(controller.hasPlacement && controller.placementNeedsRecovery)
        #expect(Double(window.frame.width) == WorkbenchViewport.columnWidth)
        #expect(window.frame.maxX == original.maxX && window.frame.maxY == original.maxY)
        #expect(controller.nativeStageThumbnailFrames.allSatisfy { window.frame.minX - $0.maxX == 8 })
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo && store.value == saved)
        #expect(controller.unavailablePlacementDisplayID == screen.id)

        controller.domainSelection.selectManually(BuiltinCatalog.screenshots)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(Double(window.frame.width) == WorkbenchViewport.columnWidth)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        controller.nativeStageThumbnailFrames = []
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(!controller.placementNeedsRecovery && controller.unavailablePlacementDisplayID == nil)
        #expect(window.frame.width == original.width && window.frame.maxX == original.maxX)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots && store.value == saved)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func occupiedEdgeReusesTheFloatingPanelAndRestoresItsGeometry(edge: SurfaceEdge) async throws {
        _ = NSApplication.shared
        let (host, store) = await makeHost(edge: edge)
        // An ordered NSPanel is constrained by AppKit's real menu bar and
        // Dock. Keep the synthetic thumbnails in that same coordinate space.
        let display = try #require(SystemScreens.geometry().first)
        let bounds = display.visibleFrame
        let screen = ScreenGeometry(id: fixtureScreen.id, frame: display.frame, visibleFrame: bounds,
                                    rotationDegrees: display.rotationDegrees, backingScale: display.backingScale)
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        func place() { controller.place(on: screen, primary: screen.id, content: .toolsOnly) }
        place()
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
        place()
        controller.presentIfNeeded()
        let panel = try #require(controller.window)
        let initial = panel.frame, saved = store.value
        let content = try #require(panel.contentView)
        let tileWidth = min(140, bounds.width / 4)
        let tileHeight = bounds.height / 3
        let tileX = edge == .left ? bounds.x : bounds.x + bounds.width - tileWidth
        let blockedEdge = (0..<3).map { index in
            CGRect(x: tileX, y: bounds.y + Double(index) * tileHeight, width: tileWidth, height: tileHeight)
        }
        controller.nativeStageThumbnailFrames = blockedEdge
        place()
        let overlay = panel.frame
        #expect(panel.isVisible && panel.level == .floating && !panel.ignoresMouseEvents)
        #expect(controller.hasPlacement && !panels.isSidebarMinimized && !controller.placementNeedsRecovery)
        #expect(controller.unavailablePlacementDisplayID == nil && panel.contentView === content)
        #expect(overlay.height == WorkbenchButtonGrid.minimumHeight && overlay.width > WorkbenchViewport.columnWidth)
        #expect(overlay.maxY == initial.maxY)
        let requested = try #require(controller.requestedFrame)
        let safeTop = CGFloat(bounds.y + bounds.height)
        #expect(requested.maxY == safeTop)
        #expect(overlay.maxY == requested.maxY, "initial=\(initial) accepted=\(overlay) requested=\(requested) visible=\(bounds)")
        #expect(blockedEdge.contains { $0.intersects(overlay) })
        #expect(edge == .left ? overlay.minX == initial.minX : overlay.maxX == initial.maxX)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo && store.value == saved)
        for _ in 0..<8 { place(); #expect(panel.frame == overlay && panel.contentView === content) }

        panels.refresh = { place() }
        await panels.toggleSidebarMinimization()
        place()
        #expect(panels.isSidebarMinimized && panel.isVisible)
        #expect(panel.frame.size == CGSize(width: WorkbenchViewport.columnWidth, height: WorkbenchButtonGrid.minimumHeight))
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
        place()
        #expect(panel.frame == overlay && !panels.isSidebarMinimized)
        controller.nativeStageThumbnailFrames = []
        place()
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        #expect(host.configuration.surfaceMinimized)
        #expect(panel.isVisible && panel.frame.height > overlay.height && panel.contentView === content)
        controller.removePlacement()
        #expect(!controller.hasPlacement && !controller.placementNeedsRecovery && controller.unavailablePlacementDisplayID == nil)
    }

    @Test(arguments: [false, true])
    func aNarrowWorkspacePreservesTheTopAnchorBeforeTryingALowerStageSlot(minimized: Bool) async throws {
        _ = NSApplication.shared
        let (host, store) = await makeHost(edge: .right, minimized: minimized)
        defer { host.stop() }
        #expect(await host.updateDisplaySettings(id: fixtureScreen.id) { $0.measures[.panelWidth] = Measure(420) })
        let bounds = SurfaceRect(width: 1680, height: 900)
        let screen = ScreenGeometry(id: fixtureScreen.id, frame: bounds, visibleFrame: bounds)
        let controller = EdgeWindowController(host: host)
        defer { controller.removePlacement(); controller.close() }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let initial = window.frame
        let saved = store.value
        // Exactly 240 pt of usable content, the selector and both gaps.
        let thumbnail = CGRect(x: 1266, y: 750, width: 90, height: 150)
        controller.nativeStageThumbnailFrames = [thumbnail]
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(Double(window.frame.width) == 240 + WorkbenchViewport.columnInset)
        #expect(window.frame.maxX == initial.maxX && window.frame.maxY == initial.maxY)
        #expect(window.frame.maxY == 900)
        #expect(Double(window.frame.minX - thumbnail.maxX) == DesktopWorkArea.avoidanceClearance)
        #expect(store.value == saved && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        controller.nativeStageThumbnailFrames = []
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(window.frame == initial && store.value == saved)
    }

    @Test(arguments: [false, true])
    func selectionBeforeFirstPlacementOpensTheCompactWorkspace(embedded: Bool) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = embedded ? EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root) : nil
        let (host, store) = await makeHost(edge: .right)
        let controller = EdgeWindowController(host: host, modules: modules)
        defer { controller.close(); host.stop() }
        let screen = fixtureScreen
        let session = controller.domainSelection
        if let modules { #expect(session === modules.domainSelection) }
        let before = store.value
        let panel = try #require(controller.window)
        let settings = host.panelPresentationSettings(on: screen.id)
        let anchor = try #require(settings.panel(on: screen, fallbackEdge: .right))
        let right = anchor.x + anchor.width, top = anchor.y + anchor.height
        let obstruction = CGRect(x: right - 160, y: top - 300, width: 160, height: 100)
        controller.nativeStageThumbnailFrames = [obstruction]
        session.selectManually(BuiltinCatalog.memo)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(controller.domainSelection === session)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        #expect(controller.temporarilyExpanded)
        #expect(panel.frame.width > WorkbenchViewport.columnWidth)
        #expect(abs(panel.frame.maxX - right) <= 1 && !panel.frame.intersects(obstruction))
        #expect(!panel.isVisible && store.value == before)
        if embedded {
            controller.place(on: screen, primary: "other", content: .toolsOnly)
            #expect(controller.domainSelection !== session)
            #expect(controller.domainSelection.activeModuleID == nil)
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            #expect(controller.domainSelection === session)
            #expect(session.activeModuleID == BuiltinCatalog.memo)
        }
    }

    @Test(arguments: [false, true])
    func automaticReflowWaitsForTheMountedChineseInputClientToCommit(ordinaryWindow: Bool) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        let bounds = SurfaceRect(x: 10_000, y: 40, width: 1440, height: 900)
        let screen = ScreenGeometry(id: "ime-placement", frame: bounds, visibleFrame: bounds)
        var config = HostConfiguration()
        config.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.memo, BuiltinCatalog.tasks].contains($0.id))
        }
        var settings = DisplaySettings()
        settings.edge = .right
        if ordinaryWindow { settings.measures[.panelWidth] = Measure(356) }
        config.displays[screen.id] = settings
        let store = MemoryConfigurationStore(config)
        let host = modules.makeHost(store: store)
        await host.start()
        let controller = EdgeWindowController(host: host, modules: modules)
        defer { controller.close(); host.stop() }
        func place() { controller.place(on: screen, primary: screen.id, content: .toolsOnly) }
        place()
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
        place()
        controller.presentIfNeeded()
        let panel = try #require(controller.window)
        let content = try #require(panel.contentView)
        func find(_ view: NSView) -> NotebookTextEditor.TextView? {
            if let text = view as? NotebookTextEditor.TextView { return text }
            for child in view.subviews { if let text = find(child) { return text } }
            return nil
        }
        for _ in 0..<50 where find(content) == nil {
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let paper = try #require(find(content))
        let original = panel.frame, saved = store.value
        try #require(panel.makeFirstResponder(paper))
        paper.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                            replacementRange: NSRange(location: 0, length: 0))
        let band = CGRect(x: original.maxX - 174, y: original.maxY - 264, width: 174, height: 100)
        let widthLimit = Double(original.width) - 40
        for index in 0..<48 {
            let narrow = index.isMultiple(of: 2)
            if ordinaryWindow { controller.ordinaryWindowThicknessLimit = narrow ? widthLimit : nil }
            else { controller.nativeStageThumbnailFrames = narrow ? [band] : [] }
            place()
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(12))
            try #require(panel.firstResponder === paper && find(content) === paper)
            try #require(paper.hasMarkedText() && paper.markedRange() == NSRange(location: 0, length: 5))
            #expect(panel.frame == original)
            #expect(modules.notebook.continuousText.isEmpty)
        }
        if ordinaryWindow { controller.ordinaryWindowThicknessLimit = widthLimit }
        else { controller.nativeStageThumbnailFrames = [band] }
        place()
        #expect(panel.frame == original && paper.hasMarkedText())
        paper.insertText("中", replacementRange: paper.markedRange())
        for _ in 0..<50 where modules.notebook.continuousText != "中" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!paper.hasMarkedText() && modules.notebook.continuousText == "中")
        place()
        #expect(panel.frame.maxX == original.maxX && panel.frame.maxY == original.maxY)
        if ordinaryWindow {
            // Six keys no longer fit. Snap down to five, preserving the saved six.
            #expect(original.width == 356 && widthLimit == 316)
            #expect(panel.frame.width == 298 && Double(panel.frame.width) <= widthLimit)
        }
        else { #expect(panel.frame.width == original.width + WorkbenchViewport.columnInset && !panel.frame.intersects(band)) }
        #expect(panel.firstResponder === paper && find(content) === paper)
        #expect(store.value == saved && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        controller.close()
        host.stop()
        await modules.finishStopping()
    }

    @Test(arguments: SurfaceEdge.allCases)
    func actualPanelSharesTheEdgeWithoutDriftOrSavingTemporaryGeometry(edge: SurfaceEdge) async throws {
        _ = NSApplication.shared
        let (host, store) = await makeHost(edge: edge, floating: edge.isHorizontal)
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let screen = fixtureScreen
        // A short horizontal selector is normally centered, clear of either
        // system thumbnail rail. A real secondary-display floating placement
        // can overlap that rail without inventing a central system thumbnail.
        let primary = edge.isHorizontal ? "primary-display" : screen.id
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let originalRequest = try #require(controller.requestedFrame)
        let originalFrame = window.frame
        let configuration = host.configuration, persisted = store.value
        let thumbnails = thumbnailColumn(overlapping: originalRequest, edge: edge)
        try #require(thumbnails.contains { originalRequest.intersects($0) })

        controller.nativeStageThumbnailFrames = thumbnails
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        let adjustedRequest = try #require(controller.requestedFrame)
        let adjustedFrame = window.frame
        #expect(adjustedRequest != originalRequest)
        if edge.isHorizontal {
            #expect(adjustedRequest.minY == originalRequest.minY && adjustedRequest.height == originalRequest.height)
            #expect(adjustedFrame.minY == originalFrame.minY && adjustedFrame.height == originalFrame.height)
        } else {
            #expect(adjustedRequest.maxY == originalRequest.maxY)
            #expect(adjustedRequest.height < originalRequest.height && adjustedRequest.height >= WorkbenchButtonGrid.minimumHeight)
            #expect(Double(adjustedRequest.width) == Double(originalRequest.width) + WorkbenchViewport.columnInset)
            #expect(edge == .left ? adjustedFrame.minX == originalFrame.minX : adjustedFrame.maxX == originalFrame.maxX)
        }
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        #expect(visibleFrame.contains(adjustedRequest) && visibleFrame.contains(adjustedFrame))
        for thumbnail in thumbnails {
            #expect(!adjustedRequest.intersects(thumbnail))
            #expect(!adjustedFrame.intersects(thumbnail))
        }
        #expect(controller.window === window && window.contentView === content)
        #expect(host.configuration == configuration && store.value == persisted)

        // The same real screen and user settings must remain the placement
        // baseline; applying an offset to the last frame would drift here.
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        #expect(controller.requestedFrame == adjustedRequest && window.frame == adjustedFrame)
        controller.nativeStageThumbnailFrames = []
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        #expect(controller.requestedFrame == originalRequest && window.frame == originalFrame)
        #expect(host.configuration == configuration && store.value == persisted)
    }

    @Test func temporaryExpansionAndLocalTextResponderSurviveThumbnailGeometryChanges() async throws {
        _ = NSApplication.shared
        let (host, store) = await makeHost(edge: .left, minimized: true)
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let screen = fixtureScreen
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        controller.domainSelection.toggle(BuiltinCatalog.memo)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        try #require(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let originalRequest = try #require(controller.requestedFrame)
        let originalFrame = window.frame
        let configuration = host.configuration, persisted = store.value
        let editor = NSTextView(frame: NSRect(x: 16, y: 16, width: 180, height: 48))
        editor.string = "Stage fixture draft"
        content.addSubview(editor)
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        // Exercise only this window's responder chain. No activation, ordering
        // or global key-window assertion is needed for a geometry-only change.
        try #require(window.makeFirstResponder(editor))
        defer { window.makeFirstResponder(nil) }
        let thumbnails = thumbnailColumn(overlapping: originalRequest, edge: .left)
        try #require(thumbnails.contains { originalRequest.intersects($0) })

        controller.nativeStageThumbnailFrames = thumbnails
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let adjusted = try #require(controller.requestedFrame)
        #expect(adjusted.height < originalRequest.height && adjusted.width == originalRequest.width)
        #expect(adjusted.minX == originalRequest.minX && adjusted.maxY == originalRequest.maxY)
        for thumbnail in thumbnails {
            #expect(!adjusted.intersects(thumbnail) && !window.frame.intersects(thumbnail))
        }
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo && host.configuration.surfaceMinimized)
        #expect(controller.window === window && window.contentView === content)
        #expect(window.firstResponder === editor && editor.selectedRange() == NSRange(location: 3, length: 0))
        #expect(editor.string == "Stage fixture draft")

        controller.nativeStageThumbnailFrames = []
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(controller.requestedFrame == originalRequest && window.frame == originalFrame)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo && window.firstResponder === editor)
        #expect(host.configuration == configuration && store.value == persisted)
    }

    @Test func localExpansionPublishesActualVisiblePlacementsIncludingReturnFromTheSystemRail() async throws {
        _ = NSApplication.shared
        let (host, _) = await makeHost(edge: .left, minimized: true)
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { $0.presentIfNeeded() })
        defer { panels.stop(); controller.close(); host.stop() }
        let screen = fixtureScreen
        var published: [CGRect] = []
        panels.primaryPlacementChanged = {
            if let frame = controller.window?.frame { published.append(frame) }
        }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let rail = try #require(controller.requestedFrame)
        controller.nativeStageThumbnailFrames = thumbnailColumn(overlapping: rail, edge: .left)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(published.isEmpty)
        controller.presentIfNeeded()
        try #require(window.isVisible)
        try #require(published.count == 1 && published[0] == window.frame)

        // This local action calls place directly, without DisplayPanels.update.
        controller.domainSelection.toggle(BuiltinCatalog.memo)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        try #require(controller.domainSelection.activeModuleID == BuiltinCatalog.memo && published.count == 2)
        let placement = try #require(published.last)
        #expect(placement == window.frame)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(published.count == 2 && window.frame == placement)

        // A main-window placement consumer also needs the restored native frame,
        // even after the system has released its thumbnail space.
        controller.nativeStageThumbnailFrames = []
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(window.frame != placement && published.count == 3)
        #expect(published.last == window.frame)
    }

    private var visibleFrame: CGRect { CGRect(x: -280, y: 84, width: 1024, height: 912) }

    private var fixtureScreen: ScreenGeometry {
        ScreenGeometry(id: "native-stage-placement",
            frame: SurfaceRect(x: -280, y: 60, width: 1024, height: 960),
            visibleFrame: SurfaceRect(x: -280, y: 84, width: 1024, height: 912))
    }

    private func makeHost(edge: SurfaceEdge, minimized: Bool = false,
                          floating: Bool = false) async -> (HostSession, MemoryConfigurationStore) {
        var configuration = HostConfiguration()
        let enabled = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo]
        configuration.modules = BuiltinCatalog.productManifests.map {
            ModulePreference(id: $0.id, enabled: enabled.contains($0.id), pinned: false)
        }
        configuration.surfaceMinimized = minimized
        var settings = DisplaySettings()
        settings.edge = edge
        settings.measures[.panelWidth] = Measure(240)
        if floating {
            settings.placement = .floating
            let availableHeight = Double(visibleFrame.height)
            let thickness = settings.applyingWorkbenchVisualPolicy()
                .committedPanelThickness(in: availableHeight, edge: edge)
            settings.floatingPosition = .init(x: 6,
                y: edge == .top ? availableHeight - thickness - 6 : 6)
        }
        configuration.displays[fixtureScreen.id] = settings
        let store = MemoryConfigurationStore(configuration)
        let host = HostSession(store: store, provider: UnavailableDesktopProvider(), includeSampleModules: false)
        await host.start()
        return (host, store)
    }

    private func thumbnailColumn(overlapping frame: CGRect, edge: SurfaceEdge) -> [CGRect] {
        let safe = visibleFrame, width: CGFloat = 240, height: CGFloat = 140
        // System thumbnails stay at a screen edge. Central windows are not
        // eligible rail obstacles and must not be used to force displacement.
        let x = edge == .right ? safe.maxX - 6 - width : safe.minX + 6
        // At a vertical dock keep room for two complete buttons at the original
        // top anchor, but not for the stacked selector and editor.
        let y = edge.isHorizontal ? min(safe.maxY - height, max(safe.minY, frame.midY - height / 2))
            : frame.maxY - 150 - height
        let secondY = y - height - 24 >= safe.minY ? y - height - 24 : y + height + 24
        return [CGRect(x: x, y: y, width: width, height: height),
                CGRect(x: x, y: secondY, width: width, height: height)]
    }
}
