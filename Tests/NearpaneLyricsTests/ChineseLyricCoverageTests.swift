import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

/// Synthetic catalogue fixtures only: no real song lyrics or network calls.
private actor ChineseCoverageTransport: LyricsHTTPTransport {
    enum Mode: Sendable { case alternateScript, titleOnly, uniqueAlbum, identicalPayload, ambiguousAlbum }
    let mode: Mode
    private var calls: [String] = []
    init(_ mode: Mode) { self.mode = mode }

    func observedQueries() -> [String] { calls }

    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let title = components?.queryItems?.first(where: { $0.name == "track_name" })?.value ?? ""
        let artist = components?.queryItems?.first(where: { $0.name == "artist_name" })?.value ?? ""
        let path = request.url?.path ?? ""
        calls.append("\(path)|\(title)|\(artist)")
        func record(_ id: Int, artist: String = "陳青、林白", album: String = "歸途",
                    lyric: String = "[00:00.00]测试文字\n[00:04.00]第二句测试文字") -> [String: Any] {
            ["id": id, "trackName": "風雨歸途", "artistName": artist, "albumName": album,
             "duration": 180.0, "instrumental": false, "syncedLyrics": lyric]
        }
        func response(_ status: Int, _ value: Any) throws -> LyricsHTTPResponse {
            .init(status: status, headers: ["content-type": "application/json"],
                  body: try JSONSerialization.data(withJSONObject: value))
        }
        if path == "/api/get" {
            // A successful catalogue response with no lyric payload must not
            // block a later search result which actually contains the words.
            return try response(200, record(1, lyric: "  "))
        }
        guard path == "/api/search" else { return try response(404, [:]) }
        switch mode {
        case .alternateScript:
            return try response(200, title == "風雨歸途" && artist == "陳青" ? [record(2)] : [])
        case .titleOnly:
            return try response(200, artist.isEmpty ?
                [record(3, artist: "別的歌手"), record(4, lyric: ""), record(2)] : [])
        case .uniqueAlbum:
            return try response(200, [record(2), record(5, album: "其他专辑")])
        case .identicalPayload:
            return try response(200, [record(2), record(5)])
        case .ambiguousAlbum:
            return try response(200, [record(2), record(5, lyric: "[00:00.00]不同版本的测试文字")])
        }
    }
}

struct ChineseLyricCoverageTests {
    private func recording(_ title: String = "风雨归途", artists: [String] = ["陈青", "林白"],
                           album: String = "归途", duration: Int64 = 180_000) -> LyricDomain.RecordingIdentity {
        .init(fingerprint: "synthetic:chinese-coverage", platformIDs: [], isrc: nil, title: title,
              artists: artists, album: album, durationMS: duration, versionTags: [])
    }
    @Test func guestCreditRequiresMatchingGuestOrIndependentAlbumAndTime() {
        let matcher = LyricMatcher()
        let player = recording("珊瑚海 (feat. 梁心頤)", artists: ["周杰倫"])
        func accepts(_ names: [String], _ album: String = "归途", _ title: String = "珊瑚海") -> Bool {
            matcher.mayAutomaticallyAccept(matcher.evidence(for: recording(title, artists: names, album: album), against: player))
        }
        #expect(accepts(["周杰伦", "梁心颐"]))
        #expect(accepts(["Jay Chou"]))
        #expect(!accepts(["周杰伦", "另一位"]))
        #expect(!accepts(["周杰伦"], "其他专辑"))
        #expect(!accepts(["周杰伦"], "归途", "珊瑚海 (Live)"))
        #expect(!accepts(["周杰伦"], "归途", "珊瑚海 (feat. 其他人)"))
        #expect(LyricMatcher.verifiedArtistQuery("JOLIN蔡依林") == "蔡依林")
        #expect(LyricMatcher.verifiedArtistQuery("JOLIN") == nil)
    }

    private func selection() -> LyricDomain.Selection {
        .init(playerBundleID: "test.lyric.chinese", sessionID: UUID(), generation: 1, recording: recording())
    }
    private func repository(_ transport: ChineseCoverageTransport, root: URL) -> LyricRepository {
        .init(storageURL: root, provider: .init(configuration: .init(minimumRequestIntervalMS: 0),
                                                 transport: transport))
    }
    private func expectDocument(_ repository: LyricRepository, _ selection: LyricDomain.Selection) async throws {
        guard case .document(let document) = try await repository.resolve(selection) else {
            Issue.record("An available, strongly matched lyric was not shown automatically"); return
        }
        #expect(document.source.providerRecordID == "2")
        #expect(document.matchedRecording?.title == "風雨歸途")
        #expect(document.timingLevel == .line)
    }

    @Test func simplifiedTraditionalAndExplicitArtistListAreEquivalentButConflictsAreNot() {
        let matcher = LyricMatcher()
        let good = recording("風雨歸途", artists: ["陳青、林白"], album: "歸途")
        #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: good, against: recording())))
        for bad in [recording("風雨歸途", artists: ["林白、陳青"]),
                    recording("風雨歸途（現場版）", artists: ["陳青、林白"]),
                    recording("風雨歸途", artists: ["別人"]),
                    recording("風雨歸途", artists: ["陳青、林白"], duration: 190_000)] {
            #expect(!matcher.mayAutomaticallyAccept(matcher.evidence(for: bad, against: recording())))
        }
    }

    @Test func triesAlternateChineseScriptOnlyAfterPrimaryMissAndCachesSuccessfulLyrics() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ChineseCoverageTransport(.alternateScript)
        let store = repository(transport, root: root)
        let song = selection()
        try await expectDocument(store, song)
        let queries = await transport.observedQueries()
        #expect(queries == ["/api/get|风雨归途|陈青", "/api/search|风雨归途|陈青", "/api/search|風雨歸途|陳青"])
        await store.setOnlineEnabled(false)
        try await expectDocument(store, song)
        #expect(await transport.observedQueries() == queries)
    }

    @Test func titleOnlyFallbackDiscardsWrongArtistsAndBlankPayloads() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ChineseCoverageTransport(.titleOnly)
        try await expectDocument(repository(transport, root: root), selection())
        let queries = await transport.observedQueries()
        #expect(queries.last == "/api/search|风雨归途|")
        #expect(queries.count == 4)
    }

    @Test func duplicateRecordsWithIdenticalPayloadDoNotRequireManualChoice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ChineseCoverageTransport(.identicalPayload)
        let store = repository(transport, root: root)
        guard case .document(let document) = try await store.resolve(selection()) else {
            Issue.record("Identical payloads should not look like unavailable lyrics"); return
        }
        #expect(["2", "5"].contains(document.source.providerRecordID ?? ""))
        #expect(document.timingLevel == .line)
        #expect(await transport.observedQueries().count == 2)
    }

    @Test func aUniqueMatchingAlbumResolvesAutomaticallyButTrueAmbiguityStaysManual() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let unique = ChineseCoverageTransport(.uniqueAlbum)
        try await expectDocument(repository(unique, root: root.appendingPathComponent("unique")), selection())
        #expect(await unique.observedQueries().count == 2)
        let ambiguous = ChineseCoverageTransport(.ambiguousAlbum)
        let store = repository(ambiguous, root: root.appendingPathComponent("ambiguous"))
        guard case .candidates(let choices) = try await store.resolve(selection()) else {
            Issue.record("Two indistinguishable recordings must remain an explicit choice"); return
        }
        #expect(choices.count == 2)
    }
}
