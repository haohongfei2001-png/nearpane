#if DEBUG
import Foundation
import Testing
@testable import LyricCore
@testable import LyricPlayback

/// Exercises the production reconciler with a deliberately delayed artwork
/// cache. Synthetic observations never launch or control a real player.
struct PlaybackPublicationTests {
    @Test func delayedPlayingSnapshotCannotUndoAConfirmedPause() async throws {
        try await verifyLatestWins(oldState: .playing, newState: .paused,
                                   oldPosition: 42_000, newPosition: 43_000)
    }

    @Test func delayedPauseCannotReplaceAConfirmedResume() async throws {
        try await verifyLatestWins(oldState: .paused, newState: .playing,
                                   oldPosition: 42_000, newPosition: 42_000)
    }

    @Test func delayedSameStateSnapshotCannotRewindASeekWithinTheSameSong() async throws {
        try await verifyLatestWins(oldState: .paused, newState: .paused,
                                   oldPosition: 42_000, newPosition: 120_000)
    }

    @Test func oneBoardFollowsTheNewPlayingSourceAndKeepsItsPause() async throws {
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) })
        await controller.receiveVerificationObservation(observation(state: .paused, position: 42_000))
        let music = try await currentSnapshot(controller)
        #expect(music.player == .appleMusic && music.state == .paused)
        await controller.receiveVerificationObservation(observation(player: .qqMusic, state: .playing, position: 12_000))
        let qq = try await currentSnapshot(controller)
        #expect(qq.player == .qqMusic && qq.state == .playing)
        #expect(qq.selection?.sessionID != music.selection?.sessionID)
        await controller.receiveVerificationObservation(observation(player: .qqMusic, state: .paused, position: 13_000))
        let pausedQQ = try await currentSnapshot(controller)
        #expect(pausedQQ.player == .qqMusic && pausedQQ.state == .paused)
        #expect(pausedQQ.selection == qq.selection)
        await controller.receiveVerificationObservation(observation(state: .playing, position: 43_000))
        let returned = try await currentSnapshot(controller)
        #expect(returned.player == .appleMusic && returned.state == .playing)
        #expect(returned.selection?.playerBundleID == PlayerID.appleMusic.bundleID)
        #expect(returned.selection?.sessionID != qq.selection?.sessionID)
        await controller.stop()
    }

    @Test func supersededNativeSourceLookupCannotRestoreThePreviousSong() async throws {
        let identity = SuspendedNativeIdentity()
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationProcessStart: { pid in await identity.start(for: pid) })
        var initial = observation(player: .qqMusic, state: .paused, position: 42_000)
        initial.title = "Previous song"; initial.platformID = "old-item"
        await controller.receiveVerificationObservation(initial)
        let delayed = Task { await controller.receiveVerificationPayload(payload(title: "Previous song", id: "old-item")) }
        await identity.waitForFirstRead()
        await controller.receiveVerificationPayload(payload(title: "Current song", id: "new-item"))
        let latest = try await currentSnapshot(controller)
        #expect(latest.player == .qqMusic)
        #expect(latest.selection?.recording.title == "Current song")
        await identity.releaseFirstRead()
        await delayed.value
        let after = try await currentSnapshot(controller)
        #expect(after == latest)
        await controller.stop()
    }

    @Test func aNativeSourceLookupFromBeforeSleepCannotRepopulateTheSourceCache() async throws {
        let identity = SuspendedNativeIdentity()
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationProcessStart: { pid in await identity.start(for: pid) })
        await controller.receiveVerificationObservation(observation(player: .qqMusic, state: .paused, position: 42_000))
        let delayed = Task { await controller.receiveVerificationPayload(payload(title: "Before sleep", id: "old-item")) }
        await identity.waitForFirstRead()
        await controller.signal(.sleep)
        let sleeping = try await currentSnapshot(controller)
        #expect(sleeping.anchor?.quality == .stale)
        await identity.releaseFirstRead()
        await delayed.value
        #expect(try await currentSnapshot(controller) == sleeping)
        // The old caller already suppressed publication; the defect was its
        // side effect on the global source cache before that outer guard.
        let data = try await controller.diagnosticReport()
        let report = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(report["currentMediaRemotePayload"] == nil)
        await controller.stop()
    }

    @Test func newlyStartedPlayingAppTakesOverWithoutPollingStealingItBack() async throws {
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) })
        let original = observation(state: .playing, position: 42_000)
        let started = observation(player: .spotify, state: .playing, position: 12_000)
        await controller.receiveVerificationObservation(original)
        #expect(try await currentSnapshot(controller).player == .appleMusic)
        await controller.receiveVerificationObservation(started)
        let current = try await currentSnapshot(controller)
        #expect(current.player == .spotify)
        for _ in 0..<3 {
            await controller.receiveVerificationObservation(original)
            await controller.receiveVerificationObservation(started)
            #expect(try await currentSnapshot(controller).selection == current.selection)
        }
        await controller.stop()
    }

    @Test(arguments: [false, true])
    func aCensusDoesNotInventPlaybackOrderFromObservationOrder(afterExistingPlayer: Bool) async throws {
        var selected: [PlayerID?] = []
        for reversed in [false, true] {
            let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) })
            if afterExistingPlayer {
                await controller.receiveVerificationObservation(observation(player: .netease, state: .playing, position: 42_000))
            }
            let initial = [observation(state: .playing, position: 42_000),
                           observation(player: .spotify, state: .playing, position: 12_000)]
            await controller.receiveVerificationObservations(reversed ? Array(initial.reversed()) : initial)
            selected.append(try await currentSnapshot(controller).player)
            await controller.stop()
        }
        #expect(selected[0] != nil && selected[0] == selected[1])
    }

    @Test func aNewPlayerWithoutASongDoesNotDisplaceTheCurrentBoard() async throws {
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) })
        await controller.receiveVerificationObservation(observation(state: .playing, position: 42_000))
        let original = try await currentSnapshot(controller)
        var incomplete = observation(player: .spotify, state: .playing, position: 0)
        incomplete.title = nil; incomplete.platformID = nil
        await controller.receiveVerificationObservation(incomplete)
        #expect(try await currentSnapshot(controller).selection == original.selection)
        await controller.receiveVerificationObservation(observation(player: .spotify, state: .playing, position: 1_000))
        #expect(try await currentSnapshot(controller).player == .spotify)
        await controller.stop()
    }

    @Test(arguments: ["artist", "album", "duration"])
    func incompleteConflictingTrackDoesNotBorrowThePreviousSong(_ changedField: String) async throws {
        let controller = PlaybackController(verificationArtworkCache: { key in
            key.contains("next-recording") ? Data([2]) : Data([1])
        })
        let original = observation(state: .playing, position: 42_000)
        await controller.receiveVerificationObservation(original)
        let first = try await currentSnapshot(controller)
        let previous = try #require(first.selection)
        #expect(first.artwork == Data([1]))

        // A genuinely sparse read remains the same recording. Its ability
        // to follow playback does not depend on every optional tag recurring.
        var gap = original
        gap.title = nil; gap.platformID = nil
        gap.artist = nil; gap.album = nil; gap.durationMS = nil
        gap.positionMS = 43_000
        await controller.receiveVerificationObservation(gap)
        let continuing = try await currentSnapshot(controller)
        #expect(continuing.selection == previous)
        #expect(continuing.artwork == Data([1]))

        // A new track's first update can report an artist, album or duration
        // before its identifying title and ID. Showing old lyrics against that
        // changed playhead incorrectly invents a hybrid recording.
        var partial = gap
        partial.positionMS = 0
        switch changedField {
        case "artist": partial.artist = "Other performer"
        case "album": partial.album = "Different album"
        default: partial.durationMS = 250_000
        }
        await controller.receiveVerificationObservation(partial)
        let unresolved = try await currentSnapshot(controller)
        #expect(unresolved.selection == nil)
        #expect(unresolved.anchor == nil)
        #expect(unresolved.artwork == nil)
        #expect(unresolved.capabilities == .init())

        // Another metadata gap cannot revive the previous song.
        await controller.receiveVerificationObservation(gap)
        let stillUnresolved = try await currentSnapshot(controller)
        #expect(stillUnresolved.selection == nil)
        #expect(stillUnresolved.artwork == nil)

        var next = original
        next.title = "Following track"; next.platformID = "next-recording"
        next.artist = partial.artist ?? original.artist
        next.album = partial.album ?? original.album
        next.durationMS = partial.durationMS ?? original.durationMS
        next.positionMS = 1_000
        await controller.receiveVerificationObservation(next)
        let current = try await currentSnapshot(controller)
        #expect(current.selection?.recording.title == "Following track")
        #expect(current.selection?.generation != previous.generation)
        #expect(current.artwork == Data([2]))
        #expect(current.anchor?.positionMS == 1_000)
        #expect(current.capabilities.canPause)
        await controller.stop()
    }

    @Test(arguments: [PlayerID.qqMusic, .netease])
    func inconsistentPausedClockWaitsForARealAnchorOnUnknownClientBuilds(_ player: PlayerID) throws {
        let process = PlayerProcess(player: player, pid: 42, startMicros: 100,
            version: "future-fixture", build: "unqualified-fixture")
        let wall = Date(timeIntervalSince1970: 1_000_000)
        var fields: [String: JSONValue] = [
            "bundleIdentifier": .string(player.bundleID), "processIdentifier": .int(42),
            "title": .string("Fixture track"), "contentItemIdentifier": .string("fixture-id"),
            "playing": .bool(false), "playbackRate": .double(1),
            "elapsedTimeMicros": .int(12_000_000), "durationMicros": .int(180_000_000),
            "timestampEpochMicros": .int(999_990_000_000)
        ]
        let pendingPause = try #require(MediaRemotePayload(fields: fields).observation(
            process: process, mediaStart: 100, isCurrent: true, wallNow: wall))
        #expect(pendingPause.state == .paused)
        #expect(pendingPause.positionMS == nil)
        #expect(pendingPause.quality == .unavailable && pendingPause.clockNeedsReanchor)
        #expect(!pendingPause.capabilities.canSeek)

        fields["playbackRate"] = .double(0)
        fields["elapsedTimeMicros"] = .int(22_000_000)
        let paused = try #require(MediaRemotePayload(fields: fields).observation(
            process: process, mediaStart: 100, isCurrent: true, wallNow: wall))
        #expect(paused.positionMS == 22_000)
        #expect(paused.state == .paused && !paused.clockNeedsReanchor)

        // A resumed source uses the newly supplied elapsed value and real
        // timestamp; projection must not carry the rejected pause anchor.
        fields["playing"] = .bool(true)
        fields["playbackRate"] = .double(1)
        fields["timestampEpochMicros"] = .int(999_998_000_000)
        let resumed = try #require(MediaRemotePayload(fields: fields).observation(
            process: process, mediaStart: 100, isCurrent: true, wallNow: wall))
        #expect(resumed.state == .playing)
        #expect(resumed.positionMS == 24_000)
        #expect(!resumed.clockNeedsReanchor)
    }

    private func verifyLatestWins(oldState: LyricDomain.PlaybackState,
                                 newState: LyricDomain.PlaybackState,
                                 oldPosition: Int64, newPosition: Int64) async throws {
        let cache = SuspendedArtworkCache()
        let controller = PlaybackController(verificationArtworkCache: { key in await cache.cached(key) })
        let old = observation(state: oldState, position: oldPosition)
        let latest = observation(state: newState, position: newPosition)
        let pending = Task { await controller.receiveVerificationObservation(old) }
        await cache.waitForFirstRead()
        await controller.receiveVerificationObservation(latest)
        let before = try await currentSnapshot(controller)
        #expect(before.state == newState)
        #expect(before.anchor?.positionMS == newPosition)
        await cache.releaseFirstRead()
        await pending.value
        let after = try await currentSnapshot(controller)
        // The original guard checked only song/session/generation; those are
        // intentionally identical for these three real interaction sequences.
        #expect(after == before)
        #expect(after.selection?.recording.title == "Publication regression")
        await controller.stop()
    }

    private func currentSnapshot(_ controller: PlaybackController) async throws -> PlaybackSnapshot {
        let stream = await controller.updates()
        var iterator = stream.makeAsyncIterator()
        let value = await iterator.next()
        return try #require(value)
    }

    private func observation(player: PlayerID = .appleMusic, state: LyricDomain.PlaybackState,
                             position: Int64) -> PlayerObservation {
        let process = PlayerProcess(player: player, pid: 42, startMicros: 100, version: "fixture")
        return PlayerObservation(process: process, mediaPID: 42, mediaProcessStart: 100,
            title: "Publication regression", artist: "Fixture", album: "Fixture", platformID: "same-recording",
            durationMS: 180_000, positionMS: position, state: state, rate: state == .playing ? 1 : 0,
            stamp: PlaybackClock.now(), capabilities: .init(canPlay: true, canPause: true),
            artwork: nil, artworkURL: nil, sourceIsCurrent: true)
    }

    private func payload(title: String, id: String) -> MediaRemotePayload {
        MediaRemotePayload(fields: [
            "bundleIdentifier": .string(PlayerID.qqMusic.bundleID), "processIdentifier": .int(42),
            "title": .string(title), "artist": .string("Fixture"), "album": .string("Fixture"),
            "contentItemIdentifier": .string(id), "durationMicros": .int(180_000_000),
            "elapsedTimeMicros": .int(42_000_000), "playing": .bool(true), "playbackRate": .double(1),
            "timestampEpochMicros": .int(Int64(Date().timeIntervalSince1970 * 1_000_000))
        ])
    }
}

