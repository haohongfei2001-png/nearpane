import AppKit
import SwiftUI
import NearpaneCore
import Observation
#if canImport(NearpaneVoice)
import NearpaneVoice
import NearpaneTray
#endif

private typealias SettingsState<Value> = State<Value>

struct InstalledBuild {
    let version, build: String

    init(bundle: Bundle) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
    }

    var label: String { "版本 " + version + "（" + build + "）" }
}

/// A behavior preference can be edited in advance. Explain whether it can
/// take effect yet, without installing or starting a module as a side effect.
struct ModuleSettingsAction {
    let status: String?
    let title: String

    init(id: String, installation: OfficialModuleInstallation?, enabled: Bool?) {
        switch installation {
        case .notInstalled?:
            status = "未安装"
            title = "在模块中安装"
        case .downloading?:
            status = "正在下载"
            title = "查看进度"
        case .verifying?:
            status = "正在安装"
            title = "查看进度"
        case .failed?:
            status = "安装未完成"
            title = "在模块中处理"
        case .installed?, nil:
            status = enabled == false ? "未启用" : nil
            title = enabled == false ? "在模块中启用" : "管理模块"
        }
    }
}

/// The application version belongs to About, without implementation component versions.
public struct BundledDomainVersions: View {
    public init() {}

    public var body: some View {
        LabeledContent("Nearpane", value: InstalledBuild(bundle: .main).label)
            .textSelection(.enabled)
            .accessibilityIdentifier("settings-installed-version")
    }
}

public struct SettingsView: View {
    @Environment(\.colorSchemeContrast) private var sidebarContrast
    @Environment(\.accessibilityReduceTransparency) private var systemSolid
    private var solid: Bool { systemSolid || host.configuration.paneAppearance.opaque }
    @SettingsState private var showsPlacementHelp = false
    private let host: HostSession
    private let navigation: SettingsNavigation
    private let domains: EmbeddedModules?
    private let moduleSwitches: ModuleSwitchCoordinator
    private let profileImport: AnyView?
    private let applicationServices: AnyView?
    private let inventory: SettingsScreenInventory
    private let previewExposure: SettingsPreviewExposure
    private var screens: [ScreenGeometry] { inventory.screens }
    private let dismissSpaces: (String) -> Void
    private let requestSecondary: (String) -> Void
    private let menuVisibilityChanged: (Bool) -> Void
    private let placementChanged: () -> Void
    public init(host: HostSession, inventory: SettingsScreenInventory, previewExposure: SettingsPreviewExposure, navigation: SettingsNavigation = SettingsNavigation(), domains: EmbeddedModules? = nil, profileImport: AnyView? = nil, applicationServices: AnyView? = nil, requestSecondary: @escaping (String) -> Void = { _ in }, dismissSpaces: @escaping (String) -> Void = { _ in }, menuVisibilityChanged: @escaping (Bool) -> Void = { _ in }, placementChanged: @escaping () -> Void) {
        self.menuVisibilityChanged = menuVisibilityChanged
        self.navigation = navigation
        self.previewExposure = previewExposure
        self.profileImport = profileImport
        self.applicationServices = applicationServices
        self.dismissSpaces = dismissSpaces
        self.requestSecondary = requestSecondary
        self.domains = domains; self.host = host; self.inventory = inventory; self.placementChanged = placementChanged
        self.moduleSwitches = domains?.moduleSwitches ?? ModuleSwitchCoordinator()
    }

    @Environment(\.colorScheme) private var systemScheme
    private var colorScheme: ColorScheme { host.configuration.paneAppearance.scheme ?? systemScheme }

    /// Keep both panes growing as the window widens. SwiftUI places the shared
    /// boundary on the display grid, without a 20 pt jump at the old breakpoint.
    static func sidebarWidth(for windowWidth: CGFloat) -> CGFloat {
        min(195, max(164, windowWidth - 595))
    }

