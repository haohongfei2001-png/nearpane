import Foundation
import NearpaneCore
import Observation
import SwiftUI

/// Shared by every management entry in one profile. A Spaces off switch commits
/// only after the existing reversible group-edit barrier proves windows returned.
/// Shutdown's terminal ownership latch is deliberately not used for this action.
@MainActor @Observable
final class ModuleSwitchCoordinator {
    typealias PrepareSpaces = @MainActor (@escaping @MainActor () -> Bool) async throws -> Void
    private(set) var changing = Set<String>()
    // Keep the affected card in its original section while the runtime
    // drains. This never changes whether the module can actually run.
    private(set) var removalOrigins = [String: ModuleManagementSection]()
    private(set) var issues = [String: String]()
    @ObservationIgnored private let navigation: NativeSidebarNavigation
    @ObservationIgnored private let prepareSpacesOverride: PrepareSpaces?
    @ObservationIgnored private var request: UUID?
    @ObservationIgnored private var completionWatch: Task<Void, Never>?
    private static let unsavedPreferenceMessage = "模块状态已更改，但设置尚未保存。请检查资料目录。"

    static let protectedMessage = "主设置只读，无法启用或卸载模块。请检查资料目录，并用兼容版本重新打开 Nearpane。"

    func canSetEnabled(_ enabled: Bool, host: HostSession) -> Bool {
        // HostSession still permits a public profile to stop a running
        // module for safety, even when the configuration cannot be saved.
        !host.configurationProtected || (host.isPublicRelease && !enabled)
    }

    func visibleIssue(_ id: String, host: HostSession) -> String? {
        if id == DualSurfacePolicy.dot, host.dotDisablePending {
            return "本次已停用 Dot。设置未保存，重启后可能重新开启。"
        }
        let issue = issues[id]
        if issue == Self.unsavedPreferenceMessage,
           host.registry.preferences.first(where: { $0.id == id }) == host.configuration.modules.first(where: { $0.id == id }) {
            return nil // A later full configuration save also saved this module.
        }
        return issue
    }

    init(navigation: NativeSidebarNavigation = .shared, prepareSpaces: PrepareSpaces? = nil) {
        self.navigation = navigation
        prepareSpacesOverride = prepareSpaces
    }

    func setDotPlacement(_ inMenu: Bool, host: HostSession) async {
        let id = DualSurfacePolicy.dot
        guard host.configuration.showsDotShortcut, !host.configurationProtected,
              changing.insert(id).inserted else { return }
        defer { changing.remove(id) }
        issues[id] = await host.setDotInStatusMenu(inMenu) ? nil : "未能保存 Dot 入口位置，已保留原位置。"
    }

