import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Real, unordered NSPanels with injected ordinary-window width budgets.
/// These do not move third-party windows or claim a live AX refusal test.
@MainActor @Suite(.serialized)
struct OrdinaryWindowSpaceTests {
    private let screen = ScreenGeometry(id: "ordinary-width-fixture",
        frame: .init(x: 10_000, width: 1440, height: 900),
        visibleFrame: .init(x: 10_000, y: 30, width: 1440, height: 840))

    private func fixture(edge: SurfaceEdge, minimized: Bool = false, floating: Bool = false) async
        -> (HostSession, MemoryConfigurationStore, EdgeWindowController) {
        _ = NSApplication.shared
        var configuration = HostConfiguration()
        configuration.preferredDisplayID = screen.id
        configuration.surfaceMinimized = minimized
        let enabled = [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.files]
        configuration.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: enabled.contains($0.id), pinned: false)
        }
        var settings = DisplaySettings()
        settings.edge = edge
        settings.measures[.panelWidth] = Measure(420)
        if floating { settings.placement = .floating }
        configuration.displays[screen.id] = settings
        let store = MemoryConfigurationStore(configuration)
        let host = HostSession(store: store, provider: UnavailableDesktopProvider(), includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        let primary = floating ? "other-display" : screen.id
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        return (host, store, controller)
    }

    @Test(arguments: [SurfaceEdge.left, .right], [false, true])
    func aTemporaryBudgetRetainsSelectionAndSavedWidthAtBothEdges(_ edge: SurfaceEdge, minimized: Bool) async throws {
        let (host, store, controller) = await fixture(edge: edge, minimized: minimized)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let panel = try #require(controller.window)
        let original = panel.frame, saved = store.value
        func place() { controller.place(on: screen, primary: screen.id, content: .toolsOnly) }
        controller.ordinaryWindowWidthLimit = 300
        for _ in 0..<8 {
            place()
            #expect(panel.frame.width == 300 && store.value == saved)
            #expect(edge == .left ? panel.frame.minX == original.minX : panel.frame.maxX == original.maxX)
        }
        #expect(!controller.placementNeedsRecovery)
        #expect(host.sidebarPlacementStatus[screen.id]?.contains("暂时变窄") == true)
        #expect(host.sidebarPlacementStatus["other-display"] == nil)
        if !minimized {
            controller.ordinaryWindowWidthLimit = 200
            place()
            #expect(panel.frame.width == 200 && !controller.placementNeedsRecovery)
        }
        controller.ordinaryWindowWidthLimit = 120
        place()
        #expect(panel.frame.width == WorkbenchViewport.columnWidth && controller.placementNeedsRecovery)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        controller.domainSelection.selectManually(BuiltinCatalog.screenshots, favoriteIDs: [BuiltinCatalog.screenshots])
        place()
        #expect(panel.frame.width == WorkbenchViewport.columnWidth && controller.hasPlacement)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        controller.ordinaryWindowWidthLimit = 0
        place()
        #expect(panel.frame.width == WorkbenchViewport.columnWidth && controller.hasPlacement)
        #expect(host.sidebarPlacementStatus[screen.id]?.contains("无法同时容纳") == true)
        controller.ordinaryWindowWidthLimit = nil
        place()
        #expect(panel.frame.width == original.width && !controller.placementNeedsRecovery)
        #expect(host.sidebarPlacementStatus[screen.id] == nil && store.value == saved)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func aWidthBudgetDoesNotConstrainHorizontalHeight(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge: edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let panel = try #require(controller.window)
        let original = panel.frame, saved = store.value
        controller.ordinaryWindowWidthLimit = 0
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        #expect(panel.frame == original && store.value == saved)
        #expect(host.sidebarPlacementStatus[screen.id] == nil)
    }

    @Test func aFloatingSecondaryDoesNotTakeAnOrdinaryEdgeBudget() async throws {
        let (host, store, controller) = await fixture(edge: .right, floating: true)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let panel = try #require(controller.window)
        let original = panel.frame, saved = store.value
        controller.ordinaryWindowWidthLimit = 0
        controller.place(on: screen, primary: "other-display", content: .toolsOnly)
        #expect(panel.frame == original && store.value == saved)
        #expect(host.sidebarPlacementStatus[screen.id] == nil)
    }
}
