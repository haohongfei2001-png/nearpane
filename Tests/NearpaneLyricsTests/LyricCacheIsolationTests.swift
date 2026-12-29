import Foundation
import Testing
import LyricCore
import LyricServices

struct LyricCacheIsolationTests {
    private let song = LyricDomain.Selection(playerBundleID: "test.player", sessionID: UUID(), generation: 1,
        recording: .init(fingerprint: "cache-isolation", platformIDs: [], isrc: nil, title: "Cache Isolation Fixture",
                         artists: ["Fixture Artist"], album: "Fixture Album", durationMS: 180_000, versionTags: []))

    private struct FixtureTransport: LyricsHTTPTransport {
        func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
            let row: [String: Any] = ["id": 41, "trackName": "Cache Isolation Fixture", "artistName": "Fixture Artist",
                "albumName": "Fixture Album", "duration": 180.0, "instrumental": false,
                "syncedLyrics": "[00:00.00]Fixture line one\n[00:03.00]Fixture line two"]
            let object: Any = request.url?.path == "/api/search" ? [row] : row
            return .init(status: 200, headers: ["content-type": "application/json"],
                         body: try JSONSerialization.data(withJSONObject: object))
        }
    }

    @Test func rejectingAnAutomaticVersionCannotDeleteItsSeparatelySavedBinding() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = LyricRepository(storageURL: root, provider: .init(transport: FixtureTransport()))
        guard case .document(let document) = try await store.resolve(song) else {
            Issue.record("Missing automatic fixture")
            return
        }
        try await store.bind(document, to: song.recording)
        try await store.setAdvance(300, for: song.recording, document: document)
        let bindings = root.appendingPathComponent("Bindings")
        let saved = try #require(fm.contentsOfDirectory(at: bindings, includingPropertiesForKeys: nil).first)
        let bytes = try Data(contentsOf: saved)
        let automatic = root.appendingPathComponent("Automatic")
        try #require(fm.fileExists(atPath: automatic.appendingPathComponent(saved.lastPathComponent).path))
        try fm.moveItem(at: automatic, to: root.appendingPathComponent("Original"))
        try fm.createSymbolicLink(at: automatic, withDestinationURL: bindings)
        try await store.reject(document, for: song.recording)
        #expect((try? Data(contentsOf: saved)) == bytes)
        await #expect(throws: LyricRepositoryError.storageUnavailable) { try await store.clearCache() }
        try fm.removeItem(at: automatic)
        try await store.clearCache()
        let reopened = LyricRepository(storageURL: root, onlineEnabled: false)
        guard case .notFound = try await reopened.resolve(song) else {
            Issue.record("Restored a rejected version")
            return
        }
        #expect(await reopened.adjustment(for: song.recording, document: document)?.userAdvanceMS == 300)
        #expect((try? Data(contentsOf: saved)) == bytes)
    }

    @Test func repeatedOnlineChoiceAndClearingNamesakeCachePreserveOneBinding() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = LyricRepository(storageURL: root, provider: .init(transport: FixtureTransport()))
        guard case .document(let document) = try await store.resolve(song) else {
            Issue.record("Missing automatic fixture")
            return
        }
        let saved = root.appendingPathComponent("Bindings")
        let automatic = root.appendingPathComponent("Automatic")
        for _ in 0..<12 { try await store.bind(document, to: song.recording) }
        try await store.setAdvance(300, for: song.recording, document: document)
        let files = try fm.contentsOfDirectory(atPath: saved.path)
        try #require(files.count == 1)
        let original = try Data(contentsOf: saved.appendingPathComponent(files[0]))
        #expect(fm.fileExists(atPath: automatic.appendingPathComponent(files[0]).path))
        try await store.clearCache()
        #expect(!fm.fileExists(atPath: automatic.appendingPathComponent(files[0]).path))
        let reopened = LyricRepository(storageURL: root, onlineEnabled: false)
        try await reopened.bind(document, to: song.recording)
        #expect(try fm.contentsOfDirectory(atPath: saved.path) == files)
        #expect(try Data(contentsOf: saved.appendingPathComponent(files[0])) == original)
        #expect(await reopened.adjustment(for: song.recording, document: document)?.userAdvanceMS == 300)
    }

    @Test func redirectedCacheDoesNotPublishAutomaticLyricsAsUserFiles() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let bindings = root.appendingPathComponent("Bindings")
        try fm.createDirectory(at: bindings, withIntermediateDirectories: true)
        let automatic = root.appendingPathComponent("Automatic")
        try fm.createSymbolicLink(at: automatic, withDestinationURL: bindings)
        let store = LyricRepository(storageURL: root, provider: .init(transport: FixtureTransport()))
        guard case .document = try await store.resolve(song) else {
            Issue.record("An unavailable cache blocked a valid response")
            return
        }
        #expect(try fm.contentsOfDirectory(atPath: bindings.path).isEmpty)
        try fm.removeItem(at: automatic)
        guard case .document = try await store.resolve(song) else {
            Issue.record("Cache repair failed")
            return
        }
        #expect(try fm.contentsOfDirectory(atPath: automatic.path).count == 1)
        #expect(try fm.contentsOfDirectory(atPath: bindings.path).isEmpty)
    }

    @Test(arguments: [true, false])
    func anEnvelopeNameDoesNotAuthorizeRecursiveDeletion(coldStart: Bool) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = LyricRepository(storageURL: root, provider: .init(transport: FixtureTransport()))
        _ = try await store.resolve(song)
        let automatic = root.appendingPathComponent("Automatic")
        let cached = try #require(fm.contentsOfDirectory(at: automatic, includingPropertiesForKeys: nil).first)
        let directory = automatic.appendingPathComponent(String(repeating: "a", count: 64) + ".json")
        let note = directory.appendingPathComponent("saved.txt")
        let bytes = Data("Saved separately".utf8)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        try bytes.write(to: note)
        if coldStart {
            // Simulate an unindexed body left behind by interrupted publication.
            try fm.removeItem(at: root.appendingPathComponent("index-v1.json"))
            _ = try await LyricRepository(storageURL: root, onlineEnabled: false).resolve(song)
        } else {
            try await store.clearCache()
        }
        #expect((try? Data(contentsOf: note)) == bytes)
        #expect(!fm.fileExists(atPath: cached.path))
    }
}
