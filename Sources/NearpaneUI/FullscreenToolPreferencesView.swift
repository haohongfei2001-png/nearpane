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
            if enabled.wrappedValue && permissions?.state(for: .accessibility).needsAuthorization == true {
                HStack {
                    Text("尚未允许辅助功能。只能尝试在当前焦点屏幕显示按钮板，允许后可逐屏识别全屏窗口。").foregroundStyle(.secondary)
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
