import SwiftUI
import NearpaneCore
import Observation

private typealias GlassState<Value> = State<Value>

/// An unsigned preview lives only for this gesture. A completed gesture drains
/// its one save, while an older save cannot withdraw a newer gesture's preview.
@Observable @MainActor
final class PanelGlassEditSession {
    private(set) var draft: PanelGlassSettings?
    private var editing = false
    private var generation: UInt64 = 0
    private var pendingSaves = 0

    func begin() {
        guard !editing else { return }
        editing = true
        generation &+= 1
        draft = nil
    }

    func change(_ value: PanelGlassSettings, preview: (PanelGlassSettings?) -> Void) {
        begin()
        draft = value
        preview(value)
    }

    @discardableResult
    func commit(saved: PanelGlassSettings, preview: @escaping (PanelGlassSettings?) -> Void,
                apply: @escaping @MainActor (PanelGlassSettings) async -> Void) -> Task<Void, Never>? {
        guard editing else { return nil }
        editing = false
        guard let value = draft else { preview(nil); return nil }
        let current = generation
        // The snapshot handed to the view can predate a previous release.
        // In that case the serialized store must compare against the latest value.
        let needsSave = pendingSaves > 0 || value != saved
        if needsSave { pendingSaves += 1 }
        return Task { @MainActor in
            if needsSave {
                await apply(value)
                pendingSaves -= 1
            }
            guard generation == current else { return }
            draft = nil
            preview(nil)
        }
    }

    func withdraw(preview: (PanelGlassSettings?) -> Void) {
        generation &+= 1
        editing = false
        draft = nil
        preview(nil)
    }
}

/// One optical control for the whole sidebar. Layer balance and geometry are design tokens.
struct PanelGlassEditor: View {
    let saved: PanelGlassSettings
    var withdrawal: UInt64 = 0
    let preview: (PanelGlassSettings?) -> Void
    let apply: @MainActor (PanelGlassSettings) async -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @GlassState private var edit = PanelGlassEditSession()
    @GlassState private var tracking = false
    @Environment(\.paneAppearance) private var appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("透明度").font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("透明度方式", selection: Binding(get: { (edit.draft ?? saved).overallTransparency != nil }, set: { custom in
                    var next = PanelGlassSettings()
                    next.overallTransparency = custom ? 24 : nil
                    edit.change(next, preview: preview)
                    edit.commit(saved: saved, preview: preview, apply: apply)
                })) {
                    Text("默认").tag(false)
                    Text("自定").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("glass-mode")
            }
            HStack(spacing: 14) {
                NativePreferenceSlider(label: "面板透明度", identifier: "glass-overall",
                    value: Binding(get: { (edit.draft ?? saved).overallTransparency ?? 24 },
                    set: { value in
                        var next = saved
                        next.overallTransparency = value.rounded()
                        edit.change(next, preview: preview)
                        if !tracking { edit.commit(saved: saved, preview: preview, apply: apply) }
                    }), range: 0...100) { editing in
                        tracking = editing
                        if editing { edit.begin() }
                        else { edit.commit(saved: saved, preview: preview, apply: apply) }
                    }
                Text("\(Int(((edit.draft ?? saved).overallTransparency ?? 24).rounded()))%")
                    .monospacedDigit().frame(width: 58, height: 26)
                    .background(.primary.opacity(0.04), in: .rect(cornerRadius: 8))
            }
            .disabled(reduced || appearance.opaque)
        }
        .onChange(of: withdrawal) { _, _ in edit.withdraw(preview: preview) }
        .onExitCommand { tracking = false; edit.withdraw(preview: preview) }
        .onDisappear { tracking = false; edit.withdraw(preview: preview) }
    }
}
