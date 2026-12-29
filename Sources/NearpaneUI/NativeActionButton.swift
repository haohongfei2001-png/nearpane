import AppKit
import SwiftUI
import NearpaneCore

/// A semantic action reports the operation's acceptance directly. The native
/// click/keyboard path uses the same operation; neither route retries it.
@MainActor
struct NativeActionButton: NSViewRepresentable {
    let symbol: String?
    let title: String
    let label: String
    let identifier: String
    var symbolSize: CGFloat = 15
    private var fillsProposal = false
    let cancelAction: Bool
    let windowAction: (NSWindow?) -> Bool

    init(symbol: String, label: String, identifier: String, symbolSize: CGFloat = 15,
         fillsProposal: Bool = false, showsSymbol: Bool = true, action: @escaping () -> Bool) {
        self.init(symbol: showsSymbol ? symbol : nil, label: label, identifier: identifier, symbolSize: symbolSize,
                  windowAction: { _ in action() })
        self.fillsProposal = fillsProposal
    }

    init(symbol: String? = nil, title: String = "", label: String, identifier: String,
         symbolSize: CGFloat = 15, cancelAction: Bool = false, windowAction: @escaping (NSWindow?) -> Bool) {
        self.symbol = symbol
        self.title = title
        self.label = label
        self.identifier = identifier
        self.symbolSize = symbolSize
        self.cancelAction = cancelAction
        self.windowAction = windowAction
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Button, context: Context) -> CGSize? {
        guard fillsProposal, let width = proposal.width, let height = proposal.height,
              width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    func makeNSView(context: Context) -> Button { Button(frame: .zero) }

    func updateNSView(_ button: Button, context: Context) {
        button.operation = windowAction
        button.isEnabled = context.environment.isEnabled
        let strong = context.environment.paneAppearance.highContrast || context.environment.colorSchemeContrast == .increased
        button.contentTintColor = strong ? .labelColor : .secondaryLabelColor
        button.title = title
        button.isBordered = cancelAction
        if cancelAction || fillsProposal {
            button.setAccessibilityElement(true)
            button.setAccessibilityRole(.button)
        }
        button.keyEquivalent = cancelAction ? "\u{1b}" : ""
        button.keyEquivalentModifierMask = []
        button.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: symbolSize, weight: .regular))
        button.imagePosition = symbol == nil ? .noImage : .imageOnly
        button.setAccessibilityLabel(label)
        button.setAccessibilityIdentifier(identifier)
    }

    @MainActor
    final class Button: NSButton {
        var operation: ((NSWindow?) -> Bool)?
        override var needsPanelToBecomeKey: Bool { false }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            configure()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            configure()
        }

        private func configure() {
            title = ""
            setButtonType(.momentaryChange)
            isBordered = false
            imagePosition = .imageOnly
            contentTintColor = .secondaryLabelColor
            font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            target = self
            action = #selector(performNativeAction(_:))
        }

        override func accessibilityPerformPress() -> Bool {
            performOperation()
        }

        @objc private func performNativeAction(_ sender: Any?) {
            _ = performOperation()
        }

        private func performOperation() -> Bool {
            guard isEnabled, let operation else { return false }
            // The control's owner is stable for mouse, keyboard and AX actions;
            // neither the application's key window nor its last event is.
            return operation(window)
        }
    }
}

extension View {
    /// Apply to the label inside the button so the surrounding space is clickable.
    func warehouseToolTarget() -> some View {
        frame(width: 28, height: 28).contentShape(.interaction, Rectangle())
    }
}
