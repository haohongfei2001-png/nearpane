import AppKit
import SwiftUI

/// A newly revealed search field takes the next keystroke from the document.
/// SwiftUI appearance can precede native attachment, so the request belongs to
/// the actual field and is consumed only once AppKit accepts it.
@MainActor
struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let identifier: String
    var focusWhenAttached = false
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
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        if focusWhenAttached { field.requestFocusWhenAttached() }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = prompt
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(prompt)
        field.isEnabled = context.environment.isEnabled
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue != text {
            field.stringValue = text
        }
    }

    static func dismantleNSView(_ field: Field, coordinator: Coordinator) {
        field.cancelPendingFocus()
        field.delegate = nil
        if field.currentEditor() != nil { field.window?.makeFirstResponder(nil) }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NativeSearchField
        init(_ parent: NativeSearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == Selector(("insertNewline:")) else { return false }
            parent.onSubmit()
            return true
        }
    }

    @MainActor final class Field: NSTextField {
        private var pendingFocus = false
        private var focusScheduled = false

        func requestFocusWhenAttached() {
            pendingFocus = true
            scheduleFocus()
        }

        func cancelPendingFocus() {
            pendingFocus = false
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            guard pendingFocus, let window else { return }
            center.addObserver(self, selector: #selector(windowReady(_:)), name: NSWindow.didBecomeKeyNotification,
                               object: window)
            scheduleFocus()
        }

        @objc private func windowReady(_ notification: Notification) { scheduleFocus() }

        private func transferFocus() {
            guard pendingFocus, isEnabled, let window, window.isKeyWindow, window.attachedSheet == nil else { return }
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
