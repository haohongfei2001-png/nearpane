import NearpaneCore
import SwiftUI

struct FullscreenToolPreferencesView: View {
    let host: HostSession, display: String

    private func preference<T>(_ key: WritableKeyPath<FullscreenToolSettings, T>) -> Binding<T> {
        Binding(get: {
            (host.configuration.displays[display] ?? DisplaySettings()).fullscreenTools[keyPath: key]
        }, set: { value in
            var latest = host.configuration.displays[display] ?? DisplaySettings()
            latest.fullscreenTools[keyPath: key] = value
            host.setDisplaySettings(latest, id: display)
        })
    }

    var body: some View {
        Section("原生全屏") {
            Toggle("在全屏中显示精简侧栏", isOn: preference(\.enabled))
                .accessibilityIdentifier("np.fullscreen.enabled")
            Text("精简侧栏贴在同一屏幕边缘。点击图标展开原来的工具板，再次收起时保留截图和音乐状态；全屏时不显示 Spaces，也不预留桌面空间。")
                .font(.caption).foregroundStyle(.secondary)
            if let status = host.fullscreenStatus[display] {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
