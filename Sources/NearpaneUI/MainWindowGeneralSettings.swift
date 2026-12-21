import AppKit
import ApplicationServices
import NearpaneCore
import ServiceManagement
import SwiftUI

private typealias ViewState<Value> = State<Value>

struct MainWindowGeneralSettings: View {
    let host: HostSession
    let menuVisibilityChanged: (Bool) -> Void
    let permissions: ProductPermissions?
    @ViewState private var loginStatus: SMAppService.Status?
    @ViewState private var loginRefresh = 0
    @ViewState private var loginChanging = false
    @ViewState private var loginIssue: String?

    var body: some View {
        Form {
            Section("启动") {
                Toggle("登录时打开 Nearpane", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { updateLogin($0) }))
                    .disabled(loginChanging || loginStatus == nil)
                    .accessibilityIdentifier("settings-login-item")
                if loginStatus == .requiresApproval {
                    Button("在系统设置中允许…") {
                        guard let permissions else { SMAppService.openSystemSettingsLoginItems(); return }
                        permissions.openRelatedSystemSettings {
                            SMAppService.openSystemSettingsLoginItems()
                            // This API has no result. Only an observed activation
                            // of System Settings can actually withdraw the panel.
                            return true
                        }
                    }
                    .accessibilityIdentifier("settings-login-item-approval")
                }
                if let loginIssue { Text(loginIssue).font(.caption).foregroundStyle(.secondary) }
            }
            Section("按钮板") {
                Toggle("显示 dot 按钮", isOn: Binding(get: { host.configuration.showsDotShortcut }, set: { visible in
                    Task { await host.setShowsDotShortcut(visible) }
                }))
                .accessibilityIdentifier("settings-dot-shortcut")
                if host.configuration.showsDotShortcut {
                    Picker("桌面端不可用时", selection: Binding(get: { host.configuration.dotUsesDefaultBrowser }, set: { browser in
                        Task { await host.setDotUsesDefaultBrowser(browser) }
                    })) {
                        Text("使用默认浏览器").tag(true)
                        Text("在 Nearpane 内打开").tag(false)
                    }
                    .accessibilityIdentifier("settings-dot-web-destination")
                    Text(host.configuration.dotUsesDefaultBrowser
                        ? "优先使用桌面端。网页版沿用默认浏览器的登录状态。"
                        : "优先使用桌面端。内嵌网页需单独登录，也可改用已登录的默认浏览器。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("菜单栏") {
                Toggle("显示 Nearpane 图标", isOn: Binding(get: { host.configuration.showsMenuBarIcon }, set: { visible in
                    Task { if await host.setShowsMenuBarIcon(visible) { menuVisibilityChanged(host.configuration.showsMenuBarIcon) } }
                })).accessibilityIdentifier("settings-menu-bar-icon")
                if !host.configuration.showsMenuBarIcon {
                    Button("退出 Nearpane") { NSApp.terminate(nil) }
                        .accessibilityIdentifier("settings-quit-nearpane")
                }
            }
        }
        .formStyle(.grouped).toggleStyle(.switch).controlSize(.small)
        .task(id: loginRefresh) {
            guard !loginChanging else { return }
            let status = await Self.readLoginStatus()
            guard !Task.isCancelled, !loginChanging else { return }
            loginStatus = status
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginRefresh &+= 1
        }
    }

    private func updateLogin(_ enabled: Bool) {
        guard !loginChanging else { return }
        loginChanging = true
        loginRefresh &+= 1
        loginIssue = nil
        Task { @MainActor in
            do {
                if enabled { try await Task.detached(priority: .userInitiated) { try SMAppService.mainApp.register() }.value }
                else { try await SMAppService.mainApp.unregister() }
            } catch { loginIssue = "未能更改登录启动，请重试。" }
            loginStatus = await Self.readLoginStatus()
            loginChanging = false
        }
    }

    private static func readLoginStatus() async -> SMAppService.Status {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: SMAppService.mainApp.status)
            }
        }
    }
}

/// The behavior belongs to Sidebar; authorization belongs to Permissions.
struct PublicBoundarySettings: View {
    let boundary: PublicBoundaryAvoidance
    var includesFullscreenAccess = false
    var showsBehaviorToggle = true
    var openPermissions: (() -> Void)? = nil
    var minimizeSidebar: (() -> Void)? = nil

    var body: some View {
        Section("窗口") {
            if showsBehaviorToggle {
                Toggle("让其他窗口避开侧栏", isOn: Binding(get: { boundary.enabled }, set: { boundary.setEnabled($0) }))
                    .accessibilityIdentifier("settings-public-boundary-enabled")
            }
            if let issue = boundary.settingsIssue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-public-boundary-save-issue")
            }
            if boundary.enabled && boundary.needsPermission {
                HStack {
                    Text("需要辅助功能权限").foregroundStyle(.secondary)
                    Spacer()
                    if let openPermissions {
                        Button("查看权限…", action: openPermissions)
                            .accessibilityIdentifier("settings-public-boundary-authorize")
                    } else {
                        Button("打开系统设置…") { boundary.openPermissionSettings() }
                    }
                }
            }
            if let issue = boundary.actionableAdjustmentIssue {
                VStack(alignment: .leading, spacing: 6) {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-public-boundary-adjustment-issue")
                    HStack {
                        if let minimizeSidebar {
                            Button("收起侧栏", action: minimizeSidebar)
                                .help("保留侧栏宽度与资料，让普通窗口有更多空间。")
                                .accessibilityIdentifier("settings-public-boundary-minimize")
                        }
                        Button("重试避让") { Task { await boundary.retryAdjustments() } }
                            .accessibilityIdentifier("settings-public-boundary-retry")
                    }
                }
            }
            if boundary.pendingRecoveryCount > 0 && (boundary.recoveringAfterQuit || !boundary.enabled) {
                Text("还有 \(boundary.pendingRecoveryCount) 个窗口等待恢复。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
