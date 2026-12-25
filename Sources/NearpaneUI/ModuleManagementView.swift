import NearpaneCore
import SwiftUI
import AppKit
#if canImport(NearpaneTray)
import NearpaneTray
#endif

private typealias ViewState<Value> = State<Value>

enum ModuleOrderMove {
    case up, down
    struct Destination: Equatable { let before: String? }

    func destination(for id: String, in ids: [String]) -> Destination? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        switch self {
        case .up:
            guard index > 0 else { return nil }
            return .init(before: ids[index - 1])
        case .down:
            guard index + 1 < ids.count else { return nil }
            return .init(before: index + 2 < ids.count ? ids[index + 2] : nil)
        }
    }
}

enum ModuleManagementSection: Hashable {
    case enabled, available, disabled

    static func order(publicRelease: Bool) -> [Self] {
        // Stable's camera is installed on demand. Put the working install entry
        // above optional tools without inserting a nonfunctional sidebar button.
        publicRelease ? [.enabled, .available, .disabled] : [.enabled, .disabled, .available]
    }
}

/// Management lives here, leaving the desktop surface entirely about its content.
struct ModuleManagementView: View {
    let host: HostSession
    let modules: EmbeddedModules?
    let switches: ModuleSwitchCoordinator
    let open: (String) -> Void
    let canOpen: (String) -> Bool
    var initialModuleID: String? = nil
    var prepareVoice: (() -> Void)? = nil
    @ViewState private var historyIDs = Set<String>()
    @ViewState private var history: ModuleManifest?

    private var historyCandidates: Set<String> {
        var ids = Set((disabled + available).map(\.id))
        #if canImport(NearpaneTray)
        if ids.contains(BuiltinCatalog.screenshots), modules?.tray.active == true {
            ids.remove(BuiltinCatalog.screenshots)
        }
        #endif
        return ids
    }

    private var buttons: [String] {
        enabled.map(\.id).filter(DualSurfacePolicy.hasButton)
    }

