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
        return Task { @MainActor in
            if value != saved { await apply(value) }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("透明度").font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("透明度方式", selection: Binding(get: { saved.overallTransparency != nil }, set: { custom in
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
            if let transparency = saved.overallTransparency {
                Slider(value: Binding(get: { edit.draft?.overallTransparency ?? min(100, max(0, transparency)) },
                    set: { value in
                        var next = saved
                        next.overallTransparency = value
                        edit.change(next, preview: preview)
                    }), in: 0...100, step: 5,
                    onEditingChanged: { editing in
                        if editing { edit.begin() }
                        else { edit.commit(saved: saved, preview: preview, apply: apply) }
                    })
                    .accessibilityLabel("侧栏透明度").accessibilityIdentifier("glass-overall")
                HStack { Text("更清晰"); Spacer(); Text("更通透") }
                    .font(.caption).foregroundStyle(.secondary)
            }
            if reduced {
                Text("系统已开启「降低透明度」。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: withdrawal) { _, _ in edit.withdraw(preview: preview) }
        .onExitCommand { edit.withdraw(preview: preview) }
        .onDisappear { edit.withdraw(preview: preview) }
    }
}
