import AppKit
import SwiftUI
import NearpaneCore
import Testing

@testable import NearpaneUI

@MainActor struct WorkspacePanelTests {
    @Test func sameDisplayUsableAreaReflowKeepsPreviewVisibilityUntilRealWithdrawal() async throws {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let preview = WindowContentPreview(), pointer = WorkspacePointerRegistry()
        pointer.windowPreviews = preview
        let panel = EdgeWindowController(host: host)
        panel.usePointer(pointer)
        defer { panel.removePlacement(); panel.close(); host.stop() }
        let id = UUID().uuidString, frame = SurfaceRect(width: 1024, height: 768)
        func screen(_ usableHeight: Double, id: String) -> ScreenGeometry {
            .init(id: id, frame: frame,
                  visibleFrame: .init(y: 737 - usableHeight, width: 1024, height: usableHeight))
        }
        panel.place(on: screen(679, id: id), primary: id, content: .full)
        panel.domainSelection.selectManually(BuiltinCatalog.desktop, favoriteIDs: [BuiltinCatalog.desktop])
        panel.place(on: screen(679, id: id), primary: id, content: .full)
        // Exercise the live preview lifecycle without ordering a test panel
        // over another AppKit test's windows or taking the user's focus.
        preview.setVisible(true, on: id)
        let generation = try #require(preview.visibilityGeneration[id])
        for usableHeight in [680.0, 679.0] {
            panel.place(on: screen(usableHeight, id: id), primary: id, content: .full)
            #expect(preview.visibleDisplays.contains(id))
            #expect(preview.visibilityGeneration[id] == generation)
        }
        panel.removePlacement()
        #expect(!preview.visibleDisplays.contains(id))
        panel.place(on: screen(679, id: id), primary: id, content: .full)
        preview.setVisible(true, on: id)
        let other = UUID().uuidString
        panel.place(on: screen(679, id: other), primary: other, content: .full)
        #expect(!preview.visibleDisplays.contains(id))
        #expect(panel.window?.isVisible == false)
    }

