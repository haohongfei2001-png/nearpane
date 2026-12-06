import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct IndependentStageWallpaperTests {
    @Test func wallpaperReceiptsRequireTheExactExternalEventAndProductPause() throws {
        let sent: [String: Any] = ["issued": true, "marker": Int64.max - 3, "senderPID": Int32(41), "began": 10.0, "ended": 10.1]
        let input = try #require(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: sent)) as? [String: Any])
        let seen: [String: Any] = ["marker": Int64.max - 3, "senderPID": Int64(41), "uptime": 10.05,
                                   "result": "verifiedBlankDesktop", "heldAfterEvent": true]
        #expect(IndependentStageAcceptance.matchesWallpaperInput(input, seen))
        #expect(!IndependentStageAcceptance.matchesWallpaperInput(input, nil))
        #expect(!IndependentStageAcceptance.matchesWallpaperInput(["issued": false], seen))
        let wrong: [(String, Any)] = [("marker", Int64.max - 2), ("senderPID", Int64(42)),
            ("uptime", 9.9), ("uptime", 14.2), ("result", "unverifiedDesktop"), ("heldAfterEvent", false)]
        for (key, value) in wrong {
            var other = seen
            other[key] = value
            #expect(!IndependentStageAcceptance.matchesWallpaperInput(input, other))
        }
    }

    @Test func wallpaperWaitsForANewOrdinaryReadWithoutHandingBackHiddenGroups() {
        let host = HostSession(store: MemoryConfigurationStore()), lane = NativeSidebarNavigation()
        let window = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: window, navigation: lane, present: { _ in })
        defer { panels.stop(); window.close() }
        panels.setWallpaperHeld(true)
        #expect(!lane.dispatchAvailable && panels.stageDisposition == .wallpaper)
        panels.setMissionControl(.unknown)
        #expect(panels.stageDisposition == .wallpaper)
        panels.setWallpaperHeld(false)
        #expect(!lane.dispatchAvailable && panels.stageDisposition == .wallpaper)
        panels.setMissionControl(.ordinary)
        #expect(lane.dispatchAvailable && panels.stageDisposition == .ordinary)
        panels.setMissionControl(.unknown)
        #expect(lane.dispatchAvailable && panels.stageDisposition == .awaitingObservation)
        #expect(!panels.windowDispatchEligible)
    }

    @Test func realSystemTakeoverOverridesWallpaperEvenWhenDispatchWasAlreadyDisabled() {
        let host = HostSession(store: MemoryConfigurationStore()), lane = NativeSidebarNavigation()
        let window = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: window, navigation: lane, present: { _ in })
        defer { panels.stop(); window.close() }
        panels.setWallpaperHeld(true)
        panels.setMissionControl(.exposed)
        #expect(!lane.dispatchAvailable && panels.stageDisposition == .system)
        panels.setMissionControl(.ordinary)
        #expect(lane.dispatchAvailable && panels.stageDisposition == .ordinary)
        panels.setWallpaperHeld(true)
        panels.setSuspended(true)
        #expect(panels.stageDisposition == .system)
        panels.setSuspended(false)
        #expect(panels.stageDisposition == .ordinary)
        panels.setWallpaperHeld(true)
        panels.nativeDesktopChanged()
        #expect(!lane.dispatchAvailable && panels.stageDisposition == .system)
        panels.setMissionControl(.ordinary)
        #expect(lane.dispatchAvailable && panels.stageDisposition == .ordinary)
        panels.setWallpaperHeld(true)
        panels.setSystemManagesWindows(true)
        #expect(panels.stageDisposition == .system)
    }

    @Test func animatedInventoryInvalidationKeepsTheExplicitWallpaperPause() {
        let host = StageWindowEngineHost(profile: nil, store: StageGroupStore(profile: nil))
        host.setWallpaperHeld(true)
        host.freeze()
        #expect(host.wallpaperPaused)
        host.setWallpaperHeld(false)
        #expect(host.wallpaperPaused) // Ending the monitor alone is not physical readback.
        host.systemTakesOver()
        #expect(!host.wallpaperPaused)
    }

    @Test func missingDockSampleKeepsTheActiveWorkAreaUntilAPositiveSystemBoundary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"),
                                      testSession: root, candidate: true)
        let host = HostSession(store: MemoryConfigurationStore()), lane = NativeSidebarNavigation()
        let manager = try #require(modules.workRect)
        manager.connect(to: host)
        let window = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: window, domains: modules,
                                   navigation: lane, present: { _ in })
        defer { panels.stop(); window.close() }
        let screen = ScreenGeometry(id: "active-work-area", frame: .init(width: 1600, height: 1000),
                                    visibleFrame: .init(width: 1600, height: 970))
        func layout() -> SurfaceRect? {
            manager.stageLayoutArea(on: screen.id, currentWorkArea: .init(y: 30, width: 1600, height: 970),
                                    screens: [screen])
        }
        let area = try #require(layout())
        panels.setMissionControl(.unknown)
        #expect(!panels.windowDispatchEligible && lane.dispatchAvailable)
        #expect(layout() == area)

        // Both states lack new-write eligibility. The positive takeover must
        // still install the hold; it cannot depend on that Boolean changing.
        panels.setMissionControl(.exposed)
        #expect(!lane.dispatchAvailable && layout() == nil)
        panels.setMissionControl(.unknown)
        #expect(!lane.dispatchAvailable && layout() == nil)
        panels.setMissionControl(.ordinary)
        #expect(lane.dispatchAvailable && layout() == area)

        panels.nativeDesktopChanged()
        panels.setMissionControl(.unknown)
        #expect(!lane.dispatchAvailable && layout() == nil)
        panels.setMissionControl(.ordinary)
        #expect(layout() == area)
        panels.setSuspended(true)
        #expect(!lane.dispatchAvailable && layout() == nil)

        panels.setSuspended(false)
        panels.setMissionControl(.ordinary)
        panels.withdrawForTermination()
        panels.setMissionControl(.unknown)
        #expect(!lane.dispatchAvailable && layout() == area)
        panels.setMissionControl(.exposed)
        #expect(!lane.dispatchAvailable && layout() == nil)
        panels.setMissionControl(.ordinary)
        #expect(!lane.dispatchAvailable && layout() == area)
    }
}
