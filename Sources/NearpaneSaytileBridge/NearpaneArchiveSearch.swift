import Foundation

extension SaytileStore {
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
