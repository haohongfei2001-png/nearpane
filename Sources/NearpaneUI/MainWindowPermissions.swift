import AppKit
import NearpaneCore
import SwiftUI
#if canImport(NearpaneTray)
import NearpaneTray
#endif

/// Presentation of the existing permission services. Opening this page never
/// asks for access, starts a module, or treats an unobserved grant as success.
struct MainWindowPermissions: View {
    let host: HostSession
    let domains: EmbeddedModules?
    private let access = WindowOverviewAccess.shared

    var body: some View {
        Form {
            Section("系统权限") {
                permissionRow(.focus, title: "辅助功能", purpose: "窗口避让与全屏侧栏", identifier: "settings-permission-accessibility")
                if screenshotInstalled {
                    permissionRow(.thumbnails, title: "屏幕录制", purpose: "截图", identifier: "settings-permission-screen-capture")
                }
            }
            #if canImport(NearpaneTray)
            if let tray = domains?.tray, screenshotInstalled {
                Section("浏览器") {
                    LabeledContent("自动化", value: tray.automationPermissionStatus)
                    if let notice = tray.attachmentAccessNotice {
                        Text(notice).font(.caption).foregroundStyle(.secondary)
                        if tray.active && tray.connected {
                            Menu("允许访问…") {
                                Button("Google Chrome") { Task { await tray.authorizeAttachments(in: .chrome) } }
                                Button("Microsoft Edge") { Task { await tray.authorizeAttachments(in: .edge) } }
                            }
                        }
                    }
                    Button("打开自动化设置…") { openAutomation() }
                        .accessibilityIdentifier("settings-browser-automation")
                }
            }
            #endif
            #if canImport(NearpaneLyricsModule)
            if let lyrics = domains?.lyrics,
               !host.isPublicRelease || domains?.installation?.isInstalled(BuiltinCatalog.lyrics) == true {
                HostLyricsPermissionSettings(lyrics: lyrics, model: lyrics.module.model)
            }
            #endif
        }.formStyle(.grouped).controlSize(.small)
        .refreshWindowPermissions()
        .task { await refreshBrowserAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshBrowserAccess() }
        }
    }

    private func refreshBrowserAccess() async {
        #if canImport(NearpaneTray)
        if screenshotInstalled { _ = await domains?.tray.refreshAttachmentAccess() }
        #endif
    }

    private var screenshotInstalled: Bool {
        !host.isPublicRelease || domains?.installation?.isInstalled(BuiltinCatalog.screenshots) == true
    }

    private func permissionRow(_ permission: WindowOverviewAccess.Permission, title: String, purpose: String, identifier: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(purpose).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let action = access.action(for: permission) {
                Button(action == .request ? "允许…" : "打开系统设置…") { access.perform(action, for: permission) }
            } else {
                Label("已允许", systemImage: "checkmark").foregroundStyle(.secondary)
            }
        }.accessibilityIdentifier(identifier)
    }

    private func openAutomation() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
