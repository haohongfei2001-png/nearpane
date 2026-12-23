import AppKit
import SwiftUI

@MainActor final class DotPanelAnchor {
    weak var window: NSWindow?
}

struct DotWindowReader: NSViewRepresentable {
    let anchor: DotPanelAnchor
    final class Reader: NSView {
        weak var anchor: DotPanelAnchor?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            anchor?.window = window
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) {
        view.anchor = anchor
        anchor.window = view.window
    }
}

/// Visibility changes must never be interpreted as a request to end a session.
@MainActor protocol DotPanelLifecycle: AnyObject {
    func hide()
    func stop()
}
