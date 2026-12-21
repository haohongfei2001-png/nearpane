import NearpaneCore
import SwiftUI

struct FullscreenToolPreferencesView: View {
    let host: HostSession, display: String
    var openPermissions: (() -> Void)? = nil
    var permissions: ProductPermissions? = nil

    private var enabled: Binding<Bool> {
        Binding(get: {
            (host.configuration.displays[display] ?? DisplaySettings()).fullscreenTools.enabled
        }, set: { value in
            Task { await host.updateDisplaySettings(id: display) { $0.fullscreenTools.setEnabledByUser(value) } }
        })
    }

    var body: some View {
        Section("全屏时") {
            Toggle("显示纵向按钮板", isOn: enabled)
                .toggleStyle(.switch).accessibilityIdentifier("np.fullscreen.enabled")
            if enabled.wrappedValue {
                Text("沿图标周围或按键之间的空白上下拖动。Nearpane 会记住这块屏幕上的位置。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if host.configuration.displays[display]?.fullscreenTools.verticalFraction != nil {
                    Button("恢复自动选位") {
                        let id = display
                        Task { await host.updateDisplaySettings(id: id) { $0.fullscreenTools.verticalFraction = nil } }
                    }
                    .accessibilityIdentifier("np.fullscreen.restore-position")
                }
            }
            if enabled.wrappedValue && permissions?.state(for: .accessibility).needsAuthorization == true {
                HStack {
                    Text("尚未允许辅助功能。按钮板会预留顶部和底部空间，允许后可尝试识别全屏应用的按钮并避开。").foregroundStyle(.secondary)
                        .accessibilityIdentifier("np.fullscreen.permission-needed")
                    Spacer()
                    if let openPermissions {
                        Button("查看权限…", action: openPermissions)
                            .accessibilityIdentifier("np.fullscreen.open-permissions")
                    }
                }
            }
        }
    }
}