private actor SuspendedArtworkCache {
    private var requests = 0
    private var firstRead: CheckedContinuation<Data?, Never>?
    private var waitingForRead: [CheckedContinuation<Void, Never>] = []

    func cached(_ key: String) async -> Data? {
        requests += 1
        guard requests == 1 else { return Data([1]) }
        return await withCheckedContinuation { continuation in
            firstRead = continuation
            for waiter in waitingForRead { waiter.resume() }
            waitingForRead.removeAll()
        }
    }

    func waitForFirstRead() async {
        if requests > 0 { return }
        await withCheckedContinuation { waitingForRead.append($0) }
    }

    func releaseFirstRead() {
        firstRead?.resume(returning: Data([1]))
        firstRead = nil
    }
}

private actor SuspendedNativeIdentity {
    private var requests = 0
    private var firstRead: CheckedContinuation<UInt64, Never>?
    private var waitingForRead: [CheckedContinuation<Void, Never>] = []

    func start(for pid: Int32) async -> UInt64 {
        requests += 1
        guard requests == 1 else { return 100 }
        return await withCheckedContinuation { continuation in
            firstRead = continuation
            for waiter in waitingForRead { waiter.resume() }
            waitingForRead.removeAll()
        }
    }

    func waitForFirstRead() async {
        if requests > 0 { return }
        await withCheckedContinuation { waitingForRead.append($0) }
    }

    func releaseFirstRead() {
        firstRead?.resume(returning: 100)
        firstRead = nil
    }
}
#endif
