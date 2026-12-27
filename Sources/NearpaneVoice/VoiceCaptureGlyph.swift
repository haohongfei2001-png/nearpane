import SwiftUI
import SaytileVoiceUI

/// The button shape is shared by the sidebar and the fullscreen tool.
/// Every bar height comes from the current measured voice level.
struct VoiceCaptureGlyph: View {
    let presentation: PanelCapturePresentation
    // The mature Saytile panel renders its 28 × 24 design glyph at 0.68.
    // Its hit target remains 54 × 26; a small glyph is not a small button.
    var width: Double = 28 * Double(VoiceControlMetrics.glyphScale)
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        // Keep Saytile’s glyph throughout startup and recovery. The action and
        // recording status are available to VoiceOver without a second label.
        let state: VoicePanelState = switch presentation.state {
        case .paused: .paused
        case .standby: .standby
        case .recognizing: .recognizing
        }
        SaytileVoiceUI.VoiceCaptureGlyph(
            presentation: VoicePanelCapture(state: state, level: presentation.liveVoiceLevel,
                                            actionLabel: "", accessibilityValue: ""),
            scale: width / 28)
        .foregroundStyle(ink)
    }

    private var ink: AnyShapeStyle {
        if contrast == .increased { return AnyShapeStyle(Color.primary) }
        return AnyShapeStyle(.tint)
    }
}
