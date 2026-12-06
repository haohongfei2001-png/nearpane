import Foundation

/// Warehouse-only layout metadata. No date characters enter the editor string,
/// its UTF-16 selection coordinates, clipboard or durable body.
struct NotebookDateDivider: Equatable {
    var location: Int
    var dateKey: String?
    var title: String
}

/// One native document backed by the notebook's existing dated storage blocks.
/// UTF-16 ranges match NSTextView and preserve selection across every boundary.
struct NotebookTextProjection {
    struct Section {
        let id: UUID
        var bodyRange: NSRange
        var dateKey: String?
    }
    var text: String
    var sections: [Section]
    var dividers: [NotebookDateDivider]

    init(_ records: [SidebarNotebook.Record]) {
        text = ""
        sections = []
        dividers = []
        var offset = 0
        for record in records {
            if !sections.isEmpty && !record.joinsPrevious {
                text += "\n"
                offset += 1
            }
            let length = (record.body as NSString).length
            sections.append(.init(id: record.id, bodyRange: NSRange(location: offset, length: length),
                                  dateKey: record.localDayKey))
            text += record.body
            offset += length
        }
        dividers = Self.dividers(for: sections)
    }

    func replacingBody(at index: Int, with body: String, text: String) -> Self {
        var next = self
        let length = (body as NSString).length
        let delta = length - sections[index].bodyRange.length
        next.text = text
        next.sections[index].bodyRange.length = length
        if index + 1 < next.sections.count {
            for following in (index + 1)..<next.sections.count {
                next.sections[following].bodyRange.location += delta
            }
        }
        if length == 0 || sections[index].bodyRange.length == 0 {
            next.dividers = Self.dividers(for: next.sections)
        } else {
            let previousEnd = NSMaxRange(sections[index].bodyRange)
            for marker in next.dividers.indices where next.dividers[marker].location >= previousEnd {
                next.dividers[marker].location += delta
            }
        }
        return next
    }

    private static func dividers(for sections: [Section]) -> [NotebookDateDivider] {
        var result: [NotebookDateDivider] = []
        var previousKey: String?
        var hasPrevious = false
        for section in sections where section.bodyRange.length > 0 {
            if !hasPrevious || section.dateKey != previousKey {
                result.append(.init(location: section.bodyRange.location, dateKey: section.dateKey,
                    title: section.dateKey ?? "日期不详 · 迁移的旧资料"))
            }
            previousKey = section.dateKey
            hasPrevious = true
        }
        return result
    }

    /// Find the smallest changed span without cutting a surrogate pair. This
    /// also covers native undo, paste and committed Chinese input as one edit.
    func difference(from next: String) -> NotebookTextChange {
        Self.difference(from: text, to: next)
    }

    static func difference(from text: String, to next: String) -> NotebookTextChange {
        let old = text as NSString, new = next as NSString
        var prefix = 0, suffix = 0
        while prefix < min(old.length, new.length), old.character(at: prefix) == new.character(at: prefix) {
            prefix += 1
        }
        func splitsSurrogate(_ value: NSString, at index: Int) -> Bool {
            guard index > 0, index < value.length else { return false }
            return (0xD800...0xDBFF).contains(value.character(at: index - 1)) &&
                (0xDC00...0xDFFF).contains(value.character(at: index))
        }
        if splitsSurrogate(old, at: prefix) || splitsSurrogate(new, at: prefix) { prefix -= 1 }
        while suffix < min(old.length, new.length) - prefix,
              old.character(at: old.length - suffix - 1) == new.character(at: new.length - suffix - 1) {
            suffix += 1
        }
        if splitsSurrogate(old, at: old.length - suffix) || splitsSurrogate(new, at: new.length - suffix) {
            suffix -= 1
        }
        return NotebookTextChange(range: NSRange(location: prefix, length: old.length - prefix - suffix),
            replacement: new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix)))
    }
}

extension SidebarNotebook {
    var continuousProjection: NotebookTextProjection {
        // Register document observation even when the projection is cached.
        _ = contents.notebookID
        if let cached = continuousProjectionCache { return cached }
        let projection = NotebookTextProjection(notebookRecords)
        continuousProjectionCache = projection
        return projection
    }

    var continuousText: String { continuousProjection.text }

    var dateDividers: [NotebookDateDivider] { continuousProjection.dividers }

    @discardableResult func updateContinuousText(_ text: String, asynchronously: Bool = false) -> Bool {
        guard text != continuousText else { return true }
        return applyContinuousEdit(continuousProjection.difference(from: text), text: text, asynchronously: asynchronously)
    }

