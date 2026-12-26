import AppKit

/// One chronological history for the continuous document. Native views keep
/// their own selection/layout, but never replay a stale view's whole string.
@MainActor final class NotebookDocumentHistory: NSObject {
    let manager = UndoManager()
    weak var notebook: SidebarNotebook?

    // Keep provenance only in this live document, never put dates, IDs or
    // another representation of the private text on the system pasteboard.
    struct CopiedSelection {
        let board: NSPasteboard.Name
        let changeCount: Int
        let revision: UInt64
        let range: NSRange
    }
    var copiedSelection: CopiedSelection?

    private let editors = NSHashTable<NotebookTextEditor.TextView>.weakObjects()
    private var expectedRevision: UInt64?
    private var expectedText = ""
    private var typing: Edit?
    private var generation: UInt64 = 0
    private var clearAfterReplay = false

    @MainActor private final class Edit {
        var location: Int
        var removed: String
        var inserted: String
        var removedLength: Int
        var insertedLength: Int
        let structure: NotebookTextUndo?
        let source: UUID
        let generation: UInt64
        var lastInput: TimeInterval

        init(change: NotebookTextChange, removed: String, structure: NotebookTextUndo?, source: UUID, generation: UInt64) {
            location = change.range.location
            self.removed = removed
            inserted = change.replacement
            removedLength = change.range.length
            insertedLength = (change.replacement as NSString).length
            self.structure = structure
            self.source = source
            self.generation = generation
            lastInput = ProcessInfo.processInfo.systemUptime
        }
    }

