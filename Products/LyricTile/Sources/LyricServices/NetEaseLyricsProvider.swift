import Foundation
import LyricCore

public struct NetEaseLyricsConfiguration: Sendable {
    public var userAgent: String
    public var minimumRequestIntervalMS: Int64
    public var rights: LyricDomain.RightsEvidence
    public var releaseDisposition: LyricDomain.ProviderReleaseDisposition

    public init(userAgent: String = "Nearpane/0.0.16 (https://github.com/haohongfei2001-png/nearpane)",
                minimumRequestIntervalMS: Int64 = 350,
                rights: LyricDomain.RightsEvidence? = nil,
                releaseDisposition: LyricDomain.ProviderReleaseDisposition = .approvedPublicDefault) {
        self.userAgent = userAgent
        self.minimumRequestIntervalMS = max(0, minimumRequestIntervalMS)
        self.releaseDisposition = releaseDisposition
        // A working public endpoint is not evidence of a redistribution
        // licence. Keep the actual origin and unresolved rights explicit.
        self.rights = rights ?? .init(apiAccess: .unresolved, apiEvidenceURL: nil,
            contentRights: .unresolved, contentEvidenceURL: nil,
            reviewedAt: Date(timeIntervalSince1970: 1_797_465_600),
            evidenceRevision: "public-https-observation-2026-12-17", territories: [],
            expiry: nil, cacheMaxAgeSeconds: 24 * 60 * 60,
            attributionText: "Lyrics via NetEase Cloud Music")
    }
}

