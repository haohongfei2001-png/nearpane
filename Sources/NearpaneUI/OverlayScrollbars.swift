import AppKit
import SwiftUI

/// Keep native scrolling without a persistent vertical indicator or a layout
/// gutter, independently of the user's system-wide scrollbar preference.
extension View {
    func overlayScrollbars() -> some View {
        scrollIndicators(.hidden, axes: .vertical).background {
            OverlayScrollbarsProbe()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct OverlayScrollbarsProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> ProbeView { ProbeView() }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.configureAfterAttachment()
    }

    final class ProbeView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            configureAfterAttachment()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureAfterAttachment()
        }

        override func layout() {
            super.layout()
            configure()
        }

        func configureAfterAttachment() {
            configure()
            // SwiftUI can attach/configure its enclosing NSScrollView after the
            // representable's own update. Recheck on the next native UI turn.
            DispatchQueue.main.async { [weak self] in self?.configure() }
        }

        private func configure() {
            guard let scroll = enclosingScrollView else { return }
            if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
            if !scroll.autohidesScrollers { scroll.autohidesScrollers = true }
            if scroll.hasVerticalScroller { scroll.hasVerticalScroller = false }
        }
    }
}
