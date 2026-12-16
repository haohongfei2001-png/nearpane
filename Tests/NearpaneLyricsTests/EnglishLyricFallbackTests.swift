import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

private actor EnglishFallbackTransport: LyricsHTTPTransport {
    var queries: [String] = []
    let primaryOnly: Bool
    init(primaryOnly: Bool) { self.primaryOnly = primaryOnly }
    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let artist = parts?.queryItems?.first(where: { $0.name == "artist_name" })?.value ?? ""
        let path = request.url?.path ?? ""
        queries.append(path + "|" + artist)
        func record(_ id: Int, artist: String) -> [String: Any] {
            ["id": id, "trackName": "Fixture Song", "artistName": artist, "albumName": "Fixture Album",
             "duration": 180.0, "instrumental": false, "syncedLyrics": "[00:00.00]An invented test line"]
        }
        if path == "/api/get" {
            return .init(status: 404, headers: ["content-type": "application/json"], body: Data("{}".utf8))
        }
        let available = primaryOnly ? artist == "Fixture Artist" : artist.isEmpty
        let records = available ? [record(7, artist: "Other Artist"), record(8, artist: "Fixture Artist")] : []
        return .init(status: 200, headers: ["content-type": "application/json"], body: try JSONSerialization.data(withJSONObject: records))
    }
}
struct EnglishLyricFallbackTests {
    @Test(arguments: [true, false])
    func failedArtistIndexDoesNotPreventStrongEnglishMatch(primaryOnly: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = EnglishFallbackTransport(primaryOnly: primaryOnly)
        let store = LyricRepository(storageURL: root, provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
        let artist = primaryOnly ? "Fixture Artist feat. Guest" : "Fixture Artist"
        let identity = LyricDomain.RecordingIdentity(fingerprint: "test:english", platformIDs: [], isrc: nil,
            title: "Fixture Song", artists: [artist], album: "Fixture Album", durationMS: 180_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: "test.english", sessionID: UUID(), generation: 1, recording: identity)
        guard case .document(let document) = try await store.resolve(selection) else {
            Issue.record("An available English lyric was lost by metadata lookup"); return
        }
        #expect(document.source.providerRecordID == "8")
        #expect(document.lanes[0].cues[0].text == "An invented test line")
        let queries = await transport.queries
        #expect(queries == ["/api/get|" + artist, "/api/search|" + artist,
                            "/api/search|" + (primaryOnly ? "Fixture Artist" : "")])
    }
}