    /// The native editor already knows the affected range. Returning its accepted
    /// revision lets SwiftUI avoid comparing or resetting its own text echo.
    func acceptContinuousEdit(_ change: NotebookTextChange, text: String,
                              undoManager: UndoManager? = nil) -> NotebookTextAcceptance? {
        applyContinuousEdit(change, text: text, asynchronously: true, undoManager: undoManager) ?
            .init(revision: textRevision) : nil
    }

    @discardableResult func applyContinuousEdit(_ change: NotebookTextChange, text: String,
                                                asynchronously: Bool = true, undoManager: UndoManager? = nil) -> Bool {
        guard readable else { return false }
        let projection = continuousProjection
        guard change.isValid(in: projection.text),
              (text as NSString).length == (projection.text as NSString).length - change.range.length +
                (change.replacement as NSString).length else { return false }
        if change.range.length == 0, change.replacement.isEmpty { return true }
        let old = projection.text as NSString
        let session = sessionForTextEdit()
        if projection.sections.isEmpty {
            rememberStructureForUndo(using: undoManager)
            let item = Record(body: text, createdAt: session.lastEditedAt,
                localDayKey: session.localDayKey, timeZoneIdentifier: session.timeZoneIdentifier)
            return edit(asynchronously: asynchronously) {
                $0.appendForSidebar(item, at: item.createdAt)
                $0.writingSession = session
            }
        }

        // Only append-forward writing can start another dated segment. Midnight
        // within an active session leaves the captured date and time zone intact.
        if change.range.length == 0, change.range.location == old.length,
           let last = projection.sections.last, let previous = record(last.id),
           previous.localDayKey != session.localDayKey {
            rememberStructureForUndo(using: undoManager)
            let item = Record(body: change.replacement, createdAt: session.lastEditedAt,
                localDayKey: session.localDayKey, timeZoneIdentifier: session.timeZoneIdentifier,
                joinsPrevious: true)
            return edit(asynchronously: asynchronously) {
                $0.appendForSidebar(item, at: item.createdAt)
                $0.writingSession = session
            }
        }

        guard let first = projection.sections.lastIndex(where: { $0.bodyRange.location <= change.range.location }),
              let last = projection.sections.indices.first(where: {
                  $0 >= first && NSMaxRange(projection.sections[$0].bodyRange) >= NSMaxRange(change.range)
              }) else { return false }
        let firstRange = projection.sections[first].bodyRange
        if first == last {
            let id = projection.sections[first].id
            guard let current = record(id) else { return false }
            let localRange = NSRange(location: change.range.location - firstRange.location, length: change.range.length)
            let body = projection.sections.count == 1 ? text :
                (current.body as NSString).replacingCharacters(in: localRange, with: change.replacement)
            let saved = journalUpdateRecord(id, body: body,
                change: NotebookTextChange(range: localRange, replacement: change.replacement),
                asynchronously: asynchronously)
            // Even a disk error keeps the accepted edit in memory.
            continuousProjectionCache = projection.replacingBody(at: first, with: body, text: text)
            return saved
        }

        // A selection can cross dates and legacy paragraphs. Retain the IDs and
        // dates of both surviving ends; only fully selected middle blocks vanish.
        rememberStructureForUndo(using: undoManager)
        let prefix = old.substring(with: NSRange(location: firstRange.location,
            length: change.range.location - firstRange.location))
        let lastEnd = NSMaxRange(projection.sections[last].bodyRange)
        let suffix = old.substring(with: NSRange(location: NSMaxRange(change.range),
            length: lastEnd - NSMaxRange(change.range)))
        var values = notebookRecords
        let now = session.lastEditedAt
        values[first].body = prefix + change.replacement
        values[first].updatedAt = now
        values[last].body = suffix
        values[last].updatedAt = now
        values[last].joinsPrevious = true
        if last > first + 1 { values.removeSubrange((first + 1)..<last) }
        return edit(asynchronously: asynchronously) {
            $0.records = values + $0.taskRecords
            $0.writingSession = session
        }
    }

    /// AppKit owns the character undo. Only structural edits need a paired
    /// metadata action so undoing a cross-date deletion also restores its dates
    /// and IDs. Ordinary keystrokes retain only their native text delta.
    private func rememberStructureForUndo(using undoManager: UndoManager?) {
        guard let undoManager else { return }
        let before = notebookRecords
        undoManager.registerUndo(withTarget: self) { [weak undoManager] notebook in
            guard let undoManager else { return }
            notebook.restoreStructureForUndo(before, using: undoManager)
        }
    }

    private func restoreStructureForUndo(_ records: [Record], using undoManager: UndoManager) {
        rememberStructureForUndo(using: undoManager)
        let session = sessionForTextEdit()
        _ = edit(asynchronously: true) {
            $0.records = records + $0.taskRecords
            $0.writingSession = session
        }
    }
}
