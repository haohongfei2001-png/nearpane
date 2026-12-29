import AppKit
import ApplicationServices
import NearpaneCore
import ServiceManagement
import SwiftUI

private typealias ViewState<Value> = State<Value>

extension HostSession {
    // Keep menu entries reachable without overwriting the user's idle preference.
    public var hasMenuTools: Bool {
        (configuration.showsDotShortcut && configuration.dotInStatusMenu) ||
            registry.preferences.contains {
                $0.enabled && $0.inStatusMenu && DualSurfacePolicy.hasButton($0.id)
            }
    }

    public var menuBarIconVisible: Bool { configuration.showsMenuBarIcon || hasMenuTools }
}

struct MainWindowGeneralSettings: View {
    let host: HostSession
    let menuVisibilityChanged: (Bool) -> Void
    let permissions: ProductPermissions?
    @ViewState private var loginStatus: SMAppService.Status?
    @ViewState private var loginRefresh = 0
    @ViewState private var loginChanging = false
    @ViewState private var loginIssue: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PreferenceSection("启动") {
                    PreferenceSwitch("登录时打开 Nearpane", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { updateLogin($0) }))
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
                        .padding(.bottom, 12)
                        .accessibilityIdentifier("settings-login-item-approval")
                    }
                    if let loginIssue { Text(loginIssue).font(.caption).foregroundStyle(.secondary).padding(.bottom, 12) }
                }
                PreferenceSection("菜单栏") {
                    PreferenceSwitch("在菜单栏显示 Nearpane 图标", isOn: Binding(get: { host.menuBarIconVisible }, set: { visible in
                        Task { if await host.setShowsMenuBarIcon(visible) { menuVisibilityChanged(host.menuBarIconVisible) } }
                    })).disabled(host.hasMenuTools).accessibilityIdentifier("settings-menu-bar-icon")
                    if !host.menuBarIconVisible {
                        Button("退出 Nearpane") { NSApp.terminate(nil) }
                            .padding(.bottom, 12)
                            .accessibilityIdentifier("settings-quit-nearpane")
                    }
                }
            }.padding(.horizontal, 24).padding(.top, 9).padding(.bottom, 24)
        }
        .font(.system(size: 14)).controlSize(.small)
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
        VStack(alignment: .leading, spacing: 6) {
            if showsBehaviorToggle {
                if boundary.spaceManagementEnabled {
                    Text("窗口避让由「空间管理」模块控制")
                        .frame(minHeight: 55)
                        .accessibilityIdentifier("settings-space-management-avoidance")
                } else {
                    PreferenceSwitch("让其他窗口避开侧栏", height: 55, isOn: Binding(get: { boundary.enabled }, set: { boundary.setEnabled($0) }))
                        .accessibilityIdentifier("settings-public-boundary-enabled")
                }
            }
            if let issue = boundary.settingsIssue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-public-boundary-save-issue")
                if boundary.needsDisableRetry {
                    Button("重试保存关闭设置") { boundary.retryDisableSave() }
                        .accessibilityIdentifier("settings-public-boundary-retry-disable")
                }
            }
            if boundary.effectiveAvoidanceEnabled && boundary.needsPermission {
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
        }
    }
}
