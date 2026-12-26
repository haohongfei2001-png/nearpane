import Foundation

/// One native document backed by the notebook's existing dated storage blocks.
/// UTF-16 ranges match NSTextView and preserve selection across every boundary.
struct NotebookTextProjection {
    struct Section {
        let id: UUID
        var bodyRange: NSRange
        let day: String?
        var startsNewDay: Bool
    }
    var text: String
    var sections: [Section]
    // Shared with the sidebar typesetter. Offsets never enter the backing
    // string. Appending within a session leaves this array untouched.
    private(set) var dayBreaks: [Int] = []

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
            sections.append(.init(id: record.id, bodyRange: NSRange(location: offset, length: length),
                                  day: record.localDayKey, startsNewDay: false))
            text += record.body
            offset += length
        }
        refreshDayBreaks()
    }

    // An erased day remains a storage section for undo. It has no heading
    // and must not split its two visible neighbours in copy or search.
    private mutating func refreshDayBreaks() {
        dayBreaks.removeAll(keepingCapacity: true)
        var previous: String?
        var hasPrevious = false
        for index in sections.indices {
            let item = sections[index]
            let visible = item.bodyRange.length > 0
            let startsDay = visible && hasPrevious && item.day != previous
            sections[index].startsNewDay = startsDay
            if startsDay { dayBreaks.append(item.bodyRange.location) }
            if visible {
                previous = item.day
                hasPrevious = true
            }
        }
    }

    static func isLineSeparator(_ character: unichar) -> Bool {
        switch character {
        case 0x000A, 0x000D, 0x0085, 0x2028, 0x2029: true
        default: false
        }
    }

    static func needsDaySeparator(at offset: Int, in text: NSString) -> Bool {
        offset > 0 && offset < text.length &&
            !isLineSeparator(text.character(at: offset - 1)) && !isLineSeparator(text.character(at: offset))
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
        if (sections[index].bodyRange.length == 0) != (length == 0) {
            next.refreshDayBreaks()
        } else if delta != 0, index + 1 < next.sections.count, !dayBreaks.isEmpty {
            next.dayBreaks = next.sections.compactMap { $0.startsNewDay ? $0.bodyRange.location : nil }
        }
        return next
    }

    /// Derive an edit when a native range was not available. For both
    /// derived and explicit edits, recheck the selected UTF-16 text before
    /// exposing an actionable selection to the next Copy or Cut.
    static func selection(_ range: NSRange, from oldText: String, to newText: String,
                          tracked: NSRange? = nil) -> NSRange {
        let old = oldText as NSString, new = newText as NSString
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= old.length, range.length <= old.length - range.location else {
            return NSRange(location: new.length, length: 0)
        }
        let mapped = tracked ?? difference(from: oldText, to: newText).relocating(range)
        let position = max(0, min(mapped.location, new.length))
        guard mapped.location == position, mapped.length >= 0, mapped.length <= new.length - position,
              mapped.length == 0 || (mapped.length == range.length &&
                old.substring(with: range).utf16.elementsEqual(new.substring(with: mapped).utf16)) else {
            return NSRange(location: position, length: 0)
        }
        return mapped
    }

    /// Find the smallest changed span without cutting a surrogate pair. This
    /// also covers native undo, paste and committed Chinese input as one edit.
    func difference(from next: String) -> NotebookTextChange {
        Self.difference(from: text, to: next)
    }

    static func difference(from text: String, to next: String, replacing target: NSRange? = nil) -> NotebookTextChange {
        let old = text as NSString, new = next as NSString
        // A longest common prefix cannot distinguish inserting between two
        // identical characters from appending one at the end of yesterday.
        // Trust the IME's original range only if that one replacement explains
        // the exact UTF-16 result. Compound edits still need a full diff.
        if let target, NotebookTextChange(range: target, replacement: "").isValid(in: text) {
            let length = new.length - old.length + target.length
            let inserted = NSRange(location: target.location, length: length)
            if NotebookTextChange(range: inserted, replacement: "").isValid(in: next) {
                let replacement = new.substring(with: inserted)
                if old.replacingCharacters(in: target, with: replacement).utf16.elementsEqual(next.utf16) {
                    if old.substring(with: target).utf16.elementsEqual(replacement.utf16) {
                        return NotebookTextChange(range: NSRange(location: target.location, length: 0), replacement: "")
                    }
                    return NotebookTextChange(range: target, replacement: replacement)
                }
            }
        }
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

extension NotebookTextChange {
    /// Track the originally selected text. Insertions at its leading edge
    /// precede it, and at its trailing edge follow it. If an edit changes the
    /// selection itself, collapse it so a later Cut cannot remove other text.
    func relocating(_ selection: NSRange) -> NSRange {
        displacement.relocating(selection)
    }

    // Retain only the geometry of an edit, never the old document or pasted text.
    struct Displacement {
        let range: NSRange
        let inserted: Int

        func relocating(_ selection: NSRange) -> NSRange {
            if NSMaxRange(range) <= selection.location {
                return NSRange(location: selection.location - range.length + inserted, length: selection.length)
            }
            if NSMaxRange(selection) <= range.location { return selection }
            return NSRange(location: range.location + inserted, length: 0)
        }
    }

    var displacement: Displacement {
        Displacement(range: range, inserted: (replacement as NSString).length)
    }

    /// Transform a composition's original range onto the current document.
    /// Remove only surviving characters from its base, preserving concurrent
    /// inserted text even inside a replaced range. At one insertion position,
    /// the already accepted input stays before the later native commit.
    func rebased(onto current: String) -> Self? {
        guard let baseText else { return self }
        guard isValid(in: baseText) else { return nil }
        var resolved = self
        resolved.baseText = nil
        guard !baseText.utf16.elementsEqual(current.utf16) else { return resolved }

        let externalSpan = NotebookTextProjection.difference(from: baseText, to: current)
        if NSMaxRange(externalSpan.range) <= range.location {
            resolved.range.location += (externalSpan.replacement as NSString).length - externalSpan.range.length
            return resolved
        }
        if NSMaxRange(range) <= externalSpan.range.location { return resolved }

        let original = Array(baseText.unicodeScalars)
        let latest = Array(current.unicodeScalars)
        let originalText = baseText as NSString
        let prefixCount = originalText.substring(to: externalSpan.range.location).unicodeScalars.count
        let changedOriginal = Array(originalText.substring(with: externalSpan.range).unicodeScalars)
        let changedLatest = Array(externalSpan.replacement.unicodeScalars)
        guard Self.canAlign(changedOriginal, changedLatest) else {
            // A large conflicting replacement has no cheap, reliable interior
            // anchor. Preserve its entire new text and this native input;
            // remove only the selected base text outside that changed span.
            let start = min(range.location, externalSpan.range.location)
            let end = max(NSMaxRange(range), NSMaxRange(externalSpan.range))
            let retained = range.location < externalSpan.range.location ?
                replacement + externalSpan.replacement : externalSpan.replacement + replacement
            let merged = originalText.replacingCharacters(in: NSRange(location: start, length: end - start), with: retained)
            resolved = NotebookTextProjection.difference(from: current, to: merged)
            resolved.isUndoRedo = isUndoRedo
            return resolved
        }
        let external = changedLatest.difference(from: changedOriginal)
        var removed = Set<Int>(), inserted = Set<Int>()
        for edit in external {
            switch edit {
            case .remove(let offset, _, _): removed.insert(prefixCount + offset)
            case .insert(let offset, _, _): inserted.insert(prefixCount + offset)
            }
        }
        var result: [Unicode.Scalar] = []
        result.reserveCapacity(latest.count + replacement.unicodeScalars.count)
        var originalIndex = 0, originalOffset = 0
        var addedReplacement = false
        for (index, scalar) in latest.enumerated() {
            if inserted.contains(index) {
                result.append(scalar)
                continue
            }
            while originalIndex < original.count, removed.contains(originalIndex) {
                originalOffset += original[originalIndex].utf16.count
                originalIndex += 1
            }
            if !addedReplacement, originalOffset >= range.location {
                result.append(contentsOf: replacement.unicodeScalars)
                addedReplacement = true
            }
            if originalOffset < range.location || originalOffset >= NSMaxRange(range) { result.append(scalar) }
            originalOffset += scalar.utf16.count
            originalIndex += 1
        }
        if !addedReplacement { result.append(contentsOf: replacement.unicodeScalars) }
        let merged = String(String.UnicodeScalarView(result))
        resolved = NotebookTextProjection.difference(from: current, to: merged)
        resolved.isUndoRedo = isUndoRedo
        return resolved
    }

    /// Bound the work before asking CollectionDifference to build its mapping.
    /// Ordinary typing never enters this path; even a whole-document concurrent
    /// replacement must not spend seconds in the native input callback.
    private static func canAlign(_ original: [Unicode.Scalar], _ latest: [Unicode.Scalar]) -> Bool {
        if original.isEmpty || latest.isEmpty { return true }
        let limit = min(1_000, original.count + latest.count)
        guard abs(original.count - latest.count) <= limit else { return false }
        let center = limit + 1
        var frontier = [Int](repeating: 0, count: center * 2 + 1)
        var work = 0
        for distance in 0...limit {
            for diagonal in stride(from: -distance, through: distance, by: 2) {
                work += 1
                guard work <= 250_000 else { return false }
                let index = center + diagonal
                var x = diagonal == -distance || (diagonal != distance && frontier[index - 1] < frontier[index + 1]) ?
                    frontier[index + 1] : frontier[index - 1] + 1
                var y = x - diagonal
                while x < original.count, y < latest.count, original[x] == latest[y] {
                    x += 1; y += 1; work += 1
                    guard work <= 250_000 else { return false }
                }
                frontier[index] = x
                if x >= original.count, y >= latest.count { return true }
            }
        }
        return false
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

    /// A deleted day's zero-length storage block can still own undo metadata.
    /// A calendar jump belongs only to a visible heading, not that hidden block.
    func documentDateRange(for dayKey: String) -> NSRange? {
        guard let marker = documentDateMarkers.first(where: { $0.title == dayKey }) else { return nil }
        return NSRange(location: marker.layoutOffset(in: continuousText as NSString), length: 0)
    }

    @discardableResult func updateContinuousText(_ text: String, asynchronously: Bool = false,
        at now: Date = Date(), timeZone: TimeZone = .current) -> Bool {
        guard !text.utf16.elementsEqual(continuousText.utf16) else { return true }
        return applyContinuousEdit(continuousProjection.difference(from: text), text: text, asynchronously: asynchronously, at: now, timeZone: timeZone)
    }

    /// The native editor already knows the affected range. Returning its accepted
    /// revision lets SwiftUI avoid comparing or resetting its own text echo.
    func acceptContinuousEdit(_ change: NotebookTextChange, text: String) -> NotebookTextAcceptance? {
        let current = continuousText
        let previousRevision = textRevision
        guard let resolved = change.rebased(onto: current), resolved.isValid(in: current) else { return nil }
        let acceptedText = change.baseText == nil ? text :
            (current as NSString).replacingCharacters(in: resolved.range, with: resolved.replacement)
        guard applyContinuousEdit(resolved, text: acceptedText, asynchronously: true) else { return nil }
        let reconciled = change.baseText != nil && !acceptedText.utf16.elementsEqual(text.utf16)
        guard previousRevision != textRevision else {
            return .init(revision: reconciled ? nil : textRevision)
        }
        usage?.used(.notebook)
        var acceptance = NotebookTextAcceptance(revision: reconciled ? nil : textRevision)
        if !change.isUndoRedo, let structure = lastStructuralEdit {
            acceptance.undo = NotebookTextUndo(
                undo: { [weak self] text in self?.restoreContinuousUndo(structure.before, text: text) },
                redo: { [weak self] text in self?.restoreContinuousUndo(structure.after, text: text) })
        }
        if !change.isUndoRedo, let source = change.undoSource {
            documentHistory.record(resolved, before: current, beforeRevision: previousRevision,
                                   structure: acceptance.undo, source: source)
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
        let old = projection.text as NSString
        // Pasting identical text over a selection spanning two dates must
        // not move the second day's text into the first, or extend the session.
        // Check only the affected UTF-16 units, never normalize the user's text.
        if change.range.length == change.replacement.utf16.count,
           old.substring(with: change.range).utf16.elementsEqual(change.replacement.utf16) { return true }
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
            // Deleting the suffix of a joined section leaves the inverse
            // insertion exactly at the next section's start. Its offset alone
            // cannot identify the original day, even for one backspace.
            let touchesJoin = !change.isUndoRedo && change.replacement.isEmpty &&
                first + 1 < projection.sections.count &&
                NSMaxRange(change.range) == projection.sections[first + 1].bodyRange.location
            let before = touchesJoin ? notebookRecords : nil
            let saved = journalUpdateRecord(id, body: body,
                change: NotebookTextChange(range: localRange, replacement: change.replacement),
                asynchronously: asynchronously, at: now, timeZone: timeZone)
            if let before { lastStructuralEdit = .init(before: before, after: notebookRecords) }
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
