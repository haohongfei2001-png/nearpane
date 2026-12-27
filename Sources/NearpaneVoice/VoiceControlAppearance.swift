import AppKit
import SwiftUI
import SaytileVoiceUI
import NearpaneCore

private typealias ViewState<T> = State<T>

/// Read the mature Saytile footprint from the pinned shared UI. These are
/// desktop points, not a zoom factor applied to the entire voice panel.
enum VoiceControlMetrics {
    private static var reference: VoicePanelMetrics { VoicePanelMetrics(width: WorkbenchVisualPolicy.panelWidth) }
    private static let panel = VoicePanelLayout(size: CGSize(width: WorkbenchVisualPolicy.panelWidth,
                                                             height: WorkbenchVisualPolicy.panelHeight), inRail: false)
    static var transcriptLineHeight: CGFloat { ReferencePanelStyle.lineHeight * reference.typeScale }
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
    static var transcriptLeading: CGFloat { panel.transcriptFrame.minX + 2 }
    static var transcriptTrailing: CGFloat { panel.cardFrame.maxX - panel.transcriptFrame.maxX + 2 }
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

/// The shared Saytile bezel and pressed state. Keep the system accessibility
/// overrides on the host without introducing a second control design.
struct VoiceCaptureStyle: ButtonStyle {
    @ViewState private var hovered = false
    @Environment(\.isFocused) private var focused
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let strong = focused || contrast == .increased
        configuration.label
            .background { VoiceControlBackground(copy: false) }
            .overlay {
                Capsule().strokeBorder(Color.gray.opacity(strong ? 0.65 : hovered ? 0.24 : 0),
                                       lineWidth: strong ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .opacity(configuration.isPressed ? 0.62 : 1)
            .onHover { hovered = $0 }
    }
}

struct VoiceControlBackground: View {
    let copy: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ReferenceControlSurface(copy: copy, scale: VoiceControlMetrics.glyphScale)
            .background {
                if opaque {
                    RoundedRectangle(cornerRadius: copy ? 13 * VoiceControlMetrics.glyphScale
                                     : VoiceControlMetrics.captureCornerRadius, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
