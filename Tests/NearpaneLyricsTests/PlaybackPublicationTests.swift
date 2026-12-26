#if DEBUG
import Foundation
import CoreGraphics
import ImageIO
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

    @Test(arguments: [false, true])
    func delayedGlobalHealthPollCannotReplaceNewStreamSourceOrClearItsControls(failed: Bool) async throws {
        let oldPayload = payload(title: "Old health result", id: "old-item")
        let health = SuspendedHealthRead(value: oldPayload, fails: failed)
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationProcessStart: { _ in 100 })
        await controller.receiveVerificationObservation(observation(player: .qqMusic, state: .playing, position: 12_000))
        await controller.receiveVerificationPayload(oldPayload)
        let pending = Task { await controller.receiveVerificationSourceHealthPoll { try await health.read() } }
        await health.waitUntilSuspended()
        await controller.receiveVerificationPayload(payload(title: "New event song", id: "new-item"))
        let fresh = try await currentSnapshot(controller)
        #expect(fresh.selection?.recording.title == "New event song")
        #expect(fresh.capabilities.canPause)

        await health.resume()
        await pending.value
        let final = try await currentSnapshot(controller)
        #expect(final == fresh)
        let data = try await controller.diagnosticReport()
        let report = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let source = try #require(report["currentMediaRemotePayload"] as? [String: Any])
        #expect(source["title"] as? String == "New event song")
        await controller.stop()
    }

    @Test(arguments: [false, true])
    func delayedPlayerHealthPollCannotRevertTheNewestObservationOrMarkItStale(failed: Bool) async throws {
        var old = observation(player: .qqMusic, state: .playing, position: 42_000)
        old.title = "Older poll track"; old.platformID = "old-poll-item"
        let health = SuspendedHealthRead(value: old, fails: failed)
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationTransport: .init(read: { _ in try await health.read() },
                send: { _, _ in Issue.record("A health poll must not dispatch a command") },
                pauseIfSameRecording: { _, _ in Issue.record("A health poll must not pause playback") },
                wait: { _ in }))
        await controller.receiveVerificationObservation(old)
        let process = old.process
        let pending = Task { await controller.receiveVerificationPlayerHealthPoll(process) }
        await health.waitUntilSuspended()
        var latest = observation(player: .qqMusic, state: .paused, position: 2_000)
        latest.title = "Newer observation track"; latest.platformID = "new-observed-item"
        await controller.receiveVerificationObservation(latest)
        let fresh = try await currentSnapshot(controller)
        #expect(fresh.selection?.recording.title == "Newer observation track")
        #expect(fresh.anchor?.positionMS == 2_000)
        #expect(fresh.capabilities.canPlay)

        await health.resume()
        await pending.value
        #expect(try await currentSnapshot(controller) == fresh)
        await controller.stop()
    }

    @Test func sourceOwnershipLossDuringCommandReconciliationPreventsGlobalDispatch() async throws {
        let cache = SuspendedArtworkCache(suspendAt: 2)
        let commands = PublicationCommandRecorder()
        let source = observation(player: .qqMusic, state: .playing, position: 42_000)
        let controller = PlaybackController(verificationArtworkCache: { key in await cache.cached(key) },
            verificationProcessStart: { _ in 100 },
            verificationTransport: .init(read: { _ in source },
                send: { command, _ in await commands.record(command) },
                pauseIfSameRecording: { _, _ in Issue.record("No compensation should be sent") },
                wait: { _ in }))
        await controller.receiveVerificationObservation(source)
        let initial = try await currentSnapshot(controller)
        let expected = try #require(initial.selection)
        #expect(initial.capabilities.canPause)
        let pending = Task { () -> PlaybackError? in
            do { try await controller.perform(.pause, expected: expected); return nil }
            catch let error as PlaybackError { return error }
            catch { return .unavailable("Unexpected fixture failure") }
        }
        await cache.waitForFirstRead()
        // An unrelated current media owner can take over while the selected
        // song identity remains the same; a global command would now act on
        // that owner, not this board's original player.
        let replacement = MediaRemotePayload(fields: [
            "bundleIdentifier": .string("com.fixture.unrelated.media"),
            "processIdentifier": .int(55), "playing": .bool(true), "playbackRate": .double(1)
        ])
        await controller.receiveVerificationPayload(replacement)
        let current = try await currentSnapshot(controller)
        #expect(current.selection == expected && !current.capabilities.canPause)
        await cache.releaseFirstRead()
        #expect(await pending.value == .sourceNotCurrent)
        #expect(await commands.commands.isEmpty)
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

    @Test func sameTrackResumeRejectsClockThatWouldCountThePauseAsPlayback() async throws {
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationProcessStart: { _ in 100 })
        await controller.receiveVerificationObservation(observation(player: .qqMusic, state: .paused, position: 42_000))
        var fields = payload(title: "Publication regression", id: "same-recording").fields
        let oldStamp = Int64((Date().timeIntervalSince1970 - 30) * 1_000_000)
        fields["timestampEpochMicros"] = .int(oldStamp)
        fields["playing"] = .bool(false)
        fields["playbackRate"] = .double(0)
        fields["supportedCommands"] = .array([.object(["enabled": .bool(true), "id": .int(24)])])
        await controller.receiveVerificationPayload(.init(fields: fields))
        let paused = try await currentSnapshot(controller)
        #expect(paused.anchor?.positionMS == 42_000)
        fields["playing"] = .bool(true)
        fields["playbackRate"] = .double(1)
        await controller.receiveVerificationPayload(.init(fields: fields))
        let rejected = try await currentSnapshot(controller)
        #expect(rejected.selection == paused.selection)
        #expect(rejected.state == .playing)
        #expect(rejected.anchor?.positionMS == nil && rejected.anchor?.quality == .unavailable)
        #expect(!rejected.capabilities.canSeek)

        fields.removeValue(forKey: "timestampEpochMicros")
        await controller.receiveVerificationPayload(.init(fields: fields))
        #expect(try await currentSnapshot(controller).anchor?.positionMS == nil)
        fields["timestampEpochMicros"] = .int(Int64(Date().timeIntervalSince1970 * 1_000_000))
        // A real seek/resumed clock supplies a new elapsed value and timestamp.
        fields["elapsedTimeMicros"] = .int(90_000_000)
        await controller.receiveVerificationPayload(.init(fields: fields))
        let fresh = try await currentSnapshot(controller)
        let position = try #require(fresh.anchor?.positionMS)
        #expect((90_000...95_000).contains(position))
        #expect(fresh.capabilities.canSeek)
        #expect(fresh.anchor?.quality == .coarseSourceAnchor)
        await controller.stop()
    }

    @Test func newTrackDoesNotInheritTheOldTracksPausedTimestampBarrier() async throws {
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationProcessStart: { _ in 100 })
        await controller.receiveVerificationObservation(observation(player: .qqMusic, state: .paused, position: 42_000))
        var fields = payload(title: "Publication regression", id: "same-recording").fields
        fields["playing"] = .bool(false); fields["playbackRate"] = .double(0)
        fields["timestampEpochMicros"] = .int(Int64((Date().timeIntervalSince1970 - 10) * 1_000_000))
        await controller.receiveVerificationPayload(.init(fields: fields))
        let paused = try await currentSnapshot(controller)
        fields["playing"] = .bool(true); fields["playbackRate"] = .double(1)
        fields["title"] = .string("Different synthetic song")
        fields["contentItemIdentifier"] = .string("different-item")
        fields["elapsedTimeMicros"] = .int(5_000_000)
        await controller.receiveVerificationPayload(.init(fields: fields))
        let changed = try await currentSnapshot(controller)
        #expect(changed.selection?.generation != paused.selection?.generation)
        #expect(changed.selection?.recording.title == "Different synthetic song")
        #expect(changed.anchor?.positionMS != nil)
        await controller.stop()
    }

    @Test func freshResumeAndQuietContinuousPlaybackKeepTheirValidAnchors() {
        var clock = RemoteClockContinuity()
        let domain = UUID()
        let start: Int64 = 1_000_000_000_000
        let base = Date(timeIntervalSince1970: 1_000_000)
        func now(_ offset: UInt64) -> LyricDomain.MonotonicStamp {
            .init(nanoseconds: offset * 1_000_000_000, clockDomainID: domain)
        }
        let initialPause = clock.accepts(sourceTimestampMicros: start, state: .paused, now: now(0), wall: base)
        #expect(initialPause)
        let quietPause = clock.accepts(sourceTimestampMicros: start, state: .paused, now: now(30), wall: base.addingTimeInterval(30))
        #expect(quietPause)
        let staleResume = clock.accepts(sourceTimestampMicros: start, state: .playing, now: now(31), wall: base.addingTimeInterval(31))
        #expect(!staleResume)
        let resumed = start + 31_000_000
        let freshAnchor = clock.accepts(sourceTimestampMicros: resumed, state: .playing, now: now(31), wall: base.addingTimeInterval(31))
        #expect(freshAnchor)
        let quietPlaying = clock.accepts(sourceTimestampMicros: resumed, state: .playing, now: now(40), wall: base.addingTimeInterval(40))
        #expect(quietPlaying)
        let buffering = clock.accepts(sourceTimestampMicros: resumed, state: .buffering, now: now(50), wall: base.addingTimeInterval(50))
        #expect(buffering)
        let missingResume = clock.accepts(sourceTimestampMicros: nil, state: .playing, now: now(51), wall: base.addingTimeInterval(51))
        #expect(!missingResume)
        // A real clock update can arrive before the global playing flag.
        let next = start + 52_000_000
        let anchorBeforeFlag = clock.accepts(sourceTimestampMicros: next, state: .paused, now: now(52),
                              wall: base.addingTimeInterval(52), confirmedNonPlayingAnchor: false)
        #expect(anchorBeforeFlag)
        let resumedAfterFlag = clock.accepts(sourceTimestampMicros: next, state: .playing, now: now(53), wall: base.addingTimeInterval(53))
        #expect(resumedAfterFlag)
        let steadyResumption = clock.accepts(sourceTimestampMicros: next, state: .playing, now: now(60), wall: base.addingTimeInterval(60))
        #expect(steadyResumption)
    }

    @Test func freshNativeCoverWinsAndGenuineTrackReusesItAfterSparseReadsAndProcessRestart() async throws {
        let old = try fixtureCover(red: 255, green: 0)
        let updated = try fixtureCover(red: 0, green: 255)
        let controller = PlaybackController(verificationArtworkCache: nil,
            verificationTransport: .init(read: { _ in throw PlaybackError.unsupported },
                send: { _, _ in throw PlaybackError.unsupported },
                pauseIfSameRecording: { _, _ in throw PlaybackError.unsupported }, wait: { _ in }))
        var source = observation(state: .playing, position: 42_000)
        source.artwork = old
        await controller.receiveVerificationObservation(source)
        let first = try await currentSnapshot(controller)
        #expect(first.artwork == old)
        source.artwork = updated
        await controller.receiveVerificationObservation(source)
        let corrected = try await currentSnapshot(controller)
        #expect(corrected.selection == first.selection)
        #expect(corrected.artwork == updated)

        var sparse = source
        sparse.title = nil; sparse.artist = nil; sparse.album = nil
        sparse.durationMS = nil; sparse.platformID = nil; sparse.artwork = nil
        await controller.receiveVerificationObservation(sparse)
        let sparseSnapshot = try await currentSnapshot(controller)
        #expect(sparseSnapshot.artwork == updated)
        sparse.artwork = Data([0x42, 0x00]) // Invalid authored bytes, not an image.
        await controller.receiveVerificationObservation(sparse)
        let invalidSnapshot = try await currentSnapshot(controller)
        #expect(invalidSnapshot.artwork == updated)

        let reopenedProcess = PlayerProcess(player: .appleMusic, pid: 43, startMicros: 101, version: "fixture")
        let reopened = observation(process: reopenedProcess, state: .playing, position: 43_000)
        await controller.receiveVerificationObservation(reopened)
        let retained = try await currentSnapshot(controller)
        #expect(retained.selection?.sessionID != first.selection?.sessionID)
        #expect(retained.artwork == updated)
        await controller.stop()
    }

    @Test func reusedNativeItemIDCannotRelabelOldCoverOrPublishPendingReplacement() async throws {
        let old = try fixtureCover(red: 255, green: 0)
        let delayed = try fixtureCover(red: 0, green: 0)
        let newest = try fixtureCover(red: 0, green: 255)
        var first = observation(state: .playing, position: 42_000)
        first.artwork = old
        var different = first
        different.title = "Another authored recording"; different.album = "Another fixture album"
        different.positionMS = 0; different.artwork = nil
        var fetched = different
        fetched.artwork = delayed
        let read = SuspendedHealthRead(value: fetched, fails: false)
        let controller = PlaybackController(verificationArtworkCache: nil,
            verificationTransport: .init(read: { _ in try await read.read() },
                send: { _, _ in throw PlaybackError.unsupported },
                pauseIfSameRecording: { _, _ in throw PlaybackError.unsupported }, wait: { _ in }))
        await controller.receiveVerificationObservation(first)
        let original = try await currentSnapshot(controller)
        await controller.receiveVerificationObservation(different)
        let pending = try await currentSnapshot(controller)
        #expect(pending.selection?.recording.fingerprint == original.selection?.recording.fingerprint)
        #expect(pending.selection?.generation != original.selection?.generation)
        try #require(pending.artwork == nil, "A previous cover is not evidence for a different recording with a reused native ID.")
        await read.waitUntilSuspended()
        different.artwork = newest
        await controller.receiveVerificationObservation(different)
        let freshSnapshot = try await currentSnapshot(controller)
        #expect(freshSnapshot.artwork == newest)
        await read.resume()
        // Give the explicitly delayed helper completion and its cancellation
        // an opportunity to execute before rechecking the actual cache.
        try await Task.sleep(for: .milliseconds(50))
        let reopenedProcess = PlayerProcess(player: .appleMusic, pid: 43, startMicros: 101, version: "fixture")
        var reopened = observation(process: reopenedProcess, state: .playing, position: 1_000)
        reopened.title = different.title; reopened.album = different.album
        await controller.receiveVerificationObservation(reopened)
        let retainedSnapshot = try await currentSnapshot(controller)
        #expect(retainedSnapshot.artwork == newest)
        await controller.stop()
    }

    @Test func changedCoverURLNeverBorrowsBytesFromThePreviousURL() throws {
        var old = observation(state: .playing, position: 42_000)
        old.artwork = try fixtureCover(red: 12, green: 34)
        old.artworkURL = URL(string: "https://fixture.invalid/old.png")
        var new = old
        new.artwork = nil
        new.artworkURL = URL(string: "https://fixture.invalid/new.png")
        let changed = PlaybackObservationContinuity.merging(new, with: old)
        #expect(changed.artwork == nil)
        #expect(changed.artworkURL == new.artworkURL)
        new.artworkURL = nil
        let sparse = PlaybackObservationContinuity.merging(new, with: old)
        #expect(sparse.artwork == old.artwork && sparse.artworkURL == old.artworkURL)
    }

    @Test func olderCoverCacheInsertionCannotReplaceNewerValidatedBody() async throws {
        let cache = ArtworkLoader()
        let first = try fixtureCover(red: 255, green: 0)
        let newest = try fixtureCover(red: 0, green: 255)
        let saved = await cache.insert(newest, key: "same verified recording", revision: 9)
        let stale = await cache.insert(first, key: "same verified recording", revision: 8)
        let invalid = await cache.insert(Data([0x42]), key: "same verified recording", revision: 10)
        let retained = await cache.cached("same verified recording")
        #expect(saved && !stale && !invalid)
        #expect(retained == newest)
    }

    @Test func artworkOnlyReadCannotReleasePausedPlaybackClockBarrier() async throws {
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationProcessStart: { _ in 100 })
        await controller.receiveVerificationObservation(observation(player: .qqMusic, state: .paused, position: 42_000))
        var fields = payload(title: "Publication regression", id: "same-recording").fields
        let old = Int64((Date().timeIntervalSince1970 - 30) * 1_000_000)
        fields["playing"] = .bool(false); fields["playbackRate"] = .double(0)
        fields["timestampEpochMicros"] = .int(old)
        await controller.receiveVerificationPayload(.init(fields: fields))
        let paused = try await currentSnapshot(controller)
        fields["playing"] = .bool(true); fields["playbackRate"] = .double(1)
        fields["timestampEpochMicros"] = .int(Int64(Date().timeIntervalSince1970 * 1_000_000))
        let artworkOnly = await controller.readVerificationArtworkPayload(.init(fields: fields))
        #expect(artworkOnly?.positionMS != nil)
        let unchanged = try await currentSnapshot(controller)
        #expect(unchanged == paused)
        // The regular stream has not supplied its resumed timestamp yet.
        fields["timestampEpochMicros"] = .int(old)
        await controller.receiveVerificationPayload(.init(fields: fields))
        let rejected = try await currentSnapshot(controller)
        #expect(rejected.anchor?.positionMS == nil)
        fields["timestampEpochMicros"] = .int(Int64(Date().timeIntervalSince1970 * 1_000_000))
        await controller.receiveVerificationPayload(.init(fields: fields))
        let resumed = try await currentSnapshot(controller)
        #expect(resumed.anchor?.positionMS != nil)
        await controller.stop()
    }

    private func fixtureCover(red: UInt8, green: UInt8) throws -> Data {
        let bytes = Data([red, green, 64, 255])
        let provider = try #require(CGDataProvider(data: bytes as CFData))
        let image = try #require(CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return Data(bytes: data.bytes, count: data.length)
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

    private func observation(player: PlayerID = .appleMusic, process supplied: PlayerProcess? = nil,
                             state: LyricDomain.PlaybackState, position: Int64) -> PlayerObservation {
        let process = supplied ?? PlayerProcess(player: player, pid: 42, startMicros: 100, version: "fixture")
        return PlayerObservation(process: process, mediaPID: process.pid, mediaProcessStart: process.startMicros,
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
            "supportedCommands": .array([.object(["enabled": .bool(true), "id": .int(0)]),
                                         .object(["enabled": .bool(true), "id": .int(1)])]),
            "timestampEpochMicros": .int(Int64(Date().timeIntervalSince1970 * 1_000_000))
        ])
    }
}