    public var body: some View {
        GeometryReader { bounds in
            let sidebarWidth = Self.sidebarWidth(for: bounds.size.width)
            HStack(spacing: 0) {
                sidebar.frame(width: sidebarWidth)

                VStack(alignment: .leading, spacing: 0) {
                    pageHeader
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(width: max(0, bounds.size.width - sidebarWidth), height: bounds.size.height)
                .background {
                    let inset = UnevenRoundedRectangle(topLeadingRadius: 25, bottomLeadingRadius: 25, style: .continuous)
                    let paper = colorScheme == .dark ? Color(white: 0.112) : Color(white: 0.986)
                    inset.fill(LinearGradient(colors: (solid ? [1.0, 1] : [0.67, 0.91, 0.94, 0.80]).map {
                        paper.opacity($0)
                    }, startPoint: .top, endPoint: .bottom))
                    .overlay(inset.strokeBorder(.white.opacity(colorScheme == .dark ? 0.09 : 0.58), lineWidth: 0.65))
                }
            }
        }
        .scrollIndicators(.never)
        .onAppear(perform: recoverUnavailableDestination)
        .onChange(of: navigation.page) { _, _ in recoverUnavailableDestination() }
        .onChange(of: availablePages) { _, _ in recoverUnavailableDestination() }
        .onChange(of: domains?.boundary?.enabled) { _, enabled in
            if enabled == true { domains?.permissions.guide(.accessibility) }
            else { domains?.permissions.scheduleRefresh() }
        }
        .onChange(of: host.configuration.displays.mapValues { $0.fullscreenTools.enabled }) { previous, current in
            // Saving width or appearance can materialize an existing default.
            let defaultEnabled = DisplaySettings().fullscreenTools.enabled
            let changed = Set(previous.keys).union(current.keys).filter {
                (previous[$0] ?? defaultEnabled) != (current[$0] ?? defaultEnabled)
            }
            guard !changed.isEmpty else { return }
            if changed.contains(where: { current[$0] ?? defaultEnabled }) {
                domains?.permissions.guide(.accessibility)
            } else {
                domains?.permissions.scheduleRefresh()
            }
        }
        .productAccent(host.configuration.accent)

        .background {
            let dark = colorScheme == .dark
            if !solid {
                SurfaceCardMaterial(radius: 0, opacity: 1, material: .sidebar)
            }
            let glass = dark ? Color(white: 0.105) : Color(white: 0.978)
            LinearGradient(colors: [glass.opacity(solid ? 1 : 0.28), glass.opacity(solid ? 1 : 0.09),
                                    glass.opacity(solid ? 1 : 0.23)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .paneAppearance(host.configuration.paneAppearance)
        .nativeVerificationAccessibility()
    }

    private func recoverUnavailableDestination() {
        navigation.recoverUnavailableDestination(availablePages: availablePages)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BundledApplicationIconView()
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                Text("Nearpane").font(.system(size: 16, weight: .semibold))
            }.padding(.horizontal, 22).padding(.top, 54).padding(.bottom, 18)
            VStack(spacing: 4) {
                ForEach(MainWindowSection.allCases) { section in
                    if section == .settings && navigation.section == .settings {
                        Button(section.title) { navigation.select(section) }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 13).padding(.top, 14).padding(.bottom, 7)
                            .accessibilityAddTraits(.isSelected).accessibilityIdentifier("main-nav-settings")
                    } else {
                        navigationButton(section.title, symbol: section.symbol, selected: navigation.section == section,
                                         identifier: "main-nav-" + section.rawValue) { navigation.select(section) }
                    }
                }
            }.padding(.horizontal, 12)
            if navigation.section != .settings { Spacer().frame(height: 12) }
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    switch navigation.section {
                    case .modules:
                        EmptyView()
                    case .library:
                        navigationGroup(pages: [.voiceArchive, .screenshotArchive, .memoArchive, .tasksArchive, .wordArchive, .lyricReader])
                    case .settings:
                        navigationGroup(pages: [.general, .displays, .dimensions, .permissions, .app])
                        if profileImport != nil && !host.isPublicRelease { navigationGroup(pages: [.data]) }
                        if !settingsModules.isEmpty {
                            Text("模块设置").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
                            ForEach(settingsModules) { manifest in
                                navigationButton(ModulePresentation.title(manifest), symbol: manifest.symbol,
                                    selected: navigation.moduleID == manifest.id,
                                    identifier: "main-module-nav-" + manifest.id, compact: true) {
                                    navigation.selectModule(manifest.id)
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 12)
            }.scrollIndicators(.never).accessibilityLabel("Nearpane 页面导航")
        }
    }

    private var settingsModules: [ModuleManifest] {
        let configurable = Set([BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.clock])
        return host.registry.preferences.compactMap { preference in
            return host.registry.manifests.first { $0.id == preference.id && configurable.contains($0.id) }
        }.filter { manifest in
            switch manifest.id {
            case BuiltinCatalog.voice: return availablePages.contains(.voice)
            case BuiltinCatalog.screenshots: return availablePages.contains(.tray)
            case BuiltinCatalog.lyrics: return availablePages.contains(.lyrics)
            default: return true
            }
        }
    }

    private var emptyLibrary: Bool {
        navigation.section == .library && !availablePages.contains { $0.section == .library }
    }

    private var pageTitle: String {
        if emptyLibrary { return "仓库" }
        if navigation.page == .lyricReader { return navigation.page.label }
        if let detail = lyricsDetailTitle { return detail }
        if let id = navigation.moduleID,
           let manifest = host.registry.manifests.first(where: { $0.id == id }) {
            return ModulePresentation.title(manifest)
        }
        return navigation.page.label
    }

    private var lyricsDetailTitle: String? {
        guard navigation.page == .lyrics else { return nil }
        switch navigation.lyricsPage {
        case "source": return "歌词来源"
        case "adjustment": return "时间校准"
        case "candidates": return "选择歌词"
        default: return nil
        }
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if navigation.canGoBack {
                    Button { navigation.goBack() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("返回" + (navigation.backTitle ?? ""))
                        .accessibilityLabel("返回" + (navigation.backTitle ?? ""))
                        .accessibilityIdentifier("main-go-back")
                }
                Text(pageTitle).font(.system(size: 22, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if navigation.page == .displays {
                    PlacementMonitorMenu(host: host, screens: screens, placementChanged: placementChanged)
                    Button { showsPlacementHelp.toggle() } label: {
                        Image(systemName: "questionmark").font(.system(size: 13, weight: .medium))
                            .frame(width: 31, height: 31).contentShape(Circle())
                    }
                    .buttonStyle(.plain).modifier(PreferenceCapsule())
                    .accessibilityLabel("侧栏使用说明").help("侧栏使用说明")
                    .popover(isPresented: $showsPlacementHelp) {
                        Text("点按预览图的四边可以切换停靠位置。拖动滑块预览尺寸，松开后应用。全屏时，从图标周围或按键之间的留白上下拖动按钮板。")
                            .frame(width: 225, alignment: .leading).lineSpacing(3).padding(16)
                    }
                } else if !emptyLibrary { headerAction }
            }
            if navigation.moduleID == BuiltinCatalog.desktop, availableSpacesPages.count > 1 {
                Picker("空间调度页面", selection: Binding(get: { navigation.page }, set: { navigation.page = $0 })) {
                    ForEach(availableSpacesPages) { page in
                        Text(page == .windowManagement ? "调度" : page == .desktop ? "窗口显示" : "规则").tag(page)
                    }
                }.pickerStyle(.segmented).frame(maxWidth: 340)
                    .accessibilityIdentifier("module-spaces-pages")
            }
            if host.configurationProtected || host.configurationSaveFailed {
                Label(host.configurationProtected ? "无法读取原配置，原文件已保留。" : "设置尚未保存，请检查资料目录。",
                      systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.orange)
            }
        }.padding(.horizontal, navigation.page == .displays ? 32 : 24).padding(.top, 22).padding(.bottom, 15)
    }

    @ViewBuilder private var headerAction: some View {
        if navigation.page == .lyricReader {
            Button { navigation.showModule(BuiltinCatalog.lyrics) } label: {
                Image(systemName: "gearshape").warehouseToolTarget()
            }
            .buttonStyle(.borderless).help("音乐板设置").accessibilityLabel("音乐板设置")
            .accessibilityIdentifier("archive-lyrics-settings")
        } else if let id = navigation.moduleID {
            let action = ModuleSettingsAction(id: id,
                installation: PublicReleasePreset.moduleIDs.contains(id) ? domains?.installation?.state(id) : nil,
                enabled: host.registry.preferences.first { $0.id == id }?.enabled)
            if let status = action.status {
                Text(status).font(.callout).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings-module-status-" + id)
            }
            Button(action.title) { navigation.manageModule(id) }
                .controlSize(.small).accessibilityIdentifier("settings-manage-module")
        } else if navigation.page == .voiceArchive {
            Button { navigation.showModule(BuiltinCatalog.voice) } label: { Image(systemName: "gearshape").warehouseToolTarget() }
                .buttonStyle(.borderless).help("语音设置").accessibilityLabel("语音设置")
                .accessibilityIdentifier("archive-voice-settings")
        } else if navigation.page == .screenshotArchive {
            Button { navigation.showModule(BuiltinCatalog.screenshots) } label: { Image(systemName: "gearshape").warehouseToolTarget() }
                .buttonStyle(.borderless).help("截图设置").accessibilityLabel("截图设置")
                .accessibilityIdentifier("archive-tray-settings")
        }
    }

    @ViewBuilder private func navigationGroup(pages: [SettingsPage]) -> some View {
        ForEach(pages.filter { availablePages.contains($0) }) { page in
            let warning = page == .displays ? domains?.boundary?.actionableAdjustmentIssue : nil
            navigationButton(page.label, symbol: page.symbol, selected: navigation.page == page,
                             identifier: "settings-nav-" + page.rawValue, compact: true, warning: warning) {
                navigation.page = page
            }
        }
    }

    private func navigationButton(_ title: String, symbol: String, selected: Bool,
                                  identifier: String, compact: Bool = false, warning: String? = nil,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15, weight: .regular)).frame(width: 20)
                    .foregroundStyle(BoardSymbolStyle(accent: selected ? host.configuration.accent.color : nil, fallback: .primary))
                Text(title).font(.system(size: 14, weight: selected ? .semibold : .regular)).lineLimit(1)
                    .foregroundStyle(BoardSymbolStyle(accent: selected ? host.configuration.accent.color : nil, fallback: .primary))
                Spacer(minLength: 0)
                if let warning {
                    Image(systemName: "exclamationmark.triangle")
                        .help(warning).accessibilityLabel("窗口避让需要处理")
                }
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background {
                if selected && (compact || navigation.section == .modules) {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(colorScheme == .dark ? .white.opacity(0.13) : .white.opacity(0.75))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.65), lineWidth: 0.65))
                        .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
                }
            }
            .overlay(alignment: .leading) {
                if selected && compact && (sidebarContrast == .increased || host.configuration.paneAppearance.highContrast) {
                    Capsule().fill(.primary).frame(width: 3, height: 18)
                }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(identifier)
    }

