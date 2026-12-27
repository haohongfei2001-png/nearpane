#if canImport(AppKit)
import SwiftUI

private struct PaneAppearanceKey: EnvironmentKey {
    static let defaultValue = PaneAppearance()
}

extension EnvironmentValues {
    package var paneAppearance: PaneAppearance {
        get { self[PaneAppearanceKey.self] }
        set { self[PaneAppearanceKey.self] = newValue }
    }
}

/// Only the paint animates. A parent layout change must never interpolate
/// the button's event target away from the anchored point on the desktop.
package struct SidebarKeyStyle: ButtonStyle {
    private let selected: Bool
    private let hovered: Bool
    private let drawsSelection: Bool

    package init(selected: Bool, hovered: Bool, drawsSelection: Bool = true) {
        self.drawsSelection = drawsSelection
        self.selected = selected
        self.hovered = hovered
    }

    package func makeBody(configuration: Configuration) -> some View {
        // The label also owns the native hit marker and accessibility frame.
        // Keep both stationary while the noninteractive paint changes.
        configuration.label.background { feedback(pressed: configuration.isPressed) }
    }

    package func feedback(pressed: Bool) -> some View {
        Feedback(selected: selected, hovered: hovered, drawsSelection: drawsSelection, pressed: pressed)
    }

    private struct Feedback: View {
        let selected: Bool
        let hovered: Bool
        let drawsSelection: Bool
        let pressed: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.paneAppearance) private var appearance

        var body: some View {
            let edge = contrast == .increased || appearance.highContrast
            ZStack {
                // A jump across another module never visits that key. Capture
                // modes supply their own travelling cancel cover underneath.
                if drawsSelection {
                    SidebarKeyFace(selected: true, strong: edge)
                        .opacity(selected ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.115), value: selected)
                }
                // A full press over an existing selection washes out light ink
                // in dark mode. Keep the extra layer lighter on an active key.
                SidebarKeyFace(selected: false, strong: edge, pressed: pressed)
                    .opacity(pressed ? (selected ? 0.30 : 1) : (hovered && !selected ? 1 : 0))
                    .scaleEffect(pressed && !reduceMotion ? 0.94 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hovered)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: pressed)
            }
        }
    }
}

