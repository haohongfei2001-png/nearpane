import AppKit
import SwiftUI
import NearpaneCore

/// The existing presentation scroller is also the VoiceOver container. The
/// rail button or a transcript's inner scroll area is not the voice workspace.
struct VoiceWorkspaceScroll<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ScrollView(.vertical) {
            content.background {
                NativeWorkspaceScrollSemantics(identifier: "nearpane-domain-workspace-" + BuiltinCatalog.voice,
                                               label: "语音板")
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
    }
}

/// SwiftUI may omit the semantic ScrollView wrapper inside nested scroll areas.
/// Identify the existing native container without replacing it or its children.
struct NativeWorkspaceScrollSemantics: NSViewRepresentable {
    let identifier: String
    let label: String

    func makeNSView(context: Context) -> ProbeView { ProbeView(identifier: identifier, label: label) }
    func updateNSView(_ view: ProbeView, context: Context) { view.configureAfterAttachment() }
    static func dismantleNSView(_ view: ProbeView, coordinator: ()) { view.dismantle() }

    final class ProbeView: NSView {
        private let semanticIdentifier: String
        private let semanticLabel: String

        init(identifier: String, label: String) {
            semanticIdentifier = identifier
            semanticLabel = label
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        private weak var identifiedScrollView: NSScrollView?
        private var previousIdentifier: String?
        private var previousLabel: String?
        private var dismantled = false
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
            DispatchQueue.main.async { [weak self] in self?.configure() }
        }
        func dismantle() {
            dismantled = true
            restoreIdentity()
        }
        private func restoreIdentity() {
            guard let scroll = identifiedScrollView else { return }
            if scroll.accessibilityIdentifier() == semanticIdentifier {
                scroll.setAccessibilityIdentifier(previousIdentifier)
            }
            if scroll.accessibilityLabel() == semanticLabel { scroll.setAccessibilityLabel(previousLabel) }
            identifiedScrollView = nil
        }
        private func configure() {
            guard !dismantled, let window, let scroll = enclosingScrollView,
                  scroll.window === window else { return }
            if identifiedScrollView !== scroll {
                restoreIdentity()
                identifiedScrollView = scroll
                previousIdentifier = scroll.accessibilityIdentifier()
                previousLabel = scroll.accessibilityLabel()
            }
            if scroll.accessibilityIdentifier() != semanticIdentifier {
                scroll.setAccessibilityIdentifier(semanticIdentifier)
            }
            if scroll.accessibilityLabel() != semanticLabel { scroll.setAccessibilityLabel(semanticLabel) }
        }
    }
}