    var enabled: [ModuleManifest] { manifests(enabled: true) }
    var disabled: [ModuleManifest] { manifests(enabled: false) }
    var available: [ModuleManifest] {
        guard let installation = modules?.installation else { return [] }
        return host.registry.manifests.filter {
            PublicReleasePreset.moduleIDs.contains($0.id) && !installation.isInstalled($0.id)
        }
    }
    private func manifests(enabled: Bool) -> [ModuleManifest] {
        host.registry.preferences.filter {
            $0.enabled == enabled && (!PublicReleasePreset.moduleIDs.contains($0.id) ||
                (modules?.installation?.isInstalled($0.id) ?? true))
        }.compactMap { preference in
            host.registry.manifests.first { $0.id == preference.id }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            moduleList.onChange(of: initialModuleID, initial: true) { _, id in
                guard let id else { return }
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }


    @Environment(\.workbenchCompact) private var compact
    private var moduleList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let installation = modules?.installation {
                    if let issue = installation.catalogIssue {
                        Label(issue, systemImage: "exclamationmark.circle").font(.callout)
                    }
                }
                ForEach(ModuleManagementSection.order(publicRelease: host.isPublicRelease), id: \.self) { section in
                    switch section {
                    case .enabled:
                        VStack(alignment: .leading, spacing: 10) {
                            if !host.isPublicRelease || buttons.count > 1 {
                                sectionHeader("已启用", count: enabled.count, detail: nil, resetOrder: buttons.count > 1)
                            }
                            if enabled.isEmpty {
                                MainWindowEmptyState(symbol: "rectangle.righthalf.inset.filled", title: "选择你的第一个工具",
                                                     message: host.isPublicRelease ? "从下方启用需要的模块，侧栏会随内容自然展开。" : "从下方启用语音、截图或歌词，侧栏会随内容自然展开。")
                                    .frame(height: 134)
                            } else {
                                VStack(spacing: 0) {
                                    VStack(spacing: 2) {
                                        ForEach(enabled) { manifest in
                                            row(manifest, enabled: true, movable: buttons.count > 1 && buttons.contains(manifest.id))
                                        }
                                    }
                                    if buttons.count > 1 {
                                        Color.clear.frame(height: 12)
                                            .contentShape(Rectangle())
                                            .dropDestination(for: String.self) { ids, _ in
                                                guard let id = ids.first, buttons.contains(id), buttons.last != id else { return false }
                                                Task { await host.moveModule(id, before: nil) }
                                                return true // The drop is accepted; its save result remains asynchronous.
                                            }
                                            .accessibilityIdentifier("module-order-end")
                                    }
                                }
                            }
                        }
                    case .available:
                        if !available.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                sectionHeader("可安装", count: available.count, detail: nil)
                                VStack(spacing: 2) {
                                    ForEach(available) { manifest in row(manifest, enabled: false, movable: false) }
                                }
                            }
                        }
                    case .disabled:
                        if !disabled.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                sectionHeader("未启用", count: disabled.count, detail: nil)
                                VStack(spacing: 2) {
                                    ForEach(disabled) { manifest in row(manifest, enabled: false, movable: false) }
                                }
                            }
                        }
                    }
                }
            }.padding(.horizontal, compact ? 22 : 34).padding(.bottom, 28)
        }
        .scrollIndicators(.never)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("module-management")
        .task(id: historyCandidates) {
            guard let modules else { return }
            let available = await RetainedModuleHistory.available(in: modules, disabled: historyCandidates)
            if !Task.isCancelled { historyIDs = available }
        }
        .sheet(item: $history) { manifest in
            if let modules { RetainedModuleHistory(manifest: manifest, modules: modules) }
        }
    }

    private func sectionHeader(_ title: String, count: Int, detail: String?, resetOrder: Bool = false) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text("\(count)").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
            Spacer()
            if resetOrder {
                Button("恢复默认排列") { Task { await host.restoreDefaultModuleOrder() } }
                    .font(.system(size: 11)).buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("module-reset-order")
            }
            if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
        }.padding(.bottom, 2)
    }

    private func row(_ manifest: ModuleManifest, enabled: Bool, movable: Bool) -> some View {
        let preparation: (() -> Void)?
        #if canImport(NearpaneVoice)
        preparation = enabled && manifest.id == BuiltinCatalog.voice && modules?.voice.needsLocalSetup == true
            ? prepareVoice : nil
        #else
        preparation = nil
        #endif
        return VStack(alignment: .leading, spacing: 0) {
            ModuleManagementRow(host: host, modules: modules, switches: switches, manifest: manifest,
                enabled: enabled, movable: movable, open: open, canOpen: canOpen,
                openHistory: !enabled && historyIDs.contains(manifest.id) && historyCandidates.contains(manifest.id)
                    ? { history = manifest } : nil, prepareVoice: preparation)
            ModuleSwitchNotice(switches: switches, id: manifest.id, host: host, modules: modules)
        }
        .id(manifest.id)
    }
}

struct ModuleManagementRow: View {
    @Environment(\.panelGlass) private var glass
    @ViewState private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    let host: HostSession
    let modules: EmbeddedModules?
    let switches: ModuleSwitchCoordinator
    let manifest: ModuleManifest
    let enabled: Bool
    let movable: Bool
    let open: (String) -> Void
    let canOpen: (String) -> Bool
    let openHistory: (() -> Void)?
    var prepareVoice: (() -> Void)? = nil
    @ViewState private var targeted = false

    init(host: HostSession, modules: EmbeddedModules?, switches: ModuleSwitchCoordinator,
         manifest: ModuleManifest, enabled: Bool, movable: Bool, open: @escaping (String) -> Void,
         canOpen: @escaping (String) -> Bool, openHistory: (() -> Void)?, prepareVoice: (() -> Void)? = nil) {
        self.host = host
        self.modules = modules
        self.switches = switches
        self.manifest = manifest
        self.enabled = enabled
        self.movable = movable
        self.open = open
        self.canOpen = canOpen
        self.openHistory = openHistory
        self.prepareVoice = prepareVoice
    }

