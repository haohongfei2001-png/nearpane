import AppKit
import SwiftUI

/// A semantic action reports the operation's acceptance directly. The native
/// click/keyboard path uses the same operation; neither route retries it.
@MainActor
struct NativeActionButton: NSViewRepresentable {
    let symbol: String
    let label: String
    let identifier: String
    var symbolSize: CGFloat = 15
    let action: () -> Bool

    func makeNSView(context: Context) -> Button { Button(frame: .zero) }

    func updateNSView(_ button: Button, context: Context) {
        button.operation = action
        button.isEnabled = context.environment.isEnabled
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: symbolSize, weight: .regular))
        button.setAccessibilityLabel(label)
        button.setAccessibilityIdentifier(identifier)
    }

    @MainActor
    final class Button: NSButton {
        var operation: (() -> Bool)?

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
            return operation()
        }
    }
}
