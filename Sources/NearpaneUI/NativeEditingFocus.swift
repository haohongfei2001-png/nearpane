import AppKit

/// Restricted tool panels grant keyboard focus only for an explicit edit.
/// Ordinary windows and sidebar panels need no additional permission step.
@MainActor protocol NativeEditingFocusWindow: AnyObject {
    func prepareForEditing() -> Bool
}

extension NSWindow {
    @discardableResult func focusForEditing(_ responder: NSResponder) -> Bool {
        if let panel = self as? NativeEditingFocusWindow, !panel.prepareForEditing() { return false }
        // Moving the native first responder also finalizes its actual IME
        // client before a row can disappear or its record can be restored.
        makeKey()
        guard makeFirstResponder(responder) else { return false }
        return firstResponder === responder && isKeyWindow
    }
}
