import NearpaneCore
import AppKit
import ApplicationServices
import SwiftUI

private typealias ViewState<Value> = State<Value>

struct FullscreenToolPreferencesView: View {
    let host: HostSession, display: String
    var openPermissions: (() -> Void)? = nil
    @ViewState private var accessibilityTrusted = AXIsProcessTrusted()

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
            if (host.configuration.displays[display]?.fullscreenTools ?? .init()).enabled && !accessibilityTrusted {
                Text("精简侧栏尚未就绪：需要辅助功能权限以识别原生全屏。音乐播放与截图收录仍可使用。")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("np.fullscreen.permission-needed")
                if let openPermissions {
                    Button("查看辅助功能权限…", action: openPermissions)
                        .accessibilityIdentifier("np.fullscreen.open-permissions")
                }
            } else if let status = host.fullscreenStatus[display] {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { accessibilityTrusted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = AXIsProcessTrusted()
        }
    }
}
