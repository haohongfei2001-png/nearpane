import Foundation

struct FileArchiveSnapshot: Sendable {
    let files: [SavedTrayFile]
    let order: [UUID]
    let originHints: [UUID: String]
    let latestVersionIDs: Set<UUID>
    let preciseTimestampIDs: Set<UUID>
    let ambiguousTimestampIDs: Set<UUID>
    let allIDs: Set<UUID>
}

/// File names and origin disambiguation change with the inventory, not with a
/// selection, drag, or attachment status update. Keep that work off the UI
/// actor and reuse it while the user searches or operates on existing rows.
actor FileArchiveIndex {
    private struct VersionGroupKey: Hashable {
        let name: String
        let sourcePath: String
    }

    private var revision: UInt64?
    private var files: [SavedTrayFile] = []
    private var allIDs = Set<UUID>()
    private var originHints: [UUID: String] = [:]
    private var latestVersionIDs = Set<UUID>()
    private var preciseTimestampIDs = Set<UUID>()
    private var ambiguousTimestampIDs = Set<UUID>()
    private var visibleCodes: [String: [SavedTrayFile]] = [:]
    private var query: String?
    private var result: FileArchiveSnapshot?

    func snapshot(files incoming: [SavedTrayFile], revision incomingRevision: UInt64,
                  query incomingQuery: String) throws -> FileArchiveSnapshot {
        try Task.checkCancellation()
        if revision != incomingRevision {
            if files != incoming {
                files = incoming
                allIDs = Set(incoming.map(\.id))
                // Use the complete archive even when only one of several
                // same-named records matches the current search.
                originHints = SavedTrayFile.originHints(in: incoming)
                // Unknown origins and renamed files from different original
                // paths cannot establish a common version lineage.
                let groups = Dictionary(grouping: incoming) { file in
                    VersionGroupKey(name: file.url.lastPathComponent,
                        sourcePath: file.importedFrom?.standardizedFileURL.path ?? "")
                }
                latestVersionIDs = []
                preciseTimestampIDs = []
                ambiguousTimestampIDs = []
                for group in groups.values where group.count > 1 {
                    // Keep the newest version identifiable even when the compact
                    // board and the archive use opposite visual scroll directions.
                    if group.first?.importedFrom?.isFileURL == true,
                       let newest = group.max(by: { $0.savedAt < $1.savedAt }),
                       group.lazy.filter({ $0.savedAt == newest.savedAt }).count == 1 {
                        // Equal timestamps do not prove which was last imported.
                        latestVersionIDs.insert(newest.id)
                    }
                    // Only add seconds when same-name versions from the same
                    // source were imported in the same displayed minute.
                    let minutes = Dictionary(grouping: group) {
                        Calendar.current.dateInterval(of: .minute, for: $0.savedAt)?.start ?? $0.savedAt
                    }
                    for sameMinute in minutes.values where sameMinute.count > 1 {
                        preciseTimestampIDs.formUnion(sameMinute.map(\.id))
                        let seconds = Dictionary(grouping: sameMinute) {
                            Calendar.current.dateInterval(of: .second, for: $0.savedAt)?.start ?? $0.savedAt
                        }
                        for sameSecond in seconds.values where sameSecond.count > 1 {
                            // A timestamp is a useful human cue, not a unique
                            // identity. Keep the visible code when time ties.
                            ambiguousTimestampIDs.formUnion(sameSecond.map(\.id))
                        }
                    }
                }
                visibleCodes = [:]
                for file in incoming {
                    if let code = file.visibleRecordCode(in: originHints[file.id]) {
                        visibleCodes[code.uppercased(), default: []].append(file)
                    }
                }
                query = nil
                result = nil
            }
            revision = incomingRevision
        }
        try Task.checkCancellation()
        let normalized = incomingQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query == normalized, let result { return result }

        let matching: [SavedTrayFile]
        if normalized.isEmpty {
            matching = files
        } else if let exact = visibleCodes[(normalized.hasPrefix("#") ? String(normalized.dropFirst()) : normalized).uppercased()] {
            // A complete visible record code takes precedence over substring
            // matches. If two groups share a short code, keep both in archive
            // order rather than guessing which record the user intended.
            matching = exact
        } else {
            var matches: [SavedTrayFile] = []
            for (index, file) in files.enumerated() {
                if index.isMultiple(of: 256) { try Task.checkCancellation() }
                let directory = file.importedFrom?.deletingLastPathComponent()
                let origin = directory.map { ($0.path as NSString).abbreviatingWithTildeInPath }
                if file.url.lastPathComponent.localizedStandardContains(normalized)
                    || originHints[file.id]?.localizedStandardContains(normalized) == true
                    || directory?.path.localizedStandardContains(normalized) == true
                    || origin?.localizedStandardContains(normalized) == true {
                    matches.append(file)
                }
            }
            matching = matches
        }
        try Task.checkCancellation()
        let snapshot = FileArchiveSnapshot(files: matching, order: matching.map(\.id),
            originHints: originHints, latestVersionIDs: latestVersionIDs,
            preciseTimestampIDs: preciseTimestampIDs, ambiguousTimestampIDs: ambiguousTimestampIDs, allIDs: allIDs)
        query = normalized
        result = snapshot
        return snapshot
    }
}
