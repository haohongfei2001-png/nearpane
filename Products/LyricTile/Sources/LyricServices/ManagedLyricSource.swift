import Foundation
import LyricCore

/// The repository owns selection, user decisions and disk caches. Each source
/// owns only its HTTP contract and bounded in-memory catalogue/payload cache.
protocol ManagedLyricSource: LyricSourceProviding {
    /// Include the lookup implementation revision so a previous source set's
    /// negative result cannot suppress a newly available fallback.
    var cacheIdentity: String { get }
    func exact(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Candidate?
    func search(_ request: LyricDomain.Request, excluding: Set<LyricContentRejection>) async throws -> [LyricDomain.Candidate]
    func fetch(_ candidate: LyricDomain.Candidate, excluding: Set<LyricContentRejection>) async throws -> LyricDomain.Document
    func equivalentAutomaticCandidate(_ candidates: [LyricDomain.Candidate]) async -> LyricDomain.Candidate?
    func rawPayload(contentHash: String) async -> RawLyricPayload?
    func clearMemoryCache() async
}

extension LRCLIBProvider: ManagedLyricSource {
    nonisolated var cacheIdentity: String { "lrclib:lookup-v2" }
}
