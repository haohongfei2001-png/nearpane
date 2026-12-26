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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.paneAppearance) private var appearance

    package init(selected: Bool, hovered: Bool, drawsSelection: Bool = true) {
        self.drawsSelection = drawsSelection
        self.selected = selected
        self.hovered = hovered
    }

    package func makeBody(configuration: Configuration) -> some View {
        let edge = contrast == .increased || appearance.highContrast
        let down = configuration.isPressed
        let inkScale: CGFloat = reduceMotion ? 1 : (down ? 0.93 : (hovered && !selected ? 1.035 : 1))
        return configuration.label
            // Animate only the ink. Layout, hit testing and the drag strips stay fixed.
            .visualEffect { content, _ in
                content.scaleEffect(inkScale)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: down ? 0.075 : 0.14), value: down)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered)
            .background {
                // A jump from notes to tasks must not highlight the camera between them.
                // Capture modes supply their own sliding cancel cover.
                if drawsSelection {
                    SidebarKeyFace(selected: true, strong: edge)
                        .opacity(selected ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.115), value: selected)
                }
                SidebarKeyFace(selected: false, strong: edge, pressed: down)
                    .opacity(down || (hovered && !selected) ? 1 : 0)
                    .scaleEffect(down && !reduceMotion ? 0.94 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hovered)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: down)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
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
            let face = RoundedRectangle(cornerRadius: side * 0.38, style: .continuous)
            let tint = Color.white.opacity(solid ? (dark ? 0.21 : 1) : (dark ? 0.115 : 0.68))
            ZStack {
                if selected {
                    face.fill(tint)
                        .shadow(color: .black.opacity(dark ? 0.075 : 0.035), radius: 1, y: 0.5)
                } else {
                    face.fill(Color.primary.opacity(pressed ? 0.11 : (solid ? 0.09 : 0.052)))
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
        let idle = dark ? Color(red: 0.86, green: 0.88, blue: 0.91)
                        : Color(red: 0.21, green: 0.235, blue: 0.275)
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
        case .dot, .note, .shots, .todo:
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
                    Detail(kind: kind).stroke(style: StrokeStyle(lineWidth: selected ? 1.95 : 1.65,
                                                                 lineCap: .round, lineJoin: .round))
                }
            }
        default:
            WorkbenchGlyph(kind, size: 23, selected: selected, fallback: fallback)
        }
    }

    private struct Outline: Shape {
        let kind: WorkbenchGlyph.Kind?
        func path(in rect: CGRect) -> Path {
            var p = Path()
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            switch kind {
            case .note:
                p.move(to: at(8, 3))
                p.addLine(to: at(16, 3))
                p.addCurve(to: at(20, 7), control1: at(19, 3), control2: at(20, 4))
                p.addLine(to: at(20, 14))
                p.addQuadCurve(to: at(19, 16.5), control: at(20, 15.5))
                p.addLine(to: at(15.5, 20))
                p.addQuadCurve(to: at(13, 21), control: at(14.5, 21))
                p.addLine(to: at(8, 21))
                p.addCurve(to: at(4, 17), control1: at(5, 21), control2: at(4, 20))
                p.addLine(to: at(4, 7))
                p.addCurve(to: at(8, 3), control1: at(4, 4), control2: at(5, 3))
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
            case .todo: p.addEllipse(in: CGRect(x: 3, y: 3, width: 18, height: 18))
            default: break
            }
            p.closeSubpath()
            return p
        }
    }

    private struct Detail: Shape {
        let kind: WorkbenchGlyph.Kind?
        func path(in rect: CGRect) -> Path {
            var p = Path()
            switch kind {
            case .note:
                p.move(to: CGPoint(x: 8, y: 8))
                p.addLine(to: CGPoint(x: 16, y: 8))
                p.move(to: CGPoint(x: 8, y: 12))
                p.addLine(to: CGPoint(x: 13, y: 12))
                p.move(to: CGPoint(x: 14, y: 20.5))
                p.addLine(to: CGPoint(x: 14, y: 17.5))
                p.addQuadCurve(to: CGPoint(x: 16.5, y: 15), control: CGPoint(x: 14, y: 15))
                p.addLine(to: CGPoint(x: 19.5, y: 15))
            case .shots: p.addEllipse(in: CGRect(x: 8, y: 9, width: 8, height: 8))
            case .todo:
                p.move(to: CGPoint(x: 8, y: 12))
                p.addLine(to: CGPoint(x: 10.8, y: 14.8))
                p.addLine(to: CGPoint(x: 16.4, y: 9))
            default: break
            }
            return p
        }
    }
}
#endif
