import Foundation

/// Fold the needle only. Ranges always refer to the original UTF-16 text
/// used by NSTextView, including when width folding changes its length.
public enum VoiceArchiveTextSearch {
    public static let options: String.CompareOptions = [.caseInsensitive, .widthInsensitive]

    public static func normalized(_ query: String) -> String {
        searchable(query).trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .widthInsensitive, locale: nil)
    }

    // Foundation width folding leaves U+3000 unchanged. Replace only that
    // one-unit space so hit offsets still map to the unmodified transcript.
    public static func searchable(_ text: String) -> String {
        text.contains("　") ? text.replacingOccurrences(of: "　", with: " ") : text
    }

    // Use the native editor's UTF-16 matching semantics for qualification,
    // historical hits and on-screen locations, including combining marks.
    public static func firstMatch(in text: String, query: String) -> NSRange? {
        let range = (searchable(text) as NSString).range(of: query, options: options)
        return range.location == NSNotFound ? nil : range
    }

    // Narrow candidates in SQLite before reading any text. Both ends can be
    // on different recordings. For scripts with complex folding, let Foundation
    // decide, without constructing SQL from untrusted punctuation.
    static func candidate(_ character: Character?) -> String {
        guard let character, character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return "*" }
        switch scalar.value {
        case 0x4e00...0x9fff:
            return "*[\(scalar)\u{f900}-\u{faff}]*"
        case 48...57:
            return "*[\(scalar)\(Unicode.Scalar(scalar.value + 0xfee0)!)]*"
        case 65...90, 97...122:
            let lower = scalar.value | 32
            let upper = lower - 32
            let variants = [lower, upper, lower + 0xfee0, upper + 0xfee0].compactMap(Unicode.Scalar.init)
            // Compatibility ligatures and letters may fold to ASCII.
            return "*[\(String(String.UnicodeScalarView(variants)))ßẞſK\u{fb00}-\u{fb06}]*"
        default:
            return "*"
        }
    }
}

