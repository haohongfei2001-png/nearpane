import AppKit
import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices
@testable import LyricPlayback
@testable import LyricUI

private actor ContentRecoveryTransport: LyricsHTTPTransport {
    private var revision = 1
    private var suspendNext = false
    private var suspended: CheckedContinuation<Void, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []

    func correctContent() { revision = 2 }
    func suspendNextRequest() { suspendNext = true }
    func waitUntilSuspended() async {
        if suspended != nil { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func resume() { suspended?.resume(); suspended = nil }

    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        if suspendNext {
            suspendNext = false
            await withCheckedContinuation { continuation in
                suspended = continuation
                observers.forEach { $0.resume() }; observers.removeAll()
            }
        }
        let record: [String: Any] = ["id": 41, "trackName": "Content Recovery Fixture",
            "artistName": "Fixture Artist", "albumName": "Fixture Album", "duration": 180.0,
            "instrumental": false,
            "syncedLyrics": "[00:00.00]Original fixture content revision \(revision)\n[00:05.00]Second authored fixture line"]
        let object: Any = request.url?.path == "/api/search" ? [record] : record
        return .init(status: 200, headers: ["content-type": "application/json"],
                     body: try JSONSerialization.data(withJSONObject: object))
    }
}

struct LyricContentRecoveryTests {
    @Test func failedBindingAndTimingWritesRetainTheSavedValuesUntilRetry() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = repository(root, transport: ContentRecoveryTransport(), online: false)
        let song = selection()
        let original = try await store.importLyrics(Data("[00:00.00]Original imported lyrics".utf8), format: .lrc, for: song)
        try await store.setAdvance(500, for: song.recording, document: original)
        let indexFile = root.appendingPathComponent("index-v1.json")
        let savedIndex = try Data(contentsOf: indexFile)
        try FileManager.default.removeItem(at: indexFile)
        try FileManager.default.createDirectory(at: indexFile, withIntermediateDirectories: false)
        let replacement = Data("[00:00.00]Replacement imported lyrics".utf8)
        await #expect(throws: (any Error).self) { _ = try await store.importLyrics(replacement, format: .lrc, for: song) }
        await #expect(throws: (any Error).self) { try await store.setAdvance(900, for: song.recording, document: original) }
        #expect(try await resolve(store, song).contentHash == original.contentHash)
        #expect(await store.adjustment(for: song.recording, document: original)?.userAdvanceMS == 500)
        try FileManager.default.removeItem(at: indexFile)
        try savedIndex.write(to: indexFile, options: .atomic)
        let revised = try await store.importLyrics(replacement, format: .lrc, for: song)
        try await store.setAdvance(900, for: song.recording, document: revised)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(reopened, song).contentHash == revised.contentHash)
        #expect(await reopened.adjustment(for: song.recording, document: revised)?.userAdvanceMS == 900)
    }

    @Test func failedIndexWritePreservesTheOldFormatAndTimingForIdenticalBytes() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = repository(root, transport: ContentRecoveryTransport(), online: false)
        let song = selection()
        let data = Data("[00:00.00]First\n[00:02.00]Second\n[00:06.00]Third".utf8)
        let original = try await store.importLyrics(data, format: .lrc, for: song)
        try await store.setAdvance(500, for: song.recording, document: original)
        let index = root.appendingPathComponent("index-v1.json")
        let committed = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        await #expect(throws: (any Error).self) { _ = try await store.importLyrics(data, format: .plainText, for: song) }
        #expect(try await resolve(store, song).originalFormat == .lrc)
        try FileManager.default.removeItem(at: index)
        try committed.write(to: index)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        let retained = try await resolve(reopened, song)
        #expect(retained.originalFormat == .lrc && retained.timingLevel == .line)
        #expect(await reopened.adjustment(for: song.recording, document: retained)?.userAdvanceMS == 500)
        let plain = try await reopened.importLyrics(data, format: .plainText, for: song)
        #expect(plain.timingLevel == .none)
        #expect(await reopened.adjustment(for: song.recording, document: plain) == nil)
        await #expect(throws: (any Error).self) { try await reopened.setAdvance(100, for: song.recording, document: plain) }
        let last = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(last, song).originalFormat == .plainText)
    }

    @Test func accessTimestampWriteFailureCannotDeleteAValidOfflineCopy() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = repository(root, transport: ContentRecoveryTransport())
        let song = selection()
        let document = try await resolve(store, song)
        await store.setOnlineEnabled(false)
        let index = root.appendingPathComponent("index-v1.json")
        let committed = try Data(contentsOf: index)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        #expect(try await resolve(store, song).contentHash == document.contentHash)
        try FileManager.default.removeItem(at: index)
        try committed.write(to: index)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(reopened, song).contentHash == document.contentHash)
    }

    @Test func failedAutomaticReplacementAndClearKeepTheCommittedOfflineSong() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ContentRecoveryTransport()
        let store = LyricRepository(storageURL: root,
            provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport),
            cachePolicy: .init(maximumEntries: 1))
        let first = selection("first"), second = selection("second")
        let original = try await resolve(store, first)
        let index = root.appendingPathComponent("index-v1.json")
        let automatic = root.appendingPathComponent("Automatic")
        let saved = try Data(contentsOf: index)
        let files = try FileManager.default.contentsOfDirectory(atPath: automatic.path)
        try #require(files.count == 1)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)

        await transport.correctContent()
        // The second network response is usable, but its failed index commit
        // must not evict the first or claim an offline copy for the second.
        let newer = try await resolve(store, second)
        #expect(newer.contentHash != original.contentHash)
        await store.setOnlineEnabled(false)
        try await expectMissing(store, second)
        #expect(try await resolve(store, first).contentHash == original.contentHash)
        await #expect(throws: (any Error).self) { try await store.clearCache() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: automatic.path) == files)
        try FileManager.default.removeItem(at: index)
        try saved.write(to: index)
        let reopened = repository(root, transport: transport, online: false)
        #expect(try await resolve(reopened, first).contentHash == original.contentHash)
        try await expectMissing(reopened, second)
        await store.setOnlineEnabled(true)
        #expect(try await resolve(store, second).contentHash == newer.contentHash)
        let finalStore = repository(root, transport: transport, online: false)
        try await expectMissing(finalStore, first)
        #expect(try await resolve(finalStore, second).contentHash == newer.contentHash)
        #expect(try FileManager.default.contentsOfDirectory(atPath: automatic.path).count == 1)
    }

    @Test func failedManualVersionBindingCannotReplaceTheAutomaticLyrics() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ContentRecoveryTransport()
        let store = repository(root, transport: transport)
        let song = selection()
        let original = try await resolve(store, song)
        await transport.correctContent()
        let choice = try #require(try await store.searchCandidates(for: song).first)
        let replacement = try await store.fetch(choice)
        #expect(replacement.contentHash != original.contentHash)
        let bindings = root.appendingPathComponent("Bindings")
        try FileManager.default.removeItem(at: bindings)
        try Data().write(to: bindings)
        await #expect(throws: (any Error).self) { try await store.bind(replacement, to: song.recording) }
        try FileManager.default.removeItem(at: bindings)
        let reopened = repository(root, transport: transport, online: false)
        #expect(try await resolve(reopened, song).contentHash == original.contentHash)
        try await store.bind(replacement, to: song.recording)
        let finalStore = repository(root, transport: transport, online: false)
        #expect(try await resolve(finalStore, song).contentHash == replacement.contentHash)
    }

    @Test func corruptTimingCannotBreakTheReaderOrTheNextAdjustment() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = repository(root, transport: ContentRecoveryTransport(), online: false)
        let song = selection()
        let document = try await store.importLyrics(Data("[00:02.00]My lyrics".utf8), format: .lrc, for: song)
        try await store.setAdvance(500, for: song.recording, document: document)
        let index = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        let offsets = try #require(json["adjustments"] as? [String: Any])
        let key = try #require(offsets.keys.first)
        json["adjustments"] = [key: Int64.max]
        try JSONSerialization.data(withJSONObject: json).write(to: index)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(reopened, song).id == document.id)
        #expect(await reopened.adjustment(for: song.recording, document: document) == nil)
        let other = selection("other")
        await #expect(throws: (any Error).self) {
            try await reopened.setAdvance(100, for: other.recording, document: document)
        }
        try await reopened.setAdvance(-10_000, for: song.recording, document: document)
        #expect(await reopened.adjustment(for: song.recording, document: document)?.userAdvanceMS == -10_000)
        try await reopened.setAdvance(0, for: song.recording, document: document)
        let restored = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(await restored.adjustment(for: song.recording, document: document) == nil)
        #expect(try await resolve(restored, song).id == document.id)
    }

    @Test func oldCountBoundariesKeepBindingsAndAdjustmentsReadableAfterRestart() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = repository(root, transport: ContentRecoveryTransport(), online: false)
        let song = selection()
        let data = Data("[00:00.00]First\n[00:02.00]Second".utf8)
        let original = try await store.importLyrics(data, format: .lrc, for: song)
        let index = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        var bindings = try #require(json["bindings"] as? [String: String])
        let file = try #require(bindings[song.recording.fingerprint])
        for n in 1..<10_000 { bindings["fixture-\(n)"] = file }
        json["bindings"] = bindings
        json["adjustments"] = Dictionary(uniqueKeysWithValues: (0..<20_000).map { ("fixture-\($0)", 100) })
        try JSONSerialization.data(withJSONObject: json).write(to: index)
        let boundary = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(boundary, song).contentHash == original.contentHash)
        let second = selection("other")
        _ = try await boundary.importLyrics(data, format: .lrc, for: second)
        try await boundary.setAdvance(300, for: song.recording, document: original)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(reopened, song).contentHash == original.contentHash)
        #expect(try await resolve(reopened, second).originalFormat == .lrc)
        #expect(await reopened.adjustment(for: song.recording, document: original)?.userAdvanceMS == 300)
        try await reopened.setAdvance(400, for: song.recording, document: original)
        let last = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(await last.adjustment(for: song.recording, document: original)?.userAdvanceMS == 400)
    }

    @Test func exceedingTheByteLimitRejectsOnlyTheNewChange() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = repository(root, transport: ContentRecoveryTransport(), online: false)
        let song = selection()
        let data = Data("[00:00.00]Original".utf8)
        let original = try await store.importLyrics(data, format: .lrc, for: song)
        let index = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        var bindings = try #require(json["bindings"] as? [String: String])
        let file = try #require(bindings[song.recording.fingerprint])
        bindings[""] = file
        json["bindings"] = bindings
        let maximum = 4 * 1024 * 1024
        let padding = maximum - (try JSONSerialization.data(withJSONObject: json)).count
        bindings.removeValue(forKey: "")
        bindings[String(repeating: "x", count: padding)] = file
        json["bindings"] = bindings
        let committed = try JSONSerialization.data(withJSONObject: json)
        try #require(committed.count == maximum)
        try committed.write(to: index)
        let boundary = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(boundary, song).contentHash == original.contentHash)
        do {
            try await boundary.setAdvance(600, for: song.recording, document: original)
            Issue.record("An oversized index was reported saved")
        } catch LyricRepositoryError.indexFull {}
        #expect(try Data(contentsOf: index) == committed)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        #expect(try await resolve(reopened, song).contentHash == original.contentHash)
        #expect(await reopened.adjustment(for: song.recording, document: original) == nil)
    }

    @Test func blockedAutomaticDirectoryDoesNotBlockColdBindingsOrIndependentLyrics() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = repository(root, transport: ContentRecoveryTransport(), online: false)
        let song = selection()
        let original = try await initial.importLyrics(Data("[00:00.00]Authored local cue".utf8), format: .lrc, for: song)
        try await initial.setAdvance(500, for: song.recording, document: original)
        let automatic = root.appendingPathComponent("Automatic")
        try FileManager.default.removeItem(at: automatic)
        let marker = Data("Synthetic blocked cache directory".utf8)
        try marker.write(to: automatic)
        let cold = repository(root, transport: ContentRecoveryTransport())
        let retained = try await resolve(cold, song)
        #expect(retained.contentHash == original.contentHash)
        try await cold.setAdvance(700, for: song.recording, document: retained)
        let onlineSong = selection("another-online-song")
        let online = try await resolve(cold, onlineSong)
        #expect(online.timingLevel == .line)
        let second = selection("another-local-song")
        let local = try await cold.importLyrics(Data("[00:02.00]Independent authored cue".utf8), format: .lrc, for: second)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        let recovered = try await resolve(reopened, second)
        #expect(recovered.contentHash == local.contentHash)
        let adjustment = await reopened.adjustment(for: song.recording, document: original)
        #expect(adjustment?.userAdvanceMS == 700)
        try await expectMissing(reopened, onlineSong)
        #expect(try Data(contentsOf: automatic) == marker)
    }

    @Test func malformedOptionalCacheEntriesCannotInvalidateGoodCacheOrUserChoices() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = repository(root, transport: ContentRecoveryTransport())
        let cachedSong = selection("valid-cache")
        let cached = try await resolve(initial, cachedSong)
        let boundSong = selection("user-bound")
        let bound = try await initial.importLyrics(Data("[00:02.00]繁體自創詞句".utf8), format: .lrc, for: boundSong)
        try await initial.setAdvance(600, for: boundSong.recording, document: bound)
        let indexURL = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        var automatic = try #require(json["automatic"] as? [String: Any])
        let good = try #require(automatic[cachedSong.recording.fingerprint] as? [String: Any])
        var invalid = good
        invalid["bytes"] = -1
        automatic["invalid-byte-count"] = invalid
        automatic["invalid-shape"] = ["bytes": "incorrect"]
        json["automatic"] = automatic
        json["notFoundUntil"] = ["malformed": "unknown-date"]
        let bindings = try #require(json["bindings"] as? [String: String])
        let boundFile = try #require(bindings[boundSong.recording.fingerprint])
        // Even an unexpected name also referenced by a user binding is not
        // an orphan that the automatic cleanup may delete.
        let sharedName = root.appendingPathComponent("Automatic").appendingPathComponent(boundFile)
        let source = root.appendingPathComponent("Bindings").appendingPathComponent(boundFile)
        try FileManager.default.copyItem(at: source, to: sharedName)
        try JSONSerialization.data(withJSONObject: json).write(to: indexURL)
        let cold = repository(root, transport: ContentRecoveryTransport(), online: false)
        let cachedAgain = try await resolve(cold, cachedSong)
        let boundAgain = try await resolve(cold, boundSong)
        #expect(cachedAgain.contentHash == cached.contentHash)
        #expect(boundAgain.contentHash == bound.contentHash)
        #expect(boundAgain.lanes == bound.lanes)
        let offset = await cold.adjustment(for: boundSong.recording, document: boundAgain)
        #expect(offset?.userAdvanceMS == 600)
        #expect(try Data(contentsOf: sharedName) == Data(contentsOf: source))
        let repaired = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        let repairedAutomatic = try #require(repaired["automatic"] as? [String: Any])
        #expect(Set(repairedAutomatic.keys) == [cachedSong.recording.fingerprint])
        #expect(repaired["bindings"] as? [String: String] == bindings)
        try await cold.clearCache()
        #expect(FileManager.default.fileExists(atPath: sharedName.path))
    }

    @Test(arguments: ["version", "bindings"])
    func invalidUserOwnedIndexIsNeverReplacedByARecoverableCache(_ field: String) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = repository(root, transport: ContentRecoveryTransport(), online: false)
        let song = selection()
        _ = try await initial.importLyrics(Data("[00:02.00]Original authored cue".utf8), format: .lrc, for: song)
        let index = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        json[field] = field == "version" ? 999 as Any : ["wrong-shape"] as Any
        let damaged = try JSONSerialization.data(withJSONObject: json)
        try damaged.write(to: index)
        let cold = repository(root, transport: ContentRecoveryTransport())
        await #expect(throws: LyricRepositoryError.self) { _ = try await cold.resolve(song) }
        await #expect(throws: LyricRepositoryError.self) {
            _ = try await cold.importLyrics(Data("[00:02.00]New authored cue".utf8), format: .lrc, for: song)
        }
        #expect(try Data(contentsOf: index) == damaged)
    }

    @Test func readOnlyIndexKeepsOfflineLyricsAndRejectsOnlyUnsavedTimingChange() async throws {
        let root = temporaryRoot()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        let initial = repository(root, transport: ContentRecoveryTransport())
        let cachedSong = selection("offline-cache")
        let cached = try await resolve(initial, cachedSong)
        let boundSong = selection("user-binding")
        let original = try await initial.importLyrics(Data("[00:02.00]Authored protected cue".utf8), format: .lrc, for: boundSong)
        try await initial.setAdvance(500, for: boundSong.recording, document: original)
        let index = root.appendingPathComponent("index-v1.json")
        let saved = try Data(contentsOf: index)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        let cold = repository(root, transport: ContentRecoveryTransport(), online: false)
        let recovered = try await resolve(cold, boundSong)
        let cachedAgain = try await resolve(cold, cachedSong)
        #expect(recovered.contentHash == original.contentHash)
        #expect(cachedAgain.contentHash == cached.contentHash)
        await #expect(throws: LyricRepositoryError.self) {
            try await cold.setAdvance(900, for: boundSong.recording, document: original)
        }
        let adjustment = await cold.adjustment(for: boundSong.recording, document: recovered)
        #expect(adjustment?.userAdvanceMS == 500)
        #expect(try Data(contentsOf: index) == saved)
    }

    @Test func lateAutomaticLookupCannotReplaceExplicitImport() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ContentRecoveryTransport()
        let store = repository(root, transport: transport)
        let song = selection()
        await transport.suspendNextRequest()
        let pending = Task { try await store.resolve(song) }
        await transport.waitUntilSuspended()
        let imported = try await store.importLyrics(Data("[00:02.00]Authored explicit cue".utf8), format: .lrc, for: song)
        await transport.resume()
        await #expect(throws: LyricDomain.SourceFailure.self) { _ = try await pending.value }
        let cold = repository(root, transport: transport, online: false)
        let retained = try await resolve(cold, song)
        #expect(retained.contentHash == imported.contentHash)
    }

    @Test func explicitTimingSaveReclaimsOnlyOptionalCacheSpaceAtTheByteLimit() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = repository(root, transport: ContentRecoveryTransport())
        let cachedSong = selection("automatic")
        _ = try await resolve(initial, cachedSong)
        let boundSong = selection("owned")
        let original = try await initial.importLyrics(Data("[00:02.00]Original authored cue".utf8), format: .lrc, for: boundSong)
        let index = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        var bindings = try #require(json["bindings"] as? [String: String])
        let file = try #require(bindings[boundSong.recording.fingerprint])
        bindings[""] = file
        json["bindings"] = bindings
        let maximum = 4 * 1024 * 1024
        let padding = maximum - (try JSONSerialization.data(withJSONObject: json)).count
        bindings.removeValue(forKey: "")
        bindings[String(repeating: "x", count: padding)] = file
        json["bindings"] = bindings
        let committed = try JSONSerialization.data(withJSONObject: json)
        try #require(committed.count == maximum)
        try committed.write(to: index)
        let cold = repository(root, transport: ContentRecoveryTransport(), online: false)
        let recovered = try await resolve(cold, boundSong)
        #expect(recovered.contentHash == original.contentHash)
        try await cold.setAdvance(600, for: boundSong.recording, document: recovered)
        let updated = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        #expect(updated["bindings"] as? [String: String] == bindings)
        #expect((updated["automatic"] as? [String: Any])?.isEmpty == true)
        let reopened = repository(root, transport: ContentRecoveryTransport(), online: false)
        let retained = try await resolve(reopened, boundSong)
        #expect(retained.contentHash == original.contentHash)
        let offset = await reopened.adjustment(for: boundSong.recording, document: retained)
        #expect(offset?.userAdvanceMS == 600)
        try await expectMissing(reopened, cachedSong)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Automatic").path).isEmpty)
    }

    private func recording(_ fingerprint: String = "test-player:content-41") -> LyricDomain.RecordingIdentity {
        .init(fingerprint: fingerprint, platformIDs: [], isrc: nil, title: "Content Recovery Fixture",
              artists: ["Fixture Artist"], album: "Fixture Album", durationMS: 180_000, versionTags: [])
    }
    private func selection(_ fingerprint: String = "test-player:content-41") -> LyricDomain.Selection {
        .init(playerBundleID: PlayerID.appleMusic.bundleID, sessionID: UUID(), generation: 1,
              recording: recording(fingerprint))
    }
    private func repository(_ root: URL, transport: ContentRecoveryTransport,
                            online: Bool = true) -> LyricRepository {
        .init(storageURL: root, onlineEnabled: online,
              provider: .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport))
    }
    private func resolve(_ repository: LyricRepository, _ selection: LyricDomain.Selection) async throws -> LyricDomain.Document {
        guard case .document(let document) = try await repository.resolve(selection) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return document
    }
    private func expectMissing(_ repository: LyricRepository, _ selection: LyricDomain.Selection) async throws {
        guard case .notFound = try await repository.resolve(selection) else {
            Issue.record("Rejected lyrics reappeared"); return
        }
    }
    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-lyric-content-" + UUID().uuidString)
    }

    @Test func rejectionSurvivesRestartAndCacheClearWithoutDeletingSavedFilesOrOffsets() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ContentRecoveryTransport()
        let store = repository(root, transport: transport)
        let song = selection()
        let original = try await resolve(store, song)
        try await store.bind(original, to: song.recording)
        try await store.setAdvance(500, for: song.recording, document: original)
        let bindings = root.appendingPathComponent("Bindings")
        let savedFiles = try FileManager.default.contentsOfDirectory(atPath: bindings.path)
        #expect(savedFiles.count == 1)

        try await store.reject(original, for: song.recording)
        try await store.clearCache()
        let restored = repository(root, transport: transport, online: false)
        try await expectMissing(restored, song)
        #expect(try FileManager.default.contentsOfDirectory(atPath: bindings.path) == savedFiles)
        #expect(await restored.adjustment(for: song.recording, document: original)?.userAdvanceMS == 500)
        await restored.setOnlineEnabled(true)
        try await expectMissing(restored, song)
        #expect(try await restored.searchCandidates(for: song).isEmpty)

        // Rejection belongs to the recording, not every song or player that
        // happens to have been matched to the same provider record.
        let otherSong = selection("another-player:content-41")
        #expect(try await resolve(restored, otherSong).contentHash == original.contentHash)
    }

    @Test func correctedPayloadAtTheSameSourceIDCanBeChosenAndImportedLyricsRemainAvailable() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ContentRecoveryTransport()
        let store = repository(root, transport: transport)
        let song = selection()
        let original = try await resolve(store, song)
        try await store.reject(original, for: song.recording)
        await transport.correctContent()
        let candidates = try await store.searchCandidates(for: song)
        let candidate = try #require(candidates.first)
        #expect(candidate.providerRecordID == original.source.providerRecordID)
        let corrected = try await store.fetch(candidate)
        #expect(corrected.contentHash != original.contentHash)
        try await store.bind(corrected, to: song.recording)
        #expect(try await resolve(store, song).contentHash == corrected.contentHash)

        let imported = try await store.importLyrics(Data("[00:00.00]A user supplied fixture".utf8), format: .lrc, for: song)
        try await store.clearCache()
        let restored = repository(root, transport: transport, online: false)
        #expect(try await resolve(restored, song).contentHash == imported.contentHash)
        #expect(!LyricContentPolicy.rejects(imported))
    }

    @Test func rejectionInvalidatesAnAlreadySuspendedAutomaticLookup() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ContentRecoveryTransport()
        let store = repository(root, transport: transport)
        let song = selection()
        let original = try await resolve(store, song)
        try await store.clearCache()
        await transport.suspendNextRequest()
        let pending = Task { try await store.resolve(song) }
        await transport.waitUntilSuspended()
        try await store.reject(original, for: song.recording)
        await transport.resume()
        await #expect(throws: (any Error).self) { _ = try await pending.value }
        await store.setOnlineEnabled(false)
        try await expectMissing(store, song)
    }

    @Test func knownWrongBodiesAreQuarantinedWithoutBanningCorrectedRevisionsOrLocalImports() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let document = try await resolve(repository(root, transport: ContentRecoveryTransport()), selection())
        func version(provider: String, id: String, hash: String) -> LyricDomain.Document {
            .init(id: document.id, schemaVersion: 1, contentHash: hash, recording: document.recording,
                source: .init(providerID: provider, providerRecordID: id, sourceURL: nil,
                              fetchedAt: Date(), revisionOrETag: nil, contributorCredit: nil, rights: document.source.rights),
                originalFormat: document.originalFormat, timingLevel: document.timingLevel,
                sourceTiming: document.sourceTiming, lanes: document.lanes, instrumental: false,
                matchedRecording: document.matchedRecording)
        }
        let known = "1a1e9582dea796caea064c5228a81fdbe3ad3b7af05bb49198dcd7f8d0ce2319"
        #expect(LyricContentPolicy.rejects(version(provider: "lrclib", id: "10481852", hash: known)))
        #expect(!LyricContentPolicy.rejects(version(provider: "lrclib", id: "10481852", hash: document.contentHash)))
        #expect(!LyricContentPolicy.rejects(version(provider: "lrclib", id: "41", hash: known)))
        #expect(!LyricContentPolicy.rejects(version(provider: "local", id: "10481852", hash: known)))
        let source = version(provider: "lrclib", id: "10481852", hash: known)
        let store = repository(root, transport: ContentRecoveryTransport())
        await #expect(throws: (any Error).self) { try await store.bind(source, to: source.recording) }
    }

    @Test @MainActor func aMenuOpenAcrossTrackAndVersionChangesCannotRejectTheNewSong() async throws {
        _ = NSApplication.shared
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "nearpane-lyric-menu-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let transport = ContentRecoveryTransport()
        let store = repository(root, transport: transport)
        let model = LyricAppModel(repository: store, defaults: defaults)
        let coordinator = LyricSongMenu.Coordinator(model: model, allowsManagement: false)
        func invokeReject(_ menu: NSMenu) throws {
            let item = try #require(menu.items.first { ($0.representedObject as? String) == "reject" })
            let action = try #require(item.action)
            try #require(item.isEnabled)
            let sent = NSApp.sendAction(action, to: item.target, from: item)
            #expect(sent)
        }
        let first = selection("first"), second = selection("second")
        model.receive(.init(player: .appleMusic, selection: first, anchor: nil, state: .paused))
        await model.lyricTask?.value
        let oldMenu = coordinator.makeMenu()
        model.receive(.init(player: .appleMusic, selection: second, anchor: nil, state: .paused))
        await model.lyricTask?.value
        let secondID = try #require(model.document?.id)
        try invokeReject(oldMenu)
        #expect(model.document?.id == secondID && !model.hasRejectedLyrics)

        let previousVersionMenu = coordinator.makeMenu()
        await transport.correctContent()
        let candidate = try #require(try await store.searchCandidates(for: second).first)
        model.choose(candidate)
        await model.lyricTask?.value
        let replacement = try #require(model.document?.id)
        try #require(replacement != secondID)
        #expect(model.isChosen(candidate))
        try invokeReject(previousVersionMenu)
        #expect(model.document?.id == replacement && !model.hasRejectedLyrics)
        try invokeReject(coordinator.makeMenu())
        await model.lyricTask?.value
        #expect(model.document == nil && model.hasRejectedLyrics)
        model.receive(.empty)
    }

    @Test @MainActor func aFailedDismissalIsRetryableAndNeverPresentedAsDurable() async throws {
        let root = temporaryRoot()
        let suite = "nearpane-lyric-dismiss-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let store = repository(root, transport: ContentRecoveryTransport())
        let model = LyricAppModel(repository: store, defaults: defaults)
        model.receive(.init(player: .appleMusic, selection: selection(), anchor: nil, state: .playing))
        await model.lyricTask?.value
        try #require(model.canRejectCurrentLyrics)
        let index = root.appendingPathComponent("index-v1.json")
        let backup = root.appendingPathComponent("preserved-index")
        let fm = FileManager.default
        if fm.fileExists(atPath: index.path) { try fm.moveItem(at: index, to: backup) }
        try fm.createDirectory(at: index, withIntermediateDirectories: true)
        try Data([0]).write(to: index.appendingPathComponent("block"))
        model.rejectCurrentLyrics()
        await model.lyricTask?.value
        #expect(model.rejectedSaveFailed && !model.hasRejectedLyrics && model.document == nil)
        try fm.removeItem(at: index)
        if fm.fileExists(atPath: backup.path) { try fm.moveItem(at: backup, to: index) }
        model.rejectCurrentLyrics()
        await model.lyricTask?.value
        #expect(model.hasRejectedLyrics && !model.rejectedSaveFailed && !model.savingRejection)
        model.receive(.empty)
        #expect(!model.hasRejectedLyrics && !model.rejectedSaveFailed)
    }

    @Test @MainActor func dismissingWrongLyricsImmediatelyPreservesPausedSongAndPlaybackSurface() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "nearpane-lyric-content-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = repository(root, transport: ContentRecoveryTransport())
        let model = LyricAppModel(repository: store, defaults: defaults)
        let song = selection()
        let anchor = LyricDomain.PlaybackAnchor(selection: song, positionMS: 3_000, observedAt: PlaybackClock.now(),
            playbackRate: 0, state: .paused, quality: .verifiedSourceAnchor, expectedErrorMS: 0)
        model.receive(.init(player: .appleMusic, selection: song, anchor: anchor, state: .paused))
        await model.lyricTask?.value
        #expect(model.currentCue != nil && model.canRejectCurrentLyrics)
        let before = model.snapshot
        model.rejectCurrentLyrics()
        #expect(model.document == nil && model.currentCue == nil)
        #expect(model.panelContent == .compact)
        #expect(model.snapshot.selection == before.selection && model.snapshot.state == .paused)
        #expect(model.playbackPositionMS == 3_000 && model.hasRejectedLyrics)
        await model.lyricTask?.value
        model.retryLyrics()
        await model.lyricTask?.value
        #expect(model.document == nil && model.snapshot.selection == song)
        #expect(model.snapshot.player == .appleMusic && model.panelContent == .compact)
        model.receive(.empty)
        #expect(!model.hasRejectedLyrics && model.snapshot.selection == nil)
    }
}
