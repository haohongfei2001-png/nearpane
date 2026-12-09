import AppKit
import SwiftUI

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
    }

    /// One notebook shares its insertion point across sidebar and main window.
    /// This is transient editor state, never date/session activity or disk data.
    @MainActor final class Position {
        var selection: NSRange?
    }

    /// Owned by one presentation surface, never shared by two mounted hosts.
    /// Keeping the native editor and its coordinator retains AppKit's actual
    /// undo targets, including the notebook's date-structure undo actions.
    @MainActor final class Session {
        fileprivate let history = UndoManager()
        fileprivate var scroll: PaperScrollView?
        fileprivate var editorCoordinator: Coordinator?
        fileprivate var scrollOrigin = CGPoint.zero

        fileprivate func coordinator(for parent: NotebookTextEditor) -> Coordinator {
            if let editorCoordinator {
                editorCoordinator.parent = parent.coordinatorParent
                // View-local command counters restart when a library page is
                // rebuilt. Zero means no new navigation, not a jump to the end.
                editorCoordinator.lastScrollRequest = 0
                return editorCoordinator
            }
            let value = Coordinator(parent.coordinatorParent)
            editorCoordinator = value
            return value
        }
    }
    struct ContextMenuAction {
        let id: String
        let title: String
        var enabled = true
        let perform: @MainActor () -> Void
    }

    @Binding var text: String
    let identifier: String
    var isSidebarEditor = false
    var fontSize: CGFloat = 14
    var lineSpacing: CGFloat = 0
    var foreground: NSColor? = nil
    var focusRequest: Int = 0
    var startsAtEnd = false
    var onFocusChanged: (Bool) -> Void = { _ in }
    var contextMenuActions: [ContextMenuAction] = []
    var revision: UInt64? = nil
    var dateMarkers: [DateMarker] = []
    var position: Position? = nil
    var session: Session? = nil
    var scrollRequest: UInt64 = 0
    var scrollRange: NSRange? = nil
    var onTextEdit: ((NotebookTextChange, String) -> NotebookTextAcceptance?)? = nil

    @MainActor static func finishMarkedText(matching acceptsIdentifier: (String) -> Bool = { _ in true }) {
        #if DEBUG
        InputTrace.record("finishMarkedText", editor: NSApp?.keyWindow?.firstResponder as? NSTextView)
        #endif
        guard let editor = NSApp?.keyWindow?.firstResponder as? NSTextView,
              let coordinator = editor.delegate as? Coordinator, editor.hasMarkedText(),
              acceptsIdentifier(editor.accessibilityIdentifier() ?? "") else { return }
        finishNativeEditing(editor, coordinator: coordinator)
    }

    /// Let AppKit deactivate the input context while the real client and its
    /// delegate are still attached. An IME's marked display can contain syllable
    /// separators which are absent from its eventual insertText callback.
    @MainActor private static func finishNativeEditing(_ editor: NSTextView, coordinator: Coordinator) {
        #if DEBUG
        InputTrace.record("finishNativeEditing.begin", editor: editor, coordinator: coordinator)
        defer { InputTrace.record("finishNativeEditing.end", editor: editor, coordinator: coordinator) }
        #endif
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
            editor.delegate = context.coordinator
            editor.contextMenuOwner = context.coordinator
            #if DEBUG
            InputTrace.record("makeNSView.reuse", editor: editor, coordinator: context.coordinator)
            #endif
            scroll.restoredOrigin = session.scrollOrigin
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
        editor.editingSession = session
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 0, height: 3)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = [.width]
        editor.setAccessibilityIdentifier(identifier)
        editor.setAccessibilityLabel(identifier.hasPrefix("task-board") ? "待办正文" : "记事本正文")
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
            DispatchQueue.main.async { [weak editor] in editor?.scrollRangeToVisible(selected) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = session == nil ? self : coordinatorParent
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.setAccessibilityIdentifier(identifier)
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
        if scrollRequest > 0, scrollRequest != context.coordinator.lastScrollRequest, let scrollRange {
            context.coordinator.lastScrollRequest = scrollRequest
            let count = (editor.string as NSString).length
            let start = min(max(0, scrollRange.location), count)
            let range = NSRange(location: start, length: min(max(0, scrollRange.length), count - start))
            DispatchQueue.main.async { [weak editor] in
                editor?.setSelectedRange(range)
                editor?.scrollRangeToVisible(range)
            }
        }
        if focusRequest != context.coordinator.lastFocusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            if focusRequest > 0 {
                DispatchQueue.main.async { [weak editor] in
                    guard let editor, let window = editor.window else { return }
                    window.makeFirstResponder(editor)
                    editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
                }
            }
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        #if DEBUG
        InputTrace.record("dismantle.begin", editor: editor, coordinator: coordinator)
        defer { InputTrace.record("dismantle.end", editor: editor, coordinator: coordinator) }
        #endif
        // Only the focused or composing editor may finish native input. A
        // dormant view must not overwrite a newer edit from another surface.
        if editor.hasMarkedText() || editor.window?.firstResponder === editor {
            finishNativeEditing(editor, coordinator: coordinator)
        }
        coordinator.parent.position?.selection = editor.selectedRange()
        if editor.window?.firstResponder === editor { editor.window?.makeFirstResponder(nil) }
        (editor as? TextView)?.editingSession?.scrollOrigin = scroll.contentView.bounds.origin
        editor.delegate = nil
        (editor as? TextView)?.contextMenuOwner = nil
    }

    #if DEBUG
    /// Bounded, opt-in native-input observations. No text content is written and
    /// no input, focus, synchronization or persistence behavior is changed.
    @MainActor private enum InputTrace {
        private static let enabled = ProcessInfo.processInfo.environment["NEARPANE_NOTEBOOK_INPUT_TRACE"] == "1"
        private static var sequence = 0

        static func record(_ phase: String, editor: NSTextView?, coordinator: Coordinator? = nil,
                           fields: [String: Any] = [:]) {
            guard enabled, sequence < 512 else { return }
            sequence += 1
            var event = fields
            event["event"] = "notebookNativeInput"
            event["phase"] = phase
            event["sequence"] = sequence
            event["uptime"] = ProcessInfo.processInfo.systemUptime
            event["pid"] = ProcessInfo.processInfo.processIdentifier
            event["keyWindow"] = NSApp?.keyWindow?.windowNumber
            if let editor {
                let session = (editor as? TextView)?.editingSession
                let owner = coordinator ?? (editor.delegate as? Coordinator) ?? session?.editorCoordinator
                event["editor"] = String(describing: ObjectIdentifier(editor))
                event["identifier"] = editor.accessibilityIdentifier()
                event["window"] = editor.window?.windowNumber
                event["firstResponder"] = editor.window?.firstResponder === editor
                event["delegateAttached"] = editor.delegate != nil
                event["marked"] = editor.hasMarkedText()
                event["markedRange"] = NSStringFromRange(editor.markedRange())
                event["selection"] = NSStringFromRange(editor.selectedRange())
                event["nativeLength"] = editor.textStorage?.length ?? (editor.string as NSString).length
                if let session { event["session"] = String(describing: ObjectIdentifier(session)) }
                if let owner {
                    event["coordinator"] = String(describing: ObjectIdentifier(owner))
                    event["delegateIsCoordinator"] = editor.delegate === owner
                    let model = owner.parent.text
                    event["modelLength"] = (model as NSString).length
                    event["matchesModel"] = editor.string == model
                    event["modelRevision"] = owner.parent.revision
                    event["displayedRevision"] = owner.displayedRevision
                }
            }
            guard var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) else { return }
            data.append(0x0a)
            try? FileHandle.standardError.write(contentsOf: data)
        }
    }
    #endif

    /// Empty paper is an editing target across the whole viewport. Updating only
    /// the native minimum size leaves text, marked text and selection untouched.
    @MainActor final class PaperScrollView: NSScrollView {
        var restoredOrigin: CGPoint?
        override func layout() {
            super.layout()
            guard let editor = documentView as? NSTextView, contentSize.height > 0 else { return }
            if editor.minSize.height != contentSize.height {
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
        override var undoManager: UndoManager? { editingSession?.history ?? super.undoManager }
        static let dateMarkerHeight: CGFloat = 27
        private var layoutDateMarkers: [DateMarker] = []
        var dateMarkers: [DateMarker] = [] {
            didSet {
                let text = string as NSString
                let resolved = dateMarkers.map { marker -> DateMarker in
                    var marker = marker
                    // If a resumed session starts by pressing Return, reuse
                    // that real newline and put the heading on its following
                    // line. No synthetic empty line is needed before Return.
                    if marker.offset > 0, marker.offset < text.length,
                       Self.isLineSeparator(text.character(at: marker.offset)) {
                        let isCR = text.character(at: marker.offset) == 0x000D
                        marker.offset += 1
                        if isCR, marker.offset < text.length, text.character(at: marker.offset) == 0x000A { marker.offset += 1 }
                    }
                    return marker
                }
                guard resolved != layoutDateMarkers else { return }
                layoutDateMarkers = resolved
                guard let layoutManager else { return }
                let typesetter: NotebookDateTypesetter
                if let existing = layoutManager.typesetter as? NotebookDateTypesetter { typesetter = existing }
                else {
                    typesetter = NotebookDateTypesetter()
                    layoutManager.typesetter = typesetter
                }
                typesetter.offsets = resolved.map(\.offset)
                // Moving a boundary can join or split a native ligature. Both
                // its glyphs and its line layout must be regenerated together.
                let range = NSRange(location: 0, length: text.length)
                layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
                layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
                needsDisplay = true
            }
        }

        private static func isLineSeparator(_ character: unichar) -> Bool {
            switch character {
            case 0x000A, 0x000D, 0x0085, 0x2028, 0x2029: true
            default: false
            }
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

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard !dateMarkers.isEmpty, let layoutManager, let textContainer, let storage = textStorage,
                  storage.length > 0 else { return }
            let origin = textContainerOrigin
            let visible = NSRect(x: dirtyRect.minX - origin.x, y: dirtyRect.minY - origin.y,
                                 width: dirtyRect.width, height: dirtyRect.height)
            let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: textContainer)
            let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var lineCounts: [Int: Int] = [:]
            for marker in markers(in: characters) where marker.offset < storage.length {
                let glyph = layoutManager.glyphIndexForCharacter(at: marker.offset)
                var range = NSRange()
                let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
                let index = lineCounts[range.location, default: 0]
                lineCounts[range.location] = index + 1
                let point = layoutManager.location(forGlyphAt: glyph)
                let title = marker.title as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor]
                let labelWidth = title.size(withAttributes: attributes).width
                let x = min(origin.x + line.minX + point.x, max(origin.x, bounds.width - labelWidth - 8))
                let y = origin.y + line.minY + CGFloat(index) * Self.dateMarkerHeight + 5
                title.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
                NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
                let rule = NSBezierPath()
                rule.lineWidth = 0.5
                rule.move(to: NSPoint(x: x + labelWidth + 10, y: y + 8))
                rule.line(to: NSPoint(x: max(x + labelWidth + 10, bounds.width - 4), y: y + 8))
                rule.stroke()
            }
        }
        weak var contextMenuOwner: Coordinator?
        private weak var observedUndoManager: UndoManager?
        private weak var observedUndoStorage: NSTextStorage?
        private weak var observedKeyWindow: NSWindow?
        private var undoChangedCharacters = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            #if DEBUG
            InputTrace.record("viewDidMoveToWindow", editor: self)
            #endif
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: observedKeyWindow)
            observedKeyWindow = window
            if let window {
                center.addObserver(self, selector: #selector(windowBecameKey(_:)),
                    name: NSWindow.didBecomeKeyNotification, object: window)
            }
            observeUndoManager()
        }

        override func becomeFirstResponder() -> Bool {
            #if DEBUG
            InputTrace.record("becomeFirstResponder.begin", editor: self)
            defer { InputTrace.record("becomeFirstResponder.end", editor: self) }
            #endif
            let accepted = super.becomeFirstResponder()
            if accepted {
                synchronizeBeforeInput()
                observeUndoManager()
            }
            return accepted
        }

        override func resignFirstResponder() -> Bool {
            #if DEBUG
            InputTrace.record("resignFirstResponder.begin", editor: self)
            defer { InputTrace.record("resignFirstResponder.end", editor: self) }
            #endif
            // AppKit may move focus before a SwiftUI domain/navigation button's
            // action runs. Observe the actual native transition, not the marked
            // display snapshot or a later dormant editor.
            let wasComposing = hasMarkedText()
            let owner = delegate as? Coordinator
            let accepted = super.resignFirstResponder()
            #if DEBUG
            InputTrace.record("resignFirstResponder.nativeReturn", editor: self, coordinator: owner,
                              fields: ["accepted": accepted, "wasComposing": wasComposing])
            #endif
            if accepted, wasComposing, !hasMarkedText(), let owner, delegate === owner {
                owner.synchronizeCommittedText(in: self)
            }
            return accepted
        }

        @objc private func windowBecameKey(_ notification: Notification) {
            guard window?.firstResponder === self else { return }
            synchronizeBeforeInput()
        }

        private func synchronizeBeforeInput() {
            // Focus can move before SwiftUI renders the other surface's edit.
            // Refresh at the native boundary, before the next input uses an old
            // range. Unchanged text keeps its original native undo history.
            guard let owner = delegate as? Coordinator else { return }
            if owner.synchronizeModelText(in: self) { owner.applyTypographyIfNeeded(to: self, force: true) }
        }

        private func observeUndoManager() {
            let manager = window == nil ? nil : undoManager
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
        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            InputTrace.record("setMarkedText.begin", editor: self,
                              fields: ["replacementRange": NSStringFromRange(replacementRange)])
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            InputTrace.record("setMarkedText.end", editor: self)
        }

        override func insertText(_ insertString: Any, replacementRange: NSRange) {
            InputTrace.record("insertText.begin", editor: self,
                              fields: ["replacementRange": NSStringFromRange(replacementRange)])
            super.insertText(insertString, replacementRange: replacementRange)
            InputTrace.record("insertText.end", editor: self)
        }

        override func unmarkText() {
            InputTrace.record("unmarkText.begin", editor: self)
            super.unmarkText()
            InputTrace.record("unmarkText.end", editor: self)
        }

        private(set) var notebookMouseDownCount = 0

        override func mouseDown(with event: NSEvent) {
            if NativeVerificationAccessibility.isEnabled, event.window === window {
                notebookMouseDownCount += 1
            }
            super.mouseDown(with: event)
        }
        #endif

        override func menu(for event: NSEvent) -> NSMenu? {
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
        var recordIdentifier = ""
        var displayedRevision: UInt64?
        var pendingUndoRestore: (@MainActor @Sendable (String) -> Void)?
        private var pendingNativeRange: NSRange?
        private var pendingOriginalLength = 0
        private var ambiguousNativeEdit = false
        private var appliedFontSize: CGFloat?
        private var appliedLineSpacing: CGFloat?
        private var appliedForeground: NSColor?
        init(_ parent: NotebookTextEditor) { self.parent = parent }

        @discardableResult func synchronizeModelText(in editor: NSTextView) -> Bool {
            guard !editor.hasMarkedText() else { return false }
            let value = parent.text
            guard editor.string != value else { return false }
            let selection = editor.selectedRange()
            editor.string = value
            let count = (value as NSString).length
            let start = min(selection.location, count)
            editor.setSelectedRange(NSRange(location: start, length: min(selection.length, count - start)))
            // External changes invalidate only this surface's native ranges.
            // Its own accepted input never enters this path.
            editor.undoManager?.removeAllActions()
            displayedRevision = parent.revision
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
            #if DEBUG
            InputTrace.record("textDidChange.begin", editor: editor, coordinator: self)
            defer { InputTrace.record("textDidChange.end", editor: editor, coordinator: self) }
            #endif
            guard !editor.hasMarkedText() else {
                pendingNativeRange = nil
                ambiguousNativeEdit = false
                return
            }
            let value = editor.string
            let native: NSString = editor.textStorage?.mutableString ?? (value as NSString)
            var accepted = false
            if !ambiguousNativeEdit, let range = pendingNativeRange, let accept = parent.onTextEdit {
                let insertedLength = native.length - pendingOriginalLength + range.length
                if insertedLength >= 0, range.location <= native.length,
                   insertedLength <= native.length - range.location {
                    let replacement = native.substring(with: NSRange(location: range.location, length: insertedLength))
                    let undoing = editor.undoManager?.isUndoing == true || editor.undoManager?.isRedoing == true
                    if let acceptance = accept(NotebookTextChange(range: range, replacement: replacement,
                        isUndoRedo: undoing), value) {
                        displayedRevision = acceptance.revision
                        if let undo = acceptance.undo, let manager = editor.undoManager {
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
                var change = NotebookTextProjection.difference(from: parent.text, to: value)
                change.isUndoRedo = editor.undoManager?.isUndoing == true || editor.undoManager?.isRedoing == true
                if let accept = parent.onTextEdit, let acceptance = accept(change, value) {
                    displayedRevision = acceptance.revision
                    if let undo = acceptance.undo, let manager = editor.undoManager {
                        registerStructureUndo(undo, manager: manager)
                    }
                } else {
                    parent.text = value
                    displayedRevision = nil
                }
            }
            applyTypographyIfNeeded(to: editor)
        }

        func synchronizeCommittedText(in editor: NSTextView) {
            #if DEBUG
            InputTrace.record("synchronizeCommittedText", editor: editor, coordinator: self)
            #endif
            guard !editor.hasMarkedText(), parent.text != editor.string else { return }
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
            guard let editor = notification.object as? NSTextView,
                  editor.window?.firstResponder === editor else { return }
            parent.position?.selection = editor.selectedRange()
        }

        func textDidBeginEditing(_ notification: Notification) {
            if let editor = notification.object as? NSTextView { parent.position?.selection = editor.selectedRange() }
            parent.onFocusChanged(true)
        }
        func textDidEndEditing(_ notification: Notification) {
            #if DEBUG
            InputTrace.record("textDidEndEditing", editor: notification.object as? NSTextView, coordinator: self)
            #endif
            if let editor = notification.object as? NSTextView { applyTypographyIfNeeded(to: editor) }
            parent.onFocusChanged(false)
        }
    }
}

#if DEBUG
extension NotebookTextEditor.TextView: NotebookNativeMouseWitness {}
#endif
