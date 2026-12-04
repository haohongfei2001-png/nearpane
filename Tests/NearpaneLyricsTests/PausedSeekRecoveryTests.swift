#if DEBUG
import Foundation
import Testing
@testable import LyricCore
@testable import LyricPlayback

/// Runs the real controller command/readback/recovery path. Only player I/O and
/// time delays are replaced; no real player, polling loop or audio is started.
struct PausedSeekRecoveryTests {
    @Test func unintendedResumeIsPausedOnceButTheSeekStillFails() async throws {
        let io = SeekIO()
        let controller = await makeController(io)
        let expected = try #require(try await snapshot(controller).selection)
        do {
            try await controller.perform(.seek(milliseconds: 70_000), expected: expected)
            Issue.record("An unintended resume cannot qualify the original seek")
        } catch let error as PlaybackError {
            guard case .notConfirmed = error else { Issue.record("Unexpected error: \(error)"); return }
        }
        let result = try await snapshot(controller)
        #expect(result.state == .paused)
        #expect(result.anchor?.positionMS == 70_000)
        #expect(!result.capabilities.canSeek && result.capabilities.canPause)
        #expect(await io.commands == [.seek(milliseconds: 70_000), .pause])
        #expect(await io.pauseAttempts == 1)
        let data = try await controller.diagnosticReport()
        let report = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let commands = try #require(report["commands"] as? [[String: Any]])
        #expect(commands.last?["outcome"] as? String == "seek_failed_pause_restored")
        await controller.stop()
    }

    @Test(arguments: [false, true]) func ordinarySeekDoesNotAddAPause(wasPlaying: Bool) async throws {
        let io = SeekIO(resumeOnSeek: false, initialState: wasPlaying ? .playing : .paused)
        let controller = await makeController(io)
        let expected = try #require(try await snapshot(controller).selection)
        try await controller.perform(.seek(milliseconds: 70_000), expected: expected)
        let result = try await snapshot(controller)
        #expect(result.state == (wasPlaying ? .playing : .paused))
        #expect(result.capabilities.canSeek)
        #expect(await io.commands == [.seek(milliseconds: 70_000)])
        #expect(await io.pauseAttempts == 0)
        await controller.stop()
    }

    @Test func unconfirmedRecoverySendsOnlyOnePauseAndReportsFailure() async throws {
        let io = SeekIO(pauseSucceeds: false)
        let controller = await makeController(io)
        let expected = try #require(try await snapshot(controller).selection)
        do {
            try await controller.perform(.seek(milliseconds: 70_000), expected: expected)
            Issue.record("Unconfirmed pause must not succeed")
        } catch let error as PlaybackError {
            guard case .notConfirmed = error else { Issue.record("Unexpected error: \(error)"); return }
        }
        let result = try await snapshot(controller)
        #expect(result.state == .playing && !result.capabilities.canSeek)
        #expect(await io.commands == [.seek(milliseconds: 70_000), .pause])
        #expect(await io.pauseAttempts == 1)
        #expect(await io.readCount == 7) // before, seek result, fresh guard, four pause readbacks
        await controller.stop()
    }

    enum Invalidation: CaseIterable, Sendable { case source, track, process, stop, cancelled }
    enum Suspension: CaseIterable, Sendable { case freshRead, nativeDispatch }

