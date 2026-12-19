import AVFoundation
import Dispatch
import Foundation
import Testing
@testable import LyricCore
@testable import LyricPlayback

/// Real AVAudioPlayer media time, original PCM, no Music app, Metal/UI,
/// system clock changes, accounts, network or TCC permissions.
struct AuthoredAudioTimelineClockTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_NATIVE_AUDIO_TIMING"] == "1"))
    func projectedLyricsFollowNativeAuthoredAudioAcrossBoundariesPauseSeekAndTrackSwitch() async throws {
        try await NativeAudioProbe().run()
    }
}

/// Keep AVAudioPlayer construction, controls and sampling on one serial executor.
/// The actor hop preserves Swift Testing's task context. Blocking a dedicated
/// worker during this short opt-in probe avoids MainActor/timer coalescing and
/// does not change production playback or the independent media reference.
private actor NativeAudioProbe {
    private let executionQueue = DispatchSerialQueue(label: "Nearpane.AuthoredAudioProbe", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        executionQueue.asUnownedSerialExecutor()
    }

    private func sleep(until deadline: ContinuousClock.Instant) {
        let remaining = ContinuousClock.now.duration(to: deadline)
        guard remaining > .zero else { return }
        let (seconds, attoseconds) = remaining.components
        Thread.sleep(forTimeInterval: Double(seconds) + Double(attoseconds) / 1e18)
    }
    private struct Marker {
        let id: String
        let at: Int64
        let hz: Double
    }

    private struct TrackReport: Codable {
        let recording: String
        let expectedCueIDs: [String]
        var observedCueIDs: [String] = []
        var sampleCount = 0
        var repeatedMediaReads = 0
        var largestMediaReadGapMS: Int64 = 0
        var startupMediaMS: Int64?
        var lastMediaMS: Int64?
        var backwardSeekVerified = false
        var pausedPositionVerified = false
        var previousRecordingRejected: Bool?
        var stage = "create-wav"
    }

    private struct TimingReport: Codable {
        let scope: String
        let sampleCount: Int
        let tracks: [TrackReport]
        let mediaPositionErrorP95MS: Int64?
        let mediaPositionErrorMaxMS: Int64?
        let largestBracketMS: UInt64
        let cueSwitchObservationErrorMaxMS: Int64?
        let observedCueSwitches: Int
        let completedMeasurements: Bool
    }

    private func writePCM(_ url: URL, markers: [Marker]) throws {
        let rate = 16_000
        let count = 3 * rate
        var data = Data()
        func ascii(_ value: String) { data.append(contentsOf: value.utf8) }
        func le<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        ascii("RIFF"); le(UInt32(36 + count * 2)); ascii("WAVE")
        ascii("fmt "); le(UInt32(16)); le(UInt16(1)); le(UInt16(1))
        le(UInt32(rate)); le(UInt32(rate * 2)); le(UInt16(2)); le(UInt16(16))
        ascii("data"); le(UInt32(count * 2))
        for sample in 0..<count {
            let time = Double(sample) / Double(rate)
            let marker = markers.last { time >= Double($0.at) / 1_000 }
            let offset = marker.map { time - Double($0.at) / 1_000 } ?? -Double.infinity
            let amplitude = marker.map { offset < 0.10 ? sin(2 * .pi * $0.hz * offset) * 12_000 : 0 } ?? 0
            le(Int16(amplitude.rounded()))
        }
        try data.write(to: url, options: .atomic)
    }

    private func document(_ selection: LyricDomain.Selection, _ markers: [Marker]) -> LyricDomain.Document {
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .documentedPermission, contentEvidenceURL: nil,
            reviewedAt: Date(timeIntervalSince1970: 0), evidenceRevision: "original-audio-fixture",
            territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: nil)
        let cues = markers.map {
            LyricDomain.Cue(id: $0.id, text: $0.id, sourceStartMS: $0.at, sourceEndMS: nil,
                tokens: [], linkedCueID: nil, agentID: nil)
        }
        return .init(id: UUID(), schemaVersion: 1, contentHash: selection.recording.fingerprint,
            recording: selection.recording,
            source: .init(providerID: "local-original-audio-qa", providerRecordID: nil,
                sourceURL: nil, fetchedAt: Date(timeIntervalSince1970: 0), revisionOrETag: nil,
                contributorCredit: nil, rights: rights),
            originalFormat: .lrc, timingLevel: .line,
            sourceTiming: .init(sourceAdvanceMS: nil, interpretation: .absent, rawOffset: nil),
            lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil, cues: cues)], instrumental: false)
    }

    private func sample(_ player: AVAudioPlayer) -> (ms: Int64, clock: LyricDomain.MonotonicStamp, bracket: UInt64) {
        let before = PlaybackClock.now()
        let position = Int64((player.currentTime * 1_000).rounded())
        let after = PlaybackClock.now()
        let width = after.nanoseconds - before.nanoseconds
        return (position, .init(nanoseconds: before.nanoseconds + width / 2, clockDomainID: before.clockDomainID),
                width / 1_000_000)
    }

    /// An unavailable audio engine is a failed capability check, not a pass.
    func run() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tracks = [
            [Marker(id: "A0", at: 0, hz: 380), .init(id: "A1", at: 630, hz: 510), .init(id: "A2", at: 1270, hz: 660),
             .init(id: "A3", at: 1890, hz: 820)],
            [Marker(id: "B0", at: 0, hz: 410), .init(id: "B1", at: 470, hz: 550), .init(id: "B2", at: 1180, hz: 700),
             .init(id: "B3", at: 1740, hz: 900)]
        ]
        let timeline = LyricTimeline()
        let session = UUID()
        var priorDocument: LyricDomain.Document?
        var errors: [Int64] = []
        var cueErrors: [Int64] = []
        var maxBracket: UInt64 = 0
        var perTrack: [TrackReport] = []
        var completedMeasurements = false
        func makeReport() -> TimingReport {
            let ordered = errors.sorted()
            let percentile = ordered.isEmpty ? nil : ordered[(ordered.count * 95 + 99) / 100 - 1]
            return .init(scope: "native AVAudioPlayer media clock + generated PCM + production line timeline; no external-player/physical output/word-sync claim",
                sampleCount: ordered.count, tracks: perTrack, mediaPositionErrorP95MS: percentile,
                mediaPositionErrorMaxMS: ordered.last, largestBracketMS: maxBracket,
                cueSwitchObservationErrorMaxMS: cueErrors.max(), observedCueSwitches: cueErrors.count,
                completedMeasurements: completedMeasurements)
        }
        // Report partial evidence even when a Swift Testing requirement throws.
        defer {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let report = try encoder.encode(makeReport())
                print("NEARPANE_AUTHORED_AUDIO_TIMING\n" + String(decoding: report, as: UTF8.self))
                if let path = ProcessInfo.processInfo.environment["NEARPANE_AUTHORED_AUDIO_REPORT"], !path.isEmpty {
                    try report.write(to: URL(fileURLWithPath: path), options: .atomic)
                }
            } catch {
                Issue.record("Authored-audio receipt could not be saved: \(error)")
            }
        }
        for (index, markers) in tracks.enumerated() {
            perTrack.append(.init(recording: "fixture:\(index)", expectedCueIDs: markers.map(\.id)))
            let url = root.appendingPathComponent("fixture-\(index).wav")
            try writePCM(url, markers: markers)
            perTrack[index].stage = "prepare-audio"
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.volume = 0 // Use the native media clock without producing audible device output.
            defer { audio.stop() }
            try #require(audio.prepareToPlay(), "Native audio engine could not prepare authored PCM")
            try #require(audio.play(), "Native audio engine could not start")
            let recording = LyricDomain.RecordingIdentity(fingerprint: "fixture:\(index)", platformIDs: [],
                isrc: nil, title: "Fixture \(index)", artists: [], album: nil, durationMS: 3_000, versionTags: [])
            let selection = LyricDomain.Selection(playerBundleID: "test.authored-audio", sessionID: session,
                generation: UInt64(index + 1), recording: recording)
            let lyrics = document(selection, markers)
            func anchor(_ sample: (ms: Int64, clock: LyricDomain.MonotonicStamp, bracket: UInt64),
                        _ state: LyricDomain.PlaybackState) -> LyricDomain.PlaybackAnchor {
                .init(selection: selection, positionMS: sample.ms, observedAt: sample.clock,
                    playbackRate: state == .playing ? 1 : 0, state: state,
                    quality: .coarseSourceAnchor, expectedErrorMS: nil)
            }
            perTrack[index].stage = "wait-for-native-clock"
            let startupDeadline = ContinuousClock.now + .seconds(3)
            while audio.currentTime < 0.055 && ContinuousClock.now < startupDeadline {
                sleep(until: ContinuousClock.now + .milliseconds(15))
            }
            perTrack[index].startupMediaMS = sample(audio).ms
            try #require(audio.currentTime >= 0.055, "Native audio engine did not advance")
            var basis = sample(audio)
            if let priorDocument {
                perTrack[index].stage = "reject-previous-document"
                perTrack[index].previousRecordingRejected = false
                do {
                    _ = try timeline.frame(anchor: anchor(basis, .playing), at: basis.clock,
                        document: priorDocument, adjustment: nil)
                    Issue.record("The previous recording must not present lyrics for the new media")
                } catch LyricTimelineError.differentRecording {
                    perTrack[index].previousRecordingRejected = true
                }
            }
            perTrack[index].stage = "measure-progressing-media"
            let deadline = ContinuousClock.now + .seconds(5)
            var seenCues: Set<String> = []
            var lastReference: Int64?
            var nextTick = ContinuousClock.now
            func waitForNextTick() {
                // Don't manufacture catch-up reads for deadlines the runner missed.
                let now = ContinuousClock.now
                repeat { nextTick = nextTick.advanced(by: .milliseconds(8)) } while nextTick <= now
                sleep(until: nextTick)
            }
            while audio.currentTime < 2.26 && ContinuousClock.now < deadline {
                let now = sample(audio)
                maxBracket = max(maxBracket, now.bracket)
                perTrack[index].lastMediaMS = now.ms
                if let lastReference, now.ms <= lastReference {
                    if now.ms == lastReference { perTrack[index].repeatedMediaReads += 1 }
                    else { Issue.record("Native audio clock ran backwards during uninterrupted playback") }
                    waitForNextTick()
                    continue
                }
                if let lastReference {
                    perTrack[index].largestMediaReadGapMS = max(perTrack[index].largestMediaReadGapMS, now.ms - lastReference)
                }
                lastReference = now.ms
                #expect(now.ms >= basis.ms)
                if now.ms - basis.ms > 480 { basis = now }
                let frame = try timeline.frame(anchor: anchor(basis, .playing), at: now.clock,
                    document: lyrics, adjustment: nil)
                let projected = try #require(frame.lookupMS)
                let cue = try #require(frame.presentedCues.first?.cueID)
                errors.append(abs(projected - now.ms))
                perTrack[index].sampleCount += 1
                if seenCues.insert(cue).inserted {
                    perTrack[index].observedCueIDs.append(cue)
                    if let marker = markers.first(where: { $0.id == cue }), marker.at != 0 {
                        cueErrors.append(abs(now.ms - marker.at))
                    }
                }
                let insideGuardBand = markers.contains { abs($0.at - now.ms) < 100 }
                if !insideGuardBand {
                    #expect(cue == markers.last(where: { $0.at <= now.ms })?.id)
                }
                waitForNextTick()
            }
            #expect(seenCues == Set(markers.map(\.id)))
            #expect(audio.currentTime >= 2.26, "Playback stopped or audio time ran backwards")
            perTrack[index].stage = "check-pause"
            audio.pause()
            let paused = sample(audio)
            sleep(until: ContinuousClock.now + .milliseconds(110))
            let pauseReadback = sample(audio)
            try #require(abs(pauseReadback.ms - paused.ms) <= 30)
            let pauseFrame = try timeline.frame(anchor: anchor(paused, .paused), at: pauseReadback.clock,
                document: lyrics, adjustment: nil)
            try #require(pauseFrame.lookupMS == paused.ms)
            try #require(pauseFrame.presentedCues.first?.cueID == markers.last?.id)
            perTrack[index].pausedPositionVerified = true
            perTrack[index].stage = "check-backward-seek"
            audio.currentTime = Double(markers[1].at + 125) / 1_000
            let afterSeek = sample(audio)
            try #require(abs(afterSeek.ms - (markers[1].at + 125)) <= 30)
            let seekFrame = try timeline.frame(anchor: anchor(afterSeek, .paused), at: afterSeek.clock,
                document: lyrics, adjustment: nil)
            try #require(seekFrame.presentedCues.first?.cueID == markers[1].id)
            perTrack[index].backwardSeekVerified = true
            perTrack[index].stage = "finished-track"
            priorDocument = lyrics
        }
        completedMeasurements = true
        let result = makeReport()
        #expect(result.sampleCount >= 110, "Need at least 110 distinct progressing native-media observations")
        #expect(result.observedCueSwitches == 6, "Need all six non-initial cue boundaries")
        #expect(perTrack.last?.previousRecordingRejected == true, "A stale document must never be shown after the switch")
        #expect((result.mediaPositionErrorP95MS ?? .max) <= 75)
        #expect((result.mediaPositionErrorMaxMS ?? .max) <= 125)
        #expect(maxBracket <= 30)
        #expect((result.cueSwitchObservationErrorMaxMS ?? .max) <= 125)
        #expect(perTrack.allSatisfy { $0.largestMediaReadGapMS <= 125 },
            "A gap wider than the cue tolerance cannot substantiate continuous observation")
    }
}
