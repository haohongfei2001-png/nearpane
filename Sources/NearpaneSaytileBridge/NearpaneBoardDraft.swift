import Foundation

extension SaytileStore {
    /// Keep the revision visible at edit entry, even if the warehouse commits
    /// before the first keystroke. Use the existing actor and draft schema.
    public func saveBoardDraft(recordingID: UUID, text: String, basedOn base: UUID?,
                               retrying: Bool = false, previousText: String? = nil) throws {
        try db.transaction {
            guard try recording(id: recordingID) != nil else { throw StoreError.missingRecording }
            // Recovery can run after another editor committed a draft on the same revision.
            // Compare inside the upsert transaction, including canonically equivalent edits.
            if retrying, let current = try archiveDraft(recordingID: recordingID) {
                guard current.base == base,
                      current.text.utf16.elementsEqual(text.utf16) ||
                      previousText?.utf16.elementsEqual(current.text.utf16) == true else {
                    throw StoreError.database("草稿已有变化，请重新核对。")
                }
            }
            try Self.persistArchiveDraft(text, id: recordingID, base: base, updateBase: true, in: db)
        }
    }

    /// Cancelling a rejected edit must not clear a replacement from another window.
    public func discardFailedBoardDraft(recordingID: UUID, previousText: String?, base: UUID?) throws -> String? {
        try db.transaction {
            guard let draft = try archiveDraft(recordingID: recordingID) else { return nil }
            guard draft.base == base, previousText?.utf16.elementsEqual(draft.text.utf16) == true
            else { return draft.text }
            try clearDraft(recordingID: recordingID)
            return nil
        }
    }

    /// Choosing the stored version may retire only the draft that was shown,
    /// and only while the stored revision is still the one under review.
    public func discardReviewedBoardDraft(recordingID: UUID, text: String, revision: UUID?) throws {
        try db.transaction {
            guard let row = try recording(id: recordingID) else { throw StoreError.missingRecording }
            guard row.preferredRevisionID == revision else { throw StoreError.archiveEditingConflict(row) }
            if let draft = try archiveDraft(recordingID: recordingID) {
                guard draft.text.utf16.elementsEqual(text.utf16) else {
                    throw StoreError.database("草稿已有变化，请重新核对。")
                }
                try clearDraft(recordingID: recordingID)
            }
        }
    }
}