    func setEnabled(_ id: String, _ enabled: Bool, host: HostSession, modules: EmbeddedModules?) async {
        guard !changing.contains(id) else { return }
        guard canSetEnabled(enabled, host: host) else {
            issues[id] = Self.protectedMessage
            return
        }
        issues[id] = nil
        if id == DualSurfacePolicy.dot {
            changing.insert(id)
            defer { changing.remove(id) }
            if !(await host.setShowsDotShortcut(enabled)) {
                if !host.dotDisablePending {
                    issues[id] = host.configurationProtected ? Self.protectedMessage : "未能保存 Dot 设置，已保留原选择。"
                }
            }
            return
        }
        if enabled, PublicReleasePreset.moduleIDs.contains(id),
           let installation = modules?.installation, !installation.isInstalled(id) {
            issues[id] = "请先安装模块。"
            return
        }
        if [BuiltinCatalog.memo, BuiltinCatalog.tasks].contains(id), !enabled {
            // These modules only stop presenting their host-owned document. They
            // do not release it, so an unrelated failed save must not veto the
            // other board's switch. Actual shutdown still drains and checks it.
            NotebookTextEditor.finishMarkedText(matching: { identifier in
                id == BuiltinCatalog.tasks ? identifier.hasPrefix("task-board") :
                    identifier == "quick-notes-editor" || identifier == "notebook-editor-document"
            })
        }
        let stage = modules?.windowPreviews.currentDesktop?.stageEngine
        guard id == BuiltinCatalog.desktop, !enabled, stage != nil || prepareSpacesOverride != nil else {
            await apply(id, enabled, host: host, modules: modules)
            return
        }
        guard host.isRunning, host.registry.preferences.contains(where: { $0.id == id && $0.enabled }) else { return }
        guard navigation.dispatchAvailable else {
            issues[id] = "请回到普通桌面后重试停用，已隐藏的窗口需要先返回。"
            return
        }
        let operation = UUID()
        request = operation
        changing.insert(id)
        let prepareOverride = prepareSpacesOverride
        navigation.submit(selection: false, stage: true) { [weak self, weak host, weak modules] token in
            guard let self, let host, request == operation else { return }
            defer { finish(operation) }
            let current: @MainActor () -> Bool = { [weak self, weak host] in
                guard let self, let host else { return false }
                return request == operation && host.isRunning && navigation.isCurrent(token) &&
                    host.registry.preferences.contains { $0.id == id && $0.enabled }
            }
            do {
                guard current() else { throw StageSwitchError.interrupted }
                if let prepareOverride { try await prepareOverride(current) }
                else if let stage { try await stage.prepareForGroupEdit(current: current) }
                guard current() else { throw StageSwitchError.interrupted }
                // Keep this navigation operation open until its preference is durable.
                await apply(id, false, host: host, modules: modules)
            } catch {
                issues[id] = "尚未确认所有窗口已返回，空间调度保持启用。请稍后重试。"
            }
        }
        // The shared lane can discard a queued action when macOS takes over.
        // A skipped closure never runs its defer, so also observe lane completion.
        completionWatch?.cancel()
        completionWatch = Task { @MainActor [weak self] in
            guard let self else { return }
            while request == operation && navigation.isDispatching {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            guard request == operation else { return }
            issues[id] = "这次停用被其他窗口操作中断，空间调度保持启用。请重试。"
            finish(operation)
        }
    }

    func download(_ id: String, host: HostSession, modules: EmbeddedModules?) {
        guard PublicReleasePreset.moduleIDs.contains(id), let installation = modules?.installation,
              !changing.contains(id) else { return }
        changing.insert(id); issues[id] = nil
        Task { @MainActor [weak self, weak host, weak modules] in
            guard let self else { return }
            defer { changing.remove(id) }
            do {
                try await installation.install(id)
                if let host, host.registry.preferences.first(where: { $0.id == id })?.enabled == true {
                    await apply(id, true, host: host, modules: modules)
                }
                // Download alone must not summon runtime permissions. Restoring
                // an enabled module already goes through apply() above.
                modules?.permissions.scheduleRefresh()
                host?.presentationChanged?()
            } catch { issues[id] = error.localizedDescription }
        }
    }

    func remove(_ id: String, host: HostSession, modules: EmbeddedModules?) {
        guard PublicReleasePreset.moduleIDs.contains(id), let installation = modules?.installation,
              !changing.contains(id) else { return }
        guard !host.configurationProtected else {
            issues[id] = "当前设置只读，未删除模块。请先恢复设置。"
            return
        }
        let enabled = host.registry.preferences.contains { $0.id == id && $0.enabled }
        removalOrigins[id] = installation.isInstalled(id) ? (enabled ? .enabled : .disabled) : .available
        changing.insert(id); issues[id] = nil
        Task { @MainActor [weak self, weak host, weak modules] in
            guard let self else { return }
            defer { removalOrigins[id] = nil; changing.remove(id) }
            guard let host else { return }
            guard await host.handle(.setEnabled(id, false)) == .accepted, host.hasSavedModuleState(id, enabled: false) else {
                issues[id] = "尚未保存停用状态，请重试后删除。"; return
            }
            #if canImport(NearpaneTray)
            if id == BuiltinCatalog.screenshots { await modules?.tray.finishStopping() }
            #endif
            #if canImport(NearpaneLyricsModule)
            if id == BuiltinCatalog.lyrics { await modules?.lyrics?.finishStopping() }
            #endif
            // The profile may have stopped or been re-enabled while draining.
            guard host.hasSavedModuleState(id, enabled: false), host.registry.states[id] == .disabled else {
                issues[id] = "模块状态已变化，未删除模块。请重新确认。"; return
            }
            do { try await installation.remove(id); modules?.permissions.scheduleRefresh(); host.presentationChanged?() }
            catch { issues[id] = error.localizedDescription }
        }
    }

    private func finish(_ operation: UUID) {
        guard request == operation else { return }
        changing.remove(BuiltinCatalog.desktop)
        request = nil
    }

    private func apply(_ id: String, _ enabled: Bool, host: HostSession, modules: EmbeddedModules?) async {
        let result = await host.handle(.setEnabled(id, enabled))
        guard result != .rejected(.superseded) else { return }
        if result == .rejected(.configurationWriteFailed) {
            issues[id] = host.configurationProtected ? Self.protectedMessage : Self.unsavedPreferenceMessage
        } else if result != .accepted {
            issues[id] = "暂时无法更改模块状态，请稍后重试。"
        } else if host.configurationSaveFailed {
            issues[id] = Self.unsavedPreferenceMessage
        } else if id == BuiltinCatalog.desktop && !enabled {
            modules?.stopWindowContentPreview()
        }
        if result == .accepted, !host.configurationSaveFailed {
            modules?.permissions.scheduleRefresh()
            if host.registry.preferences.first(where: { $0.id == id })?.enabled == true {
                modules?.permissions.guide(moduleID: id)
            }
        }
    }
}

struct ModuleSwitchNotice: View {
    let switches: ModuleSwitchCoordinator
    let id: String
    let host: HostSession
    let modules: EmbeddedModules?

    // Installation controls already own their progress and error. Keep this
    // notice for domain stop/start failures, instead of displaying the same
    // download problem both beside the button and below the module row.
    private var installationOwnsNotice: Bool {
        guard let state = modules?.installation?.state(id) else { return false }
        switch state {
        case .downloading, .verifying: return true
        case .failed(let message): return switches.issues[id] == message
        default: return false
        }
    }

    var body: some View {
        if !installationOwnsNotice, switches.changing.contains(id) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(id == BuiltinCatalog.desktop ? "正在让已隐藏的窗口返回…" : "正在处理模块…").font(.caption).foregroundStyle(.secondary)
            }.accessibilityIdentifier("module-changing-" + id)
                .padding(.bottom, 12)
        } else if !installationOwnsNotice, let issue = switches.visibleIssue(id, host: host) {
            HStack(alignment: .top, spacing: 10) {
                Text(issue).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if id == BuiltinCatalog.desktop, switches.canSetEnabled(false, host: host),
                   host.registry.preferences.contains(where: { $0.id == id && $0.enabled }) {
                    Button("重试停用") { Task { await switches.setEnabled(id, false, host: host, modules: modules) } }
                        .controlSize(.small).fixedSize()
                }
            }.accessibilityIdentifier("module-switch-issue-" + id)
                .padding(.bottom, 12)
        }
    }
}
