import AppKit
import ApplicationServices
import NearpaneCore
import ServiceManagement
import SwiftUI

private typealias ViewState<Value> = State<Value>

// Keep one semantic control with the same binding and disabled state
// as the switch's pointer and keyboard actions.
struct GeneralSwitch: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { if enabled { isOn.toggle() } }
        }
            .toggleStyle(.switch)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(title))
            .accessibilityAction { if enabled { isOn.toggle() } }
    }
}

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
                section("启动") {
                    GeneralSwitch("登录时打开 Nearpane", isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { updateLogin($0) }))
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
                section("菜单栏与按钮板") {
                    GeneralSwitch("在菜单栏显示 Nearpane 图标", isOn: Binding(get: { host.menuBarIconVisible }, set: { visible in
                        Task { if await host.setShowsMenuBarIcon(visible) { menuVisibilityChanged(host.menuBarIconVisible) } }
                    })).disabled(host.hasMenuTools).accessibilityIdentifier("settings-menu-bar-icon")
                    if !host.menuBarIconVisible {
                        Button("退出 Nearpane") { NSApp.terminate(nil) }
                            .padding(.bottom, 12)
                            .accessibilityIdentifier("settings-quit-nearpane")
                    }
                    Divider()
                    GeneralSwitch("显示 dot", isOn: Binding(get: { host.configuration.showsDotShortcut }, set: { visible in
                        Task { await host.setShowsDotShortcut(visible) }
                    }))
                    .accessibilityIdentifier("settings-dot-shortcut")
                    if host.configuration.showsDotShortcut {
                        Divider()
                        HStack {
                            Text("dot 入口").accessibilityHidden(true)
                            Spacer()
                            Picker("dot 入口", selection: Binding(get: { host.configuration.dotInStatusMenu }, set: { inMenu in
                                Task { await host.setDotInStatusMenu(inMenu) }
                            })) {
                                Text("按钮板").tag(false)
                                Text("状态栏菜单").tag(true)
                            }
                            .labelsHidden().pickerStyle(.menu).fixedSize()
                            .accessibilityIdentifier("settings-dot-entry")
                        }.frame(minHeight: 52)
                    }
                }
                if host.usage.available {
                    VStack(alignment: .leading, spacing: 9) {
                        section("隐私") {
                            GeneralSwitch("分享使用统计", isOn: Binding(get: { host.usage.enabled },
                                set: { host.usage.setEnabled($0) }))
                                .accessibilityIdentifier("settings-share-usage")
                        }
                        Text("自愿参与。按北京时间每天最多尝试发送一次随机标识、参与日期、版本及最近 7 天的运行日期和功能使用标记。不会发送笔记、截图、曲名或对话内容。服务器保留明细 90 天。关闭即停止发送并清除本机标识和使用记录，仅保留下次允许发送的日期。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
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

    private func section<Rows: View>(_ title: LocalizedStringKey, @ViewBuilder rows: () -> Rows) -> some View {
        let content = rows()
        return VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .padding(.leading, 4).accessibilityAddTraits(.isHeader)
            PreferenceGroup { content }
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
                    PlacementSwitch("让其他窗口避开侧栏", isOn: Binding(get: { boundary.enabled }, set: { boundary.setEnabled($0) }))
                        .frame(minHeight: 55)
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
