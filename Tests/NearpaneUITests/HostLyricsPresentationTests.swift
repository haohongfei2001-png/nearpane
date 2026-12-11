#if DEBUG && canImport(NearpaneLyricsModule)
import Foundation
import Testing
import LyricCore
import LyricPlayback
import NearpaneCore

@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct HostLyricsPresentationTests {
    private func playingSnapshot() -> PlaybackSnapshot {
        let recording = LyricDomain.RecordingIdentity(fingerprint: "presentation-fixture", platformIDs: [], isrc: nil,
            title: "自动呈现测试", artists: [], album: nil, durationMS: 100_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        return PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: nil, state: .playing)
    }

    @Test func expiredViewportFixtureGetsOneFreshSampleWithoutRelaxingRealPositionExpiry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        let lyrics = try #require(modules.lyrics)
        try lyrics.start()
        defer { lyrics.stop() }
        try #require(modules.installLyricsVerificationState("playing"))
        let model = lyrics.module.model
        let selection = try #require(model.snapshot.selection)
        let document = try #require(model.document)
        let now = PlaybackClock.now()
        try #require(now.nanoseconds > 16_000_000_000)
        let expired = LyricDomain.PlaybackAnchor(selection: selection, positionMS: 42_000,
            observedAt: .init(nanoseconds: now.nanoseconds - 16_000_000_000, clockDomainID: now.clockDomainID),
            playbackRate: 1, state: .playing, quality: .coarseSourceAnchor, expectedErrorMS: nil)
        let old = PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: expired,
                                   state: .playing, capabilities: model.snapshot.capabilities)
        try #require(modules.installLyricsVerificationSnapshot(old, document: document))
        #expect(modules.lyricsVerificationPositionMS == nil)
        try #require(modules.refreshLyricsVerificationPosition())
        #expect(modules.lyricsVerificationPositionMS != nil)
        #expect(model.snapshot.selection == selection && model.document?.id == document.id)
        #expect(!modules.lyricsVerificationOwnsSession)
        try #require(modules.installLyricsVerificationState("paused"))
        #expect(!modules.refreshLyricsVerificationPosition())
        #expect(modules.lyricsVerificationPlaybackState == "paused")
    }

    @Test func presentationEventTracksRealMediaArrivalWithoutMountOrPauseReplay() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-lyric-presentation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        defer { lyrics.stop() }
        var beginnings = 0
        lyrics.presentationBegan = { beginnings += 1 }
        try lyrics.start()
        #expect(beginnings == 0 && lyrics.height == 0 && !lyrics.hasRenderableTrack)

        let playing = playingSnapshot()
        #expect(lyrics.installVerificationSnapshot(playing))
        #expect(beginnings == 1 && lyrics.height > 0 && lyrics.hasRenderableTrack)
        #expect(!lyrics.module.model.isVisible)

        let surface = UUID()
        lyrics.setMounted(true, surface: surface)
        lyrics.setHostHidden(false)
        lyrics.setMounted(false, surface: surface)
        lyrics.setHostHidden(true)
        await Task.yield()
        #expect(beginnings == 1 && lyrics.height > 0)
        let paused = PlaybackSnapshot(player: playing.player, selection: playing.selection,
            anchor: playing.anchor, state: .paused)
        #expect(lyrics.installVerificationSnapshot(paused))
        lyrics.setMounted(true, surface: surface)
        lyrics.setHostHidden(false)
        await Task.yield()
        #expect(beginnings == 1 && lyrics.height > 0)

        #expect(lyrics.installVerificationSnapshot(.empty))
        #expect(beginnings == 1 && lyrics.height == 0 && !lyrics.hasRenderableTrack)
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(beginnings == 2 && lyrics.height > 0)
        lyrics.stop()
        #expect(lyrics.installVerificationSnapshot(playing))
        lyrics.setMounted(false, surface: surface)
        await Task.yield()
        #expect(beginnings == 2 && lyrics.height == 0 && !lyrics.hasRenderableTrack)
    }

    @Test func hostWiresTheFirstArrivalBeforeViewsAndRespectsLaterManualSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-lyric-startup-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let modules = EmbeddedModules(support: directory.appendingPathComponent("Nearpane"), testSession: directory)
        let lyrics = try #require(modules.lyrics)
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.memo, BuiltinCatalog.lyrics].contains($0.id),
                  pinned: $0.id == BuiltinCatalog.memo)
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        defer { host.stop() }
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(modules.domainSelection.activeModuleID == nil && lyrics.height == 0)
        await host.start()
        #expect(modules.domainSelection.activeModuleID == BuiltinCatalog.lyrics)
        #expect(modules.domainSelection.overflowExpanded && !modules.domainSelection.manuallySelected)
        #expect(!lyrics.module.model.isVisible)

        // Closing the automatically shown card is durable across later mounts.
        modules.domainSelection.closeDomain()
        modules.domainSelection.collapseOverflow()
        let surface = UUID()
        lyrics.setMounted(true, surface: surface)
        lyrics.setHostHidden(false)
        await Task.yield()
        #expect(modules.domainSelection.activeModuleID == nil)

        modules.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        #expect(lyrics.installVerificationSnapshot(.empty))
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(modules.domainSelection.activeModuleID == BuiltinCatalog.memo)
        #expect(modules.domainSelection.manuallySelected && !modules.domainSelection.overflowExpanded)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.lyrics, false)) == .accepted)
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(lyrics.height == 0 && modules.domainSelection.activeModuleID == BuiltinCatalog.memo)
        host.stop()
        await modules.finishStopping()
    }
}
#endif
