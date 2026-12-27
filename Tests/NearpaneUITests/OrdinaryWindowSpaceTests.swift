import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Real, unordered NSPanels with injected ordinary-window thickness budgets.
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
        let enabled = [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks]
        configuration.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: enabled.contains($0.id), pinned: false)
        }
        var settings = DisplaySettings()
        settings.edge = edge
        settings.measures[.panelWidth] = Measure(420)
        if edge.isHorizontal { settings.measures[.panelHeight] = Measure(192) }
        if floating { settings.placement = .floating }
        configuration.displays[screen.id] = settings
        let store = MemoryConfigurationStore(configuration)
        let host = HostSession(store: store, provider: UnavailableDesktopProvider(), includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        let primary = floating ? "other-display" : screen.id
        controller.place(on: screen, primary: primary, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo)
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
        controller.ordinaryWindowThicknessLimit = 320
        for _ in 0..<8 {
            place()
            #expect(panel.frame.width == (minimized ? 320 : 298) && store.value == saved)
            #expect(edge == .left ? panel.frame.minX == original.minX : panel.frame.maxX == original.maxX)
        }
        #expect(!controller.placementNeedsRecovery)
        #expect(panel.contentView?.toolTip == nil)
        if !minimized {
            controller.ordinaryWindowThicknessLimit = 200
            place()
            #expect(panel.frame.width == 68 && controller.placementNeedsRecovery)
        }
        controller.ordinaryWindowThicknessLimit = 120
        place()
        #expect(panel.frame.width == WorkbenchViewport.columnWidth && controller.placementNeedsRecovery)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        controller.domainSelection.selectManually(BuiltinCatalog.screenshots)
        place()
        #expect(panel.frame.width == WorkbenchViewport.columnWidth && controller.hasPlacement)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        controller.ordinaryWindowThicknessLimit = 0
        place()
        #expect(panel.frame.width == WorkbenchViewport.columnWidth && controller.hasPlacement)
        #expect(panel.contentView?.toolTip == nil)
        controller.ordinaryWindowThicknessLimit = nil
        place()
        #expect(panel.frame.width == original.width && !controller.placementNeedsRecovery)
        #expect(store.value == saved)
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func aTemporaryHeightBudgetRetainsTheSelectorAndSavedSize(_ edge: SurfaceEdge) async throws {
        let (host, store, controller) = await fixture(edge: edge)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let panel = try #require(controller.window)
        let original = panel.frame, saved = store.value
        func place() { controller.place(on: screen, primary: screen.id, content: .toolsOnly) }
        func anchor(_ frame: CGRect) -> CGFloat { edge == .top ? frame.maxY : frame.minY }
        #expect(original.height == 182)
        controller.ordinaryWindowThicknessLimit = 150
        for _ in 0..<8 {
            place()
            #expect(panel.frame.height == 124 && anchor(panel.frame) == anchor(original))
            #expect(store.value == saved && !controller.placementNeedsRecovery)
        }
        #expect(panel.contentView?.toolTip == nil)
        controller.ordinaryWindowThicknessLimit = 100
        place()
        // Below two keys keep the whole selector and suspend only the workspace.
        #expect(panel.frame.height == 124 && controller.placementNeedsRecovery)
        #expect(panel.frame.width == 68 && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        // Even a narrower temporary allowance cannot expose a partial control.
        controller.domainSelection.selectManually(BuiltinCatalog.screenshots)
        place()
        #expect(panel.frame.height == 124 && controller.placementNeedsRecovery)
        #expect(panel.frame.width == 68 && controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        controller.ordinaryWindowThicknessLimit = DisplaySettings.notebookHeightRange.lowerBound
        place()
        #expect(panel.frame.height == DisplaySettings.notebookHeightRange.lowerBound && !controller.placementNeedsRecovery)
        #expect(store.value == saved && anchor(panel.frame) == anchor(original))
        controller.ordinaryWindowThicknessLimit = 0
        place()
        #expect(panel.frame.height == 124 && controller.hasPlacement)
        controller.ordinaryWindowThicknessLimit = nil
        place()
        #expect(panel.frame.height == original.height && anchor(panel.frame) == anchor(original))
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots && !controller.placementNeedsRecovery)
        #expect(store.value == saved)
    }

    @Test func aFloatingSecondaryDoesNotTakeAnOrdinaryEdgeBudget() async throws {
        let (host, store, controller) = await fixture(edge: .right, floating: true)
        defer { controller.removePlacement(); controller.close(); host.stop() }
        let panel = try #require(controller.window)
        let original = panel.frame, saved = store.value
        controller.ordinaryWindowThicknessLimit = 0
        controller.place(on: screen, primary: "other-display", content: .toolsOnly)
        #expect(panel.frame == original && store.value == saved)
        #expect(panel.contentView?.toolTip == nil)
    }
}
