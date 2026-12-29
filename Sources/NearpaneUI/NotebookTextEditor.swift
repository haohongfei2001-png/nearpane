import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Let the native typesetter shape and wrap each date's portion of a paragraph.
/// The ranges are only layout boundaries: no separator enters text storage or
/// the character/glyph mapping used by selection, composition and undo.
private final class NotebookDateTypesetter: NSATSTypesetter {
    var offsets: [Int] = []

    override func layoutParagraph(at origin: UnsafeMutablePointer<NSPoint>) -> Int {
        let paragraph = paragraphGlyphRange
        let separator = paragraphSeparatorGlyphRange
        guard let manager = layoutManager, paragraph.length > 0, !offsets.isEmpty else {
            return super.layoutParagraph(at: origin)
        }
        let characters = manager.characterRange(forGlyphRange: paragraph, actualGlyphRange: nil)
        guard characters.length > 0 else { return super.layoutParagraph(at: origin) }
        let boundaries = offsets[lowerBound(characters.location + 1)..<lowerBound(NSMaxRange(characters))]
        let cuts = boundaries.map { manager.glyphIndexForCharacter(at: $0) }
            .filter { $0 > paragraph.location && $0 < NSMaxRange(paragraph) }
        guard !cuts.isEmpty else { return super.layoutParagraph(at: origin) }

        defer { setParagraphGlyphRange(paragraph, separatorGlyphRange: separator) }
        var start = paragraph.location
        for end in cuts where end > start {
            setParagraphGlyphRange(NSRange(location: start, length: end - start),
                separatorGlyphRange: NSRange(location: end, length: 0))
            let next = super.layoutParagraph(at: origin)
            // Preserve AppKit's continuation when a text container fills up.
            guard next >= end else { return next }
            start = end
        }
        setParagraphGlyphRange(NSRange(location: start, length: NSMaxRange(paragraph) - start),
            separatorGlyphRange: separator)
        return super.layoutParagraph(at: origin)
    }

    private func lowerBound(_ offset: Int) -> Int {
        var low = 0, high = offsets.count
        while low < high {
            let middle = low + (high - low) / 2
            if offsets[middle] < offset { low = middle + 1 }
            else { high = middle }
        }
        return low
    }
}

#if DEBUG
/// Actual event delivery, observed by the native acceptance runner only.
@MainActor public protocol NotebookNativeMouseWitness: AnyObject {
    var notebookMouseDownCount: Int { get }
}
#endif

/// The sidebar and library use the same native plain-text editor. Updating a
/// different view of a record never resets the active IME composition or caret.
struct NotebookTextEditor: NSViewRepresentable {
    struct DateMarker: Equatable {
        var offset: Int
        var title: String

        // A leading Return belongs to the previous line. Place both the
        // heading and the calendar caret after that one native line break.
        func layoutOffset(in text: NSString) -> Int {
            guard offset > 0, offset < text.length,
                  NotebookTextProjection.isLineSeparator(text.character(at: offset)) else { return offset }
            let crlf = text.character(at: offset) == 13 && offset + 1 < text.length &&
                text.character(at: offset + 1) == 10
            return offset + (crlf ? 2 : 1)
        }

