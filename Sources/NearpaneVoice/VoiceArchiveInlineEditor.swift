import AppKit
import NearpaneCore
import Observation
import SwiftUI
import SaytileKit
import SaytileVoiceUI

/// Stage edits per recording. Two quick changes in different fragments must
/// not collapse every intervening fragment into the first recording.
struct VoiceArchiveEntry: VoiceTranscriptEntry, Identifiable {
    let value: TimelineEntry
    var id: UUID { value.id }
    var position: Int64 { value.position }
    var paragraphID: Int64 { value.paragraphID }
    var paragraphBreakHidden: Bool { value.paragraphBreakHidden }
    var displayText: String
    init(_ value: TimelineEntry) {
        self.value = value
        displayText = value.recording.text
    }
}

typealias VoiceArchiveDocument = PanelTimelineDocument<VoiceArchiveEntry>

/// A query can unmount an editor. Keep recent edited paragraphs on the owning
/// profile, independently of pending writes. Never retain native views or audio.
@MainActor final class VoiceArchiveEditingHistory {
    private var recent = [VoiceArchiveBuffer]()
    // Local saves can finish before the coalesced archive refresh is published.
    private(set) var revision = 0

    @discardableResult func didCommit() -> Int {
        revision += 1
        return revision
    }

    func buffer(for row: VoiceArchiveRow) -> VoiceArchiveBuffer {
        recent.first { $0.id == row.id } ?? VoiceArchiveBuffer(row)
    }

    func remember(_ buffer: VoiceArchiveBuffer) {
        recent.removeAll { $0.id == buffer.id }
        recent.append(buffer)
        if recent.count > 12 { recent.removeFirst() }
    }
}

