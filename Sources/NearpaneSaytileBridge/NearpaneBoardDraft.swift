import Foundation

extension SaytileStore {
    /// Keep the revision visible at edit entry, even if the warehouse commits
    /// before the first keystroke. Use the existing actor and draft schema.
    public func saveBoardDraft(recordingID: UUID, text: String, basedOn base: UUID?) throws {
        try db.transaction {
            guard try recording(id: recordingID) != nil else { throw StoreError.missingRecording }
            try Self.persistArchiveDraft(text, id: recordingID, base: base, updateBase: true, in: db)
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
