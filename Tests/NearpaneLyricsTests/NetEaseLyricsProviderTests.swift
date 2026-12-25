import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

actor NetEaseFixtureTransport: LyricsHTTPTransport {
    enum Reply: Sendable {
        case lyrics(String), uncollected, nolyric, absent, noResults
        case invalidJSON, missingResult, html, limited, cancelled, unavailable, denied
        case variantRecovery, partialFailure, densePage, titleOnly, exhausted, denseThenTraditional, titleGuestCredit, conflictingGuest
    }
    var reply: Reply
    var detailTitle = "遠方的燈"
    var detailID: Int64 = 2718
    private(set) var requests: [URLRequest] = []
    init(_ reply: Reply = .lyrics("[offset:250]\n[00:00.00]遠方亮著燈\n[00:20.00]歸來的人")) { self.reply = reply }
    func changeDetail(title: String, id: Int64 = 2718) { detailTitle = title; detailID = id }
    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        requests.append(request)
        if case .cancelled = reply { throw CancellationError() }
        if case .unavailable = reply { throw URLError(.timedOut) }
        if case .limited = reply { return .init(status: 429, headers: ["Retry-After": "600"]) }
        if case .html = reply { return .init(status: 200, headers: ["Content-Type": "text/html"], body: Data("<html>Unavailable</html>".utf8)) }
        if case .invalidJSON = reply { return .init(status: 200, headers: ["Content-Type": "application/json"], body: Data("{".utf8)) }
        if case .denied = reply { return try json(["code": 403]) }
        switch request.url?.path {
        case "/api/search/get":
            if case .titleGuestCredit = reply {
                var result = song(title: "遠方的燈 (feat. 合作者)")
                result["artists"] = [["name": "示例歌手"]]
                return try json(["code": 200, "result": ["songs": [result]]])
            }
            if case .conflictingGuest = reply {
                var result = song()
                result["artists"] = [["name": "示例歌手"], ["name": "其他合作者"]]
                return try json(["code": 200, "result": ["songs": [result]]])
            }
            if case .missingResult = reply { return try json(["code": 200]) }
            if case .noResults = reply { return try json(["code": 200, "result": ["songCount": 0]]) }
            if case .titleOnly = reply {
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "s" }?.value
                if query != "远方的灯" && query != "远方的燈" { return try json(["code": 200, "result": ["songCount": 0]]) }
            }
            if case .denseThenTraditional = reply {
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "s" }?.value
                let songs: [[String: Any]]
                switch query {
                case "远方的灯 示例歌手": songs = (10...15).map { song(id: Int64($0)) }
                case "遠方的燈 示例歌手": songs = [song(id: 2718)]
                default: songs = []
                }
                return try json(["code": 200, "result": ["songs": songs]])
            }
            if case .densePage = reply {
                return try json(["code": 200, "result": ["songs": (1...5).map { song(id: Int64($0)) }]])
            }
            if case .exhausted = reply {
                return try json(["code": 200, "result": ["songs": (1...20).map { song(id: Int64($0)) }]])
            }
            if case .variantRecovery = reply {
                let searches = requests.filter { $0.url?.path == "/api/search/get" }.count
                return try json(["code": 200, "result": ["songs": [song(id: searches == 1 ? 2718 : 3141)]]])
            }
            if case .partialFailure = reply {
                var later = song(id: 3141); later["album"] = ["name": "另一本專輯"]
                return try json(["code": 200, "result": ["songs": [song(), later]]])
            }
            return try json(["code": 200, "result": ["songs": [song()], "songCount": 1]])
        case "/api/song/detail": return try json(["code": 200, "songs": [song(id: detailID, title: detailTitle)]])
        case "/api/song/lyric":
            let id = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value
            switch reply {
            case .lyrics(let text): return try json(["code": 200, "lrc": ["version": 1, "lyric": text],
                "tlyric": ["lyric": "[00:00.00]A separate translation is not the original lyric"]])
            case .uncollected: return try json(["code": 200, "uncollected": true, "lrc": ["lyric": "[00:00.00]暂无歌词"]])
            case .nolyric: return try json(["code": 200, "nolyric": true])
            case .absent: return try json(["code": 200])
            case .exhausted: return try json(["code": 200, "uncollected": true])
            case .titleGuestCredit, .conflictingGuest:
                return try json(["code": 200, "lrc": ["lyric": "[00:00.00]自创合成测试\n[00:20.00]第二句"]])
            case .densePage, .titleOnly, .denseThenTraditional:
                if id != "5" && id != "2718" { return try json(["code": 200, "uncollected": true]) }
                return try json(["code": 200, "lrc": ["lyric": "[00:00.00]远方亮着灯"]])
            case .variantRecovery:
                if id == "2718" { return try json(["code": 200, "uncollected": true]) }
                return try json(["code": 200, "lrc": ["lyric": "[00:00.00]The next script query recovered this fixture"]])
            case .partialFailure:
                if id == "3141" { return .init(status: 429, headers: ["Retry-After": "60"]) }
                return try json(["code": 200, "lrc": ["lyric": "[00:00.00]Keep this already verified fixture"]])
            default: return try json(["code": 404])
            }
        default: return .init(status: 404)
        }
    }
    private func song(id: Int64 = 2718, title: String = "遠方的燈") -> [String: Any] {
        ["id": id, "name": title, "artists": [["name": "示例歌手"], ["name": "合作者"]],
         "album": ["name": "測試專輯"], "duration": 200_000]
    }
    private func json(_ value: [String: Any]) throws -> LyricsHTTPResponse {
        .init(status: 200, headers: ["Content-Type": "application/json;charset=UTF-8"],
              body: try JSONSerialization.data(withJSONObject: value))
    }
}

