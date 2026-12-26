import Foundation

extension SaytileStore {
    /// The reader searches preferred revisions. Explicit history lookup also
    /// accepts a draft or any past revision on one original recording.
    public func naturalArchivePage(_ window: TimelineWindow, query: String, pinnedOnly: Bool,
                                   limit: Int, includeHistory: Bool = true) throws -> TimelineParagraphPage {
        if query.isEmpty || (includeHistory && query.unicodeScalars.count == 1 && query != " ") {
            return try archiveParagraphPage(window, query: query, filter: pinnedOnly ? .pinned : .all, limit: limit)
        }
        let ascending: Bool, start: Int64
        switch window {
        case .latest: ascending = false; start = .max
        case .ending(let key): ascending = false; start = key
        case .starting(let key): ascending = true; start = key
        }

        let capacity = max(1, min(limit, 128))
        let (predicate, values): (String, [StoreDatabase.Value]) = includeHistory
            ? Self.archivePredicate(query: query, filter: .all)
            : ("instr(lower(v.text), lower(?)) > 0", [.text(query)])
        let anchor = query.unicodeScalars.first(where: { $0 != " " }).map { String($0) } ?? ""
        let tail = query.unicodeScalars.last(where: { $0 != " " }).map { String($0) } ?? ""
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
                             count(*) AS members, max(r.pinned) AS pinned, max((\(predicate))) AS direct,
                             max(CASE WHEN r.audio_state='available' AND r.total_frames>0 THEN 1 ELSE 0 END) AS audio
                      FROM timeline_paragraphs p INDEXED BY paragraph_members
                      CROSS JOIN transcript_timeline t ON t.position=p.position
                      CROSS JOIN recordings r ON r.id=t.recording_id
                      LEFT JOIN revisions v ON v.id=r.preferred_revision
                      WHERE p.paragraph_start \(comparison) ? AND r.deleted=0
                      GROUP BY p.paragraph_start
                      HAVING \(pin) (direct=1 OR (count(nullif(v.text,''))>1
                        AND max(instr(lower(v.text),lower(?)))>0 AND max(instr(lower(v.text),lower(?)))>0))
                      ORDER BY p.paragraph_start \(direction) LIMIT 32
                    )
                    SELECT c.*,coalesce(a.recording_id,f.recording_id) AS first_id,
                           a.started,a.group_start,g.started AS group_date,g.day,g.utc_offset
                    FROM candidates c JOIN transcript_timeline f ON f.position=c.first_pos
                    JOIN transcript_timeline a ON a.position=c.id JOIN transcript_timeline g ON g.position=a.group_start
                    ORDER BY c.id \(direction)
                    """, values + [.int(cursor), .text(anchor), .text(tail)])
                guard let last = rows.last?["id"].flatMap(Int64.init) else { break }
                let uncertain = rows.compactMap { row -> Int64? in
                    row["direct"] == "1" ? nil : row["id"].flatMap(Int64.init)
                }
                let joined = try matchingJoinedParagraphs(uncertain, query: query)
                for row in rows {
                    guard let id = row["id"].flatMap(Int64.init) else { throw StoreError.invalidBoundary }
                    guard row["direct"] == "1" || joined.contains(id) else { continue }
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
            if VoiceTranscriptFlow.join(parts).range(of: query, options: .caseInsensitive) != nil {
                result.insert(id)
            }
        }
        return result
    }

    /// The current transcript has no match. Use the same literal search as
    /// archiveParagraphPage, restricted to this paragraph, to locate a revision
    /// or draft without materializing every revision in the archive.
    public func archiveMatchPosition(paragraphID: Int64, query: String) throws -> Int64? {
        guard !query.isEmpty else { return nil }
        let (predicate, values) = Self.archivePredicate(query: query, filter: .all)
        let rows = try db.rows("""
            SELECT p.position FROM timeline_paragraphs p
            JOIN transcript_timeline t ON t.position=p.position
            JOIN recordings r ON r.id=t.recording_id
            WHERE p.paragraph_start=? AND r.deleted=0 AND (\(predicate))
            ORDER BY p.position LIMIT 1
            """, [.int(paragraphID)] + values)
        return rows.first?["position"].flatMap(Int64.init)
    }
}
