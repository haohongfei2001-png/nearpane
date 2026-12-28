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
    private let build: InstalledBuild
    public init(bundle: Bundle = .main) { build = InstalledBuild(bundle: bundle) }

    public var body: some View {
        HStack(spacing: 14) {
            BundledApplicationIconView().frame(width: 52, height: 52).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Nearpane").font(.system(size: 17, weight: .semibold))
                Text(build.label).font(.body).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings-installed-version")
            }
        }.padding(.vertical, 8)
    }
}

public struct SettingsView: View {
    @Environment(\.colorSchemeContrast) private var sidebarContrast
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceTransparency) private var systemSolid
    private var solid: Bool { systemSolid || host.configuration.paneAppearance.opaque }
    private var colorScheme: ColorScheme { host.configuration.paneAppearance.scheme ?? systemScheme }
    @SettingsState private var windowDisplay: String?
    private var materialDisplayID: String? {
        screens.first(where: { $0.id == windowDisplay })?.id ?? screens.first?.id
    }
    private var glass: PanelGlassSettings {
        guard let id = materialDisplayID else { return .init() }
        return host.panelPresentationSettings(on: id).glass
    }
    private var material: SurfaceGlassAppearance {
        SurfaceGlassAppearance(settings: glass, role: .tool, dark: colorScheme == .dark, opaque: solid)
    }
    private func updateWindowDisplay() {
        guard let current = navigation.workWindow?.screen,
              let number = current.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return }
        let id = CFUUIDCreateString(nil, uuid) as String
        windowDisplay = screens.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }?.id
    }
    private let host: HostSession
    private let navigation: SettingsNavigation
    private let domains: EmbeddedModules?
    private let moduleSwitches: ModuleSwitchCoordinator
    private let profileImport: AnyView?
    private let applicationServices: AnyView?
    private let dataStorage: AnyView?
    @SettingsState private var mountedWork = false
    private let inventory: SettingsScreenInventory
    private let previewExposure: SettingsPreviewExposure
    private var screens: [ScreenGeometry] { inventory.screens }
    private let dismissSpaces: (String) -> Void
    private let requestSecondary: (String) -> Void
    private let menuVisibilityChanged: (Bool) -> Void
    private let placementChanged: () -> Void
    public init(host: HostSession, inventory: SettingsScreenInventory, previewExposure: SettingsPreviewExposure, navigation: SettingsNavigation = SettingsNavigation(), domains: EmbeddedModules? = nil, profileImport: AnyView? = nil, applicationServices: AnyView? = nil, dataStorage: AnyView? = nil, requestSecondary: @escaping (String) -> Void = { _ in }, dismissSpaces: @escaping (String) -> Void = { _ in }, menuVisibilityChanged: @escaping (Bool) -> Void = { _ in }, placementChanged: @escaping () -> Void) {
        self.menuVisibilityChanged = menuVisibilityChanged
        self.navigation = navigation
        self.previewExposure = previewExposure
        self.profileImport = profileImport
        self.applicationServices = applicationServices
        self.dataStorage = dataStorage
        self.dismissSpaces = dismissSpaces
        self.requestSecondary = requestSecondary
        self.domains = domains; self.host = host; self.inventory = inventory; self.placementChanged = placementChanged
        self.moduleSwitches = domains?.moduleSwitches ?? ModuleSwitchCoordinator()
    }

    /// Keep both panes growing as the window widens. SwiftUI places the shared
    /// boundary on the display grid, without a 20 pt jump at the old breakpoint.
    static func sidebarWidth(for windowWidth: CGFloat) -> CGFloat {
        min(195, max(164, 164 + (windowWidth - 800) * 0.10))
    }

    public var body: some View {
        GeometryReader { bounds in
            let sidebarWidth = Self.sidebarWidth(for: bounds.size.width)
            let inSettings = navigation.section == .settings
            let layout = WorkbenchLayout(size: bounds.size)
            let page = navigation.workspacePage
            HStack(spacing: 0) {
                sidebar.frame(width: sidebarWidth)
                Rectangle().fill(sidebarContrast == .increased || host.configuration.paneAppearance.highContrast
                    ? Color.primary.opacity(0.8) : Color.white.opacity(colorScheme == .dark ? 0.14 : 0.68))
                    .frame(width: 1)
                ZStack(alignment: .topLeading) {
                    // Retain the original scroll view, text system and undo manager
                    // across a visit. A cold preferences launch mounts no archive.
                    if !inSettings || mountedWork {
                        VStack(alignment: .leading, spacing: 0) {
                            if !page.hasLibraryToolbar || emptyLibrary {
                                if inSettings { Color.clear.frame(height: layout.headerHeight) }
                                else { pageHeader(layout: layout).frame(minHeight: layout.headerHeight) }
                            }
                            content(for: page, layout: layout)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .accessibilityElement(children: .contain)
                        .onAppear { mountedWork = true }
                        .disabled(inSettings)
                        .allowsHitTesting(!inSettings).accessibilityHidden(inSettings)
                        .opacity(inSettings ? 0 : 1)
                        // Hidden AppKit scroll documents can still win SwiftUI
                        // accessibility hit tests. Keep the original layout and
                        // editor, but move its hit region outside this window.
                        .offset(x: inSettings ? -bounds.size.width : 0)
                    }
                    if inSettings {
                        VStack(alignment: .leading, spacing: 0) {
                            pageHeader(layout: layout).frame(minHeight: layout.headerHeight)
                            content(for: navigation.page, layout: layout)
                                // Keep the native grouped rows, with a single
                                // window material behind every preference page.
                                .scrollContentBackground(.hidden)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("preferences-content")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .environment(\.workbenchLayout, layout)
            // The window reference only needs attachment, never a hit region.
            .background(WindowReference(navigation: navigation, opacity: material.materialOpacity, dark: colorScheme == .dark).frame(width: 0, height: 0))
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
            guard !host.configurationProtected else {
                domains?.permissions.scheduleRefresh()
                return
            }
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
            let shape = RoundedRectangle(cornerRadius: WorkbenchVisualPolicy.panelRadius, style: .continuous)
            let dark = colorScheme == .dark
            if solid || sidebarContrast == .increased || host.configuration.paneAppearance.highContrast {
                shape.fill(material.wash)
            } else {
                // One continuous wash over the native window blur. Neither the
                // sidebar nor the grid introduces another sampling surface.
                shape.fill(LinearGradient(colors: dark
                    ? [Color(red: 0.13, green: 0.17, blue: 0.24), Color(red: 0.09, green: 0.12, blue: 0.19)]
                    : [Color(red: 0.98, green: 0.99, blue: 1), Color(red: 0.78, green: 0.85, blue: 0.99)],
                    startPoint: .topLeading, endPoint: .bottomLeading))
                    .overlay(shape.fill(RadialGradient(colors: [.blue.opacity(dark ? 0.13 : 0.12), .clear],
                        center: UnitPoint(x: 0.51, y: -0.08), startRadius: 0, endRadius: 390)))
                    .overlay(shape.fill(RadialGradient(colors: [Color.purple.opacity(dark ? 0.09 : 0.105), .clear],
                        center: UnitPoint(x: 0.78, y: 0.47), startRadius: 0, endRadius: 360)))
                    .opacity(material.materialOpacity * (dark ? 0.73 : 0.84))
                    .allowsHitTesting(false)
            }
        }
        .modifier(ProductPermissionGuidanceOverlay(permissions: domains?.permissions))
        .environment(\.panelGlass, glass)
        .onAppear { updateWindowDisplay() }
        .onChange(of: screens) { _, _ in updateWindowDisplay() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { event in
            if event.object as? NSWindow === navigation.workWindow { updateWindowDisplay() }
        }
        .paneAppearance(host.configuration.paneAppearance)
        .nativeVerificationAccessibility()
    }

    private func recoverUnavailableDestination() {
        navigation.recoverUnavailableDestination(availablePages: availablePages)
    }


    private var sidebar: some View { Sidebar(owner: self) }

    private struct Sidebar: View {
        let owner: SettingsView
        @Environment(\.workbenchLayout) var layout
        private var navigation: SettingsNavigation { owner.navigation }
        @SettingsState private var backHover = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private func backButton(_ title: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .medium))
                    Text("返回" + title).lineLimit(1)
                }
                .padding(.horizontal, 12).frame(height: 34)
                .background {
                    Capsule().fill(.primary.opacity(backHover ? 0.07 : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: backHover)
                }
                .contentShape(Capsule())
            }.buttonStyle(.plain)
                .onHover { backHover = $0 }
                .accessibilityLabel("返回" + title)
                .accessibilityIdentifier("main-go-back")
                .padding(.leading, 2)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                // Back and the wordmark occupy one slot. Keep the first
                // section heading on the same baseline as the content group.
                Group {
                    if navigation.section == .settings {
                        let page = navigation.workspacePage
                        let emptyOrigin = page.section == .library && !owner.isAvailable(page)
                        backButton(emptyOrigin ? "仓库" : navigation.returnLabel) {
                            navigation.exitSettings(availablePages: owner.availablePages)
                        }.keyboardShortcut(.cancelAction)
                    } else if let title = navigation.backTitle {
                        backButton(title) { navigation.goBack() }
                    } else {
                        HStack(spacing: 8) {
                            BundledApplicationIconView().frame(width: 32, height: 32).accessibilityHidden(true)
                            Text("Nearpane").font(.system(size: 18, weight: .semibold))
                        }.padding(.leading, 7)
                    }
                }
                .frame(height: 34)
                .padding(.bottom, navigation.section == .settings ? layout.navigationInset - 2 : 2 * layout.navigationInset - 5)
                if navigation.section == .settings {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            sectionLabel("设置")
                            owner.navigationGroup(pages: [.general, .displays, .dimensions, .permissions, .data, .app])
                            let configurableModules = owner.settingsModules
                            if !configurableModules.isEmpty {
                                sectionLabel("模块偏好").padding(.top, 14)
                                ForEach(configurableModules) { manifest in
                                    owner.navigationButton(ModulePresentation.title(manifest), symbol: manifest.symbol,
                                        selected: navigation.moduleID == manifest.id,
                                        identifier: "main-module-nav-" + manifest.id, glyph: .module(manifest.id)) {
                                        navigation.selectModule(manifest.id)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            sectionLabel("仓库")
                            owner.navigationGroup(pages: [.screenshotArchive, .memoArchive, .tasksArchive,
                                                          .lyricReader, .voiceArchive, .wordArchive])
                        }
                    }
                    owner.navigationButton("模块", symbol: "square.grid.2x2", selected: navigation.section == .modules,
                                           identifier: "main-nav-modules", glyph: .modules) { navigation.select(.modules) }
                    owner.navigationButton("设置", symbol: "gearshape", selected: false,
                                           identifier: "main-nav-settings", glyph: .settings) { navigation.select(.settings) }
                }
            }
            .padding(.horizontal, navigation.section == .settings ? 12 : 14)
            .padding(.top, navigation.section == .settings ? 32 : 20 + 1.65 * layout.navigationInset)
            .padding(.bottom, layout.navigationInset)
            .background(Color.white.opacity(owner.solid ? 0 : (owner.colorScheme == .dark ? 0.025 : 0.27) * owner.material.materialOpacity))
        }

        private func sectionLabel(_ label: String) -> some View {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                .padding(.leading, 12).padding(.bottom, 5).accessibilityAddTraits(.isHeader)
        }
    }

    private var settingsModules: [ModuleManifest] {
        let configurable = Set([BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.clock])
        return host.registry.preferences.compactMap { preference in
            return host.registry.manifests.first { $0.id == preference.id && configurable.contains($0.id) }
        }.filter { manifest in
            switch manifest.id {
            case BuiltinCatalog.voice: return isAvailable(.voice)
            case BuiltinCatalog.screenshots: return isAvailable(.tray)
            case BuiltinCatalog.lyrics: return isAvailable(.lyrics)
            default: return true
            }
        }
    }

    private var emptyLibrary: Bool {
        navigation.section == .library && !availablePages.contains { $0.section == .library }
    }

    private var pageTitle: String {
        if emptyLibrary { return "仓库" }
        if navigation.showsGettingStarted { return GettingStartedLanguage.preferred().pageTitle }
        if navigation.page == .lyricReader { return navigation.page.navigationLabel }
        if navigation.page == .data, dataStorage != nil { return "数据与存储" }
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

    private struct NavigationRowFinish: ViewModifier {
        let selected: Bool
        @SettingsState private var hovering = false
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.accessibilityReduceTransparency) private var opaque
        @Environment(\.paneAppearance) private var appearance

        func body(content: Content) -> some View {
            let dark = scheme == .dark
            let solid = opaque || appearance.opaque
            content.background {
                if selected {
                    Capsule().fill(.white.opacity(dark ? 0.13 : (solid ? 1 : 0.58)))
                        .overlay(Capsule().strokeBorder(.white.opacity(dark ? 0.22 : 0.86), lineWidth: 0.9))
                        .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
                        .shadow(color: .blue.opacity(0.07), radius: 6, y: 4)
                        .allowsHitTesting(false)
                } else {
                    Capsule().fill(Color.primary.opacity(hovering ? (dark ? 0.065 : 0.045) : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
                        .allowsHitTesting(false)
                }
            }
            .onHover { hovering = $0 }
        }
    }

    private func pageHeader(layout: WorkbenchLayout) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(pageTitle).font(.system(size: 23, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if navigation.page == .displays {
                    PlacementMonitorMenu(host: host, screens: screens, placementChanged: placementChanged)
                } else if !emptyLibrary { headerAction }
            }
            if navigation.moduleID == BuiltinCatalog.desktop, availableSpacesPages.count > 1 {
                Picker("空间调度页面", selection: Binding(get: { navigation.page }, set: { navigation.page = $0 })) {
                    ForEach(availableSpacesPages) { page in
                        Text(page == .windowManagement ? "调度" : page == .desktop ? "窗口显示" : "规则").tag(page)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 340)
                    .accessibilityLabel("空间调度页面")
                    .accessibilityIdentifier("module-spaces-pages")
            }
            if host.configurationProtected || host.configurationSaveFailed {
                let protectedNotice = navigation.page == .modules ? ModuleSwitchCoordinator.protectedMessage
                    : "无法读取主设置，已暂停写入主配置。请检查资料目录后重新打开 Nearpane。"
                Label(host.configurationProtected ? protectedNotice : "设置尚未保存，请检查资料目录。",
                      systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.orange)
            }
        }.padding(.horizontal, navigation.section == .settings ? 24 : layout.gutter).padding(.vertical, 12)
    }

    @ViewBuilder private var headerAction: some View {
        if let id = navigation.moduleID {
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
            #if canImport(NearpaneVoice)
            if let domains {
                VoiceArchiveTools(module: domains.voice) { navigation.showModule(BuiltinCatalog.voice) }
            }
            #endif
        }
    }

    #if canImport(NearpaneVoice)
    struct VoiceArchiveTools: View {
        let module: VoiceModule
        let openSettings: () -> Void

        var body: some View {
            HStack(spacing: 10) {
                VoiceArchiveSearch(module: module)
                Button(action: openSettings) {
                    Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
                        .warehouseToolTarget()
                        .frame(width: 32, height: 32).modifier(LibrarySearchChrome())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).help("语音设置").accessibilityLabel("语音设置")
                .accessibilityIdentifier("archive-voice-settings")
            }
        }
    }
    #endif

    @ViewBuilder private func navigationGroup(pages: [SettingsPage]) -> some View {
        ForEach(pages.filter { isAvailable($0) }) { page in
            let warning = page == .displays ? domains?.boundary?.actionableAdjustmentIssue : nil
            navigationButton(page == .data && dataStorage != nil ? "数据与存储" : page.navigationLabel, symbol: page.symbol, selected: navigation.page == page,
                             identifier: "settings-nav-" + page.rawValue, glyph: page.artwork, warning: warning) {
                navigation.page = page
            }
        }
    }

    private func navigationButton(_ title: String, symbol: String, selected: Bool,
                                  identifier: String, glyph: WorkbenchGlyph.Kind? = nil, warning: String? = nil,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let settings = navigation.section == .settings
            let active = selected && sidebarContrast != .increased && !host.configuration.paneAppearance.highContrast
            HStack(spacing: settings ? 8 : 9) {
                ModuleWindowGlyph(kind: glyph, size: settings ? 19 : 21, fallback: symbol)
                    .foregroundStyle(active ? Color.white : Color(nsColor: SidebarTextColor.primary))
                    .shadow(color: active ? .black.opacity(0.24) : .clear, radius: 1, y: 1)
                    .frame(width: settings ? 28 : 32, height: settings ? 28 : 32)
                    .background {
                        if active {
                            let tint = host.configuration.accent.color
                            Circle().fill(LinearGradient(colors: [.cyan.opacity(0.5), tint, .indigo.opacity(0.68)],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing))
                                .overlay(Circle().fill(RadialGradient(colors: [.white.opacity(0.66), .clear],
                                    center: UnitPoint(x: 0.25, y: 0), startRadius: 0, endRadius: 16)))
                                .overlay(Circle().strokeBorder(.white.opacity(0.82)))
                                .shadow(color: tint.opacity(0.35), radius: 5, y: 2)
                        }
                    }
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 14, weight: selected ? .semibold : .medium)).lineLimit(1)
                    .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                Spacer(minLength: 0)
                if let warning {
                    Image(systemName: "exclamationmark.triangle")
                        .help(warning).accessibilityLabel("窗口避让需要处理")
                }
            }
            .padding(.horizontal, settings ? 8 : 10).frame(height: settings ? 36 : 46)
            .modifier(NavigationRowFinish(selected: selected))
            .overlay {
                if selected && (sidebarContrast == .increased || host.configuration.paneAppearance.highContrast) {
                    Capsule().strokeBorder(.primary, lineWidth: 1).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier(identifier)
    }

    private var availableSpacesPages: [SettingsPage] {
        [.windowManagement, .desktop, .windowRules].filter { isAvailable($0) }
    }

    var availablePages: [SettingsPage] { SettingsPage.allCases.filter { isAvailable($0) } }

    /// A single card or sidebar destination needs one eligibility check,
    /// not a complete rescan of every module and page for each item.
    private func isAvailable(_ page: SettingsPage) -> Bool {
        if host.isPublicRelease {
            switch page {
            case .wordArchive, .windowManagement, .windowRules, .desktop, .diagnostics:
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
        case .module:
            return navigation.moduleID.map { id in
                host.registry.manifests.contains { $0.id == id && $0.capabilities.settings }
            } ?? false
        case .windowManagement, .windowRules, .desktop: return moduleEnabled(BuiltinCatalog.desktop)
        case .lyrics, .lyricReader:
            #if canImport(NearpaneLyricsModule)
            return domains?.lyrics != nil && (page == .lyrics || moduleArchiveAvailable(BuiltinCatalog.lyrics))
            #else
            return false
            #endif
        case .diagnostics: return false
        case .data: return dataStorage != nil || (!host.isPublicRelease && profileImport != nil)
        case .app: return applicationServices != nil
        default: return true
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

    @ViewBuilder private func content(for page: SettingsPage, layout: WorkbenchLayout) -> some View {
        if page.section == .library && !availablePages.contains(where: { $0.section == .library }) {
            VStack(spacing: 16) {
                MainWindowEmptyState(symbol: "tray", title: "暂时没有启用的资料库",
                    message: "已有资料会继续保留。可在「模块」中查看历史资料或重新启用。")
                Button("查看模块") { navigation.select(.modules) }
                    .accessibilityIdentifier("empty-library-modules")
            }.padding(24)
        } else if page == .data && host.isPublicRelease && dataStorage == nil {
            Button("打开仓库", action: navigation.showLibrary).padding(24)
        } else if !availablePages.contains(page) {
            MainWindowEmptyState(symbol: "square.grid.2x2", title: "此版本未提供这个模块",
                                 message: "请在「模块」中选择可用的工具。已有资料会继续保留。")
        } else {
            pageContent(for: page, layout: layout)
        }
    }

    @ViewBuilder private func pageContent(for page: SettingsPage, layout: WorkbenchLayout) -> some View {
        switch page {
        case .voiceArchive:
            #if canImport(NearpaneVoice)
            if let domains { VoiceArchiveView(module: domains.voice, pasteboard: domains.workbenchPasteboard, inlineSearch: false, openSettings: { navigation.showModule(BuiltinCatalog.voice) }).padding(.horizontal, layout.gutter).padding(.bottom, 12) }
            #else
            EmptyView()
            #endif
        case .screenshotArchive:
            #if canImport(NearpaneTray)
            if let domains {
                ScreenshotArchiveView(module: domains.tray, openSettings: { navigation.showModule(BuiltinCatalog.screenshots) },
                                      navigation: navigation.screenshotArchive).padding(.horizontal, layout.gutter).padding(.bottom, 12)
            }
            #else
            EmptyView()
            #endif
        case .general:
            MainWindowGeneralSettings(host: host, menuVisibilityChanged: menuVisibilityChanged,
                                      permissions: domains?.permissions)
        case .modules: ModuleManagementView(host: host, modules: domains, switches: moduleSwitches,
            open: { navigation.showModuleContent($0) }, canOpen: { id in
                let page = SettingsNavigation.contentPage(for: id)
                return page == .module ? host.registry.manifests.contains { $0.id == id && $0.capabilities.settings } : isAvailable(page)
            }, initialModuleID: navigation.workspaceModuleID, prepareVoice: { navigation.showModule(BuiltinCatalog.voice) })
        case .module:
            if navigation.moduleID == BuiltinCatalog.clock {
                Form {
                    Section {
                        moduleHealth(BuiltinCatalog.clock)
                        ClockDetails(host: host)
                    }
                }.formStyle(.grouped)
            } else { genericModule }
        case .lyrics, .lyricReader:
            #if canImport(NearpaneLyricsModule)
            if let lyrics = domains?.lyrics {
                if page == .lyricReader {
                    WorkbenchLyricsReader(lyrics: lyrics, model: lyrics.module.model, position: navigation.lyricReading)
                } else {
                    HostLyricsManagementView(lyrics: lyrics, page: navigation.lyricsPage, openPermissions: navigation.showPermissions)
                }
            }
            #else
            EmptyView()
            #endif
        case .memoArchive, .tasksArchive, .wordArchive:
            if let notebook = domains?.notebook {
                NotebookLibraryView(notebook: notebook, kind: page == .wordArchive ? .vocabulary : (page == .tasksArchive ? .tasks : .notes), navigation: navigation)
                    .id(page)
            }
        case .permissions:
            MainWindowPermissions(host: host, domains: domains, navigation: navigation,
                                  canUseModule: moduleArchiveAvailable)
        case .data:
            if let dataStorage { dataStorage } else { dataManagement }
        case .voice:
            #if canImport(NearpaneVoice)
            if let domains {
                VoiceInputSettings(module: domains.voice, textSize: AnyView(
                    ModuleTextSizeSettings(host: host, screens: screens, scope: .voice, stillCurrent: inventory.contains)),
                    microphoneSettings: domains.permissions.microphoneSettings())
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
                                     dismiss: dismissSpaces, stillCurrent: inventory.contains, previewExposure: previewExposure,
                                     windowDisplayID: materialDisplayID)
        case .windowRules: WorkspacePolicySettings(host: host)
        case .windowManagement:
            if let manager = domains?.workRect {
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

    @ViewBuilder private func moduleHealth(_ id: String) -> some View {
        if let state = ModulePresentation.status(host.registry.states[id] ?? .available) {
            HStack {
                Text(state).font(.callout).foregroundStyle(.secondary)
                if host.registry.states[id] == .degraded {
                    Button("重新启动") { Task { await moduleSwitches.setEnabled(id, true, host: host, modules: domains) } }
                        .disabled(!moduleSwitches.canSetEnabled(true, host: host))
                }
            }
        }
    }

    @ViewBuilder private var genericModule: some View {
        if let id = navigation.moduleID,
           let manifest = host.registry.manifests.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(manifest.summary).font(.callout).foregroundStyle(.secondary)
                    moduleHealth(id)
                    if let library = manifest.capabilities.library {
                        Button { openLibrary(library) } label: { Label("在仓库中查看内容", systemImage: "tray.full") }
                    }
                    Text("外观和尺寸沿用 Nearpane 的全局设置。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("外观", action: navigation.showAppearance).font(.callout)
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
                Text(host.isPublicRelease ? "语音原音和文字、截图、本地歌词与随手记保存在 Nearpane 的资料中。停用或删除模块不会清除这些内容。" : "语音、截图与随手记保存在当前 Nearpane 资料中。停用模块不会清除这些内容。")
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

private extension SettingsPage {
    var hasLibraryToolbar: Bool {
        switch self {
        case .screenshotArchive, .memoArchive, .tasksArchive, .lyricReader: true
        default: false
        }
    }
}

private struct WindowReference: NSViewRepresentable {
    let navigation: SettingsNavigation
    let opacity: Double
    let dark: Bool
    final class Anchor: NSView {
        weak var navigation: SettingsNavigation?
        var opacity = 1.0
        var dark = false
        func refresh() {
            (window?.contentView as? MainWindowBackdrop)?.apply(opacity: opacity, dark: dark)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { navigation?.workWindow = window; refresh() }
        }
    }
    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.navigation = navigation
        return anchor
    }
    func updateNSView(_ view: Anchor, context: Context) {
        view.navigation = navigation
        view.opacity = opacity
        view.dark = dark
        view.refresh()
    }
}
