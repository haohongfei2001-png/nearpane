import NearpaneCore
import SwiftUI
#if canImport(NearpaneVoice)
import NearpaneVoice

extension ProductPermissions {
    func microphoneSettings(open: @escaping @MainActor () -> Bool = VoiceMicrophoneSettings.openSystemPane)
        -> VoiceMicrophoneSettings {
        VoiceMicrophoneSettings { [weak self] in
            self?.openRelatedSystemSettings { open() } ?? false
        }
    }
}
#endif

/// The permanent page and the initial guide read the same live OS state. Page
/// entry prepares installed capabilities without starting one or asking for access.
struct MainWindowPermissions: View {
    let host: HostSession
    let domains: EmbeddedModules?
    let navigation: SettingsNavigation
    let canUseModule: (String) -> Bool

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if navigation.showsGettingStarted {
                        NearpaneGettingStarted(navigation: navigation, canUseModule: canUseModule)
                    }
                    if let permissions = domains?.permissions {
                        if permissions.requirements.isEmpty {
                            ProgressView("正在读取权限…").controlSize(.small).frame(minHeight: 52)
                        } else {
                            permissionSection("系统权限", permissions: permissions, requirements: permissions.requirements.filter {
                                switch $0.id { case .accessibility, .screenCapture: true; case .automation: false }
                            })
                            #if canImport(NearpaneVoice)
                            if host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.voice && $0.enabled }) {
                                PreferenceSection("语音板") {
                                    VoiceMicrophonePermission(settings: permissions.microphoneSettings())
                                        .frame(minHeight: 52).padding(.vertical, 2)
                                }
                            }
                            #endif
                            permissionSection("浏览器", permissions: permissions, requirements: permissions.requirements.filter {
                                guard case .automation(let bundle) = $0.id else { return false }
                                return bundle == "com.google.Chrome" || bundle == "com.microsoft.edgemac"
                            })
                            permissionSection("播放器", permissions: permissions, requirements: permissions.requirements.filter {
                                guard case .automation(let bundle) = $0.id else { return false }
                                return bundle == "com.apple.Music" || bundle == "com.spotify.client"
                            })
                        }
                    } else {
                        Text("权限状态暂时不可用").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 9).padding(.bottom, 24)
            }
            .font(.system(size: 14))
            .buttonBorderShape(.capsule).controlSize(.regular)
            .onChange(of: navigation.showsGettingStarted) { _, showing in
                if showing { scroll.scrollTo(NearpaneGettingStarted.scrollAnchor, anchor: .top) }
            }
        }
        // The help is an optional section of this retained permission page.
        // Re-identifying the scroll view on every toggle also runs its disappearance
        // handler, which dismisses the very help just requested and retires
        // the live permission read. Only the actual page/window lifecycle
        // owns that management source.
        .onAppear {
            guard let domains else { return }
            domains.permissions.setManagementRequirements { [weak domains, weak host] in
                guard let domains, let host, host.isRunning else { return [] }
                return domains.permissionManagementRequirements(host: host)
            }
        }
        .onDisappear {
            navigation.dismissGettingStarted()
            domains?.permissions.setManagementRequirements(nil)
        }
    }

    @ViewBuilder private func permissionSection(_ title: LocalizedStringKey, permissions: ProductPermissions,
                                                requirements: [ProductPermissionRequirement]) -> some View {
        if !requirements.isEmpty {
            PreferenceSection(title) {
                ForEach(requirements) { requirement in
                    if requirement.id != requirements.first?.id { Divider() }
                    permissionRow(requirement, permissions: permissions)
                        .padding(.vertical, 10).frame(minHeight: 56)
                }
            }
        }
    }

    private func permissionRow(_ requirement: ProductPermissionRequirement, permissions: ProductPermissions) -> some View {
        let state = permissions.state(for: requirement.id)
        let status = permissions.needsSettingsCheck(requirement.id) ? "尚未生效" : state.label
        let identifier = identifier(for: requirement.id)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(requirement.title)
                Text(requirement.purpose).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let issue = permissions.openingIssue(for: requirement.id) {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(identifier + "-open-issue")
                }
            }
            Spacer(minLength: 12)
            // Keep the status independently reachable at the same height
            // as its adjacent action, including when the label is very short.
            Text(status).font(.callout).foregroundStyle(.secondary).fixedSize()
                .frame(minHeight: 28).contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityLabel(requirement.title)
                .accessibilityValue(status)
                .accessibilityIdentifier(identifier)
            if permissions.requesting.contains(requirement.id) {
                ProgressView().controlSize(.small)
            } else if permissions.canOpenTargetApplication(for: requirement.id) {
                Button("打开应用") {
                    Task { await permissions.openTargetApplication(for: requirement.id) }
                }.accessibilityLabel("打开" + requirement.title.replacingOccurrences(of: " 自动化", with: ""))
                    .accessibilityIdentifier(identifier + "-open-application")
            } else if state.needsAuthorization {
                Button(permissions.authorizationActionTitle(for: requirement.id)) {
                    permissions.beginAuthorization(requirement.id)
                }
                .accessibilityLabel(requirement.title + "，" + permissions.authorizationActionTitle(for: requirement.id))
                .accessibilityIdentifier(identifier + "-action")
            } else if state == .unavailable {
                Button("重新检查") { Task { await permissions.refresh() } }
                    .accessibilityLabel("重新检查" + requirement.title)
                    .accessibilityIdentifier(identifier + "-refresh")
            } else if state == .granted {
                Button { permissions.openSystemSettings(for: requirement.id) } label: {
                    Image(systemName: "arrow.up.forward").font(.caption)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(PreferenceActionStyle()).foregroundStyle(.secondary)
                .help("在系统设置中查看" + requirement.title)
                .accessibilityLabel("在系统设置中查看" + requirement.title)
                .accessibilityIdentifier(identifier + "-settings")
            }
        }
    }

    private func identifier(for permission: ProductPermission) -> String {
        switch permission {
        case .accessibility: "settings-permission-accessibility"
        case .screenCapture: "settings-permission-screen-capture"
        case .automation(let bundle): "settings-permission-automation-" + bundle
        }
    }
}
