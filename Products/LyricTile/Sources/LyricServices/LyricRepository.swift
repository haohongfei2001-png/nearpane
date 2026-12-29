import Foundation
import Darwin
import LyricCore

public enum LyricResolution: Sendable {
    case document(LyricDomain.Document)
    case candidates([LyricDomain.Candidate])
    case notFound
}

public enum LyricRepositoryError: Error, LocalizedError, Sendable {
    case storageUnavailable, corruptIndex, corruptDocument, invalidAdjustment, untimed, indexFull
    public var errorDescription: String? {
        switch self {
        case .storageUnavailable: LyricLocalization.text("歌词存储暂时不可用。", "Lyric storage is temporarily unavailable.")
        case .corruptIndex: LyricLocalization.text("歌词索引无法读取，原始绑定文件仍已保留。", "The lyric index could not be read. Your original saved lyric files are still kept.")
        case .corruptDocument: LyricLocalization.text("已保存的歌词文件无法读取。", "The saved lyric file could not be read.")
        case .untimed: LyricLocalization.text("这份歌词没有时间标记，无法校准。", "These lyrics have no timing information.")
        case .indexFull: LyricLocalization.text("歌词索引已满，本次更改未保存。", "The lyric index is full. Your change was not saved.")
        case .invalidAdjustment: LyricLocalization.text("歌词校准必须在提前或延后 10 秒以内。", "Lyric timing can be adjusted by up to 10 seconds earlier or later.")
        }
    }
}

public struct LyricCachePolicy: Sendable {
    public let maximumBytes: Int
    public let maximumEntries: Int
    public let maximumAgeSeconds: TimeInterval
    public init(maximumBytes: Int = 64 * 1024 * 1024, maximumEntries: Int = 256,
                maximumAgeSeconds: TimeInterval = 7 * 24 * 60 * 60) {
        self.maximumBytes = max(0, maximumBytes)
        self.maximumEntries = max(0, maximumEntries)
        self.maximumAgeSeconds = max(0, maximumAgeSeconds)
    }
}

