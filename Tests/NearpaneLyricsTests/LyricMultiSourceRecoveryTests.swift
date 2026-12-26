import Foundation
import Testing
@testable import LyricCore
@testable import LyricPlayback
@testable import LyricServices
@testable import LyricUI

/// Authored catalogue fixtures only. This suite never contacts a lyric service.
actor MultisourceFixtureProvider: ManagedLyricSource {
    enum Response: String, Sendable {
        case available, miss, transportFailure, invalidResponse, rateLimited, longRateLimited, accessUnavailable
        case unreadableFetch, changedFetchMetadata
    }
    enum Metadata: String, Sendable {
        case matching, otherArtist, liveEdition, incompatibleDuration
    }

    nonisolated let providerID: String
    nonisolated let cacheIdentity: String
    nonisolated let raw: Data
    private let instrumental: Bool
    private let format: LyricDomain.Format
    private let album: String
    private var response: Response
    private let metadata: Metadata
    private var calls: [String] = []
    private var pauseNext = false
    private var paused: CheckedContinuation<Void, Never>?
    private var observers: [CheckedContinuation<Void, Never>] = []

    init(_ providerID: String, response: Response = .available, metadata: Metadata = .matching,
         format: LyricDomain.Format = .lrc, album: String = "Fixture Album", instrumental: Bool = false, text: String = "[00:00.00]我們一起走過安靜的街道\n[00:05.00]這是自己寫下的測試歌詞\n[00:10.00]遠方的燈光還在等待\n[00:15.00]願每一次相遇都留下溫暖") {
        self.providerID = providerID
        self.cacheIdentity = providerID + ":fixture-v1"
        self.response = response
        self.metadata = metadata
        self.raw = Data(text.utf8)
        self.format = format
        self.instrumental = instrumental
        self.album = album
    }

    func setResponse(_ value: Response) { response = value }
    func lookupCalls() -> [String] { calls }
    func suspendNextLookup() { pauseNext = true }
    func hasSuspendedLookup() -> Bool { paused != nil }
    func waitUntilSuspended() async {
        if paused != nil { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func resumeLookup() {
        pauseNext = false
        paused?.resume()
        paused = nil
    }

    func descriptor() -> LyricDomain.ProviderDescriptor {
        .init(providerID: providerID, displayName: providerID, codeLicenseSPDX: nil,
              rights: rights, releaseDisposition: .approvedPublicDefault)
    }
    private var rights: LyricDomain.RightsEvidence {
        .init(apiAccess: .localFile, apiEvidenceURL: nil, contentRights: .userProvidedUnverified,
              contentEvidenceURL: nil, reviewedAt: Date(timeIntervalSince1970: 0),
              evidenceRevision: "authored-test-fixture", territories: [], expiry: nil,
              cacheMaxAgeSeconds: nil, attributionText: "Authored test fixture")
    }
    private func beforeLookup(_ method: String) async throws {
        calls.append(method)
        if pauseNext {
            pauseNext = false
            await withCheckedContinuation { continuation in
                paused = continuation
                let waiting = observers
                observers.removeAll()
                waiting.forEach { $0.resume() }
            }
        }
        try Task.checkCancellation()
        switch response {
        case .transportFailure: throw LyricDomain.SourceFailure.transportUnavailable
        case .invalidResponse: throw LyricDomain.SourceFailure.invalidServiceResponse
        case .rateLimited: throw LyricDomain.SourceFailure.rateLimited(retryAfterSeconds: 30)
        case .longRateLimited: throw LyricDomain.SourceFailure.rateLimited(retryAfterSeconds: 600)
        case .accessUnavailable: throw LyricDomain.SourceFailure.accessUnavailable
        default: break
        }
    }

    private func recording(changed: Bool = false) -> LyricDomain.RecordingIdentity {
        .init(fingerprint: providerID + ":1", platformIDs: [.init(namespace: providerID, value: "1")],
              isrc: nil, title: metadata == .liveEdition ? "Synthetic Multisource Song (Live)" : "Synthetic Multisource Song",
              artists: [changed || metadata == .otherArtist ? "Other Fixture Artist" : "Fixture Artist"],
              album: album, durationMS: metadata == .incompatibleDuration ? 240_000 : 180_000,
              versionTags: [])
    }
    private func candidate(_ request: LyricDomain.Request) -> LyricDomain.Candidate {
        let identity = recording()
        return .init(request: request, providerID: providerID, providerRecordID: "1", recording: identity,
                     evidence: LyricMatcher().evidence(for: identity, against: request.selection.recording),
                     availableTiming: instrumental || format == .plainText ? .none : .line)
    }
    private func document(for request: LyricDomain.Request, changed: Bool = false) throws -> LyricDomain.Document {
        let source = LyricDomain.SourceProvenance(providerID: providerID, providerRecordID: "1",
            sourceURL: nil, fetchedAt: Date(), revisionOrETag: nil, contributorCredit: nil, rights: rights)
        let parsed = try LyricParser().parse(raw, format: format, recording: request.selection.recording, source: source)
        return .init(id: parsed.id, schemaVersion: parsed.schemaVersion, contentHash: parsed.contentHash,
                     recording: parsed.recording, source: source, originalFormat: parsed.originalFormat,
                     timingLevel: instrumental ? .none : parsed.timingLevel, sourceTiming: parsed.sourceTiming,
                     lanes: instrumental ? [] : parsed.lanes, instrumental: instrumental || parsed.instrumental,
                     matchedRecording: recording(changed: changed))
    }
    private func excluded(_ exclusions: Set<LyricContentRejection>) -> Bool {
        exclusions.contains(.init(providerID: providerID, recordID: "1", contentHash: ContentDigest.sha256(raw)))
    }
    func exact(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Candidate? {
        try await beforeLookup("exact")
        return response == .miss || excluded(excluding) ? nil : candidate(request)
    }
    func search(_ request: LyricDomain.Request) async throws -> [LyricDomain.Candidate] {
        try await search(request, excluding: [])
    }
    func search(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> [LyricDomain.Candidate] {
        try await beforeLookup("search")
        return response == .miss || excluded(excluding) ? [] : [candidate(request)]
    }
    func fetch(_ candidate: LyricDomain.Candidate) async throws -> LyricDomain.Document {
        try await fetch(candidate, excluding: [])
    }
    func fetch(_ candidate: LyricDomain.Candidate, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Document {
        try await beforeLookup("fetch")
        guard candidate.providerID == providerID else { throw LyricDomain.SourceFailure.invalidServiceResponse }
        if response == .unreadableFetch { throw LyricDomain.SourceFailure.invalidServiceResponse }
        let document = try document(for: candidate.request, changed: response == .changedFetchMetadata)
        if LyricContentPolicy.rejects(document, excluding: excluding) { throw LyricContentError.rejected }
        return document
    }
    func equivalentAutomaticCandidate(_ candidates: [LyricDomain.Candidate]) -> LyricDomain.Candidate? { nil }
    func rawPayload(contentHash: String) -> RawLyricPayload? {
        contentHash == ContentDigest.sha256(raw) ? .init(format: format, bytes: raw) : nil
    }
    func clearMemoryCache() {}
}

struct LyricMultiSourceRecoveryTests {
    @Test @MainActor func repeatedBilingualImportsRetainOneReadableVerifiedBinding() async throws {
        let root = temporaryRoot()
        let suite = "nearpane-lyric-binding-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let song = selection()
        let store = LyricRepository(storageURL: root, onlineEnabled: false)
        let bytes = Data("[00:01.00]Alpha【样本甲】\n[00:01.00]Beta【样本乙】\n[00:02.00]Gamma".utf8)
        let original = try await store.importLyrics(bytes, format: .lrcx, for: song)
        for _ in 0..<11 {
            let next = try await store.importLyrics(bytes, format: .lrcx, for: song)
            #expect(next.id == original.id)
        }
        for invalid in ["[00:00.00][tr:zh]附属内容", "[00:01.00]【仅有译文】"] {
            do {
                _ = try await store.importLyrics(Data(invalid.utf8), format: .lrcx, for: song)
                Issue.record("Accepted lyrics with no readable primary line")
            } catch is LyricDomain.SourceFailure {}
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Bindings").path)
        #expect(files.filter { $0.hasSuffix(".json") }.count == 1)
        let reopened = LyricRepository(storageURL: root, onlineEnabled: false)
        let value = try await resolved(reopened, song)
        #expect(value.id == original.id)
        let model = LyricAppModel(repository: reopened, defaults: defaults)
        model.receive(.init(player: .appleMusic, selection: song, anchor: nil, state: .paused))
        await model.lyricTask?.value
        model.settings.showTranslation = true
        try #require(model.leadCues.count == 3)
        #expect(model.readingText(for: model.leadCues[0]) == "Alpha\n样本甲")
        #expect(model.readingText(for: model.leadCues[1]) == "Beta\n样本乙")
        #expect(model.readingText(for: model.leadCues[2]) == "Gamma")
        model.settings.showTranslation = false
        #expect(model.readingText(for: model.leadCues[1]) == "Beta")
    }

    @Test @MainActor func twoPanelsReleaseOnlyTheirOwnInteraction() throws {
        let suite = "nearpane-lyric-panels-" + UUID().uuidString, root = temporaryRoot()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let model = LyricAppModel(repository: LyricRepository(storageURL: root, onlineEnabled: false), defaults: defaults)
        let one = UUID(), two = UUID()
        model.trackInteraction(true, on: one)
        model.trackInteraction(true, on: two)
        model.trackInteraction(false, on: one)
        model.trackInteraction(false, on: one)
        #expect(model.panelInteractionActive)
        model.trackInteraction(false, on: two)
        #expect(!model.panelInteractionActive)
        model.trackInteraction(true, on: one)
        model.retirePanelInteractions()
        #expect(!model.panelInteractionActive)
        model.presentation = .candidates
        model.presentation = nil
        #expect(!model.hasCandidateChoices && !model.isSearchingCandidates)
    }

    @Test @MainActor
    func missingLegacyFieldsDoNotOptBackInOnTrackChangeOrRelaunch() async throws {
        let root = temporaryRoot()
        let suite = "nearpane-lyric-offline-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let key = "LyricTile.settings.v1"
        #expect(LyricSettings.load(from: defaults).onlineLyrics)
        var original = LyricSettings()
        original.onlineLyrics = false
        original.largeText = true
        original.showTranslation = true
        let encoded = try JSONEncoder().encode(original)
        for field in ["onlineLyrics", "coordinateTiles", "showInFullScreen", "hideWhenIdle"] {
            var fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            fields.removeValue(forKey: field)
            let bytes = try JSONSerialization.data(withJSONObject: fields)
            defaults.set(bytes, forKey: key)
            let loaded = LyricSettings.load(from: defaults)
            #expect(loaded.largeText && loaded.showTranslation && !loaded.onlineLyrics)
            #expect(defaults.data(forKey: key) == bytes)
        }
        let source = MultisourceFixtureProvider("fixture.optout")
        for _ in 0..<2 {
            let setting = LyricSettings.load(from: defaults)
            let repository = LyricRepository(storageURL: root, onlineEnabled: setting.onlineLyrics, sources: [source])
            let model = LyricAppModel(repository: repository, defaults: defaults)
            defer { model.receive(.empty) }
            for generation in 1...2 {
                let song = selection(generation: UInt64(generation), title: "Track \(generation)")
                let anchor = LyricDomain.PlaybackAnchor(selection: song, positionMS: 500,
                    observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
                    quality: .verifiedSourceAnchor, expectedErrorMS: 0)
                model.receive(.init(player: .appleMusic, selection: song, anchor: anchor, state: .paused))
                await model.lyricTask?.value
                #expect(model.snapshot.selection == song)
                model.settings.largeText.toggle()
                #expect(!LyricSettings.load(from: defaults).onlineLyrics)
            }
        }
        #expect(await source.lookupCalls().isEmpty)
        let mixed = Data(#"{"onlineLyrics":false,"largeText":true,"hideWhenIdle":"invalid"}"#.utf8)
        defaults.set(mixed, forKey: key)
        let valid = LyricSettings.load(from: defaults)
        #expect(!valid.onlineLyrics && valid.largeText)
        defaults.set(Data(#"{"onlineLyrics":true,"largeText":true}"#.utf8), forKey: key)
        #expect(LyricSettings.load(from: defaults).onlineLyrics)
        for raw in ["{", "[]", #"{"version":2,"onlineLyrics":true}"#] {
            let data = Data(raw.utf8)
            defaults.set(data, forKey: key)
            var settings = LyricSettings.load(from: defaults)
            #expect(!settings.onlineLyrics)
            settings.largeText.toggle()
            settings.save(to: defaults)
            #expect(defaults.data(forKey: key) == data)
        }
    }

    private func selection(session: UUID = UUID(), generation: UInt64 = 1,
                           title: String = "Synthetic Multisource Song") -> LyricDomain.Selection {
        .init(playerBundleID: "test.multisource.player", sessionID: session, generation: generation,
              recording: .init(fingerprint: "fixture:multi-source:track", platformIDs: [], isrc: nil,
                  title: title, artists: ["Fixture Artist"], album: "Fixture Album", durationMS: 180_000, versionTags: []))
    }
    private func resolved(_ store: LyricRepository, _ selection: LyricDomain.Selection) async throws -> LyricDomain.Document {
        guard case .document(let value) = try await store.resolve(selection) else { throw CocoaError(.coderReadCorrupt) }
        return value
    }
    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-multisource-" + UUID().uuidString)
    }

    @Test(arguments: [MultisourceFixtureProvider.Response.miss, .transportFailure, .invalidResponse, .rateLimited])
    func unavailableFirstSourceReachesSecondWithoutChangingItsTextOrTiming(_ firstResponse: MultisourceFixtureProvider.Response) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.first", response: firstResponse)
        let second = MultisourceFixtureProvider("fixture.second")
        let store = LyricRepository(storageURL: root, sources: [first, second])
        let song = selection()
        let document = try await resolved(store, song)
        #expect(document.source.providerID == "fixture.second" && document.source.providerRecordID == "1")
        #expect(document.contentHash == ContentDigest.sha256(second.raw))
        #expect(document.lanes.first?.cues.first?.text == "我們一起走過安靜的街道")
        let displayed = LyricScriptPresentation.lanes(document.lanes, script: .simplified)
        #expect(displayed.first?.cues.first?.text == "我们一起走过安静的街道")
        #expect(displayed.flatMap(\.cues).map(\.sourceStartMS) == document.lanes.flatMap(\.cues).map(\.sourceStartMS))
        let cold = LyricRepository(storageURL: root, onlineEnabled: false, sources: [first, second])
        #expect(try await resolved(cold, song).source == document.source)
        #expect(await second.lookupCalls() == ["exact", "fetch"])
    }

    @Test(arguments: [LyricDomain.Format.lrc, .plainText])
    func verifiedWordsBeatAnEarlierInstrumentalFlag(_ format: LyricDomain.Format) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let words = MultisourceFixtureProvider("fixture.vocal", format: format,
            text: format == .lrc ? "[00:01.00]來自另一個來源" : "來自另一個來源")
        let song = selection()
        let store = LyricRepository(storageURL: root, sources: [first, words])
        let document = try await resolved(store, song)
        #expect(!document.instrumental)
        #expect(document.source.providerID == "fixture.vocal")
        #expect(document.timingLevel == (format == .lrc ? .line : .none))
        #expect(await words.lookupCalls() == ["exact", "fetch"])
        let offline = LyricRepository(storageURL: root, onlineEnabled: false, sources: [first, words])
        #expect(try await resolved(offline, song).source.providerID == "fixture.vocal")
    }

    @Test func anInstrumentalFlagIsNotCachedDuringAnotherCatalogueOutage() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let words = MultisourceFixtureProvider("fixture.vocal", response: .transportFailure)
        let song = selection()
        let store = LyricRepository(storageURL: root, sources: [first, words])
        #expect(try await resolved(store, song).instrumental)
        await words.setResponse(.available)
        let fresh = LyricRepository(storageURL: root, sources: [first, words])
        #expect(try await resolved(fresh, song).source.providerID == "fixture.vocal")
    }

    @Test(arguments: [false, true]) @MainActor
    func provisionalInstrumentalRecoversOnSameTrackWithoutMislabelingOrOverridingOfflineChoice(
        optOutDuringRefresh: Bool
    ) async throws {
        let root = temporaryRoot()
        let suite = "nearpane-provisional-instrumental-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        var settings = LyricSettings()
        settings.onlineLyrics = true
        settings.save(to: defaults)
        let instrumental = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let vocal = MultisourceFixtureProvider("fixture.words", response: .transportFailure,
            text: "[00:00.00]Synthetic morning light\n[00:05.00]Synthetic open window")
        let repository = LyricRepository(storageURL: root, sources: [instrumental, vocal],
            cachePolicy: .init(maximumAgeSeconds: 0))
        var uptime: TimeInterval = 0
        let model = LyricAppModel(repository: repository, defaults: defaults, lookupUptime: { uptime })
        defer { model.receive(.empty) }
        let song = selection()
        let anchor = LyricDomain.PlaybackAnchor(selection: song, positionMS: 6_000,
            observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
            quality: .verifiedSourceAnchor, expectedErrorMS: 0)
        let snapshot = PlaybackSnapshot(player: .appleMusic, selection: song, anchor: anchor, state: .paused)
        model.receive(snapshot)
        await model.lyricTask?.value
        #expect(model.document?.instrumental == true)
        #expect(model.frame.phase == .sourceUnavailable)
        await vocal.setResponse(.available)
        uptime = 299
        model.receive(snapshot)
        #expect(await vocal.lookupCalls() == ["exact"])
        uptime = 300
        await vocal.suspendNextLookup()
        model.receive(snapshot)
        let recovery = model.lyricTask
        for _ in 0..<100 {
            if await vocal.hasSuspendedLookup() { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await vocal.hasSuspendedLookup())
        #expect(model.frame.phase == .sourceUnavailable)
        if optOutDuringRefresh { model.settings.onlineLyrics = false }
        await vocal.resumeLookup()
        await recovery?.value
        if optOutDuringRefresh {
            #expect(model.document?.instrumental == true)
            #expect(model.frame.phase == .sourceUnavailable)
        } else {
            #expect(model.document?.instrumental == false)
            #expect(model.frame.phase == .syncedLine)
            #expect(model.playbackCue?.text == "Synthetic open window")
        }
        let count = await vocal.lookupCalls().count
        uptime = 1_000
        model.receive(snapshot)
        #expect(await vocal.lookupCalls().count == count)
    }

    @Test func legacyInstrumentalRecoveryHonorsLongRateLimitAcrossRestart() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let instrumental = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let words = MultisourceFixtureProvider("fixture.words", response: .longRateLimited)
        let song = selection()
        let prior = LyricRepository(storageURL: root, sources: [instrumental])
        #expect(try await resolved(prior, song).instrumental)
        try setLegacyInstrumentalRetry(in: root)
        let initial = LyricRepository(storageURL: root, sources: [instrumental, words])
        let first = try await initial.resolveForPlayback(song, ignoringNegativeCache: false)
        let firstDelay = try #require(first.retryAfterSeconds)
        #expect(firstDelay > 300)
        let cold = LyricRepository(storageURL: root, sources: [instrumental, words])
        let next = try await cold.resolveForPlayback(song, ignoringNegativeCache: false)
        let pending = try #require(next.retryAfterSeconds)
        #expect(pending > 300 && pending <= firstDelay)
        #expect(await words.lookupCalls() == ["exact"])
    }

    @Test func confirmedInstrumentalDoesNotScheduleAnotherHeartbeatRecovery() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let second = MultisourceFixtureProvider("fixture.words", response: .miss)
        let repository = LyricRepository(storageURL: root, sources: [first, second])
        let result = try await repository.resolveForPlayback(selection(), ignoringNegativeCache: false)
        #expect(result.retryAfterSeconds == nil)
        guard case .document(let document) = result.resolution else {
            Issue.record("Confirmed instrumental was not returned")
            return
        }
        #expect(document.instrumental)
    }

    @Test func anInstrumentalResultCanStillBeUsedOfflineAfterOtherSourcesMiss() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let missing = MultisourceFixtureProvider("fixture.missing", response: .miss)
        let song = selection()
        let store = LyricRepository(storageURL: root, sources: [first, missing])
        #expect(try await resolved(store, song).instrumental)
        #expect(await missing.lookupCalls() == ["exact", "search"])
        let offline = LyricRepository(storageURL: root, onlineEnabled: false, sources: [first, missing])
        #expect(try await resolved(offline, song).instrumental)
    }

    private func setLegacyInstrumentalRetry(in root: URL, to value: Double? = nil) throws {
        // Model the previous index precisely: this optional field does not
        // exist, while the persisted instrumental envelope remains untouched.
        let url = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var automatic = try #require(json["automatic"] as? [String: [String: Any]])
        let key = try #require(automatic.keys.first)
        if let value { automatic[key]?["instrumentalRecheckAfter"] = value }
        else { automatic[key]?.removeValue(forKey: "instrumentalRecheckAfter") }
        json["automatic"] = automatic
        try JSONSerialization.data(withJSONObject: json).write(to: url, options: .atomic)
    }

    @Test func oldAutomaticInstrumentalCacheSurvivesOfflineThenPromotesVerifiedWordsOnNextLaunch() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let instrumental = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let words = MultisourceFixtureProvider("fixture.vocal")
        let song = selection()
        let prior = LyricRepository(storageURL: root, sources: [instrumental])
        #expect(try await resolved(prior, song).instrumental)
        try setLegacyInstrumentalRetry(in: root)
        let offline = LyricRepository(storageURL: root, onlineEnabled: false, sources: [instrumental, words])
        #expect(try await resolved(offline, song).instrumental)
        #expect(await words.lookupCalls().isEmpty)
        let upgraded = LyricRepository(storageURL: root, sources: [instrumental, words])
        #expect(try await resolved(upgraded, song).source.providerID == "fixture.vocal")
        let nextLaunch = LyricRepository(storageURL: root, onlineEnabled: false, sources: [instrumental, words])
        #expect(try await resolved(nextLaunch, song).source.providerID == "fixture.vocal")
        #expect(await words.lookupCalls() == ["exact", "fetch"])
    }

    @Test func oldInstrumentalCacheBacksOffAcrossRestartsAndRechecksOnceWhenDue() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let instrumental = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let laterSource = MultisourceFixtureProvider("fixture.other", response: .transportFailure)
        let song = selection()
        let prior = LyricRepository(storageURL: root, sources: [instrumental])
        #expect(try await resolved(prior, song).instrumental)
        try setLegacyInstrumentalRetry(in: root)
        let upgraded = LyricRepository(storageURL: root, sources: [instrumental, laterSource])
        #expect(try await resolved(upgraded, song).instrumental)
        #expect(await laterSource.lookupCalls() == ["exact"])
        let withinBackoff = LyricRepository(storageURL: root, sources: [instrumental, laterSource])
        #expect(try await resolved(withinBackoff, song).instrumental)
        #expect(await laterSource.lookupCalls() == ["exact"])
        try setLegacyInstrumentalRetry(in: root, to: 0)
        await laterSource.setResponse(.miss)
        let due = LyricRepository(storageURL: root, sources: [instrumental, laterSource])
        #expect(try await resolved(due, song).instrumental)
        #expect(await laterSource.lookupCalls() == ["exact", "exact", "search"])
        let confirmed = LyricRepository(storageURL: root, sources: [instrumental, laterSource])
        #expect(try await resolved(confirmed, song).instrumental)
        #expect(await laterSource.lookupCalls() == ["exact", "exact", "search"])
    }

    @Test func explicitInstrumentalBindingWinsOverLegacyAutomaticRecheck() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let instrumental = MultisourceFixtureProvider("fixture.instrumental", instrumental: true)
        let words = MultisourceFixtureProvider("fixture.vocal")
        let song = selection()
        let prior = LyricRepository(storageURL: root, sources: [instrumental])
        let document = try await resolved(prior, song)
        try await prior.bind(document, to: song.recording)
        try setLegacyInstrumentalRetry(in: root)
        let upgraded = LyricRepository(storageURL: root, sources: [instrumental, words])
        let result = try await upgraded.resolveForPlayback(song, ignoringNegativeCache: true)
        #expect(result.isBound)
        guard case let .document(value) = result.resolution else {
            Issue.record("Bound instrumental document was not returned")
            return
        }
        #expect(value.instrumental)
        #expect(await words.lookupCalls().isEmpty)
    }

    @Test func sameTitleAndDurationDoNotMakeCleanAndRadioEditsInterchangeable() {
        func song(_ album: String) -> LyricDomain.RecordingIdentity {
            .init(fingerprint: album, platformIDs: [], isrc: nil, title: "Synthetic Multisource Song",
                  artists: ["Fixture Artist"], album: album, durationMS: 180_000, versionTags: [])
        }
        let matcher = LyricMatcher()
        let clean = song("Fixture Album (Clean)")
        let radio = song("Fixture Album (Radio Edit)")
        let conflicting = matcher.evidence(for: clean, against: radio)
        #expect(conflicting.versionConflict)
        #expect(!matcher.mayAutomaticallyAccept(conflicting))
        #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: radio, against: radio)))
    }

    /// Actual playback-model inbox plus an isolated repository and two
    /// authored versions. No native player, audio, permissions or network.
    @Test @MainActor func lateEditionMetadataReplacesTheLineAndBothDirectionsRespectTheNewPlayhead() async throws {
        let root = temporaryRoot()
        let suite = "nearpane-lyric-edition-playhead-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        var settings = LyricSettings()
        settings.onlineLyrics = true
        settings.save(to: defaults)
        let cleanAlbum = "Fixture Album (Clean)"
        let radioAlbum = "Fixture Album (Radio Edit)"
        let clean = MultisourceFixtureProvider("fixture.clean", album: cleanAlbum,
            text: "[00:00.00]Clean first line\n[00:08.00]Clean second line")
        let radio = MultisourceFixtureProvider("fixture.radio", album: radioAlbum,
            text: "[00:00.00]Radio first line\n[00:12.00]Radio second line")
        let repository = LyricRepository(storageURL: root, sources: [clean, radio])
        let model = LyricAppModel(repository: repository, defaults: defaults)
        defer { model.receive(.empty) }
        let session = UUID()
        func snapshot(_ album: String, position: Int64) -> PlaybackSnapshot {
            let recording = LyricDomain.RecordingIdentity(fingerprint: "fixture:same-app-track-id", platformIDs: [],
                isrc: nil, title: "Synthetic Multisource Song", artists: ["Fixture Artist"], album: album,
                durationMS: 180_000, versionTags: [])
            let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
                sessionID: session, generation: 1, recording: recording)
            let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: position,
                observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
                quality: .verifiedSourceAnchor, expectedErrorMS: 0)
            return .init(player: .appleMusic, selection: selection, anchor: anchor, state: .paused)
        }
        model.receive(snapshot(cleanAlbum, position: 7_999))
        await model.lyricTask?.value
        #expect(model.document?.source.providerID == "fixture.clean")
        #expect(model.playbackCue?.text == "Clean first line")
        model.receive(snapshot(cleanAlbum, position: 8_000))
        #expect(model.playbackCue?.text == "Clean second line")

        // Only the album edition changes. A stale stored lyric, browse ghost
        // or text selected from the first provider must not survive the update.
        model.receive(snapshot(radioAlbum, position: 10_000))
        #expect(model.playbackCue == nil)
        await model.lyricTask?.value
        #expect(model.document?.source.providerID == "fixture.radio")
        #expect(model.document?.matchedRecording?.album == radioAlbum)
        #expect(model.playbackCue?.text == "Radio first line")
        let checks: [(Int64, String)] = [
            (11_999, "Radio first line"), (12_000, "Radio second line"),
            (12_001, "Radio second line"), (11_999, "Radio first line")
        ]
        for (position, expected) in checks {
            model.receive(snapshot(radioAlbum, position: position))
            #expect(model.playbackPositionMS == position)
            #expect(model.playbackCue?.text == expected)
            #expect(model.frame.phase == .syncedLine)
        }
    }

    /// The app model must retire the previous visible text while the new
    /// recording's lookup is deliberately held. No real player or network.
    @Test @MainActor func switchingTracksClearsVisibleLyricsBeforeTheNextLookupCompletes() async throws {
        let root = temporaryRoot()
        let suite = "nearpane-lyric-pending-switch-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let source = MultisourceFixtureProvider("fixture.pending-switch",
            text: "[00:00.00]Authored lyrics for track A only\n[00:05.00]Still track A only")
        let repository = LyricRepository(storageURL: root, sources: [source])
        let model = LyricAppModel(repository: repository, defaults: defaults)
        defer { model.receive(.empty) }
        let session = UUID()
        func snapshot(generation: UInt64, title: String) -> PlaybackSnapshot {
            let recording = LyricDomain.RecordingIdentity(fingerprint: "fixture:pending-switch:\(generation)",
                platformIDs: [], isrc: nil, title: title, artists: ["Fixture Artist"], album: "Fixture Album",
                durationMS: 180_000, versionTags: [])
            let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
                sessionID: session, generation: generation, recording: recording)
            let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: 1_000,
                observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
                quality: .verifiedSourceAnchor, expectedErrorMS: 0)
            return .init(player: .appleMusic, selection: selection, anchor: anchor, state: .paused)
        }
        model.receive(snapshot(generation: 1, title: "Synthetic Multisource Song"))
        await model.lyricTask?.value
        #expect(model.playbackCue?.text == "Authored lyrics for track A only")
        await source.suspendNextLookup()
        model.receive(snapshot(generation: 2, title: "A Distinct Track without a Matching Lyric"))
        let lookup = model.lyricTask
        #expect(lookup != nil)
        #expect(model.snapshot.selection?.generation == 2)
        #expect(model.isResolving)
        #expect(model.document == nil)
        #expect(model.playbackCue == nil)
        #expect(model.frame.presentedCues.isEmpty)
        // The production request itself has gone to the provider. Use a
        // bounded observer instead of leaving a test stalled on a continuation.
        for _ in 0..<100 {
            if await source.hasSuspendedLookup() { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await source.hasSuspendedLookup())
        #expect(model.isResolving && model.frame.presentedCues.isEmpty)
        await source.resumeLookup()
        await lookup?.value
        #expect(!model.isResolving)
        #expect(model.document == nil && model.playbackCue == nil)
    }

    @Test func timedSameRecordingWinsOverPlainTextAndIsTheOnlyCachedChoice() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.plain", format: .plainText, text: "沒有時間標記")
        let second = MultisourceFixtureProvider("fixture.timed")
        let sources: [any ManagedLyricSource] = [first, second]
        let song = selection()
        let document = try await resolved(LyricRepository(storageURL: root, sources: sources), song)
        #expect(document.source.providerID == "fixture.timed")
        #expect(document.timingLevel == .line)
        #expect(document.lanes.flatMap(\.cues).map(\.sourceStartMS) == [0, 5_000, 10_000, 15_000])
        let offline = LyricRepository(storageURL: root, onlineEnabled: false, sources: sources)
        #expect(try await resolved(offline, song).contentHash == document.contentHash)
        #expect(await first.lookupCalls() == ["exact", "fetch"])
        #expect(await second.lookupCalls() == ["exact", "fetch"])
    }

    private func makePlainTextRecheckDue(in root: URL, legacy: Bool = false) throws {
        let url = root.appendingPathComponent("index-v1.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var automatic = try #require(json["automatic"] as? [String: [String: Any]])
        let key = try #require(automatic.keys.first)
        if legacy { automatic[key]?.removeValue(forKey: "plainRecheckAfter") }
        else { automatic[key]?["plainRecheckAfter"] = 0 }
        json["automatic"] = automatic
        try JSONSerialization.data(withJSONObject: json).write(to: url, options: .atomic)
    }

    @Test(arguments: [MultisourceFixtureProvider.Response.transportFailure, .longRateLimited])
    func plainTextFallbackKeepsOfflineWordsAndPromotesOnlyAfterTheFailedSourceCanBeRetried(
        _ failure: MultisourceFixtureProvider.Response
    ) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let plain = MultisourceFixtureProvider("fixture.plain", format: .plainText, text: "自行编写的无时间标记")
        let timed = MultisourceFixtureProvider("fixture.timed", response: failure)
        let sources: [any ManagedLyricSource] = [plain, timed]
        let song = selection()
        let first = LyricRepository(storageURL: root, sources: sources)
        let partial = try await first.resolveForPlayback(song, ignoringNegativeCache: false)
        guard case .document(let original) = partial.resolution else {
            Issue.record("Verified plain words were unavailable"); return
        }
        #expect(original.timingLevel == .none && !partial.isBound)
        #expect(partial.retryAfterSeconds == TimeInterval(failure == .longRateLimited ? 600 : 60))
        let failedLookups = await timed.lookupCalls()
        #expect(failedLookups == ["exact"])

        // Restarting with the network restored must not replay a rate-limited
        // source before the stored window. The original body stays readable.
        await timed.setResponse(.available)
        let offline = LyricRepository(storageURL: root, onlineEnabled: false, sources: sources)
        let offlineResult = try await offline.resolveForPlayback(song, ignoringNegativeCache: false)
        #expect(offlineResult.retryAfterSeconds == nil)
        #expect(try await resolved(offline, song).contentHash == original.contentHash)
        let withinWindow = LyricRepository(storageURL: root, sources: sources)
        let cached = try await withinWindow.resolveForPlayback(song, ignoringNegativeCache: false)
        #expect((cached.retryAfterSeconds ?? 0) > 0)
        #expect(try await resolved(withinWindow, song).contentHash == original.contentHash)
        #expect(await timed.lookupCalls() == failedLookups)

        try makePlainTextRecheckDue(in: root)
        let recovered = LyricRepository(storageURL: root, sources: sources)
        let promoted = try await recovered.resolveForPlayback(song, ignoringNegativeCache: false)
        guard case .document(let synchronized) = promoted.resolution else {
            Issue.record("Recovered synchronization was hidden by old plain cache"); return
        }
        #expect(synchronized.source.providerID == "fixture.timed")
        #expect(synchronized.timingLevel == .line && promoted.retryAfterSeconds == nil)
        #expect(synchronized.contentHash == ContentDigest.sha256(timed.raw))
        let cold = LyricRepository(storageURL: root, onlineEnabled: false, sources: sources)
        #expect(try await resolved(cold, song).contentHash == synchronized.contentHash)
        #expect(await timed.lookupCalls() == ["exact", "exact", "fetch"])
    }

    @Test func confirmedPlainTextDoesNotPollButLegacyOrIncompleteCopiesRecoverWithoutDiscardingWords() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let plain = MultisourceFixtureProvider("fixture.plain", format: .plainText, text: "另一份自创的普通文字")
        let timed = MultisourceFixtureProvider("fixture.timed", response: .miss)
        let sources: [any ManagedLyricSource] = [plain, timed]
        let song = selection()
        let repository = LyricRepository(storageURL: root, sources: sources)
        let original = try await resolved(repository, song)
        #expect(original.timingLevel == .none)
        let checked = try await repository.resolveForPlayback(song, ignoringNegativeCache: false)
        #expect(checked.retryAfterSeconds == nil)
        #expect(await timed.lookupCalls() == ["exact", "search"])

        // A prior version lacked this distinction. Recheck its old cache once,
        // keeping its proven original text when no source can currently help.
        try makePlainTextRecheckDue(in: root, legacy: true)
        await plain.setResponse(.miss)
        await timed.setResponse(.transportFailure)
        let legacy = LyricRepository(storageURL: root, sources: sources)
        let partial = try await legacy.resolveForPlayback(song, ignoringNegativeCache: false)
        #expect(partial.retryAfterSeconds == 60)
        #expect(try await resolved(legacy, song).contentHash == original.contentHash)
        let calls = await timed.lookupCalls()
        #expect(calls == ["exact", "search", "exact"])
        let backedOff = LyricRepository(storageURL: root, sources: sources)
        #expect(try await resolved(backedOff, song).contentHash == original.contentHash)
        #expect(await timed.lookupCalls() == calls)

        try makePlainTextRecheckDue(in: root)
        await timed.setResponse(.miss)
        let confirmed = LyricRepository(storageURL: root, sources: sources)
        let complete = try await confirmed.resolveForPlayback(song, ignoringNegativeCache: false)
        #expect(complete.retryAfterSeconds == nil)
        #expect(try await resolved(confirmed, song).contentHash == original.contentHash)
        #expect(await timed.lookupCalls() == calls + ["exact", "search"])
    }

    @Test func explicitPlainTextBindingNeverBecomesAnAutomaticPromotion() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let plain = MultisourceFixtureProvider("fixture.plain", format: .plainText, text: "手选的自创文本")
        let timed = MultisourceFixtureProvider("fixture.timed", response: .transportFailure)
        let sources: [any ManagedLyricSource] = [plain, timed]
        let song = selection()
        let initial = LyricRepository(storageURL: root, sources: sources)
        let document = try await resolved(initial, song)
        try await initial.bind(document, to: song.recording)
        try makePlainTextRecheckDue(in: root)
        await timed.setResponse(.available)
        let restored = LyricRepository(storageURL: root, sources: sources)
        let lookup = try await restored.resolveForPlayback(song, ignoringNegativeCache: false)
        #expect(lookup.isBound && lookup.retryAfterSeconds == nil)
        #expect(try await resolved(restored, song).contentHash == document.contentHash)
        #expect(await timed.lookupCalls() == ["exact"])
    }

    @Test @MainActor
    func workbenchReadingDefersAutomaticReplacementBeforeAndDuringLookup() async throws {
        let root = temporaryRoot()
        let suite = "nearpane-workbench-reader-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        var settings = LyricSettings()
        settings.onlineLyrics = true
        settings.save(to: defaults)
        let plain = MultisourceFixtureProvider("fixture.plain", format: .plainText, text: "第一句\n第二句")
        let timed = MultisourceFixtureProvider("fixture.timed", response: .transportFailure,
            text: "[00:00.00]First test cue\n[00:05.00]Second test cue")
        let repository = LyricRepository(storageURL: root, sources: [plain, timed],
            cachePolicy: .init(maximumAgeSeconds: 0))
        var uptime: TimeInterval = 0
        let model = LyricAppModel(repository: repository, defaults: defaults, lookupUptime: { uptime })
        defer { model.receive(.empty) }
        let song = selection()
        let snapshot = PlaybackSnapshot(player: .appleMusic, selection: song, anchor: nil, state: .paused)
        model.receive(snapshot)
        await model.lyricTask?.value
        let original = try #require(model.document)
        try #require(original.timingLevel == .none)
        await timed.setResponse(.available)
        uptime = 60
        model.isWorkbenchReaderVisible = true
        model.receive(snapshot)
        #expect(!model.isResolving && model.document?.id == original.id)
        #expect(await timed.lookupCalls() == ["exact"])

        model.isWorkbenchReaderVisible = false
        await timed.suspendNextLookup()
        model.receive(snapshot)
        let request = model.lyricTask
        for _ in 0..<100 {
            if await timed.hasSuspendedLookup() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await timed.hasSuspendedLookup())
        model.isWorkbenchReaderVisible = true
        await timed.resumeLookup()
        await request?.value
        #expect(model.document?.id == original.id && !model.isResolving)
        model.setFullLyricsVisible(true)
        model.isWorkbenchReaderVisible = false
        model.receive(snapshot)
        #expect(!model.isResolving && model.document?.id == original.id)
        model.setFullLyricsVisible(false)
        model.receive(snapshot)
        await model.lyricTask?.value
        #expect(model.document?.timingLevel == .line)
    }

    @Test(arguments: [false, true]) @MainActor
    func currentSongUsesExistingHeartbeatToPromotePlainWordsWithoutFlickerOrIgnoringOfflineChoice(
        optOutDuringRefresh: Bool
    ) async throws {
        let root = temporaryRoot()
        let suite = "nearpane-plain-upgrade-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        var settings = LyricSettings()
        settings.onlineLyrics = true
        settings.save(to: defaults)
        let plain = MultisourceFixtureProvider("fixture.plain", format: .plainText,
            text: "自创普通文本一\n自创普通文本二")
        let timed = MultisourceFixtureProvider("fixture.timed", response: .transportFailure,
            text: "[00:00.00]Synthetic first timed cue\n[00:05.00]Synthetic second timed cue")
        // Disable optional persistence here so a deterministic monotonic
        // model clock tests the live heartbeat rather than wall-clock expiry.
        let repository = LyricRepository(storageURL: root, sources: [plain, timed],
            cachePolicy: .init(maximumAgeSeconds: 0))
        var uptime: TimeInterval = 0
        let model = LyricAppModel(repository: repository, defaults: defaults, lookupUptime: { uptime })
        defer { model.receive(.empty) }
        let song = selection()
        let anchor = LyricDomain.PlaybackAnchor(selection: song, positionMS: 6_000,
            observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
            quality: .verifiedSourceAnchor, expectedErrorMS: 0)
        let snapshot = PlaybackSnapshot(player: .appleMusic, selection: song, anchor: anchor, state: .paused)
        model.receive(snapshot)
        await model.lyricTask?.value
        let original = try #require(model.document)
        #expect(original.timingLevel == .none && model.frame.phase == .plainText)
        #expect(await timed.lookupCalls() == ["exact"])

        await timed.setResponse(.available)
        uptime = 59
        model.receive(snapshot)
        #expect(await timed.lookupCalls() == ["exact"])
        uptime = 60
        model.browse(by: 1)
        model.receive(snapshot)
        #expect(await timed.lookupCalls() == ["exact"])
        model.returnToCurrent()

        await timed.suspendNextLookup()
        model.receive(snapshot)
        let refresh = model.lyricTask
        for _ in 0..<100 {
            if await timed.hasSuspendedLookup() { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await timed.hasSuspendedLookup())
        #expect(model.isResolving && model.document?.id == original.id)
        #expect(model.frame.phase == .plainText)
        if optOutDuringRefresh { model.settings.onlineLyrics = false }
        await timed.resumeLookup()
        await refresh?.value
        if optOutDuringRefresh {
            #expect(model.document?.id == original.id && model.frame.phase == .plainText)
            uptime = 1_000
            model.receive(snapshot)
            #expect(await timed.lookupCalls() == ["exact", "exact"])
        } else {
            #expect(model.document?.source.providerID == "fixture.timed")
            #expect(model.document?.timingLevel == .line && model.frame.phase == .syncedLine)
            #expect(model.playbackCue?.text == "Synthetic second timed cue")
            uptime = 1_000
            model.receive(snapshot)
            #expect(await timed.lookupCalls() == ["exact", "exact", "fetch"])
        }
    }

    @Test(arguments: [MultisourceFixtureProvider.Response.miss, .transportFailure, .invalidResponse])
    func reliablePlainTextRemainsAvailableWhenLaterSourcesCannotProvideTiming(
        _ secondResponse: MultisourceFixtureProvider.Response
    ) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.plain", format: .plainText, text: "沒有時間標記")
        let second = MultisourceFixtureProvider("fixture.later", response: secondResponse)
        let sources: [any ManagedLyricSource] = [first, second]
        let song = selection()
        let document = try await resolved(LyricRepository(storageURL: root, sources: sources), song)
        #expect(document.source.providerID == "fixture.plain")
        #expect(document.timingLevel == .none)
        let offline = LyricRepository(storageURL: root, onlineEnabled: false, sources: sources)
        #expect(try await resolved(offline, song).contentHash == document.contentHash)
    }

    @Test(arguments: [MultisourceFixtureProvider.Response.unreadableFetch, .changedFetchMetadata])
    func acceptedMetadataCannotLetAnUnusableFinalFetchBlockTheNextSource(_ failure: MultisourceFixtureProvider.Response) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.first", response: failure)
        let second = MultisourceFixtureProvider("fixture.second")
        let store = LyricRepository(storageURL: root, sources: [first, second])
        let document = try await resolved(store, selection())
        #expect(document.source.providerID == second.providerID)
        #expect(await first.lookupCalls().contains("fetch"))
        #expect(document.matchedRecording?.artists == ["Fixture Artist"])
    }

    @Test(arguments: [MultisourceFixtureProvider.Metadata.otherArtist, .liveEdition, .incompatibleDuration])
    func conflictingCatalogueMetadataDoesNotBecomeAnAutomaticMatch(_ mismatch: MultisourceFixtureProvider.Metadata) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let wrong = MultisourceFixtureProvider("fixture.wrong", metadata: mismatch)
        let correct = MultisourceFixtureProvider("fixture.correct")
        let store = LyricRepository(storageURL: root, sources: [wrong, correct])
        #expect(try await resolved(store, selection()).source.providerID == correct.providerID)
        #expect(await wrong.lookupCalls().contains("fetch") == false)
    }

    @Test(arguments: [false, true])
    func addingASourceIgnoresEarlierSingleSourceAndLegacyNegativeCaches(legacy: Bool) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.first", response: .miss)
        let second = MultisourceFixtureProvider("fixture.second")
        let song = selection()
        if legacy {
            // The exact metadata-only cache key written before multi-source support.
            // This is persisted old-format input, independent of the new key implementation.
            let oldKey = "ccb5118045309e7bb936a464c8592e5a2f1b0067973560cdb47217df70311bec"
            let index: [String: Any] = ["version": 1, "automatic": [String: Any](),
                "bindings": [String: String](), "adjustments": [String: Int64](),
                "notFoundUntil": [oldKey: Date().addingTimeInterval(300).timeIntervalSinceReferenceDate]]
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: index).write(to: root.appendingPathComponent("index-v1.json"))
        } else {
            let original = LyricRepository(storageURL: root, sources: [first])
            guard case .notFound = try await original.resolve(song) else {
                Issue.record("A successful empty source should produce a bounded negative cache"); return
            }
            let before = await first.lookupCalls()
            guard case .notFound = try await original.resolve(song) else { Issue.record("Expected cached miss"); return }
            #expect(await first.lookupCalls() == before)
        }
        let expanded = LyricRepository(storageURL: root, sources: [first, second])
        #expect(try await resolved(expanded, song).source.providerID == second.providerID)
        #expect(await second.lookupCalls() == ["exact", "fetch"])
    }

    @Test func aPartialOutageIsNotPersistedAsACompleteCatalogueMiss() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let recovering = MultisourceFixtureProvider("fixture.recovering", response: .transportFailure)
        let empty = MultisourceFixtureProvider("fixture.empty", response: .miss)
        let song = selection()
        let store = LyricRepository(storageURL: root, sources: [recovering, empty])
        do {
            _ = try await store.resolve(song)
            Issue.record("A partial source outage was presented as a definitive catalogue miss")
        } catch LyricDomain.SourceFailure.transportUnavailable { /* Retain the actual service failure. */ }
        await recovering.setResponse(.available)
        let cold = LyricRepository(storageURL: root, sources: [recovering, empty])
        #expect(try await resolved(cold, song).source.providerID == recovering.providerID)
    }

    @Test func rejectionIsScopedToItsSourceEvenWhenAnotherSourceUsesTheSameRecordIDAndBytes() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.first")
        let second = MultisourceFixtureProvider("fixture.second")
        let song = selection()
        let store = LyricRepository(storageURL: root, sources: [first, second])
        let original = try await resolved(store, song)
        #expect(original.source.providerID == first.providerID)
        try await store.reject(original, for: song.recording)
        let replacement = try await resolved(store, song)
        #expect(replacement.source.providerID == second.providerID)
        #expect(replacement.source.providerRecordID == original.source.providerRecordID)
        #expect(replacement.contentHash == original.contentHash)
        let cold = LyricRepository(storageURL: root, sources: [first, second])
        #expect(try await resolved(cold, song).source.providerID == second.providerID)
    }

    @Test(arguments: [MultisourceFixtureProvider.Response.accessUnavailable, .invalidResponse, .rateLimited])
    func aLaterRecoverableSourceRetainsAnAutomaticRetryDiagnosis(_ firstFailure: MultisourceFixtureProvider.Response) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let unavailable = MultisourceFixtureProvider("fixture.unavailable", response: firstFailure)
        let recovering = MultisourceFixtureProvider("fixture.recovering", response: .transportFailure)
        let song = selection()
        let store = LyricRepository(storageURL: root, sources: [unavailable, recovering])
        do {
            _ = try await store.resolve(song)
            Issue.record("Both failed services unexpectedly resolved or persisted a catalogue miss")
        } catch LyricDomain.SourceFailure.transportUnavailable {
            // The playback model retries this diagnosis automatically. A first
            // access/content failure must not disable the second source's recovery.
        }
        await recovering.setResponse(.available)
        #expect(try await resolved(store, song).source.providerID == recovering.providerID)
    }

    @Test func manualChoicesPreferTheMatchingSourceWithoutHidingOtherVersions() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let live = MultisourceFixtureProvider("fixture.live", metadata: .liveEdition)
        let original = MultisourceFixtureProvider("fixture.original")
        let store = LyricRepository(storageURL: root, sources: [live, original])
        let choices = try await store.searchCandidates(for: selection())
        #expect(choices.map(\.providerID) == ["fixture.original", "fixture.live"])
    }

    @Test func duplicateNumericIDsRemainSeparateChoicesAndBindingKeepsTheChosenProvidersRawPayload() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.first")
        let second = MultisourceFixtureProvider("fixture.second", text: "[00:00.00]A separately authored source fixture\n[00:09.00]A different second fixture line")
        let store = LyricRepository(storageURL: root, sources: [first, second])
        let song = selection()
        let candidates = try await store.searchCandidates(for: song)
        #expect(candidates.count == 2 && Set(candidates.map(\.providerID)).count == 2)
        #expect(candidates.allSatisfy { $0.providerRecordID == "1" })
        let chosen = try #require(candidates.first { $0.providerID == second.providerID })
        let document = try await store.fetch(chosen)
        try await store.bind(document, to: song.recording)
        try await store.clearCache()
        let cold = LyricRepository(storageURL: root, onlineEnabled: false, sources: [first, second])
        let saved = try await cold.resolveForPlayback(song, ignoringNegativeCache: false)
        #expect(saved.isBound)
        guard case .document(let bound) = saved.resolution else { Issue.record("Saved source binding was lost"); return }
        #expect(bound.source.providerID == second.providerID && bound.contentHash == ContentDigest.sha256(second.raw))
        let index = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("index-v1.json"))) as? [String: Any])
        let bindings = try #require(index["bindings"] as? [String: String])
        let file = try #require(bindings[song.recording.fingerprint])
        let envelope = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Bindings").appendingPathComponent(file))) as? [String: Any])
        let raw = try #require(envelope["raw"] as? [String: Any])
        let encoded = try #require(raw["bytes"] as? String)
        #expect(Data(base64Encoded: encoded) == second.raw)
    }

    @Test func newSourceAutomaticCacheRechecksRecordingMetadataAndKeepsExplicitBindings() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let provider = MultisourceFixtureProvider("fixture.non-lrclib")
        let session = UUID()
        let original = selection(session: session)
        let store = LyricRepository(storageURL: root, sources: [provider])
        let document = try await resolved(store, original)
        let changed = selection(session: session, title: "A Different Recording")
        let offline = LyricRepository(storageURL: root, onlineEnabled: false, sources: [provider])
        guard case .notFound = try await offline.resolve(changed) else {
            Issue.record("The new provider's automatic cache was silently rebound to changed metadata"); return
        }
        #expect(try await resolved(offline, original).contentHash == document.contentHash)
        try await offline.bind(document, to: changed.recording)
        try await offline.clearCache()
        let rebound = try await offline.resolveForPlayback(changed, ignoringNegativeCache: false)
        #expect(rebound.isBound)
        guard case .document(let bound) = rebound.resolution else { Issue.record("Explicit binding was lost"); return }
        #expect(bound.contentHash == document.contentHash && bound.matchedRecording == document.matchedRecording)
    }

    enum Interruption: String, Sendable { case cancelled, changedSelection, offline }

    @Test(arguments: [Interruption.cancelled, .changedSelection, .offline])
    func interruptedRequestsDoNotReachLaterSourcesOrPublishOldResults(_ interruption: Interruption) async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MultisourceFixtureProvider("fixture.first", response: .miss)
        let second = MultisourceFixtureProvider("fixture.second")
        let store = LyricRepository(storageURL: root, sources: [first, second])
        let session = UUID()
        let current = selection(session: session)
        await first.suspendNextLookup()
        let pending = Task { try await store.resolve(current) }
        await first.waitUntilSuspended()
        do {
            switch interruption {
            case .cancelled: pending.cancel()
            case .offline: await store.setOnlineEnabled(false)
            case .changedSelection:
                let next = selection(session: session, generation: 2, title: "The Next Fixture Track")
                _ = try await store.importLyrics(Data("[00:00.00]The next track's local fixture".utf8), format: .lrc, for: next)
            }
        } catch {
            await first.resumeLookup()
            _ = try? await pending.value
            throw error
        }
        await first.resumeLookup()
        do {
            _ = try await pending.value
            Issue.record("An interrupted lookup returned lyrics or a cached miss")
        } catch is CancellationError {
            #expect(interruption != .changedSelection)
        } catch LyricDomain.SourceFailure.staleGeneration {
            #expect(interruption == .changedSelection)
        }
        #expect(await second.lookupCalls().isEmpty)
        let indexURL = root.appendingPathComponent("index-v1.json")
        if FileManager.default.fileExists(atPath: indexURL.path) {
            let index = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
            #expect((index["automatic"] as? [String: Any])?.isEmpty == true)
            #expect((index["notFoundUntil"] as? [String: Any])?.isEmpty == true)
        }
    }
}