    private var availableSpacesPages: [SettingsPage] {
        [.windowManagement, .desktop, .windowRules].filter { availablePages.contains($0) }
    }

    var availablePages: [SettingsPage] {
        SettingsPage.allCases.filter { page in
            if host.isPublicRelease {
                switch page {
                case .windowManagement, .windowRules: return PublicReleasePreset.isR4
                case .voice, .voiceArchive, .wordArchive, .desktop, .diagnostics:
                    return false
                default: break
                }
            }
            switch page {
            // Preference documents belong to the Host profile. Reading or
            // editing them does not require a running or installed capability.
            case .voice: return hasDomains
            case .tray: return hasDomains
            case .voiceArchive: return hasDomains && moduleArchiveAvailable(BuiltinCatalog.voice)
            case .screenshotArchive: return hasDomains && moduleArchiveAvailable(BuiltinCatalog.screenshots)
            case .memoArchive, .wordArchive: return domains != nil && moduleArchiveAvailable(BuiltinCatalog.memo)
            case .tasksArchive: return domains != nil && moduleArchiveAvailable(BuiltinCatalog.tasks)
            case .module: return navigation.moduleID.map { id in host.registry.manifests.contains { $0.id == id } } ?? false
            case .windowManagement, .windowRules, .desktop: return moduleEnabled(BuiltinCatalog.desktop)
            case .lyrics, .lyricReader:
                #if canImport(NearpaneLyricsModule)
                return domains?.lyrics != nil && (page == .lyrics || moduleArchiveAvailable(BuiltinCatalog.lyrics))
                #else
                return false
                #endif
            case .diagnostics: return false
            case .data: return !host.isPublicRelease && profileImport != nil
            case .app: return applicationServices != nil
            default: return true
            }
        }
    }

