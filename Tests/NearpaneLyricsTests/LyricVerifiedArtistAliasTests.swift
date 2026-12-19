import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

/// Public recording metadata, with invented fixture lyrics only.
private actor VerifiedArtistAliasTransport: LyricsHTTPTransport {
    let titleOnly: Bool
    let album: String
    let trackName: String
    let providerArtist: String
    let duration: Double
    let id: Int
    private var calls: [String] = []
    init(titleOnly: Bool, album: String = "10 Day’s", trackName: String = "逝去的歌",
         providerArtist: String = "The Life Journey", duration: Double = 294, id: Int = 9958695) {
        self.titleOnly = titleOnly; self.album = album; self.trackName = trackName
        self.providerArtist = providerArtist; self.duration = duration; self.id = id
    }
    func observedQueries() -> [String] { calls }
    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        let parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        let path = request.url?.path ?? ""
        let title = parts?.queryItems?.first(where: { $0.name == "track_name" })?.value ?? ""
        let artist = parts?.queryItems?.first(where: { $0.name == "artist_name" })?.value ?? ""
        let keyword = parts?.queryItems?.first(where: { $0.name == "q" })?.value
        calls.append(path + "|" + (keyword.map { "q:" + $0 + "|" } ?? "") + title + "|" + artist)
        guard path == "/api/search" else {
            return .init(status: 404, headers: ["content-type": "application/json"], body: Data("{}".utf8))
        }
        let found = title == trackName && artist == (titleOnly ? "" : providerArtist)
        let record: [String: Any] = ["id": id, "trackName": trackName,
            "artistName": providerArtist, "albumName": album, "duration": duration,
            "instrumental": false, "syncedLyrics": "[00:00.00]An invented fixture lyric line"]
        return .init(status: 200, headers: ["content-type": "application/json"],
                     body: try JSONSerialization.data(withJSONObject: found ? [record] : []))
    }
}

struct LyricVerifiedArtistAliasTests {
    private func recording(title: String = "逝去的歌", artist: String = "旅行团",
                           album: String? = "10 Day’s", duration: Int64? = 294_000,
                           ids: [LyricDomain.PlatformTrackID] = [], isrc: String? = nil) -> LyricDomain.RecordingIdentity {
        .init(fingerprint: "fixture:verified-alias", platformIDs: ids, isrc: isrc, title: title,
              artists: [artist], album: album, durationMS: duration, versionTags: [])
    }
    private func repository(_ transport: VerifiedArtistAliasTransport, root: URL) -> LyricRepository {
        .init(storageURL: root, provider: .init(configuration: .init(minimumRequestIntervalMS: 0),
                                                 transport: transport))
    }

