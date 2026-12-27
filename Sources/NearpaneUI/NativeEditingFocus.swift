import AppKit

/// Restricted tool panels grant keyboard focus only for an explicit edit.
/// Ordinary windows and sidebar panels need no additional permission step.
@MainActor protocol NativeEditingFocusWindow: AnyObject {
    func prepareForEditing() -> Bool
}

extension NSWindow {
    func takeEditingKey() -> Bool {
        guard attachedSheet == nil else { return false }
        if let panel = self as? NativeEditingFocusWindow, !panel.prepareForEditing() { return false }
        if !isKeyWindow { makeKey() }
        return isKeyWindow
    }

    @discardableResult func focusForEditing(_ responder: NSResponder) -> Bool {
        guard takeEditingKey() else { return false }
        // Moving the native first responder also finalizes its actual IME
        // client before a row can disappear or its record can be restored.
        guard makeFirstResponder(responder) else { return false }
        return firstResponder === responder && isKeyWindow
    }
}