    private var hasDestination: Bool {
        (!PublicReleasePreset.hostModuleIDs.contains(manifest.id) || enabled) && canOpen(manifest.id)
    }
    private var showsFavoriteChoice: Bool {
        enabled && DualSurfacePolicy.hasButton(manifest.id) &&
            DualSurfacePolicy.buttons(host.registry.preferences).count > DualSurfacePolicy.directEntryLimit
    }
    private var orderedEnabledIDs: [String] {
        host.registry.preferences.filter {
            $0.enabled && DualSurfacePolicy.hasButton($0.id) && (!PublicReleasePreset.moduleIDs.contains($0.id) ||
                (modules?.installation?.isInstalled($0.id) ?? true))
        }.map(\.id)
    }

    private func canMove(_ direction: ModuleOrderMove) -> Bool {
        movable && direction.destination(for: manifest.id, in: orderedEnabledIDs) != nil
    }

    private func move(_ direction: ModuleOrderMove) {
        guard movable else { return }
        Task { @MainActor in
            // Resolve against the live order, including a preceding keyboard move.
            guard let destination = direction.destination(for: manifest.id, in: orderedEnabledIDs),
                  await host.moveModule(manifest.id, before: destination.before) else { return }
            if NSWorkspace.shared.isVoiceOverEnabled,
               let index = orderedEnabledIDs.firstIndex(of: manifest.id) {
                NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                    userInfo: [.announcement: "\(ModulePresentation.title(manifest))已移至第\(index + 1)位，共\(orderedEnabledIDs.count)项",
                               .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
        }
    }

    @ViewBuilder private var orderActions: some View {
        Button("上移") { move(.up) }.disabled(!canMove(.up))
        Button("下移") { move(.down) }.disabled(!canMove(.down))
    }

    var body: some View {
        let packaged = modules?.installation != nil && PublicReleasePreset.moduleIDs.contains(manifest.id)
        HStack(spacing: 8) {
            if movable {
                Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                    .frame(width: 30, height: 26).contentShape(Rectangle())
                    .draggable(manifest.id) {
                        Label(ModulePresentation.title(manifest), systemImage: manifest.symbol)
                            .padding(14).background { SurfaceGlass(settings: glass) }
                    }
                    .help("拖动调整按钮顺序").accessibilityLabel("拖动调整按钮顺序")
            } else {
                Color.clear.frame(width: 30, height: 1).accessibilityHidden(true)
            }
            // Keep independently actionable native labels separated across
            // systems: zero visual spacing can make their fractional AX
            // frames overlap after AppKit rounds text and button metrics.
            VStack(alignment: .leading, spacing: 3) {
                detail
                if let prepareVoice {
                    // Settings is a distinct destination from the archive. Keep
                    // the existing preparation shortcut a sibling, not a nested
                    // button, and align it with the other module descriptions.
                    Button("准备本机识别…", action: prepareVoice)
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(host.configuration.accent.color)
                        .accessibilityIdentifier("voice-prepare-local")
                        .padding(.leading, 45)
                }
            }
            if let installation = modules?.installation, PublicReleasePreset.moduleIDs.contains(manifest.id) {
                OfficialModuleControls(host: host, modules: modules, switches: switches, installation: installation, id: manifest.id, moduleTitle: ModulePresentation.title(manifest), orderActions: movable ? AnyView(orderActions) : nil)
            } else {
                Toggle("启用" + ModulePresentation.title(manifest), isOn: Binding(get: {
                    host.registry.preferences.first(where: { $0.id == manifest.id })?.enabled == true
                }, set: { value in Task { await switches.setEnabled(manifest.id, value, host: host, modules: modules) } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(switches.changing.contains(manifest.id))
                .accessibilityIdentifier("module-enabled-" + manifest.id)
            }
            if let openHistory {
                Button("查看历史资料", action: openHistory)
                    .controlSize(.small)
                    .accessibilityIdentifier("module-history-" + manifest.id)
            }
            if enabled && host.registry.states[manifest.id] == .degraded {
                Button("重试") { Task { await switches.setEnabled(manifest.id, true, host: host, modules: modules) } }
                    .controlSize(.small).accessibilityIdentifier("module-retry-" + manifest.id)
            }
            if showsFavoriteChoice {
                let favorites = DualSurfacePolicy.favorites(host.registry.preferences)
                let isFavorite = favorites.contains { $0.id == manifest.id }
                let favoriteCount = favorites.count
                Button {
                    Task { _ = await host.setFavorite(manifest.id, !isFavorite) }
                } label: {
                    Image(systemName: isFavorite ? "pin.fill" : "pin")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "从常用按钮移除" :
                    (favoriteCount >= DualSurfacePolicy.favoriteLimit ? "加入常用按钮并替换最后一个常用入口" : "加入常用按钮"))
                .accessibilityLabel(isFavorite ? "从常用按钮移除" : "加入常用按钮")
                .accessibilityIdentifier("module-favorite-" + manifest.id)
            }
            if movable && !packaged {
                Menu { orderActions } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 24)
                    .accessibilityLabel("调整" + ModulePresentation.title(manifest) + "顺序")
            } else if !packaged && openHistory == nil {
                Color.clear.frame(width: 24, height: 1).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 46)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background {
            let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
            shape.fill(Color.primary.opacity(hovered ? 0.05 : 0))
                .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.6 : 0), lineWidth: 1))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
        .overlay(alignment: .top) {
            if targeted { RoundedRectangle(cornerRadius: 1).fill(host.configuration.accent.color).frame(height: 2) }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, _ in
            guard movable, let id = ids.first, id != manifest.id,
                  orderedEnabledIDs.contains(id) else { return false }
            Task { await host.moveModule(id, before: manifest.id) }
            return true
        } isTargeted: { targeted = movable && $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("module-card-" + manifest.id)
    }

    private var detail: some View {
        Group {
            if hasDestination {
                Button { open(manifest.id) } label: { detailLabel }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("module-open-" + manifest.id)
            } else {
                detailLabel
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("module-info-" + manifest.id)
                    .focusable(movable)
            }
        }
        .help(movable ? (hasDestination ? destinationHelp + "；" : "") + "按 ⌘⌥↑ 或 ⌘⌥↓ 调整顺序"
                     : (hasDestination ? destinationHelp : ""))
        .contextMenu {
            if movable {
                Button("上移") { move(.up) }.disabled(!canMove(.up))
                Button("下移") { move(.down) }.disabled(!canMove(.down))
            }
        }
        .accessibilityActions {
            if canMove(.up) {
                Button("上移" + ModulePresentation.title(manifest)) { move(.up) }
            }
            if canMove(.down) {
                Button("下移" + ModulePresentation.title(manifest)) { move(.down) }
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard movable, press.modifiers == [.command, .option] else { return .ignored }
            move(press.key == .upArrow ? .up : .down)
            return .handled
        }
    }

    private var destinationHelp: String {
        switch manifest.id {
        case BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice:
            "打开仓库"
        case BuiltinCatalog.lyrics: "查看完整歌词"
        default: "打开模块设置"
        }
    }

    private var detailLabel: some View {
        HStack(spacing: 9) {
            WorkbenchGlyph(.module(manifest.id), size: 22, fallback: manifest.symbol)
                .foregroundStyle(enabled ? Color.primary : .secondary)
                .frame(width: 36, height: 36)
                .background(.primary.opacity(enabled ? 0.052 : 0.032),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(ModulePresentation.title(manifest)).font(.system(size: 15, weight: .semibold)).lineLimit(1).fixedSize()
                    if let state = ModulePresentation.status(host.registry.states[manifest.id] ?? .available) {
                        Text(state).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    } else if showsFavoriteChoice && !DualSurfacePolicy.favorites(host.registry.preferences).contains(where: { $0.id == manifest.id }) {
                        Text("更多").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                if manifest.id == BuiltinCatalog.tasks && !enabled {
                    Text("添加和处理待办").font(.caption).foregroundStyle(.secondary)
                } else if manifest.id == BuiltinCatalog.tasks, let notebook = modules?.notebook, notebook.readable {
                    Text("\(notebook.currentTasks.filter { !$0.isEmpty }.count) 项未完成").font(.caption).foregroundStyle(.secondary)
                } else if manifest.id == BuiltinCatalog.memo {
                    Text("连续记录").font(.caption).foregroundStyle(.secondary)
                } else if manifest.id == BuiltinCatalog.screenshots {
                    Text("截图与历史").font(.caption).foregroundStyle(.secondary)
                } else if manifest.id == BuiltinCatalog.voice {
                    if prepareVoice == nil {
                        Text("语音转文字").font(.caption).foregroundStyle(.secondary)
                    }
                } else if manifest.id == BuiltinCatalog.lyrics {
                    Text("播放时自动显示").font(.caption).foregroundStyle(.secondary)
                } else if !enabled {
                    Text(manifest.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 2)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

struct OfficialModuleControls: View {
    let host: HostSession
    let modules: EmbeddedModules?
    let switches: ModuleSwitchCoordinator
    let installation: OfficialModuleStore
    let id: String
    let moduleTitle: String
    var orderActions: AnyView? = nil
    @ViewState private var confirmsUninstall = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 7) {
            switch installation.state(id) {
            case .notInstalled:
                if installation.pendingCleanup.contains(id) {
                    Text("已卸载，部分模块文件尚未清理。").font(.caption).foregroundStyle(.secondary)
                    Button("继续清理") { switches.remove(id, host: host, modules: modules) }
                        .accessibilityIdentifier("module-cleanup-retry-" + id)
                }
                Button(installation.hasBundledArchive(id) ? "安装" : "下载并安装") { switches.download(id, host: host, modules: modules) }
                    .accessibilityLabel("安装" + moduleTitle)
                    .accessibilityIdentifier("module-download-" + id)
            case .downloading:
                ProgressView("正在下载…").controlSize(.small)
            case .verifying:
                ProgressView("正在安装…").controlSize(.small)
            case .failed(let message):
                if installation.requiresApplicationReplacement(id) {
                    Link("获取完整应用", destination: PublicReleasePreset.downloadPage)
                        .help(message).accessibilityIdentifier("module-recover-app-" + id)
                } else {
                    Button(installation.hasBundledArchive(id) ? "重新安装" : "重新下载") { switches.download(id, host: host, modules: modules) }
                        .help(message).accessibilityIdentifier("module-download-retry-" + id)
                }
                Text(message).font(.caption2).foregroundStyle(.secondary).frame(maxWidth: 200).fixedSize(horizontal: false, vertical: true)
            case .installed:
                HStack(spacing: 8) {
                    Toggle("启用" + moduleTitle, isOn: Binding(get: {
                        host.registry.preferences.first(where: { $0.id == id })?.enabled == true
                    }, set: { value in Task { await switches.setEnabled(id, value, host: host, modules: modules) } }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("module-enabled-" + id)
                    Menu {
                        if let orderActions { orderActions; Divider() }
                        Button("卸载模块", role: .destructive) { confirmsUninstall = true }
                            .accessibilityIdentifier("module-uninstall-" + id)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 24)
                    .help(moduleTitle + "操作")
                    .accessibilityLabel(moduleTitle + "操作")
                    .accessibilityIdentifier("module-actions-" + id)
                }
            }
        }
        .confirmationDialog("卸载「\(moduleTitle)」？", isPresented: $confirmsUninstall, titleVisibility: .visible) {
            Button("卸载模块", role: .destructive) { switches.remove(id, host: host, modules: modules) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只移除模块程序，不删除本机已保存的用户资料。")
        }
        .disabled(switches.changing.contains(id))
    }
}

struct MainWindowEmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
            Text(title).font(.system(size: 14, weight: .medium))
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 360)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