    private func moduleEnabled(_ id: String) -> Bool {
        host.registry.preferences.contains { $0.id == id && $0.enabled }
    }

    /// A persisted enabled choice is not proof of an installed capability.
    /// Keep preference documents and recovery paths available, but do not
    /// create a live archive destination for a missing or rejected package.
    private func moduleArchiveAvailable(_ id: String) -> Bool {
        moduleEnabled(id) && (!PublicReleasePreset.moduleIDs.contains(id) ||
            domains?.installation?.isInstalled(id) != false)
    }

    private var hasDomains: Bool {
        #if canImport(NearpaneVoice)
        domains != nil
        #else
        false
        #endif
    }

    @ViewBuilder private var content: some View {
        if emptyLibrary {
            VStack(spacing: 16) {
                MainWindowEmptyState(symbol: "tray", title: "暂时没有启用的资料库",
                    message: "已有资料会继续保留。可在「模块」中查看历史资料或重新启用。")
                Button("查看模块") { navigation.select(.modules) }
                    .accessibilityIdentifier("empty-library-modules")
            }.padding(24)
        } else if navigation.page == .data && host.isPublicRelease {
            Button("打开仓库", action: navigation.showLibrary).padding(24)
        } else if !availablePages.contains(navigation.page) {
            MainWindowEmptyState(symbol: "square.grid.2x2", title: "此版本未提供这个模块",
                                 message: "请在「模块」中选择可用的工具。已有资料会继续保留。")
        } else {
            pageContent
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch navigation.page {
        case .voiceArchive:
            #if canImport(NearpaneVoice)
            if let domains { VoiceArchiveView(module: domains.voice, openSettings: { navigation.showModule(BuiltinCatalog.voice) }).padding(.horizontal, 28).padding(.bottom, 12) }
            #else
            EmptyView()
            #endif
        case .screenshotArchive:
            #if canImport(NearpaneTray)
            if let domains { ScreenshotArchiveView(module: domains.tray, openSettings: { navigation.showModule(BuiltinCatalog.screenshots) }, navigation: navigation.screenshotArchive).padding(.horizontal, 28).padding(.bottom, 12) }
            #else
            EmptyView()
            #endif
        case .general:
            MainWindowGeneralSettings(host: host, menuVisibilityChanged: menuVisibilityChanged,
                                      permissions: domains?.permissions)
        case .modules: ModuleManagementView(host: host, modules: domains, switches: moduleSwitches,
            open: { navigation.showModuleContent($0) }, canOpen: { id in
                let page = SettingsNavigation.contentPage(for: id)
                return page == .module ? host.registry.manifests.contains { $0.id == id } : availablePages.contains(page)
            }, initialModuleID: navigation.managedModuleID)
        case .module: genericModule
        case .lyrics, .lyricReader:
            #if canImport(NearpaneLyricsModule)
            if let lyrics = domains?.lyrics {
                HostLyricsManagementView(lyrics: lyrics, page: navigation.lyricsPage, openPermissions: navigation.showPermissions)
            }
            #else
            EmptyView()
            #endif
        case .memoArchive, .tasksArchive, .wordArchive:
            if let notebook = domains?.notebook {
                NotebookLibraryView(notebook: notebook, kind: navigation.page == .wordArchive ? .vocabulary : (navigation.page == .tasksArchive ? .tasks : .notes), navigation: navigation)
                    .id(navigation.page)
            }
        case .permissions: MainWindowPermissions(host: host, domains: domains)
        case .data: dataManagement
        case .voice:
            #if canImport(NearpaneVoice)
            if let domains {
                VStack(alignment: .leading, spacing: 0) {
                    VoiceInputSettings(module: domains.voice)
                    ModuleTextSizeSettings(host: host, screens: screens, scope: .voice, stillCurrent: inventory.contains)
                        .padding(.horizontal, 28).padding(.vertical, 16)
                }
            }
            #else
            EmptyView()
            #endif
        case .tray:
            #if canImport(NearpaneTray)
            if let tray = domains?.tray { TrayBehaviorSettings(module: tray, openPermissions: navigation.showPermissions) }
            #endif
        case .displays: appearance
        case .dimensions:
            WorkspaceDisplaySettings(host: host, screens: screens, request: requestSecondary,
                                     dismiss: dismissSpaces, stillCurrent: inventory.contains, previewExposure: previewExposure)
        case .windowRules: WorkspacePolicySettings(host: host)
        case .windowManagement:
            if PublicReleasePreset.isR4 {
                Form {
                    LabeledContent("空间调度", value: domains?.windowPreviews.currentDesktop?.stageEngine.moduleStatus ?? "无法读取当前桌面。")
                    Button("查看权限") { navigation.showPermissions() }
                    if StageManagerPreference.read() == true {
                        Button("打开桌面与程序坞设置") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }.formStyle(.grouped)
            } else if let manager = domains?.workRect {
                CandidateWorkRectView(session: manager, host: host, previewExposure: previewExposure)
                    .environment(domains?.windowPreviews)
            } else {
                Text("此版本未包含窗口管理。请打开已安装的 Nearpane。")
                    .accessibilityIdentifier("settings-window-manager-unavailable")
            }
        case .desktop: desktopOptions
        case .app: applicationServices
        case .diagnostics: mockSettings
        }
    }

    @ViewBuilder private var genericModule: some View {
        if let id = navigation.moduleID,
           let manifest = host.registry.manifests.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(manifest.summary).font(.callout).foregroundStyle(.secondary)
                    if let state = ModulePresentation.status(host.registry.states[id] ?? .available) {
                        HStack {
                            Text(state).font(.callout).foregroundStyle(.secondary)
                            if host.registry.states[id] == .degraded {
                                Button("重新启动") { Task { await moduleSwitches.setEnabled(id, true, host: host, modules: domains) } }
                            }
                        }
                    }
                    if id == BuiltinCatalog.clock { ClockDetails(host: host) }
                    if let library = manifest.capabilities.library {
                        Button { openLibrary(library) } label: { Label("在仓库中查看内容", systemImage: "tray.full") }
                    }
                    Text("外观和尺寸沿用 Nearpane 的全局设置。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("外观与布局", action: navigation.showAppearance).font(.callout)
                }.padding(.horizontal, 28).padding(.bottom, 24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
    }

    private func openLibrary(_ library: ModuleLibraryKind) {
        switch library {
        case .voice: navigation.showVoiceArchive()
        case .screenshots: navigation.showScreenshotArchive()
        case .notes: navigation.showModuleContent(BuiltinCatalog.memo)
        case .tasks: navigation.showModuleContent(BuiltinCatalog.tasks)
        case .vocabulary: navigation.showNotebookLibrary("vocabulary")
        }
    }

    private var dataManagement: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(host.isPublicRelease ? "截图、本地歌词与随手记保存在 Nearpane 的资料中。停用或删除模块不会清除这些内容。" : "语音、截图与随手记保存在当前 Nearpane 资料中。停用模块不会清除这些内容。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("打开仓库", action: navigation.showLibrary)
                if let profileImport {
                    Divider().opacity(0.5)
                    profileImport
                }
            }.padding(.horizontal, 28).padding(.bottom, 24)
        }
        .scrollIndicators(.never)
    }

    private var desktopOptions: some View {
        Form {
            DesktopItemsSettingsSection()
            Picker("窗口总览快捷键", selection: Binding(get: { host.configuration.overviewShortcut }, set: { choice in
                Task { if await host.setOverviewShortcut(choice) { DesktopOverviewShortcut.shared.configure(host.configuration.overviewShortcut) } }
            })) {
                Text("Nearpane　⌃⌥⌘↑").tag(OverviewShortcutChoice.nearpane)
                Text("使用 ⌃↑").tag(OverviewShortcutChoice.controlUp)
                Text("仅从菜单打开").tag(OverviewShortcutChoice.off)
            }
            if !DesktopOverviewShortcut.shared.status.isEmpty {
                Text(DesktopOverviewShortcut.shared.status).font(.caption)
            }
            if host.configuration.overviewShortcut != .off {
                Button("重新注册快捷键") { DesktopOverviewShortcut.shared.configure(host.configuration.overviewShortcut) }
            }
            let enabled = host.registry.preferences.first(where: { $0.id == BuiltinCatalog.desktop })?.enabled == true
            Toggle("显示当前桌面的窗口缩略图", isOn: Binding(get: { host.configuration.showsWindowThumbnails }, set: { show in
                Task {
                    if await host.setWindowThumbnails(show), !host.configuration.showsWindowThumbnails { domains?.windowPreviews.gallery.clear() }
                }
            })).disabled(!enabled)
            Text("本屏窗口按比例显示，组合卡保留组内窗口的相对位置。点击成员可将该窗口置前。")
                .font(.caption).foregroundStyle(.secondary)
            if enabled { WindowAccessSteps(showPictures: host.configuration.showsWindowThumbnails) }
            Text("未取得画面权限时，侧栏显示应用与窗口轮廓。")
                .font(.callout).foregroundStyle(.secondary)
            Section("文字") {
                ModuleTextSizeSettings(host: host, screens: screens, scope: .spaces, stillCurrent: inventory.contains)
            }
        }.formStyle(.grouped)
    }

    private var appearance: some View {
        DisplayPlacementSettings(host: host, screens: screens,
            request: requestSecondary, dismiss: dismissSpaces,
            stillCurrent: inventory.contains, placementChanged: placementChanged, openPermissions: navigation.showPermissions,
            boundary: domains?.boundary, permissions: domains?.permissions, requestedDisplayID: navigation.selectedDisplayID)
    }

    private var mockSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Fixture", selection: Binding(get: { host.configuration.fixture }, set: { fixture in
                    Task { await host.selectFixture(fixture) }
                })) { ForEach(DesktopFixture.allCases) { Text($0.label).tag($0) } }
                // Presentation-only preview; selecting it does not feed fixtures to the ordinary Host bus.
                let snapshot = host.configuration.fixture.makeSnapshot()
                Group {
                    Text("\(snapshot.displays.count) synthetic displays (diagnostics only)")
                    Text("Internal scope record counts: \(snapshot.scopes.map { String($0.records.count) }.joined(separator: " + "))")
                    Text("User-facing Space semantics: UNKNOWN. Counts above are internal records, not independent desktops.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text("Simulated permissions (no macOS prompts)").font(.headline)
                let key = PermissionKey(moduleID: BuiltinCatalog.calendar, permission: .calendarRead)
                HStack {
                    Text("Calendar sample: \(host.permissions.decision(for: key).rawValue)")
                    Button("Grant mock") { host.permissions.setDecision(.granted, for: key) }
                    Button("Revoke mock") { host.permissions.setDecision(.denied, for: key) }
                }
                Text("Enabling a module does not request permissions. Refreshing the Calendar sample checks this simulated grant.")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                if host.configurationProtected {
                    Text("Configuration could not be read. The original file is protected; this session's changes will not be saved.")
                        .foregroundStyle(.orange)
                } else if host.configurationSaveFailed {
                    Text("Configuration could not be saved. Changes are in memory only.").foregroundStyle(.orange)
                } else { Text("Configuration persistence ready.").font(.caption) }
                Text("Diagnostics: \(host.diagnostics.records.count) bounded local records. No content or desktop identifiers.")
                    .font(.caption)
                ForEach(Array(host.diagnostics.records.suffix(6).enumerated()), id: \.offset) { _, record in
                    Text(record.code.rawValue).font(.caption2).foregroundStyle(.secondary)
                }
                Text("Space membership is unknown. Switching Spaces and activating windows are unavailable.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(16)
        }
        .scrollIndicators(.never)
    }
}
