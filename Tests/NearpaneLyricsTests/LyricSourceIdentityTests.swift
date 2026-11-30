import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

private actor IdentityLyricsTransport: LyricsHTTPTransport {
    private var title = "Fixture Song"
    private var artist = "Fixture Artist"
    private var count = 0
    func change(title: String, artist: String = "Fixture Artist") { self.title = title; self.artist = artist }
    func requests() -> Int { count }
    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        count += 1
        let record: [String: Any] = ["id": 41, "trackName": title, "artistName": artist,
            "albumName": "Fixture Album", "duration": 180.0, "instrumental": false,
            "syncedLyrics": "[00:00.00]A deliberately authored fixture line\n[00:04.00]A second fixture line"]
        let object: Any = request.url?.path == "/api/search" ? [record] : record
        return .init(status: 200, headers: ["content-type": "application/json"],
                     body: try JSONSerialization.data(withJSONObject: object))
    }
}

struct LyricSourceIdentityTests {
    private func recording(_ title: String = "Fixture Song", fingerprint: String = "test-player:41") -> LyricDomain.RecordingIdentity {
        .init(fingerprint: fingerprint, platformIDs: [], isrc: nil, title: title,
              artists: ["Fixture Artist"], album: "Fixture Album", durationMS: 180_000, versionTags: [])
    }
    private func selection(_ identity: LyricDomain.RecordingIdentity, session: UUID = UUID(), generation: UInt64 = 1) -> LyricDomain.Selection {
        .init(playerBundleID: "test.lyric.identity", sessionID: session, generation: generation, recording: identity)
    }
    private func provider(_ transport: IdentityLyricsTransport) -> LRCLIBProvider {
        .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport)
    }
    private func resolved(_ repository: LyricRepository, _ selection: LyricDomain.Selection) async throws -> LyricDomain.Document {
        guard case .document(let document) = try await repository.resolve(selection) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return document
    }

    @Test func sourceIdentitySurvivesFetchSerializationAndLegacyDocumentsStillDecode() async throws {
        let source = provider(IdentityLyricsTransport())
        let request = LyricDomain.Request(requestID: UUID(), selection: selection(recording()))
        let candidate = try #require(try await source.exact(request))
        let document = try await source.fetch(candidate)
        #expect(document.recording.fingerprint == request.selection.recording.fingerprint)
        #expect(document.matchedRecording?.title == "Fixture Song")
        #expect(document.matchedRecording?.platformIDs.contains { $0.namespace == "lrclib" && $0.value == "41" } == true)
        let encoded = try JSONEncoder().encode(document)
        #expect(try JSONDecoder().decode(LyricDomain.Document.self, from: encoded) == document)
        var legacy = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "matchedRecording")
        let restored = try JSONDecoder().decode(LyricDomain.Document.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(restored.matchedRecording == nil && restored.lanes == document.lanes)
    }

    @Test func sameProviderIDCannotHideAChangedRecordingBetweenSearchAndFetch() async throws {
        let transport = IdentityLyricsTransport()
        let service = provider(transport)
        let candidate = try #require(try await service.exact(.init(requestID: UUID(), selection: selection(recording()))))
        await service.clearMemoryCache()
        await transport.change(title: "Unrelated Recording", artist: "Different Artist")
        await #expect(throws: (any Error).self) { _ = try await service.fetch(candidate) }
    }

    @Test func automaticCacheRechecksCurrentMetadataButExplicitBindingsSurviveCacheClear() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-lyric-identity-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = IdentityLyricsTransport()
        let repository = LyricRepository(storageURL: root, provider: provider(transport))
        let session = UUID()
        let original = selection(recording(), session: session)
        let document = try await resolved(repository, original)
        await repository.setOnlineEnabled(false)
        #expect(try await resolved(repository, original).contentHash == document.contentHash)
        let enriched = selection(recording("Different Song"), session: session)
        guard case .notFound = try await repository.resolve(enriched) else {
            Issue.record("An automatic cache was reused for contradictory current metadata"); return
        }
        #expect(await transport.requests() == 1)
        try await repository.bind(document, to: original.recording)
        try await repository.clearCache()
        #expect(try await resolved(repository, original).contentHash == document.contentHash)
        #expect(try await resolved(repository, original).matchedRecording == document.matchedRecording)
    }
}
