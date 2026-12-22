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

@MainActor final class DotPanelBridge {
    static let shared = DotPanelBridge()
    let chromium = DotChromiumPanel()

    func dismiss(discard: Bool = false) {
        if discard { chromium.stop() } else { chromium.hide() }
    }
}
