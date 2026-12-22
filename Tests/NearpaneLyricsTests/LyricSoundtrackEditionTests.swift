import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

private actor SoundtrackTransport: LyricsHTTPTransport {
    private var keywords: [String] = []
    func queries() -> [String] { keywords }
    func get(_ request: URLRequest) async throws -> LyricsHTTPResponse {
        guard let url = request.url, url.path == "/api/search" else {
            return .init(status: 404, headers: ["content-type": "application/json"], body: Data("{}".utf8))
        }
        let keyword = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "q" })?.value
        if let keyword { keywords.append(keyword) }
        func record(_ id: Int, _ title: String, _ artist: String, _ album: String, _ duration: Double) -> [String: Any] {
            ["id": id, "trackName": title, "artistName": artist, "albumName": album, "duration": duration,
             "instrumental": false, "syncedLyrics": "[00:09.65]Authored fixture line one\n[00:15.75]Fixture line two"]
        }
        let records = keyword == "明仔載 盧廣仲" ? [
            record(37143811, "明仔载 (电视剧《花甲男孩转大人》片尾曲)", "卢广仲", "明仔载 - single", 96),
            record(16500660, "明仔載 (演奏版)", "盧廣仲", "花甲男孩轉大人", 100.075),
            record(15617616, "明仔載 (電影《花甲大人轉男孩》推廣曲) [正式版]", "盧廣仲 (Crowd Lu)", "幾分之幾", 210)
        ] : []
        return .init(status: 200, headers: ["content-type": "application/json"],
                     body: try JSONSerialization.data(withJSONObject: records))
    }
}

struct LyricSoundtrackEditionTests {
    private func song(_ title: String, _ artist: String, _ album: String?, _ duration: Int64?,
                      versions: [String] = []) -> LyricDomain.RecordingIdentity {
        .init(fingerprint: title + "|" + artist, platformIDs: [], isrc: nil, title: title, artists: [artist],
              album: album, durationMS: duration, versionTags: versions)
    }

    @Test func independentlySampledFullFilmTrackSurvivesCataloguePackagingWithoutAcceptingShortEdits() async throws {
        let transport = SoundtrackTransport()
        let provider = LRCLIBProvider(configuration: .init(minimumRequestIntervalMS: 0), transport: transport)
        let target = song("明仔載 (電影《花甲大人轉男孩》推廣曲) [完整版]", "盧廣仲", "幾分之幾 - Single", 210_152)
        let selection = LyricDomain.Selection(playerBundleID: "test.soundtrack", sessionID: UUID(), generation: 1, recording: target)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = LyricRepository(storageURL: root, provider: provider)
        guard case .document(let doc) = try await repository.resolve(selection) else {
            Issue.record("Expected the independently sampled full film recording"); return
        }
        #expect(doc.source.providerRecordID == "15617616")
        #expect(doc.recording.title == target.title)
        #expect(doc.timingLevel == .line)
        #expect(doc.lanes.first?.cues.first?.sourceStartMS == 9_650)
        let requests = await transport.queries()
        #expect(requests.filter { $0 == "明仔載 盧廣仲" }.count == 1)
    }

    @Test func fullFilmEditionRequiresSameFilmFullVersionArtistReleaseAndNearExactDuration() {
        let matcher = LyricMatcher()
        let full = "潮聲 (電影《長海之岸》推廣曲) [完整版]"
        let official = "潮声（电影《长海之岸》推广曲）［正式版］"
        let target = song(full, "陳洛", "候鳥 - Single", 180_750)
        let match = song(official, "陈洛 (Chen Luo)", "候鸟", 180_000)
        #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: match, against: target)))
        let controls = [
            song(official, "陈洛 (Chen Luo)", "候鸟", 179_999),
            song(official, "陈洛 (Chen Luo)", nil, 180_000),
            song(official, "陈洛 (Chen Luo)", "別的單曲", 180_000),
            song(official, "陈洛 (Chen Luo)", "候鸟", nil),
            song(official, "Chen Luo", "候鸟", 180_000),
            song(official, "陈珞 (Chen Luo)", "候鸟", 180_000),
            song(official, "陈洛 (Chen Luo)", "候鸟", 180_000, versions: ["acoustic"]),
            song("潮声 (电影《另一座海》推广曲) [正式版]", "陈洛 (Chen Luo)", "候鸟", 180_000),
            song("潮声 (电影《长海之岸》推广曲) [演奏版]", "陈洛 (Chen Luo)", "候鸟", 180_000),
            song("潮声 (电影《长海之岸》推广曲) [现场版]", "陈洛 (Chen Luo)", "候鸟", 180_000),
            song("潮声 (电视剧《长海之岸》片尾曲)", "陈洛 (Chen Luo)", "候鸟", 180_000),
            song("潮声 (电影《长海之岸》推广曲) [正式版]", "陈洛 (with Another Artist) & 其他", "候鸟", 180_000)
        ]
        for control in controls {
            #expect(!matcher.mayAutomaticallyAccept(matcher.evidence(for: control, against: target)))
        }
        #expect(LyricMatcher.soundtrackSearchBase("Other Track (Radio Edit)") == nil)
        #expect(LyricMatcher.soundtrackSearchBase("潮聲 (電影《長海之岸》推廣曲) [演奏版]") == nil)
    }
}