@MainActor @Observable
final class VoiceArchiveBuffer {
    let id: Int64
    let sourceRow: VoiceArchiveRow
    // Only committed input belongs in this manager. AppKit's string-only
    // inverses (including provisional IME changes) cannot recover ownership.
    @ObservationIgnored let history: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.levelsOfUndo = 96
        manager.disableUndoRegistration()
        return manager
    }()
    @ObservationIgnored private(set) var document: VoiceArchiveDocument
    private(set) var text: String
    @ObservationIgnored fileprivate private(set) var committedRevision: Int
    @ObservationIgnored weak var editor: VoiceArchiveTextView?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var collectingCut = false
    @ObservationIgnored private weak var cutModule: VoiceModule?
    @ObservationIgnored private var delay: Task<Void, Never>?
    private(set) var failure: String?
    struct Conflict: Equatable, Identifiable {
        let saved: Recording
        var id: UUID { saved.id }
        var current: String { saved.text }
        let local: String
    }
    private(set) var conflicts = [Conflict]()

    init(_ row: VoiceArchiveRow) {
        id = row.id
        sourceRow = row
        document = row.document
        committedRevision = row.readRevision
        text = row.document.text
    }

    // Foundation's removeAllActions() also re-enables registration.
    // Keep native string-only undo out of the recording-aware history
    // even between a remote change and the next local keystroke.
    private func clearHistory() {
        history.removeAllActions()
        if history.isUndoRegistrationEnabled { history.disableUndoRegistration() }
    }

    func accept(_ row: VoiceArchiveRow) {
        // A query started before this paragraph was saved may arrive on remount.
        guard writer == nil, failure == nil, row.readRevision >= committedRevision else { return }
        committedRevision = row.readRevision
        let incoming = row.document
        guard incoming != document else { return }
        // Our own write changes revision IDs. Only invalidate inverses when
        // the underlying text or its mapping actually changed on another surface.
        if !document.entries.elementsEqual(incoming.entries, by: {
            $0.id == $1.id && $0.displayText.utf16.elementsEqual($1.displayText.utf16)
        }) { clearHistory() }
        document = incoming
        text = incoming.text
    }

    func submit(_ value: String, module: VoiceModule, change: (NSRange, String)? = nil) {
        guard !text.utf16.elementsEqual(value.utf16) else { return }
        if module.archiveWrites[id] !== self { module.archiveWrites[id] = self }
        if !conflicts.isEmpty { conflicts = [] }
        text = value
        // Prefer the actual AppKit replacement. Undo and IME commits can
        // report a replacement in the temporary marked range, so only use it
        // if applying it to the last accepted document yields the new text.
        let previous = document.text as NSString
        let mapped: [VoicePanelEdit]?
        if let (range, inserted) = change, range.location != NSNotFound, range.location >= 0,
           range.location <= previous.length, range.length >= 0, range.length <= previous.length - range.location,
           previous.replacingCharacters(in: range, with: inserted).utf16.elementsEqual(value.utf16),
           !document.spans.isEmpty {
            mapped = document.edits(for: range, replacement: inserted)
        } else {
            mapped = document.edits(replacingDisplayedText: value)
        }
        guard let mapped else { failure = "无法确定修改所在的录音，文字已保留。"; return }
        let replacements = Dictionary(uniqueKeysWithValues: mapped.map { ($0.id, $0.after) })
        let updated = VoiceArchiveDocument(entries: document.entries.map { original in
            guard let replacement = replacements[original.id] else { return original }
            var entry = original
            entry.displayText = replacement
            return entry
        })
        guard updated.text.utf16.elementsEqual(value.utf16) else {
            failure = "无法确定修改所在的录音，文字已保留。"
            return
        }
        let caret = editor?.selectedRange() ?? NSRange(location: value.utf16.count, length: 0)
        let selection = change?.0 ?? NSRange(location: caret.location, length: 0)
        document = updated
        if collectingCut {
            cutModule = module
            return
        }
        record(mapped, undo: true, selection: selection, caret: caret, module: module)
        write(module, coalesce: true)
    }

    // AppKit may split undo groups when moving the selection. Preserve its
    // exact per-range mapping, but register one inverse across all owners.
    fileprivate func combineCut(selection: NSRange, perform: @MainActor () -> Void) {
        guard !collectingCut else { return }
        let original = document.entries
        collectingCut = true
        perform()
        collectingCut = false
        guard let module = cutModule else { return }
        cutModule = nil
        let edits = zip(original, document.entries).compactMap { pair -> VoicePanelEdit? in
            let (before, after) = pair
            guard !before.displayText.utf16.elementsEqual(after.displayText.utf16) else { return nil }
            return VoicePanelEdit(id: before.id, before: before.displayText, after: after.displayText)
        }
        let caret = editor?.selectedRange() ?? NSRange(location: 0, length: 0)
        record(edits, undo: true, selection: selection, caret: caret, module: module)
        write(module, coalesce: true)
    }

    private func record(_ edits: [VoicePanelEdit], undo: Bool, selection: NSRange, caret: NSRange, module: VoiceModule) {
        guard !edits.isEmpty else { return }
        module.archiveEditingHistory.remember(self)
        // AppKit can also reset the manager when it detaches an editor.
        if !history.isUndoRegistrationEnabled { history.enableUndoRegistration() }
        defer {
            if history.isUndoRegistrationEnabled { history.disableUndoRegistration() }
        }
        let ownGroup = history.groupingLevel == 0
        if ownGroup { history.beginUndoGrouping() }
        history.registerUndo(withTarget: self) { [weak module] buffer in
            MainActor.assumeIsolated {
                guard let module else { return }
                buffer.replay(edits, undo: undo, selection: selection, caret: caret, module: module)
            }
        }
        history.setActionName("编辑语音转写")
        if ownGroup { history.endUndoGrouping() }
    }

    private func replay(_ edits: [VoicePanelEdit], undo: Bool, selection: NSRange, caret: NSRange, module: VoiceModule) {
        guard document.text.utf16.elementsEqual(text.utf16), editor?.canAdopt(replacing: text) != false,
              module.archiveWrites[id].map({ $0 === self }) ?? true else { return }
        // A range is ambiguous after deletion: the original span may have
        // disappeared entirely. Restore just the affected owners, keeping the
        // latest persisted baseline for conflict checks and revision append.
        var patches = Dictionary(uniqueKeysWithValues: edits.map { ($0.id, $0) })
        var entries = document.entries
        for index in entries.indices {
            guard let patch = patches.removeValue(forKey: entries[index].id) else { continue }
            guard let before = patch.before,
                  entries[index].displayText.utf16.elementsEqual((undo ? patch.after : before).utf16) else { return }
            entries[index].displayText = undo ? before : patch.after
        }
        guard patches.isEmpty else { return }
        if module.archiveWrites[id] !== self { module.archiveWrites[id] = self }
        conflicts = []
        document = VoiceArchiveDocument(entries: entries)
        text = document.text
        editor?.showReplay(text, selection: undo ? selection : caret)
        record(edits, undo: !undo, selection: selection, caret: caret, module: module)
        write(module, coalesce: true)
    }

    func flush(module: VoiceModule) async {
        if writer == nil, failure != nil, conflicts.isEmpty { write(module, coalesce: false) }
        delay?.cancel()
        while let pending = writer { await pending.value }
    }

    // Reveal only the recordings this correction would change. A normal
    // retry, an automatic save, or a quit never approves a different baseline.
    func compareVersions(module: VoiceModule) async {
        guard failure != nil, writer == nil else { return }
        let snapshot = document
        do {
            let changes = try await module.withArchiveRead { store in
                var result = [Conflict]()
                for entry in snapshot.entries where !entry.displayText.utf16.elementsEqual(entry.value.recording.text.utf16) {
                    guard let saved = try await store.recording(id: entry.id) else { throw StoreError.missingRecording }
                    if !saved.text.utf16.elementsEqual(entry.value.recording.text.utf16) {
                        result.append(Conflict(saved: saved, local: entry.displayText))
                    }
                }
                return result
            }
            guard failure != nil, writer == nil, snapshot == document else { return }
            conflicts = changes
            if changes.isEmpty { failure = "正文没有新的修改，请重试保存。" }
        } catch {
            if failure != nil, writer == nil { retain(error) }
        }
    }

    func saveReviewedCorrection(module: VoiceModule) async {
        guard failure != nil, writer == nil, !conflicts.isEmpty else { return }
        write(module, coalesce: false, reviewed: conflicts)
        await flush(module: module)
    }

    func adoptReviewedVersion(module: VoiceModule) async {
        guard failure != nil, writer == nil, !conflicts.isEmpty else { return }
        write(module, coalesce: false, reviewed: conflicts, keepSaved: true)
        await flush(module: module)
    }

    // The profile's stop barrier drains accepted edits before it closes the
    // store. It does not race a passive reopen or borrow a microphone session.
    func commit(to store: SaytileStore, module: VoiceModule, reviewed: [Conflict] = [],
                keepSaved: Bool = false) throws {
        guard module.archiveWrites[id] === self else { return }
        guard document.text.utf16.elementsEqual(text.utf16) else { throw StoreError.invalidBoundary }
        // A new keystroke invalidates the reviewed choice while waiting for the store.
        let accepted = reviewed == conflicts ? reviewed : []
        let adopt = keepSaved && !accepted.isEmpty
        let adopting = adopt ? editor : nil
        if let adopting, !adopting.canAdopt(replacing: text) {
            throw StoreError.database("请先完成正在输入的文字，再重新核对。")
        }
        let approved = Dictionary(uniqueKeysWithValues: accepted.map { ($0.id, $0.current) })
        // Never turn an accepted stored version into a new user revision.
        // Keep the entire local buffer intact until the other edits have committed.
        var entries = document.entries
        let edits = entries.compactMap { entry -> PanelRowEdit? in
            if adopt, approved[entry.id] != nil { return nil }
            let original = entry.value.recording.text
            guard !original.utf16.elementsEqual(entry.displayText.utf16) else { return nil }
            return PanelRowEdit(id: entry.id, before: approved[entry.id] ?? original, after: entry.displayText)
        }
        if !edits.isEmpty || adopt {
            let stored = try store.editArchiveParagraph(id: id, edits: edits, reviewed: accepted.map(\.saved))
            let committed = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, VoiceArchiveEntry($0)) })
            entries = entries.map { committed[$0.id] ?? $0 }
            committedRevision = module.archiveEditingHistory.didCommit()
            document = VoiceArchiveDocument(entries: entries)
            text = document.text
            if adopt { clearHistory() }
            adopting?.showAdoptedText(text)
        }
        if !conflicts.isEmpty { conflicts = [] }
        failure = nil
        module.archiveWrites[id] = nil
        if !edits.isEmpty || adopt { module.archiveEditDidCommit() }
    }

    func retain(_ error: Error) {
        conflicts = []
        failure = "这段修改尚未保存。" + error.localizedDescription
    }

    private func write(_ module: VoiceModule, coalesce: Bool, reviewed: [Conflict] = [], keepSaved: Bool = false) {
        guard writer == nil else { return }
        if coalesce {
            delay = Task { do { try await Task.sleep(for: .milliseconds(160)) } catch {} }
        }
        writer = Task { [self] in
            defer { writer = nil }
            await delay?.value
            delay = nil
            do {
                while module.archiveWrites[id] === self {
                    try await module.withArchiveRead { store in
                        try self.commit(to: store, module: module, reviewed: reviewed, keepSaved: keepSaved)
                    }
                }
            } catch {
                if module.archiveWrites[id] === self { retain(error) }
            }
        }
    }
}

