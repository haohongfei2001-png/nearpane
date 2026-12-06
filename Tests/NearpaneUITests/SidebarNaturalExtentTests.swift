import AppKit
import Testing
@testable import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct SidebarNaturalExtentTests {
    @Test func horizontalNativePanelRefitsWhenObservedSpacesArriveAfterTools() async throws {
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
        for id in order { _ = host.moveModule(id, before: nil) }
        let frame = SurfaceRect(width: 1920, height: 1080)
        let screen = ScreenGeometry(id: "horizontal-intrinsic", frame: frame, visibleFrame: frame)
        var settings = DisplaySettings()
        settings.edge = .bottom
        host.setDisplaySettings(settings, id: screen.id)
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
        func expected(_ count: Int) throws -> SurfaceRect {
            try #require(PanelSizeLayout(settings: settings, screen: screen, edge: .bottom,
                content: .full, voice: true, tray: true, floating: false,
                toolOrder: order, spaceCount: count)).frame
        }
        host.bus.resetDesktopSession()
        try publish(count: 0, revision: 1)
        // The sole explicit placement. Later observations must resize the same
        // native window through the production view/controller bridge.
        controller.place(on: screen, primary: screen.id, content: .full)
        controller.presentIfNeeded()
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let identity = window.windowNumber
        var frameFailure = ""
        func waitForFrame(_ expected: SurfaceRect) async throws -> Bool {
            let started = ContinuousClock.now, deadline = started.advanced(by: .seconds(3))
            var lastSample = window.frame, samples = 0
            func matches(_ frame: NSRect) -> Bool {
                abs(frame.width - expected.width) <= 1 && abs(frame.minX - expected.x) <= 1
            }
            repeat {
                content.layoutSubtreeIfNeeded()
                content.displayIfNeeded()
                lastSample = window.frame; samples += 1
                if matches(lastSample) { return true }
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < deadline
            // The last suspension can resume after the deadline even though
            // the native frame settled meanwhile. Inspect once without another
            // wait or layout pass; failure must describe the current rectangle.
            let atDeadline = window.frame
            if matches(atDeadline) { return true }
            frameFailure = "expected=\(expected); lastSample=\(lastSample); atDeadline=\(atDeadline); content=\(content.bounds); samples=\(samples); elapsed=\(started.duration(to: .now))"
            return false
        }
        let tools = try expected(0), three = try expected(3)
        try #require(try await waitForFrame(tools), "\(frameFailure)")
        let saved = host.configuration
        try publish(count: 3, revision: 2)
        #expect(three.width > tools.width + 900)
        #expect(try await waitForFrame(three), "\(frameFailure)")
        #expect(abs(content.bounds.width - three.width) <= 1)
        #expect(window.windowNumber == identity)
        try publish(count: 0, revision: 3)
        #expect(try await waitForFrame(tools), "\(frameFailure)")
        #expect(window.windowNumber == identity && host.configuration == saved)
    }
}
