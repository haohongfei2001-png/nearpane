import AppKit
import SwiftUI

/// Shared library search appearance, independent from field editing and layout.
public struct LibrarySearchChrome: ViewModifier {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast

    public init() {}

    public func body(content: Content) -> some View {
        let shape = Capsule()
        let increased = contrast == .increased
        return content
            .background(Color.primary.opacity(0.05), in: shape)
            .overlay {
                shape.strokeBorder(increased
                    ? Color.primary.opacity(0.68) : Color.primary.opacity(0.035),
                    lineWidth: increased ? 1 : 1 / max(1, displayScale))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

public struct LibrarySearchGlyph: View {
    public init() {}

    public var body: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

private enum WorkbenchCompactKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var workbenchCompact: Bool {
        get { self[WorkbenchCompactKey.self] }
        set { self[WorkbenchCompactKey.self] = newValue }
    }
}

/// Use the actual AppKit field for native search semantics and keyboard focus.
@MainActor
package struct LibrarySearchField: NSViewRepresentable {
    @Binding var text: String

    private let prompt: String
    private let identifier: String

    package init(text: Binding<String>, prompt: String, identifier: String) {
        _text = text
        self.prompt = prompt
        self.identifier = identifier
    }

    package func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    package func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.placeholderString = prompt
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(prompt)
        field.delegate = context.coordinator
        return field
    }

    package func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        field.isEnabled = context.environment.isEnabled
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true, field.stringValue != text {
            field.stringValue = text
        }
    }

    @MainActor package final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        package func controlTextDidChange(_ notification: Notification) {
            // Provisional pinyin must not clear a selection or change pages.
            guard let field = notification.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true,
                  text.wrappedValue != field.stringValue else { return }
            text.wrappedValue = field.stringValue
        }
    }
}
