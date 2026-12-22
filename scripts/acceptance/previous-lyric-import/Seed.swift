import Foundation
import LyricCore
import LyricServices

@main struct Seed {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileNoSuchFile) }
        let storage = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let repository = LyricRepository(storageURL: storage, onlineEnabled: false)
        let song = LyricDomain.RecordingIdentity(fingerprint: "nearpane-upgrade:local-lyric",
            platformIDs: [], isrc: nil, title: "Retained local recording", artists: ["Fixture"],
            album: nil, durationMS: 12_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: "com.apple.Music", sessionID: UUID(),
                                              generation: 1, recording: song)
        let data = Data("[00:00.00]First retained line\n[00:05.00]Second retained line\n".utf8)
        let original = try await repository.importLyrics(data, format: .lrc, for: selection)
        let reopened = LyricRepository(storageURL: storage, onlineEnabled: false)
        guard case .document(let saved) = try await reopened.resolve(selection),
              saved.contentHash == original.contentHash else { throw CocoaError(.fileReadCorruptFile) }
    }
}
