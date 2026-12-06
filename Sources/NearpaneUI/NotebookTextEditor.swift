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
    var onFocusChanged: (Bool, NSTextView) -> Void = { _, _ in }
    var contextMenuActions: [ContextMenuAction] = []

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
        scroll.hasVerticalScroller = true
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
        if editor.string != text && !editor.hasMarkedText() {
            let selection = editor.selectedRange()
            editor.string = text
            replacedText = true
            let count = (text as NSString).length
            editor.setSelectedRange(NSRange(location: min(selection.location, count),
                length: min(selection.length, max(0, count - min(selection.location, count)))))
            // A different record must not inherit the old record's undo actions.
            if context.coordinator.recordIdentifier != identifier { editor.undoManager?.removeAllActions() }
        }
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
        coordinator.parent.onFocusChanged(false, editor)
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

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(editingWindowResignedKey(_:)),
                    name: NSWindow.didResignKeyNotification, object: window)
            }
        }

        @objc private func editingWindowResignedKey(_ notification: Notification) {
            guard let owner = notification.object as? NSWindow, owner === window,
                  owner.firstResponder === self else { return }
            contextMenuOwner?.parent.onFocusChanged(false, self)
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

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.onFocusChanged(true, editor)
            parent.text = editor.string
            applyTypographyIfNeeded(to: editor)
        }
        func textDidBeginEditing(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.onFocusChanged(true, editor)
        }
        func textDidEndEditing(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            applyTypographyIfNeeded(to: editor)
            parent.onFocusChanged(false, editor)
        }
    }
}

#if DEBUG
extension NotebookTextEditor.TextView: NotebookNativeMouseWitness {}
#endif
