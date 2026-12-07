import SwiftUI
import NearpaneCore

private typealias GlassState<Value> = State<Value>

/// One optical control for the whole sidebar. Layer balance and geometry are design tokens.
struct PanelGlassEditor: View {
    let saved: PanelGlassSettings
    let apply: (PanelGlassSettings) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @GlassState private var draftTransparency: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("透明度").font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("透明度方式", selection: Binding(get: { saved.overallTransparency != nil }, set: { custom in
                    var next = PanelGlassSettings()
                    next.overallTransparency = custom ? 24 : nil
                    apply(next)
                })) {
                    Text("默认").tag(false)
                    Text("自定").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("glass-mode")
            }
            if let transparency = saved.overallTransparency {
                Slider(value: Binding(get: { draftTransparency ?? min(100, max(0, transparency)) },
                    set: { draftTransparency = $0 }), in: 0...100, step: 5,
                    onEditingChanged: { editing in
                        guard !editing else { draftTransparency = transparency; return }
                        let value = draftTransparency ?? transparency
                        draftTransparency = nil
                        var next = PanelGlassSettings()
                        next.overallTransparency = value
                        apply(next)
                    })
                    .accessibilityLabel("侧栏透明度").accessibilityIdentifier("glass-overall")
                HStack { Text("更清晰"); Spacer(); Text("更通透") }
                    .font(.caption).foregroundStyle(.secondary)
            }
            if reduced {
                Text("系统已开启「降低透明度」。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
