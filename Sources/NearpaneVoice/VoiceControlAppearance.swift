import AppKit
import SwiftUI
import SaytileVoiceUI
import NearpaneCore

private typealias ViewState<T> = State<T>

/// Read the mature Saytile footprint from the pinned shared UI. These are
/// desktop points, not a zoom factor applied to the entire voice panel.
enum VoiceControlMetrics {
    private static var reference: VoicePanelMetrics { VoicePanelMetrics(width: 240) }
    static var captureSize: CGSize { CGSize(width: reference.voiceWidth, height: reference.controlHeight) }
    static var copySize: CGSize { CGSize(width: reference.copyWidth, height: reference.controlHeight) }
    static var glyphScale: CGFloat { reference.scale }
    static var copyMarkSize: CGFloat { reference.copyMarkSize }
    static var copyStroke: CGFloat { 1.65 * reference.scale }
    static var captureCornerRadius: CGFloat { ReferencePanelStyle.controlHeight / 2 * reference.scale }
    static var leading: CGFloat { reference.footerLeading }
    static var trailing: CGFloat { ReferencePanelStyle.footerTrailing * reference.scale }
    static var bottom: CGFloat { reference.footerBottom }
    static var top: CGFloat { reference.topPadding }
    // Saytile's reader adds its own NSTextView inset inside the text frame.
    // Nearpane's transcript rows have zero native inset, so the expanded
    // surface supplies the same breathing room without moving the footer.
    static var transcriptTop: CGFloat { reference.topPadding + 6 * reference.typeScale }
    static var transcriptSide: CGFloat { ReferencePanelStyle.textInset * reference.scale }
}

/// Saytile's overlap-aware copy outline. The shared target keeps this one shape
/// internal, so its small drawing is retained here; recording and waveform
/// behavior continue to use the shared domain and public glyph unchanged.
struct VoiceCopyMark: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let scale = side / 16
        let origin = CGPoint(x: rect.midX - side / 2, y: rect.midY - side / 2)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        var path = Path()
        path.move(to: point(5.5, 10.5))
        path.addLine(to: point(2.5, 10.5))
        path.addQuadCurve(to: point(1, 9), control: point(1, 10.5))
        path.addLine(to: point(1, 2.5))
        path.addQuadCurve(to: point(2.5, 1), control: point(1, 1))
        path.addLine(to: point(9, 1))
        path.addQuadCurve(to: point(10.5, 2.5), control: point(10.5, 1))
        path.addLine(to: point(10.5, 5.5))
        path.addRoundedRect(in: CGRect(origin: point(5.5, 5.5), size: CGSize(width: 9.5 * scale, height: 9.5 * scale)),
                            cornerSize: CGSize(width: 1.7 * scale, height: 1.7 * scale))
        return path
    }
}

/// A small neutral glass bezel with the highlight and lower shadow of the
/// existing Saytile control. Hover/press change contrast, never its footprint.
struct VoiceGlassControlStyle: ButtonStyle {
    let copy: Bool
    var bound = false
    @ViewState private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        let increased = contrast == .increased
        let shape = RoundedRectangle(cornerRadius: copy ? 13 * VoiceControlMetrics.glyphScale
                                                       : VoiceControlMetrics.captureCornerRadius, style: .continuous)
        let top = dark ? 0.115 : (copy ? 0.65 : 0.58)
        let bottom = dark ? 0.08 : (copy ? 0.36 : 0.29)
        let pressed = configuration.isPressed && enabled
        configuration.label
            .foregroundStyle(Color(nsColor: copy ? SidebarTextColor.secondary : SidebarTextColor.primary))
            .background {
                Group {
                    if opaque {
                        shape.fill(Color(nsColor: .controlBackgroundColor))
                    } else {
                        shape.fill(LinearGradient(colors: [.white.opacity(top), .white.opacity(bottom)],
                                                  startPoint: .top, endPoint: .bottom))
                    }
                }
                .overlay {
                    shape.fill(pressed ? .black.opacity(dark ? 0.14 : 0.055)
                                       : .white.opacity(hovered && enabled ? (dark ? 0.045 : 0.12) : 0))
                }
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 0.65),
                                                               .white.opacity(dark ? 0.04 : 0.22)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 0.7)
                }
                // Depth belongs to the bezel, not the copy outline or waveform.
                // Pressing settles this small surface without dimming its mark.
                .shadow(color: .black.opacity(dark ? 0.10 : 0.05),
                        radius: pressed ? 0.5 : 1.4, x: 0, y: pressed ? 0.25 : 0.8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .overlay {
                shape.strokeBorder(bound && !increased && !focused ? Color.accentColor :
                                    Color.primary.opacity(focused ? 0.65 : increased || bound ? 0.65 : 0.055),
                                   lineWidth: bound || focused ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .opacity(enabled ? 1 : 0.46)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: pressed)
            .onHover { hovered = $0 }
    }
}
