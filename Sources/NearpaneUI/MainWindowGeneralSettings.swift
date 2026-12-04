import AppKit
import ApplicationServices
import NearpaneCore
import ServiceManagement
import SwiftUI

private typealias ViewState<Value> = State<Value>

struct MainWindowGeneralSettings: View {
    let host: HostSession
    var boundary: PublicBoundaryAvoidance? = nil
    let menuVisibilityChanged: (Bool) -> Void
    @ViewState private var loginStatus = SMAppService.mainApp.status
    @ViewState private var loginChanging = false
    @ViewState private var loginIssue: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("启动与访问").font(.system(size: 12, weight: .semibold))
                    Toggle("登录时打开 Nearpane", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { value in updateLogin(value) }))
                        .toggleStyle(.switch).controlSize(.small).disabled(loginChanging || loginStatus == .notFound)
                        .accessibilityIdentifier("settings-login-item")
                    if loginStatus == .requiresApproval {
                        Button("在系统设置中允许开机启动…") { SMAppService.openSystemSettingsLoginItems() }
                            .font(.callout)
                    } else if loginStatus == .notFound {
                        Text("此安装暂时无法注册开机启动。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let loginIssue { Text(loginIssue).font(.caption).foregroundStyle(.secondary) }
                    Divider().opacity(0.55)
                    Toggle("在菜单栏显示 Nearpane", isOn: Binding(get: { host.configuration.showsMenuBarIcon }, set: { visible in
                        if host.setShowsMenuBarIcon(visible) { menuVisibilityChanged(visible) }
                    })).toggleStyle(.switch).controlSize(.small)
                        .accessibilityIdentifier("settings-menu-bar-icon")
                    Text("双击「应用程序」中的 Nearpane，也会打开这个窗口。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("日常使用").font(.system(size: 12, weight: .semibold))
                    Text("侧栏呈现内容，主窗口管理模块、仓库与设置。模块关闭后，原有资料仍保留在仓库中。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(host.configuration.surfaceHidden ? "显示桌面侧栏" : "隐藏桌面侧栏") {
                        host.setSurfaceHidden(!host.configuration.surfaceHidden)
                    }.accessibilityIdentifier("settings-surface-visible")
                }
                if let boundary {
                    Divider().opacity(0.55)
                    PublicBoundarySettings(boundary: boundary)
                }
                if !host.configuration.showsMenuBarIcon {
                    Divider().opacity(0.55)
                    Button("退出 Nearpane") { NSApp.terminate(nil) }
                        .accessibilityIdentifier("settings-quit-nearpane")
                }
            }.padding(.horizontal, 28).padding(.bottom, 28)
        }
        .onAppear { loginStatus = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    private func updateLogin(_ enabled: Bool) {
        guard !loginChanging else { return }
        loginChanging = true
        loginIssue = nil
        Task { @MainActor in
            defer { loginChanging = false; loginStatus = SMAppService.mainApp.status }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch { loginIssue = error.localizedDescription }
        }
    }
}

struct PublicBoundarySettings: View {
    let boundary: PublicBoundaryAvoidance
    var includesFullscreenAccess = false
    var showsBehaviorToggle = true
    @ViewState private var accessibilityTrusted = AXIsProcessTrusted()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(includesFullscreenAccess ? "辅助功能与窗口避让" : "窗口避让").font(.system(size: 12, weight: .semibold))
            if showsBehaviorToggle {
                Toggle("为 Nearpane 留出桌面边缘", isOn: Binding(get: { boundary.enabled }, set: { value in boundary.setEnabled(value) }))
                    .toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("settings-public-boundary-enabled")
            }
            Text(includesFullscreenAccess
                ? "辅助功能权限用于窗口避让和识别原生全屏。精简侧栏只读取全屏状态，不移动全屏窗口；关闭避让功能仍可使用精简侧栏。音乐播放与截图收录本身不需要此权限。"
                : "需要辅助功能权限来调整普通窗口的位置与大小。关闭时会恢复 Nearpane 调整过且未被你另行移动的窗口。音乐和截图收录不需要这项权限。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(boundary.status).font(.callout).foregroundStyle(.secondary)
                .accessibilityIdentifier("settings-public-boundary-status")
            if boundary.needsPermission || (includesFullscreenAccess && !accessibilityTrusted) {
                HStack {
                    Button(includesFullscreenAccess ? "允许辅助功能…" : "允许调整窗口…") {
                        boundary.requestPermission()
                        accessibilityTrusted = AXIsProcessTrusted()
                    }
                        .accessibilityIdentifier("settings-public-boundary-authorize")
                    Button("打开辅助功能设置…") { boundary.openPermissionSettings() }
                }
                Text("允许后 Nearpane 会自动检查权限；若仍未生效，请重新打开 Nearpane。也可以暂不授权。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if boundary.pendingRecoveryCount > 0 && (boundary.recoveringAfterQuit || !boundary.enabled) {
                Text("还有 \(boundary.pendingRecoveryCount) 个窗口等待恢复，恢复记录已保留。请按上方状态处理后重试退出。")
                    .font(.callout)
            }
        }
        .onAppear { accessibilityTrusted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = AXIsProcessTrusted()
        }
    }
}
