import Foundation
import Testing
import LyricCore
import LyricServices

/// Synthetic catalogue contents only. No network, player or real song lyrics.
private actor UnusablePayloadTransport: LyricsHTTPTransport {
    enum Mode: Sendable, Equatable {
        case exactBody, alternateScript, duplicate, onlyBadSearch, emptySearch, plainFallback
        case transportFailure, cancelled
    }
    let mode: Mode
    private var corrected = false
    private var calls: [String] = []
    init(_ mode: Mode) { self.mode = mode }
    func correctSource() { corrected = true }
    func observedQueries() -> [String] { calls }

    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let path = request.url?.path ?? ""
        let title = components?.queryItems?.first(where: { $0.name == "track_name" })?.value ?? ""
        calls.append("\(path)|\(title)")
        if mode == .transportFailure { throw URLError(.notConnectedToInternet) }
        if mode == .cancelled { throw CancellationError() }

        func record(_ id: Int, valid: Bool) -> [String: Any] {
            let chinese = mode == .alternateScript
            return ["id": id, "trackName": chinese ? "遠方的樣本" : "Synthetic Sample",
                    "artistName": chinese ? "測試歌手" : "Fixture Artist", "albumName": "Fixture Album",
                    "duration": 180.0, "instrumental": false,
                    "syncedLyrics": valid ? "[00:00.00]An authored fixture line\n[00:04.00]Another fixture line"
                        : "[ar:Fixture]\n[offset:not-an-integer]\n[00:00.00]Unusable fixture"]
        }
        func response(_ status: Int, _ value: Any) throws -> LyricsHTTPResponse {
            .init(status: status, headers: ["content-type": "application/json"],
                  body: try JSONSerialization.data(withJSONObject: value))
        }
        if corrected {
            let value: Any = path == "/api/search" ? [record(2, valid: true)] : record(2, valid: true)
            return try response(200, value)
        }
        if path == "/api/get" {
            switch mode {
            case .alternateScript, .duplicate, .onlyBadSearch: return try response(404, [:])
            case .plainFallback:
                var value = record(1, valid: false)
                value["plainLyrics"] = "A complete readable fixture\nA second untimed fixture line"
                return try response(200, value)
            default: return try response(200, record(1, valid: false))
            }
        }
        guard path == "/api/search" else { return try response(404, [:]) }
        switch mode {
        case .exactBody: return try response(200, [record(2, valid: true)])
        case .alternateScript:
            return try response(200, title == "遠方的樣本" ? [record(2, valid: true)] : [record(1, valid: false)])
        case .duplicate: return try response(200, [record(1, valid: false), record(2, valid: true)])
        case .onlyBadSearch: return try response(200, [record(1, valid: false)])
        default: return try response(200, [])
        }
    }
}

struct LyricUnusablePayloadFallbackTests {
    private func song(chinese: Bool = false) -> LyricDomain.Selection {
        .init(playerBundleID: "test.lyric.unusable", sessionID: UUID(), generation: 1,
              recording: .init(fingerprint: "synthetic:unusable-payload", platformIDs: [], isrc: nil,
                  title: chinese ? "远方的样本" : "Synthetic Sample",
                  artists: [chinese ? "测试歌手" : "Fixture Artist"], album: "Fixture Album",
                  durationMS: 180_000, versionTags: []))
    }
    private func repository(_ root: URL, transport: UnusablePayloadTransport) -> LyricRepository {
        .init(storageURL: root, provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
    }
    private func document(_ store: LyricRepository, _ selection: LyricDomain.Selection) async throws -> LyricDomain.Document {
        guard case .document(let document) = try await store.resolve(selection) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return document
    }

    @Test func malformedExactPayloadDoesNotHideAUsableEnglishSearchResult() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = UnusablePayloadTransport(.exactBody)
        let store = repository(root, transport: transport)
        let selection = song()
        let result = try await document(store, selection)
        #expect(result.source.providerRecordID == "2" && result.timingLevel == .line)
        #expect(result.lanes.first?.cues.first?.text == "An authored fixture line")
        let calls = await transport.observedQueries()
        #expect(calls == ["/api/get|Synthetic Sample", "/api/search|Synthetic Sample"])
        await store.setOnlineEnabled(false)
        #expect(try await document(store, selection).contentHash == result.contentHash)
        #expect(await transport.observedQueries() == calls)
    }

    @Test func malformedStrongMatchCannotStopTheAlternateChineseScriptQuery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = UnusablePayloadTransport(.alternateScript)
        let result = try await document(repository(root, transport: transport), song(chinese: true))
        #expect(result.source.providerRecordID == "2")
        #expect(result.matchedRecording?.title == "遠方的樣本")
        #expect(await transport.observedQueries() == ["/api/get|远方的样本", "/api/search|远方的样本", "/api/search|遠方的樣本"])
    }

    @Test func malformedDuplicateDoesNotForceAnUnnecessaryVersionChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = UnusablePayloadTransport(.duplicate)
        let store = repository(root, transport: transport)
        let selection = song()
        #expect(try await document(store, selection).source.providerRecordID == "2")
        let choices = try await store.searchCandidates(for: selection)
        #expect(choices.map(\.providerRecordID) == ["2"])
    }

    @Test(arguments: [false, true])
    func unusableOnlyResponsesRemainServiceErrorsAndDoNotPersistAMiss(badSearch: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = UnusablePayloadTransport(badSearch ? .onlyBadSearch : .emptySearch)
        let store = repository(root, transport: transport)
        let selection = song()
        do {
            _ = try await store.resolve(selection)
            Issue.record("Unusable source content was reported as a successful lookup or a true miss")
        } catch LyricDomain.SourceFailure.invalidServiceResponse { /* Expected source diagnosis. */ }
        let before = await transport.observedQueries().count
        await transport.correctSource()
        // A cold repository must reach the corrected source immediately;
        // neither a five-minute negative cache nor a permanent rejection applies.
        let reopened = repository(root, transport: transport)
        #expect(try await document(reopened, selection).source.providerRecordID == "2")
        #expect(await transport.observedQueries().count == before + 1)
    }

    @Test func validPlainLyricsStillWinWhenTheirSyncedEncodingIsMalformed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = UnusablePayloadTransport(.plainFallback)
        let result = try await document(repository(root, transport: transport), song())
        #expect(result.source.providerRecordID == "1" && result.timingLevel == .none)
        #expect(result.lanes.first?.cues.first?.text == "A complete readable fixture")
        #expect(await transport.observedQueries().count == 1)
    }

    @Test(arguments: [false, true])
    func cancellationAndTransportFailureDoNotStartFallbackRequests(cancelled: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = UnusablePayloadTransport(cancelled ? .cancelled : .transportFailure)
        do {
            _ = try await repository(root, transport: transport).resolve(song())
            Issue.record("A stopped or failed request was reported as a successful lookup")
        } catch is CancellationError { #expect(cancelled) }
        catch LyricDomain.SourceFailure.transportUnavailable { #expect(!cancelled) }
        #expect(await transport.observedQueries().count == 1)
    }
}
