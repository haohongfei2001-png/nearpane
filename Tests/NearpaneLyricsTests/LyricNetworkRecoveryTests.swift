import Foundation
import Testing
@testable import LyricCore
@testable import LyricPlayback
@testable import LyricServices
@testable import LyricUI

private actor RecoveringLyricsTransport: LyricsHTTPTransport {
    private var connected = false
    private var found = true
    private var invalidResponse = false
    private(set) var requests = 0
    func connect() { connected = true }
    func setFound(_ value: Bool) { found = value }
    func setInvalidResponse(_ value: Bool) { invalidResponse = value }
    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        requests += 1
        guard connected else { throw URLError(.notConnectedToInternet) }
        if invalidResponse {
            return .init(status: 200, headers: ["content-type": "text/html"], body: Data("<html>Unavailable</html>".utf8))
        }
        if !found {
            return .init(status: request.url?.path == "/api/search" ? 200 : 404,
                         headers: ["content-type": "application/json"], body: Data("[]".utf8))
        }
        let record: [String: Any] = ["id": 73, "trackName": "Network Recovery Fixture",
            "artistName": "Fixture Artist", "albumName": "Fixture Album", "duration": 180.0,
            "instrumental": false, "syncedLyrics": "[00:00.00]Recovered first line\n[00:20.00]Recovered second line"]
        let object: Any = request.url?.path == "/api/search" ? [record] : record
        return .init(status: 200, headers: ["content-type": "application/json"],
                     body: try JSONSerialization.data(withJSONObject: object))
    }
}

