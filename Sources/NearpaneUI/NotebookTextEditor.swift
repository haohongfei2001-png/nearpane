import AppKit
import SwiftUI

#if DEBUG
/// Actual event delivery, observed by the native acceptance runner only.
@MainActor public protocol NotebookNativeMouseWitness: AnyObject {
    var notebookMouseDownCount: Int { get }
}
#endif

/// The sidebar and library use the same native plain-text editor. Updating a
/// different view of a record never resets the active IME composition or caret.
struct NotebookTextEditor: NSViewRepresentable {
    struct ContextMenuAction {
        let id: String
        let title: String
        var enabled = true
        let perform: @MainActor () -> Void
    }

    @Binding var text: String
    let identifier: String
    var fontSize: CGFloat = 14
    var lineSpacing: CGFloat = 0
    var foreground: NSColor? = nil
    var focusRequest: Int = 0
    var startsAtEnd = false
    var onFocusChanged: (Bool) -> Void = { _ in }
    var contextMenuActions: [ContextMenuAction] = []
    var revision: UInt64? = nil
    var onTextEdit: ((NotebookTextChange, String) -> NotebookTextAcceptance?)? = nil

    @MainActor static func finishMarkedText() {
        guard let editor = NSApp?.keyWindow?.firstResponder as? NSTextView,
              let coordinator = editor.delegate as? Coordinator, editor.hasMarkedText() else { return }
        let composed = editor.string
        editor.unmarkText()
        coordinator.parent.text = composed
        coordinator.applyTypographyIfNeeded(to: editor)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PaperScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.horizontalScrollElasticity = .none
        let editor = TextView(frame: .zero)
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
        scroll.documentView = editor
        if startsAtEnd {
            let end = NSRange(location: (editor.string as NSString).length, length: 0)
            editor.setSelectedRange(end)
            DispatchQueue.main.async { [weak editor] in editor?.scrollRangeToVisible(end) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.setAccessibilityIdentifier(identifier)
        var replacedText = false
        let alreadyCurrent = revision != nil && context.coordinator.displayedRevision == revision &&
            context.coordinator.recordIdentifier == identifier
        if !alreadyCurrent && !editor.hasMarkedText() && editor.string != text {
            let selection = editor.selectedRange()
            editor.string = text
            replacedText = true
            let count = (text as NSString).length
            editor.setSelectedRange(NSRange(location: min(selection.location, count),
                length: min(selection.length, max(0, count - min(selection.location, count)))))
            // A different record must not inherit the old record's undo actions.
            if context.coordinator.recordIdentifier != identifier { editor.undoManager?.removeAllActions() }
        }
        if !editor.hasMarkedText() { context.coordinator.displayedRevision = revision }
        context.coordinator.applyTypographyIfNeeded(to: editor, force: replacedText)
        context.coordinator.recordIdentifier = identifier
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
        // Finish only this editor's live composition. Unconditionally writing a
        // dormant view would overwrite an edit made from the other surface.
        if editor.hasMarkedText() {
            let composed = editor.string
            editor.unmarkText()
            coordinator.parent.text = composed
        }
        editor.delegate = nil
        (editor as? TextView)?.contextMenuOwner = nil
    }

    /// Empty paper is an editing target across the whole viewport. Updating only
    /// the native minimum size leaves text, marked text and selection untouched.
    @MainActor final class PaperScrollView: NSScrollView {
        override func layout() {
            super.layout()
            guard let editor = documentView as? NSTextView, contentSize.height > 0,
                  editor.minSize.height != contentSize.height else { return }
            editor.minSize = NSSize(width: 0, height: contentSize.height)
            editor.sizeToFit()
        }
    }

    /// Keep AppKit's standard selection/editing menu and add only the actions
    /// supplied by this record's surface. The library's empty default is unchanged.
    @MainActor final class TextView: NSTextView {
        weak var contextMenuOwner: Coordinator?
        private weak var observedUndoManager: UndoManager?
        private weak var observedUndoStorage: NSTextStorage?
        private var undoChangedCharacters = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observeUndoManager()
        }

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { observeUndoManager() }
            return accepted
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
            guard undoChangedCharacters else { return }
            undoChangedCharacters = false
            // AppKit can restore its storage without sending a final text-view
            // delegate callback. Publish synchronously at the completed undo
            // boundary so the next command or immediate quit sees the new text.
            (delegate as? Coordinator)?.synchronizeCompletedUndo(in: self)
        }

        #if DEBUG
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
        var recordIdentifier = ""
        var displayedRevision: UInt64?
        private var pendingNativeRange: NSRange?
        private var pendingOriginalLength = 0
        private var ambiguousNativeEdit = false
        private var appliedFontSize: CGFloat?
        private var appliedLineSpacing: CGFloat?
        private var appliedForeground: NSColor?
        init(_ parent: NotebookTextEditor) { self.parent = parent }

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
            let value = editor.string
            let native: NSString = editor.textStorage?.mutableString ?? (value as NSString)
            var accepted = false
            if !ambiguousNativeEdit, let range = pendingNativeRange, let accept = parent.onTextEdit {
                let insertedLength = native.length - pendingOriginalLength + range.length
                if insertedLength >= 0, range.location <= native.length,
                   insertedLength <= native.length - range.location {
                    let replacement = native.substring(with: NSRange(location: range.location, length: insertedLength))
                    if let acceptance = accept(NotebookTextChange(range: range, replacement: replacement), value) {
                        displayedRevision = acceptance.revision
                        accepted = true
                    }
                }
            }
            pendingNativeRange = nil
            ambiguousNativeEdit = false
            if !accepted {
                // Programmatic replacements and compound native edits retain the
                // complete-text fallback; ordinary typing uses the exact range.
                parent.text = value
                displayedRevision = nil
            }
            applyTypographyIfNeeded(to: editor)
        }

        func synchronizeCompletedUndo(in editor: NSTextView) {
            pendingNativeRange = nil
            pendingOriginalLength = 0
            ambiguousNativeEdit = false
            let value = editor.string
            if parent.text != value { parent.text = value }
            displayedRevision = nil
            applyTypographyIfNeeded(to: editor)
        }

        func textDidBeginEditing(_ notification: Notification) { parent.onFocusChanged(true) }
        func textDidEndEditing(_ notification: Notification) {
            if let editor = notification.object as? NSTextView { applyTypographyIfNeeded(to: editor) }
            parent.onFocusChanged(false)
        }
    }
}

#if DEBUG
extension NotebookTextEditor.TextView: NotebookNativeMouseWitness {}
#endif
