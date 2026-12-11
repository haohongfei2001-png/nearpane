import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Optional hardware observation. Never enable Stage Manager, activate or
/// display a window, inspect window titles, capture pixels or send input.
/// This measures what AppKit accepts for an unordered production panel.
@MainActor @Suite(.serialized)
struct StageManagerReadOnlyTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_STAGE_READ_ONLY"] == "1"))
    func compareUnorderedPanelWithCurrentlyVisibleSystemGeometry() async throws {
        _ = NSApplication.shared
        let state = StageManagerPreference.read()
        guard state == true else {
            print("NP_STAGE_READ_ONLY NOT_RUN stage=\(state == false ? "off" : "unknown")")
            return
        }
        var observations = StageManagerThumbnailObservation()
        var comparisons = 0
        for sample in 1...3 {
            let screens = SystemScreens.geometry()
            let displayFrames = NSScreen.screens.map(\.frame)
            let top = try #require(displayFrames.first?.maxY)
            let raw = await Task.detached(priority: .utility) {
                StageManagerThumbnailObservation.read(menuBarScreenTop: top)
            }.value
            guard let raw, StageManagerPreference.read() == true,
                  displayFrames == NSScreen.screens.map(\.frame) else {
                print("NP_STAGE_READ_ONLY NOT_RUN unavailableOrChanged sample=\(sample)")
                return
            }
            let frames = observations.coalesced(raw, on: displayFrames)
            for (index, screen) in screens.enumerated() {
                let visible = screen.visibleFrame
                let safe = CGRect(x: visible.x, y: visible.y, width: visible.width, height: visible.height)
                for edge in [SurfaceEdge.left, .right] {
                    let side = raw.filter { row in
                        guard safe.contains(CGPoint(x: row.midX, y: row.midY)),
                              row.width <= safe.width / 4, row.height <= safe.height / 2 else { return false }
                        return edge == .left ? row.maxX <= safe.minX + safe.width / 4
                            : row.minX >= safe.maxX - safe.width / 4
                    }
                    guard !side.isEmpty else { continue }
                    comparisons += 1
                    try await compare(screen: screen, edge: edge, frames: frames, current: side,
                                      sample: sample, screenIndex: index)
                }
            }
            if sample < 3 { try await Task.sleep(for: .milliseconds(400)) }
        }
        print("NP_STAGE_READ_ONLY \(comparisons > 0 ? "OBSERVED" : "NOT_RUN noVisibleThumbnails") comparisons=\(comparisons)")
    }

    private func compare(screen: ScreenGeometry, edge: SurfaceEdge, frames: [CGRect], current: [CGRect],
                         sample: Int, screenIndex: Int) async throws {
        var settings = DisplaySettings()
        settings.edge = edge
        var configuration = HostConfiguration()
        configuration.displays[screen.id] = settings
        configuration.modules = BuiltinCatalog.productManifests.map {
            ModulePreference(id: $0.id, enabled: PublicReleasePreset.hostModuleIDs.contains($0.id))
        }
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: UnavailableDesktopProvider(),
                               includeSampleModules: false, publicRelease: true, automaticDesktopRefreshAllowed: { false })
        await host.start()
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let panel = try #require(controller.window)
        controller.nativeStageThumbnailFrames = frames
        let anchor = try #require(settings.panel(on: screen, fallbackEdge: edge))
        let x = edge == .left ? anchor.x : anchor.x + anchor.width
        for phase in ["workspace", "column", "reopen"] {
            if phase == "column" { try #require(await host.setSurfaceMinimized(true)) }
            else { controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo]) }
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            try #require(controller.hasPlacement && !panel.isVisible)
            let accepted = panel.frame
            let overlaps = current.filter { !$0.intersection(accepted).isEmpty }.count
            print("NP_STAGE_READ_ONLY sample=\(sample) display=\(screenIndex) edge=\(edge.rawValue) mode=\(phase) " +
                  "surfaces=\(current.count) width=\(accepted.width) height=\(accepted.height) intersections=\(overlaps)")
            #expect(overlaps == 0)
            #expect(abs((edge == .left ? accepted.minX : accepted.maxX) - x) <= 1)
            #expect(phase == "column" ? accepted.width == 68 : accepted.width > 68)
        }
    }
}
