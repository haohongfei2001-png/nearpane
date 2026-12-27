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
        var comparisons = 0, expanded = 0
        for sample in 1...3 {
            let screens = SystemScreens.geometry()
            let displayFrames = NSScreen.screens.map(\.frame)
            let top = try #require(displayFrames.first?.maxY)
            let raw = await Task.detached(priority: .utility) {
                StageManagerThumbnailObservation.read(menuBarScreenTop: top)
            }.value
            guard let raw, StageManagerPreference.read() == true,
                  displayFrames == NSScreen.screens.map(\.frame), screens == SystemScreens.geometry() else {
                print("NP_STAGE_READ_ONLY NOT_RUN unavailableOrChanged sample=\(sample)")
                return
            }
            // Match DisplayPanels: keep the hover allowance and clip to the
            // usable area, not the physical screen including Dock and menu.
            let usable = screens.map { screen in
                let r = screen.visibleFrame
                return CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
            }
            let frames = observations.placementFrames(raw, on: usable)
            for (index, screen) in screens.enumerated() {
                let safe = usable[index]
                for edge in [SurfaceEdge.left, .right] {
                    let side = raw.filter { row in
                        guard safe.contains(CGPoint(x: row.midX, y: row.midY)),
                              row.width <= safe.width / 4, row.height <= safe.height / 2 else { return false }
                        return edge == .left ? row.maxX <= safe.minX + safe.width / 4
                            : row.minX >= safe.maxX - safe.width / 4
                    }
                    guard !side.isEmpty else { continue }
                    comparisons += 1
                    if try await compare(screen: screen, edge: edge, frames: frames, current: side,
                                         sample: sample, screenIndex: index) { expanded += 1 }
                }
            }
            if sample < 3 { try await Task.sleep(for: .milliseconds(400)) }
        }
        let status = comparisons == 0 ? "NOT_RUN noVisibleThumbnails" :
            (expanded == comparisons ? "OBSERVED" : "LIMITED constrainedEdge")
        print("NP_STAGE_READ_ONLY \(status) comparisons=\(comparisons) expanded=\(expanded)")
    }

    @Test(arguments: [0.0, 76.0, 400.0])
    func occupiedEdgeChecksActualCapacityBeforeExpectingExpansion(clearance: Double) async throws {
        _ = NSApplication.shared
        let bounds = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "stage-fixture", frame: bounds, visibleFrame: bounds)
        let frames = [0.0, 300, 600].map {
            CGRect(x: 1300 - clearance, y: $0, width: 140, height: 300)
        }
        let expanded = try await compare(screen: screen, edge: .right, frames: frames, current: frames,
                                         sample: 0, screenIndex: 0)
        #expect(expanded == (clearance != 76))
    }

    private func compare(screen: ScreenGeometry, edge: SurfaceEdge, frames: [CGRect], current: [CGRect],
                         sample: Int, screenIndex: Int) async throws -> Bool {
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
        let visible = screen.visibleFrame
        let safe = CGRect(x: visible.x, y: visible.y, width: visible.width, height: visible.height)
        let rail = WorkbenchViewport.columnWidth
        let minimum = DisplaySettings.notebookHeightRange.lowerBound
        func fits(_ width: Double) -> Bool {
            let strip = CGRect(x: edge == .left ? x : x - width, y: anchor.y, width: width, height: anchor.height)
            return !StageManagerPanelPlacement.verticalSlots(for: strip, in: safe, avoiding: frames,
                                                             minimumHeight: minimum).isEmpty
        }
        let railFits = fits(rail)
        let minBoard = WorkbenchVisualPolicy.widthRange(in: safe.width).lowerBound
        let boardFits = fits(minBoard + WorkbenchViewport.columnInset)
        var expanded = true
        for phase in ["workspace", "column", "reopen"] {
            if phase == "column" { try #require(await host.setSurfaceMinimized(true)) }
            else { controller.domainSelection.selectManually(BuiltinCatalog.memo) }
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            let context = (sample == 0 ? "fixture " : "") + "sample=\(sample) display=\(screenIndex) edge=\(edge.rawValue) mode=\(phase)"
            try #require(!panel.isVisible)
            try #require(controller.hasPlacement)
            let accepted = panel.frame
            let overlaps = current.filter { !$0.intersection(accepted).isEmpty }.count
            print("NP_STAGE_READ_ONLY \(context) " +
                  "surfaces=\(current.count) width=\(accepted.width) height=\(accepted.height) intersections=\(overlaps) railFits=\(railFits)")
            if railFits {
                let strip = CGRect(x: accepted.minX, y: anchor.y, width: accepted.width, height: anchor.height)
                let slots = StageManagerPanelPlacement.verticalSlots(for: strip, in: safe, avoiding: frames,
                                                                     minimumHeight: minimum)
                #expect(slots.contains { $0.insetBy(dx: -1, dy: -1).contains(accepted) })
                #expect(overlaps == 0)
            } else {
                #expect(panel.level == .floating && !controller.placementNeedsRecovery)
                #expect(accepted.height == minimum && safe.insetBy(dx: -1, dy: -1).contains(accepted))
                if sample == 0 { #expect(overlaps > 0) }
            }
            #expect(abs((edge == .left ? accepted.minX : accepted.maxX) - x) <= 1)
            #expect(Double(accepted.height) >= minimum)
            if phase == "column" {
                #expect(Double(accepted.width) == rail)
            } else if Double(accepted.width) == rail {
                try #require(railFits && !boardFits && controller.placementNeedsRecovery)
                expanded = false
            } else {
                #expect(Double(accepted.width) >= minBoard)
            }
        }
        if !expanded || !railFits {
            // Only remove obstacles from this unordered test panel. Never
            // count recovery under synthetic clearance as a live expansion.
            #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
            controller.nativeStageThumbnailFrames = []
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
            #expect(!panel.isVisible && controller.hasPlacement && !controller.placementNeedsRecovery)
            #expect(Double(panel.frame.width) > rail && controller.domainSelection.activeModuleID == BuiltinCatalog.memo)
        }
        return expanded
    }
}