    override init() {
        super.init()
        manager.groupsByEvent = false
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(replayFinished(_:)),
                                                   name: name, object: manager)
        }
    }

    func attach(_ editor: NotebookTextEditor.TextView) { editors.add(editor) }
    /// A non-key window can still have its own first responder. Selection
    /// notifications from that peer must not split another editor's word.
    func endTyping(in source: UUID? = nil) {
        if let source, typing?.source != source { return }
        typing = nil
    }

    func record(_ change: NotebookTextChange, before: String, beforeRevision: UInt64,
                structure: NotebookTextUndo?, source: UUID) {
        guard let notebook, change.range.length > 0 || !change.replacement.isEmpty else { return }
        // An unrelated programmatic replacement must not leave inverse ranges
        // pointing into another document. Task-only revisions preserve history.
        if let expectedRevision, expectedRevision != beforeRevision, !expectedText.utf16.elementsEqual(before.utf16) {
            discardHistory()
        }
        // Record the actual UTF-16 edit before SwiftUI batches view updates.
        // A text diff alone cannot distinguish insertions in repeated text.
        for editor in editors.allObjects {
            editor.trackPeerEdit(change, source: source, from: beforeRevision, to: notebook.textRevision)
        }
        expectedRevision = notebook.textRevision
        expectedText = notebook.continuousText
        let removed = (before as NSString).substring(with: change.range)
        let edit = Edit(change: change, removed: removed, structure: structure, source: source, generation: generation)
        let explicitGroup = manager.groupingLevel > 0
        if !explicitGroup, structure == nil, let typing, coalesce(edit, into: typing) { return }
        register(edit, undo: true)
        let singleCharacterInput = edit.removed.isEmpty && edit.inserted.count == 1 && !edit.inserted.contains(where: \.isNewline)
        // A deletion at a join owns a distinct dated inverse. Combining it
        // with a subsequent forward deletion could cross into another day.
        let deletion = structure == nil && edit.inserted.isEmpty && !edit.removed.isEmpty
        typing = !explicitGroup && (singleCharacterInput || deletion) ? edit : nil
    }

    func discardHistory() {
        generation &+= 1
        typing = nil
        if manager.isUndoing || manager.isRedoing {
            // Keep Foundation's replay group alive until its completion
            // notification. A dequeued handler still has its old generation
            // and cannot apply a coincidentally matching obsolete range.
            clearAfterReplay = true
            manager.removeAllActions(withTarget: self)
        } else {
            clearHistoryPreservingGroupingDepth()
        }
    }

    @objc private func replayFinished(_ notification: Notification) {
        guard clearAfterReplay else { return }
        clearAfterReplay = false
        // At DidUndo/DidRedo the replay group has closed, even though the
        // isUndoing/isRedoing flag remains true. Clearing here also removes
        // empty groups left by target-only removal, so the next command/menu
        // does not offer an undo step with no remaining document action.
        clearHistoryPreservingGroupingDepth()
    }

    private func clearHistoryPreservingGroupingDepth() {
        // All actions in this manager belong to the replaced document. An
        // explicit caller may already be grouping its next input: discard the
        // obsolete groups while retaining that caller's balanced nesting.
        let depth = manager.groupingLevel
        for _ in 0..<depth { manager.endUndoGrouping() }
        manager.removeAllActions()
        for _ in 0..<depth { manager.beginUndoGrouping() }
    }

    /// Adjacent single-character typing and consecutive deletions form one
    /// familiar undo step. Paste/IME phrases, caret moves and surface changes
    /// remain separate; no timer or full-text snapshot is kept per keystroke.
    private func coalesce(_ next: Edit, into previous: Edit) -> Bool {
        guard next.source == previous.source, next.lastInput - previous.lastInput < 2 else { return false }
        if previous.removed.isEmpty, next.removed.isEmpty,
           next.inserted.count == 1, !next.inserted.contains(where: \.isNewline),
           next.location == previous.location + previous.insertedLength {
            previous.inserted += next.inserted
            previous.insertedLength += next.insertedLength
        } else if previous.inserted.isEmpty, next.inserted.isEmpty,
                  next.location + next.removedLength == previous.location {
            previous.location = next.location
            previous.removed = next.removed + previous.removed
            previous.removedLength += next.removedLength
        } else if previous.inserted.isEmpty, next.inserted.isEmpty, next.location == previous.location {
            previous.removed += next.removed
            previous.removedLength += next.removedLength
        } else { return false }
        previous.lastInput = next.lastInput
        return true
    }

    private func register(_ edit: Edit, undo: Bool) {
        let ownGroup = manager.groupingLevel == 0 && !manager.isUndoing && !manager.isRedoing
        if ownGroup { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { history in
            MainActor.assumeIsolated { history.apply(edit, undo: undo) }
        }
        manager.setActionName("编辑记事本")
        if ownGroup { manager.endUndoGrouping() }
    }

    private func apply(_ edit: Edit, undo: Bool) {
        guard edit.generation == generation else { return }
        typing = nil
        guard let notebook else { return }
        let current = notebook.continuousText
        let beforeRevision = notebook.textRevision
        let old = undo ? edit.inserted : edit.removed
        let replacement = undo ? edit.removed : edit.inserted
        let change = NotebookTextChange(range: NSRange(location: edit.location, length: undo ? edit.insertedLength : edit.removedLength),
                                        replacement: replacement, isUndoRedo: true)
        guard (expectedRevision == notebook.textRevision || expectedText.utf16.elementsEqual(current.utf16)),
              change.isValid(in: current),
              (current as NSString).substring(with: change.range).utf16.elementsEqual(old.utf16) else {
            // A genuine untracked text replacement is not safe to undo by
            // restoring an obsolete whole document. Normal view sync never
            // reaches this branch and never clears the shared history.
            discardHistory()
            expectedRevision = notebook.textRevision
            expectedText = current
            return
        }
        let next = (current as NSString).replacingCharacters(in: change.range, with: replacement)
        if let structure = edit.structure {
            if undo { structure.undo(next) } else { structure.redo(next) }
            guard notebook.continuousText.utf16.elementsEqual(next.utf16) else {
                discardHistory()
                return
            }
        } else {
            guard notebook.acceptContinuousEdit(change, text: next) != nil else { return }
        }
        expectedRevision = notebook.textRevision
        expectedText = notebook.continuousText
        register(edit, undo: !undo)
        let selection = NSRange(location: edit.location + (undo ? edit.removedLength : edit.insertedLength), length: 0)
        notebook.editingPosition.selection = selection
        for editor in editors.allObjects {
            editor.synchronizeDocumentHistory(self, change: change, from: beforeRevision,
                                              to: notebook.textRevision, selection: selection)
        }
    }
}
