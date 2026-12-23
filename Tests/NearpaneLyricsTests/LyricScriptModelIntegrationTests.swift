import Foundation
import Testing
import LyricCore
import LyricServices
import LyricPlayback
@testable import LyricUI

@MainActor
struct LyricScriptModelIntegrationTests {
    @Test func newerSettingsRetainKnownPlayerWithoutReplacingTheOriginal() throws {
        let suite = "lyrics-newer-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let key = "LyricTile.settings.v1"
        let bytes = Data(#"{"preferredPlayer":"netease","onlineLyrics":true,"largeText":true,"future":1}"#.utf8)
        defaults.set(bytes, forKey: key)
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        #expect(model.settings.sessionOnly && model.settings.player == .netease)
        #expect(model.settings.largeText && !model.settings.onlineLyrics && !model.settings.requiresPlayerChoice)
        model.selectPlayer(.qqMusic)
        model.settings.largeText = false
        #expect(model.settings.player == .qqMusic && model.settings.sessionOnly)
        #expect(defaults.data(forKey: key) == bytes)
        let reopened = LyricSettings.load(from: defaults)
        #expect(reopened.player == .netease && reopened.largeText && !reopened.onlineLyrics)
        for raw in ["{", #"{"version":2}"#, #"{"preferredPlayer":"unknown"}"#] {
            defaults.set(Data(raw.utf8), forKey: key)
            let waiting = LyricAppModel(storageURL: root, defaults: defaults)
            #expect(waiting.settings.requiresPlayerChoice && !waiting.settings.onlineLyrics)
            waiting.selectPlayer(nil)
            #expect(!waiting.settings.requiresPlayerChoice && waiting.settings.player == nil)
        }
    }

    @Test func oldSettingsAdoptSimplifiedWithoutResettingOtherPreferences() throws {
        let suite = "nearpane-script-settings-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var legacy = LyricSettings()
        legacy.largeText = true
        legacy.onlineLyrics = false
        legacy.showTranslation = true
        legacy.preferredPlayer = PlayerID.appleMusic.rawValue
        legacy.save(to: defaults)
        var migrated = LyricSettings.load(from: defaults)
        #expect(migrated.chineseScript == .simplified)
        #expect(migrated.largeText && migrated.showTranslation && !migrated.onlineLyrics)
        #expect(migrated.preferredPlayer == legacy.preferredPlayer)
        migrated.chineseScript = .original
        migrated.save(to: defaults)
        #expect(LyricSettings.load(from: defaults).chineseScript == .original)
    }

    #if DEBUG
    @Test func changingScriptRebuildsReaderButPreservesTheActualDocumentAndTiming() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-script-model-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let recording = LyricDomain.RecordingIdentity(fingerprint: "test:script", platformIDs: [], isrc: nil,
            title: "Synthetic recording", artists: ["Test Artist"], album: nil, durationMS: 180_000, versionTags: [])
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .userProvidedUnverified, contentEvidenceURL: nil, reviewedAt: Date(),
            evidenceRevision: nil, territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: nil)
        let source = LyricDomain.SourceProvenance(providerID: "local", providerRecordID: nil, sourceURL: nil,
            fetchedAt: Date(), revisionOrETag: nil, contributorCredit: nil, rights: rights)
        let raw = "[00:01.00]我在遙遠的地方等待著你\n[00:05.00]聽見這座城市的聲音"
        let document = try LyricParser().parse(Data(raw.utf8), format: .lrc, recording: recording, source: source)
        model.installVerificationSnapshot(.empty, document: document)
        #expect(model.settings.chineseScript == .simplified)
        #expect(model.leadCues.map(\.text) == ["我在遥远的地方等待着你", "听见这座城市的声音"])
        let firstID = try #require(model.displayDocumentID)
        let originalTiming = model.leadCues.map(\.sourceStartMS)
        model.settings.chineseScript = .original
        #expect(model.leadCues.map(\.text) == ["我在遙遠的地方等待著你", "聽見這座城市的聲音"])
        #expect(model.displayDocumentID != firstID)
        #expect(model.leadCues.map(\.sourceStartMS) == originalTiming)
        #expect(model.document == document)
        let secondID = model.displayDocumentID
        model.settings.chineseScript = .original
        #expect(model.displayDocumentID == secondID)
    }
    #endif
}