/// Ordinary, unauthenticated HTTPS catalogue and text-lyric requests. No
/// cookies, account tokens, audio URLs, request encryption or proxy service.
public actor NetEaseLyricsProvider: ManagedLyricSource {
    nonisolated var cacheIdentity: String { "netease:public-lookup-v1" }
    private let configuration: NetEaseLyricsConfiguration
    private let transport: any LyricsHTTPTransport
    private let gate = LyricsRequestGate()
    private let parser = LyricParser()
    private let matcher = LyricMatcher()
    private var nextRequestUptime: TimeInterval = 0
    private var blockedUntilUptime: TimeInterval = 0
    private var records: [Int64: Song] = [:]
    private var lyrics: [Int64: String] = [:]
    private var recordOrder: [Int64] = []
    private var payloads: [String: RawLyricPayload] = [:]
    private var payloadOrder: [String] = []

    public init(configuration: NetEaseLyricsConfiguration = .init(),
                transport: any LyricsHTTPTransport = URLSessionLyricsTransport(
                    maximumResponseBytes: 1_024 * 1_024, resourceTimeout: 8)) {
        self.configuration = configuration; self.transport = transport
    }

    public func descriptor() -> LyricDomain.ProviderDescriptor {
        .init(providerID: "netease", displayName: "NetEase Cloud Music", codeLicenseSPDX: nil,
              rights: configuration.rights, releaseDisposition: configuration.releaseDisposition)
    }

    func exact(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Candidate? {
        guard let value = request.selection.recording.platformIDs.first(where: { $0.namespace == "netease" }),
              let id = Int64(value.value), id > 0 else { return nil }
        do {
            let song = try await readSong(id)
            return try await usableCandidate(song, request: request, excluding: excluding, deadline: nil)
        } catch LyricDomain.SourceFailure.notFound { return nil }
    }

    public func search(_ request: LyricDomain.Request) async throws -> [LyricDomain.Candidate] {
        try await search(request, excluding: [])
    }

    func search(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> [LyricDomain.Candidate] {
        let queries = queryVariants(request.selection.recording)
        guard !queries.isEmpty else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        var attempted = Set<Int64>()
        var candidates: [LyricDomain.Candidate] = []
        var invalidPayload = false
        // A matching catalogue entry without usable words is not a successful
        // lookup. Try the remaining script/credit variants within one budget.
        for (index, query) in queries.enumerated() {
            do {
                let bytes = try await perform(path: "/api/search/get", query: [
                    .init(name: "s", value: query), .init(name: "type", value: "1"),
                    .init(name: "limit", value: "40"), .init(name: "offset", value: "0")], deadline: deadline)
                let response: SearchResponse = try decode(bytes)
                try checkCode(response.code)
                guard let result = response.result, result.songs != nil || result.songCount == 0 else {
                    throw LyricDomain.SourceFailure.invalidServiceResponse
                }
                // Score once per distinct recording. A dense first page of
                // covers must not starve a later script or artist variant.
                var page = Set<Int64>()
                let ordered = (result.songs ?? []).compactMap { song -> (Song, Double)? in
                    guard song.id > 0, !song.name.isEmpty, !attempted.contains(song.id),
                          page.insert(song.id).inserted else { return nil }
                    let match = evidence(song, request)
                    guard !match.mainArtistConflict, (match.titleSimilarity ?? 0) >= 0.7 else { return nil }
                    return (song, rank(match))
                }.sorted { $0.1 > $1.1 }
                // Reserve a fetch for each remaining spelling or credit.
                // Otherwise a dense first page can starve every intermediate
                // query, even if only that spelling returns the right song.
                let remaining = queries.count - index - 1
                let ceiling = 8 - max(remaining, index == 0 && remaining > 0 ? 2 : 0)
                for (song, _) in ordered.prefix(max(0, ceiling - attempted.count)) {
                    attempted.insert(song.id)
                    do {
                        if let candidate = try await usableCandidate(song, request: request,
                            excluding: excluding, deadline: deadline) { candidates.append(candidate) }
                    } catch LyricDomain.SourceFailure.notFound { continue }
                    catch LyricDomain.SourceFailure.invalidServiceResponse { invalidPayload = true }
                }
            } catch LyricDomain.SourceFailure.invalidServiceResponse {
                invalidPayload = true
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                if !candidates.isEmpty { return candidates }
                throw error
            }
            if candidates.contains(where: { matcher.mayAutomaticallyAccept($0.evidence) }) || attempted.count >= 8 { break }
        }
        if candidates.isEmpty, invalidPayload { throw LyricDomain.SourceFailure.invalidServiceResponse }
        return candidates
    }

    public func fetch(_ candidate: LyricDomain.Candidate) async throws -> LyricDomain.Document {
        try await fetch(candidate, excluding: [])
    }

    func fetch(_ candidate: LyricDomain.Candidate, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Document {
        guard candidate.providerID == "netease", let id = Int64(candidate.providerRecordID), id > 0 else {
            throw LyricDomain.SourceFailure.accessUnavailable
        }
        let song: Song
        if let cached = records[id] { song = cached }
        else { song = try await readSong(id) }
        let refreshed = matcher.evidence(for: song.identity, against: candidate.recording)
        guard refreshed.titleSimilarity == 1, !refreshed.mainArtistConflict, !refreshed.versionConflict,
              refreshed.durationDeltaMS.map({ $0 <= 2_000 }) ?? true else {
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        let document = try await document(song, target: candidate.request.selection.recording, deadline: nil)
        guard !LyricContentPolicy.rejects(document, excluding: excluding) else { throw LyricContentError.rejected }
        return document
    }

    func equivalentAutomaticCandidate(_ candidates: [LyricDomain.Candidate]) -> LyricDomain.Candidate? {
        guard candidates.count > 1,
              let first = Int64(candidates[0].providerRecordID), let bytes = lyrics[first] else { return nil }
        guard candidates.allSatisfy({ candidate in
            guard candidate.providerID == "netease", matcher.mayAutomaticallyAccept(candidate.evidence),
                  let id = Int64(candidate.providerRecordID), let other = lyrics[id] else { return false }
            if other == bytes { return true }
            return candidate.request == candidates[0].request && candidates[0].evidence.albumMatch == true
                && candidate.evidence.albumMatch == true && candidate.availableTiming == .line
                && Self.sameLyricsAfterCredits(bytes, other)
        }) else { return nil }
        return candidates.first
    }

    /// Compare only, never rewrite the document or discard its author credits.
    /// Both files must begin with the same two timed credit roles. Every
    /// following character (including offset, timestamps and blanks) must agree.
    static func sameLyricsAfterCredits(_ left: String, _ right: String) -> Bool {
        func lines(_ text: String) -> [Substring] {
            text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        }
        let a = lines(left), b = lines(right)
        guard a.count >= 10, a.count == b.count, a.dropFirst(2).elementsEqual(b.dropFirst(2)) else { return false }
        for (index, label) in ["作词", "作曲"].enumerated() {
            let pattern = #"^\[00:0[0-4](?:[.]\d{1,3})?\]\s*"# + label + #"\s*[:：]\s*"#
            let x = String(a[index]), y = String(b[index])
            guard let lhs = x.range(of: pattern, options: .regularExpression),
                  let rhs = y.range(of: pattern, options: .regularExpression),
                  x[lhs] == y[rhs], lhs.upperBound < x.endIndex, rhs.upperBound < y.endIndex,
                  !x[lhs.upperBound...].contains("["), !y[rhs.upperBound...].contains("[") else { return false }
        }
        return a.dropFirst(2).prefix(8).allSatisfy { $0.first == "[" }
    }

    public func rawPayload(contentHash: String) -> RawLyricPayload? { payloads[contentHash] }

    public func clearMemoryCache() {
        records.removeAll(); lyrics.removeAll(); recordOrder.removeAll()
        payloads.removeAll(); payloadOrder.removeAll()
    }

    private func usableCandidate(_ song: Song, request: LyricDomain.Request,
                                 excluding: Set<LyricContentRejection>, deadline: TimeInterval?) async throws -> LyricDomain.Candidate? {
        let document = try await document(song, target: request.selection.recording, deadline: deadline)
        guard !LyricContentPolicy.rejects(document, excluding: excluding) else { return nil }
        return .init(request: request, providerID: "netease", providerRecordID: String(song.id),
            recording: song.identity, evidence: evidence(song, request), availableTiming: document.timingLevel)
    }

    private func document(_ song: Song, target: LyricDomain.RecordingIdentity,
                          deadline: TimeInterval?) async throws -> LyricDomain.Document {
        try Task.checkCancellation()
        let text: String
        if let cached = lyrics[song.id] { text = cached }
        else {
            let bytes = try await perform(path: "/api/song/lyric", query: [
                .init(name: "id", value: String(song.id)), .init(name: "lv", value: "-1"),
                .init(name: "kv", value: "-1"), .init(name: "tv", value: "-1")], deadline: deadline)
            let response: LyricResponse = try decode(bytes)
            try checkCode(response.code)
            // Missing or placeholder words cannot establish an instrumental
            // recording. Leave that distinction to actual recording evidence.
            if response.uncollected == true || response.nolyric == true { throw LyricDomain.SourceFailure.notFound }
            guard let value = response.lrc?.lyric else { throw LyricDomain.SourceFailure.invalidServiceResponse }
            guard !Self.isPlaceholder(value) else {
                throw LyricDomain.SourceFailure.notFound
            }
            text = value
        }
        let source = LyricDomain.SourceProvenance(providerID: "netease", providerRecordID: String(song.id),
            sourceURL: URL(string: "https://music.163.com/song?id=\(song.id)"), fetchedAt: Date(),
            revisionOrETag: nil, contributorCredit: nil, rights: configuration.rights)
        // Preserve authored text and timing. Display-script conversion happens
        // in the shared presentation layer, not in provider bytes or hashes.
        let format: LyricDomain.Format = text.range(of: #"(?m)^\s*\[[+-]?\d+:"#,
            options: .regularExpression) == nil ? .plainText : .lrc
        let raw = Data(text.utf8)
        let parsed: LyricDomain.Document
        do { parsed = try parser.parse(raw, format: format, recording: target, source: source) }
        catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        let document = LyricDomain.Document(id: parsed.id, schemaVersion: parsed.schemaVersion,
            contentHash: parsed.contentHash, recording: target, source: source,
            originalFormat: parsed.originalFormat, timingLevel: parsed.timingLevel,
            sourceTiming: parsed.sourceTiming, lanes: parsed.lanes, instrumental: false,
            matchedRecording: song.identity)
        remember(song, text: text, payload: .init(format: format, bytes: raw), hash: document.contentHash)
        return document
    }

    private func readSong(_ id: Int64) async throws -> Song {
        let bytes = try await perform(path: "/api/song/detail", query: [
            .init(name: "id", value: String(id)), .init(name: "ids", value: "[\(id)]")], deadline: nil)
        let response: DetailResponse = try decode(bytes)
        try checkCode(response.code)
        guard let songs = response.songs else { throw LyricDomain.SourceFailure.invalidServiceResponse }
        guard let song = songs.first(where: { $0.id == id }) else {
            if songs.isEmpty { throw LyricDomain.SourceFailure.notFound }
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        guard !song.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        return song
    }

    private func queryVariants(_ recording: LyricDomain.RecordingIdentity) -> [String] {
        guard let title = recording.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return [] }
        let artist = recording.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var variants = [(title, artist)]
        if let base = LyricMatcher.featureBase(title) { variants.append((base, artist)) }
        if LyricMatcher.containsHan(title) || LyricMatcher.containsHan(artist) {
            for transform in ["Traditional-Simplified", "Simplified-Traditional"] {
                let script = StringTransform(rawValue: transform)
                variants.append((title.applyingTransform(script, reverse: false) ?? title,
                                 artist.applyingTransform(script, reverse: false) ?? artist))
            }
        }
        if let primary = LyricMatcher.primaryArtistQuery(artist) { variants.append((title, primary)) }
        if let alias = LyricMatcher.verifiedArtistQuery(artist) { variants.append((title, alias)) }
        // A combined query may fail on platform-specific credits. The
        // returned recording must still pass the full original identity check.
        if !artist.isEmpty { variants.append((title, "")) }
        var seen = Set<String>()
        let distinct = variants.compactMap { title, artist -> String? in
            let query = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
            return seen.insert(query).inserted ? query : nil
        }
        guard distinct.count > 4, !artist.isEmpty else { return Array(distinct.prefix(4)) }
        // Reserve one of the four requests for title-only recovery. Mixed
        // scripts and platform-specific credits can otherwise exhaust all
        // slots with artist-qualified queries. The full identity gate stays.
        return Array(distinct.filter { $0 != title }.prefix(3)) + [title]
    }

    private func evidence(_ song: Song, _ request: LyricDomain.Request) -> LyricDomain.MatchEvidence {
        matcher.evidence(for: song.identity, against: request.selection.recording)
    }

    private func rank(_ e: LyricDomain.MatchEvidence) -> Double {
        return (matcher.mayAutomaticallyAccept(e) ? 100 : 0) + (e.titleSimilarity ?? 0) * 20
            + (e.mainArtistMatch == true ? 10 : 0) + (e.albumMatch == true ? 3 : 0)
            - (e.versionConflict || e.mainArtistConflict ? 100 : 0)
            - Double(min(e.durationDeltaMS ?? 60_000, 60_000)) / 1_000
    }

    private static func isPlaceholder(_ text: String) -> Bool {
        let content = text.components(separatedBy: .newlines).map { row in
            row.replacingOccurrences(of: #"^(?:\[[^\]]*\])+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        guard !content.isEmpty else { return true }
        let placeholders = Set(["暂无歌词", "暂时没有歌词", "抱歉，暂无歌词", "纯音乐，请欣赏", "纯音乐，请您欣赏",
                                "此歌曲为没有填词的纯音乐，请您欣赏", "No lyrics"])
        return content.allSatisfy { placeholders.contains($0) }
    }

    private func remember(_ song: Song, text: String, payload: RawLyricPayload, hash: String) {
        records[song.id] = song; lyrics[song.id] = text
        recordOrder.removeAll { $0 == song.id }; recordOrder.append(song.id)
        while recordOrder.count > 32 || lyrics.values.reduce(0, { $0 + $1.utf8.count }) > 4 * 1_024 * 1_024 {
            let old = recordOrder.removeFirst(); records.removeValue(forKey: old); lyrics.removeValue(forKey: old)
        }
        payloads[hash] = payload
        payloadOrder.removeAll { $0 == hash }; payloadOrder.append(hash)
        while payloadOrder.count > 16 || payloads.values.reduce(0, { $0 + $1.bytes.count }) > 8 * 1_024 * 1_024 {
            payloads.removeValue(forKey: payloadOrder.removeFirst())
        }
    }

    private func perform(path: String, query: [URLQueryItem], deadline: TimeInterval?) async throws -> Data {
        try await gate.acquire()
        do {
            let bytes = try await performSerial(path: path, query: query, deadline: deadline)
            await gate.release(); return bytes
        } catch {
            await gate.release()
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    private func performSerial(path: String, query: [URLQueryItem], deadline: TimeInterval?) async throws -> Data {
        try Task.checkCancellation()
        guard configuration.releaseDisposition != .disabled, !configuration.userAgent.isEmpty else {
            throw LyricDomain.SourceFailure.accessUnavailable
        }
        let now = ProcessInfo.processInfo.systemUptime
        if blockedUntilUptime > now {
            throw LyricDomain.SourceFailure.rateLimited(retryAfterSeconds: Self.secondsRemaining(blockedUntilUptime - now))
        }
        if let deadline, max(now, nextRequestUptime) >= deadline { throw LyricDomain.SourceFailure.transportUnavailable }
        if nextRequestUptime > now { try await Task.sleep(for: .seconds(nextRequestUptime - now)) }
        try Task.checkCancellation()
        let remaining = deadline.map { $0 - ProcessInfo.processInfo.systemUptime } ?? 6
        guard remaining > 0 else { throw LyricDomain.SourceFailure.transportUnavailable }
        var components = URLComponents()
        components.scheme = "https"; components.host = "music.163.com"; components.path = path; components.queryItems = query
        guard let url = components.url else { throw LyricDomain.SourceFailure.accessUnavailable }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"; request.timeoutInterval = min(6, remaining)
        request.setValue(configuration.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        defer { nextRequestUptime = ProcessInfo.processInfo.systemUptime + Double(configuration.minimumRequestIntervalMS) / 1_000 }
        let response: LyricsHTTPResponse
        do { response = try await transport.get(request) }
        catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw LyricDomain.SourceFailure.transportUnavailable
        }
        try Task.checkCancellation()
        if response.status == 429 || response.status == 503 {
            let retry = Self.retryDelay(response.headers["retry-after"])
            blockedUntilUptime = ProcessInfo.processInfo.systemUptime + retry
            if response.status == 429 { throw LyricDomain.SourceFailure.rateLimited(retryAfterSeconds: Self.secondsRemaining(retry)) }
            throw LyricDomain.SourceFailure.transportUnavailable
        }
        if response.status == 404 { throw LyricDomain.SourceFailure.notFound }
        if response.status == 401 || response.status == 403 { throw LyricDomain.SourceFailure.accessUnavailable }
        guard response.status == 200 else { throw LyricDomain.SourceFailure.transportUnavailable }
        guard response.body.count <= 1_024 * 1_024,
              response.headers["content-type"]?.lowercased().contains("json") == true else {
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        return response.body
    }

    private static func retryDelay(_ value: String?) -> Double {
        guard let value else { return 60 }
        if let number = Double(value), number.isFinite, number >= 0 { return max(1, number) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format.date(from: value).map { max(1, $0.timeIntervalSinceNow) } ?? 60
    }

    private static func secondsRemaining(_ value: Double) -> Int64 {
        value >= Double(Int64.max) ? Int64.max : max(1, Int64(value.rounded(.up)))
    }

    private func checkCode(_ code: Int) throws {
        if code == 404 { throw LyricDomain.SourceFailure.notFound }
        if code == 401 || code == 403 { throw LyricDomain.SourceFailure.accessUnavailable }
        guard code == 200 else { throw LyricDomain.SourceFailure.invalidServiceResponse }
    }

    private func decode<T: Decodable>(_ bytes: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: bytes) }
        catch { throw LyricDomain.SourceFailure.invalidServiceResponse }
    }

    private struct SearchResponse: Decodable {
        let code: Int
        let result: Result?
        struct Result: Decodable { let songs: [Song]?; let songCount: Int? }
    }
    private struct DetailResponse: Decodable { let code: Int; let songs: [Song]? }
    private struct LyricResponse: Decodable {
        let code: Int
        let lrc: Text?
        let nolyric: Bool?
        let uncollected: Bool?
        struct Text: Decodable { let lyric: String? }
    }
    private struct Song: Decodable, Sendable {
        let id: Int64
        let name: String
        let artists: [Artist]
        let album: Album?
        let duration: Int64?
        struct Artist: Decodable, Sendable { let name: String }
        struct Album: Decodable, Sendable { let name: String? }
        var identity: LyricDomain.RecordingIdentity {
            .init(fingerprint: "netease:\(id)", platformIDs: [.init(namespace: "netease", value: String(id))],
                  isrc: nil, title: name, artists: artists.map(\.name), album: album?.name,
                  durationMS: duration.flatMap { $0 >= 0 ? $0 : nil }, versionTags: [])
        }
    }
}
