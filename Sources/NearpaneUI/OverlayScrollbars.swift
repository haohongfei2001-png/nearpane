import AppKit
import SwiftUI

/// Place on the content inside a ScrollView. Its native scrollbars overlay the
/// content instead of subtracting from the stable Space-card cross-axis size.
extension View {
    func overlayScrollbars() -> some View {
        scrollIndicators(.hidden)
            .background {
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
        }
    }
}
