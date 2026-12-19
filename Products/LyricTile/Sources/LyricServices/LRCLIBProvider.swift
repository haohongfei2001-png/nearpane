import Foundation
import LyricCore

public struct LRCLIBConfiguration: Sendable {
    public var userAgent: String
    public var publicAppID: String?
    public var rights: LyricDomain.RightsEvidence
    public var releaseDisposition: LyricDomain.ProviderReleaseDisposition
    public var minimumRequestIntervalMS: Int64
    public init(userAgent: String = "LyricTile/1.0 (https://github.com/haohongfei2001-png/nearpane)",
                publicAppID: String? = nil, rights: LyricDomain.RightsEvidence? = nil,
                releaseDisposition: LyricDomain.ProviderReleaseDisposition = .internalResearch,
                minimumRequestIntervalMS: Int64 = 350) {
        self.userAgent = userAgent; self.publicAppID = publicAppID
        self.rights = rights ?? .init(apiAccess: .publishedTerms,
            apiEvidenceURL: URL(string: "https://lrclib.net/docs.txt"), contentRights: .unresolved,
            contentEvidenceURL: nil, reviewedAt: Date(timeIntervalSince1970: 1_795_651_200), evidenceRevision: "docs-2026-11-26",
            territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: "Lyrics via LRCLIB")
        self.releaseDisposition = releaseDisposition
        self.minimumRequestIntervalMS = max(0, minimumRequestIntervalMS)
    }
}

public struct RawLyricPayload: Sendable, Codable {
    public let format: LyricDomain.Format
    public let bytes: Data
    public init(format: LyricDomain.Format, bytes: Data) { self.format = format; self.bytes = bytes }
}