extension SaytileStore {
    /// The reader searches preferred revisions. Explicit history lookup also
    /// accepts a draft or any past revision on one original recording.
    public func naturalArchivePage(_ window: TimelineWindow, query: String, pinnedOnly: Bool,
                                   limit: Int, includeHistory: Bool = true) throws -> TimelineParagraphPage {
        let query = VoiceArchiveTextSearch.normalized(query)
        if query.isEmpty {
            return try archiveParagraphPage(window, query: query, filter: pinnedOnly ? .pinned : .all, limit: limit)
        }
        let ascending: Bool, start: Int64
        switch window {
        case .latest: ascending = false; start = .max
        case .ending(let key): ascending = false; start = key
        case .starting(let key): ascending = true; start = key
        }

        let capacity = max(1, min(limit, 128))
        let anchor = VoiceArchiveTextSearch.candidate(query.first)
        let tail = VoiceArchiveTextSearch.candidate(query.last)
        let history = includeHistory ? """
            OR max(EXISTS (SELECT 1 FROM revisions s WHERE s.recording_id=r.id
                           AND s.id IS NOT r.preferred_revision AND s.text GLOB ? AND s.text GLOB ?)
                   OR EXISTS (SELECT 1 FROM editing_drafts d WHERE d.recording_id=r.id
                              AND d.text GLOB ? AND d.text GLOB ?))=1
            """ : ""
        let ends: [StoreDatabase.Value] = [.text(anchor), .text(tail)]
        let candidates = includeHistory ? ends + ends + ends : ends
        let pin = pinnedOnly ? "max(r.pinned)=1 AND" : ""

        func hits(from boundary: Int64, newer: Bool, count: Int) throws -> [TimelineParagraph] {
            let direction = newer ? "ASC" : "DESC"
            let comparison = newer ? ">=" : "<="
            var cursor = boundary
            var matches: [TimelineParagraph] = []
            while matches.count < count {
                try Task.checkCancellation()
                // Walk paragraph_members in key order. Starting with the live
                // recordings index instead would sort the archive on every batch.
                // A pin anywhere in the paragraph covers every live sibling.
                let rows = try db.rows("""
                    WITH candidates AS (
                      SELECT p.paragraph_start AS id, min(p.position) AS first_pos, max(p.position) AS last_pos,
                             count(*) AS members, max(r.pinned) AS pinned, max(instr(lower(v.text),lower(?))>0) AS direct,
                             max(CASE WHEN r.audio_state='available' AND r.total_frames>0 THEN 1 ELSE 0 END) AS audio
                      FROM timeline_paragraphs p INDEXED BY paragraph_members
                      CROSS JOIN transcript_timeline t ON t.position=p.position
                      CROSS JOIN recordings r ON r.id=t.recording_id
                      LEFT JOIN revisions v ON v.id=r.preferred_revision
                      WHERE p.paragraph_start \(comparison) ? AND r.deleted=0
                      GROUP BY p.paragraph_start
                      HAVING \(pin) (direct=1 OR (max(v.text GLOB ?)=1 AND max(v.text GLOB ?)=1) \(history))
                      ORDER BY p.paragraph_start \(direction) LIMIT 32
                    )
                    SELECT c.*,coalesce(a.recording_id,f.recording_id) AS first_id,
                           a.started,a.group_start,g.started AS group_date,g.day,g.utc_offset
                    FROM candidates c JOIN transcript_timeline f ON f.position=c.first_pos
                    JOIN transcript_timeline a ON a.position=c.id JOIN transcript_timeline g ON g.position=a.group_start
                    ORDER BY c.id \(direction)
                    """, [.text(query), .int(cursor)] + candidates)
                guard let last = rows.last?["id"].flatMap(Int64.init) else { break }
                // SQLite's instr also matches the "e" in "e" + combining
                // acute. It can nominate a candidate but cannot consume a
                // result slot. Advance by the raw cursor even on empty batches.
                let ids = rows.compactMap { $0["id"].flatMap(Int64.init) }
                var joined = try matchingJoinedParagraphs(ids, query: query)
                if includeHistory {
                    let unresolved = ids.filter { !joined.contains($0) }
                    joined.formUnion(try matchingHistory(unresolved, query: query).keys)
                }
                for row in rows {
                    guard let id = row["id"].flatMap(Int64.init) else { throw StoreError.invalidBoundary }
                    guard joined.contains(id) else { continue }
                    guard let first = row["first_id"].flatMap(UUID.init(uuidString:)),
                          let started = row["started"].flatMap(Double.init), let group = row["group_start"].flatMap(Int64.init),
                          let date = row["group_date"].flatMap(Double.init), let day = row["day"],
                          let offset = row["utc_offset"].flatMap(Int.init), let begin = row["first_pos"].flatMap(Int64.init),
                          let end = row["last_pos"].flatMap(Int64.init), let members = row["members"].flatMap(Int.init)
                    else { throw StoreError.invalidBoundary }
                    matches.append(TimelineParagraph(id: id, firstRecordingID: first,
                        started: Date(timeIntervalSince1970: started), group: group, groupStart: Date(timeIntervalSince1970: date),
                        groupDay: day, groupUTCOffset: offset, firstPosition: begin, lastPosition: end, memberCount: members,
                        isPinned: row["pinned"] == "1", hasAudio: row["audio"] == "1"))
                    if matches.count == count { break }
                }
                guard rows.count == 32, (newer ? last < .max : last > .min) else { break }
                cursor = newer ? last + 1 : last - 1
            }
            return matches
        }

        let found = try hits(from: start, newer: ascending, count: capacity + 1)
        var page = TimelineParagraphPage()
        guard let first = found.first else { return page }
        page.paragraphs = Array(found.prefix(capacity))
        if ascending {
            page.hasNewer = found.count > capacity
            if first.id > .min { page.hasOlder = try !hits(from: first.id - 1, newer: false, count: 1).isEmpty }
        } else {
            page.paragraphs.reverse()
            page.hasOlder = found.count > capacity
            if window != .latest, first.id < .max {
                page.hasNewer = try !hits(from: first.id + 1, newer: true, count: 1).isEmpty
            }
        }
        return page
    }