        // The persisted day is a local calendar component, not a UTC timestamp.
        // Keep IDs and text offsets unchanged and retain the year for older notes.
        func displayTitle(year: Int) -> String {
            let parts = title.split(separator: "-")
            guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
                  (1...12).contains(m), (1...31).contains(d) else { return title }
            let calendar = Calendar(identifier: .gregorian)
            guard let day = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)),
                  calendar.component(.day, from: day) == d else { return title }
            let weekday = ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: day) - 1]
            let prefix = y == year ? "" : "\(y) 年 "
            return "\(prefix)\(m) 月 \(d) 日  周\(weekday)"
        }
    }

    /// One notebook shares its insertion point across sidebar and main window.
    /// This is transient editor state, never date/session activity or disk data.
    @MainActor final class Position {
        var selection: NSRange?
    }

    /// Owned by one presentation surface, never shared by two mounted hosts.
    /// Keeps native layout, composition and scrolling through view teardown.
    /// Continuous text uses the document's history; independent editors keep
    /// their native history here.
    @MainActor final class Session {
        fileprivate let history = UndoManager()
        var onTaskFocus: (() -> Void)?
        fileprivate var scroll: PaperScrollView?
        fileprivate var editorCoordinator: Coordinator?
        fileprivate var scrollOrigin = CGPoint.zero

        // Focus can return to the search field before its earlier results arrive.
        // Remember the intervening visit instead of sampling only the current responder.
        fileprivate(set) var documentFocusRevision: UInt64 = 0

        var editingDocument: Bool {
            guard let editor = scroll?.documentView as? NSTextView else { return false }
            return editor.window?.firstResponder === editor || editor.hasMarkedText()
        }

        func selectedRange(at revision: UInt64) -> NSRange? {
            guard let editor = scroll?.documentView as? NSTextView, !editor.hasMarkedText(),
                  editorCoordinator?.displayedRevision == revision else { return nil }
            return editor.selectedRange()
        }

        private enum FileInsertError: Error { case changed }

        func choosePlainText(for notebook: SidebarNotebook) {
            let revision = notebook.textRevision
            guard let editor = scroll?.documentView as? TextView, let window = editor.window,
                  editor.isEditable, window.attachedSheet == nil, editor.selectedRanges.count == 1,
                  let range = selectedRange(at: revision) else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.plainText]
            panel.prompt = "插入"
            panel.message = "将 UTF-8 文本插入光标处或选区之后（最多 2 MB），可撤销。"
            panel.beginSheetModal(for: window) { [weak self, weak editor, weak window] response in
                guard response == .OK, let url = panel.url else { return }
                Task { @MainActor in
                    do {
                        let text = try await Task.detached(priority: .userInitiated) {
                            try NotebookTextEditor.readPlainText(url)
                        }.value
                        guard let self, let editor, let window, window.isVisible,
                              editor.window === window, self.scroll?.documentView === editor,
                              self.selectedRange(at: revision) == range,
                              editor.insertDocument(text, at: range, revision: revision, in: notebook)
                        else { throw FileInsertError.changed }
                    } catch {
                        guard let window, window.isVisible, window.attachedSheet == nil else { return }
                        let alert = NSAlert()
                        alert.messageText = "未插入文本"
                        alert.informativeText = error is FileInsertError
                            ? "正文或光标位置已变化，请重新选择文件。"
                            : "请选择不超过 2 MB 的非空 UTF-8 纯文本文件。"
                        alert.beginSheetModal(for: window) { _ in }
                    }
                }
            }
        }

        /// End only this editor's input before inserting a search field or
        /// another task. AppKit settles the old editor's own input context.
        func yieldEditingFocus() -> Bool {
            guard let editor = scroll?.documentView as? NSTextView,
                  let coordinator = editorCoordinator,
                  let window = editor.window, window.firstResponder === editor else { return true }
            NotebookTextEditor.finishNativeEditing(editor, coordinator: coordinator)
            // Leaving the responder chain and receiving the IME's final
            // insertText are separate events. The old editor still owns
            // any remaining marked range. Only a refused handoff blocks us.
            return window.firstResponder !== editor
        }

        /// A search/date action belongs to this paper. Another panel
        /// can be the key window during a mouse or accessibility action.
        func finishDocumentComposition() {
            guard let editor = scroll?.documentView as? NSTextView, editor.hasMarkedText(),
                  let coordinator = editorCoordinator, editor.delegate === coordinator,
                  editor.window?.firstResponder === editor else { return }
            NotebookTextEditor.finishNativeEditing(editor, coordinator: coordinator)
        }

        /// A writing action must accept the very next key. A queued scroll
        /// alone leaves the search field (or the old selection) in charge.
        func resumeWriting() -> Bool {
            guard let scroll, let editor = scroll.documentView as? TextView,
                  let owner = editorCoordinator, editor.delegate === owner,
                  let window = editor.window, window.attachedSheet == nil, editor.isEditable,
                  !editor.isDismantling, !editor.isHiddenOrHasHiddenAncestor else { return false }
            finishDocumentComposition()
            guard !editor.hasMarkedText(), window.focusForEditing(editor),
                  !editor.hasMarkedText(), editor.delegate === owner else { return false }
            if owner.displayedRevision != owner.parent.liveRevision { editor.synchronizeBeforeInput() }
            owner.lastScrollRequest = owner.parent.scrollRequest
            owner.searchSelection = nil
            owner.searchViewport = nil
            scroll.restoredOrigin = nil
            scroll.writingPage?.refresh()
            scroll.layoutSubtreeIfNeeded()
            let end = NSRange(location: editor.textStorage?.length ?? 0, length: 0)
            editor.setSelectedRange(end)
            editor.scrollRangeToVisible(end)
            owner.parent.position?.selection = end
            return true
        }

        func clearSearchSelection() {
            guard let coordinator = editorCoordinator else { return }
            // Closing Find may precede the queued native selection, including
            // when an IME was holding it back. Retire that command now. Date
            // jumps are insertion points, never nonempty search ranges.
            if let range = coordinator.parent.scrollRange, range.length > 0 {
                coordinator.lastScrollRequest = coordinator.parent.scrollRequest
            }
            defer { coordinator.searchViewport = nil }
            guard let scroll, let editor = scroll.documentView as? NSTextView, !editor.hasMarkedText(),
                  let match = coordinator.searchSelection else { return }
            coordinator.searchSelection = nil
            guard editor.selectedRanges.count == 1, editor.selectedRange() == match else { return }
            let origin = coordinator.unmovedSearchOrigin(in: editor)
            editor.setSelectedRange(NSRange(location: NSMaxRange(match), length: 0))
            if let origin {
                scroll.contentView.scroll(to: origin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }

        fileprivate func coordinator(for parent: NotebookTextEditor) -> Coordinator {
            if let editorCoordinator {
                editorCoordinator.parent = parent.coordinatorParent
                // View-local command counters restart when a library page is
                // rebuilt. Zero means no new navigation, not a jump to the end.
                if parent.scrollRequest == 0 { editorCoordinator.lastScrollRequest = 0 }
                return editorCoordinator
            }
            let value = Coordinator(parent.coordinatorParent)
            editorCoordinator = value
            return value
        }
    }
    nonisolated static func readPlainText(_ url: URL) throws -> String {
        let bytes = try NotebookPersistence.read(url, maximumBytes: 2_000_000)
        let payload = bytes.dropFirst(bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0)
        guard !payload.isEmpty, !payload.contains(0), let text = String(data: payload, encoding: .utf8)
        else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return text
    }

    struct ContextMenuAction {
        let id: String
        let title: String
        var enabled = true
        let perform: @MainActor () -> Void
    }

    @Binding var text: String
    let identifier: String
    var accessibilityHelp: String? = nil
    var isSidebarEditor = false
    static let textVerticalInset: CGFloat = 3
    static let taskLineSpacing: CGFloat = 1

    var fontSize: CGFloat = 14
    var lineSpacing: CGFloat = 0
    var foreground: NSColor? = nil
    var focusRequest: Int = 0
    var onFocusRequestFinished: () -> Void = {}
    var startsAtEnd = false
    var onFocusChanged: (Bool) -> Void = { _ in }
    var onEndTaskEditing: (() -> Void)? = nil
    var contextMenuActions: [ContextMenuAction] = []
    var revision: UInt64? = nil
    // The rendered revision can lag a peer's edit by one SwiftUI update.
    // Task rows have their own native history and no documentHistory.
    var liveTaskRevision: (() -> UInt64)? = nil
    private var liveRevision: UInt64? { documentHistory?.notebook?.textRevision ?? liveTaskRevision?() }
    var dateMarkers: [DateMarker] = []
    var showsWritingDate = false
    var position: Position? = nil
    var session: Session? = nil
    // The outer list may recycle a row. A search action should scroll it only once.
    final class TaskFindRequest {
        let id: UUID
        let range: NSRange
        var consumed = false
        init(id: UUID, range: NSRange) { self.id = id; self.range = range }
    }
    var taskHighlights: [NSRange] = []
    var activeTaskHighlight: NSRange?
    var taskFindRequest: TaskFindRequest?
    var documentHistory: NotebookDocumentHistory? = nil
    var scrollRequest: UInt64 = 0
    var scrollRange: NSRange? = nil
    var isAutomaticSearch = false
    var searchFocusRevision: UInt64? = nil
    var onTextEdit: ((NotebookTextChange, String) -> NotebookTextAcceptance?)? = nil

    @MainActor static func finishMarkedText(matching acceptsIdentifier: (String) -> Bool = { _ in true }) {
        guard let editor = NSApp?.keyWindow?.firstResponder as? NSTextView,
              let coordinator = editor.delegate as? Coordinator, editor.hasMarkedText(),
              acceptsIdentifier(editor.accessibilityIdentifier() ?? "") else { return }
        finishNativeEditing(editor, coordinator: coordinator)
    }

    /// Let AppKit deactivate the input context while the real client and its
    /// delegate are still attached. An IME's marked display can contain syllable
    /// separators which are absent from its eventual insertText callback.
    @MainActor private static func finishNativeEditing(_ editor: NSTextView, coordinator: Coordinator) {
        let wasComposing = editor.hasMarkedText()
        let previousText = editor.string
        if let window = editor.window, window.firstResponder === editor {
            guard window.makeFirstResponder(nil) else { return }
        }
        // Read only AFTER the responder transition and native unmarking. Never
        // promote a pre-transition snapshot of provisional input to user text.
        guard !editor.hasMarkedText(), wasComposing || editor.string != previousText else { return }
        coordinator.synchronizeCommittedText(in: editor)
    }

    /// A domain button must finish the sidebar's live composition before its
    /// editor leaves the view tree, without touching the management editor.
    @MainActor static func finishSidebarEditing() {
        guard let window = NSApp?.keyWindow,
              let editor = window.firstResponder as? NSTextView,
              let coordinator = editor.delegate as? Coordinator,
              coordinator.parent.isSidebarEditor else { return }
        finishMarkedText()
        window.makeFirstResponder(nil)
    }

    /// Session owns the coordinator. Its binding copy must not own Session back.
    private var coordinatorParent: Self {
        var copy = self
        copy.session = nil
        return copy
    }

    func makeCoordinator() -> Coordinator { session?.coordinator(for: self) ?? Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        if let session, let scroll = session.scroll, let editor = scroll.documentView as? TextView {
            editor.allowsEditingFocus = context.environment.isEnabled
            editor.useDocumentHistory(documentHistory)
            editor.attachCoordinator(context.coordinator)
            editor.contextMenuOwner = context.coordinator
            scroll.restoredOrigin = session.scrollOrigin
            if isSidebarEditor || showsWritingDate, let notebook = documentHistory?.notebook {
                scroll.attachWritingPage(notebook, document: showsWritingDate)
            }
            scroll.needsLayout = true
            return scroll
        }
        let scroll = PaperScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.horizontalScrollElasticity = .none
        let editor = TextView(frame: .zero)
        editor.allowsEditingFocus = context.environment.isEnabled
        editor.editingSession = session
        editor.useDocumentHistory(documentHistory)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 0, height: Self.textVerticalInset)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = [.width]
        editor.setAccessibilityIdentifier(identifier)
        editor.setAccessibilityLabel(identifier.hasPrefix("task-board") ? "待办正文" : "记事本正文")
        editor.setAccessibilityHelp(accessibilityHelp)
        editor.string = text
        context.coordinator.recordIdentifier = identifier
        context.coordinator.displayedRevision = revision
        context.coordinator.applyTypographyIfNeeded(to: editor)
        editor.delegate = context.coordinator
        editor.contextMenuOwner = context.coordinator
        editor.dateMarkers = dateMarkers
        editor.layoutManager?.delegate = editor
        scroll.documentView = editor
        session?.scroll = scroll
        if let saved = position?.selection ?? (startsAtEnd ? NSRange(location: (editor.string as NSString).length, length: 0) : nil) {
            let count = (editor.string as NSString).length
            let start = min(max(0, saved.location), count)
            let selected = NSRange(location: start, length: min(max(0, saved.length), count - start))
            editor.setSelectedRange(selected)
            if isSidebarEditor || showsWritingDate, let notebook = documentHistory?.notebook {
                scroll.attachWritingPage(notebook, document: showsWritingDate)
            }
            if !isSidebarEditor {
                // A new paper can already have been scrolled or searched
                // by the time the deferred first layout reaches the caret.
                let initialOrigin = scroll.contentView.bounds.origin
                DispatchQueue.main.async { [weak editor, weak scroll] in
                    guard let editor, let scroll, editor.selectedRange() == selected,
                          scroll.contentView.bounds.origin == initialOrigin else { return }
                    editor.scrollRangeToVisible(selected)
                }
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = session == nil ? self : coordinatorParent
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.setAccessibilityIdentifier(identifier)
        (editor as? TextView)?.allowsEditingFocus = context.environment.isEnabled
        editor.setAccessibilityHelp(accessibilityHelp)
        var replacedText = false
        let alreadyCurrent = revision != nil && context.coordinator.displayedRevision == revision &&
            context.coordinator.recordIdentifier == identifier
        if !alreadyCurrent {
            replacedText = context.coordinator.synchronizeModelText(in: editor)
        }
        if !editor.hasMarkedText() { context.coordinator.displayedRevision = revision }
        context.coordinator.applyTypographyIfNeeded(to: editor, force: replacedText)
        context.coordinator.recordIdentifier = identifier
        if let native = editor as? TextView, !editor.hasMarkedText() { native.dateMarkers = dateMarkers }
        (scroll as? PaperScrollView)?.writingPage?.documentUpdated()
        context.coordinator.scheduleDocumentNavigation(in: editor)
        context.coordinator.updateTaskHighlights(in: editor, force: replacedText)
        if focusRequest != context.coordinator.lastFocusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            (editor as? TextView)?.requestFocusWhenAttached(focusRequest > 0)
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        // Resigning the responder can synchronously finish a task even before
        // detachCoordinator. Neither path may write into a graph being destroyed.
        (editor as? TextView)?.isDismantling = true
        // Only the focused or composing editor may finish native input. A
        // dormant view must not overwrite a newer edit from another surface.
        if editor.hasMarkedText() || editor.window?.firstResponder === editor {
            finishNativeEditing(editor, coordinator: coordinator)
        }
        if editor.window?.isKeyWindow == true, editor.window?.firstResponder === editor {
            coordinator.parent.position?.selection = editor.selectedRange()
        }
        if editor.window?.firstResponder === editor { editor.window?.makeFirstResponder(nil) }
        (editor as? TextView)?.editingSession?.scrollOrigin = scroll.contentView.bounds.origin
        (scroll as? PaperScrollView)?.writingPage?.detach()
        coordinator.clearTaskHighlights(in: editor)
        if let native = editor as? TextView { native.detachCoordinator(coordinator) }
        else { editor.delegate = nil }
        (editor as? TextView)?.contextMenuOwner = nil
    }

    /// Empty paper is an editing target across the whole viewport. Updating only
    /// the native minimum size leaves text, marked text and selection untouched.
    @MainActor final class PaperScrollView: NSScrollView {
        var restoredOrigin: CGPoint?
        private(set) var writingPage: NotebookDayViewport?

        func attachWritingPage(_ notebook: SidebarNotebook, document: Bool) {
            let page = writingPage ?? NotebookDayViewport(document: document)
            writingPage = page
            page.attach(to: self, notebook: notebook)
        }

        override func setFrameSize(_ newSize: NSSize) {
            if newSize != frame.size { writingPage?.willResize(in: self) }
            super.setFrameSize(newSize)
        }

        override func scrollWheel(with event: NSEvent) {
            super.scrollWheel(with: event)
            if event.scrollingDeltaY < 0 { writingPage?.returnedToEnd(in: self) }
        }

        override func layout() {
            super.layout()
            guard let editor = documentView as? NSTextView, contentSize.height > 0 else { return }
            if let writingPage, let native = editor as? TextView {
                writingPage.layout(in: self, editor: native)
            } else if editor.minSize.height != contentSize.height {
                editor.minSize = NSSize(width: 0, height: contentSize.height)
                editor.sizeToFit()
            }
            if let origin = restoredOrigin, window != nil, contentSize.width > 0 {
                restoredOrigin = nil
                if let container = editor.textContainer { editor.layoutManager?.ensureLayout(for: container) }
                contentView.scroll(to: origin)
                reflectScrolledClipView(contentView)
            }
        }
    }

    /// Keep AppKit's standard selection/editing menu and add only the actions
    /// supplied by this record's surface. The library's empty default is unchanged.
    // This text view owns and lays out its text system on the main actor. The
    // Objective-C delegate protocol itself does not declare that isolation.
    @MainActor final class TextView: NSTextView, @MainActor NSLayoutManagerDelegate {
        fileprivate weak var editingSession: Session?
        private weak var documentHistory: NotebookDocumentHistory?
        private let compositionHistory = UndoManager()
        fileprivate let undoSource = UUID()
        // AppKit can register provisional IME actions even with allowsUndo=false.
        // Its view-local coalescing must never see the committed document stack.
        override var undoManager: UndoManager? {
            documentHistory == nil ? (editingSession?.history ?? super.undoManager) : compositionHistory
        }
        var commandUndoManager: UndoManager? { documentHistory?.manager ?? undoManager }

        fileprivate func useDocumentHistory(_ history: NotebookDocumentHistory?) {
            // AppKit's per-view inverses refer to a private text-storage copy.
            // The document records accepted edits once, after IME reconciliation.
            // The private native manager keeps automatic event grouping for
            // marked text; only committed edits enter the document manager.
            let nativeUndo = history == nil
            if allowsUndo != nativeUndo { allowsUndo = nativeUndo }
            documentHistory = history
            history?.attach(self)
        }

        func trackPeerEdit(_ change: NotebookTextChange, source: UUID?, from: UInt64, to: UInt64) {
            guard source != undoSource,
                  let owner = (delegate as? Coordinator) ?? editingSession?.editorCoordinator else { return }
            owner.trackPeerEdit(change, selection: selectedRange(), from: from, to: to)
        }

        func synchronizeDocumentHistory(_ history: NotebookDocumentHistory, change: NotebookTextChange,
                                        from: UInt64, to: UInt64, selection: NSRange) {
            guard documentHistory === history else { return }
            // Replay changes the model first. Even the original writer has
            // not applied this inverse yet. Track its exact span once, also
            // for detached editors and compositions that cannot redraw now.
            trackPeerEdit(change, source: nil, from: from, to: to)
            guard !hasMarkedText(), let owner = delegate as? Coordinator else { return }
            let replaced = owner.synchronizeModelText(in: self)
            owner.applyTypographyIfNeeded(to: self, force: replaced)
            if window?.isKeyWindow == true, window?.firstResponder === self {
                let count = (string as NSString).length
                let start = min(selection.location, count)
                setSelectedRange(NSRange(location: start, length: min(selection.length, count - start)))
                scrollRangeToVisible(selectedRange())
            }
        }

        // The window's default undo: / redo: actions use its own history.
        // Standard nil-target menu commands must stop at the actual client to
        // use the document history rather than the window's unrelated history.
        @objc func undo(_ sender: Any?) {
            synchronizePendingEdit()
            guard isEditable, allowsUndo || documentHistory != nil, let history = commandUndoManager, history.canUndo else { return }
            documentHistory?.endTyping()
            history.undo()
        }

        @objc func redo(_ sender: Any?) {
            synchronizePendingEdit()
            guard isEditable, allowsUndo || documentHistory != nil, let history = commandUndoManager, history.canRedo else { return }
            documentHistory?.endTyping()
            history.redo()
        }

        override func validateMenuItem(_ item: NSMenuItem) -> Bool {
            if item.action == #selector(undo(_:)) { return isEditable && (allowsUndo || documentHistory != nil) && commandUndoManager?.canUndo == true }
            if item.action == #selector(redo(_:)) { return isEditable && (allowsUndo || documentHistory != nil) && commandUndoManager?.canRedo == true }
            return super.validateMenuItem(item)
        }

        private var detachedCompositionCoordinator: Coordinator?
        private var nativeInputDepth = 0
        var isProcessingNativeInput: Bool { nativeInputDepth > 0 }
        // The workspace stays mounted under Settings to retain selection and scroll.
        // AppKit can still target an offscreen view directly or via the key loop.
        fileprivate var allowsEditingFocus = true {
            didSet {
                if !allowsEditingFocus && pendingFocusRequest { focusInvalidated = true }
            }
        }
        override var acceptsFirstResponder: Bool { allowsEditingFocus && super.acceptsFirstResponder }
        private var focusInvalidated = false
        private var pendingFocusRequest = false {
            didSet { if !pendingFocusRequest { handoffSource = nil } }
        }
        private var handoffSource: FocusSource?
        private var requestGeneration: UInt64 = 0
        private var ownsTaskFocus = false
        fileprivate var taskBeforeEditing: String?
        fileprivate var isDismantling = false

        // Lazy rows can update before their native editor joins a window.
        // Keep only the outstanding request; attachment completes it once.
        fileprivate func requestFocusWhenAttached(_ requested: Bool) {
            focusInvalidated = !allowsEditingFocus
            pendingFocusRequest = requested
            // SwiftUI can mount a lazy row after the user has already resumed
            // editing the previous row. Start watching at request time.
            handoffSource = nil
            if requested, window == nil, let active = NSApp?.keyWindow {
                handoffSource = FocusSource(panel: active, editor: active.firstResponder as? NSTextView)
            }
            schedulePendingFocus()
        }

        // A responder can receive more input without changing identity, text
        // length or caret offset. Observe just the queued handoff, never copy
        // the entire notebook to decide whether a retry is still wanted.
        @MainActor private final class FocusSource: NSObject {
            private(set) var changed = false
            private weak var editor: NSTextView?
            private let markedRange: NSRange?

            init(panel: NSWindow, editor: NSTextView?) {
                self.editor = editor
                markedRange = editor?.markedRange()
                super.init()
                // A key-window round trip can finish before the next main
                // turn. The original click must not survive that interruption.
                NotificationCenter.default.addObserver(self, selector: #selector(invalidate(_:)),
                                                       name: NSWindow.didResignKeyNotification, object: panel)
                NotificationCenter.default.addObserver(self, selector: #selector(invalidate(_:)),
                                                       name: NSApplication.didResignActiveNotification, object: NSApp)
                guard let editor else { return }
                for name in [NSText.didChangeNotification, NSTextView.didChangeSelectionNotification] {
                    NotificationCenter.default.addObserver(self, selector: #selector(invalidate(_:)),
                                                           name: name, object: editor)
                }
            }

            @objc private func invalidate(_ notification: Notification) { changed = true }
            var hasNewInput: Bool { changed || editor?.markedRange() != markedRange }
            deinit { NotificationCenter.default.removeObserver(self) }
        }

        private func schedulePendingFocus() {
            requestGeneration &+= 1
            guard pendingFocusRequest, let panel = window else { return }
            let generation = requestGeneration
            if handoffSource?.hasNewInput == true { focusInvalidated = true }
            weak var previous = panel.firstResponder
            let source = FocusSource(panel: panel, editor: previous as? NSTextView)
            handoffSource = source
            // A non-key sidebar can start an explicit edit. Once the request
            // is queued, a newly chosen key window supersedes it.
            weak var initialKeyWindow = NSApp.keyWindow
            let startedKey = panel.isKeyWindow
            // An explicit new row can be visible to the next key event
            // before a queued main-thread block runs. Claim an empty slot
            // now. Never displace an editor or activate a different panel.
            if !focusInvalidated, allowsEditingFocus, panel.isKeyWindow,
               previous == nil || previous === panel, panel.attachedSheet == nil,
               !isHiddenOrHasHiddenAncestor, let owner = delegate as? Coordinator,
               owner.parent.onEndTaskEditing != nil, !hasMarkedText(),
               panel.focusForEditing(self) {
                if !string.isEmpty && !hasMarkedText() {
                    setSelectedRange(NSRange(location: string.utf16.count, length: 0))
                }
                pendingFocusRequest = false
                DispatchQueue.main.async { [weak self, weak owner] in
                    guard let self, let owner, self.requestGeneration == generation,
                          self.delegate === owner else { return }
                    owner.parent.onFocusRequestFinished()
                }
                return
            }
            // An attachment and an update can both enqueue work. Only the latest
            // request may run, and a later explicit focus change takes priority.
            func attempt(retry: Bool) {
                DispatchQueue.main.async { [weak self, weak panel, weak previous, weak initialKeyWindow] in
                    guard let self, let panel, self.requestGeneration == generation,
                          self.pendingFocusRequest, self.window === panel,
                          let owner = self.delegate as? Coordinator else { return }
                    // Consume cancelled requests in the board as well. A lazy
                    // row remount must not resurrect an abandoned handoff.
                    @MainActor func finishRequest() {
                        guard self.requestGeneration == generation, self.delegate === owner,
                              self.pendingFocusRequest else { return }
                        self.pendingFocusRequest = false
                        owner.parent.onFocusRequestFinished()
                    }
                    // Task actions already claimed the keyboard at the click.
                    // A different key window now means the user moved on.
                    let stillRequested = panel.isKeyWindow ||
                        (owner.parent.onEndTaskEditing == nil && !startedKey && NSApp.keyWindow === initialKeyWindow)
                    let alreadyFocused = panel.firstResponder === self
                    guard !self.focusInvalidated, self.allowsEditingFocus,
                          stillRequested, panel.attachedSheet == nil,
                          alreadyFocused || !source.hasNewInput,
                          panel.firstResponder === previous || panel.firstResponder === panel ||
                          panel.firstResponder === self || panel.firstResponder == nil else {
                        finishRequest()
                        return
                    }
                    guard panel.focusForEditing(self) else {
                        // AppKit can refuse a transition during the current layout.
                        // Never poll, bypass a sheet or take focus from another editor.
                        if retry, panel.canBecomeKey, !self.isHiddenOrHasHiddenAncestor,
                           panel.firstResponder === previous || panel.firstResponder === self {
                            attempt(retry: false)
                        } else {
                            finishRequest()
                        }
                        return
                    }
                    guard self.requestGeneration == generation, self.delegate === owner else { return }
                    if !alreadyFocused && !self.hasMarkedText() {
                        self.setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
                    }
                    finishRequest()
                }
            }
            attempt(retry: true)
        }

        fileprivate func attachCoordinator(_ coordinator: Coordinator) {
            isDismantling = false
            detachedCompositionCoordinator = nil
            delegate = coordinator
        }

        private func endTaskEditing(_ coordinator: Coordinator) {
            guard let finish = coordinator.parent.onEndTaskEditing else { return }
            guard isDismantling else { finish(); return }
            // Capture the outgoing row's action, not a coordinator whose
            // parent may be replaced by a subsequent mount of this Session.
            DispatchQueue.main.async { [weak self] in
                guard self?.pendingFocusRequest != true, self?.ownsTaskFocus != true,
                      self?.hasMarkedText() != true else { return }
                finish()
            }
        }

        fileprivate func detachCoordinator(_ coordinator: Coordinator) {
            guard delegate === coordinator else { return }
            // A real Representable teardown cancels its outstanding focus
            // handoff. A later mount may explicitly request the same row again;
            // merely leaving/rejoining a window keeps a live request intact.
            let shouldFinishTask = pendingFocusRequest || ownsTaskFocus
            pendingFocusRequest = false
            ownsTaskFocus = false
            coordinator.lastFocusRequest = 0
            // Input methods may deliver the final native insert after both
            // responder resignation and SwiftUI teardown. Keep only that live
            // composition connected; a dormant editor still detaches normally.
            detachedCompositionCoordinator = hasMarkedText() ? coordinator : nil
            if detachedCompositionCoordinator == nil {
                delegate = nil
                if shouldFinishTask { endTaskEditing(coordinator) }
                // Retained task sessions keep AppKit's text, caret and undo
                // manager, never the old SwiftUI page and its callbacks.
                if editingSession?.onTaskFocus != nil { editingSession?.editorCoordinator = nil }
            }
        }

        fileprivate func completeDetachedComposition(synchronize: Bool = false) {
            guard nativeInputDepth == 0, !hasMarkedText() else { return }
            if let coordinator = delegate as? Coordinator {
                if synchronize, coordinator.compositionBase != nil { coordinator.synchronizeCommittedText(in: self) }
                coordinator.compositionBase = nil
                if coordinator.compositionNeedsDisplaySync {
                    coordinator.compositionNeedsDisplaySync = false
                    // A cancelled/rebased composition can accept an empty
                    // delta while another surface or undo already changed the
                    // document. No model publication will schedule another
                    // SwiftUI update: pull the accepted text before more input.
                    let replaced = coordinator.synchronizeModelText(in: self)
                    coordinator.applyTypographyIfNeeded(to: self, force: replaced)
                    dateMarkers = coordinator.parent.showsWritingDate ?
                        coordinator.parent.documentHistory?.notebook?.documentDateMarkers ?? coordinator.parent.dateMarkers :
                        coordinator.parent.dateMarkers
                }
                coordinator.scheduleDocumentNavigation(in: self)
            }
            if documentHistory != nil, !compositionHistory.isUndoing, !compositionHistory.isRedoing,
               compositionHistory.canUndo || compositionHistory.canRedo {
                // After the outer native call has finished, provisional ranges
                // are obsolete. Keep them while marked text is still alive,
                // including a detached IME client waiting for its final commit.
                breakUndoCoalescing()
                compositionHistory.removeAllActions()
            }
            if ownsTaskFocus, window?.firstResponder !== self {
                ownsTaskFocus = false
                if let owner = delegate as? Coordinator { endTaskEditing(owner) }
            }
            writingPage?.documentUpdated()
            guard let coordinator = detachedCompositionCoordinator else { return }
            endTaskEditing(coordinator)
            // Synchronization may remount the retained editor. That new mounted
            // owner keeps receiving subsequent input instead of being detached.
            guard detachedCompositionCoordinator === coordinator else { return }
            detachedCompositionCoordinator = nil
            if delegate === coordinator { delegate = nil }
            if editingSession?.onTaskFocus != nil { editingSession?.editorCoordinator = nil }
        }

        // A menu action or the first key after changing windows can arrive
        // before the next SwiftUI render. Losing a selection to a peer edit
        // must not silently turn a selection deletion into a caret deletion.
        private var hasPendingPeerEdit: Bool {
            guard nativeInputDepth == 0, !hasMarkedText(), let owner = delegate as? Coordinator,
                  owner.compositionBase == nil, let revision = owner.parent.liveRevision else { return false }
            return owner.displayedRevision != revision
        }

        @discardableResult private func synchronizePendingEdit() -> Bool {
            guard hasPendingPeerEdit else { return true }
            let wasSelected = selectedRange().length > 0
            synchronizeBeforeInput()
            return !wasSelected || selectedRange().length > 0
        }

        override func copy(_ sender: Any?) {
            synchronizePendingEdit()
            super.copy(sender)
        }

        // Copy, cut and native text dragging share AppKit's plain-text writer.
        // A virtual new day should read as a new paragraph outside Nearpane,
        // without inserting characters into storage or shifting undo ranges.
        override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            // NSTextView still advertises NSStringPboardType on macOS 27.
            // It resolves to plain text on read, but its raw value differs
            // from NSPasteboard.PasteboardType.string on the writer path.
            guard (type == .string || type.rawValue == "NSStringPboardType"),
                  selectedRanges.count == 1, !hasMarkedText(),
                  let notebook = documentHistory?.notebook else {
                return super.writeSelection(to: pboard, type: type)
            }
            let range = selectedRange()
            guard let rendered = datedCopy(notebook.continuousProjection, range: range) else {
                return super.writeSelection(to: pboard, type: type)
            }
            guard pboard.setString(rendered, forType: type) else { return false }
            documentHistory?.copiedSelection = .init(board: pboard.name, changeCount: pboard.changeCount,
                revision: notebook.textRevision, range: range)
            return true
        }

        // nil means AppKit can copy the original bytes unchanged.
        private func datedCopy(_ projection: NotebookTextProjection, range: NSRange) -> String? {
            let source = string as NSString
            guard range.location != NSNotFound, range.length > 0, range.location <= source.length,
                  range.length <= source.length - range.location,
                  projection.dayBreaks.contains(where: { $0 > range.location && $0 < NSMaxRange(range) }),
                  projection.text.utf16.elementsEqual(string.utf16) else { return nil }
            var start = range.location
            let end = NSMaxRange(range)
            var result = ""
            for offset in projection.dayBreaks where offset > start && offset < end {
                guard NotebookTextProjection.needsDaySeparator(at: offset, in: source) else { continue }
                result += source.substring(with: NSRange(location: start, length: offset - start))
                result += "\n"
                start = offset
            }
            guard start != range.location else { return nil }
            result += source.substring(with: NSRange(location: start, length: end - start))
            return result
        }

        // External plain text can be byte-identical to our dated rendering.
        // Only the same board generation, selection and unedited document
        // prove these newlines were synthesized here. A return is always real.
        private func acceptsOriginalCopy(_ pboard: NSPasteboard) -> Bool {
            guard isEditable, !hasMarkedText(), selectedRanges.count == 1,
                  let stamp = documentHistory?.copiedSelection, stamp.board == pboard.name,
                  stamp.changeCount == pboard.changeCount, stamp.range == selectedRange(),
                  let notebook = documentHistory?.notebook, stamp.revision == notebook.textRevision,
                  let expected = datedCopy(notebook.continuousProjection, range: stamp.range),
                  let plain = pboard.string(forType: .string), plain.utf16.elementsEqual(expected.utf16),
                  pboard.changeCount == stamp.changeCount else { return false }
            setSelectedRange(NSRange(location: NSMaxRange(stamp.range), length: 0))
            return true
        }

        override func readSelection(from pboard: NSPasteboard) -> Bool {
            acceptsOriginalCopy(pboard) || super.readSelection(from: pboard)
        }

        override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            if (type == .string || type.rawValue == "NSStringPboardType"), acceptsOriginalCopy(pboard) { return true }
            return super.readSelection(from: pboard, type: type)
        }

        override func paste(_ sender: Any?) {
            synchronizePendingEdit()
            if !acceptsOriginalCopy(.general) { super.paste(sender) }
        }

        override func cut(_ sender: Any?) {
            if synchronizePendingEdit() { super.cut(sender) }
        }

        override func delete(_ sender: Any?) {
            if synchronizePendingEdit() { super.delete(sender) }
        }

        override func deleteForward(_ sender: Any?) {
            if synchronizePendingEdit() { super.deleteForward(sender) }
        }

        override func deleteWordForward(_ sender: Any?) {
            if synchronizePendingEdit() { super.deleteWordForward(sender) }
        }

        override func deleteToEndOfLine(_ sender: Any?) {
            if synchronizePendingEdit() { super.deleteToEndOfLine(sender) }
        }

        override func deleteToEndOfParagraph(_ sender: Any?) {
            if synchronizePendingEdit() { super.deleteToEndOfParagraph(sender) }
        }

        // AppKit may replace a word away from the caret. Only remap an
        // explicit target when the peer actually advanced the document.
        // Leave ranges inside a live IME composition in native coordinates.
        private func synchronizedReplacement(_ requested: NSRange) -> NSRange? {
            guard hasPendingPeerEdit else { return requested }
            if requested.location == NSNotFound {
                synchronizeBeforeInput()
                return requested
            }
            if requested == selectedRange() {
                return synchronizePendingEdit() ? selectedRange() : nil
            }
            let old = string
            let tracked = (delegate as? Coordinator)?.explicitTarget(requested, in: old)
            synchronizeBeforeInput()
            guard tracked?.location != NSNotFound else { return nil }
            let mapped = NotebookTextProjection.selection(requested, from: old, to: string, tracked: tracked)
            guard requested.length == 0 || mapped.length > 0 else { return nil }
            return mapped
        }

        func insertDocument(_ text: String, at range: NSRange, revision: UInt64, in notebook: SidebarNotebook) -> Bool {
            guard isEditable, !hasMarkedText(), selectedRanges.count == 1, selectedRange() == range,
                  documentHistory?.notebook === notebook, notebook.readable,
                  notebook.textRevision == revision, range.location != NSNotFound,
                  NSMaxRange(range) <= string.utf16.count else { return false }
            notebook.documentHistory.endTyping()
            insertText(text, replacementRange: NSRange(location: NSMaxRange(range), length: 0))
            notebook.documentHistory.endTyping()
            return notebook.textRevision != revision
        }

        override func insertText(_ insertString: Any, replacementRange: NSRange) {
            guard let target = synchronizedReplacement(replacementRange) else { return }
            nativeInputDepth += 1
            defer {
                nativeInputDepth -= 1
                completeDetachedComposition()
            }
            super.insertText(insertString, replacementRange: target)
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            guard let mapped = synchronizedReplacement(replacementRange) else { return }
            let target = mapped.location == NSNotFound ? self.selectedRange() : mapped
            if !hasMarkedText() { (delegate as? Coordinator)?.beginComposition(in: self, target: target) }
            nativeInputDepth += 1
            defer {
                nativeInputDepth -= 1
                // An empty marked replacement can cancel input. Never publish
                // its old native document over the other surface's newer edit.
                completeDetachedComposition(synchronize: true)
            }
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: mapped)
        }

        override func unmarkText() {
            nativeInputDepth += 1
            defer {
                nativeInputDepth -= 1
                completeDetachedComposition(synchronize: true)
            }
            super.unmarkText()
        }

        override func doCommand(by selector: Selector) {
            if !synchronizePendingEdit(), NSStringFromSelector(selector).hasPrefix("delete") { return }
            let deletion = selector == #selector(deleteBackward(_:)) || selector == #selector(deleteForward(_:))
            if !deletion { documentHistory?.endTyping() }
            nativeInputDepth += 1
            defer { nativeInputDepth -= 1 }
            super.doCommand(by: selector)
        }
        static let dateMarkerHeight: CGFloat = 27
        private var layoutDateMarkers: [DateMarker] = []
        var dateMarkers: [DateMarker] = [] {
            didSet { applyDocumentBreaks() }
        }

        // Prospective writing days are display-only. A Return on a new day
        // also has no following glyph yet, so it uses the same heading.
        var writingMarker: DateMarker? {
            didSet {
                guard oldValue != writingMarker else { return }
                applyDocumentBreaks()
                needsDisplay = true
            }
        }

        var trailingMarker: DateMarker? {
            guard let last = dateMarkers.last, let length = textStorage?.length,
                  last.layoutOffset(in: string as NSString) == length else { return nil }
            return .init(offset: length, title: last.title)
        }

        private func applyDocumentBreaks() {
            let text = string as NSString
            var resolved = dateMarkers.map { DateMarker(offset: $0.layoutOffset(in: text), title: $0.title) }
            // Reserve the same line before, during and after the first IME
            // composition. A provisional syllable must not cover the heading.
            if let writingMarker, writingMarker.offset == text.length,
               (resolved.last?.offset ?? -1) < writingMarker.offset {
                resolved.append(writingMarker)
            }
            guard resolved != layoutDateMarkers else { return }
            layoutDateMarkers = resolved
            applyLineBreaks(resolved.map(\.offset))
            needsDisplay = true
        }

        // Reuse the repository's native typesetter for line starts only. The
        // sidebar never receives marker titles, header space or divider rules.
        func applyLineBreaks(_ offsets: [Int]) {
            guard let layoutManager else { return }
            let typesetter: NotebookDateTypesetter
            if let existing = layoutManager.typesetter as? NotebookDateTypesetter {
                guard existing.offsets != offsets else { return }
                typesetter = existing
            } else {
                guard !offsets.isEmpty else { return }
                typesetter = NotebookDateTypesetter()
                layoutManager.typesetter = typesetter
            }
            typesetter.offsets = offsets
            // Moving a boundary can join or split a native ligature.
            let range = NSRange(location: 0, length: textStorage?.length ?? 0)
            layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            needsDisplay = true
        }

        private var writingPage: NotebookDayViewport? { (enclosingScrollView as? PaperScrollView)?.writingPage }
        var blankInsertion: (offset: Int, top: CGFloat)? {
            didSet {
                if blankInsertion?.offset != oldValue?.offset || blankInsertion?.top != oldValue?.top {
                    updateBlankCursor()
                }
            }
        }
        private var blankCursor: NSTextInsertionIndicator?
        private var blankRect: NSRect? {
            guard let blankInsertion, blankInsertion.offset == textStorage?.length, !hasMarkedText() else { return nil }
            return NSRect(x: textContainerOrigin.x, y: blankInsertion.top, width: 2,
                          height: ceil(layoutManager?.defaultLineHeight(for: font ?? .systemFont(ofSize: 15)) ?? 18))
        }

        // An unterminated paragraph has no native extra-line fragment. Give
        // its end position a cursor on the new paper without inserting a
        // newline into the user's selection, undo stack or input method.
        override var shouldDrawInsertionPoint: Bool { blankCaret == nil && super.shouldDrawInsertionPoint }
        private var blankCaret: NSRect? {
            guard let blankInsertion, selectedRange() == NSRange(location: blankInsertion.offset, length: 0) else { return nil }
            return blankRect
        }
        fileprivate func updateBlankCursor() {
            guard let rect = blankCaret, window?.firstResponder === self else {
                blankCursor?.displayMode = .hidden
                return
            }
            let cursor = blankCursor ?? NSTextInsertionIndicator(frame: rect)
            if blankCursor == nil {
                blankCursor = cursor
                addSubview(cursor)
            }
            cursor.frame = rect
            cursor.color = insertionPointColor
            cursor.displayMode = .automatic
        }

        override func characterIndexForInsertion(at point: NSPoint) -> Int {
            // TextKit only knows the previous day's final glyph here. Clicking
            // the new line must not land before a trailing historical Return.
            if let blankInsertion, blankRect != nil,
               point.y >= blankInsertion.top - (writingMarker == nil ? 0 : Self.dateMarkerHeight) {
                return blankInsertion.offset
            }
            return super.characterIndexForInsertion(at: point)
        }

        override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
            if let blankInsertion, range == NSRange(location: blankInsertion.offset, length: 0),
               let rect = blankRect, let window {
                actualRange?.pointee = range
                return window.convertToScreen(convert(rect, to: nil))
            }
            return super.firstRect(forCharacterRange: range, actualRange: actualRange)
        }

        override func scrollRangeToVisible(_ range: NSRange) {
            if let blankInsertion, range == NSRange(location: blankInsertion.offset, length: 0),
               let rect = blankRect {
                scrollToVisible(rect)
                return
            }
            super.scrollRangeToVisible(range)
        }

        private var repeatingKey = false
        override func keyDown(with event: NSEvent) {
            repeatingKey = event.isARepeat
            defer { repeatingKey = false }
            super.keyDown(with: event)
        }

        // AppKit's word/line/paragraph commands can delete directly,
        // without ever going through deleteBackward(_:).
        private var protectsHiddenHistory: Bool {
            !synchronizePendingEdit() ||
                writingPage?.revealPreviousLineIfNeeded(in: self, repeating: repeatingKey) == true
        }

        fileprivate func shouldRevealBeforeDeleting(_ range: NSRange) -> Bool {
            guard commandUndoManager?.isUndoing != true, commandUndoManager?.isRedoing != true else { return false }
            return writingPage?.revealPreviousLineIfNeeded(in: self, repeating: repeatingKey,
                                                           proposedDeletion: range) == true
        }

        override func deleteBackward(_ sender: Any?) {
            if !protectsHiddenHistory { super.deleteBackward(sender) }
        }

        override func deleteBackwardByDecomposingPreviousCharacter(_ sender: Any?) {
            if !protectsHiddenHistory { super.deleteBackwardByDecomposingPreviousCharacter(sender) }
        }

        override func deleteWordBackward(_ sender: Any?) {
            if !protectsHiddenHistory { super.deleteWordBackward(sender) }
        }

        override func deleteToBeginningOfLine(_ sender: Any?) {
            if !protectsHiddenHistory { super.deleteToBeginningOfLine(sender) }
        }

        override func deleteToBeginningOfParagraph(_ sender: Any?) {
            if !protectsHiddenHistory { super.deleteToBeginningOfParagraph(sender) }
        }

        /// Reserve only display space. The headers never enter text storage,
        /// copy/paste, IME, the undo stack or the persisted user text. Native
        /// paragraph layout puts each date at the start of its own visual line.
        func layoutManager(_ layoutManager: NSLayoutManager,
            shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
            lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
            in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
            guard !dateMarkers.isEmpty else { return false }
            let characters = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let count = markers(in: characters).count
            guard count > 0 else { return false }
            let extra = Self.dateMarkerHeight * CGFloat(count)
            lineFragmentRect.pointee.size.height += extra
            lineFragmentUsedRect.pointee.origin.y += extra
            baselineOffset.pointee += extra
            return true
        }

        private func markers(in range: NSRange) -> ArraySlice<DateMarker> {
            func lowerBound(_ offset: Int) -> Int {
                var low = 0, high = layoutDateMarkers.count
                while low < high {
                    let middle = low + (high - low) / 2
                    if layoutDateMarkers[middle].offset < offset { low = middle + 1 }
                    else { high = middle }
                }
                return low
            }
            return layoutDateMarkers[lowerBound(range.location)..<lowerBound(NSMaxRange(range))]
        }

        // A document can be reconciled by the undo manager or at the input
        // boundary before SwiftUI sees the new revision. Invalidate on that
        // common path. Prepare the visible glyphs *before* painting text and
        // date headings, without making a dormant editor scroll to its caret.
        private var pendingDocumentDisplay = false
        fileprivate func invalidateDocumentDisplay() {
            pendingDocumentDisplay = true
            if !visibleRect.isEmpty { setNeedsDisplay(visibleRect) }
        }

        override func draw(_ dirtyRect: NSRect) {
            if pendingDocumentDisplay, let layoutManager, let textContainer, !visibleRect.isEmpty {
                pendingDocumentDisplay = false
                let origin = textContainerOrigin
                let region = visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
                layoutManager.ensureLayout(forBoundingRect: region, in: textContainer)
            }
            super.draw(dirtyRect)
            guard !dateMarkers.isEmpty, let layoutManager, let textContainer, let storage = textStorage,
                  storage.length > 0 else { return }
            let origin = textContainerOrigin
            let visible = NSRect(x: dirtyRect.minX - origin.x, y: dirtyRect.minY - origin.y,
                                 width: dirtyRect.width, height: dirtyRect.height)
            let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: textContainer)
            let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var lineCounts: [Int: Int] = [:]
            let year = Calendar(identifier: .gregorian).component(.year, from: Date())
            if let writingMarker, let blankInsertion, writingMarker.offset == storage.length,
               !hasMarkedText(), blankInsertion.offset == storage.length {
                drawHeading(writingMarker, year: year, x: origin.x, top: blankInsertion.top - Self.dateMarkerHeight)
            }
            for marker in markers(in: characters) where marker.offset < storage.length {
                let glyph = layoutManager.glyphIndexForCharacter(at: marker.offset)
                var range = NSRange()
                let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
                let index = lineCounts[range.location, default: 0]
                lineCounts[range.location] = index + 1
                let point = layoutManager.location(forGlyphAt: glyph)
                drawHeading(marker, year: year, x: origin.x + line.minX + point.x,
                            top: origin.y + line.minY + CGFloat(index) * Self.dateMarkerHeight)
            }
        }

        private func drawHeading(_ marker: DateMarker, year: Int, x: CGFloat, top: CGFloat) {
            let title = marker.displayTitle(year: year) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor]
            let labelWidth = title.size(withAttributes: attributes).width
            let start = min(x, max(textContainerOrigin.x, bounds.width - labelWidth - 8))
            let y = top + 5
            title.draw(at: NSPoint(x: start, y: y), withAttributes: attributes)
            NSColor.separatorColor.setStroke()
            let rule = NSBezierPath()
            rule.lineWidth = 1 / (window?.backingScaleFactor ?? 2)
            rule.move(to: NSPoint(x: start + labelWidth + 10, y: y + 8))
            rule.line(to: NSPoint(x: max(start + labelWidth + 10, bounds.width - 4), y: y + 8))
            rule.stroke()
        }
        weak var contextMenuOwner: Coordinator?
        private weak var observedUndoManager: UndoManager?
        private weak var observedUndoStorage: NSTextStorage?
        private weak var observedKeyWindow: NSWindow?
        private var undoChangedCharacters = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { schedulePendingFocus() }
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: observedKeyWindow)
            observedKeyWindow = window
            if let window {
                center.addObserver(self, selector: #selector(windowBecameKey(_:)),
                    name: NSWindow.didBecomeKeyNotification, object: window)
            }
            observeUndoManager()
        }

        // A click on the other visible copy of the notebook is already an
        // editing gesture. Let AppKit place the caret and arbitrate composition
        // on that same click. Leave independent rows and other mouse buttons
        // to NSTextView, and never take focus from an attached sheet.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            guard documentHistory != nil, isEditable, event?.type == .leftMouseDown,
                  let window, event?.window === window, window.attachedSheet == nil else {
                return super.acceptsFirstMouse(for: event)
            }
            return true
        }

        override func becomeFirstResponder() -> Bool {
            guard allowsEditingFocus else { return false }
            let accepted = super.becomeFirstResponder()
            if accepted {
                ownsTaskFocus = (delegate as? Coordinator)?.parent.onEndTaskEditing != nil
                if ownsTaskFocus { editingSession?.onTaskFocus?() }
                else { editingSession?.documentFocusRevision &+= 1 }
                if window?.isKeyWindow == true { documentHistory?.endTyping() }
                synchronizeBeforeInput()
                taskBeforeEditing = ownsTaskFocus && !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? string : nil
                if blankInsertion != nil {
                    DispatchQueue.main.async { [weak self] in self?.updateBlankCursor() }
                }
                observeUndoManager()
            }
            return accepted
        }

        override func cancelOperation(_ sender: Any?) {
            guard !hasMarkedText(), let owner = delegate as? Coordinator, owner.parent.onEndTaskEditing != nil,
                  let window, window.firstResponder === self else { super.cancelOperation(sender); return }
            // Escape is explicit cancellation. Switching boards simply keeps
            // the latest accepted text. Never undo a peer editor's newer work.
            if let original = taskBeforeEditing, owner.parent.text.utf16.elementsEqual(string.utf16),
               !original.utf16.elementsEqual(string.utf16) {
                insertText(original, replacementRange: NSRange(location: 0, length: string.utf16.count))
            }
            window.makeFirstResponder(nil)
        }

        override func resignFirstResponder() -> Bool {
            // AppKit may move focus before a SwiftUI domain/navigation button's
            // action runs. Observe the actual native transition, not the marked
            // display snapshot or a later dormant editor.
            let wasComposing = hasMarkedText()
            let owner = delegate as? Coordinator
            let accepted = super.resignFirstResponder()
            if accepted, wasComposing, !hasMarkedText(), let owner, delegate === owner {
                owner.synchronizeCommittedText(in: self)
            }
            if accepted {
                blankCursor?.displayMode = .hidden
                taskBeforeEditing = nil
                documentHistory?.endTyping(in: undoSource)
                if !hasMarkedText(), ownsTaskFocus, let owner {
                    ownsTaskFocus = false
                    endTaskEditing(owner)
                }
            }
            return accepted
        }

        @objc private func windowBecameKey(_ notification: Notification) {
            guard window?.firstResponder === self else { return }
            synchronizeBeforeInput()
        }

        fileprivate func synchronizeBeforeInput() {
            // Focus can move before SwiftUI renders the other surface's edit.
            // Refresh at the native boundary, before the next input uses an old
            // range. Synchronization preserves the document's shared history.
            guard let owner = delegate as? Coordinator else { return }
            if owner.synchronizeModelText(in: self) { owner.applyTypographyIfNeeded(to: self, force: true) }
        }

        private func observeUndoManager() {
            // Native completion notifications belong to independent editors.
            // Document undo publishes through NotebookDocumentHistory; treating
            // an IME's private rollback as document undo could publish marked text.
            let manager = window == nil || documentHistory != nil ? nil : undoManager
            guard manager !== observedUndoManager else { return }
            let center = NotificationCenter.default
            let beginning: [Notification.Name] = [.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange]
            let completed: [Notification.Name] = [.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
            for name in beginning + completed {
                center.removeObserver(self, name: name, object: observedUndoManager)
            }
            center.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: observedUndoStorage)
            observedUndoStorage = nil
            undoChangedCharacters = false
            observedUndoManager = manager
            guard let manager else { return }
            for name in beginning {
                center.addObserver(self, selector: #selector(undoWillChange(_:)), name: name, object: manager)
            }
            for name in completed {
                center.addObserver(self, selector: #selector(undoDidChange(_:)), name: name, object: manager)
            }
        }

        @objc private func undoWillChange(_ notification: Notification) {
            // Several editors can share a window's undo manager. Observe only
            // this editor's character mutations during the undo/redo operation;
            // ordinary typing does not need another storage observer.
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: observedUndoStorage)
            observedUndoStorage = textStorage
            guard let storage = observedUndoStorage else { return }
            center.addObserver(self, selector: #selector(undoStorageDidChange(_:)),
                               name: NSTextStorage.didProcessEditingNotification, object: storage)
        }

        @objc private func undoStorageDidChange(_ notification: Notification) {
            guard let storage = notification.object as? NSTextStorage,
                  storage.editedMask.contains(.editedCharacters) else { return }
            undoChangedCharacters = true
        }

        @objc private func undoDidChange(_ notification: Notification) {
            NotificationCenter.default.removeObserver(self, name: NSTextStorage.didProcessEditingNotification,
                                                       object: observedUndoStorage)
            observedUndoStorage = nil
            guard undoChangedCharacters || (delegate as? Coordinator)?.pendingUndoRestore != nil else { return }
            undoChangedCharacters = false
            // AppKit can restore its storage without sending a final text-view
            // delegate callback. Publish synchronously at the completed undo
            // boundary so the next command or immediate quit sees the new text.
            (delegate as? Coordinator)?.synchronizeCompletedUndo(in: self)
        }

        #if DEBUG
        private(set) var notebookMouseDownCount = 0
        #endif

        override func mouseDown(with event: NSEvent) {
            #if DEBUG
            if NativeVerificationAccessibility.isEnabled, event.window === window {
                notebookMouseDownCount += 1
            }
            #endif
            // A nonactivating sidebar can still own the keyboard even though
            // AppKit retained this document as its window's first responder.
            // A direct click transfers ownership before native caret placement.
            if documentHistory != nil, allowsEditingFocus, isEditable, event.type == .leftMouseDown,
               let window, event.window === window, !(window is NSPanel), !window.isKeyWindow,
               window.canBecomeKey, window.attachedSheet == nil, window.isVisible, window.isOnActiveSpace {
                window.focusForEditing(self)
            }
            synchronizePendingEdit()
            super.mouseDown(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            synchronizePendingEdit()
            let standard = super.menu(for: event)
            guard let owner = contextMenuOwner, !owner.parent.contextMenuActions.isEmpty else { return standard }
            let menu = (standard?.copy() as? NSMenu) ?? NSMenu()
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for action in owner.parent.contextMenuActions {
                let item = NSMenuItem(title: action.title, action: #selector(Coordinator.performContextMenuAction(_:)), keyEquivalent: "")
                item.identifier = NSUserInterfaceItemIdentifier(action.id)
                item.isEnabled = action.enabled
                item.target = owner
                menu.addItem(item)
            }
            return menu
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate, NSMenuItemValidation {
        var parent: NotebookTextEditor
        var lastFocusRequest = 0
        var lastScrollRequest: UInt64 = 0
        // Only the native selection installed by a successful find belongs
        // to search. A retained paper can outlive its library page.
        fileprivate var searchSelection: NSRange?
        // A find may visit several results before it closes. Only undo a
        // scroll that still belongs to Find. A manual scroll, reflow, edit
        // on either surface, or return to the paper supersedes it.
        fileprivate struct SearchViewport {
            let origin: CGPoint
            let result: CGRect
            let revision: UInt64
            let focus: UInt64
        }
        fileprivate var searchViewport: SearchViewport?

        fileprivate func unmovedSearchOrigin(in editor: NSTextView) -> CGPoint? {
            guard let saved = searchViewport, let session = (editor as? TextView)?.editingSession,
                  !session.editingDocument, saved.focus == session.documentFocusRevision,
                  saved.revision == displayedRevision, saved.revision == parent.liveRevision,
                  saved.result == editor.enclosingScrollView?.contentView.bounds else { return nil }
            return saved.origin
        }

        var recordIdentifier = ""
        var displayedRevision: UInt64?
        var pendingUndoRestore: (@MainActor @Sendable (String) -> Void)?
        fileprivate var compositionBase: String? {
            didSet { if compositionBase == nil { compositionAnchor = nil } }
        }
        private var compositionAnchor: (original: NSRange, mapped: NSRange, revision: UInt64)?

        fileprivate func beginComposition(in editor: NSTextView, target: NSRange) {
            compositionBase = editor.string
            compositionAnchor = nil
            guard let revision = parent.documentHistory?.notebook?.textRevision,
                  target.location != NSNotFound, target.location >= 0, target.length >= 0,
                  target.location <= (editor.string as NSString).length,
                  target.length <= (editor.string as NSString).length - target.location else { return }
            compositionAnchor = (target, target, revision)
        }
        fileprivate var compositionNeedsDisplaySync = false
        private var pendingNativeRange: NSRange?
        private var pendingOriginalLength = 0
        private var ambiguousNativeEdit = false
        private var reconcilingStorage = false
        private var appliedFontSize: CGFloat?
        private var appliedLineSpacing: CGFloat?
        private var appliedForeground: NSColor?
        init(_ parent: NotebookTextEditor) { self.parent = parent }

        private var highlightedRanges: [NSRange] = []
        private var highlightedMatch: NSRange?

        // A top-of-list reset can unmount the old row before it receives
        // the empty query. Its retained layout must not keep the old marks.
        func clearTaskHighlights(in editor: NSTextView) {
            guard !highlightedRanges.isEmpty else { return }
            editor.layoutManager?.removeTemporaryAttribute(.backgroundColor,
                forCharacterRange: NSRange(location: 0, length: editor.string.utf16.count))
            highlightedRanges = []
            highlightedMatch = nil
        }

        func updateTaskHighlights(in editor: NSTextView, force: Bool) {
            guard !editor.hasMarkedText(), !parent.taskHighlights.isEmpty || !highlightedRanges.isEmpty,
                  let layout = editor.layoutManager else { return }
            if force || highlightedRanges != parent.taskHighlights || highlightedMatch != parent.activeTaskHighlight {
                let length = editor.string.utf16.count
                clearTaskHighlights(in: editor)
                highlightedRanges = parent.taskHighlights
                highlightedMatch = parent.activeTaskHighlight
                for range in highlightedRanges where NSMaxRange(range) <= length {
                    let color = NSColor.findHighlightColor.withAlphaComponent(range == highlightedMatch ? 0.75 : 0.28)
                    layout.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
                }
            }

            guard let request = parent.taskFindRequest, !request.consumed else { return }
            DispatchQueue.main.async { [weak self, weak editor] in
                guard let self, let editor, editor.delegate === self, editor.window != nil,
                      self.parent.taskFindRequest === request, !request.consumed,
                      !editor.hasMarkedText(), let container = editor.textContainer,
                      let manager = editor.layoutManager else { return }
                request.consumed = true
                guard request.range == self.parent.activeTaskHighlight,
                      self.parent.revision == self.parent.liveTaskRevision?(),
                      NSMaxRange(request.range) <= editor.string.utf16.count else { return }
                // Search never changes the caret, undo grouping or the first responder.
                editor.scrollRangeToVisible(request.range)
                guard let outer = editor.enclosingScrollView?.enclosingScrollView,
                      let document = outer.documentView else { return }
                let glyphs = manager.glyphRange(forCharacterRange: request.range, actualCharacterRange: nil)
                let origin = editor.textContainerOrigin
                let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
                    .offsetBy(dx: origin.x, dy: origin.y)
                document.scrollToVisible(editor.convert(rect, to: document).insetBy(dx: 0, dy: -12))
            }
        }

        func scheduleDocumentNavigation(in editor: NSTextView) {
            let request = parent.scrollRequest
            guard request > 0, request != lastScrollRequest else { return }
            // A date without a record is a completed lookup. It must not
            // become a new jump when the first keystroke creates that day.
            guard parent.scrollRange != nil else {
                lastScrollRequest = request
                return
            }
            guard !editor.hasMarkedText() else { return }
            DispatchQueue.main.async { [weak self, weak editor] in
                guard let self, let editor, editor.delegate === self, !editor.hasMarkedText(),
                      request == self.parent.scrollRequest, request != self.lastScrollRequest,
                      let target = self.parent.scrollRange else { return }
                if let notebook = self.parent.documentHistory?.notebook,
                   self.parent.revision != notebook.textRevision {
                    // A commit can shift a later date/search target before
                    // SwiftUI supplies its new projection. Keep the request
                    // outstanding; updateNSView retries with that exact range.
                    return
                }
                // Search/date navigation must not change an IME's live marked
                // selection. Consume only the latest request when it actually
                // runs, including after a normal commit or cancellation that
                // did not otherwise publish a new model revision.
                self.lastScrollRequest = request
                // Editing can resume between publishing the match count,
                // updating SwiftUI and this native selection. Retire the
                // automatic jump, but honor explicit next/previous and dates.
                if self.parent.isAutomaticSearch {
                    guard editor.window?.firstResponder !== editor,
                          self.parent.searchFocusRevision == (editor as? TextView)?.editingSession?.documentFocusRevision
                    else { return }
                }
                let count = (editor.string as NSString).length
                let start = min(max(0, target.location), count)
                let range = NSRange(location: start, length: min(max(0, target.length), count - start))
                let clip = editor.enclosingScrollView?.contentView
                let origin = self.unmovedSearchOrigin(in: editor) ?? clip?.bounds.origin
                editor.setSelectedRange(range)
                self.searchSelection = range.length > 0 ? range : nil
                editor.scrollRangeToVisible(range)
                self.searchViewport = nil
                if range.length > 0, self.parent.documentHistory != nil,
                   let session = (editor as? TextView)?.editingSession, !session.editingDocument,
                   let revision = self.displayedRevision, let origin, let clip {
                    self.searchViewport = .init(origin: origin, result: clip.bounds,
                                                revision: revision, focus: session.documentFocusRevision)
                }
            }
        }

        private var pendingSelection: (original: NSRange, mapped: NSRange, revision: UInt64)?
        // AppKit can supply a replacement target after one or more peer edits.
        // Diffing "base" against "basebase" cannot identify which copy was inserted.
        private var peerMoves: [NotebookTextChange.Displacement] = []
        private var peerRevision: UInt64?
        private var discontinuous = false

        func explicitTarget(_ range: NSRange, in old: String) -> NSRange? {
            guard NotebookTextChange(range: range, replacement: "").isValid(in: old) else {
                return NSRange(location: NSNotFound, length: 0)
            }
            guard !peerMoves.isEmpty else { return nil }
            guard !discontinuous, peerRevision == parent.liveRevision else {
                return NSRange(location: NSNotFound, length: 0)
            }
            return peerMoves.reduce(range) { $1.relocating($0) }
        }

        func trackPeerEdit(_ change: NotebookTextChange, selection: NSRange, from: UInt64, to: UInt64) {
            if compositionBase != nil {
                // Keep marked text native. Only move its document anchor.
                // A conflicting edit still uses the existing scalar merge.
                guard let anchor = compositionAnchor, anchor.revision == from,
                      NSMaxRange(change.range) <= anchor.mapped.location ||
                        NSMaxRange(anchor.mapped) <= change.range.location else {
                    compositionAnchor = nil
                    return
                }
                compositionAnchor = (anchor.original, change.relocating(anchor.mapped), to)
                return
            }
            // A hidden editor can lag for a long time. Bound tracking and
            // decline a stale explicit replacement if the chain is incomplete.
            if displayedRevision == from {
                peerMoves.removeAll(keepingCapacity: true)
                peerRevision = from
                discontinuous = false
            }
            if peerRevision != from || peerMoves.count >= 64 { discontinuous = true }
            if peerMoves.count < 64 { peerMoves.append(change.displacement) }
            peerRevision = to
            guard selection.location != NSNotFound else { return }
            if let pending = pendingSelection, pending.original == selection, pending.revision == from {
                pendingSelection = (selection, change.relocating(pending.mapped), to)
            } else if displayedRevision == from {
                pendingSelection = (selection, change.relocating(selection), to)
            } else {
                pendingSelection = nil
            }
        }

        @discardableResult func synchronizeModelText(in editor: NSTextView) -> Bool {
            guard !editor.hasMarkedText() else { return false }
            let value = parent.text
            let revision = parent.liveRevision ?? parent.revision
            let pending = pendingSelection
            pendingSelection = nil
            peerMoves.removeAll(keepingCapacity: true)
            peerRevision = nil
            discontinuous = false
            let old = editor.string
            let changed = !old.utf16.elementsEqual(value.utf16)
            let original = editor.selectedRange()
            let movingSearchMatch = searchSelection == original
            let selection: NSRange
            if let pending, pending.original == original, pending.revision == revision {
                selection = NotebookTextProjection.selection(original, from: old, to: value, tracked: pending.mapped)
            } else if changed {
                // Covers detached editors, untracked replacements, native
                // composition reconciliation and independent task rows.
                selection = NotebookTextProjection.selection(original, from: old, to: value)
            } else {
                // Another task changed. Leave this row's selection and undo intact.
                displayedRevision = revision
                return false
            }
            reconcilingStorage = true
            defer { reconcilingStorage = false }
            if changed {
                editor.string = value
                // A newer edit from another surface supersedes the old
                // cancellation baseline without disturbing ordinary typing.
                if let native = editor as? TextView, native.taskBeforeEditing != nil {
                    native.taskBeforeEditing = value
                }
            }
            let count = (value as NSString).length
            let start = min(selection.location, count)
            editor.setSelectedRange(NSRange(location: start, length: min(selection.length, count - start)))
            searchSelection = movingSearchMatch && editor.selectedRange().length > 0 ? editor.selectedRange() : nil
            displayedRevision = revision
            guard changed else { return false }
            // These are native view-local ranges, including provisional input.
            // The document's separate committed history is never cleared here.
            editor.undoManager?.removeAllActions()
            (editor as? TextView)?.invalidateDocumentDisplay()
            return true
        }

        /// Display attributes are uniform and never enter the String binding or
        /// the notebook document. Avoid reformatting live IME text and avoid
        /// rebuilding attributes on each ordinary model/hover update.
        func applyTypographyIfNeeded(to editor: NSTextView, force: Bool = false) {
            guard !editor.hasMarkedText() else { return }
            let size = max(1, parent.fontSize), spacing = max(0, parent.lineSpacing)
            let color = parent.foreground ?? .labelColor
            guard force || appliedFontSize != size || appliedLineSpacing != spacing ||
                    appliedForeground?.isEqual(color) != true else { return }

            let selection = editor.selectedRanges
            let undo = editor.undoManager
            let wasRegisteringUndo = undo?.isUndoRegistrationEnabled == true
            if wasRegisteringUndo { undo?.disableUndoRegistration() }
            defer { if wasRegisteringUndo { undo?.enableUndoRegistration() } }

            let font = NSFont.systemFont(ofSize: size)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = spacing
            // Keep native dynamic colors intact; resolving them to RGB here
            // would prevent the same editor following the window appearance.
            editor.font = font
            editor.textColor = color
            editor.insertionPointColor = color
            editor.defaultParagraphStyle = paragraph
            var typing = editor.typingAttributes
            typing[.font] = font
            typing[.foregroundColor] = color
            typing[.paragraphStyle] = paragraph
            editor.typingAttributes = typing
            if let storage = editor.textStorage, storage.length > 0 {
                storage.beginEditing()
                storage.addAttributes([.font: font, .foregroundColor: color, .paragraphStyle: paragraph],
                                      range: NSRange(location: 0, length: storage.length))
                storage.endEditing()
            }
            if editor.selectedRanges != selection { editor.selectedRanges = selection }
            appliedFontSize = size
            appliedLineSpacing = spacing
            appliedForeground = color
        }

        @objc func performContextMenuAction(_ sender: NSMenuItem) {
            guard let id = sender.identifier?.rawValue,
                  let action = parent.contextMenuActions.first(where: { $0.id == id }), action.enabled else { return }
            action.perform()
        }

        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            guard let id = menuItem.identifier?.rawValue else { return false }
            return parent.contextMenuActions.first(where: { $0.id == id })?.enabled == true
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                      replacementString: String?) -> Bool {
            if replacementString == "", let native = textView as? TextView,
               native.shouldRevealBeforeDeleting(affectedCharRange) { return false }
            if replacementString != nil {
                if pendingNativeRange != nil { ambiguousNativeEdit = true }
                else {
                    pendingNativeRange = affectedCharRange
                    pendingOriginalLength = textView.textStorage?.length ?? (textView.string as NSString).length
                }
            }
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            guard !editor.hasMarkedText() else {
                pendingNativeRange = nil
                ambiguousNativeEdit = false
                return
            }
            defer { (editor as? TextView)?.completeDetachedComposition() }
            let value = editor.string
            let native: NSString = editor.textStorage?.mutableString ?? (value as NSString)
            let commandHistory = (editor as? TextView)?.commandUndoManager ?? editor.undoManager
            let undoing = commandHistory?.isUndoing == true || commandHistory?.isRedoing == true
            let base = compositionBase
            let anchor = compositionAnchor
            compositionBase = nil
            if base != nil { compositionNeedsDisplaySync = true }
            var accepted = false
            if base == nil, !ambiguousNativeEdit, let range = pendingNativeRange, let accept = parent.onTextEdit {
                let insertedLength = native.length - pendingOriginalLength + range.length
                if insertedLength >= 0, range.location <= native.length,
                   insertedLength <= native.length - range.location {
                    let replacement = native.substring(with: NSRange(location: range.location, length: insertedLength))
                    let source = parent.documentHistory == nil ? nil : (editor as? TextView)?.undoSource
                    if let acceptance = accept(NotebookTextChange(range: range, replacement: replacement,
                        isUndoRedo: undoing, undoSource: source), value) {
                        displayedRevision = acceptance.revision
                        if parent.documentHistory == nil, let undo = acceptance.undo, let manager = editor.undoManager {
                            registerStructureUndo(undo, manager: manager)
                        }
                        accepted = true
                    }
                }
            }
            pendingNativeRange = nil
            ambiguousNativeEdit = false
            if !accepted {
                // Programmatic replacements and compound native edits retain the
                // complete-text fallback; ordinary typing uses the exact range.
                var change = NotebookTextProjection.difference(from: base ?? parent.text, to: value,
                    replacing: anchor?.original)
                change.baseText = base
                // A repeated prefix can hide the location of an external
                // insertion from a text diff. Prefer the actual native edit
                // sequence if it still describes this exact composition.
                var mappedCaret: NSRange?
                if let anchor, let notebook = parent.documentHistory?.notebook,
                   anchor.revision == notebook.textRevision, change.range == anchor.original {
                    change.range = anchor.mapped
                    change.baseText = notebook.continuousText
                    let length = (change.replacement as NSString).length
                    if editor.selectedRange() == NSRange(location: anchor.original.location + length, length: 0) {
                        mappedCaret = NSRange(location: anchor.mapped.location + length, length: 0)
                    }
                }
                change.isUndoRedo = undoing
                change.undoSource = parent.documentHistory == nil ? nil : (editor as? TextView)?.undoSource
                if let accept = parent.onTextEdit, let acceptance = accept(change, value) {
                    displayedRevision = acceptance.revision
                    if let mappedCaret, let revision = parent.documentHistory?.notebook?.textRevision {
                        pendingSelection = (editor.selectedRange(), mappedCaret, revision)
                    }
                    if parent.documentHistory == nil, let undo = acceptance.undo, let manager = editor.undoManager {
                        registerStructureUndo(undo, manager: manager)
                    }
                } else if base == nil || parent.onTextEdit == nil {
                    // A rejected composition must not fall back to replacing
                    // the whole model with its obsolete native snapshot.
                    parent.text = value
                    displayedRevision = nil
                }
            }
            applyTypographyIfNeeded(to: editor)
        }

        func synchronizeCommittedText(in editor: NSTextView) {
            guard !editor.hasMarkedText(), compositionBase != nil || parent.text != editor.string else { return }
            // Native focus finalization need not produce a delegate notification.
            // Reconcile its final accepted value through the same range/undo path.
            pendingNativeRange = nil
            ambiguousNativeEdit = false
            textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        }

        private func registerStructureUndo(_ action: NotebookTextUndo, manager: UndoManager) {
            manager.registerUndo(withTarget: self) { [weak manager] coordinator in
                MainActor.assumeIsolated {
                    coordinator.pendingUndoRestore = action.undo
                    if let manager {
                        coordinator.registerStructureUndo(.init(undo: action.redo, redo: action.undo), manager: manager)
                    }
                }
            }
        }

        func synchronizeCompletedUndo(in editor: NSTextView) {
            pendingNativeRange = nil
            pendingOriginalLength = 0
            ambiguousNativeEdit = false
            let value = editor.string
            if let restore = pendingUndoRestore {
                pendingUndoRestore = nil
                restore(value)
                displayedRevision = nil
            } else if parent.text != value {
                var change = NotebookTextProjection.difference(from: parent.text, to: value)
                change.isUndoRedo = true
                if let accept = parent.onTextEdit, let acceptance = accept(change, value) {
                    displayedRevision = acceptance.revision
                } else { parent.text = value; displayedRevision = nil }
            }
            applyTypographyIfNeeded(to: editor)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !reconcilingStorage, let editor = notification.object as? NSTextView else { return }
            (editor as? TextView)?.updateBlankCursor()
            if editor.selectedRange() != searchSelection || editor.selectedRanges.count != 1 {
                searchSelection = nil
            }
            guard editor.window?.firstResponder === editor,
                  editor.window?.isKeyWindow == true else { return }
            if let native = editor as? TextView, !native.isProcessingNativeInput {
                parent.documentHistory?.endTyping(in: native.undoSource)
            }
            parent.position?.selection = editor.selectedRange()
        }

        func textDidBeginEditing(_ notification: Notification) {
            if let editor = notification.object as? NSTextView { parent.position?.selection = editor.selectedRange() }
            parent.onFocusChanged(true)
        }
        func textDidEndEditing(_ notification: Notification) {
            if let editor = notification.object as? NSTextView { applyTypographyIfNeeded(to: editor) }
            // Task rows publish loss of focus once, after the native responder
            // and any live composition have actually finished.
            if parent.onEndTaskEditing == nil { parent.onFocusChanged(false) }
        }
    }
}

#if DEBUG
extension NotebookTextEditor.TextView: NotebookNativeMouseWitness {}
#endif