/// Private local storage and bounded automatic cache. All file I/O runs on this actor, not MainActor.
/// Release optimization does not change access: onlineEnabled is the user's explicit preference.
public actor LyricRepository {
    private let storageURL: URL
    private let sources: [any ManagedLyricSource]
    private let sourceCacheIdentity: String
    private let policy: LyricCachePolicy
    private let parser = LyricParser()
    private let matcher = LyricMatcher()
    private var onlineEnabled: Bool
    private var loaded = false
    private var index = StoreIndex()
    private var active: SelectionKey?
    private var selectionRevision: UInt64 = 0
    private var onlineRevision: UInt64 = 0
    private var cacheEpoch: UInt64 = 0

    public init(storageURL: URL, onlineEnabled: Bool = true, cachePolicy: LyricCachePolicy = .init()) {
        self.storageURL = storageURL; self.onlineEnabled = onlineEnabled
        let sources: [any ManagedLyricSource] = [LRCLIBProvider(), NetEaseLyricsProvider()]
        self.sources = sources; self.sourceCacheIdentity = sources.map(\.cacheIdentity).joined(separator: "|")
        self.policy = cachePolicy
    }

    /// Explicit injection preserves the existing single-source contract and
    /// never silently adds real network sources to a caller's test transport.
    public init(storageURL: URL, onlineEnabled: Bool = true,
                provider: LRCLIBProvider, cachePolicy: LyricCachePolicy = .init()) {
        self.storageURL = storageURL; self.onlineEnabled = onlineEnabled
        self.sources = [provider]; self.sourceCacheIdentity = provider.cacheIdentity; self.policy = cachePolicy
    }

    init(storageURL: URL, onlineEnabled: Bool = true,
         sources: [any ManagedLyricSource], cachePolicy: LyricCachePolicy = .init()) {
        self.storageURL = storageURL; self.onlineEnabled = onlineEnabled
        self.sources = sources; self.sourceCacheIdentity = sources.map(\.cacheIdentity).joined(separator: "|")
        self.policy = cachePolicy
    }

    public func setOnlineEnabled(_ enabled: Bool) {
        guard onlineEnabled != enabled else { return }
        onlineEnabled = enabled
        onlineRevision &+= 1
    }

    public func resolve(_ selection: LyricDomain.Selection, ignoringNegativeCache: Bool = false) async throws -> LyricResolution {
        let lookup = try await resolveForPlayback(selection, ignoringNegativeCache: ignoringNegativeCache)
        return lookup.resolution
    }

    // An online source may also be the user's explicit choice. Report the
    // actual lookup path without rereading the index after an actor hop.
    public func resolveForPlayback(_ selection: LyricDomain.Selection, ignoringNegativeCache: Bool) async throws
        -> (resolution: LyricResolution, isBound: Bool, retryAfterSeconds: TimeInterval?) {
        try activate(selection)
        try loadIfNeeded()
        let fingerprint = selection.recording.fingerprint
        if let bound = index.bindings[fingerprint] {
            let document = try readDocument(file: bound, protected: true, for: selection.recording)
            // Keep the user's saved file even if its online source is now known
            // to be wrong. Local imports are never changed by source quarantine.
            if !isRejected(document, for: selection.recording) { return (.document(document), true, nil) }
        }
        let result = try await resolveAutomatic(selection, ignoringNegativeCache: ignoringNegativeCache)
        return (result.resolution, false, result.retryAfterSeconds)
    }

    private typealias AutomaticLookup = (resolution: LyricResolution, retryAfterSeconds: TimeInterval?)

    private func resolveAutomatic(_ selection: LyricDomain.Selection, ignoringNegativeCache: Bool) async throws -> AutomaticLookup {
        let cached = cachedDocument(for: selection.recording)
        if let cached, !cached.shouldRecheck { return (.document(cached.document), cached.retryAfterSeconds) }
        guard onlineEnabled else { return (.notFound, nil) }
        let negativeKey = negativeCacheKey(selection.recording)
        // A user explicitly trying again must reach the service. Positive
        // caches, saved bindings, online consent and provider rate limits still
        // apply; only the earlier "not found" shortcut is bypassed.
        if cached == nil, !ignoringNegativeCache,
           let until = index.notFoundUntil[negativeKey], until > Date() { return (.notFound, nil) }
        let state = networkRequestState
        let request = LyricDomain.Request(requestID: UUID(), selection: selection)
        var untimedFallback: (LyricDomain.Document, any ManagedLyricSource)?
        var instrumentalFallback: (LyricDomain.Document, any ManagedLyricSource)?
        var alternatives: [LyricDomain.Candidate] = []
        var seen = Set<CandidateKey>()
        var failure: (any Error)?
        var degradedRetryDelay: TimeInterval?
        for source in lookupSources(for: selection.recording) {
            try ensureNetworkCurrent(selection, state: state)
            do {
                let result = try await resolve(request, using: source, state: state)
                try ensureNetworkCurrent(selection, state: state)
                switch result {
                case .document(let document):
                    if document.instrumental {
                        // A catalogue can mark a matching record instrumental
                        // even when another catalogue has the actual lyrics.
                        if instrumentalFallback == nil { instrumentalFallback = (document, source) }
                    } else if document.timingLevel != .none {
                        try await cacheAutomatic(document, using: source, for: selection, state: state)
                        return (result, nil)
                    } else if untimedFallback == nil {
                        // Prefer synchronized words, but keep reliable plain text.
                        untimedFallback = (document, source)
                    }
                case .candidates(let candidates):
                    for candidate in candidates where seen.insert(CandidateKey(candidate)).inserted {
                        alternatives.append(candidate)
                    }
                case .notFound: break
                }
            } catch {
                // A source outage, unusable payload or unresolved version must
                // not hide a reliable result from another source. Selection,
                // cancellation and the user's offline choice are global.
                try ensureNetworkCurrent(selection, state: state)
                if error is CancellationError { throw error }
                if case LyricDomain.SourceFailure.staleGeneration = error { throw error }
                failure = recoveryFailure(error, previous: failure)
                if let delay = Self.plainTextRecoveryDelay(for: error) {
                    degradedRetryDelay = max(degradedRetryDelay ?? 0, delay)
                }
            }
        }
        // Rechecking an automatic plain-text fallback may promote it to
        // synchronized lyrics, but must not displace it with another plain
        // choice, an ambiguous match, or a failed/empty catalogue read.
        if let cached, Self.isPlainText(cached.document) {
            try ensureNetworkCurrent(selection, state: state)
            guard !isRejected(cached.document, for: selection.recording) else { throw LyricContentError.rejected }
            if state.cacheEpoch == cacheEpoch {
                updatePlainRecheck(cached, for: selection.recording, retryAfter: degradedRetryDelay)
            }
            return (.document(cached.document), degradedRetryDelay)
        }
        if let (document, source) = untimedFallback {
            try await cacheAutomatic(document, using: source, for: selection, state: state,
                                     plainRecheckDelay: degradedRetryDelay)
            return (.document(document), degradedRetryDelay)
        }
        if !alternatives.isEmpty { return (.candidates(orderedChoices(alternatives)), nil) }
        if let (document, source) = instrumentalFallback {
            // A temporary outage is not confirmation that no words exist.
            // Keep the currently usable status without persisting that guess.
            if failure == nil {
                try await cacheAutomatic(document, using: source, for: selection, state: state)
            }
            try ensureNetworkCurrent(selection, state: state)
            guard !isRejected(document, for: selection.recording) else { throw LyricContentError.rejected }
            let retry = degradedRetryDelay.map { max(300, $0) }
            if let cached, cached.document.instrumental, state.cacheEpoch == cacheEpoch {
                updateInstrumentalRecheck(cached, for: selection.recording, retryAfter: retry)
            }
            return (.document(document), retry)
        }
        if let cached {
            // A refresh of a legacy instrumental entry may yield no result
            // at all. Its original valid copy still works, including offline.
            try ensureNetworkCurrent(selection, state: state)
            guard !isRejected(cached.document, for: selection.recording) else {
                throw LyricContentError.rejected
            }
            let retry = degradedRetryDelay.map { max(300, $0) }
            if cached.document.instrumental, state.cacheEpoch == cacheEpoch {
                updateInstrumentalRecheck(cached, for: selection.recording, retryAfter: retry)
            }
            return (.document(cached.document), retry)
        }
        if let failure { throw failure }
        if sources.isEmpty { throw LyricDomain.SourceFailure.accessUnavailable }
        if state.cacheEpoch == cacheEpoch, hasSearchMetadata(selection.recording) {
            let previous = index.notFoundUntil
            index.notFoundUntil[negativeKey] = Date().addingTimeInterval(5 * 60)
            pruneNegativeEntries()
            // Cache a miss only after every configured source completed. An
            // unavailable source is retried when connectivity recovers.
            do { try saveIndex() }
            catch { index.notFoundUntil = previous }
        }
        return (.notFound, nil)
    }

    private static func isPlainText(_ document: LyricDomain.Document) -> Bool {
        !document.instrumental && document.timingLevel == .none
    }

    private static func plainTextRecoveryDelay(for error: any Error) -> TimeInterval? {
        // Ordinary text remains useful while the other source recovers.
        // Its background promotion is less urgent than an empty lyric board.
        guard let failure = error as? LyricDomain.SourceFailure else { return nil }
        switch failure {
        case .transportUnavailable: return 60
        case .rateLimited(let seconds): return max(60, Double(seconds))
        default: return nil
        }
    }

    private struct CandidateKey: Hashable {
        let providerID: String
        let recordID: String
        init(_ candidate: LyricDomain.Candidate) {
            providerID = candidate.providerID; recordID = candidate.providerRecordID
        }
    }

    private func lookupSources(for recording: LyricDomain.RecordingIdentity) -> [any ManagedLyricSource] {
        // Chinese catalogues should not wait behind several unsuccessful
        // LRCLIB variants. Exact matching remains identical for both sources.
        guard LyricMatcher.containsHan(recording.title ?? "") || recording.artists.contains(where: LyricMatcher.containsHan) else {
            return sources
        }
        return sources.filter { $0 is NetEaseLyricsProvider } + sources.filter { !($0 is NetEaseLyricsProvider) }
    }

    private func recoveryFailure(_ error: any Error, previous: (any Error)?) -> any Error {
        guard let previous else { return error }
        // The playback model retries transient failures. An earlier refused
        // or malformed source must not disable recovery of another source.
        if case LyricDomain.SourceFailure.transportUnavailable = previous { return previous }
        if case LyricDomain.SourceFailure.transportUnavailable = error { return error }
        if case LyricDomain.SourceFailure.rateLimited(let next) = error {
            if case LyricDomain.SourceFailure.rateLimited(let earlier) = previous, earlier <= next { return previous }
            return error
        }
        return previous
    }

    private func resolve(_ request: LyricDomain.Request, using provider: any ManagedLyricSource,
                         state: NetworkRequestState) async throws -> LyricResolution {
        let selection = request.selection
        let descriptor = await provider.descriptor()
        try ensureNetworkCurrent(selection, state: state)
        guard descriptor.releaseDisposition != .disabled else { throw LyricDomain.SourceFailure.accessUnavailable }
        var exactAlternative: LyricDomain.Candidate?
        var exactResponseWasUnusable = false
        do {
            if let exact = try await provider.exact(request, excluding: rejections(for: selection.recording)) {
                try ensureNetworkCurrent(selection, state: state)
                if matcher.mayAutomaticallyAccept(exact.evidence) {
                    return .document(try await fetchAutomaticDocument(exact, using: provider, state: state))
                }
                exactAlternative = exact
            }
        } catch LyricDomain.SourceFailure.invalidServiceResponse {
            // An unusable exact response must not hide a valid alternative
            // returned by the ordinary metadata/script search. Network,
            // cancellation and identity-generation failures still propagate.
            exactResponseWasUnusable = true
        }
        try ensureNetworkCurrent(selection, state: state)
        var candidates = try await provider.search(request, excluding: rejections(for: selection.recording))
        try ensureNetworkCurrent(selection, state: state)
        if let exactAlternative, !candidates.contains(where: { CandidateKey($0) == CandidateKey(exactAlternative) }) {
            candidates.append(exactAlternative)
        }
        let accepted = candidates.filter { matcher.mayAutomaticallyAccept($0.evidence) }
        if accepted.count == 1 { return .document(try await fetchAutomaticDocument(accepted[0], using: provider, state: state)) }
        // Duplicate catalogue entries should not force users into a manual
        // choice when one is uniquely supported by the actual playing album.
        let matchingAlbum = accepted.filter { $0.evidence.albumMatch == true }
        if matchingAlbum.count == 1 { return .document(try await fetchAutomaticDocument(matchingAlbum[0], using: provider, state: state)) }
        if accepted.count > 1 {
            if let unique = matcher.albumTieBreaker(accepted) {
                return .document(try await fetchAutomaticDocument(unique, using: provider, state: state))
            }
            let equivalent = await provider.equivalentAutomaticCandidate(matchingAlbum.isEmpty ? accepted : matchingAlbum)
            try ensureNetworkCurrent(selection, state: state)
            if let equivalent { return .document(try await fetchAutomaticDocument(equivalent, using: provider, state: state)) }
        }
        if !candidates.isEmpty { return .candidates(candidates) }
        if exactResponseWasUnusable { throw LyricDomain.SourceFailure.invalidServiceResponse }
        return .notFound
    }

    /// An explicit "choose version" action bypasses bindings and positive/negative cache preference.
    public func searchCandidates(for selection: LyricDomain.Selection) async throws -> [LyricDomain.Candidate] {
        try activate(selection)
        try loadIfNeeded()
        guard onlineEnabled else { throw LyricDomain.SourceFailure.accessUnavailable }
        let state = networkRequestState
        let request = LyricDomain.Request(requestID: UUID(), selection: selection)
        var candidates: [LyricDomain.Candidate] = []
        var seen = Set<CandidateKey>()
        var failure: (any Error)?
        for source in sources {
            do {
                let descriptor = await source.descriptor()
                try ensureNetworkCurrent(selection, state: state)
                guard descriptor.releaseDisposition != .disabled else { throw LyricDomain.SourceFailure.accessUnavailable }
                let found = try await source.search(request, excluding: rejections(for: selection.recording))
                try ensureNetworkCurrent(selection, state: state)
                for candidate in found where seen.insert(CandidateKey(candidate)).inserted { candidates.append(candidate) }
            } catch {
                try ensureNetworkCurrent(selection, state: state)
                if error is CancellationError { throw error }
                if case LyricDomain.SourceFailure.staleGeneration = error { throw error }
                failure = recoveryFailure(error, previous: failure)
            }
        }
        if candidates.isEmpty, let failure { throw failure }
        return orderedChoices(candidates)
    }

    /// Compare across catalogues rather than listing one service's entire
    /// page before an exact match from the next. Never discard manual choices.
    private func orderedChoices(_ items: [LyricDomain.Candidate]) -> [LyricDomain.Candidate] {
        func rank(_ item: LyricDomain.Candidate) -> (Int, Int, Int, Int, Int64) {
            let e = item.evidence
            let compatible = !e.mainArtistConflict && !e.versionConflict && e.titleSimilarity == 1
            return (matcher.mayAutomaticallyAccept(e) ? 0 : compatible ? 1 : 2,
                    e.albumMatch == true ? 0 : 1, e.mainArtistMatch == true ? 0 : 1,
                    item.availableTiming == .none ? 1 : 0, e.durationDeltaMS ?? .max)
        }
        return items.sorted { rank($0) < rank($1) }
    }

    public func fetch(_ candidate: LyricDomain.Candidate) async throws -> LyricDomain.Document {
        try ensureCurrent(candidate.request.selection)
        guard onlineEnabled else { throw LyricDomain.SourceFailure.accessUnavailable }
        // A manual choice only becomes authoritative after bind succeeds.
        // Its download must not evict the previous automatic version.
        let state = networkRequestState
        let provider = try await source(for: candidate.providerID)
        return try await fetchDocument(candidate, using: provider, state: state)
    }

    public func importLyrics(_ data: Data, format: LyricDomain.Format,
                             for selection: LyricDomain.Selection) async throws -> LyricDomain.Document {
        try activate(selection)
        try loadIfNeeded()
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .userProvidedUnverified, contentEvidenceURL: nil, reviewedAt: Date(),
            evidenceRevision: nil, territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: "本地歌词")
        let source = LyricDomain.SourceProvenance(providerID: "local", providerRecordID: nil, sourceURL: nil,
            fetchedAt: Date(), revisionOrETag: nil, contributorCredit: nil, rights: rights)
        let document = try parser.parse(data, format: format, recording: selection.recording, source: source)
        try ensureCurrent(selection)
        return try storeBinding(document, raw: .init(format: format, bytes: data), for: selection.recording)
    }

    public func bind(_ document: LyricDomain.Document, to recording: LyricDomain.RecordingIdentity) async throws {
        try loadIfNeeded()
        let raw = await rawPayload(for: document)
        try Task.checkCancellation()
        guard !isRejected(document, for: recording) else { throw LyricContentError.rejected }
        try storeBinding(document, raw: raw, for: recording)
    }

    /// Explicitly withdraw this source version for this recording. Keep all
    /// imported/bound files and timing adjustments; only detach this binding.
    /// This user decision survives restart and clearing the automatic cache.
    public func reject(_ document: LyricDomain.Document, for recording: LyricDomain.RecordingIdentity) throws {
        try loadIfNeeded()
        guard document.recording.fingerprint == recording.fingerprint,
              let rejection = LyricContentRejection(document) else { throw LyricRepositoryError.corruptDocument }
        let previous = index
        var rejected = index.rejections ?? [:]
        rejected[recording.fingerprint, default: []].insert(rejection)
        guard rejected.values.reduce(0, { $0 + $1.count }) <= 10_000 else { throw LyricRepositoryError.storageUnavailable }
        index.rejections = rejected
        let automatic = index.automatic.removeValue(forKey: recording.fingerprint)
        if let binding = index.bindings[recording.fingerprint],
           let saved = try? readDocument(file: binding, protected: true, for: recording),
           LyricContentRejection(saved) == rejection {
            index.bindings.removeValue(forKey: recording.fingerprint)
        }
        index.notFoundUntil.removeValue(forKey: negativeCacheKey(recording))
        do { try saveIndex(reclaimAutomaticSpace: true) }
        catch { index = previous; throw error }
        if let automatic,
           !index.automatic.values.contains(where: { $0.file == automatic.file }) {
            try? removeEnvelope(file: automatic.file)
        }
        if active?.fingerprint == recording.fingerprint { selectionRevision &+= 1 }
    }

    public func adjustment(for recording: LyricDomain.RecordingIdentity,
                           document: LyricDomain.Document) async -> LyricDomain.UserTimingAdjustment? {
        do { try loadIfNeeded() } catch { return nil }
        guard document.supportsTimingAdjustment, recording.fingerprint == document.recording.fingerprint,
              let value = index.adjustments[adjustmentKey(recording, document)],
              LyricDomain.UserTimingAdjustment.allowedAdvanceMS.contains(value) else { return nil }
        return .init(recordingFingerprint: recording.fingerprint, documentContentHash: document.contentHash,
                     userAdvanceMS: value)
    }

    public func setAdvance(_ milliseconds: Int64, for recording: LyricDomain.RecordingIdentity,
                           document: LyricDomain.Document) async throws {
        guard document.supportsTimingAdjustment else { throw LyricRepositoryError.untimed }
        guard recording.fingerprint == document.recording.fingerprint,
              LyricDomain.UserTimingAdjustment.allowedAdvanceMS.contains(milliseconds)
        else { throw LyricRepositoryError.invalidAdjustment }
        try loadIfNeeded()
        let key = adjustmentKey(recording, document)
        let previous = index.adjustments[key]
        index.adjustments[key] = milliseconds == 0 ? nil : milliseconds
        do { try saveIndex(reclaimAutomaticSpace: true) }
        catch { index.adjustments[key] = previous; throw error }
    }

    // Consult the index from before pruning. A known automatic copy can
    // share a name with a binding. A stray namesake without that provenance
    // might be a recovery copy and must not be adopted as cache.
    private func unverifiedNamesakes(in snapshot: StoreIndex) -> Set<String> {
        Set(snapshot.bindings.values).subtracting(snapshot.automatic.values.map(\.file))
    }

    /// Only automatic artifacts are removed. User imports/bindings and their offsets are protected.
    public func clearCache() async throws {
        try loadIfNeeded()
        let previous = index
        index.automatic.removeAll(); index.notFoundUntil.removeAll()
        do { try saveIndex() }
        catch { index = previous; throw error }
        cacheEpoch &+= 1
        do {
            try createPrivateDirectory(automaticURL)
            let unverified = unverifiedNamesakes(in: previous)
            for file in try FileManager.default.contentsOfDirectory(at: automaticURL, includingPropertiesForKeys: nil)
                where !unverified.contains(file.lastPathComponent) {
                try removeEnvelope(file: file.lastPathComponent)
            }
        } catch { throw LyricRepositoryError.storageUnavailable }
        for source in sources { await source.clearMemoryCache() }
    }

    public func sourceDescriptors() async -> [LyricDomain.ProviderDescriptor] {
        var result: [LyricDomain.ProviderDescriptor] = []
        for source in sources { result.append(await source.descriptor()) }
        return result
    }

    public func sourceDescriptor() async -> LyricDomain.ProviderDescriptor {
        // Keep the legacy primary-source accessor; provenance on every actual
        // document identifies the source that supplied its words and timing.
        if let first = sources.first { return await first.descriptor() }
        return await LRCLIBProvider(configuration: .init(releaseDisposition: .disabled)).descriptor()
    }

    private func source(for providerID: String) async throws -> any ManagedLyricSource {
        for source in sources {
            let descriptor = await source.descriptor()
            if descriptor.providerID == providerID, descriptor.releaseDisposition != .disabled { return source }
        }
        throw LyricDomain.SourceFailure.accessUnavailable
    }

    private func rawPayload(for document: LyricDomain.Document) async -> RawLyricPayload? {
        guard let source = try? await source(for: document.source.providerID) else { return nil }
        return await source.rawPayload(contentHash: document.contentHash)
    }

    private func fetchDocument(_ candidate: LyricDomain.Candidate, using provider: any ManagedLyricSource,
                               state: NetworkRequestState) async throws -> LyricDomain.Document {
        let selection = candidate.request.selection
        try loadIfNeeded()
        try ensureNetworkCurrent(selection, state: state)
        let document = try await provider.fetch(candidate, excluding: rejections(for: selection.recording))
        try ensureNetworkCurrent(selection, state: state)
        guard document.source.providerID == candidate.providerID,
              document.source.providerRecordID == candidate.providerRecordID else {
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        guard !isRejected(document, for: selection.recording) else { throw LyricContentError.rejected }
        return document
    }

    private func fetchAutomaticDocument(_ candidate: LyricDomain.Candidate, using provider: any ManagedLyricSource,
                               state: NetworkRequestState) async throws -> LyricDomain.Document {
        let document = try await fetchDocument(candidate, using: provider, state: state)
        // A refreshed provider record may have different metadata from its
        // earlier search candidate. Recheck the playing recording before
        // presenting or caching an automatic result, including strict alias
        // evidence. Explicit user choices still use fetchDocument directly.
        guard let matched = document.matchedRecording,
              matcher.mayAutomaticallyAccept(matcher.evidence(for: matched,
                  against: candidate.request.selection.recording)) else {
            throw LyricDomain.SourceFailure.invalidServiceResponse
        }
        return document
    }

    private func cacheAutomatic(_ document: LyricDomain.Document, using provider: any ManagedLyricSource,
                                for selection: LyricDomain.Selection, state: NetworkRequestState,
                                plainRecheckDelay: TimeInterval? = nil) async throws {
        let raw = await provider.rawPayload(contentHash: document.contentHash)
        try ensureNetworkCurrent(selection, state: state)
        // Rejection may have occurred while asking the provider for raw bytes.
        guard !isRejected(document, for: selection.recording) else { throw LyricContentError.rejected }
        if state.cacheEpoch == cacheEpoch {
            // Playback can still use a verified network response when the
            // optional offline cache cannot commit it.
            try? storeAutomatic(document, raw: raw, plainRecheckDelay: plainRecheckDelay)
        }
    }

    private func activate(_ selection: LyricDomain.Selection) throws {
        try Task.checkCancellation()
        let key = SelectionKey(selection)
        if let active, active.bundleID == key.bundleID, active.sessionID == key.sessionID,
           key.generation < active.generation { throw LyricDomain.SourceFailure.staleGeneration }
        if active != key { selectionRevision &+= 1 }
        active = key
    }
    private func ensureCurrent(_ selection: LyricDomain.Selection) throws {
        try Task.checkCancellation()
        guard active == SelectionKey(selection) else { throw LyricDomain.SourceFailure.staleGeneration }
    }
    private func ensureNetworkCurrent(_ selection: LyricDomain.Selection, state: NetworkRequestState) throws {
        try ensureCurrent(selection)
        guard selectionRevision == state.selectionRevision else { throw LyricDomain.SourceFailure.staleGeneration }
        // Re-enabling lookup must not revive work from before the user's offline choice.
        guard onlineEnabled, onlineRevision == state.onlineRevision else { throw CancellationError() }
    }
    private var networkRequestState: NetworkRequestState {
        .init(selectionRevision: selectionRevision, onlineRevision: onlineRevision, cacheEpoch: cacheEpoch)
    }
    private struct NetworkRequestState {
        let selectionRevision: UInt64
        let onlineRevision: UInt64
        let cacheEpoch: UInt64
    }
    private struct SelectionKey: Equatable {
        let bundleID: String; let sessionID: UUID; let generation: UInt64
        let fingerprint: String
        init(_ selection: LyricDomain.Selection) {
            bundleID = selection.playerBundleID; sessionID = selection.sessionID; generation = selection.generation
            fingerprint = selection.recording.fingerprint
        }
    }

    private var automaticURL: URL { storageURL.appendingPathComponent("Automatic", isDirectory: true) }
    private var protectedURL: URL { storageURL.appendingPathComponent("Bindings", isDirectory: true) }
    private var indexURL: URL { storageURL.appendingPathComponent("index-v1.json") }
    private static let maximumDocumentBytes = 32 * 1024 * 1024
    private let maximumIndexBytes = 4 * 1024 * 1024

    private struct CacheEntry: Codable {
        let file: String
        let bytes: Int
        var accessedAt: Date
        let expiresAt: Date
        // Absent in older indexes. After a partial check this is the next
        // permitted attempt; after confirmation it equals the cache expiry.
        var instrumentalRecheckAfter: Date? = nil
        // Backward-compatible. Missing plain-text records predate the
        // explicit distinction between a confirmed untimed result and
        // fallback caused by a temporary outage of another source.
        var plainRecheckAfter: Date? = nil
    }
    private struct StoreIndex: Codable {
        var version = 1
        var automatic: [String: CacheEntry] = [:]
        var bindings: [String: String] = [:]
        var adjustments: [String: Int64] = [:]
        var notFoundUntil: [String: Date] = [:]
        // Optional for backward-compatible decoding of the 0.0.0 index.
        var rejections: [String: Set<LyricContentRejection>]?
        // Only discard malformed, reproducible cache metadata. The complete
        // user-owned part must decode strictly, including saved rejections.
        var discardedCacheMetadata = false
        private enum CodingKeys: String, CodingKey {
            case version, automatic, bindings, adjustments, notFoundUntil, rejections
        }
        private struct EntryKey: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
        init() {}
        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            version = try box.decode(Int.self, forKey: .version)
            bindings = try box.decode([String: String].self, forKey: .bindings)
            adjustments = try box.decode([String: Int64].self, forKey: .adjustments)
            rejections = try box.decodeIfPresent([String: Set<LyricContentRejection>].self, forKey: .rejections)
            if let entries = try? box.nestedContainer(keyedBy: EntryKey.self, forKey: .automatic) {
                for key in entries.allKeys {
                    guard let entry = try? entries.decode(CacheEntry.self, forKey: key),
                          entry.bytes >= 0, entry.bytes <= LyricRepository.maximumDocumentBytes else {
                        discardedCacheMetadata = true
                        continue
                    }
                    automatic[key.stringValue] = entry
                }
            } else { discardedCacheMetadata = true }
            if let entries = try? box.decode([String: Date].self, forKey: .notFoundUntil) {
                notFoundUntil = entries
            } else { discardedCacheMetadata = true }
        }
    }
    private struct Envelope: Codable {
        let document: LyricDomain.Document
        let raw: RawLyricPayload?
    }

    private func loadIfNeeded() throws {
        guard !loaded else { return }
        do {
            try createPrivateDirectory(storageURL)
            if FileManager.default.fileExists(atPath: indexURL.path) {
                let bytes = try boundedRead(indexURL, maximum: maximumIndexBytes)
                let saved: StoreIndex
                do { saved = try JSONDecoder().decode(StoreIndex.self, from: bytes) }
                catch { throw LyricRepositoryError.corruptIndex }
                guard validIndex(saved) else { throw LyricRepositoryError.corruptIndex }
                index = saved
            }
            // The automatic cache is optional, not a prerequisite to reading
            // bindings or obtaining verified network lyrics. Binding writes
            // retry their own directory creation and surface real failures.
            try? createPrivateDirectory(automaticURL)
            try? createPrivateDirectory(protectedURL)
            loaded = true
            let previous = index
            pruneAutomatic()
            pruneNegativeEntries()
            if previous.automatic.count != index.automatic.count ||
                previous.notFoundUntil.count != index.notFoundUntil.count || previous.discardedCacheMetadata {
                do { try saveIndex() }
                catch { index = previous }
            }
            // Only delete unreferenced automatic material after its index is
            // durable. Failed repair must preserve the old on-disk evidence.
            if !index.discardedCacheMetadata,
               let files = try? FileManager.default.contentsOfDirectory(at: automaticURL, includingPropertiesForKeys: nil) {
                let referenced = Set(index.automatic.values.map(\.file)).union(unverifiedNamesakes(in: previous))
                for file in files where !referenced.contains(file.lastPathComponent) {
                    // This directory may contain unrelated recovery files;
                    // only reap names created by the automatic envelope store.
                    try? removeEnvelope(file: file.lastPathComponent)
                }
            }
        } catch let error as LyricRepositoryError { throw error }
        catch { throw LyricRepositoryError.storageUnavailable }
    }
    private func createPrivateDirectory(_ url: URL) throws {
        var info = stat()
        if lstat(url.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR else { throw LyricRepositoryError.storageUnavailable }
            return
        }
        guard errno == ENOENT else { throw LyricRepositoryError.storageUnavailable }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
    private func boundedRead(_ url: URL, maximum: Int) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber, size.int64Value >= 0,
              size.int64Value <= Int64(maximum) else { throw LyricRepositoryError.corruptDocument }
        let bytes = try Data(contentsOf: url)
        guard bytes.count <= maximum else { throw LyricRepositoryError.corruptDocument }
        return bytes
    }
    // The byte ceiling is enforced on both read and write. Older releases
    // could write more than 10k bindings or 20k offsets. These are valid user
    // data within that same ceiling and must survive a cold restart.
    private func validIndex(_ value: StoreIndex) -> Bool {
        value.version == 1 && value.automatic.values.allSatisfy {
            $0.bytes >= 0 && $0.bytes <= Self.maximumDocumentBytes
        }
    }
    private func saveIndex(reclaimAutomaticSpace: Bool = false) throws {
        guard validIndex(index) else { throw LyricRepositoryError.corruptIndex }
        let temp = storageURL.appendingPathComponent(".index-" + UUID().uuidString)
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            var replacement = index
            replacement.discardedCacheMetadata = false
            var data = try encoder.encode(replacement)
            // User choices take precedence over every recomputable lookup
            // cache. Never discard a binding, offset or rejection to fit.
            if data.count > maximumIndexBytes && reclaimAutomaticSpace {
                replacement.notFoundUntil.removeAll()
                data = try encoder.encode(replacement)
                if data.count > maximumIndexBytes {
                    // Remove only enough of the least recently used copies.
                    // Estimate their exact encoded contribution without
                    // repeatedly encoding a multi-megabyte user index.
                    let excess = data.count - maximumIndexBytes
                    var removedBytes = 0
                    let oldest = replacement.automatic.sorted { $0.value.accessedAt < $1.value.accessedAt }
                    for (key, entry) in oldest {
                        removedBytes += max(0, try encoder.encode([key: entry]).count - 2)
                        replacement.automatic.removeValue(forKey: key)
                        if removedBytes >= excess { break }
                    }
                    data = try encoder.encode(replacement)
                }
            }
            guard data.count <= maximumIndexBytes else { throw LyricRepositoryError.indexFull }
            try data.write(to: temp, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temp) }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            guard rename(temp.path, indexURL.path) == 0 else { throw LyricRepositoryError.storageUnavailable }
            let obsolete = Set(index.automatic.values.map(\.file))
                .subtracting(replacement.automatic.values.map(\.file))
            index = replacement
            for file in obsolete { try? removeEnvelope(file: file) }
        } catch let error as LyricRepositoryError { throw error }
        catch { throw LyricRepositoryError.storageUnavailable }
    }
    private func filename(_ document: LyricDomain.Document) -> String {
        ContentDigest.sha256("\(document.source.providerID)|\(document.source.providerRecordID ?? "local")|\(document.recording.fingerprint)|\(document.contentHash)|\(document.originalFormat.rawValue)|\(document.schemaVersion)") + ".json"
    }
    private func safeURL(file: String, protected: Bool) throws -> URL {
        guard file.count == 69, file.hasSuffix(".json"), file.dropLast(5).allSatisfy(\.isHexDigit) else {
            throw LyricRepositoryError.corruptDocument
        }
        return (protected ? protectedURL : automaticURL).appendingPathComponent(file)
    }
    /// An automatic copy and a saved binding can have the same file name.
    /// Anchor removal to the actual directory, even if its path changed
    /// since load. An envelope is a regular file, never a tree to recurse into.
    private func removeEnvelope(file: String, protected: Bool = false) throws {
        guard let url = try? safeURL(file: file, protected: protected) else { return }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let root = open(storageURL.path, flags)
        guard root >= 0 else { throw LyricRepositoryError.storageUnavailable }
        defer { close(root) }
        let directory = openat(root, url.deletingLastPathComponent().lastPathComponent, flags)
        guard directory >= 0 else { throw LyricRepositoryError.storageUnavailable }
        defer { close(directory) }
        var info = stat()
        guard fstatat(directory, file, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return }
            throw LyricRepositoryError.storageUnavailable
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return }
        if unlinkat(directory, file, 0) != 0 && errno != ENOENT { throw LyricRepositoryError.storageUnavailable }
    }
    private func writeEnvelope(_ document: LyricDomain.Document, raw: RawLyricPayload?, protected: Bool) throws -> (String, Int) {
        var file = filename(document)
        // Never overwrite a committed body before the index is published,
        // even for identical bytes parsed with different settings or metadata.
        let alreadyReferenced = protected ? index.bindings.values.contains(file)
            : index.automatic.values.contains(where: { $0.file == file })
        if alreadyReferenced {
            file = ContentDigest.sha256(file + UUID().uuidString) + ".json"
        }
        do {
            try createPrivateDirectory(protected ? protectedURL : automaticURL)
            let data = try JSONEncoder().encode(Envelope(document: document, raw: raw))
            guard data.count <= Self.maximumDocumentBytes else { throw LyricRepositoryError.storageUnavailable }
            // A detached manual revision may still occupy its original name.
            if protected, FileManager.default.fileExists(atPath: try safeURL(file: file, protected: true).path) {
                file = ContentDigest.sha256(file + UUID().uuidString) + ".json"
            }
            try data.write(to: safeURL(file: file, protected: protected), options: .atomic)
            return (file, data.count)
        } catch { throw LyricRepositoryError.storageUnavailable }
    }
    private func readDocument(file: String, protected: Bool,
                              for recording: LyricDomain.RecordingIdentity) throws -> LyricDomain.Document {
        do {
            let bytes = try boundedRead(safeURL(file: file, protected: protected), maximum: Self.maximumDocumentBytes)
            let envelope = try JSONDecoder().decode(Envelope.self, from: bytes)
            let document = envelope.document
            guard document.schemaVersion == 1, document.recording.fingerprint == recording.fingerprint else {
                throw LyricRepositoryError.corruptDocument
            }
            if !protected, document.source.providerID != "local" {
                // Fingerprint reuse or metadata enrichment must not relabel an
                // old automatic cache as the current song. User bindings remain
                // explicit and are never invalidated by this automatic policy.
                guard let matched = document.matchedRecording,
                      matcher.mayAutomaticallyAccept(matcher.evidence(for: matched, against: recording)) else {
                    throw LyricRepositoryError.corruptDocument
                }
            }
            if let raw = envelope.raw, ContentDigest.sha256(raw.bytes) != document.contentHash {
                throw LyricRepositoryError.corruptDocument
            }
            try ParsedLyrics(lanes: document.lanes, timing: document.sourceTiming, instrumental: document.instrumental).validate()
            return rebind(document, to: recording)
        } catch { throw LyricRepositoryError.corruptDocument }
    }
    private func rebind(_ document: LyricDomain.Document, to recording: LyricDomain.RecordingIdentity) -> LyricDomain.Document {
        .init(id: document.id, schemaVersion: document.schemaVersion, contentHash: document.contentHash,
            recording: recording, source: document.source, originalFormat: document.originalFormat,
            timingLevel: document.timingLevel, sourceTiming: document.sourceTiming,
            lanes: document.lanes, instrumental: document.instrumental, matchedRecording: document.matchedRecording)
    }
    private struct CachedDocument {
        let document: LyricDomain.Document
        let file: String
        let shouldRecheck: Bool
        let retryAfterSeconds: TimeInterval?
    }

    private func cachedDocument(for recording: LyricDomain.RecordingIdentity) -> CachedDocument? {
        // Temporary read errors and incomplete player metadata are misses, not
        // proof that the saved bytes should be destroyed. An incompatible copy
        // stays ineligible until the player confirms it or a new one commits.
        let now = Date()
        guard var entry = index.automatic[recording.fingerprint], entry.expiresAt > now,
              let document = try? readDocument(file: entry.file, protected: false, for: recording),
              !isRejected(document, for: recording) else { return nil }
        let previous = entry
        let shouldVerifyInstrumental = document.instrumental && onlineEnabled && sources.count > 1
            && (entry.instrumentalRecheckAfter ?? .distantPast) <= now
        let plain = Self.isPlainText(document) && onlineEnabled && !sources.isEmpty
        let plainDeadline = entry.plainRecheckAfter ?? .distantPast
        // Old indexes receive one ordinary recheck when there are multiple
        // sources. New confirmed plain copies are reused until cache expiry.
        let shouldVerifyPlain = plain && (entry.plainRecheckAfter != nil || sources.count > 1)
            && plainDeadline <= now
        let instrumentalDeadline = entry.instrumentalRecheckAfter ?? .distantPast
        let pendingInstrumental = document.instrumental && onlineEnabled && sources.count > 1
            && instrumentalDeadline > now && instrumentalDeadline < entry.expiresAt
            ? instrumentalDeadline.timeIntervalSince(now) : nil
        let pendingPlain = plain && plainDeadline > now && plainDeadline < entry.expiresAt
            ? plainDeadline.timeIntervalSince(now) : nil
        entry.accessedAt = now
        // Reserve the retry before suspension. Restarts, failures and quick
        // track changes won't turn old cached labels into repeated requests.
        if shouldVerifyInstrumental { entry.instrumentalRecheckAfter = now.addingTimeInterval(5 * 60) }
        if shouldVerifyPlain { entry.plainRecheckAfter = now.addingTimeInterval(60) }
        index.automatic[recording.fingerprint] = entry
        do { try saveIndex() }
        catch {
            index.automatic[recording.fingerprint] = previous
            return .init(document: document, file: entry.file, shouldRecheck: false, retryAfterSeconds: nil)
        }
        return .init(document: document, file: entry.file,
                     shouldRecheck: shouldVerifyInstrumental || shouldVerifyPlain,
                     retryAfterSeconds: pendingPlain ?? pendingInstrumental)
    }
    private func updateInstrumentalRecheck(_ cached: CachedDocument, for recording: LyricDomain.RecordingIdentity,
                                           retryAfter: TimeInterval?) {
        let key = recording.fingerprint
        guard var entry = index.automatic[key], entry.file == cached.file else { return }
        let previous = entry
        entry.instrumentalRecheckAfter = retryAfter.map { Date().addingTimeInterval($0) } ?? entry.expiresAt
        index.automatic[key] = entry
        do { try saveIndex() }
        catch { index.automatic[key] = previous }
    }
    private func updatePlainRecheck(_ cached: CachedDocument, for recording: LyricDomain.RecordingIdentity,
                                    retryAfter: TimeInterval?) {
        let key = recording.fingerprint
        // An overlapping lookup or a cache clear might already have installed
        // a different body. Never touch a new cache record through the old one.
        guard var entry = index.automatic[key], entry.file == cached.file else { return }
        let previous = entry
        entry.plainRecheckAfter = retryAfter.map { Date().addingTimeInterval($0) } ?? entry.expiresAt
        index.automatic[key] = entry
        do { try saveIndex() }
        catch { index.automatic[key] = previous }
    }
    private func storeAutomatic(_ document: LyricDomain.Document, raw: RawLyricPayload?,
                                plainRecheckDelay: TimeInterval? = nil) throws {
        let rights = document.source.rights
        var lifetime = policy.maximumAgeSeconds
        if let permittedAge = rights.cacheMaxAgeSeconds { lifetime = min(lifetime, Double(max(0, permittedAge))) }
        if let expiry = rights.expiry { lifetime = min(lifetime, max(0, expiry.timeIntervalSinceNow)) }
        guard lifetime > 0, policy.maximumEntries > 0, policy.maximumBytes > 0 else { return }
        let previous = index
        let (file, bytes) = try writeEnvelope(document, raw: raw, protected: false)
        guard bytes <= policy.maximumBytes else {
            try? removeEnvelope(file: file)
            return
        }
        let now = Date()
        let expiresAt = now.addingTimeInterval(lifetime)
        index.automatic[document.recording.fingerprint] = .init(
            file: file, bytes: bytes, accessedAt: now, expiresAt: expiresAt,
            instrumentalRecheckAfter: document.instrumental ? expiresAt : nil,
            plainRecheckAfter: Self.isPlainText(document) ? (plainRecheckDelay.map { now.addingTimeInterval($0) } ?? expiresAt) : nil)
        index.notFoundUntil.removeValue(forKey: negativeCacheKey(document.recording))
        pruneAutomatic()
        do { try saveIndex() }
        catch {
            index = previous
            try? removeEnvelope(file: file)
            throw error
        }
        // Delete superseded/evicted files only once the replacement index
        // is durable. A crash before cleanup is handled on the next open.
        let retained = Set(index.automatic.values.map(\.file))
        for obsolete in Set(previous.automatic.values.map(\.file)).union([file]).subtracting(retained) {
            try? removeEnvelope(file: obsolete)
        }
    }
    @discardableResult private func storeBinding(_ document: LyricDomain.Document, raw: RawLyricPayload?,
                              for recording: LyricDomain.RecordingIdentity) throws -> LyricDomain.Document {
        let rebound = rebind(document, to: recording)
        // Both import and online selection are idempotent for a verified
        // current version. Fetch timestamps are not a content revision.
        if let file = index.bindings[recording.fingerprint],
           let saved = try? readDocument(file: file, protected: true, for: recording),
           saved.source.providerID == rebound.source.providerID,
           saved.source.providerRecordID == rebound.source.providerRecordID,
           saved.originalFormat == rebound.originalFormat, saved.contentHash == rebound.contentHash,
           saved.lanes == rebound.lanes, saved.instrumental == rebound.instrumental,
           saved.sourceTiming == rebound.sourceTiming, saved.timingLevel == rebound.timingLevel {
            if active?.fingerprint == recording.fingerprint { selectionRevision &+= 1 }
            return saved
        }
        let (file, _) = try writeEnvelope(rebound, raw: raw, protected: true)
        let previous = index
        index.bindings[recording.fingerprint] = file
        index.notFoundUntil.removeValue(forKey: negativeCacheKey(recording))
        do { try saveIndex(reclaimAutomaticSpace: true) }
        catch {
            index = previous
            if !previous.bindings.values.contains(file) {
                try? removeEnvelope(file: file, protected: true)
            }
            throw error
        }
        // Explicit user ownership wins over an automatic request already suspended on the provider.
        if active?.fingerprint == recording.fingerprint { selectionRevision &+= 1 }
        return rebound
    }
    private func pruneAutomatic() {
        let now = Date()
        index.automatic = index.automatic.filter { $0.value.expiresAt > now }
        let ordered = index.automatic.sorted { $0.value.accessedAt < $1.value.accessedAt }
        var total = index.automatic.values.reduce(0) { $0 + max(0, $1.bytes) }
        for (key, entry) in ordered {
            guard index.automatic.count > policy.maximumEntries || total > policy.maximumBytes else { break }
            index.automatic.removeValue(forKey: key)
            total -= max(0, entry.bytes)
        }
    }
    private func pruneNegativeEntries() {
        index.notFoundUntil = index.notFoundUntil.filter { $0.value > Date() }
        if index.notFoundUntil.count > 256 {
            let sorted = index.notFoundUntil.sorted { $0.value > $1.value }
            index.notFoundUntil = Dictionary(uniqueKeysWithValues: sorted.prefix(256).map { ($0.key, $0.value) })
        }
    }
    private func adjustmentKey(_ recording: LyricDomain.RecordingIdentity, _ document: LyricDomain.Document) -> String {
        ContentDigest.sha256(recording.fingerprint + "|" + document.contentHash)
    }
    private func negativeCacheKey(_ recording: LyricDomain.RecordingIdentity) -> String {
        // Metadata may arrive late without a generation change. A new real query must not inherit
        // the failure of an earlier incomplete query for the same persistent recording identity.
        let identifiers = recording.platformIDs.map {
            "\($0.namespace):\($0.storefront ?? ""):\($0.value)"
        }.sorted().joined(separator: "\u{1f}")
        var fields = [sourceCacheIdentity, recording.fingerprint, RecordingText.normalize(recording.title ?? ""),
                      recording.artists.map(RecordingText.normalize).joined(separator: "\u{1f}"),
                      RecordingText.normalize(recording.album ?? ""),
                      recording.durationMS.map(String.init) ?? "unknown", identifiers]
        let versions = recording.versionTags.map(RecordingText.normalize).filter { !$0.isEmpty }.sorted()
        if !versions.isEmpty { fields.append(versions.joined(separator: "\u{1f}")) }
        return ContentDigest.sha256(fields.joined(separator: "\u{1e}"))
    }
    private func hasSearchMetadata(_ recording: LyricDomain.RecordingIdentity) -> Bool {
        recording.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            && recording.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func rejections(for recording: LyricDomain.RecordingIdentity) -> Set<LyricContentRejection> {
        index.rejections?[recording.fingerprint] ?? []
    }

    private func isRejected(_ document: LyricDomain.Document, for recording: LyricDomain.RecordingIdentity) -> Bool {
        LyricContentPolicy.rejects(document, excluding: rejections(for: recording))
    }
}

