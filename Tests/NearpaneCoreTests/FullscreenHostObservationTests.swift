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

    @Test func activeSpaceChangeFollowsAnEarlyReadBeforeReturningToTheNormalPoll() async throws {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: true)]
        let provider = FullscreenHostProvider()
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: provider,
            includeSampleModules: false, publicRelease: true)
        defer { host.stop() }
        await host.start()
        try await provider.awaitRequests(1)
        let initial = provider.requests.count
        host.invalidateDesktop(settling: true)
        // The native animation's first read may be premature; a follow-up must
        // arrive without waiting for the idle five-second poll.
        try await provider.awaitRequests(initial + 2)
        try await Task.sleep(for: .seconds(1))
        let settled = provider.requests.count
        try await Task.sleep(for: .milliseconds(500))
        #expect(provider.requests.count == settled)
        host.stop()
        await host.waitForDesktopStop()
    }

    @Test func activeSpaceSettlingSerializesCanceledReadsAndStopsWithTheLastTool() async throws {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: true)]
        let provider = DeferredFullscreenHostProvider()
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: provider,
            includeSampleModules: false, publicRelease: true)
        defer { host.stop(); provider.finishPending() }
        await host.start()
        try await provider.awaitRequests(1)
        host.invalidateDesktop(settling: true)
        // AppKit also reports menu-bar/Dock geometry during the same transition.
        host.invalidateDesktop()
        await Task.yield()
        #expect(provider.waiters.count == 1)
        provider.complete(index: 0, revision: 1)
        try await provider.awaitRequests(2)
        #expect(host.bus.desktop == nil) // The pre-change result was canceled.
        provider.complete(index: 1, revision: 2, fixture: .transient)
        try await provider.awaitRequests(3)
        #expect(host.bus.desktop?.revision == 2)
        #expect(provider.maximumConcurrentReads == 1)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.screenshots, false)) == .accepted)
        provider.complete(index: 2, revision: 3)
        try await Task.sleep(for: .milliseconds(600))
        #expect(host.bus.desktop == nil)
        #expect(provider.waiters.count == 3)
        host.stop()
        await host.waitForDesktopStop()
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
        #expect(await host.handle(.setEnabled(BuiltinCatalog.screenshots, false)) == .accepted)
        let stopped = provider.requests.count
        await host.refreshDesktop()
        #expect(provider.requests.count == stopped)
        #expect(host.bus.desktop == nil)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.screenshots, true)) == .accepted)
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
        await host.setSurfaceHidden(true)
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
    func awaitRequests(_ count: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while requests.count < count && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(requests.count >= count)
    }
    func snapshot(experimentalSpaces: Bool) async throws -> DesktopSnapshot {
        requests.append(experimentalSpaces)
        return DesktopFixture.singleDisplay.makeSnapshot(revision: UInt64(requests.count), sessionID: session)
    }
}

@MainActor private final class DeferredFullscreenHostProvider: LiveDesktopObservationProvider {
    let capabilities = DesktopCapabilities(observation: .readOnly)
    let session = UUID()
    var waiters: [CheckedContinuation<DesktopSnapshot, any Error>?] = []
    var concurrentReads = 0
    var maximumConcurrentReads = 0
    func snapshot(experimentalSpaces: Bool) async throws -> DesktopSnapshot {
        concurrentReads += 1
        maximumConcurrentReads = max(maximumConcurrentReads, concurrentReads)
        defer { concurrentReads -= 1 }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }
    func complete(index: Int, revision: UInt64, fixture: DesktopFixture = .singleDisplay) {
        waiters[index]?.resume(returning: fixture.makeSnapshot(revision: revision, sessionID: session))
        waiters[index] = nil
    }
    func finishPending() {
        for index in waiters.indices { complete(index: index, revision: UInt64(index + 1)) }
    }
    func awaitRequests(_ count: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while waiters.count < count && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(waiters.count >= count)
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
