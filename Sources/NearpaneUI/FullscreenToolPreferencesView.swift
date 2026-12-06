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
            var latest = host.configuration.displays[display] ?? DisplaySettings()
            latest.fullscreenTools.setEnabledByUser(value)
            host.setDisplaySettings(latest, id: display)
        })
    }

    var body: some View {
        Section("全屏时") {
            Toggle("显示小竖栏", isOn: enabled)
                .toggleStyle(.switch).accessibilityIdentifier("np.fullscreen.enabled")
            if enabled.wrappedValue && permissions?.state(for: .accessibility).needsAuthorization == true {
                HStack {
                    Text("需要辅助功能权限").foregroundStyle(.secondary)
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
