#if DEBUG
import Foundation
import Testing
@testable import LyricCore
@testable import LyricPlayback

struct PlaybackCommandRetryTests {
    @Test(arguments: [TransportCommand.play, .pause, .next, .previous, .seek(milliseconds: 70_000)])
    func unconfirmedCommandIsNotReplayedOrPermanentlyDisabled(_ command: TransportCommand) async throws {
        let io = DelayedPlayerIO(command: command)
        let transport = PlaybackController.VerificationTransport(
            read: { _ in await io.observation() },
            send: { command, _ in await io.send(command) },
            pauseIfSameRecording: { _, _ in Issue.record("Ordinary transport must not trigger seek compensation") },
            wait: { _ in try Task.checkCancellation() })
        let controller = PlaybackController(verificationArtworkCache: { _ in Data([1]) },
            verificationTransport: transport)
        await controller.receiveVerificationObservation(await io.observation())
        let initial = try await current(controller)
        let selection = try #require(initial.selection)

        do {
            try await controller.perform(command, expected: selection)
            Issue.record("No matching player readback may be reported as success")
        } catch let error as PlaybackError {
            guard case .notConfirmed = error else { Issue.record("Unexpected error: \(error)"); return }
        }
        #expect(await io.commands == [command])
        let failed = try await current(controller)
        #expect(failed.capabilities.allows(command))
        #expect(failed.selection == selection)

        // A second explicit intent gets a new source read and exactly one send.
        // Its success does not retroactively mark the first attempt successful.
        try await controller.perform(command, expected: selection)
        #expect(await io.commands == [command, command])
        let data = try await controller.diagnosticReport()
        let report = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let traces = try #require(report["commands"] as? [[String: Any]])
        #expect(traces.map { $0["outcome"] as? String } == ["dispatch_attempted_unconfirmed", "readback_confirmed"])
        await controller.stop()
    }

    private func current(_ controller: PlaybackController) async throws -> PlaybackSnapshot {
        let stream = await controller.updates()
        var iterator = stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }
}

private actor DelayedPlayerIO {
    private var state: LyricDomain.PlaybackState
    private var position: Int64 = 42_000
    private var track = "retry-fixture"
    private(set) var commands: [TransportCommand] = []

    init(command: TransportCommand) { state = command == .pause ? .playing : .paused }

    func observation() -> PlayerObservation {
        let process = PlayerProcess(player: .appleMusic, pid: 42, startMicros: 100, version: "fixture")
        return PlayerObservation(process: process, mediaPID: 42, mediaProcessStart: 100,
            title: track, artist: "Fixture", album: "Fixture", platformID: track,
            durationMS: 180_000, positionMS: position, state: state, rate: state == .playing ? 1 : 0,
            stamp: PlaybackClock.now(), capabilities: .init(canPlay: true, canPause: true, canNext: true,
                canPrevious: true, canSeek: true), artwork: nil, artworkURL: nil, sourceIsCurrent: true)
    }

    func send(_ command: TransportCommand) {
        commands.append(command)
        guard commands.count > 1 else { return }
        switch command {
        case .play: state = .playing
        case .pause: state = .paused
        case .next: track = "next-retry-fixture"; position = 0
        case .previous: position = 0
        case .seek(let target): position = target
        }
    }
}
#endif