/// Shared by the launcher and the screenshot controls. A key has a fixed
/// hit region, a smaller moving face, and independent, optically centred ink.
@MainActor public struct SidebarKeyFace: View {
    public let selected: Bool
    public let strong: Bool
    public let pressed: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceTransparency) private var reducedTransparency
    @Environment(\.paneAppearance) private var appearance

    public init(selected: Bool, strong: Bool, pressed: Bool = false) {
        self.selected = selected
        self.strong = strong
        self.pressed = pressed
    }

    public var body: some View {
        GeometryReader { box in
            let side = min(box.size.width, box.size.height) < 48 ? 36.0 : 44.0
            let dark = scheme == .dark
            let solid = reducedTransparency || appearance.opaque
            let face = Circle()
            ZStack {
                if selected {
                    // Remain visible on white paper, even with transparency
                    // reduced. The accent belongs to the mark alone.
                    face.fill(Color(white: dark ? 0.33 : 0.86))
                } else {
                    face.fill(Color.primary.opacity(pressed ? 0.11 : (solid ? 0.045 : 0.035)))
                }
                if strong {
                    face.strokeBorder(.primary.opacity(selected ? 0.75 : 0.45), lineWidth: selected ? 1.5 : 1)
                } else if selected {
                    face.strokeBorder(.primary.opacity(0.045), lineWidth: 1 / max(1, scale))
                }
            }
            .frame(width: side, height: side)
            .position(x: box.size.width / 2, y: box.size.height / 2)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The small toolbar uses one optical grid. Plot the paths in points so thin
/// folds, checkmarks and the spaces between bars survive both display scales.
@MainActor public struct SidebarMark: View {
    let kind: WorkbenchGlyph.Kind?
    let fallback: String
    let selected: Bool
    let accent: Color
    let hovered: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    @Environment(\.paneAppearance) private var appearance

    public init(_ kind: WorkbenchGlyph.Kind?, fallback: String = "square",
                selected: Bool, accent: Color, hovered: Bool = false) {
        self.kind = kind
        self.fallback = fallback
        self.selected = selected
        self.accent = accent
        self.hovered = hovered
    }

    public var body: some View {
        let dark = scheme == .dark
        let idle = Color(white: dark ? 0.84 : 0.29)
        let ink = hovered || contrast == .increased || appearance.highContrast ? Color.primary : idle
        artwork.frame(width: 24, height: 24)
            .foregroundStyle(BoardSymbolStyle(accent: selected ? accent : nil, fallback: ink))
            .accessibilityHidden(true)
    }

    @ViewBuilder var artwork: some View {
        switch kind {
        case .voice:
            HStack(spacing: 2.25) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule().frame(width: 2, height: [CGFloat(6), 13, 20, 11, 6][i])
                }
            }
        case .dot, .shots:
            let edge = Outline(kind: kind)
            ZStack {
                if selected { edge.fill(.foreground.opacity(0.12)) }
                edge.stroke(style: StrokeStyle(lineWidth: selected ? 1.85 : 1.65,
                                               lineCap: .round, lineJoin: .round))
                if kind == .dot {
                    HStack(spacing: 2.25) {
                        ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 2.25, height: 2.25) }
                    }.offset(y: -1)
                } else {
                    Circle().stroke(lineWidth: selected ? 1.95 : 1.65)
                        .frame(width: 8, height: 8).offset(y: 1)
                }
            }
        default:
            // Notes and tasks use the window's actual outline and solid
            // variants, including their original cutouts at low resolution.
            WorkbenchGlyph(kind, size: 24, selected: selected, fallback: fallback)
        }
    }

    private struct Outline: Shape {
        let kind: WorkbenchGlyph.Kind?
        func path(in rect: CGRect) -> Path {
            var p = Path()
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            switch kind {
            case .shots:
                p.move(to: at(6.2, 6))
                p.addCurve(to: at(10, 3.5), control1: at(8.4, 6), control2: at(7.3, 3.5))
                p.addLine(to: at(14, 3.5))
                p.addCurve(to: at(17.8, 6), control1: at(16.7, 3.5), control2: at(15.6, 6))
                p.addCurve(to: at(22, 10), control1: at(20.8, 6), control2: at(22, 7.3))
                p.addLine(to: at(22, 16))
                p.addCurve(to: at(18, 20), control1: at(22, 19), control2: at(21, 20))
                p.addLine(to: at(6, 20))
                p.addCurve(to: at(2, 16), control1: at(3, 20), control2: at(2, 19))
                p.addLine(to: at(2, 10))
                p.addCurve(to: at(6.2, 6), control1: at(2, 7.3), control2: at(3.2, 6))
            case .dot:
                p.move(to: at(12, 3))
                p.addCurve(to: at(21.5, 11), control1: at(17.7, 3), control2: at(21.5, 6.25))
                p.addCurve(to: at(12, 19.3), control1: at(21.5, 16), control2: at(17.25, 19.3))
                p.addQuadCurve(to: at(9.6, 19.05), control: at(10.8, 19.3))
                p.addQuadCurve(to: at(4.9, 21), control: at(7.25, 20.75))
                p.addQuadCurve(to: at(4.5, 20.4), control: at(4.2, 21.1))
                p.addQuadCurve(to: at(5.2, 16.95), control: at(5.3, 18.6))
                p.addQuadCurve(to: at(2.5, 11), control: at(2.5, 14.6))
                p.addCurve(to: at(12, 3), control1: at(2.5, 6.25), control2: at(6.3, 3))
            default: break
            }
            p.closeSubpath()
            return p
        }
    }
}
#endif
