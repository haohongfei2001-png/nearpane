import Foundation

/// One native document backed by the notebook's existing dated storage blocks.
/// UTF-16 ranges match NSTextView and preserve selection across every boundary.
struct NotebookTextProjection {
    struct Section {
        let id: UUID
        var bodyRange: NSRange
    }
    var text: String
    var sections: [Section]

    init(_ records: [SidebarNotebook.Record]) {
        text = ""
        sections = []
        var offset = 0
        for record in records {
            if !sections.isEmpty && !record.joinsPrevious {
                text += "\n"
                offset += 1
            }
            let length = (record.body as NSString).length
            sections.append(.init(id: record.id, bodyRange: NSRange(location: offset, length: length)))
            text += record.body
            offset += length
        }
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
        return next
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

struct NotebookStructuralEdit: Sendable {
    var before: [SidebarNotebook.Record]
    var after: [SidebarNotebook.Record]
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

    var documentDateMarkers: [NotebookTextEditor.DateMarker] {
        var previous: String?
        var markers: [NotebookTextEditor.DateMarker] = []
        for section in continuousProjection.sections {
            guard let value = record(section.id), !value.body.isEmpty else { continue }
            let title = value.localDayKey ?? "日期不详"
            guard title != previous else { continue }
            markers.append(.init(offset: section.bodyRange.location, title: title))
            previous = title
        }
        return markers
    }

    @discardableResult func updateContinuousText(_ text: String, asynchronously: Bool = false,
        at now: Date = Date(), timeZone: TimeZone = .current) -> Bool {
        guard text != continuousText else { return true }
        return applyContinuousEdit(continuousProjection.difference(from: text), text: text, asynchronously: asynchronously, at: now, timeZone: timeZone)
    }

    /// The native editor already knows the affected range. Returning its accepted
    /// revision lets SwiftUI avoid comparing or resetting its own text echo.
    func acceptContinuousEdit(_ change: NotebookTextChange, text: String) -> NotebookTextAcceptance? {
        guard applyContinuousEdit(change, text: text, asynchronously: true) else { return nil }
        var acceptance = NotebookTextAcceptance(revision: textRevision)
        if !change.isUndoRedo, let structure = lastStructuralEdit {
            acceptance.undo = NotebookTextUndo(
                undo: { [weak self] text in self?.restoreContinuousUndo(structure.before, text: text) },
                redo: { [weak self] text in self?.restoreContinuousUndo(structure.after, text: text) })
        }
        return acceptance
    }

    @discardableResult func applyContinuousEdit(_ change: NotebookTextChange, text: String,
                                                asynchronously: Bool = true,
                                                at now: Date = Date(), timeZone: TimeZone = .current) -> Bool {
        guard readable else { return false }
        lastStructuralEdit = nil
        let projection = continuousProjection
        guard change.isValid(in: projection.text),
              (text as NSString).length == (projection.text as NSString).length - change.range.length +
                (change.replacement as NSString).length else { return false }
        if change.range.length == 0, change.replacement.isEmpty { return true }
        let old = projection.text as NSString
        let session = writingSessionForEdit(at: now, timeZone: timeZone)
        // Opening/focusing never creates a dated paragraph. The first actual
        // edit creates it, and a new date is added only after editing inactivity.
        let previous = projection.sections.last.flatMap { record($0.id) }
        let appends = change.range.length == 0 && change.range.location == old.length
        if projection.sections.isEmpty || (!change.isUndoRedo && appends && previous?.localDayKey != session.localDayKey) {
            let item = Record(body: change.replacement, createdAt: now, updatedAt: now,
                localDayKey: session.localDayKey, timeZoneIdentifier: session.timeZoneIdentifier,
                joinsPrevious: true)
            let before = notebookRecords
            let saved = edit(asynchronously: asynchronously) { data in
                data.writingSession = session
                data.appendForSidebar(item, at: session.startedAt)
            }
            lastStructuralEdit = .init(before: before, after: notebookRecords)
            return saved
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
                asynchronously: asynchronously, at: now, timeZone: timeZone)
            // Even a disk error keeps the accepted edit in memory.
            continuousProjectionCache = projection.replacingBody(at: first, with: body, text: text)
            return saved
        }

        // A selection can cross dates and legacy paragraphs. Retain the IDs and
        // dates of both surviving ends; only fully selected middle blocks vanish.
        let prefix = old.substring(with: NSRange(location: firstRange.location,
            length: change.range.location - firstRange.location))
        let lastEnd = NSMaxRange(projection.sections[last].bodyRange)
        let suffix = old.substring(with: NSRange(location: NSMaxRange(change.range),
            length: lastEnd - NSMaxRange(change.range)))
        var values = notebookRecords
        values[first].body = prefix + change.replacement
        values[first].updatedAt = now
        values[last].body = suffix
        values[last].updatedAt = now
        values[last].joinsPrevious = true
        if last > first + 1 { values.removeSubrange((first + 1)..<last) }
        let before = notebookRecords
        let saved = edit(asynchronously: asynchronously) {
            $0.records = values + $0.taskRecords
            $0.writingSession = session
        }
        lastStructuralEdit = .init(before: before, after: notebookRecords)
        return saved
    }
}