    /// Only the current text spans recordings. Never splice unrelated drafts
    /// and old versions together, even when their letters look like a match.
    private func matchingJoinedParagraphs(_ ids: [Int64], query: String) throws -> Set<Int64> {
        guard !ids.isEmpty else { return [] }
        try Task.checkCancellation()
        let slots = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let fragments = try db.rows("""
            SELECT p.paragraph_start AS id,v.text FROM timeline_paragraphs p INDEXED BY paragraph_members
            CROSS JOIN transcript_timeline t ON t.position=p.position CROSS JOIN recordings r ON r.id=t.recording_id
            CROSS JOIN revisions v ON v.id=r.preferred_revision
            WHERE r.deleted=0 AND p.paragraph_start IN (\(slots)) AND v.text<>''
            ORDER BY p.paragraph_start,p.position
            """, ids.map { .int($0) })
        var sections: [Int64: [String]] = [:]
        for row in fragments {
            guard let id = row["id"].flatMap(Int64.init), let text = row["text"] else {
                throw StoreError.invalidBoundary
            }
            sections[id, default: []].append(text)
        }
        var result = Set<Int64>()
        for (id, parts) in sections {
            try Task.checkCancellation()
            if VoiceArchiveTextSearch.firstMatch(in: VoiceTranscriptFlow.join(parts), query: query) != nil {
                result.insert(id)
            }
        }
        return result
    }

    /// Query past revisions and drafts only for unresolved candidates in the
    /// current batch. Never concatenate old revisions into a synthetic hit.
    private func matchingHistory(_ ids: [Int64], query: String) throws -> [Int64: Int64] {
        guard !ids.isEmpty else { return [:] }
        try Task.checkCancellation()
        let slots = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let ends: [StoreDatabase.Value] = [.text(VoiceArchiveTextSearch.candidate(query.first)),
                                          .text(VoiceArchiveTextSearch.candidate(query.last))]
        let rows = try db.rows("""
            WITH members AS (
                SELECT p.paragraph_start AS id,p.position,r.id AS recording,r.preferred_revision AS current_id
                FROM timeline_paragraphs p INDEXED BY paragraph_members
                JOIN transcript_timeline t ON t.position=p.position JOIN recordings r ON r.id=t.recording_id
                WHERE p.paragraph_start IN (\(slots)) AND r.deleted=0
            )
            SELECT m.id,m.position,s.text FROM members m JOIN revisions s ON s.recording_id=m.recording
            WHERE s.id IS NOT m.current_id AND s.text GLOB ? AND s.text GLOB ?
            UNION ALL
            SELECT m.id,m.position,d.text FROM members m JOIN editing_drafts d ON d.recording_id=m.recording
            WHERE d.text GLOB ? AND d.text GLOB ?
            ORDER BY 1,2
            """, ids.map { .int($0) } + ends + ends)
        var result = [Int64: Int64]()
        for row in rows {
            try Task.checkCancellation()
            guard let id = row["id"].flatMap(Int64.init), let position = row["position"].flatMap(Int64.init),
                  let text = row["text"] else { throw StoreError.invalidBoundary }
            if result[id] == nil, VoiceArchiveTextSearch.firstMatch(in: text, query: query) != nil {
                result[id] = position
            }
        }
        return result
    }

    public func archiveMatchPosition(paragraphID: Int64, query: String) throws -> Int64? {
        let query = VoiceArchiveTextSearch.normalized(query)
        guard !query.isEmpty else { return nil }
        return try matchingHistory([paragraphID], query: query)[paragraphID]
    }
}