    @Test(arguments: Invalidation.allCases, Suspension.allCases)
    func recoveryCannotActAfterSelectionOrLifecycleChanges(_ invalidation: Invalidation, at suspension: Suspension) async throws {
        let io = SeekIO(suspendRecoveryRead: suspension == .freshRead, suspendNativeDispatch: suspension == .nativeDispatch)
        let controller = await makeController(io)
        let expected = try #require(try await snapshot(controller).selection)
        let command = Task {
            do { try await controller.perform(.seek(milliseconds: 70_000), expected: expected); return false }
            catch { return true }
        }
        await io.waitUntilRecoveryRead()
        switch invalidation {
        case .source:
            await controller.receiveVerificationObservation(SeekIO.observation(player: .qqMusic, state: .playing))
            await controller.select(.qqMusic)
        case .track:
            await controller.receiveVerificationObservation(SeekIO.observation(track: "replacement", state: .playing))
        case .process:
            await controller.receiveVerificationObservation(SeekIO.observation(birth: 101, state: .playing))
        case .stop:
            await controller.stop()
        case .cancelled:
            command.cancel()
        }
        await io.releaseRecoveryRead()
        #expect(await command.value)
        #expect(await io.commands == [.seek(milliseconds: 70_000)])
        #expect(await io.pauseAttempts == (suspension == .nativeDispatch ? 1 : 0))
        let result = try await snapshot(controller)
        if invalidation == .stop { #expect(result == .empty) }
        if invalidation == .track { #expect(result.selection?.recording.title == "replacement") }
        if invalidation == .source { #expect(result.player == .qqMusic) }
        if invalidation == .track || invalidation == .source || invalidation == .process {
            #expect(result.capabilities.canSeek) // an old command must not disable the new selection
        }
        await controller.stop()
    }

    @Test func nativeTrackGuardRejectionNeverTurnsIntoAnUnguardedPause() async throws {
        let io = SeekIO(rejectGuardedPause: true)
        let controller = await makeController(io)
        let expected = try #require(try await snapshot(controller).selection)
        do {
            try await controller.perform(.seek(milliseconds: 70_000), expected: expected)
            Issue.record("Changed native track must reject recovery")
        } catch let error as PlaybackError { #expect(error == .selectionChanged) }
        #expect(await io.pauseAttempts == 1)
        #expect(await io.commands == [.seek(milliseconds: 70_000)])
        await controller.stop()
    }

    private func makeController(_ io: SeekIO) async -> PlaybackController {
        let transport = PlaybackController.VerificationTransport(
            read: { process in await io.read(process) },
            send: { command, process in await io.send(command, process) },
            pauseIfSameRecording: { observation, permit in try await io.pauseIfSameRecording(observation, permit: permit) },
            wait: { _ in try Task.checkCancellation() })
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationTransport: transport)
        await controller.receiveVerificationObservation(await io.initialObservation())
        return controller
    }

    private func snapshot(_ controller: PlaybackController) async throws -> PlaybackSnapshot {
        let stream = await controller.updates()
        var iterator = stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }
}

private actor SeekIO {
    private let resumeOnSeek, pauseSucceeds, suspendRecoveryRead, suspendNativeDispatch, rejectGuardedPause: Bool
    private var state: LyricDomain.PlaybackState
    private var position: Int64 = 89_179
    private(set) var commands: [TransportCommand] = []
    private(set) var pauseAttempts = 0
    private(set) var readCount = 0
    private var recoveryRead: CheckedContinuation<Void, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []

    init(resumeOnSeek: Bool = true, pauseSucceeds: Bool = true, initialState: LyricDomain.PlaybackState = .paused,
         suspendRecoveryRead: Bool = false, suspendNativeDispatch: Bool = false, rejectGuardedPause: Bool = false) {
        self.resumeOnSeek = resumeOnSeek; self.pauseSucceeds = pauseSucceeds; state = initialState
        self.suspendRecoveryRead = suspendRecoveryRead; self.suspendNativeDispatch = suspendNativeDispatch
        self.rejectGuardedPause = rejectGuardedPause
    }

    static func observation(player: PlayerID = .appleMusic, birth: UInt64 = 100,
                            track: String = "seek-regression", state: LyricDomain.PlaybackState = .paused,
                            position: Int64 = 89_179) -> PlayerObservation {
        let process = PlayerProcess(player: player, pid: player == .appleMusic ? 42 : 84, startMicros: birth, version: "fixture")
        return PlayerObservation(process: process, mediaPID: process.pid, mediaProcessStart: birth,
            title: track, artist: "Fixture", album: "Fixture", platformID: track,
            durationMS: 166_000, positionMS: position, state: state, rate: state == .playing ? 1 : 0,
            stamp: PlaybackClock.now(), capabilities: .init(canPlay: true, canPause: true, canSeek: true),
            artwork: nil, artworkURL: nil, sourceIsCurrent: true)
    }

    func initialObservation() -> PlayerObservation { Self.observation(state: state, position: position) }

    func read(_ process: PlayerProcess) async -> PlayerObservation {
        readCount += 1
        if suspendRecoveryRead && readCount == 3 {
            await withCheckedContinuation { continuation in
                recoveryRead = continuation
                for observer in observers { observer.resume() }
                observers.removeAll()
            }
        }
        return Self.observation(state: state, position: position)
    }

    func send(_ command: TransportCommand, _ process: PlayerProcess) {
        commands.append(command)
        if case .seek(let target) = command { position = target; if resumeOnSeek { state = .playing } }
    }

    func pauseIfSameRecording(_ observation: PlayerObservation, permit: PauseRecoveryPermit) async throws {
        pauseAttempts += 1
        if suspendNativeDispatch {
            await withCheckedContinuation { continuation in
                recoveryRead = continuation
                for observer in observers { observer.resume() }
                observers.removeAll()
            }
        }
        if rejectGuardedPause { throw PlaybackError.selectionChanged }
        guard permit.claimDispatch() else { throw PlaybackError.selectionChanged }
        commands.append(.pause)
        if pauseSucceeds { state = .paused }
    }

    func waitUntilRecoveryRead() async {
        if recoveryRead != nil { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func releaseRecoveryRead() { recoveryRead?.resume(); recoveryRead = nil }
}
#endif
