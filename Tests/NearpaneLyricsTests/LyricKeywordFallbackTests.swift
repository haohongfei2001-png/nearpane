import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

/// Synthetic catalogue data. These tests exercise the documented q search
/// through the same transport, identity checks, and cache as normal playback.
private actor KeywordFallbackTransport: LyricsHTTPTransport {
    enum Mode: Sendable, Equatable { case found, missing, rateLimited }
    let mode: Mode
    let title: String
    let artist: String
    let successfulKeyword: String
    private var calls: [String] = []
    init(mode: Mode, title: String, artist: String, successfulKeyword: String) {
        self.mode = mode; self.title = title; self.artist = artist
        self.successfulKeyword = successfulKeyword
    }
    func observedQueries() -> [String] { calls }

    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let path = request.url?.path ?? ""
        let queriedTitle = parts?.queryItems?.first(where: { $0.name == "track_name" })?.value ?? ""
        let queriedArtist = parts?.queryItems?.first(where: { $0.name == "artist_name" })?.value ?? ""
        let keyword = parts?.queryItems?.first(where: { $0.name == "q" })?.value
        calls.append(path + "|" + (keyword.map { "q:" + $0 + "|" } ?? "") + queriedTitle + "|" + queriedArtist)
        func record(_ id: Int, title: String, artist: String, duration: Double = 180.0,
                    lyric: String = "[00:00.00]An invented lyric fixture") -> [String: Any] {
            ["id": id, "trackName": title, "artistName": artist, "albumName": "Fixture Album",
             "duration": duration, "instrumental": false, "syncedLyrics": lyric]
        }
        func response(_ status: Int, _ value: Any) throws -> LyricsHTTPResponse {
            .init(status: status, headers: ["content-type": "application/json"],
                  body: try JSONSerialization.data(withJSONObject: value))
        }
        guard path == "/api/search" else { return try response(404, [:]) }
        guard let keyword else { return try response(200, []) }
        if mode == .rateLimited {
            return .init(status: 429, headers: ["retry-after": "30"], body: Data())
        }
        var results = [
            record(101, title: title, artist: "Unrelated Artist"),
            record(102, title: "Unrelated Song", artist: artist),
            record(103, title: title + " (Live)", artist: artist),
            record(104, title: title, artist: artist, duration: 192),
            record(105, title: title, artist: artist, lyric: " ")
        ]
        if mode == .found && keyword == successfulKeyword {
            results.append(record(106, title: title, artist: artist))
        }
        return try response(200, results)
    }
}

struct LyricKeywordFallbackTests {
    private func selection(title: String, artist: String) -> LyricDomain.Selection {
        let identity = LyricDomain.RecordingIdentity(fingerprint: "synthetic:keyword-fallback", platformIDs: [],
            isrc: nil, title: title, artists: [artist], album: "Fixture Album", durationMS: 180_000, versionTags: [])
        return .init(playerBundleID: "test.keyword", sessionID: UUID(), generation: 1, recording: identity)
    }
    private func repository(_ transport: KeywordFallbackTransport, _ root: URL) -> LyricRepository {
        .init(storageURL: root, provider: .init(configuration: .init(minimumRequestIntervalMS: 0),
                                                 transport: transport))
    }

    @Test func englishJointCreditKeywordUsesPrimaryArtistAfterStructuredMisses() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = KeywordFallbackTransport(mode: .found, title: "Fixture Song", artist: "Fixture Artist",
            successfulKeyword: "Fixture Song Fixture Artist")
        let store = repository(transport, root)
        let song = selection(title: "Fixture Song", artist: "Fixture Artist feat. Guest")
        guard case .document(let document) = try await store.resolve(song) else {
            Issue.record("Documented keyword fallback lost an unambiguous English lyric"); return
        }
        #expect(document.source.providerRecordID == "106")
        #expect(document.timingLevel == .line)
        let calls = await transport.observedQueries()
        #expect(calls == ["/api/get|Fixture Song|Fixture Artist feat. Guest",
            "/api/search|Fixture Song|Fixture Artist feat. Guest", "/api/search|Fixture Song|Fixture Artist",
            "/api/search|Fixture Song|", "/api/search|q:Fixture Song Fixture Artist||"])
        await store.setOnlineEnabled(false)
        guard case .document(let cached) = try await store.resolve(song) else {
            Issue.record("Keyword fallback did not preserve the normal offline cache"); return
        }
        #expect(cached.contentHash == document.contentHash)
        #expect(await transport.observedQueries() == calls)
    }

    @Test(arguments: [true, false])
    func chineseKeywordFallbackIsBoundedAndNeverAcceptsConflictingRecordings(found: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = KeywordFallbackTransport(mode: found ? .found : .missing,
            title: "風雨歸途", artist: "陳青", successfulKeyword: "風雨歸途 陳青")
        let store = repository(transport, root)
        let song = selection(title: "风雨归途", artist: "陈青")
        let result = try await store.resolve(song)
        if found {
            guard case .document(let document) = result else {
                Issue.record("Alternate-script keyword lookup lost the correct Chinese lyric"); return
            }
            #expect(document.source.providerRecordID == "106")
        } else {
            guard case .notFound = result else {
                Issue.record("A wrong artist, lyric, title, version, or recording length escaped keyword validation"); return
            }
        }
        let calls = await transport.observedQueries()
        #expect(calls == ["/api/get|风雨归途|陈青",
            "/api/search|风雨归途|陈青", "/api/search|風雨歸途|陳青",
            "/api/search|风雨归途|", "/api/search|風雨歸途|",
            "/api/search|q:风雨归途 陈青||", "/api/search|q:風雨歸途 陳青||"])
        _ = try await store.resolve(song)
        #expect(await transport.observedQueries() == calls)
    }

    @Test func keywordRateLimitStopsFurtherVariants() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = KeywordFallbackTransport(mode: .rateLimited,
            title: "風雨歸途", artist: "陳青", successfulKeyword: "")
        let store = repository(transport, root)
        do {
            _ = try await store.resolve(selection(title: "风雨归途", artist: "陈青"))
            Issue.record("Rate limiting must surface rather than looping on the next keyword")
        } catch LyricDomain.SourceFailure.rateLimited(let delay) {
            #expect(delay >= 30)
        }
        let calls = await transport.observedQueries()
        #expect(calls.count == 6)
        #expect(calls.last == "/api/search|q:风雨归途 陈青||")
    }
}