private actor SuspendedHealthRead<Value: Sendable> {
    private let value: Value
    private let fails: Bool
    private var pending: CheckedContinuation<Void, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []
    init(value: Value, fails: Bool) { self.value = value; self.fails = fails }

    func read() async throws -> Value {
        await withCheckedContinuation { continuation in
            pending = continuation
            for observer in observers { observer.resume() }
            observers.removeAll()
        }
        if fails { throw PlaybackError.timeout }
        return value
    }

    func waitUntilSuspended() async {
        if pending != nil { return }
        await withCheckedContinuation { observers.append($0) }
    }

    func resume() {
        pending?.resume()
        pending = nil
    }
}

private actor PublicationCommandRecorder {
    private(set) var commands: [TransportCommand] = []
    func record(_ command: TransportCommand) { commands.append(command) }
}

private actor SuspendedArtworkCache {
    private let suspendAt: Int
    private var requests = 0
    private var firstRead: CheckedContinuation<Data?, Never>?
    private var waitingForRead: [CheckedContinuation<Void, Never>] = []
    init(suspendAt: Int = 1) { self.suspendAt = suspendAt }

    func cached(_ key: String) async -> Data? {
        requests += 1
        guard requests == suspendAt else { return Data([1]) }
        return await withCheckedContinuation { continuation in
            firstRead = continuation
            for waiter in waitingForRead { waiter.resume() }
            waitingForRead.removeAll()
        }
    }

    func waitForFirstRead() async {
        if requests >= suspendAt { return }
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