@MainActor
struct LyricNetworkRecoveryTests {
    @Test func localImportReportsTheActualProblemAndRetainsThePreviousBinding() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-local-lyrics-error-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let transport = RecoveringLyricsTransport()
        let repository = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        let model = LyricAppModel(repository: repository, defaults: defaults)
        let value = pausedSong(), selection = try #require(value.selection)
        model.receive(value)
        await model.lyricTask?.value
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let good = root.appendingPathComponent("valid.lrc")
        try Data("[offset:0]\n[00:00.00]Keep this authored lyric".utf8).write(to: good)
        model.importLyrics(from: good, for: selection)
        await model.lyricTask?.value
        let hash = try #require(model.document?.contentHash)
        let invalid = root.appendingPathComponent("invalid.lrc")
        let inputs: [(Data, LyricDomain.SourceFailure)] = [
            (Data("[ar:Fixture]\r\n[offset:not-a-number]\r\n[00:00.00]Still readable".utf8), .malformedDocument(.invalidOffset(line: 2))),
            (Data("[00:75.00]Invalid seconds".utf8), .malformedDocument(.invalidTimestamp(line: 1))),
            (Data([0xFF, 0xFE, 0x80]), .malformedDocument(.invalidEncoding))]
        for (data, failure) in inputs {
            try data.write(to: invalid)
            model.importLyrics(from: invalid, for: selection)
            await model.lyricTask?.value
            #expect(model.actionMessage?.contains(LyricAppModel.message(for: failure)) == true)
            #expect(model.document?.contentHash == hash)
            guard case .document(let persisted) = try await repository.resolve(selection) else {
                Issue.record("Failed import replaced the saved binding"); return
            }
            #expect(persisted.contentHash == hash)
        }
        model.importLyrics(from: root.appendingPathComponent("missing.lrc"), for: selection)
        await model.lyricTask?.value
        #expect(model.actionMessage?.contains(LyricAppModel.message(for: LyricDomain.SourceFailure.unreadableFile)) == true)
        #expect(model.document?.contentHash == hash)
        model.importLyrics(from: good, for: selection)
        await model.lyricTask?.value
        #expect(model.actionMessage == nil && model.document?.contentHash == hash)
        model.receive(.empty)
    }

    @Test func invalidOnlineResponseIsAServiceErrorAndCanBeRetried() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-service-error-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let transport = RecoveringLyricsTransport()
        await transport.connect(); await transport.setInvalidResponse(true)
        let repository = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        let model = LyricAppModel(repository: repository, defaults: defaults)
        model.receive(pausedSong())
        await model.lyricTask?.value
        model.searchCandidates()
        await model.candidateTask?.value
        #expect(model.actionMessage == LyricAppModel.message(for: LyricDomain.SourceFailure.invalidServiceResponse))
        await transport.setInvalidResponse(false)
        model.searchCandidates()
        await model.candidateTask?.value
        #expect(model.actionMessage == nil && model.candidates.count == 1)
        model.receive(.empty)
    }

    @Test func lyricErrorCopyDistinguishesContentFilesAndTheNetworkInBothLanguages() {
        let offset = LyricDomain.SourceFailure.malformedDocument(.invalidOffset(line: 2))
        #expect(LyricAppModel.message(for: offset, language: .chinese).contains("第 2 行的 offset 必须是整数毫秒"))
        #expect(LyricAppModel.message(for: offset, language: .english).contains("line 2"))
        let content = LyricAppModel.message(for: LyricDomain.SourceFailure.invalidDocument(reason: "Internal parser detail"), language: .chinese)
        #expect(content.contains("内容格式") && !content.contains("Internal") && !content.contains("无法读取"))
        let service = LyricAppModel.message(for: LyricDomain.SourceFailure.invalidServiceResponse, language: .chinese)
        let file = LyricAppModel.message(for: LyricDomain.SourceFailure.unreadableFile, language: .chinese)
        #expect(service.contains("歌词服务") && !service.contains("文件"))
        #expect(file.contains("歌词文件") && !file.contains("服务"))
    }

    @Test func explicitRetryBypassesOnlyTheEarlierNotFoundResult() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-explicit-lyric-retry-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let transport = RecoveringLyricsTransport()
        await transport.connect(); await transport.setFound(false)
        let repository = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        let model = LyricAppModel(repository: repository, defaults: defaults)
        let value = pausedSong()
        model.receive(value)
        await model.lyricTask?.value
        #expect(model.document == nil && !model.isResolving && model.lyricFailure == nil)
        #expect(await transport.requests == 2)
        let selection = try #require(value.selection)
        await transport.setFound(true)
        guard case .notFound = try await repository.resolve(selection) else {
            Issue.record("Ordinary automatic lookup should still respect its negative cache"); return
        }
        #expect(await transport.requests == 2)

        model.retryLyrics()
        await model.lyricTask?.value
        #expect(await transport.requests == 3)
        #expect(model.currentCue?.text == "Recovered first line")
        model.retryLyrics()
        await model.lyricTask?.value
        #expect(await transport.requests == 3) // A positive cache is retained.

        let file = root.appendingPathComponent("user.lrc")
        try Data("[00:00.00]My saved local lyric".utf8).write(to: file)
        model.importLyrics(from: file, for: selection)
        await model.lyricTask?.value
        model.retryLyrics()
        await model.lyricTask?.value
        #expect(model.currentCue?.text == "My saved local lyric")
        #expect(await transport.requests == 3) // The saved user binding wins.
        model.receive(.empty)
    }

    @Test func failedNegativeIndexCommitDoesNotSuppressTheNextRealLookup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = RecoveringLyricsTransport()
        await transport.connect(); await transport.setFound(false)
        let store = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        let song = try #require(pausedSong().selection)
        // Open the store before injecting an unreplaceable index destination.
        _ = try await store.searchCandidates(for: song)
        let index = root.appendingPathComponent("index-v1.json")
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        guard case .notFound = try await store.resolve(song) else {
            Issue.record("An empty provider result must remain a miss"); return
        }
        try FileManager.default.removeItem(at: index)
        await transport.setFound(true)
        guard case .document = try await store.resolve(song) else {
            Issue.record("An uncommitted negative entry suppressed the recovered service"); return
        }
        await store.setOnlineEnabled(false)
        guard case .document = try await store.resolve(song) else {
            Issue.record("The recovered document was not saved"); return
        }
    }

    @Test func samePausedSongRecoversAfterNetworkReturnsWithoutManualReconnect() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-network-recovery-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let transport = RecoveringLyricsTransport()
        let repository = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        var uptime: TimeInterval = 0
        let model = LyricAppModel(repository: repository, defaults: defaults, lookupUptime: { uptime })
        let value = pausedSong()
        model.receive(value)
        await model.lyricTask?.value
        #expect(model.lyricFailure != nil && model.document == nil)
        #expect(await transport.requests == 1)

        // Player observations continue during an outage. They must not turn
        // one failed lookup into a request on every heartbeat.
        for instant in [1.0, 2.0, 4.9] { uptime = instant; model.receive(value) }
        #expect(await transport.requests == 1)
        uptime = 5; model.receive(value)
        await model.lyricTask?.value
        #expect(await transport.requests == 2)
        await transport.connect()
        uptime = 10; model.receive(value)
        #expect(await transport.requests == 2)
        uptime = 15; model.receive(value)
        await model.lyricTask?.value
        #expect(await transport.requests == 3)
        #expect(model.currentCue?.text == "Recovered first line")
        #expect(model.lyricFailure == nil && !model.isResolving)
        #expect(model.snapshot == value && model.playbackPositionMS == 4_000)

        uptime = 300; model.receive(value)
        await model.lyricTask?.value
        #expect(await transport.requests == 3)
        model.receive(.empty)
    }

    @Test(arguments: [false, true])
    func deferredLookupCannotOverrideAnImportOrSurviveTheSongEnding(importLocalLyrics: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-network-cancel-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let transport = RecoveringLyricsTransport()
        let repository = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        var uptime: TimeInterval = 0
        let model = LyricAppModel(repository: repository, defaults: defaults, lookupUptime: { uptime })
        let value = pausedSong()
        model.receive(value)
        await model.lyricTask?.value
        #expect(await transport.requests == 1)

        if importLocalLyrics {
            let file = root.appendingPathComponent("user.lrc")
            try Data("[00:00.00]User supplied lyric".utf8).write(to: file)
            model.importLyrics(from: file, for: try #require(value.selection))
            await model.lyricTask?.value
        } else { model.receive(.empty) }
        await transport.connect()
        uptime = 300
        model.receive(importLocalLyrics ? value : .empty)
        await model.lyricTask?.value
        #expect(await transport.requests == 1)
        if importLocalLyrics { #expect(model.currentCue?.text == "User supplied lyric") }
        else { #expect(model.document == nil && model.snapshot == .empty) }
        model.receive(.empty)
    }

    @Test func retriesRespectServerDelayAndNeverLoopOnPermanentContentFailures() {
        #expect(LyricAppModel.lyricRecoveryDelay(for: LyricDomain.SourceFailure.transportUnavailable, attempt: 0) == 5)
        #expect(LyricAppModel.lyricRecoveryDelay(for: LyricDomain.SourceFailure.transportUnavailable, attempt: 100) == 60)
        #expect(LyricAppModel.lyricRecoveryDelay(for: LyricDomain.SourceFailure.rateLimited(retryAfterSeconds: 120), attempt: 0) == 120)
        for failure in [LyricDomain.SourceFailure.notFound, .accessUnavailable, .unsupportedFormat,
                        .staleGeneration, .invalidDocument(reason: "fixture")] {
            #expect(LyricAppModel.lyricRecoveryDelay(for: failure, attempt: 0) == nil)
        }
        #expect(LyricAppModel.lyricRecoveryDelay(for: CancellationError(), attempt: 0) == nil)
    }

    @Test func lateEditionWithdrawsOnlyAutomaticLyricsAndPreservesOfflineChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-late-edition-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let transport = RecoveringLyricsTransport()
        await transport.connect()
        let repository = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        let model = LyricAppModel(repository: repository, defaults: defaults)
        let session = UUID()
        let original = pausedSong(session: session)
        let live = pausedSong(session: session, versions: ["Live"])
        model.receive(original)
        await model.lyricTask?.value
        let automatic = try #require(model.document)
        let selection = try #require(original.selection)
        let candidate = try #require(try await repository.searchCandidates(for: selection).first)
        await repository.setOnlineEnabled(false)
        model.receive(pausedSong(session: session, sparse: true))
        #expect(model.document?.id == automatic.id && !model.isResolving)
        model.receive(live)
        #expect(model.document == nil && model.currentCue == nil && model.playbackPositionMS == 4_000)
        await model.lyricTask?.value
        #expect(model.document == nil && !model.isResolving)
        model.choose(candidate)
        #expect(!model.isResolving)
        model.receive(original)
        await model.lyricTask?.value
        #expect(model.document?.id == automatic.id)

        // A manually chosen online version stays authoritative after a restart.
        try await repository.bind(automatic, to: selection.recording)
        model.receive(.empty)
        let reopened = LyricAppModel(repository: LyricRepository(storageURL: root, onlineEnabled: false), defaults: defaults)
        reopened.receive(original)
        await reopened.lyricTask?.value
        reopened.receive(live)
        #expect(reopened.document?.id == automatic.id && !reopened.isResolving)
        #expect(reopened.currentCue?.text == "Recovered first line")
        reopened.receive(.empty)
    }

    @Test func earlierEditionMissDoesNotSuppressACorrectedVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = RecoveringLyricsTransport()
        await transport.connect(); await transport.setFound(false)
        let store = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        let session = UUID()
        let live = try #require(pausedSong(session: session, versions: ["Live"]).selection)
        let studio = try #require(pausedSong(session: session).selection)
        guard case .notFound = try await store.resolve(live) else { Issue.record("Expected no lyrics"); return }
        await transport.setFound(true)
        guard case .notFound = try await store.resolve(live) else { Issue.record("Lost cached miss"); return }
        guard case .document = try await store.resolve(studio) else {
            Issue.record("The earlier live-version miss suppressed the corrected song"); return
        }
    }

    private func pausedSong(session: UUID = UUID(), versions: [String] = [], sparse: Bool = false) -> PlaybackSnapshot {
        let recording = LyricDomain.RecordingIdentity(fingerprint: "network-recovery:73", platformIDs: [], isrc: nil,
            title: sparse ? nil : "Network Recovery Fixture", artists: sparse ? [] : ["Fixture Artist"],
            album: sparse ? nil : "Fixture Album", durationMS: sparse ? nil : 180_000, versionTags: versions)
        let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: session, generation: 1, recording: recording)
        let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: 4_000,
            observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
            quality: .verifiedSourceAnchor, expectedErrorMS: 0)
        return .init(player: .appleMusic, selection: selection, anchor: anchor, state: .paused)
    }
}