struct VoiceArchiveInlineEditor: NSViewRepresentable {
    let module: VoiceModule
    let row: VoiceArchiveRow
    let buffer: VoiceArchiveBuffer
    let query: String
    let pasteboard: NSPasteboard
    let focusChanged: (Bool) -> Void

    func makeNSView(context: Context) -> VoiceArchiveTextView {
        let view = VoiceArchiveTextView(frame: .zero)
        view.drawsBackground = false
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = NSSize(width: 0, height: 5)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.font = .systemFont(ofSize: 14)
        view.textColor = .labelColor
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        view.defaultParagraphStyle = style
        view.setAccessibilityIdentifier("voice-archive-row-" + String(row.id))
        view.setAccessibilityLabel("语音转写")
        view.delegate = view
        return view
    }

    func updateNSView(_ view: VoiceArchiveTextView, context: Context) {
        view.isEditable = context.environment.isEnabled
        view.clipboard = pasteboard
        view.onEdit = { buffer.submit($0, module: module, change: $1) }
        view.onFocus = { [weak view] active in
            if active { module.focusedArchiveEditor = view }
            else if module.focusedArchiveEditor === view { module.focusedArchiveEditor = nil }
            focusChanged(active)
        }
        view.receive(row, buffer: buffer, query: query)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: VoiceArchiveTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return .init(width: width, height: nsView.height(for: width))
    }

