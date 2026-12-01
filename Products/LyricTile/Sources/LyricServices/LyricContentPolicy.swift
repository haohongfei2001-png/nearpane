import Foundation
import LyricCore

/// A rejection concerns one published payload, not an artist, track, or every
/// future revision at the same provider ID. Corrected source bytes remain usable.
struct LyricContentRejection: Hashable, Codable, Sendable {
    let providerID: String
    let recordID: String
    let contentHash: String

    init(providerID: String, recordID: String, contentHash: String) {
        self.providerID = providerID; self.recordID = recordID; self.contentHash = contentHash
    }
    init?(_ document: LyricDomain.Document) {
        guard document.source.providerID != "local", let recordID = document.source.providerRecordID else { return nil }
        self.init(providerID: document.source.providerID, recordID: recordID, contentHash: document.contentHash)
    }
}

enum LyricContentError: Error, LocalizedError, Sendable {
    case rejected
    var errorDescription: String? {
        LyricLocalization.text("这份在线歌词与歌曲不符，已停止使用。可以选择其他版本或导入歌词。",
                               "These online lyrics do not match the song and are no longer used. Choose another version or import lyrics.")
    }
}

enum LyricContentPolicy {
    // Independently diagnosed against the author reference. Evidence and exact
    // response hashes: docs/verification/public-release-0.0.0/native/2026-11-29/
    // real-music-lyrics-source-mismatch-9e53cd4.json. Rechecked 2026-11-30.
    // The YAML, LRC and plain text are alternate encodings of the same wrong
    // words. Falling back to another encoding must not restore that content.
    static let knownMismatches: Set<LyricContentRejection> = Set([
        ("10481852", "1a1e9582dea796caea064c5228a81fdbe3ad3b7af05bb49198dcd7f8d0ce2319"),
        ("28965523", "9ca43c667e20d9eb9a65ae5d3b7b71e5f90b944b7ec4b6e03f2e4a9a8b616b2f"),
        ("10481852", "b5bc861edfa25dcebdea463326fdfbe127d15f4434848c6158e1ae57e981f8d3"),
        ("28965523", "b5bc861edfa25dcebdea463326fdfbe127d15f4434848c6158e1ae57e981f8d3"),
        ("10481852", "c5a65bf3dc43d732f6ab870a0d7f1ed31f4d649c761c98f7c877c701ac08a177"),
        ("28965523", "c5a65bf3dc43d732f6ab870a0d7f1ed31f4d649c761c98f7c877c701ac08a177")
    ].map { LyricContentRejection(providerID: "lrclib", recordID: $0.0, contentHash: $0.1) })

    static func rejects(_ document: LyricDomain.Document,
                        excluding: Set<LyricContentRejection> = []) -> Bool {
        guard let key = LyricContentRejection(document) else { return false }
        return knownMismatches.contains(key) || excluding.contains(key)
    }
}
