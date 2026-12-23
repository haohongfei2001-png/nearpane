import AppKit
import Testing
@testable import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct SidebarNaturalExtentTests {
    @Test func horizontalNativePanelKeepsTheFourImageFootprintAcrossSpaceAndToolChanges() async throws {
        _ = NSApplication.shared
        let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.clock, BuiltinCatalog.desktop]
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.manifests.map {
            ModulePreference(id: $0.id, enabled: order.contains($0.id), pinned: false)
        }
        let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        for id in order { _ = await host.moveModule(id, before: nil) }
        let frame = SurfaceRect(width: 1920, height: 1080)
        let screen = ScreenGeometry(id: "horizontal-intrinsic", frame: frame, visibleFrame: frame)
        var settings = DisplaySettings()
        settings.edge = .bottom
        await host.setDisplaySettings(settings, id: screen.id)
        let session = UUID()
        func publish(count: Int, revision: UInt64) throws {
            let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
            let windows = (0..<count).map { index in
                let bounds = SurfaceRect(x: Double(30 + index * 120), y: 40, width: 800, height: 600)
                return WindowObservation(id: "intrinsic-\(index)", displayID: screen.id, bounds: bounds,
                    membership: .unknown, confidence: .unknown,
                    metadata: .init(number: UInt32(index + 1), pid: 100000, launchMicroseconds: 100,
                        element: nil, globalFrame: bounds, frontToBack: index, minimized: false, fullScreen: false,
                        isOnscreen: true, onActiveDesktop: true, hasCatalogGeometry: true))
            }
            let snapshot = DesktopSnapshot.observed(
                .init(session: session, revision: revision, parentPID: 1,
                    fixtureWindows: windows.compactMap { $0.metadata?.number }, anchors: [], experimentalSpaces: false),
                from: now, to: now, build: "fixture", topology: "one", consistent: true, separateSpaces: true,
                displays: [.init(id: screen.id, frame: frame, rotationDegrees: 0, backingScale: 1, usable: frame)],
                scopes: [], windows: windows,
                evidence: .init(population: .markedFixture, accessibility: .denied, spaces: .unavailable,
                    rows: [], windowLimitReached: false, beganUptime: uptime, endedUptime: uptime))
            try #require(host.bus.acceptDesktop(snapshot))
        }
        // Independent screen-space expectations. The selector's left edge is
        // the display midpoint minus half its own width, even when expanded.
        let buttons = SurfaceRect(x: 840, y: 0, width: 240, height: 68)
        let expanded = SurfaceRect(x: 840, y: 0, width: 488, height: 144)
        host.bus.resetDesktopSession()
        try publish(count: 0, revision: 1)
        // The sole explicit placement. Selection and later observations must
        // refit this native window through the production view/controller bridge.
        controller.place(on: screen, primary: screen.id, content: .full)
        controller.presentIfNeeded()
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let identity = window.windowNumber
        func waitForFrame(_ expected: SurfaceRect) async throws -> Bool {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            repeat {
                content.layoutSubtreeIfNeeded()
                content.displayIfNeeded()
                if abs(window.frame.width - expected.width) <= 1,
                   abs(window.frame.minX - expected.x) <= 1,
                   abs(window.frame.minY - expected.y) <= 1,
                   abs(window.frame.height - expected.height) <= 1 { return true }
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < deadline
            return false
        }
        try #require(try await waitForFrame(buttons))
        let saved = host.configuration
        try publish(count: 3, revision: 2)
        try await Task.sleep(for: .milliseconds(120))
        #expect(controller.domainSelection.activeModuleID == nil)
        #expect(try await waitForFrame(buttons))
        // A controller unit test selects through the same shared state as the
        // real button. Native button delivery has separate packaged UI coverage.
        controller.domainSelection.selectManually(BuiltinCatalog.desktop, favoriteIDs: [])
        controller.domainSelection.collapseOverflow()
        #expect(try await waitForFrame(expanded))
        #expect(abs(content.bounds.width - expanded.width) <= 1)
        #expect(abs(content.bounds.height - expanded.height) <= 1)
        #expect(window.windowNumber == identity)
        try publish(count: 0, revision: 3)
        #expect(try await waitForFrame(expanded))
        controller.domainSelection.selectManually(BuiltinCatalog.screenshots, favoriteIDs: [])
        controller.domainSelection.collapseOverflow()
        #expect(try await waitForFrame(expanded))
        try publish(count: 3, revision: 4)
        try await Task.sleep(for: .milliseconds(120))
        #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.screenshots)
        #expect(try await waitForFrame(expanded))
        #expect(window.windowNumber == identity && host.configuration == saved)
    }
}