    static func dismantleNSView(_ view: VoiceArchiveTextView, coordinator: ()) {
        view.onFocus = nil
        _ = view.finishMarkedText()
        view.endEditingSession()
        view.displayedBuffer = nil
        view.onEdit = nil
        view.delegate = nil
    }
}

@MainActor
final class VoiceArchiveTextView: NSTextView, NSTextViewDelegate {
    weak var displayedBuffer: VoiceArchiveBuffer? {
        didSet {
            if oldValue?.editor === self { oldValue?.editor = nil }
            displayedBuffer?.editor = self
        }
    }
    private var focused = false
    private var composing = false
    private var search = ""
    private var changingModel = false
    var onFocus: ((Bool) -> Void)?
    private var replacement: (NSRange, String)?
    var onEdit: ((String, (NSRange, String)?) -> Void)?
    var clipboard: NSPasteboard?

    override var undoManager: UndoManager? { displayedBuffer?.history }

    @objc func undo(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), undoManager?.canUndo == true else { return }
        undoManager?.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), undoManager?.canRedo == true else { return }
        undoManager?.redo()
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undo(_:)) { return isEditable && !hasMarkedText() && undoManager?.canUndo == true }
        if item.action == #selector(redo(_:)) { return isEditable && !hasMarkedText() && undoManager?.canRedo == true }
        return super.validateMenuItem(item)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func receive(_ row: VoiceArchiveRow, buffer: VoiceArchiveBuffer, query: String) {
        if displayedBuffer !== buffer { displayedBuffer = buffer }
        guard !hasMarkedText(), !composing else { return }
        // A nonactivating sidebar can commit while this editor stays first
        // responder. Follow a newer edit only at an unchanged insertion point.
        // Never move the next keystroke across an active selection or local edit.
        var caret: Int?
        if focused {
            let range = selectedRange()
            guard row.readRevision > buffer.committedRevision, selectedRanges.count == 1,
                  range.length == 0, string.utf16.elementsEqual(buffer.text.utf16) else { return }
            let incoming = row.document.text.utf16
            if range.location == string.utf16.count {
                caret = incoming.count
            } else {
                guard string.utf16.prefix(range.location).elementsEqual(incoming.prefix(range.location)) else { return }
                caret = range.location
            }
        }
        buffer.accept(row)
        present(buffer.text, query: query)
        if let caret, buffer.committedRevision == row.readRevision {
            setSelectedRange(NSRange(location: caret, length: 0))
        }
    }

    // A click on a SwiftUI button need not resign the native editor. Apply
    // the reviewed text synchronously before the next keystroke can arrive.
    func canAdopt(replacing previous: String) -> Bool {
        !hasMarkedText() && !composing && string.utf16.elementsEqual(previous.utf16)
    }

    func showAdoptedText(_ text: String) {
        present(text, query: search)
    }

    func showReplay(_ text: String, selection: NSRange) {
        present(text, query: search)
        let start = min(selection.location, text.utf16.count)
        setSelectedRange(NSRange(location: start, length: min(selection.length, text.utf16.count - start)))
        if window?.firstResponder === self { scrollRangeToVisible(selectedRange()) }
    }

    private func present(_ text: String, query: String) {
        let replaced = !string.utf16.elementsEqual(text.utf16)
        if replaced {
            changingModel = true
            defer { changingModel = false }
            replacement = nil
            string = text
            invalidateIntrinsicContentSize()
        }
        guard search != query || replaced else { return }
        search = query
        highlight()
    }

    private func highlight() {
        guard let manager = layoutManager else { return }
        let source = VoiceArchiveTextSearch.searchable(string) as NSString
        var remaining = NSRange(location: 0, length: source.length)
        manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: remaining)
        guard !search.isEmpty else { return }
        while remaining.length > 0 {
            let hit = source.range(of: search, options: VoiceArchiveTextSearch.options, range: remaining)
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            manager.addTemporaryAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.45),
                                          forCharacterRange: hit)
            remaining = NSRange(location: NSMaxRange(hit), length: source.length - NSMaxRange(hit))
        }
    }

    /// NSTextView adds its own context margin when asked to scroll even a
    /// visible match. In a short row that can move the whole outer archive.
    /// Compare glyphs in the document's coordinates before requesting motion.
    func archiveMatchBounds(_ range: NSRange, in document: NSView) -> CGRect? {
        guard range.location != NSNotFound, range.length > 0,
              NSMaxRange(range) <= string.utf16.count, !hasMarkedText(),
              let manager = layoutManager, let container = textContainer else { return nil }
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = textContainerOrigin
        let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: origin.x, dy: origin.y)
        return rect.isEmpty ? nil : convert(rect, to: document)
    }

    func revealArchiveMatch(_ range: NSRange) {
        guard let scroll = enclosingScrollView, let document = scroll.documentView,
              let target = archiveMatchBounds(range, in: document),
              !scroll.documentVisibleRect.contains(target) else { return }
        scrollRangeToVisible(range)
    }

    func height(for width: CGFloat) -> CGFloat {
        guard let container = textContainer, let manager = layoutManager else { return 30 }
        if abs(container.size.width - width) > 0.01 {
            container.containerSize = .init(width: width, height: .greatestFiniteMagnitude)
        }
        manager.ensureLayout(for: container)
        let bottom = max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)
        return max(30, ceil(bottom) + 2 * textContainerInset.height)
    }

    override func draw(_ rect: NSRect) {
        super.draw(rect)
        guard string.isEmpty, !focused else { return }
        ("无转写文字" as NSString).draw(at: .init(x: 0, y: textContainerInset.height),
            withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.secondaryLabelColor])
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if !focused { focused = true; needsDisplay = true; onFocus?(true) }
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        endEditingSession()
        return true
    }

    // End the input method's real client session before the profile is
    // released. Its final insertText can differ from the provisional display.
    func finishMarkedText() -> Bool {
        guard hasMarkedText() else { return true }
        guard let window, window.firstResponder === self, window.makeFirstResponder(nil),
              !hasMarkedText() else { return false }
        persist()
        return true
    }

    func endEditingSession() {
        guard focused else { return }
        if hasMarkedText() { unmarkText() }
        focused = false
        needsDisplay = true
        onFocus?(false)
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        let accepted = super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        replacement = accepted ? replacementString.map { (affectedCharRange, $0) } : nil
        return accepted
    }

    func textDidChange(_ notification: Notification) { persist() }
    private func persist() {
        invalidateIntrinsicContentSize()
        guard !changingModel, !composing, !hasMarkedText() else { return }
        onEdit?(string, replacement)
        replacement = nil
        if !search.isEmpty { highlight() }
    }

    override func setMarkedText(_ value: Any, selectedRange: NSRange, replacementRange: NSRange) {
        composing = true
        super.setMarkedText(value, selectedRange: selectedRange, replacementRange: replacementRange)
        composing = false
    }
    override func insertText(_ value: Any, replacementRange: NSRange) {
        composing = true
        super.insertText(value, replacementRange: replacementRange)
        composing = false
        persist()
    }
    override func unmarkText() {
        super.unmarkText()
        persist()
    }
    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertTab(_:)): window?.selectNextKeyView(self)
        case #selector(insertBacktab(_:)): window?.selectPreviousKeyView(self)
        default: super.doCommand(by: selector)
        }
    }

    private func writeSelection(_ text: String) -> Bool {
        let board = clipboard ?? .general
        return ClipboardCopyIntent.writeText(text, to: board)
    }

    override func copy(_ sender: Any?) {
        guard let selection = TranscriptRanges(self) else { return }
        if !writeSelection(selection.text) { NSSound.beep() }
    }

    override func cut(_ sender: Any?) {
        performCut(write: writeSelection)
    }

    func performCut(write: @MainActor (String) -> Bool) {
        guard isEditable, !composing, !hasMarkedText(), let selection = TranscriptRanges(self) else { return }
        // A pasteboard owner may run application code. Never delete if a write
        // fails or if the text, editor, or selection changed during the call.
        let buffer = displayedBuffer
        guard write(selection.text), isEditable, !composing, !hasMarkedText(),
              displayedBuffer === buffer, string.utf16.elementsEqual(selection.source.utf16),
              TranscriptRanges(self)?.ranges == selection.ranges else {
            NSSound.beep()
            return
        }
        // Feed the actual individual replacements to the recording-aware
        // editor. A single diff would reassign untouched text between ranges.
        func removeRanges() {
            for range in selection.ranges.reversed() {
                setSelectedRange(range)
                insertText("", replacementRange: range)
            }
        }
        if let buffer, let first = selection.ranges.first {
            buffer.combineCut(selection: first, perform: removeRanges)
        } else {
            removeRanges()
        }
    }

    override func paste(_ sender: Any?) {
        guard let text = clipboard?.string(forType: .string) else { return }
        insertText(text, replacementRange: selectedRange())
    }
}