    @Test func userMinimizeKeepsTheSamePanelVisibleAsAnEdgeRailAndCanExpandInPlace() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        defer { host.stop() }
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { _ in })
        defer { panels.stop(); controller.close() }
        let rect = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "primary", frame: rect, visibleFrame: rect)
        controller.place(on: screen, primary: screen.id, content: .full)
        let originalWindow = controller.window
        let originalContent = try #require(originalWindow?.contentView?.subviews.first { $0 is NSHostingView<EdgeSurfaceView> })
        #expect(controller.requestedFrame?.width == 240)
        await panels.toggleSidebarMinimization()
        #expect(host.configuration.surfaceMinimized && !host.configuration.surfaceHidden)
        #expect(panels.isSidebarMinimized)
        controller.place(on: screen, primary: screen.id, content: .full)
        #expect(controller.window === originalWindow)
        let column = try #require(controller.requestedFrame)
        #expect(column.width == 68 && column.height >= 68)
        controller.presentIfNeeded()
        #expect(controller.window?.isVisible == true)
        #expect(!originalContent.isHidden && controller.domainSelection.activeModuleID == nil)
        let choices: Set<String> = [BuiltinCatalog.memo, BuiltinCatalog.screenshots]
        for _ in 0..<2 {
            for id in [BuiltinCatalog.memo, BuiltinCatalog.screenshots] {
                controller.domainSelection.toggle(id, favoriteIDs: choices)
                controller.place(on: screen, primary: screen.id, content: .full)
                let opened = try #require(controller.requestedFrame)
                #expect(opened.width == 316 && opened.maxX == column.maxX && opened.maxY == column.maxY)
                #expect(controller.window === originalWindow && originalContent.superview === originalWindow?.contentView)
                #expect(host.configuration.surfaceMinimized && controller.domainSelection.activeModuleID == id)
                #expect(!originalContent.isHidden && !panels.isSidebarMinimized)
            }
            controller.domainSelection.toggle(BuiltinCatalog.screenshots, favoriteIDs: choices)
            controller.place(on: screen, primary: screen.id, content: .full)
            #expect(!originalContent.isHidden && controller.window === originalWindow)
            #expect(controller.domainSelection.activeModuleID == nil && panels.isSidebarMinimized)
            #expect(controller.requestedFrame == column)
        }
    }

    @Test func explicitMinimizeDuringAutomaticCompactSurvivesUntilTheUserRestores() async throws {
        _ = NSApplication.shared
        let store = MemoryConfigurationStore(), host = HostSession(store: store)
        await host.start()
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        let frame = SurfaceRect(x: -1440, y: 40, width: 1440, height: 900)
        let roomy = ScreenGeometry(id: "menu-rail", frame: frame, visibleFrame: frame)
        let short = ScreenGeometry(id: roomy.id, frame: frame,
            visibleFrame: .init(x: frame.x, y: 400, width: frame.width, height: 100))
        controller.place(on: roomy, primary: roomy.id, content: .full)
        controller.domainSelection.selectManually(BuiltinCatalog.screenshots, favoriteIDs: [BuiltinCatalog.screenshots])
        let saved = store.value
        let window = try #require(controller.window)

        controller.place(on: short, primary: short.id, content: .full)
        let compact = try #require(controller.requestedFrame)
        #expect(!panels.isSidebarMinimized && !host.configuration.surfaceMinimized)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        await panels.toggleSidebarMinimization()
        controller.place(on: short, primary: short.id, content: .full)
        let column = try #require(controller.requestedFrame)
        #expect(panels.isSidebarMinimized && column.width == 68 && column.maxX == compact.maxX)
        #expect(controller.domainSelection.activeModuleID == nil)
        #expect(host.configuration.surfaceMinimized && store.value.surfaceMinimized)
        controller.place(on: roomy, primary: roomy.id, content: .full)
        #expect(controller.requestedFrame?.width == 68 && panels.isSidebarMinimized)
        #expect(controller.domainSelection.activeModuleID == nil && host.configuration.surfaceMinimized)
        controller.place(on: short, primary: short.id, content: .full)
        #expect(controller.requestedFrame == column)
        await panels.toggleSidebarMinimization()
        controller.place(on: short, primary: short.id, content: .full)
        #expect(!panels.isSidebarMinimized && controller.window === window)
        #expect(controller.requestedFrame == compact && controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        #expect(!host.configuration.surfaceMinimized && store.value == saved)

        // A roomy screen follows the persistent menu choice. Using a tool
        // within the column must not reset that choice on the next refit.
        controller.place(on: roomy, primary: roomy.id, content: .full)
        #expect(!panels.isSidebarMinimized)
        await panels.toggleSidebarMinimization()
        controller.place(on: roomy, primary: roomy.id, content: .full)
        #expect(panels.isSidebarMinimized && host.configuration.surfaceMinimized)
        controller.domainSelection.toggle(BuiltinCatalog.screenshots, favoriteIDs: [BuiltinCatalog.screenshots])
        controller.place(on: roomy, primary: roomy.id, content: .full)
        #expect(!panels.isSidebarMinimized && host.configuration.surfaceMinimized)
        await panels.toggleSidebarMinimization()
        controller.place(on: roomy, primary: roomy.id, content: .full)
        #expect(panels.isSidebarMinimized && controller.domainSelection.activeModuleID == nil)
        #expect(controller.requestedFrame?.width == 68 && host.configuration.surfaceMinimized)
        await panels.toggleSidebarMinimization()
        controller.place(on: roomy, primary: roomy.id, content: .full)
        #expect(!panels.isSidebarMinimized && !host.configuration.surfaceMinimized)
        #expect(controller.requestedFrame?.width == 240 && controller.window === window)
    }

    @Test func horizontalButtonsAndFoldedAnchorStayPutWhenWorkspaceChanges() throws {
        // Only manually selectable workspaces consume slots. The synthetic
        // playback workspace below must preserve this same button reference.
        let domains = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.screenshots,
                       BuiltinCatalog.clock, BuiltinCatalog.voice]
        for edge in [SurfaceEdge.top, .bottom] {
            for width in [1024.0, 1280, 1440, 1920] {
                let usable = SurfaceRect(x: -width, y: 35, width: width, height: 900)
                let screen = ScreenGeometry(id: "horizontal-anchor", frame: usable, visibleFrame: usable)
                for height in [160.0, 192, 280] {
                    var settings = DisplaySettings()
                    settings.edge = edge
                    settings.measures[.panelHeight] = Measure(height)
                    for count in 1...domains.count {
                        let ids = Array(domains.prefix(count))
                        func layout(_ active: String?) throws -> PanelSizeLayout {
                            try #require(PanelSizeLayout(settings: settings, screen: screen, edge: edge,
                                content: .toolsOnly, voice: active == BuiltinCatalog.voice,
                                tray: active == BuiltinCatalog.screenshots,
                                floating: false, toolOrder: ids, lyricsHeight: 192, notesHeight: 280,
                                activeModuleID: active, favoriteButtonCount: min(count, 4),
                                enabledButtonCount: count, usesDualSurface: true))
                        }
                        let closed = try layout(nil)
                        let firstCenter = closed.frame.x + 6 + 28
                        for id in ids + [BuiltinCatalog.lyrics] {
                            let open = try layout(id)
                            #expect(open.frame.width > closed.frame.width)
                            #expect(abs(open.frame.x - closed.frame.x) < 0.01)
                            #expect(firstCenter >= open.frame.x + 6 && firstCenter < open.frame.x + 62)
                            #expect(open.railReferenceFrame == closed.railReferenceFrame)
                            #expect(open.frame.x >= usable.x && open.frame.x + open.frame.width <= 0)
                        }
                    }
                }
            }
        }
    }

    @Test func horizontalRailIgnoresBackgroundSelectionAndExpandsAtOriginalButtons() async throws {
        _ = NSApplication.shared
        // The host has no live factories. Voice is a synthetic fifth key.
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks,
                   BuiltinCatalog.clock, BuiltinCatalog.voice]
        let favorites = Set(ids.prefix(4))
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.manifests.map {
            ModulePreference(id: $0.id, enabled: ids.contains($0.id), pinned: favorites.contains($0.id))
        }
        let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let frame = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "horizontal-rail", frame: frame, visibleFrame: frame)
        for edge in [SurfaceEdge.top, .bottom] {
            var settings = DisplaySettings()
            settings.edge = edge
            await host.setDisplaySettings(settings, id: screen.id)
            controller.domainSelection.closeDomain()
            #expect(await host.setSurfaceMinimized(false))
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            let buttons = try #require(controller.requestedFrame)
            #expect(await host.setSurfaceMinimized(true))
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            let rail = try #require(controller.requestedFrame)
            #expect(rail.width == 68 && rail.height >= 68)
            #expect(edge == .top ? rail.maxY == buttons.maxY : rail.minY == buttons.minY)
            #expect(!controller.domainSelection.presentAutomatically(BuiltinCatalog.screenshots, favoriteIDs: favorites))
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            #expect(controller.requestedFrame == rail && controller.domainSelection.activeModuleID == nil)
            controller.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: favorites)
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            let opened = try #require(controller.requestedFrame)
            #expect(opened.minX == rail.minX || opened.maxX == rail.maxX)
            #expect(edge == .top ? opened.maxY == rail.maxY : opened.minY == rail.minY)
            #expect(opened.width > rail.width && host.configuration.surfaceMinimized)
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            #expect(controller.requestedFrame == opened)
            controller.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: favorites)
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            #expect(controller.requestedFrame == rail)
            #expect(await host.setSurfaceMinimized(false))
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            #expect(controller.requestedFrame == buttons)
        }
    }

    @Test func wideWorkspaceClampsToScreenWithoutMovingTheFoldedReference() throws {
        let safe = SurfaceRect(x: 1450, y: -300, width: 440, height: 680)
        let screen = ScreenGeometry(id: "narrow-horizontal", frame: safe, visibleFrame: safe)
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                   BuiltinCatalog.tasks, BuiltinCatalog.clock]
        func layout(_ active: String?) throws -> PanelSizeLayout {
            try #require(PanelSizeLayout(settings: .init(), screen: screen, edge: .top,
                content: .toolsOnly, voice: active == BuiltinCatalog.voice, tray: false,
                floating: false, toolOrder: ids, activeModuleID: active, favoriteButtonCount: 4,
                enabledButtonCount: ids.count, usesDualSurface: true))
        }
        let closed = try layout(nil), open = try layout(BuiltinCatalog.voice)
        #expect(open.frame.x >= safe.x && open.frame.x + open.frame.width <= safe.x + safe.width)
        #expect(open.railReferenceFrame == closed.railReferenceFrame)
    }

    @Test func minimizedExpansionKeepsNaturalLengthAndConfiguredAnchorsOnEveryEdge() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        defer { host.stop() }
        for preference in host.registry.preferences where preference.enabled && preference.id != BuiltinCatalog.screenshots {
            #expect(await host.handle(.setEnabled(preference.id, false)) == .accepted)
        }
        let rect = SurfaceRect(x: -400, y: 30, width: 1440, height: 900)
        let screen = ScreenGeometry(id: "natural-rail", frame: rect, visibleFrame: rect)
        let safe = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        let controller = EdgeWindowController(host: host)
        defer { controller.close() }
        for edge in SurfaceEdge.allCases {
            let anchors = edge.isHorizontal ? [PanelAnchor.top] : PanelAnchor.allCases
            for anchor in anchors {
                var settings = DisplaySettings()
                settings.edge = edge; settings.anchor = anchor
                await host.setDisplaySettings(settings, id: screen.id)
                #expect(await host.setSurfaceMinimized(false))
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                let natural = try #require(controller.requestedFrame)
                #expect(await host.setSurfaceMinimized(true))
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                let rail = try #require(controller.requestedFrame)
                controller.domainSelection.toggle(BuiltinCatalog.screenshots, favoriteIDs: [BuiltinCatalog.screenshots])
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                let opened = try #require(controller.requestedFrame)
                #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
                #expect(rail.width == 68 && opened.width > rail.width)
                #expect(opened.minX == rail.minX || opened.maxX == rail.maxX)
                #expect(host.configuration.surfaceMinimized)
                #expect(safe.contains(opened))
                switch edge {
                case .top: #expect(opened.maxY == natural.maxY)
                case .bottom: #expect(opened.minY == natural.minY)
                case .left, .right:
                    switch anchor {
                    case .top: #expect(abs(opened.maxY - natural.maxY) < 0.01)
                    case .center: #expect(abs(opened.midY - natural.midY) < 0.01)
                    case .bottom: #expect(abs(opened.minY - natural.minY) < 0.01)
                    }
                    let margins = screen.visibleFrame
                    #expect(Double(opened.minY) >= margins.y && Double(opened.maxY) <= margins.y + margins.height)
                }
                // Repeated placements must not add another column or close row.
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                #expect(controller.requestedFrame == opened)
                controller.domainSelection.toggle(BuiltinCatalog.screenshots, favoriteIDs: [BuiltinCatalog.screenshots])
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                #expect(controller.requestedFrame == rail && controller.domainSelection.activeModuleID == nil)
            }
        }
    }

    @Test func idleCameraOnlyTrayCanBeClosedWithTheMouseOnEitherSide() async throws {
        _ = NSApplication.shared
        let rect = SurfaceRect(x: 10_000, width: 1200, height: 900)
        let screen = ScreenGeometry(id: "tray-collapse", frame: rect, visibleFrame: rect)
        var configuration = HostConfiguration()
        configuration.surfaceMinimized = true
        configuration.modules = BuiltinCatalog.manifests.map {
            ModulePreference(id: $0.id, enabled: $0.id == BuiltinCatalog.screenshots)
        }
        let host = HostSession(store: MemoryConfigurationStore(configuration))
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        for edge in [SurfaceEdge.left, .right] {
            var settings = DisplaySettings()
            settings.edge = edge
            await host.setDisplaySettings(settings, id: screen.id)
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            let rail = try #require(controller.requestedFrame)
            controller.domainSelection.selectManually(BuiltinCatalog.screenshots, favoriteIDs: [BuiltinCatalog.screenshots])
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            controller.presentIfNeeded()
            let panel = try #require(controller.window)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
            let inset = rail.width + DualSurfacePolicy.boardGap / 2
            let x = edge == .left ? inset : panel.frame.width - inset
            try clickRail(NSPoint(x: x, y: panel.frame.height / 2), in: panel)
            for _ in 0..<40 where controller.domainSelection.activeModuleID != nil {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(controller.domainSelection.activeModuleID == nil)
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            #expect(controller.requestedFrame == rail && host.configuration.surfaceMinimized)
        }
    }

    @Test func upperMiddleAndLowerColumnButtonsDirectlyChooseTheirDomainsOnEveryEdge() async throws {
        _ = NSApplication.shared
        let ids = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock]
        var configuration = HostConfiguration()
        configuration.surfaceMinimized = true
        configuration.modules = BuiltinCatalog.manifests.map { ModulePreference(id: $0.id, enabled: ids.contains($0.id)) }
        let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        // Keep the native event fixture away from the user's visible desktop.
        let rect = SurfaceRect(x: 10_000, width: 1024, height: 760)
        let screen = ScreenGeometry(id: "column-buttons", frame: rect, visibleFrame: rect)
        for edge in SurfaceEdge.allCases {
            var settings = DisplaySettings()
            settings.edge = edge
            await host.setDisplaySettings(settings, id: screen.id)
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            controller.presentIfNeeded()
            let panel = try #require(controller.window)
            let rail = try #require(controller.requestedFrame)
            try #require(rail.width == 68 && rail.height == 188)
            for (index, id) in ids.enumerated() {
                for open in [true, false] {
                    panel.contentView?.layoutSubtreeIfNeeded()
                    panel.displayIfNeeded()
                    try await Task.sleep(for: .milliseconds(40))
                    // Click the same on-screen control again, including the
                    // right-hand column where the window's origin has changed.
                    let local = panel.convertPoint(fromScreen: NSPoint(x: rail.midX, y: rail.maxY - CGFloat(34 + index * 60)))
                    try clickRail(local, in: panel)
                    let expected: String? = open ? id : nil
                    for _ in 0..<40 where controller.domainSelection.activeModuleID != expected {
                        try await Task.sleep(for: .milliseconds(5))
                    }
                    #expect(controller.domainSelection.activeModuleID == expected)
                    controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                    #expect(controller.window === panel && host.configuration.surfaceMinimized)
                    if !open { #expect(controller.requestedFrame == rail) }
                }
            }
        }
    }

    @Test func explicitNotebookResizeLeavesTheOriginalScreenPointOnTheSameKey() async throws {
        _ = NSApplication.shared
        let frame = SurfaceRect(x: 10_000, width: 1024, height: 760)
        let screen = ScreenGeometry(id: "fixed-notebook", frame: frame, visibleFrame: frame)
        let order = [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks,
                     BuiltinCatalog.clock, BuiltinCatalog.voice]
        let cases: [(Int, SurfaceEdge, PanelAnchor)] = [
            (1, .bottom, .top), (2, .bottom, .top), (3, .bottom, .top), (5, .bottom, .top),
            (2, .left, .center), (2, .right, .bottom)
        ]
        for (count, edge, anchor) in cases {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let support = root.appendingPathComponent("Nearpane")
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            let modules = EmbeddedModules(support: support, testSession: root)
            var configuration = HostConfiguration()
            configuration.surfaceMinimized = true
            let ids = order + BuiltinCatalog.productManifests.map(\.id).filter { !order.contains($0) }
            configuration.modules = ids.enumerated().map { ModulePreference(id: $0.element, enabled: $0.offset < count) }
            var settings = DisplaySettings()
            settings.edge = edge
            settings.anchor = anchor
            settings.measures[.panelHeight] = .init(192)
            configuration.displays[screen.id] = settings
            let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false)
            await host.start()
            let controller = EdgeWindowController(host: host, modules: modules)
            defer { controller.close(); host.stop() }
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            controller.presentIfNeeded()
            let panel = try #require(controller.window)
            let rail = try #require(controller.requestedFrame)
            let original = NSPoint(x: rail.midX, y: rail.maxY - 34)
            for open in [true, false] {
                panel.contentView?.layoutSubtreeIfNeeded()
                panel.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
                try clickRail(panel.convertPoint(fromScreen: original), in: panel)
                let expected: String? = open ? BuiltinCatalog.memo : nil
                for _ in 0..<40 where controller.domainSelection.activeModuleID != expected {
                    try await Task.sleep(for: .milliseconds(5))
                }
                try #require(controller.domainSelection.activeModuleID == expected)
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                if open {
                    let beforeTyping = try #require(controller.requestedFrame)
                    try #require(modules.notebook.updateContinuousText(String(repeating: "长笔记\n", count: 40)))
                    controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                    #expect(controller.requestedFrame == beforeTyping)
                    #expect(host.configuration.displays[screen.id]?.notebookHeight == nil)
                    if !edge.isHorizontal {
                        // Invoke the native grip's release action after an
                        // intentional height change; the original key still closes it.
                        controller.resizeNotebook(to: 240, from: 112, ended: true)
                        for _ in 0..<40 where host.configuration.displays[screen.id]?.notebookHeight != 240 {
                            try await Task.sleep(for: .milliseconds(5))
                        }
                        #expect(host.configuration.displays[screen.id]?.notebookHeight == 240)
                        #expect(controller.requestedFrame?.height == 240)
                    }
                }
            }
            #expect(controller.requestedFrame == rail)
            #expect(await modules.notebook.finishSaving())
        }
    }

    @Test func stageThumbnailsLeaveTheRailAndAUsableNarrowColumnOnTheOriginalEdge() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        #expect(await host.setSurfaceMinimized(true))
        let frame = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "partly-occupied-edge", frame: frame, visibleFrame: frame)
        controller.nativeStageThumbnailFrames = [0, 300, 600].map {
            CGRect(x: 1210, y: CGFloat($0), width: 110, height: 300)
        }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let rail = try #require(controller.requestedFrame)
        let edge = frame.x + frame.width - WorkbenchVisualPolicy.outerEdgeInset
        #expect(controller.hasPlacement && rail.width == 68 && rail.maxX == edge)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        // Keep the original narrow span, an exact fit including clearance,
        // and a span with spare room. The gap is not part of the panel.
        let cases: [(available: CGFloat, expected: CGFloat)] = [(294, 286), (304, 296), (308, 296)]
        for (span, expectedWidth) in cases {
            controller.nativeStageThumbnailFrames = [0, 300, 600].map {
                CGRect(x: 1080, y: CGFloat($0), width: CGFloat(edge) - span - 1080, height: 300)
            }
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            try #require(controller.hasPlacement)
            let compact = try #require(controller.requestedFrame)
            #expect(compact.width == expectedWidth)
            #expect(compact.maxX == rail.maxX)
            #expect(controller.nativeStageThumbnailFrames.allSatisfy {
                $0.maxX + DesktopWorkArea.avoidanceClearance <= compact.minX
            })
            #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        }
        controller.nativeStageThumbnailFrames = []
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(controller.requestedFrame?.width == 316)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
    }

    @Test func fullyOccupiedEdgeNeverPublishesAnOverlappingPanelAndRecoversInPlace() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let frame = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "occupied-edge", frame: frame, visibleFrame: frame)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let original = try #require(controller.requestedFrame)
        let rail = [0, 300, 600].map { CGRect(x: 1320, y: CGFloat($0), width: 120, height: 300) }
        controller.nativeStageThumbnailFrames = rail
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(!controller.hasPlacement && controller.window?.isVisible == false)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        controller.nativeStageThumbnailFrames = Array(rail.dropLast())
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let available = try #require(controller.requestedFrame)
        #expect(controller.hasPlacement && controller.nativeStageThumbnailFrames.allSatisfy { !$0.intersects(available) })
        controller.nativeStageThumbnailFrames = []
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(controller.requestedFrame == original && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
    }

    private func clickRail(_ point: NSPoint, in window: NSWindow) throws {
        let now = ProcessInfo.processInfo.systemUptime
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: now, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
            timestamp: now + 0.02, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: true)
        NSApp.postEvent(down, atStart: true)
        while let event = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }

    @Test func minimizedColumnUsesFullSizeButtonsOnEveryEdge() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        defer { host.stop() }
        let rect = SurfaceRect(x: -400, y: 30, width: 1440, height: 900)
        let screen = ScreenGeometry(id: "edge-fixture", frame: rect, visibleFrame: rect)
        let controller = EdgeWindowController(host: host)
        defer { controller.close() }
        #expect(await host.setSurfaceMinimized(true))
        for edge in SurfaceEdge.allCases {
            var settings = DisplaySettings()
            settings.edge = edge
            if edge.isHorizontal { settings.measures[.panelHeight] = .init(192) }
            await host.setDisplaySettings(settings, id: screen.id)
            controller.place(on: screen, primary: screen.id, content: .full)
            let frame = try #require(controller.requestedFrame)
            let count = DualSurfacePolicy.enabled(host.registry.preferences).count
            let naturalHeight = Double(60 * count + 8)
            // The ordinary horizontal strip is not a height limit for the
            // minimized vertical controls. This fixture has room for every key.
            #expect(frame.width == 68 && frame.height == naturalHeight)
            if edge.isHorizontal {
                let storedHeight = settings.committedPanelThickness(in: rect.height, edge: edge)
                #expect(storedHeight < naturalHeight)
                // An actual window budget still constrains the rail. It must
                // recover without editing the user's ordinary strip height.
                controller.ordinaryWindowThicknessLimit = 170
                controller.place(on: screen, primary: screen.id, content: .full)
                let limited = try #require(controller.requestedFrame)
                #expect(limited.width == 68 && limited.height == 170)
                controller.ordinaryWindowThicknessLimit = nil
                controller.place(on: screen, primary: screen.id, content: .full)
                #expect(controller.requestedFrame == frame)
                #expect(await host.setSurfaceMinimized(false))
                controller.place(on: screen, primary: screen.id, content: .full)
                let ordinary = try #require(controller.requestedFrame)
                #expect(Double(ordinary.height) == storedHeight)
                #expect(await host.setSurfaceMinimized(true))
                controller.place(on: screen, primary: screen.id, content: .full)
                #expect(controller.requestedFrame == frame)
            }
            switch edge {
            case .left: #expect(abs(Double(frame.minX) - (rect.x + settings.edgeInset(in: rect.width))) < 0.01)
            case .right: #expect(abs(Double(frame.maxX) - (rect.x + rect.width - settings.edgeInset(in: rect.width))) < 0.01)
            case .top: #expect(abs(Double(frame.maxY) - (rect.y + rect.height)) < 0.01)
            case .bottom: #expect(abs(Double(frame.minY) - (rect.y + settings.edgeInset(in: rect.height))) < 0.01)
            }
        }
    }

    @Test func selectedVoiceAndScreenshotDomainsRetainTheirNaturalControlSizes() throws {
        let rect = SurfaceRect(width: 1470, height: 923)
        let screen = ScreenGeometry(id: "primary", frame: rect, visibleFrame: rect)
        let layout = try #require(PanelSizeLayout(settings: .init(), screen: screen, edge: .right,
            content: .toolsOnly, voice: true, tray: false, floating: false, voiceCompact: true,
            activeModuleID: BuiltinCatalog.voice, favoriteButtonCount: 2, enabledButtonCount: 2, usesDualSurface: true))
        #expect(layout.form == .full)
        #expect(layout.frame.height < rect.height / 3)
        #expect(layout.surfaceLayout.voice.height >= 80 && layout.surfaceLayout.screenshots.height == 0)
        let empty = try #require(PanelSizeLayout(settings: .init(), screen: screen, edge: .right,
            content: .toolsOnly, voice: false, tray: true, floating: false,
            activeModuleID: BuiltinCatalog.screenshots, favoriteButtonCount: 2, enabledButtonCount: 2, usesDualSurface: true))
        let twoRows = try #require(PanelSizeLayout(settings: .init(), screen: screen, edge: .right,
            content: .toolsOnly, voice: false, tray: true, floating: false, trayRows: 2,
            activeModuleID: BuiltinCatalog.screenshots, trayImageCount: 4,
            favoriteButtonCount: 2, enabledButtonCount: 2, usesDualSurface: true))
        #expect(twoRows.form == .full && twoRows.frame.height > empty.frame.height)
        #expect(twoRows.surfaceLayout.voice.height == 0 &&
                twoRows.surfaceLayout.screenshots.height >= WorkbenchVisualPolicy.captureControlsHeight + 144)
    }

    @Test func shortViewportUsesTheSameVerticalRailAndRetainsTheSelectedDomain() async throws {
        _ = NSApplication.shared
        let store = MemoryConfigurationStore(), host = HostSession(store: store)
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let frame = SurfaceRect(x: -1440, y: 40, width: 1440, height: 900)
        let roomy = ScreenGeometry(id: "short-domain", frame: frame, visibleFrame: frame)
        let short = ScreenGeometry(id: roomy.id, frame: frame,
            visibleFrame: .init(x: frame.x, y: 400, width: frame.width, height: 100))
        controller.place(on: roomy, primary: roomy.id, content: .full)
        controller.domainSelection.selectManually(BuiltinCatalog.screenshots,
            favoriteIDs: [BuiltinCatalog.screenshots])
        controller.place(on: roomy, primary: roomy.id, content: .full)
        let window = try #require(controller.window)
        let content = try #require(window.contentView?.subviews.first { $0 is NSHostingView<EdgeSurfaceView> })
        let natural = try #require(controller.requestedFrame), saved = store.value
        #expect(natural.width == 240 && natural.height > 82 && !content.isHidden)

        // A short screen uses two independent viewports in the same window.
        // The selected tool and its presentation must remain visible.
        controller.place(on: short, primary: short.id, content: .full)
        let compact = try #require(controller.requestedFrame)
        #expect(compact.width == 316 && compact.height >= 68 && compact.height <= 100)
        #expect(compact.maxX == natural.maxX)
        #expect(compact.minY >= short.visibleFrame.y && compact.maxY <= short.visibleFrame.y + short.visibleFrame.height)
        #expect(!content.isHidden && controller.window === window)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        #expect(!host.configuration.surfaceMinimized && store.value == saved)

        controller.place(on: roomy, primary: roomy.id, content: .full)
        #expect(controller.requestedFrame == natural && controller.window === window)
        #expect(!content.isHidden && !controller.temporarilyExpanded)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots && store.value == saved)
    }

    @Test func ordinaryMoreExpansionKeepsTheOriginalTopLeftAndNativeWindowOnEveryEdge() async throws {
        _ = NSApplication.shared
        let manifests = BuiltinCatalog.manifests.filter { $0.id != BuiltinCatalog.lyrics }
        let favorites = Set(manifests.prefix(4).map(\.id))
        var configuration = HostConfiguration()
        configuration.modules = manifests.map {
            ModulePreference(id: $0.id, enabled: true, pinned: favorites.contains($0.id))
        }
        let host = HostSession(store: MemoryConfigurationStore(configuration))
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let frame = SurfaceRect(x: -1600, y: 80, width: 1440, height: 900)
        let screen = ScreenGeometry(id: "more-anchor", frame: frame, visibleFrame: frame)
        for edge in SurfaceEdge.allCases {
            var settings = DisplaySettings()
            settings.edge = edge
            // Leave enough room below the original top edge for the covering
            // board; safe-area clamping is a separate placement concern.
            settings.anchor = .center
            await host.setDisplaySettings(settings, id: screen.id)
            controller.place(on: screen, primary: screen.id, content: .full)
            let before = try #require(controller.requestedFrame), window = try #require(controller.window)
            let saved = host.configuration
            controller.domainSelection.toggleOverflow()
            controller.place(on: screen, primary: screen.id, content: .full)
            let expanded = try #require(controller.requestedFrame)
            #expect(controller.domainSelection.overflowExpanded && controller.window === window)
            #expect(edge.isHorizontal ? expanded.width > before.width : expanded.height > before.height)
            #expect(abs(expanded.minX - before.minX) < 0.01 && abs(expanded.maxY - before.maxY) < 0.01)
            #expect(expanded.minX >= frame.x && expanded.maxX <= frame.x + frame.width)
            #expect(expanded.minY >= frame.y && expanded.maxY <= frame.y + frame.height)
            #expect(controller.domainSelection.activeModuleID == nil && host.configuration == saved)
            controller.domainSelection.collapseOverflow()
            controller.place(on: screen, primary: screen.id, content: .full)
            #expect(controller.requestedFrame == before && controller.window === window)
        }
    }

    @Test func shortRestoredCapturePanelDoesNotGrowSidewaysWhenWidthCannotHelp() async throws {
        _ = NSApplication.shared
        // Five registered test tools still need two rows at 240 pt. Four
        // now fit on a single row and would not exercise compact restoration.
        let order = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks,
                     BuiltinCatalog.clock, BuiltinCatalog.voice]
        let favorites = Set(order.prefix(4))
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.manifests.map {
            ModulePreference(id: $0.id, enabled: order.contains($0.id), pinned: favorites.contains($0.id))
        }
        let store = MemoryConfigurationStore(configuration)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let frame = SurfaceRect(width: 1440, height: 220)
        let screen = ScreenGeometry(id: "short-capture-restore", frame: frame, visibleFrame: frame)
        var settings = DisplaySettings()
        settings.edge = .right
        await host.setDisplaySettings(settings, id: screen.id)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.screenshots, favoriteIDs: favorites)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let natural = try #require(controller.requestedFrame), window = try #require(controller.window)
        #expect(natural.width == 316 && natural.height <= frame.height)
        #expect(await host.setSurfaceMinimized(true))
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let saved = store.value
        let column = try #require(controller.requestedFrame)
        #expect(column.width == 68 && column.height >= 68 && column.height <= frame.height)
        #expect(controller.domainSelection.activeModuleID == nil)
        controller.domainSelection.toggle(BuiltinCatalog.screenshots, favoriteIDs: favorites)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let opened = try #require(controller.requestedFrame)
        // Reuse precisely the saved workspace width alongside the column.
        // Neither restoring nor capture needs a separate close row.
        #expect(controller.window === window && opened.maxX == column.maxX)
        #expect(opened.width == natural.width && opened.width - WorkbenchViewport.columnInset == 240)
        #expect(opened.minX >= frame.x && opened.maxX <= frame.x + frame.width)
        #expect(opened.minY >= frame.y && opened.maxY <= frame.y + frame.height)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        #expect(store.value == saved && host.configuration.surfaceMinimized)
        let content = try #require(window.contentView?.subviews.first { $0 is NSHostingView<EdgeSurfaceView> })
        #expect(!content.isHidden)
        controller.domainSelection.toggle(BuiltinCatalog.screenshots, favoriteIDs: favorites)
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(controller.requestedFrame == column)
        #expect(controller.window === window && controller.domainSelection.activeModuleID == nil)
    }

    @Test func overviewRequestSelectsSpacesAndTemporarilyUnfoldsTheExistingPanelOnlyOnce() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        let frame = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "overview-domain", frame: frame, visibleFrame: frame)
        #expect(await host.setSurfaceMinimized(true))
        panels.update(screens: [screen])
        let compact = try #require(controller.requestedFrame)
        #expect(compact.width == CGFloat(WorkbenchViewport.columnWidth) && compact.height > 0)
        #expect(!controller.temporarilyExpanded && controller.domainSelection.activeModuleID == nil)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        panels.update(screens: [screen])
        let window = controller.window, runtimes = host.registry.states
        #expect(controller.temporarilyExpanded && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        panels.request(screen.id)
        try await waitForConfiguration { host.configuration.displays[screen.id]?.spacesDismissed == false }
        panels.update(screens: [screen])
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.desktop)
        #expect(!controller.domainSelection.overflowExpanded && controller.temporarilyExpanded)
        #expect(controller.window === window && host.configuration.surfaceMinimized)
        #expect(host.registry.states == runtimes)
        controller.toggleTemporaryExpansion()
        panels.update(screens: [screen])
        #expect(!controller.temporarilyExpanded && controller.domainSelection.activeModuleID == nil)
        #expect(controller.requestedFrame == compact)
        // Subsequent display refreshes cannot reopen a user-closed board.
        panels.update(screens: [screen])
        #expect(!controller.temporarilyExpanded && controller.domainSelection.activeModuleID == nil)
        #expect(controller.window === window && controller.requestedFrame == compact)
        #expect(host.configuration.surfaceMinimized && host.registry.states == runtimes)
    }

    @Test func ordinaryDockCannotReopenTheWithdrawnPrimaryInTheCurrentFullscreenSpace() async {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let controller = EdgeWindowController(host: host)
        let id = UUID().uuidString
        let rect = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: id, frame: rect, visibleFrame: rect)
        func display(_ id: String, kind: Int, recordKind: Int) -> [String: Any] {
            ["Display Identifier": id, "Current Space": ["id64": UInt64(16), "type": kind],
             "Spaces": [["id64": UInt64(16), "type": recordKind]]]
        }
        var rows: [[String: Any]]? = [display(id, kind: 4, recordKind: 4)]
        var presentations = 0
        let panels = DisplayPanels(host: host, primary: controller, readSpaceInventory: { rows },
                                   present: { _ in presentations += 1 })
        defer { panels.stop(); controller.close(); host.stop() }
        panels.setMissionControl(.ordinary)
        panels.update(screens: [screen])
        #expect(host.panelContents[id] == .hidden && presentations == 0)
        rows = nil
        panels.update(screens: [screen])
        #expect(host.panelContents[id] == .hidden && presentations == 0)
        rows = [display(UUID().uuidString, kind: 0, recordKind: 0), display(id, kind: 0, recordKind: 4)]
        panels.update(screens: [screen])
        #expect(host.panelContents[id] == .hidden && presentations == 0)
        rows = [display(id.lowercased(), kind: 0, recordKind: 0)]
        panels.update(screens: [screen])
        #expect(host.panelContents[id] != .hidden && presentations == 1)
    }

    @Test func stageManagerOwnsTheSwitcherAndReleasesItWithoutChangingSettings() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let panel = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: panel, present: { _ in })
        defer { panels.stop(); panel.close(); host.stop() }
        let rect = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "primary", frame: rect, visibleFrame: rect)
        var preferences = DisplaySettings()
        preferences.visualStyleRevision = 0
        preferences.measures[.panelHeight] = .init(850)
        await host.setDisplaySettings(preferences, id: screen.id)
        let committedPreferences = try #require(host.configuration.displays[screen.id])
        panels.update(screens: [screen])
        let originalContent = host.panelContents[screen.id]
        let originalHeight = try #require(panel.requestedFrame?.height)
        panels.setSystemManagesWindows(true)
        panels.request(screen.id)
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == .toolsOnly)
        // Stage Manager removes the Spaces selector. Its removal can reduce
        // the number of button rows even when no domain is currently selected.
        let tools = DualSurfacePolicy.enabled(host.registry.preferences, content: .toolsOnly)
        let favorites = DualSurfacePolicy.favorites(tools)
        let stagedFrame = try #require(panel.requestedFrame)
        let selectorHeight = DualSurfacePolicy.buttonBoardExtent(itemCount: favorites.count,
            horizontal: false, showsOverflow: tools.count > favorites.count, thickness: Double(stagedFrame.width))
        #expect(stagedFrame.height == CGFloat(selectorHeight) && stagedFrame.height <= originalHeight)
        #expect(panel.domainSelection.activeModuleID == nil)
        #expect(panel.window?.collectionBehavior.contains(.transient) == true)
        #expect(panel.window?.collectionBehavior.contains(.stationary) == false)
        panels.setMissionControl(.exposed)
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == .hidden)
        panels.setMissionControl(.ordinary)
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == .toolsOnly)
        panels.setSystemManagesWindows(false)
        #expect(!panels.windowDispatchEligible)
        panels.setMissionControl(.ordinary)
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == originalContent)
        #expect(panel.requestedFrame?.height == originalHeight)
        #expect(host.configuration.displays[screen.id] == committedPreferences)
        #expect(committedPreferences.retiredVisualOverrides[.panelHeight] == Measure(850))
    }

    @Test func residentCanRequestTheOnlyDesktopWithAllInputModulesOff() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        // Notes is now part of the first-run preset. This scenario intentionally
        // exercises a Spaces-only resident with every writing/capture tool off.
        for module in [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo] {
            #expect(await host.handle(.setEnabled(module, false)) == .accepted)
        }
        let frame = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "one", frame: frame, visibleFrame: frame)
        let row = ObservedSpaceRow(displayID: screen.id, scopeID: "screen", recordID: "A",
            anchor: .init(number: 17, displayID: screen.id, globalFrame: .init(width: 180, height: 90)))
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        let snapshot = DesktopSnapshot.observed(
            .init(session: UUID(), revision: 1, parentPID: 1, fixtureWindows: nil, anchors: [row.anchor], experimentalSpaces: true),
            from: now, to: now, build: "fixture", topology: "single", consistent: true, separateSpaces: false,
            displays: [.init(id: screen.id, frame: frame, rotationDegrees: 0, backingScale: 1, usable: frame)],
            scopes: [.init(id: row.scopeID, displayID: screen.id, records: [.init(id: row.recordID, isCurrent: true)])],
            windows: [], evidence: .init(population: .workWindows, accessibility: .available, spaces: .observed,
                rows: [row], windowLimitReached: false, beganUptime: uptime, endedUptime: uptime))
        host.bus.resetDesktopSession()
        #expect(host.bus.acceptDesktop(snapshot))
        func workArea() throws -> DesktopWorkArea {
            try .init(display: screen.id, screen: frame, usable: frame, primary: true,
                      settings: host.configuration.displays[screen.id] ?? .init(), fallbackEdge: host.configuration.edge)
        }
        let original = try workArea()
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == .hidden && !controller.hasPlacement)
        panels.request(screen.id)
        try await waitForConfiguration { host.configuration.displays[screen.id]?.spacesDismissed == false }
        panels.update(screens: [screen])
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == .spacesOnly && controller.hasPlacement)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.desktop)
        #expect(try workArea() == original)
        panels.dismiss(screen.id)
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == .hidden && !controller.hasPlacement)
        try await waitForConfiguration { host.configuration.displays[screen.id]?.spacesDismissed == true }
        #expect(host.configuration.displays[screen.id]?.spacesDismissed == true)
        panels.request(screen.id)
        try await waitForConfiguration { host.configuration.displays[screen.id]?.spacesDismissed == false }
        panels.update(screens: [screen])
        #expect(host.panelContents[screen.id] == .spacesOnly && controller.hasPlacement)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.desktop)
        #expect(try workArea() == original)

        // Legacy icon dimensions now migrate to the supported, directly usable surface.
        // Real constrained-area expansion is covered by transientExpansion below.
        var legacy = host.configuration.displays[screen.id] ?? .init()
        legacy.visualStyleRevision = 0
        legacy.measures[.panelWidth] = .init(PanelSizeMetrics.minimumSide)
        legacy.measures[.panelHeight] = .init(PanelSizeMetrics.minimumSide)
        await host.setDisplaySettings(legacy, id: screen.id)
        let committed = try #require(host.configuration.displays[screen.id])
        panels.update(screens: [screen])
        let ready = try #require(controller.requestedFrame)
        let migratedArea = try workArea()
        #expect(!controller.temporarilyExpanded && ready.width == 220)
        #expect(committed.retiredVisualOverrides[.panelHeight] == Measure(PanelSizeMetrics.minimumSide))
        panels.request(screen.id)
        panels.update(screens: [screen])
        #expect(!controller.temporarilyExpanded && controller.requestedFrame == ready)
        panels.request(screen.id)
        panels.update(screens: [screen])
        #expect(!controller.temporarilyExpanded)
        controller.toggleTemporaryExpansion()
        panels.update(screens: [screen])
        #expect(!controller.temporarilyExpanded && controller.requestedFrame == ready)
        #expect(host.configuration.displays[screen.id] == committed)
        #expect(try workArea() == migratedArea)
    }

    @Test func unidentifiedMenuDisplayCannotPromoteAPortraitScreenIntoTheQuartzOrigin() {
        let f = SurfaceRect(width: 1600, height: 900)
        let g = SurfaceRect(x: -800, y: -320, width: 800, height: 1280)
        let primary = ScreenGeometry(id: "menu", frame: f, visibleFrame: f)
        let side = ScreenGeometry(id: "side", frame: g, visibleFrame: g)
        let invalid = ScreenGeometry(id: "menu", frame: f, visibleFrame: g)
        #expect(SystemScreens.identifiedTopology([nil, side]).isEmpty)
        #expect(SystemScreens.identifiedTopology([invalid, side]).isEmpty)
        #expect(SystemScreens.identifiedTopology([primary, side, primary]).isEmpty)
        #expect(SystemScreens.identifiedTopology([primary, nil, side]) == [primary, side])
    }

    @Test func ambiguousDisplayCannotContributeAPresentationWitnessOrBecomeResident() async {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let main = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: main, present: { _ in })
        defer { panels.stop(); main.close(); host.stop() }
        let r = SurfaceRect(width: 1000, height: 800)
        let good = ScreenGeometry(id: "primary", frame: r, visibleFrame: r)
        let bad = ScreenGeometry(id: "duplicate", frame: r, visibleFrame: .init(width: 0, height: 0))
        let other = ScreenGeometry(id: "duplicate", frame: r, visibleFrame: r)
        await host.setPlacement(edge: .right, displayID: "duplicate")
        var observed = [String]()
        panels.fixtureFullscreen = { id in observed.append(id); return nil }
        let unknown = ScreenGeometry(id: "unidentified-display", frame: r, visibleFrame: r)
        panels.update(screens: [bad, other, unknown, good])
        #expect(observed == ["primary"])
        #expect(host.panelContents.keys.sorted() == ["primary"] && main.hasPlacement)
        #expect(host.configuration.preferredDisplayID == "duplicate")
    }

    @Test func disconnectReclaimsFloatingCallbacksAndReusesTheResidentController() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let main = EdgeWindowController(host: host)
        var presented = [EdgeWindowController]()
        let panels = DisplayPanels(host: host, primary: main, present: { presented.append($0) })
        defer { panels.stop(); main.close(); host.stop() }
        let f = SurfaceRect(width: 1600, height: 900)
        let g = SurfaceRect(x: -800, width: 800, height: 1280)
        let a = ScreenGeometry(id: "a", frame: f, visibleFrame: f)
        let b = ScreenGeometry(id: "b", frame: g, visibleFrame: g)
        var settings = DisplaySettings()
        settings.policy = .pinned
        settings.placement = .floating
        settings.measures[.panelWidth] = .init(250)
        await host.setDisplaySettings(settings, id: b.id)
        await host.setPlacement(edge: .right, displayID: a.id)
        let saved = host.configuration, states = host.registry.states
        panels.update(screens: [a,b])
        let old = try #require(presented.first { $0 !== main })
        let staleMove = try #require((old.window as? EdgePanel)?.floatMoved)
        let primaryWindow = main.window
        panels.update(screens: [b])
        staleMove(.init(x: 5, y: 6))
        #expect(host.configuration == saved && !old.hasPlacement && main.requestedFrame?.width == 250)
        presented.removeAll()
        panels.update(screens: [b,a])
        #expect(presented.first === main && panels.secondaryIDs == ["b"])
        #expect(main.window === primaryWindow && main.requestedFrame?.width == 240)
        #expect(host.configuration == saved && host.registry.states == states)
        await host.setSurfaceHidden(true)
        presented.removeAll()
        for _ in 0..<10 { panels.update(screens: [b,a]) }
        #expect(presented.isEmpty && !main.hasPlacement && panels.secondaryIDs.isEmpty)
        #expect(!old.window!.isVisible && main.window === primaryWindow)
    }

    @Test func onlyFreshLiveDisplaySamplesCanRenewAManagementReturnWitness() {
        let view = FullscreenPresentation(host: HostSession(store: MemoryConfigurationStore()), domains: nil)
        let frame = SurfaceRect(width: 900, height: 700)
        let screen = ScreenGeometry(id: "secondary", frame: frame, visibleFrame: frame)
        let session = UUID()
        var events = [String](), deadlines = [Double?]()
        view.updateTopology([screen], uptime: 100)
        view.management = { _, state, deadline in events.append(state); deadlines.append(deadline) }
        func feed(_ revision: UInt64, end: Double, suspended: Bool = false) {
            let reading = FullscreenDisplaySample(session: session, revision: revision, validUntil: end,
                                                   observation: .ordinary(workspace: nil))
            _ = view.sample(screen: screen, override: reading, now: Date(), uptime: 105, suspended: suspended)
        }
        feed(1, end: 110)
        feed(1, end: 111) // an ordinary redraw must not extend the lease
        feed(2, end: 115)
        feed(3, end: 116, suspended: true)
        feed(4, end: 117)
        view.updateTopology([], uptime: 106)
        #expect(events == ["ordinary", "ordinary", "unknown", "ordinary", "unknown"])
        #expect(deadlines == [110, 115, nil, 117, nil])
    }

    @Test func samePointFramesWithChangedRotationOrScaleRetireDragAndFullscreenWitnesses() async throws {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let panel = EdgeWindowController(host: host)
        defer { panel.close(); host.stop() }
        let view = FullscreenPresentation(host: host, domains: nil)
        var events = [String]()
        view.management = { _, state, _ in events.append(state) }
        let session = UUID()
        let window = ManagedWindowID(pid: 8, launch: 10, number: 15, element: UUID())
        let area = SurfaceRect(x: -800, width: 800, height: 1280)
        let screens = [(0.0, 1.0), (180.0, 1.0), (180.0, 2.0)].map {
            ScreenGeometry(id: "side", frame: area, visibleFrame: area, rotationDegrees: $0.0, backingScale: $0.1)
        }
        var settings = DisplaySettings()
        settings.placement = .floating
        settings.measures[.panelWidth] = .init(260.5)
        await host.setDisplaySettings(settings, id: "side")
        let saved = host.configuration
        let edge = try #require(panel.window)
        #expect(edge.animationBehavior == .none)
        var previousMove: ((NSPoint) -> Void)?
        for (index, screen) in screens.enumerated() {
            let t = Double(200 + index)
            view.updateTopology([screen], uptime: t)
            panel.place(on: screen, primary: "resident", content: .spacesOnly)
            if let previousMove {
                previousMove(.init(x: 3, y: 5))
                #expect(events.last == "unknown")
            }
            let nativeFrame = try #require(panel.requestedFrame)
            // A Spaces-only display still exposes its selector before any
            // preview is observed. No unselected domain consumes the viewport.
            #expect(host.configuration == saved && nativeFrame.width == 260.5)
            #expect(nativeFrame.height == 68)
            let reading = FullscreenDisplaySample(session: session, revision: UInt64(index + 1), validUntil: t + 12,
                                                  observation: .native(window: window), beganUptime: t)
            _ = view.sample(screen: screen, override: reading, now: Date(), uptime: t, suspended: false)
            #expect(events.last == "hold")
            previousMove = try #require((panel.window as? EdgePanel)?.floatMoved)
        }
        previousMove?(.init(x: 3, y: 5))
        try await waitForConfiguration { host.configuration.displays["side"]?.floatingPosition?.x == 3 }
        #expect(host.configuration.displays["side"]?.floatingPosition?.x == 3)
    }

    @Test func systemWakeDoesNotReleaseTheDisplayOrLoginLockOnItsOwn() {
        var state = DesktopSessionAvailability()
        func observe(_ event: DesktopSessionAvailability.Event, console: Bool = true, locked: Bool = false, awake: Bool = true) {
            state.observe(event, hasAwakeDisplay: awake, consoleActive: console, consoleLocked: locked)
        }
        observe(.sample)
        #expect(!state.unavailable)
        observe(.willSleep)
        observe(.screensSleep)
        observe(.screensWake)
        #expect(state.desktopAsleep)
        observe(.locked)
        observe(.didWake)
        #expect(!state.desktopAsleep && state.unavailable)
        observe(.unlocked, locked: true)
        #expect(state.unavailable)
        observe(.sample, console: false)
        #expect(state.unavailable)
        observe(.resigned)
        observe(.sample)
        #expect(state.unavailable)
        observe(.becameActive, awake: false)
        #expect(state.desktopAsleep && !state.sessionRestricted)
        observe(.sample)
        #expect(!state.unavailable)
    }

    @Test func wakingRejectsUnexpiredFullscreenAndReturnReadsFromBeforeResume() {
        let view = FullscreenPresentation(host: HostSession(store: MemoryConfigurationStore()), domains: nil)
        let frame = SurfaceRect(width: 1200, height: 900)
        let screen = ScreenGeometry(id: "fixture", frame: frame, visibleFrame: frame)
        let session = UUID(), window = ManagedWindowID(pid: 4, launch: 8, number: 12, element: UUID())
        var notices: [String] = []
        view.management = { _, message, _ in notices.append(message) }
        func feed(_ revision: UInt64, _ began: Double?, _ observation: DesktopFullscreenObservation, _ now: Double) -> Bool {
            let sample = FullscreenDisplaySample(session: session, revision: revision, validUntil: now + 5,
                                                  observation: observation, beganUptime: began)
            return view.sample(screen: screen, override: sample, now: Date(), uptime: now)
        }
        view.updateTopology([screen], uptime: 10)
        #expect(feed(1, 10, .native(window: window), 10.5))
        view.sessionBoundary(uptime: 11)
        view.sessionBoundary(uptime: 12)
        #expect(feed(2, 11.9, .ordinary(workspace: nil), 13))
        #expect(feed(3, nil, .ordinary(workspace: nil), 13))
        #expect(notices == ["hold", "unknown"])
        #expect(!feed(4, 12.5, .ordinary(workspace: nil), 13))
        #expect(notices == ["hold", "unknown", "ordinary"])
    }

    @Test func reconnectAndRotationRequireAnObservationStartedOnTheNewTopology() {
        let view = FullscreenPresentation(host: HostSession(store: MemoryConfigurationStore()), domains: nil)
        let portrait = SurfaceRect(x: -800, width: 800, height: 1280)
        let wide = SurfaceRect(x: -1280, width: 1280, height: 800)
        let a = ScreenGeometry(id: "stable-display", frame: portrait, visibleFrame: portrait)
        let b = ScreenGeometry(id: a.id, frame: wide, visibleFrame: wide)
        let session = UUID(), window = ManagedWindowID(pid: 11, launch: 22, number: 33, element: UUID())
        var events = [String]()
        view.management = { _, state, _ in events.append(state) }
        func feed(_ screen: ScreenGeometry, _ revision: UInt64, began: Double, ordinary: Bool = false) {
            let sample = FullscreenDisplaySample(session: session, revision: revision, validUntil: began + 12,
                observation: ordinary ? .ordinary(workspace: nil) : .native(window: window), beganUptime: began)
            _ = view.sample(screen: screen, override: sample, now: Date(), uptime: 105)
        }
        view.updateTopology([a], uptime: 100)
        feed(a, 1, began: 100)
        view.updateTopology([b], uptime: 102)
        feed(b, 2, began: 101, ordinary: true)
        #expect(events == ["hold", "unknown"])
        feed(b, 3, began: 103, ordinary: true)
        view.updateTopology([], uptime: 103)
        view.updateTopology([b], uptime: 104)
        feed(b, 4, began: 103)
        #expect(events.last == "unknown")
        feed(b, 5, began: 105)
        #expect(events.last == "hold")
    }

    @Test func twoHiddenControllersShareHostAndOnlyPrimaryOwnsDomains() async {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let original = host.registry.states
        let main = EdgeWindowController(host: host)
        var called = [EdgeWindowController]()
        let panels = DisplayPanels(host: host, primary: main, present: { called.append($0) })
        let frame = SurfaceRect(width: 1600, height: 1000)
        let screens = ["a", "b"].map { ScreenGeometry(id: $0, frame: frame, visibleFrame: frame) }
        panels.update(screens: screens)
        #expect(called.count == 1 && panels.secondaryIDs.isEmpty)
        var secondary = DisplaySettings()
        secondary.policy = .pinned
        secondary.measures[.panelWidth] = .init(273.5)
        await host.setDisplaySettings(secondary, id: "b")
        called.removeAll()
        panels.update(screens: screens)
        #expect(panels.secondaryIDs == ["b"] && called.count == 2)
        #expect(called.allSatisfy { $0.window?.isVisible == false })
        let second = called.first { $0 !== main }
        #expect(second?.requestedFrame?.width == 273.5)
        #expect(second?.window?.frame == second?.requestedFrame || second?.window?.frame == second?.requestedFrame?.integral)
        #expect(main.window?.frame.width == 240 && main.window?.collectionBehavior.contains(.fullScreenNone) == true)
        panels.dismiss("b")
        panels.update(screens: screens)
        #expect(panels.secondaryIDs.isEmpty && host.registry.states == original)
        called.removeAll()
        panels.request("b")
        panels.update(screens: screens)
        #expect(panels.secondaryIDs == ["b"])
        // The request precedes construction of the new secondary controller.
        // Its Spaces choice must not replace the primary's shared selection.
        let requested = called.first { $0 !== main }
        #expect(requested?.domainSelection.activeModuleID == BuiltinCatalog.desktop)
        #expect(main.domainSelection.activeModuleID == nil && host.registry.states == original)
        await host.setPlacement(edge: .left, displayID: "b")
        panels.update(screens: screens)
        #expect(panels.secondaryIDs.isEmpty && main.requestedFrame?.width == 273.5)
        #expect(main.window?.frame == main.requestedFrame || main.window?.frame == main.requestedFrame?.integral)
        panels.stop()
        main.close()
        host.stop()
    }

    @Test func secondaryOnlyObservationPreservesRolesWithoutPresentingOnPrimary() async {
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let main = EdgeWindowController(host: host)
        var presented = [EdgeWindowController]()
        let panels = DisplayPanels(host: host, primary: main, present: { presented.append($0) })
        defer { panels.stop(); main.close(); host.stop() }
        let a = SurfaceRect(width: 1600, height: 1000), b = SurfaceRect(x: -800, width: 800, height: 1280)
        let screens = [ScreenGeometry(id: "a", frame: a, visibleFrame: a), ScreenGeometry(id: "b", frame: b, visibleFrame: b)]
        var settings = DisplaySettings()
        settings.policy = .pinned
        await host.setDisplaySettings(settings, id: "b")
        await host.setPlacement(edge: .left, displayID: "a")
        panels.update(screens: screens, presentingOnly: "b")
        #expect(!main.hasPlacement && panels.secondaryIDs == ["b"])
        #expect(host.panelContents["b"] == .spacesOnly && host.panelContents["a"] != nil)
        #expect(presented.count == 1 && presented.first !== main && presented.first?.window?.ignoresMouseEvents == true)
        presented.removeAll()
        panels.update(screens: [screens[0]], presentingOnly: "b")
        #expect(!main.hasPlacement && panels.secondaryIDs.isEmpty && presented.isEmpty)
        #expect(host.panelContents["b"] == nil)
        await host.setPlacement(edge: .right, displayID: "b")
        panels.update(screens: screens, presentingOnly: "b")
        #expect(presented.count == 1 && presented.first === main && panels.secondaryIDs.isEmpty)
    }

    @Test func constrainedV2PresentationKeepsItsPanelAndNeverCommitsItsNaturalFrame() async throws {
        _ = NSApplication.shared
        let store = MemoryConfigurationStore(), frame = SurfaceRect(x: -800, width: 800, height: 1280)
        // V2 retains an individually accessible surface at 168 pt. It no longer
        // folds the entire workbench at the retired 176 pt comfort threshold.
        let usable = SurfaceRect(x: -168, y: 40, width: 168, height: 620)
        let screen = ScreenGeometry(id: "portrait", frame: frame, visibleFrame: usable)
        let host = HostSession(store: store)
        await host.start()
        let panel = EdgeWindowController(host: host)
        defer { panel.close(); host.stop() }
        var settings = DisplaySettings()
        settings.measures = [.panelWidth: .init(260), .textSize: .init(16)]
        await host.setDisplaySettings(settings, id: screen.id)
        let persisted = store.value, modules = host.registry.states
        panel.place(on: screen, primary: screen.id, content: .full)
        let initial = try #require(panel.requestedFrame), window = try #require(panel.window)
        let originalHostView = try #require(window.contentView?.subviews.first { $0 is NSHostingView<EdgeSurfaceView> })
        #expect(initial.width == settings.committedPanelThickness(in: usable.width, edge: .right) && initial.width < usable.width && initial.height > 0 && initial.height < usable.height)
        #expect(!originalHostView.isHidden && !panel.temporarilyExpanded)
        for _ in 0..<2 {
            panel.toggleTemporaryExpansion()
            let opened = try #require(panel.requestedFrame)
            #expect(!panel.temporarilyExpanded && opened == initial)
            #expect(opened.minX >= usable.x && opened.maxX <= usable.x + usable.width)
            #expect(opened.minY >= usable.y && opened.maxY <= usable.y + usable.height)
            #expect(!originalHostView.isHidden && panel.window === window)
            panel.place(on: screen, primary: screen.id, content: .full)
            #expect(!panel.temporarilyExpanded && panel.requestedFrame == opened)
        }
        #expect(store.value == persisted && host.configuration == persisted && host.registry.states == modules)
        #expect(originalHostView.superview === window.contentView && !window.isVisible)
        panel.toggleTemporaryExpansion()
        let restored = ScreenGeometry(id: screen.id, frame: frame, visibleFrame: frame)
        panel.place(on: restored, primary: screen.id, content: .full)
        let restoredFrame = try #require(panel.requestedFrame)
        #expect(!panel.temporarilyExpanded && restoredFrame.width == 260 && restoredFrame.height < frame.height)
        #expect(!originalHostView.isHidden && store.value == persisted)
    }

    @Test func retiredExtremeInsetsCannotObstructTheAvailablePanel() async throws {
        _ = NSApplication.shared
        let area = SurfaceRect(x: -800, width: 800, height: 1280)
        let screen = ScreenGeometry(id: "portrait", frame: area, visibleFrame: area)
        let store = MemoryConfigurationStore(), host = HostSession(store: store)
        await host.start()
        let panel = EdgeWindowController(host: host)
        defer { panel.close(); host.stop() }
        for (side, top) in [(790.0, 34.0), (17.0, 1270.0), (790.0, 1270.0)] {
            var settings = DisplaySettings()
            settings.visualStyleRevision = 0
            settings.measures = [.panelWidth: .init(20), .panelHeight: .init(20),
                                 .sideInset: .init(side), .topInset: .init(top), .reservedWidth: .init(96)]
            await host.setDisplaySettings(settings, id: screen.id)
            let persisted = store.value
            let committed = try #require(host.configuration.displays[screen.id])
            panel.place(on: screen, primary: screen.id, content: .full)
            let ready = try #require(panel.requestedFrame)
            #expect(ready.width == 220 && ready.height > 0 && ready.height < area.height)
            #expect(ready.minX >= area.x && ready.maxX <= area.x + area.width)
            #expect(ready.minY >= area.y && ready.maxY <= area.y + area.height)
            #expect(committed.measures[.sideInset] == nil && committed.measures[.topInset] == nil)
            #expect(committed.retiredVisualOverrides[.sideInset] == Measure(side))
            #expect(committed.retiredVisualOverrides[.topInset] == Measure(top))
            let content = try #require(panel.window?.contentView?.subviews.first { $0 is NSHostingView<EdgeSurfaceView> })
            #expect(!content.isHidden)
            panel.toggleTemporaryExpansion()
            #expect(!panel.temporarilyExpanded && panel.requestedFrame == ready && store.value == persisted)
        }
    }

    @Test func retiredPercentageTypeBecomesReadableWithoutLosingItsOriginalValue() async throws {
        _ = NSApplication.shared
        let area = SurfaceRect(x: -800, width: 800, height: 1280)
        let screen = ScreenGeometry(id: "portrait", frame: area, visibleFrame: area)
        let store = MemoryConfigurationStore(), host = HostSession(store: store)
        await host.start()
        let panel = EdgeWindowController(host: host)
        defer { panel.close(); host.stop() }
        var settings = DisplaySettings()
        settings.visualStyleRevision = 0
        settings.measures = [.panelHeight: .init(450), .textSize: .init(0.01, .percent), .labelSize: .init(0.01, .percent)]
        await host.setDisplaySettings(settings, id: screen.id)
        let committed = try #require(host.configuration.displays[screen.id])
        panel.place(on: screen, primary: screen.id, content: .full)
        let ready = try #require(panel.requestedFrame)
        #expect(!panel.temporarilyExpanded && ready.width == 240 && ready.height > 0 && ready.height < area.height)
        #expect(committed.measures[.textSize] == Measure(12) && committed.measures[.labelSize] == Measure(10))
        #expect(committed.retiredVisualOverrides[.textSize] == settings.measures[.textSize])
        #expect(committed.retiredVisualOverrides[.labelSize] == settings.measures[.labelSize])
        let content = try #require(panel.window?.contentView?.subviews.first { $0 is NSHostingView<EdgeSurfaceView> })
        #expect(!content.isHidden)
        panel.toggleTemporaryExpansion()
        #expect(!panel.temporarilyExpanded && panel.requestedFrame == ready && store.value.displays[screen.id] == committed)
    }

    /// Native input callbacks enqueue persistence. Wait for the committed value,
    /// including a Task that has not entered the Host save queue yet.
    private func waitForConfiguration(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func desktopReservationKeepsASeparateSymmetricClearanceToken() throws {
        var settings = DisplaySettings()
        settings.edge = .right
        let screen = SurfaceRect(width: 1440, height: 900)
        let usable = SurfaceRect(x: 0, y: 30, width: 1440, height: 840)
        let area = try DesktopWorkArea(display: "clearance", screen: screen, usable: usable,
                                       primary: true, settings: settings, fallbackEdge: .right)
        let panel = settings.committedPanelThickness(in: usable.width, edge: .right)
        let edgeInset = settings.edgeInset(in: usable.width)
        let reserved = usable.width - area.ordinary.width
        #expect(abs(reserved - panel - edgeInset - DesktopWorkArea.avoidanceClearance) < 0.01)
    }

    @Test func rightDockedTopAnchorTouchesTheSystemUsableTopEdge() async throws {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        defer { host.stop() }
        var settings = DisplaySettings()
        settings.edge = .right
        settings.anchor = .top
        let id = "top-edge-anchor"
        await host.setDisplaySettings(settings, id: id)
        let screenFrame = SurfaceRect(width: 1440, height: 900)
        let visible = SurfaceRect(x: 0, y: 30, width: 1440, height: 840)
        let screen = ScreenGeometry(id: id, frame: screenFrame, visibleFrame: visible)
        let controller = EdgeWindowController(host: host)
        defer { controller.removePlacement(); controller.close() }
        controller.place(on: screen, primary: id, content: .full)
        let placed = try #require(controller.requestedFrame)
        #expect(abs(placed.maxY - (visible.y + visible.height)) < 0.01)
    }

}