public actor LRCLIBProvider: LyricSourceProviding {
    private let configuration: LRCLIBConfiguration
    private let transport: any LyricsHTTPTransport
    private let gate = LyricsRequestGate()
    private let parser = LyricParser()
    private let matcher = LyricMatcher()
    private var nextRequestUptime: TimeInterval = 0
    private var blockedUntilUptime: TimeInterval = 0
    private var recordCache: [Int64: Record] = [:]
    private var recordOrder: [Int64] = []
    private var payloads: [String: RawLyricPayload] = [:]
    private var payloadOrder: [String] = []

    public init(configuration: LRCLIBConfiguration = .init(),
                transport: any LyricsHTTPTransport = URLSessionLyricsTransport()) {
        self.configuration = configuration; self.transport = transport
    }

    public func descriptor() -> LyricDomain.ProviderDescriptor {
        .init(providerID: "lrclib", displayName: "LRCLIB", codeLicenseSPDX: nil,
              rights: configuration.rights, releaseDisposition: configuration.releaseDisposition)
    }

    public func exact(_ request: LyricDomain.Request) async throws -> LyricDomain.Candidate? {
        try await exact(request, excluding: [])
    }

    func exact(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Candidate? {
        let recording = request.selection.recording
        if let platformID = recording.platformIDs.first(where: { $0.namespace == "lrclib" }),
           let id = Int64(platformID.value), id > 0 {
            do {
                let data = try await perform(path: "/api/get/\(id)", query: [])
                let record = try decodeRecord(data)
                guard record.id == id else { throw LyricDomain.SourceFailure.invalidServiceResponse }
                remember(record)
                if let candidate = try usableCandidate(record, request: request, excluding: excluding) { return candidate }
            } catch LyricDomain.SourceFailure.notFound { /* Continue with full metadata. */ }
        }
        guard let title = recording.title, !title.isEmpty, let artist = recording.artists.first, !artist.isEmpty else { return nil }
        var items = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if let album = recording.album, !album.isEmpty { items.append(.init(name: "album_name", value: album)) }
        if let duration = recording.durationMS, duration >= 1_000, duration <= 3_600_000 {
            items.append(.init(name: "duration", value: String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(duration) / 1_000)))
        }
        do {
            let data = try await perform(path: "/api/get", query: items)
            let record = try decodeRecord(data)
            remember(record)
            return try usableCandidate(record, request: request, excluding: excluding)
        } catch LyricDomain.SourceFailure.notFound { return nil }
    }

    public func search(_ request: LyricDomain.Request) async throws -> [LyricDomain.Candidate] {
        try await search(request, excluding: [])
    }

    func search(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> [LyricDomain.Candidate] {
        let recording = request.selection.recording
        guard let title = recording.title, !title.isEmpty else { return [] }
        let artist = recording.artists.first.flatMap { $0.isEmpty ? nil : $0 }
        var candidates: [LyricDomain.Candidate] = []
        var hadUnusablePayload = false
        var seenRecords = Set<String>()
        var seenQueries = Set<[String]>()
        let hasHan = LyricMatcher.containsHan(title) || LyricMatcher.containsHan(artist ?? "")
        var variants = [(title, artist)]
        if let base = LyricMatcher.featureBase(title) { variants.append((base, artist)) }
        if hasHan {
            for transform in ["Traditional-Simplified", "Simplified-Traditional"] {
                let script = StringTransform(rawValue: transform)
                variants.append((title.applyingTransform(script, reverse: false) ?? title,
                    artist.map { $0.applyingTransform(script, reverse: false) ?? $0 }))
            }
        }
        // Registered artists can be combined in one playback credit while
        // the lyrics catalogue indexes the primary artist alone. Try that
        // explicit credit before resorting to title-only discovery.
        let primaryVariants = variants.compactMap { queryTitle, queryArtist -> (String, String?)? in
            guard let queryArtist, let primary = LyricMatcher.primaryArtistQuery(queryArtist) else { return nil }
            return (queryTitle, primary)
        }
        variants.append(contentsOf: primaryVariants)
        // First ask for the normal full metadata. Only a miss merits further,
        // bounded queries. Try alternate scripts and primary artist credits
        // before the broader title-only search, still checking identity.
        for (queryTitle, queryArtist) in variants {
            guard seenQueries.insert([queryTitle, queryArtist ?? ""]).inserted else { continue }
            let found = try await searchRecords(title: queryTitle, artist: queryArtist,
                                               request: request, excluding: excluding)
            hadUnusablePayload = hadUnusablePayload || found.hadUnusablePayload
            for item in found.candidates where seenRecords.insert(item.providerRecordID).inserted { candidates.append(item) }
            if candidates.contains(where: { matcher.mayAutomaticallyAccept($0.evidence) }) {
                return candidates.sorted { rank($0) > rank($1) }
            }
        }
        // The offline alias table contains only reviewed, exact artist names.
        // A single targeted query before broad title-only discovery can find
        // records whose catalogue credit uses a different language. Identity
        // matching still requires independent recording evidence.
        if let artist, let alias = LyricMatcher.verifiedArtistQuery(artist),
           seenQueries.insert([title, alias]).inserted {
            let found = try await searchRecords(title: title, artist: alias,
                                               request: request, excluding: excluding)
            hadUnusablePayload = hadUnusablePayload || found.hadUnusablePayload
            for item in found.candidates {
                let evidence = item.evidence
                guard evidence.titleSimilarity == 1, evidence.mainArtistMatch == true,
                      !evidence.mainArtistConflict, !evidence.versionConflict,
                      evidence.durationDeltaMS.map({ $0 <= 5_000 }) ?? true else { continue }
                if seenRecords.insert(item.providerRecordID).inserted { candidates.append(item) }
            }
            if candidates.contains(where: { matcher.mayAutomaticallyAccept($0.evidence) }) {
                return candidates.sorted { rank($0) > rank($1) }
            }
        }
        if artist != nil {
            for (queryTitle, _) in variants {
                guard seenQueries.insert([queryTitle, ""]).inserted else { continue }
                let found = try await searchRecords(title: queryTitle, artist: nil,
                                                   request: request, excluding: excluding)
                hadUnusablePayload = hadUnusablePayload || found.hadUnusablePayload
                for item in found.candidates where item.evidence.titleSimilarity == 1 && !item.evidence.mainArtistConflict {
                    if seenRecords.insert(item.providerRecordID).inserted { candidates.append(item) }
                }
                if candidates.contains(where: { matcher.mayAutomaticallyAccept($0.evidence) }) { break }
            }
        }
        // The documented q search indexes keywords across title, artist
        // and album rather than restricting each word to its own field.
        // Use it only after the structured variants have no strong match.
        // At most two distinct title/primary-artist keywords: original and
        // (for Han metadata) one alternate script. Never relax identity.
        if !candidates.contains(where: { matcher.mayAutomaticallyAccept($0.evidence) }) {
            var seenKeywords = Set<String>()
            var remainingKeywords = 2
            for (queryTitle, queryArtist) in variants {
                guard remainingKeywords > 0 else { break }
                guard let queryArtist else { continue }
                let primary = LyricMatcher.primaryArtistQuery(queryArtist) ?? queryArtist
                let keyword = queryTitle + " " + primary
                guard seenKeywords.insert(keyword).inserted else { continue }
                remainingKeywords -= 1
                let found = try await searchRecords(query: [.init(name: "q", value: keyword)],
                                                   request: request, excluding: excluding)
                hadUnusablePayload = hadUnusablePayload || found.hadUnusablePayload
                for item in found.candidates {
                    let evidence = item.evidence
                    guard evidence.titleSimilarity == 1, evidence.mainArtistMatch == true,
                          !evidence.mainArtistConflict, !evidence.versionConflict,
                          evidence.durationDeltaMS.map({ $0 <= 5_000 }) ?? true else { continue }
                    if seenRecords.insert(item.providerRecordID).inserted { candidates.append(item) }
                }
                if candidates.contains(where: { matcher.mayAutomaticallyAccept($0.evidence) }) { break }
            }
        }
        // One final targeted discovery for a named film's full promotion
        // track. Do not include short TV edits or instrumental recordings:
        // every fallback hit still has to match the whole film edition.
        if !candidates.contains(where: { matcher.mayAutomaticallyAccept($0.evidence) }),
           let base = LyricMatcher.soundtrackSearchBase(title), let artist {
            let found = try await searchRecords(query: [.init(name: "q", value: base + " " + artist)],
                                                request: request, excluding: excluding)
            hadUnusablePayload = hadUnusablePayload || found.hadUnusablePayload
            for item in found.candidates where item.evidence.reasons.contains("exact_film_promotion_same_full_edition")
                && matcher.mayAutomaticallyAccept(item.evidence)
                && seenRecords.insert(item.providerRecordID).inserted {
                candidates.append(item)
            }
        }
        // Malformed lyrics are not evidence that a recording has no lyrics.
        // Try all existing, bounded metadata fallbacks before reporting this
        // source problem, and do not let the repository negative-cache it.
        if candidates.isEmpty, hadUnusablePayload { throw LyricDomain.SourceFailure.invalidServiceResponse }
        return candidates.sorted { rank($0) > rank($1) }
    }

    private func searchRecords(title: String, artist: String?, request: LyricDomain.Request,
                               excluding: Set<LyricContentRejection>) async throws
        -> (candidates: [LyricDomain.Candidate], hadUnusablePayload: Bool) {
        var items = [URLQueryItem(name: "track_name", value: title)]
        if let artist { items.append(.init(name: "artist_name", value: artist)) }
        return try await searchRecords(query: items, request: request, excluding: excluding)
    }

    private func searchRecords(query: [URLQueryItem], request: LyricDomain.Request,
                               excluding: Set<LyricContentRejection>) async throws
        -> (candidates: [LyricDomain.Candidate], hadUnusablePayload: Bool) {
        let data = try await perform(path: "/api/search", query: query)
        let records: [Record]
        do { records = try JSONDecoder().decode([Record].self, from: data) }
        catch { throw LyricDomain.SourceFailure.invalidServiceResponse }
        var candidates: [LyricDomain.Candidate] = []
        var hadUnusablePayload = false
        for record in records.prefix(40) {
            try Task.checkCancellation()
            do {
                guard let candidate = try usableCandidate(record, request: request, excluding: excluding) else { continue }
                remember(record)
                candidates.append(candidate)
            } catch LyricDomain.SourceFailure.invalidServiceResponse {
                hadUnusablePayload = true
            }
        }
        return (candidates, hadUnusablePayload)
    }

    public func fetch(_ candidate: LyricDomain.Candidate) async throws -> LyricDomain.Document {
        try await fetch(candidate, excluding: [])
    }

    func fetch(_ candidate: LyricDomain.Candidate, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Document {
        try Task.checkCancellation()
        guard candidate.providerID == "lrclib", let id = Int64(candidate.providerRecordID), id > 0 else {
            throw LyricDomain.SourceFailure.accessUnavailable
        }
        let record: Record
        if let cached = recordCache[id] { record = cached }
        else {
            let data = try await perform(path: "/api/get/\(id)", query: [])
            record = try decodeRecord(data)
        }
        guard record.id == id else { throw LyricDomain.SourceFailure.invalidServiceResponse }
        guard !record.isExcluded(by: excluding) else { throw LyricContentError.rejected }
        let evidence = matcher.evidence(for: record.identity, against: candidate.recording)
        guard evidence.titleSimilarity == 1, !evidence.mainArtistConflict, !evidence.versionConflict,
              evidence.durationDeltaMS.map({ $0 <= 2_000 }) ?? true else {
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        remember(record)
        return try document(record, for: candidate.request.selection.recording)
    }

    // Catalogue metadata can match perfectly while its nonempty lyric body
    // is malformed. Use the same parser during discovery and final fetch so
    // such a record cannot stop a later usable search result or appear as a
    // manual choice that is already known to be unreadable.
    private func usableCandidate(_ record: Record, request: LyricDomain.Request,
                                 excluding: Set<LyricContentRejection>) throws -> LyricDomain.Candidate? {
        guard record.hasUsablePayload, !record.isExcluded(by: excluding) else { return nil }
        _ = try document(record, for: request.selection.recording)
        return candidate(record, request: request)
    }

    private func document(_ record: Record, for target: LyricDomain.RecordingIdentity, retainPayload: Bool = true) throws -> LyricDomain.Document {
        try Task.checkCancellation()
        let id = record.id
        let source = LyricDomain.SourceProvenance(providerID: "lrclib", providerRecordID: String(id),
            sourceURL: URL(string: "https://lrclib.net/api/get/\(id)"), fetchedAt: Date(), revisionOrETag: nil,
            contributorCredit: nil, rights: configuration.rights)
        if record.instrumental {
            let raw = Data("lrclib:\(id):instrumental".utf8)
            return .init(id: UUID(), schemaVersion: 1, contentHash: ContentDigest.sha256(raw),
                recording: target, source: source, originalFormat: .lyricsfileV1Draft, timingLevel: .none,
                sourceTiming: .init(sourceAdvanceMS: 0, interpretation: .absent, rawOffset: nil), lanes: [], instrumental: true,
                matchedRecording: record.identity)
        }
        let formats: [(String?, LyricDomain.Format)] = [
            (record.lyricsfile, .lyricsfileV1Draft), (record.syncedLyrics, .lrc), (record.plainLyrics, .plainText)
        ]
        var lastFailure: (any Error)?
        for (text, format) in formats {
            guard let text, !text.isEmpty else { continue }
            try Task.checkCancellation()
            let bytes = Data(text.utf8)
            do {
                let parsed = try parser.parse(bytes, format: format, recording: target, source: source)
                let document = LyricDomain.Document(id: parsed.id, schemaVersion: parsed.schemaVersion,
                    contentHash: parsed.contentHash, recording: target, source: source,
                    originalFormat: parsed.originalFormat, timingLevel: parsed.timingLevel,
                    sourceTiming: parsed.sourceTiming, lanes: parsed.lanes, instrumental: parsed.instrumental,
                    matchedRecording: record.identity)
                if retainPayload { remember(payload: .init(format: format, bytes: bytes), hash: document.contentHash) }
                return document
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                lastFailure = error
            }
        }
        if lastFailure != nil { throw LyricDomain.SourceFailure.invalidServiceResponse }
        throw LyricDomain.SourceFailure.notFound
    }

    /// Some catalogues differ only in unused fallback fields or file headers.
    /// Compare the actual rendered lanes without changing the payload cache.
    func equivalentAutomaticCandidate(_ candidates: [LyricDomain.Candidate]) -> LyricDomain.Candidate? {
        guard candidates.count > 1,
              let firstID = Int64(candidates[0].providerRecordID),
              let first = recordCache[firstID] else { return nil }
        var reference: LyricDomain.Document?
        guard candidates.allSatisfy({ candidate in
            guard candidate.providerID == "lrclib", matcher.mayAutomaticallyAccept(candidate.evidence),
                  let id = Int64(candidate.providerRecordID), let record = recordCache[id] else { return false }
            if record.instrumental == first.instrumental && record.lyricsfile == first.lyricsfile
                && record.syncedLyrics == first.syncedLyrics && record.plainLyrics == first.plainLyrics { return true }
            guard candidates.count <= 8, candidates[0].evidence.albumMatch == true,
                  candidate.evidence.albumMatch == true, candidate.request == candidates[0].request else { return false }
            let target = candidate.request.selection.recording
            if reference == nil { reference = try? document(first, for: target, retainPayload: false) }
            guard let original = reference, !original.instrumental, original.timingLevel != .none,
                  !original.lanes.isEmpty, let other = try? document(record, for: target, retainPayload: false) else { return false }
            return original.timingLevel == other.timingLevel && original.sourceTiming == other.sourceTiming
                && original.lanes == other.lanes
        }) else { return nil }
        return candidates.max { rank($0) < rank($1) }
    }

    public func rawPayload(contentHash: String) -> RawLyricPayload? { payloads[contentHash] }

    public func clearMemoryCache() {
        recordCache.removeAll(); recordOrder.removeAll()
        payloads.removeAll(); payloadOrder.removeAll()
    }

    private func perform(path: String, query: [URLQueryItem]) async throws -> Data {
        try await gate.acquire()
        do {
            let result = try await performSerial(path: path, query: query)
            await gate.release()
            return result
        } catch {
            await gate.release()
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw error
        }
    }
    private func performSerial(path: String, query: [URLQueryItem]) async throws -> Data {
        try Task.checkCancellation()
        let now = ProcessInfo.processInfo.systemUptime
        if blockedUntilUptime > now {
            throw LyricDomain.SourceFailure.rateLimited(retryAfterSeconds: secondsRemaining(blockedUntilUptime - now))
        }
        if nextRequestUptime > now {
            try await Task.sleep(for: .seconds(nextRequestUptime - now))
        }
        var components = URLComponents()
        components.scheme = "https"; components.host = "lrclib.net"; components.path = path
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url, !configuration.userAgent.isEmpty else {
            throw LyricDomain.SourceFailure.accessUnavailable
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"; request.timeoutInterval = 12
        request.setValue(configuration.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let appID = configuration.publicAppID { request.setValue(appID, forHTTPHeaderField: "Lrclib-App-Id") }
        defer {
            // A failed transfer still consumes a request interval; outages must not cause a burst.
            nextRequestUptime = ProcessInfo.processInfo.systemUptime + Double(configuration.minimumRequestIntervalMS) / 1_000
        }
        let response: LyricsHTTPResponse
        do { response = try await transport.get(request) }
        catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw LyricDomain.SourceFailure.transportUnavailable
        }
        if response.status == 429 || response.status == 503 {
            let retry = retryDelay(response.headers["retry-after"])
            let jitter = min(30, retry * Double.random(in: 0...0.3))
            blockedUntilUptime = ProcessInfo.processInfo.systemUptime + retry + jitter
            if response.status == 429 {
                throw LyricDomain.SourceFailure.rateLimited(retryAfterSeconds: secondsRemaining(retry + jitter))
            }
            throw LyricDomain.SourceFailure.transportUnavailable
        }
        if response.status == 404 { throw LyricDomain.SourceFailure.notFound }
        if response.status == 401 || response.status == 403 { throw LyricDomain.SourceFailure.accessUnavailable }
        guard response.status == 200 else { throw LyricDomain.SourceFailure.transportUnavailable }
        guard response.body.count <= 8 * 1024 * 1024,
              response.headers["content-type"]?.lowercased().contains("json") == true else {
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        return response.body
    }
    private func retryDelay(_ raw: String?) -> Double {
        guard let raw else { return 60 }
        if let numeric = Double(raw), numeric.isFinite, numeric >= 0 { return max(1, numeric) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: raw) { return max(1, date.timeIntervalSinceNow) }
        return 60
    }
    private func secondsRemaining(_ value: Double) -> Int64 {
        value >= Double(Int64.max) ? Int64.max : max(1, Int64(value.rounded(.up)))
    }
    private func decodeRecord(_ data: Data) throws -> Record {
        do { return try JSONDecoder().decode(Record.self, from: data) }
        catch { throw LyricDomain.SourceFailure.invalidServiceResponse }
    }
    private func candidate(_ record: Record, request: LyricDomain.Request) -> LyricDomain.Candidate {
        let identity = record.identity
        return .init(request: request, providerID: "lrclib", providerRecordID: String(record.id), recording: identity,
            evidence: matcher.evidence(for: identity, against: request.selection.recording),
            availableTiming: record.hasWordSync == true ? .token : (record.syncedLyrics?.isEmpty == false ? .line : .none))
    }
    private func rank(_ candidate: LyricDomain.Candidate) -> Double {
        let e = candidate.evidence
        return (matcher.mayAutomaticallyAccept(e) ? 100 : 0) + (e.titleSimilarity ?? 0) * 20
            + (e.mainArtistMatch == true ? 10 : 0) + (e.albumMatch == true ? 3 : 0)
            - (e.versionConflict || e.mainArtistConflict ? 100 : 0)
            - Double(min(e.durationDeltaMS ?? 60_000, 60_000)) / 1_000
    }
    private func remember(_ record: Record) {
        recordCache[record.id] = record
        recordOrder.removeAll { $0 == record.id }; recordOrder.append(record.id)
        while recordOrder.count > 32 || recordCache.values.reduce(0, { $0 + $1.payloadBytes }) > 8 * 1024 * 1024 {
            recordCache.removeValue(forKey: recordOrder.removeFirst())
        }
    }
    private func remember(payload: RawLyricPayload, hash: String) {
        payloads[hash] = payload
        payloadOrder.removeAll { $0 == hash }; payloadOrder.append(hash)
        while payloadOrder.count > 16 || payloads.values.reduce(0, { $0 + $1.bytes.count }) > 16 * 1024 * 1024 {
            payloads.removeValue(forKey: payloadOrder.removeFirst())
        }
    }

    private struct Record: Decodable, Sendable {
        let id: Int64
        let trackName: String
        let artistName: String
        let albumName: String?
        let duration: Double?
        let instrumental: Bool
        let hasWordSync: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
        let lyricsfile: String?
        func isExcluded(by exclusions: Set<LyricContentRejection>) -> Bool {
            let denied = LyricContentPolicy.knownMismatches.union(exclusions)
            guard denied.contains(where: { $0.providerID == "lrclib" && $0.recordID == String(id) }) else { return false }
            let payloads = instrumental ? ["lrclib:\(id):instrumental"]
                : [lyricsfile, syncedLyrics, plainLyrics].compactMap { $0 }.filter { !$0.isEmpty }
            return payloads.contains { text in
                denied.contains(.init(providerID: "lrclib", recordID: String(id), contentHash: ContentDigest.sha256(Data(text.utf8))))
            }
        }
        var hasUsablePayload: Bool {
            instrumental || [lyricsfile, syncedLyrics, plainLyrics].contains {
                $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }
        }
        var payloadBytes: Int {
            (lyricsfile?.utf8.count ?? 0) + (syncedLyrics?.utf8.count ?? 0) + (plainLyrics?.utf8.count ?? 0)
        }
        var identity: LyricDomain.RecordingIdentity {
            let milliseconds: Int64? = duration.flatMap { seconds in
                guard seconds.isFinite, seconds >= 0, seconds * 1_000 < Double(Int64.max) else { return nil }
                return Int64((seconds * 1_000).rounded())
            }
            return .init(fingerprint: "lrclib:\(id)", platformIDs: [.init(namespace: "lrclib", value: String(id))],
                isrc: nil, title: trackName, artists: [artistName], album: albumName,
                durationMS: milliseconds, versionTags: [])
        }
    }
}