struct NetEaseLyricsProviderTests {
    private func request(title: String = "远方的灯", artist: String = "示例歌手") -> LyricDomain.Request {
        .init(requestID: UUID(), selection: .init(playerBundleID: "fixture.player", sessionID: UUID(), generation: 1,
            recording: .init(fingerprint: "netease-provider-fixture", platformIDs: [], isrc: nil,
                title: title, artists: [artist], album: "测试专辑", durationMS: 200_000, versionTags: [])))
    }
    private func provider(_ transport: NetEaseFixtureTransport) -> NetEaseLyricsProvider {
        .init(configuration: .init(minimumRequestIntervalMS: 0), transport: transport)
    }

    @Test func publicResponsePreservesNamespacedMetadataOriginalBytesAndTiming() async throws {
        let transport = NetEaseFixtureTransport(), source = provider(transport), lookup = request()
        let candidates = try await source.search(lookup)
        let candidate = try #require(candidates.first)
        #expect(candidates.count == 1 && candidate.providerID == "netease" && candidate.providerRecordID == "2718")
        #expect(LyricMatcher().mayAutomaticallyAccept(candidate.evidence))
        #expect(candidate.recording.artists == ["示例歌手", "合作者"])
        let document = try await source.fetch(candidate)
        #expect(document.recording == lookup.selection.recording)
        #expect(document.matchedRecording?.title == "遠方的燈")
        #expect(document.matchedRecording?.durationMS == 200_000)
        #expect(document.lanes.first?.cues.first?.text == "遠方亮著燈")
        #expect(document.sourceTiming.sourceAdvanceMS == 250)
        #expect(document.source.sourceURL?.absoluteString == "https://music.163.com/song?id=2718")
        #expect(document.source.rights.apiAccess == .unresolved && document.source.rights.contentRights == .unresolved)
        let raw = try #require(await source.rawPayload(contentHash: document.contentHash))
        #expect(ContentDigest.sha256(raw.bytes) == document.contentHash)
        #expect(String(data: raw.bytes, encoding: .utf8)?.contains("A separate translation") == false)
        let requests = await transport.requests
        #expect(requests.count == 2) // Search + lyric; fetch reuses those exact verified bytes.
        #expect(requests.allSatisfy { $0.url?.host == "music.163.com" && $0.url?.scheme == "https" && $0.httpMethod == "GET" })
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil && $0.value(forHTTPHeaderField: "Authorization") == nil })
        #expect(requests.allSatisfy { $0.timeoutInterval > 0 && $0.timeoutInterval <= 6 })
    }

    @Test(arguments: [NetEaseFixtureTransport.Reply.uncollected, .nolyric,
        .lyrics(""), .lyrics("  \n"), .lyrics("[ar:Metadata only]\n[ti:Metadata only]"),
        .lyrics("[99:00.00]纯音乐，请欣赏"), .lyrics("[00:00.00]暂无歌词")])
    func missingWordsNeverBecomeFakeLyricsOrInstrumentalEvidence(_ reply: NetEaseFixtureTransport.Reply) async throws {
        let candidates = try await provider(NetEaseFixtureTransport(reply)).search(request())
        #expect(candidates.isEmpty)
    }

    @Test(arguments: [NetEaseFixtureTransport.Reply.html, .invalidJSON, .missingResult, .absent, .lyrics("[00:75.00]Invalid timestamp")])
    func malformedServiceResponseRemainsAnError(_ reply: NetEaseFixtureTransport.Reply) async throws {
        do {
            _ = try await provider(NetEaseFixtureTransport(reply)).search(request())
            Issue.record("Malformed content was returned as a successful empty lookup")
        } catch LyricDomain.SourceFailure.invalidServiceResponse { }
    }

    @Test func serverRateLimitSurvivesMemoryCacheClear() async throws {
        let transport = NetEaseFixtureTransport(.limited), source = provider(transport)
        for _ in 0..<2 {
            do { _ = try await source.search(request()); Issue.record("Expected rate limit") }
            catch LyricDomain.SourceFailure.rateLimited(let seconds) { #expect(seconds > 0 && seconds <= 600) }
            await source.clearMemoryCache()
        }
        #expect(await transport.requests.count == 1)
    }

    @Test func cancellationAndTimeoutDoNotBecomeNotFound() async throws {
        do { _ = try await provider(NetEaseFixtureTransport(.cancelled)).search(request()); Issue.record("Cancellation was lost") }
        catch is CancellationError { }
        do { _ = try await provider(NetEaseFixtureTransport(.unavailable)).search(request()); Issue.record("Timeout was lost") }
        catch LyricDomain.SourceFailure.transportUnavailable { }
        do { _ = try await provider(NetEaseFixtureTransport(.denied)).search(request()); Issue.record("Access refusal was ignored") }
        catch LyricDomain.SourceFailure.accessUnavailable { }
    }

    @Test func freshFetchRejectsMetadataThatNoLongerDescribesTheChosenCandidate() async throws {
        let transport = NetEaseFixtureTransport(), source = provider(transport)
        let candidate = try #require(try await source.search(request()).first)
        await source.clearMemoryCache()
        await transport.changeDetail(title: "不同的录音 (Live)")
        do { _ = try await source.fetch(candidate); Issue.record("Changed recording was substituted for the chosen candidate") }
        catch LyricDomain.SourceFailure.invalidServiceResponse { }
        await source.clearMemoryCache()
        await transport.changeDetail(title: "Different ID", id: 3141)
        do { _ = try await source.fetch(candidate); Issue.record("A different response ID was accepted") }
        catch LyricDomain.SourceFailure.invalidServiceResponse { }
    }

    @Test func catalogueTitleCreditCanResolvePlayerArtistListButDifferentGuestStaysManual() async throws {
        let lookup = request(artist: "示例歌手 / 合作者")
        let source = provider(NetEaseFixtureTransport(.titleGuestCredit))
        let candidate = try #require(try await source.search(lookup).first)
        #expect(LyricMatcher().mayAutomaticallyAccept(candidate.evidence))
        let doc = try await source.fetch(candidate)
        #expect(doc.recording == lookup.selection.recording)
        #expect(doc.timingLevel == .line)
        #expect(doc.lanes.first?.cues.first?.text == "自创合成测试")

        let conflicting = provider(NetEaseFixtureTransport(.conflictingGuest))
        let conflict = try #require(try await conflicting.search(lookup).first)
        #expect(conflict.evidence.reasons.contains("collaboration_credit_conflict"))
        #expect(!LyricMatcher().mayAutomaticallyAccept(conflict.evidence))
    }

    @Test func emptyFirstRecordDoesNotPreventRemainingScriptQueries() async throws {
        let transport = NetEaseFixtureTransport(.variantRecovery), source = provider(transport)
        let candidates = try await source.search(request())
        #expect(candidates.count == 1 && candidates.first?.providerRecordID == "3141")
        #expect(await transport.requests.filter { $0.url?.path == "/api/search/get" }.count == 2)
    }

    @Test func laterCandidateOutageRetainsAnAlreadyVerifiedResult() async throws {
        let source = provider(NetEaseFixtureTransport(.partialFailure))
        let candidates = try await source.search(request())
        #expect(candidates.count == 1 && candidates.first?.providerRecordID == "2718")
        let document = try await source.fetch(try #require(candidates.first))
        #expect(document.lanes.first?.cues.first?.text == "Keep this already verified fixture")
    }

    @Test func untimedWordsRemainPlainAndSourceIDsCannotCrossProviders() async throws {
        let source = provider(NetEaseFixtureTransport(.lyrics("A fixture without timing.\nAnother fixture line.")))
        let candidate = try #require(try await source.search(request()).first)
        let document = try await source.fetch(candidate)
        #expect(document.timingLevel == .none && document.originalFormat == .plainText && !document.instrumental)
        let foreign = LyricDomain.Candidate(request: candidate.request, providerID: "lrclib", providerRecordID: candidate.providerRecordID,
            recording: candidate.recording, evidence: candidate.evidence, availableTiming: candidate.availableTiming)
        do { _ = try await source.fetch(foreign); Issue.record("A foreign source ID was routed to NetEase") }
        catch LyricDomain.SourceFailure.accessUnavailable { }
    }

    @Test func metadataFallbackIsFiniteDistinctAndRequiresNoCredentials() async throws {
        let transport = NetEaseFixtureTransport(.noResults), source = provider(transport)
        #expect(try await source.search(request(title: "故鄉的路", artist: "郭頂、示例歌手")).isEmpty)
        let requests = await transport.requests
        let queries = requests.compactMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "s" })?.value }
        #expect(requests.count > 1 && requests.count <= 4)
        #expect(queries.count == Set(queries).count)
        #expect(requests.allSatisfy { $0.url?.path == "/api/search/get" && $0.httpBody == nil })
    }

    @Test func fifthRecordingAndTitleOnlyFallbackRetainIdentity() async throws {
        for (mode, expected) in [(NetEaseFixtureTransport.Reply.densePage, "5"), (.titleOnly, "2718")] {
            let candidates = try await provider(NetEaseFixtureTransport(mode)).search(request())
            #expect(candidates.map(\.providerRecordID) == [expected])
        }
    }

    @Test func mixedScriptAndCombinedCreditsLeaveOneBoundedTitleOnlyQuery() async throws {
        let transport = NetEaseFixtureTransport(.titleOnly)
        let lookup = request(title: "远方的燈", artist: "示例歌手 / 合作者")
        let results = try await provider(transport).search(lookup)
        let candidate = try #require(results.first)
        #expect(candidate.providerRecordID == "2718")
        #expect(LyricMatcher().mayAutomaticallyAccept(candidate.evidence))
        let requests = await transport.requests
        let queries = requests.compactMap { request -> String? in
            guard let url = request.url, url.path == "/api/search/get" else { return nil }
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "s" }?.value
        }
        #expect(queries.count <= 4 && Set(queries).count == queries.count)
        #expect(queries.last == "远方的燈")
    }

    @Test func sixMissingRecordingsLeaveRoomForAScriptOnlyHit() async throws {
        let transport = NetEaseFixtureTransport(.denseThenTraditional)
        let candidates = try await provider(transport).search(request())
        #expect(candidates.map(\.providerRecordID) == ["2718"])
        let urls = await transport.requests.compactMap(\.url).filter { $0.path == "/api/song/lyric" }
        #expect(urls.count == 7 && Set(urls).count == 7)
    }

    @Test func creditEquivalenceRequiresBothLabelsAndIdenticalTimedBody() {
        let original = "[00:00.00] 作词 : 甲\n[00:01.00] 作曲 : 乙\n" +
            (10...19).map { "[00:\($0).00]示例\($0)" }.joined(separator: "\n")
        let alternate = original.replacingOccurrences(of: "甲", with: "丙")
        #expect(NetEaseLyricsProvider.sameLyricsAfterCredits(original, alternate))
        for changed in [alternate.replacingOccurrences(of: "作词", with: "正文"),
                        alternate.replacingOccurrences(of: "作曲", with: "编曲"),
                        alternate.replacingOccurrences(of: "示例12", with: "其他"),
                        alternate.replacingOccurrences(of: "00:16", with: "00:17"),
                        alternate.replacingOccurrences(of: "丙", with: "[00:03.00]另一个时间戳")] {
            #expect(!NetEaseLyricsProvider.sameLyricsAfterCredits(original, changed))
        }
    }

    @Test func denseMissUsesBoundedUniqueRequests() async throws {
        let transport = NetEaseFixtureTransport(.exhausted)
        #expect(try await provider(transport).search(request()).isEmpty)
        let urls = await transport.requests.compactMap(\.url).filter { $0.path == "/api/song/lyric" }
        #expect(urls.count == 8 && Set(urls).count == 8)
    }
}
