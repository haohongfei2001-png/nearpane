import Foundation

struct FileArchiveSnapshot: Sendable {
    let files: [SavedTrayFile]
    let order: [UUID]
    let originHints: [UUID: String]
    let allIDs: Set<UUID>
}

/// File names and origin disambiguation change with the inventory, not with a
/// selection, drag, or attachment status update. Keep that work off the UI
/// actor and reuse it while the user searches or operates on existing rows.
actor FileArchiveIndex {
    private var revision: UInt64?
    private var files: [SavedTrayFile] = []
    private var allIDs = Set<UUID>()
    private var originHints: [UUID: String] = [:]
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
            originHints: originHints, allIDs: allIDs)
        query = normalized
        result = snapshot
        return snapshot
    }
}
