#if DEBUG && canImport(NearpaneLyricsModule)
import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct FullscreenUnavailableTests {
    @Test func firstRunWithoutAccessibilityKeepsTheOrdinaryMusicBoard() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-no-fullscreen-access-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let domains = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: false),
                                 .init(id: BuiltinCatalog.lyrics, enabled: true)]
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: FullscreenUnavailableProvider(),
            includeSampleModules: false, coreFactories: domains.factories, publicRelease: true)
        let primary = EdgeWindowController(host: host, modules: domains)
        let panels = DisplayPanels(host: host, primary: primary, domains: domains, present: { _ in })
        defer { panels.stop(); primary.close(); host.stop() }
        await host.start()
        try #require(domains.installLyricsVerificationState("playing"))
        let session = try #require(domains.lyricsVerificationSessionID)
        let model = domains.lyricsVerificationModelIdentity
        await host.refreshDesktop()
        #expect(host.providerFailed && host.bus.desktop == nil)
        let frame = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "no-access-primary", frame: frame, visibleFrame: frame)
        #expect((host.configuration.displays[screen.id]?.fullscreenTools ?? .init()).enabled)

        // An unavailable Dock read also keeps ordinary tools usable. Only a
        // positively exposed system overview may temporarily withdraw them.
        for ownership in [MissionControlVisibility.unknown, .ordinary] {
            panels.setMissionControl(ownership)
            panels.update(screens: [screen])
            #expect(host.panelContents[screen.id] == .toolsOnly)
            #expect(primary.hasPlacement)
            #expect(domains.lyricsVerificationHeight > 0)
            #expect(domains.lyricsVerificationSessionID == session)
            #expect(domains.lyricsVerificationModelIdentity == model)
            #expect(domains.lyricsVerificationPlaybackState == "playing")
            #expect(!domains.lyricsVerificationOwnsSession)
        }
        panels.stop(); primary.close(); host.stop()
        await host.waitForDesktopStop()
        await domains.finishStopping()
    }
}

@MainActor private final class FullscreenUnavailableProvider: LiveDesktopObservationProvider {
    let capabilities = DesktopCapabilities(observation: .readOnly)
    private enum Failure: Error { case noAccessibility }
    func snapshot(experimentalSpaces: Bool) async throws -> DesktopSnapshot { throw Failure.noAccessibility }
}
#endif