    @Test func curatedArtistAliasesUseExactGroupsAndKeepLiteralMatchesUnchanged() {
        let matcher = LyricMatcher()
        let target = recording(album: "10 Day's")
        let candidate = recording(artist: "The Life Journey")
        let evidence = matcher.evidence(for: candidate, against: target)
        #expect(evidence.mainArtistMatch == true && !evidence.mainArtistConflict)
        #expect(evidence.reasons.contains("verified_artist_alias:5957e45e-43a9-4d65-a558-8b19212a5b8b"))
        #expect(matcher.mayAutomaticallyAccept(evidence))
        #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: recording(artist: "旅行團樂隊"),
            against: candidate)))
        let guo = recording(title: "凄美地", artist: "郭顶", album: "飞行器的执行周期", duration: 251_000)
        let guoEnglish = recording(title: "淒美地", artist: "Guo, Ding", album: "飛行器的執行週期", duration: 251_000)
        let guoEvidence = matcher.evidence(for: guoEnglish, against: guo)
        #expect(guoEvidence.reasons.contains("verified_artist_alias:9603c124-915d-4d64-809a-0814bdfab741"))
        #expect(matcher.mayAutomaticallyAccept(guoEvidence))
        #expect(LyricMatcher.verifiedArtistQuery("旅行團") == "The Life Journey")
        #expect(LyricMatcher.verifiedArtistQuery("The Life Journey") == "旅行团")
        #expect(LyricMatcher.verifiedArtistQuery("Guo Ding feat. Guest") == "郭顶")
        #expect(LyricMatcher.verifiedArtistQuery("郭顶") == "Guo, Ding")
        #expect(LyricMatcher.verifiedArtistQuery("The Life Journeys") == nil)
        #expect(LyricMatcher.verifiedArtistQuery("郭鼎") == nil)
        let literal = matcher.evidence(for: recording(artist: "旅行團", album: nil), against: target)
        #expect(!literal.reasons.contains { $0.hasPrefix("verified_artist_alias:") })
        #expect(matcher.mayAutomaticallyAccept(literal))
    }

    @Test func independentJoeyYungTrackRecoversFromTraditionalMetadataWithoutRelaxingMatchGuards() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // Metadata only from Apple Music 6813529292 and LRCLIB 40869564.
        // The public source returns it in a simplified title-only search,
        // not the original traditional title + Cantonese artist search.
        let transport = VerifiedArtistAliasTransport(titleOnly: true, album: "阳光普照 - Single",
            trackName: "阳光普照", providerArtist: "Joey Yung", duration: 195, id: 40869564)
        let target = recording(title: "陽光普照", artist: "容祖兒", album: "陽光普照 - Single", duration: 195_756)
        let song = LyricDomain.Selection(playerBundleID: "test.alias", sessionID: UUID(), generation: 1, recording: target)
        let store = repository(transport, root: root)
        guard case .document(let document) = try await store.resolve(song) else {
            Issue.record("Verified Joey Yung recording was not recovered"); return
        }
        #expect(document.recording.artists == ["容祖兒"])
        #expect(document.matchedRecording?.artists == ["Joey Yung"])
        #expect(document.source.providerRecordID == "40869564" && document.timingLevel == .line)
        let calls = await transport.observedQueries()
        #expect(calls.contains("/api/search|陽光普照|Joey Yung"))
        #expect(calls.contains("/api/search|阳光普照|"))
        let matcher = LyricMatcher()
        for candidate in [
            recording(title: "阳光普照", artist: "Joey Young", album: "阳光普照 - Single", duration: 195_000),
            recording(title: "阳光普照 (Live)", artist: "Joey Yung", album: "阳光普照 - Single", duration: 195_000),
            recording(title: "阳光普照", artist: "Joey Yung", album: "Other Album", duration: 195_000),
            recording(title: "阳光普照", artist: "Joey Yung", album: nil, duration: 195_000),
            recording(title: "阳光普照", artist: "Joey Yung", album: "阳光普照 - Single", duration: 197_757)
        ] {
            #expect(!matcher.mayAutomaticallyAccept(matcher.evidence(for: candidate, against: target)))
        }
        // Distinct artists publicly use this name; never add it as a global alias.
        #expect(LyricMatcher.verifiedArtistQuery("David Tao") == nil)
    }

    @Test func aliasWithoutIndependentRecordingEvidenceCannotAutomaticallyMatch() {
        let matcher = LyricMatcher(), target = recording()
        for bad in [
            recording(artist: "The Life Journeys"),
            recording(artist: "Life Journey"),
            recording(title: "不同的歌", artist: "The Life Journey"),
            recording(title: "逝去的歌 (Live)", artist: "The Life Journey"),
            recording(artist: "The Life Journey", album: "Different Album"),
            recording(artist: "The Life Journey", album: nil),
            recording(artist: "The Life Journey", duration: nil),
            recording(artist: "The Life Journey", duration: 296_001)
        ] {
            #expect(!matcher.mayAutomaticallyAccept(matcher.evidence(for: bad, against: target)))
        }
        // Independent recording identity can corroborate an alias if album
        // and duration do not contradict it; it cannot excuse conflicts.
        let track = LyricDomain.PlatformTrackID(namespace: "fixture-track", value: "901")
        let identified = recording(ids: [track], isrc: "CNA231502382")
        let byID = recording(artist: "The Life Journey", album: nil, duration: nil, ids: [track])
        let byISRC = recording(artist: "The Life Journey", album: nil, duration: nil, isrc: "CNA231502382")
        #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: byID, against: identified)))
        #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: byISRC, against: identified)))
        let conflicted = recording(artist: "The Life Journey", album: "Wrong Album", ids: [track])
        #expect(!matcher.mayAutomaticallyAccept(matcher.evidence(for: conflicted, against: identified)))
    }

    @Test(arguments: [false, true])
    func actualBilingualMetadataResolvesThroughTargetedOrTitleOnlyLookup(titleOnly: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = VerifiedArtistAliasTransport(titleOnly: titleOnly)
        let store = repository(transport, root: root)
        let session = UUID()
        let song = LyricDomain.Selection(playerBundleID: "test.alias", sessionID: session,
                                        generation: 1, recording: recording())
        guard case .document(let document) = try await store.resolve(song) else {
            Issue.record("Verified bilingual recording was not shown"); return
        }
        #expect(document.recording.artists == ["旅行团"])
        #expect(document.matchedRecording?.artists == ["The Life Journey"])
        #expect(document.source.providerRecordID == "9958695" && document.timingLevel == .line)
        let calls = await transport.observedQueries()
        #expect(calls == ["/api/get|逝去的歌|旅行团",
            "/api/search|逝去的歌|旅行团", "/api/search|逝去的歌|旅行團",
            "/api/search|逝去的歌|The Life Journey"] + (titleOnly ? ["/api/search|逝去的歌|"] : []))
        await store.setOnlineEnabled(false)
        guard case .document(let cached) = try await store.resolve(song) else {
            Issue.record("Verified alias result did not survive offline cache"); return
        }
        #expect(cached.contentHash == document.contentHash)
        let changed = LyricDomain.Selection(playerBundleID: "test.alias", sessionID: session,
            generation: 2, recording: recording(album: "Different Album"))
        guard case .notFound = try await store.resolve(changed) else {
            Issue.record("Alias cache reused lyrics after independent album identity changed"); return
        }
        #expect(await transport.observedQueries() == calls)
    }

    @Test func guoDingCommaCreditResolvesFromTheVerifiedArtistQuery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = VerifiedArtistAliasTransport(titleOnly: false, album: "飞行器的执行周期",
            trackName: "凄美地", providerArtist: "Guo, Ding", duration: 251, id: 14370273)
        let store = repository(transport, root: root)
        let song = LyricDomain.Selection(playerBundleID: "test.alias", sessionID: UUID(),
            generation: 1, recording: recording(title: "凄美地", artist: "郭顶",
                album: "飞行器的执行周期", duration: 251_000))
        guard case .document(let document) = try await store.resolve(song) else {
            Issue.record("Known comma-separated artist credit was not resolved"); return
        }
        #expect(document.source.providerRecordID == "14370273")
        #expect(document.matchedRecording?.artists == ["Guo, Ding"])
        #expect((await transport.observedQueries()).last == "/api/search|凄美地|Guo, Ding")
    }

    @Test func catalogueAliasWithWrongAlbumStaysManual() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = VerifiedArtistAliasTransport(titleOnly: false, album: "Wrong Album")
        let store = repository(transport, root: root)
        let song = LyricDomain.Selection(playerBundleID: "test.alias", sessionID: UUID(),
                                        generation: 1, recording: recording())
        guard case .candidates(let candidates) = try await store.resolve(song) else {
            Issue.record("Alias with a contradictory album must not automatically show"); return
        }
        #expect(candidates.count == 1)
        #expect(candidates.first?.evidence.albumMatch == false)
    }
}
