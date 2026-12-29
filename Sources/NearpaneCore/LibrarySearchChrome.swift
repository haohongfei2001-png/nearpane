import AppKit
import SwiftUI

/// Search and its adjacent tools share a single outline. A square target
/// produces a circle without changing the native control or its focus ring.
public struct LibrarySearchChrome: ViewModifier {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.paneAppearance) private var appearance

    public init() {}

    public func body(content: Content) -> some View {
        let shape = Capsule()
        let increased = contrast == .increased || appearance.highContrast
        return content
            .background(Color.white.opacity(scheme == .dark ? 0.085 : 0.74), in: shape)
            .overlay {
                shape.strokeBorder(increased
                    ? Color.primary.opacity(0.68) : Color.primary.opacity(0.10),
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

/// Horizontal space determines what fits. Changing only the window height
/// must not move the search field, rewrap text or hide a toolbar action.
package struct WorkbenchLayout: Equatable, Sendable {
    package let compact: Bool
    private let horizontal: CGFloat
    private let vertical: CGFloat

    package init(size: CGSize) {
        compact = size.width < 850
        horizontal = min(1, max(0, (size.width - 790) / 130))
        vertical = min(1, max(0, (size.height - 540) / 120))
    }

    package var gutter: CGFloat { 22 + 12 * horizontal }
    package var searchWidth: CGFloat { 164 + 41 * horizontal }
    package var headerHeight: CGFloat { 64 + 16 * vertical }
    package var navigationInset: CGFloat { 12 + 8 * vertical }
    package var sectionSpacing: CGFloat { 18 + 6 * vertical }
    package var cardSpacing: CGFloat { 10 + 4 * vertical }
    // The 920 × 660 reference uses two 218 pt cards per column. Reserve
    // room for the fifth module without shrinking the native targets.
    package var modulePreviewHeight: CGFloat { 62 + 49 * vertical }
    // The compact header, last row and key strip already take less room.
    // Return that space to the examples so the next section title doesn't
    // sit by itself below the strip at the default 790 × 604 size.
    package var modulePreviewReduction: CGFloat { 7 + (compact ? 6 : 28) * vertical }
    package var moduleTopInset: CGFloat { 12 + 9 * vertical }
    package var moduleLead: CGFloat { 18 * vertical }
    package var cardInset: CGFloat { 14 + 3 * horizontal }
    package var readingColumn: CGFloat { 150 + 62 * horizontal }
    package var columnSpacing: CGFloat { 20 + 12 * horizontal }
}

private enum WorkbenchLayoutKey: EnvironmentKey {
    static let defaultValue = WorkbenchLayout(size: CGSize(width: 920, height: 660))
}

extension EnvironmentValues {
    package var workbenchLayout: WorkbenchLayout {
        get { self[WorkbenchLayoutKey.self] }
        set { self[WorkbenchLayoutKey.self] = newValue }
    }

    public var workbenchCompact: Bool {
        get { workbenchLayout.compact }
        set { workbenchLayout = newValue ? WorkbenchLayout(size: .zero) : WorkbenchLayoutKey.defaultValue }
    }
}

package struct LibraryClearGlyph: View {
    package init() {}
    package var body: some View {
        Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
    }
}

/// Use the actual AppKit field for native search semantics and keyboard focus.
@MainActor
package struct LibrarySearchField: NSViewRepresentable {
    @Binding var text: String

    private let prompt: String
    private let identifier: String
    @MainActor package final class Reference {
        package weak var field: NSTextField?
        package init() {}
    }
    private let reference: Reference?
    private let submit: (@MainActor () -> Void)?

    package init(text: Binding<String>, prompt: String, identifier: String,
                 reference: Reference? = nil, onSubmit: (@MainActor () -> Void)? = nil) {
        self.reference = reference
        submit = onSubmit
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
        reference?.field = field
        context.coordinator.text = $text
        context.coordinator.submit = submit
        field.isEnabled = context.environment.isEnabled
        context.coordinator.synchronize(field, query: text)
    }

    @MainActor package final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var submit: (@MainActor () -> Void)?
        private var committed: String
        private var applyingModel = false

        init(text: Binding<String>) {
            self.text = text
            committed = text.wrappedValue
        }

        func synchronize(_ field: NSTextField, query: String) {
            let editor = field.currentEditor() as? NSTextView
            // An ordinary layout must preserve marked text. An explicit reset
            // from the archive must also clear the shared AppKit field editor.
            guard query != committed || editor == nil else { return }
            applyingModel = true
            defer { applyingModel = false }
            committed = query
            if let editor, editor.hasMarkedText() {
                editor.inputContext?.discardMarkedText()
                editor.unmarkText()
            }
            if field.stringValue != query || (editor != nil && editor?.string != query) {
                field.stringValue = query
            }
            if query.isEmpty { editor?.setSelectedRange(.init(location: 0, length: 0)) }
        }

        package func control(_ control: NSControl, textView: NSTextView,
                             doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)),
                  !textView.hasMarkedText(), let submit else { return false }
            // An explicit clear or navigation may precede updateNSView.
            // Never submit the old result set on behalf of the new query.
            guard !applyingModel, text.wrappedValue == committed else { return true }
            submit()
            return true
        }

        package func controlTextDidChange(_ notification: Notification) {
            // Provisional pinyin must not clear a selection or change pages.
            guard !applyingModel, let field = notification.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            // Unmarking can deliver the old editor's last change after a
            // clear. Only accept edits based on the query we actually showed.
            guard text.wrappedValue == committed else { return }
            committed = field.stringValue
            if text.wrappedValue != committed { text.wrappedValue = committed }
        }
    }
}
