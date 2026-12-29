import AppKit
import SwiftUI
import NearpaneCore

/// A newly revealed search field takes the next keystroke from the document.
/// SwiftUI appearance can precede native attachment, so the request belongs to
/// the actual field and is consumed only once AppKit accepts it.
@MainActor
struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let identifier: String
    var focusWhenAttached = false
    var reference: LibrarySearchField.Reference? = nil
    // Only an unsent task composer opts in; ordinary searches still ignore
    // marked IME text until it becomes a committed query.
    var retainVisibleDraft: ((String) -> Void)? = nil
    var onSubmit: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.isBordered = false
        field.isBezeled = false
        field.isEditable = true
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        // Only the task composer accepts multiple lines. Keep the native
        // field editor for IME, accessibility, paste and clipping to its slot.
        let composingTask = retainVisibleDraft != nil
        field.cell?.usesSingleLineMode = !composingTask
        field.cell?.isScrollable = !composingTask
        if composingTask {
            field.cell?.wraps = true
            field.lineBreakMode = .byWordWrapping
            field.maximumNumberOfLines = 0
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // A restored query must already exist when AppKit installs its
        // field editor, even if attachment precedes the first SwiftUI update.
        field.stringValue = text
        field.delegate = context.coordinator
        field.isEnabled = context.environment.isEnabled
        reference?.field = field
        if focusWhenAttached { field.requestFocusWhenAttached() }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = prompt
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(prompt)
        // During native editing an older SwiftUI snapshot can arrive between
        // controlTextDidChange and the matching binding update. Applying it to
        // the shared editor would erase the first edit (and move the caret).
        // Navigation that resets a live query retires this editor explicitly.
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
        field.isEnabled = context.environment.isEnabled
        // SwiftUI may update the native enabled state before updateNSView.
        // A pending request belongs to the field, not an observed false/true
        // edge. Fulfilled requests are already consumed and cost no work.
        if field.isEnabled { field.resumePendingFocus() }
    }

    static func dismantleNSView(_ field: Field, coordinator: Coordinator) {
        field.cancelPendingFocus()
        coordinator.retainDraft(from: field)
        field.delegate = nil
        if field.currentEditor() != nil { field.window?.makeFirstResponder(nil) }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeSearchField
        init(_ parent: NativeSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            // A field editor reports provisional pinyin, too. Only committed
            // text may start a search or change the selection in the paper.
            guard let field = notification.object as? NSTextField else { return }
            retainDraft(from: field)
            guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            if parent.text != field.stringValue { parent.text = field.stringValue }
        }

        func retainDraft(from field: NSTextField) {
            guard let retain = parent.retainVisibleDraft,
                  parent.reference == nil || parent.reference?.field === field,
                  let editor = field.currentEditor() as? NSTextView else { return }
            // Preserve the exact visible text in transient session memory,
            // including a currently unconfirmed marked segment. This must
            // never submit the task or publish a provisional search query.
            retain(editor.string)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if parent.retainVisibleDraft != nil, commandSelector == #selector(NSResponder.cancelOperation(_:)),
               let field = control as? NSTextField, !textView.hasMarkedText(), field.currentEditor() === textView {
                // Leave drafting without discarding text or creating an empty row.
                retainDraft(from: field)
                return control.window?.makeFirstResponder(nil) == true
            }
            guard commandSelector == Selector(("insertNewline:")),
                  !textView.hasMarkedText(), control.currentEditor() === textView else { return false }
            if parent.retainVisibleDraft != nil, NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            parent.onSubmit()
            return true
        }
    }

    @MainActor final class Field: NSTextField {
        private var pendingFocus = false
        private var focusScheduled = false
        private var transferringFocus = false

        func requestFocusWhenAttached() {
            pendingFocus = true
            observeWindowAndScheduleFocus()
        }

        func cancelPendingFocus() {
            pendingFocus = false
            stopObservingWindow()
        }

        // NSTextField itself observes changes to AppKit's shared field editor.
        // Removing those registrations would leave the typed text visible but
        // disconnect controlTextDidChange and the live query. Own only ours.
        @MainActor private final class FocusObserver: NSObject {
            weak var field: Field?

            @objc func windowReady(_ notification: Notification) {
                field?.resumePendingFocus()
            }

            @objc func textChanged(_ notification: Notification) {
                field?.siblingTextChanged(notification)
            }
        }

        private let focusObserver = FocusObserver()

        private func stopObservingWindow() {
            NotificationCenter.default.removeObserver(focusObserver)
            focusObserver.field = nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observeWindowAndScheduleFocus()
        }

        private func observeWindowAndScheduleFocus() {
            stopObservingWindow()
            guard pendingFocus, let window else { return }
            let center = NotificationCenter.default
            focusObserver.field = self
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didEndSheetNotification] {
                center.addObserver(focusObserver, selector: #selector(FocusObserver.windowReady(_:)),
                                   name: name, object: window)
            }
            scheduleFocus()
            if pendingFocus {
                // Only observe while blocked by attachment, enablement or a
                // sheet. Typing into another control supersedes the request.
                center.addObserver(focusObserver, selector: #selector(FocusObserver.textChanged(_:)),
                                   name: NSText.didChangeNotification, object: nil)
            }
        }

        private func siblingTextChanged(_ notification: Notification) {
            guard pendingFocus, let window, let editor = notification.object as? NSTextView,
                  editor.window === window, window.firstResponder === editor,
                  currentEditor() !== editor else { return }
            cancelPendingFocus()
        }

        func resumePendingFocus() {
            guard pendingFocus else { return }
            scheduleFocus()
        }

        private func transferFocus() {
            // Installing the shared editor can synchronously send another
            // didBecomeKey. A nested request must not take over this handoff.
            guard pendingFocus, !transferringFocus, isEnabled, let window,
                  window.isKeyWindow, window.attachedSheet == nil else { return }
            transferringFocus = true
            defer { transferringFocus = false }
            // A new composition can precede the first text-change notification.
            // Do not make a delayed search request commit another editor's
            // candidate or take its next keystroke. A new click can try again.
            if let active = window.firstResponder as? NSTextView, active !== currentEditor(),
               active.hasMarkedText() {
                cancelPendingFocus()
                return
            }
            // The field being visible or accepting makeFirstResponder does
            // not establish where the first keystroke will go. AppKit edits
            // an NSTextField through the window's shared field editor.
            if currentEditor() == nil { _ = window.makeFirstResponder(self) }
            guard let editor = currentEditor(), window.firstResponder === editor else { return }
            cancelPendingFocus()
        }

        private func scheduleFocus() {
            // Avoid leaving a live document selection exposed for a run-loop
            // turn. Only defer if attachment is still in progress.
            transferFocus()
            guard pendingFocus, window?.isKeyWindow == true, !focusScheduled else { return }
            focusScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.focusScheduled = false
                self.transferFocus()
            }
        }
    }
}
