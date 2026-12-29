import Foundation

extension SaytileStore {
    /// The existing write timestamp distinguishes a newly typed identical draft.
    /// Read its unrounded value and the draft in the same SQLite snapshot.
    public func boardDraft(recordingID: UUID) throws -> (text: String, base: UUID?, stamp: String)? {
        try db.rows("""
            SELECT d.text,b.revision_id,printf('%!.26g',d.updated_at) AS stamp
            FROM editing_drafts d LEFT JOIN archive_draft_bases b USING(recording_id)
            JOIN recordings r ON r.id=d.recording_id WHERE d.recording_id=? AND r.deleted=0
            """, [.text(recordingID.uuidString)]).first.map {
                ($0["text"] ?? "", $0["revision_id"].flatMap(UUID.init(uuidString:)), $0["stamp"] ?? "")
            }
    }

    @discardableResult public func saveBoardDraft(recordingID: UUID, text: String, basedOn base: UUID?,
            checkingCurrent: Bool = false, previousText: String? = nil, previousStamp: String? = nil) throws -> String {
        try db.transaction {
            guard try recording(id: recordingID) != nil else { throw StoreError.missingRecording }
            if checkingCurrent, let current = try boardDraft(recordingID: recordingID) {
                guard current.base == base, current.stamp == previousStamp,
                      previousText?.utf16.elementsEqual(current.text.utf16) == true else {
                    throw StoreError.database("草稿已有变化，请重新核对。")
                }
            }
            try Self.persistArchiveDraft(text, id: recordingID, base: base, updateBase: true, in: db)
            guard let saved = try boardDraft(recordingID: recordingID) else { throw StoreError.missingRecording }
            return saved.stamp
        }
    }

    /// Both cancel and adopt-saved may retire only what this editor opened or wrote.
    /// The latter must additionally verify the human revision inside this transaction.
    public func discardMatchingBoardDraft(recordingID: UUID, previousText: String?, base: UUID?,
            stamp: String?, reviewed: Recording? = nil) throws -> String? {
        try db.transaction {
            if let reviewed {
                guard reviewed.id == recordingID, let row = try recording(id: recordingID) else {
                    throw StoreError.missingRecording
                }
                guard row.preferredRevisionID == reviewed.preferredRevisionID else {
                    throw StoreError.archiveEditingConflict(row)
                }
            }
            guard let draft = try boardDraft(recordingID: recordingID) else { return nil }
            guard draft.base == base, draft.stamp == stamp, previousText?.utf16.elementsEqual(draft.text.utf16) == true
            else { return draft.text }
            try clearDraft(recordingID: recordingID)
            return nil
        }
    }
}
