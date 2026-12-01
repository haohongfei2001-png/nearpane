import Foundation
import Testing
@testable import NearpaneCore

@MainActor struct FullscreenHostObservationTests {
    @Test func publicToolsObserveFullscreenWithoutRegisteringSpacesOrReadingItsPrivateInventory() async throws {
        var configuration = HostConfiguration()
        configuration.experimentalSpaceObservation = true // Historical developer profile must not grant it.
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: true),
                                 .init(id: BuiltinCatalog.lyrics, enabled: false)]
        let provider = FullscreenHostProvider()
        let tray = FullscreenHostModule()
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: provider,
            includeSampleModules: false, coreFactories: [BuiltinCatalog.screenshots: { tray }], publicRelease: true)
        await host.start()
        await host.refreshDesktop()
        #expect(!provider.requests.isEmpty)
        #expect(provider.requests.allSatisfy { !$0 })
        #expect(host.bus.desktop != nil)
        #expect(!host.registry.manifests.contains { $0.id == BuiltinCatalog.desktop })
        #expect(tray.starts == 1)
        host.stop()
        await host.waitForDesktopStop()
        let reads = provider.requests.count
        await host.refreshDesktop()
        #expect(provider.requests.count == reads)
        #expect(tray.stops == 1)
    }

    @Test func stoppingTheLastToolStopsObservationAndReenablingItResumes() async throws {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: true)]
        let provider = FullscreenHostProvider()
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: provider,
            includeSampleModules: false, publicRelease: true)
        await host.start()
        await host.refreshDesktop()
        #expect(!provider.requests.isEmpty)
        #expect(host.handle(.setEnabled(BuiltinCatalog.screenshots, false)) == .accepted)
        let stopped = provider.requests.count
        await host.refreshDesktop()
        #expect(provider.requests.count == stopped)
        #expect(host.bus.desktop == nil)
        #expect(host.handle(.setEnabled(BuiltinCatalog.screenshots, true)) == .accepted)
        await host.refreshDesktop()
        #expect(provider.requests.count > stopped)
        host.stop()
        await host.waitForDesktopStop()
    }

    @Test func sessionPauseAndHiddenSurfaceDoNotReadOrLeakAnOldPresentation() async throws {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: true)]
        let provider = FullscreenHostProvider()
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: provider,
            includeSampleModules: false, publicRelease: true)
        await host.start()
        await host.refreshDesktop()
        host.setDesktopPause(.inactiveSession, paused: true)
        let paused = provider.requests.count
        await host.refreshDesktop()
        #expect(provider.requests.count == paused && host.bus.desktop == nil)
        host.setDesktopPause(.inactiveSession, paused: false)
        host.setSurfaceHidden(true)
        let hidden = provider.requests.count
        await host.refreshDesktop()
        #expect(provider.requests.count == hidden && host.bus.desktop == nil)
        host.stop()
        await host.waitForDesktopStop()
    }
}

@MainActor private final class FullscreenHostProvider: LiveDesktopObservationProvider {
    let capabilities = DesktopCapabilities(observation: .readOnly)
    var requests: [Bool] = []
    let session = UUID()
    func snapshot(experimentalSpaces: Bool) async throws -> DesktopSnapshot {
        requests.append(experimentalSpaces)
        return DesktopFixture.singleDisplay.makeSnapshot(revision: UInt64(requests.count), sessionID: session)
    }
}

@MainActor private final class FullscreenHostModule: HostModule {
    var starts = 0
    var stops = 0
    func start() throws { starts += 1 }
    func stop() { stops += 1 }
    func suspend() {}
    func resume() throws {}
    func perform(_ action: ModuleAction) throws {}
    func snapshot() throws -> ModuleProjection { .init(message: "fullscreen observation lifecycle test") }
}
