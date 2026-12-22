import AppKit
import SwiftUI

/// Shared library search appearance, independent from field editing and layout.
public struct LibrarySearchChrome: ViewModifier {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast

    public init() {}

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        let increased = contrast == .increased
        return content
            .background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay {
                shape.strokeBorder(increased
                    ? Color.primary.opacity(0.68) : Color(nsColor: .separatorColor),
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
