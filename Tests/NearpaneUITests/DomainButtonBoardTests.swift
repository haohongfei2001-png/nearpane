import AppKit
import SwiftUI
import Testing
import NearpaneCore
#if canImport(NearpaneLyricsModule)
import NearpaneLyricsModule
import LyricUI
#endif

@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DomainButtonBoardTests {
    @Test func railTransposesEveryKeyWithoutShrinkingTargets() {
        for count in 1...9 {
            let rail = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68)
            let row = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 240)
            #expect(rail.width == row.height && rail.height == row.width)
            #expect(rail.width == 68)
            #expect(rail.height == Double(max(count, 4) * 58 + 8))
            for (index, key) in rail.frames.enumerated() {
                let original = row.frames[index]
                #expect(key == SurfaceRect(x: original.y, y: original.x, width: 56, height: 56))
            }
        }
    }

    private let preferences: [ModulePreference] = [
        .init(id: BuiltinCatalog.memo, enabled: true),
        .init(id: BuiltinCatalog.desktop, enabled: true, pinned: false)
    ]
    private let overflowPreferences: [ModulePreference] = [
        .init(id: BuiltinCatalog.memo, enabled: true),
        .init(id: BuiltinCatalog.desktop, enabled: true, pinned: false),
        .init(id: BuiltinCatalog.voice, enabled: true),
        .init(id: BuiltinCatalog.screenshots, enabled: true),
        .init(id: BuiltinCatalog.tasks, enabled: true, pinned: false),
        .init(id: BuiltinCatalog.clock, enabled: true, pinned: false)
    ]

    #if canImport(NearpaneLyricsModule)
    @Test func sourceWithoutPlaybackOffersNoUnusableActions() async throws {
        let panel = makePanel(selection: DualSurfaceSelection(), width: 360)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "lyrics-empty-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            panel.orderOut(nil); panel.close()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let view = NSHostingView(rootView: LyricAuxiliaryView(model: model, page: .source, embedded: true)
            .frame(width: 360, height: 220).environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        panel.contentView = view
        panel.setContentSize(NSSize(width: 360, height: 220))
        _ = try await requireNode("lyrics-empty-status", in: panel)
        let actions = Set(Self.nodes(in: panel).compactMap { Self.identifier($0) })
        #expect(actions.isDisjoint(with: ["lyrics-empty-import", "lyrics-empty-retry", "lyrics-empty-candidates"]))
    }
    #endif

    @Test(arguments: [420.0, 613.0])
    func placementActionsStayInsideTheCenteredPreview(width: Double) async throws {
        let panel = makePanel(selection: DualSurfaceSelection(), width: width)
        defer { panel.orderOut(nil); panel.close() }
        let screen = ScreenGeometry(id: "wide", frame: .init(width: 1600, height: 1000),
                                    visibleFrame: .init(width: 1600, height: 1000))
        let hosting = NSHostingView(rootView:
            PlacementMiniature(screen: screen, edge: .left, thickness: 200, avoids: true, select: { _ in })
                .frame(width: width, height: 160).environment(\.accessibilityEnabled, true))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setContentSize(NSSize(width: width, height: 160))
        let picker = try await requireNode("sidebar-position", in: panel)
        let selector = NSSelectorFromString("accessibilityFrame")
        try #require(picker.responds(to: selector))
        typealias ReadFrame = @convention(c) (AnyObject, Selector) -> NSRect
        let frame = unsafeBitCast(picker.method(for: selector), to: ReadFrame.self)(picker, selector)
        #expect(abs(frame.midX - panel.frame.midX) <= 1)
        #expect(abs(frame.width - 256) <= 1)
        #expect(panel.frame.insetBy(dx: -1, dy: -1).contains(frame))
    }

    @Test(arguments: [CGFloat(1), CGFloat(2)])
    func selectionOutweighsHoverAndKeepsPressedSymbolsLegible(scale: CGFloat) throws {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let dark = scheme == .dark
            // Sample the actual selector paint, including the held overlay.
            // A white disk on white glass used to disappear in this state.
            func sample(selected: Bool, hovered: Bool, pressed: Bool = false) throws -> Color.Resolved {
                let style = SidebarKeyStyle(selected: selected, hovered: hovered)
                let renderer = ImageRenderer(content:
                    Color(white: dark ? 0.25 : 0.96)
                        .overlay { style.feedback(pressed: pressed) }
                        .frame(width: 56, height: 56)
                        .environment(\.colorScheme, scheme)
                        .environment(\.displayScale, scale))
                renderer.scale = scale
                // Sample the opaque centre in a named sRGB bitmap. AppKit's
                // calibrated colorAt conversion can remap an sRGB byte twice.
                let image = try #require(renderer.cgImage)
                let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
                let pixel = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                pixel.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2,
                                             width: image.width, height: image.height))
                let bytes = try #require(pixel.data).assumingMemoryBound(to: UInt8.self)
                try #require(bytes[3] == 255)
                return .init(red: Float(bytes[0]) / 255, green: Float(bytes[1]) / 255, blue: Float(bytes[2]) / 255)
            }
            let idle = try sample(selected: false, hovered: false)
            let hover = try sample(selected: false, hovered: true)
            let selected = try sample(selected: true, hovered: false)
            let activeHover = try sample(selected: true, hovered: true)
            let held = try sample(selected: true, hovered: true, pressed: true)
            let sign: Float = dark ? 1 : -1
            #expect(sign * (hover.red - idle.red) > 0.01)
            #expect(sign * (selected.red - hover.red) > 0.03)
            #expect(sign * (held.red - selected.red) > 0.01)
            #expect(sign * (activeHover.red - selected.red) > 0.004)
            #expect(sign * (held.red - activeHover.red) > 0.004)
            func luminance(_ c: Color.Resolved) -> Float {
                0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue
            }
            for accent in ProductAccent.allCases {
                let ink = BoardSymbolStyle(accent: accent.color, fallback: .primary)
                    .resolve(in: environment).resolve(in: environment)
                for surface in [selected, activeHover, held] {
                    let a = luminance(ink), b = luminance(surface)
                    let ratio = (max(a,b) + 0.05) / (min(a,b) + 0.05)
                    #expect(ratio >= 3, "\(accent) in \(scheme), plate \(surface)")
                }
            }
        }
    }

    @Test func idleTrayOffersAnAccessibleCollapseButtonBesideTheCamera() async throws {
        _ = NSApplication.shared
        var config = HostConfiguration()
        config.modules = BuiltinCatalog.manifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics].contains($0.id))
        }
        let host = HostSession(store: MemoryConfigurationStore(config))
        await host.start()
        defer { host.stop() }
        let display = SurfaceDisplay()
        display.content = .toolsOnly
        display.presentationEdge = .right
        let id = "tray-collapse-workspace"
        let panel = makePanel(selection: display.domainSelection, host: host)
        defer { panel.orderOut(nil); panel.close() }
        let size = CGSize(width: 240, height: 400)
        panel.setContentSize(size)
        let view = NSHostingView(rootView: EdgeSurfaceView(host: host, modules: nil, display: display)
            .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        view.frame = CGRect(origin: .zero, size: size)
        panel.contentView = view
        display.domainSelection.selectManually(BuiltinCatalog.screenshots)
        _ = try await requireNode(id, in: panel)
        let native = try #require(Self.nativeViews(view).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == id })
        #expect(native.isEnabled && native.accessibilityLabel() == "收起截图板")
        // The AppKit backing layer rounds the SwiftUI clip out to pixels.
        let pixel = 1 / panel.backingScaleFactor
        let visible = native.visibleRect.intersection(native.bounds)
        #expect(abs(native.bounds.width - 44) <= pixel && abs(native.bounds.height - 20) <= pixel)
        #expect(visible.width >= 44 - pixel && visible.height >= 20 - pixel)
        #expect(native.accessibilityPerformPress())
        #expect(display.domainSelection.activeModuleID == nil)
    }

    @Test func moduleRecoveryRouteMatchesTheActualAvailableRecoveryAction() {
        #expect(ModuleRecoveryRoute.resolve(isPublicModule: true, isInstalled: false,
            requiresApplicationReplacement: true, hasBundledArchive: true) == .obtainCompleteApplication)
        #expect(ModuleRecoveryRoute.resolve(isPublicModule: true, isInstalled: false,
            requiresApplicationReplacement: false, hasBundledArchive: true) == .reinstallBundled)
        #expect(ModuleRecoveryRoute.resolve(isPublicModule: true, isInstalled: false,
            requiresApplicationReplacement: false, hasBundledArchive: false) == .retryDownload)
        #expect(ModuleRecoveryRoute.resolve(isPublicModule: true, isInstalled: true,
            requiresApplicationReplacement: false, hasBundledArchive: false) == .restart)
        #expect(ModuleRecoveryRoute.resolve(isPublicModule: false, isInstalled: false,
            requiresApplicationReplacement: true, hasBundledArchive: true) == .restart)
    }

    @Test func additionalToolsStayOnTheScrollableBoardWithoutAMoreButton() async throws {
        let selection = DualSurfaceSelection()
        let panel = makePanel(selection: selection, preferences: overflowPreferences)
        defer { panel.orderOut(nil); panel.close() }
        let key = try await requireNode("nearpane-domain-" + BuiltinCatalog.desktop, in: panel)
        #expect(Self.press(key))
        #expect(selection.activeModuleID == BuiltinCatalog.desktop && selection.manuallySelected)
        let ids = Set(Self.nodes(in: panel).compactMap { Self.identifier($0) })
        #expect(!ids.contains("nearpane-domain-more"))
        #expect(!ids.contains("nearpane-domain-overflow-board"))
        #expect(Self.press(key))
        #expect(selection.activeModuleID == nil)
    }

    @Test func anAutomaticallyPresentedFavoriteStillClosesOnItsDirectRepeat() async throws {
        let selection = DualSurfaceSelection()
        selection.presentAutomatically(BuiltinCatalog.memo)
        let panel = makePanel(selection: selection)
        defer { panel.orderOut(nil); panel.close() }
        let favorite = try await requireNode("nearpane-domain-" + BuiltinCatalog.memo, in: panel)
        #expect(Self.press(favorite))
        #expect(selection.activeModuleID == nil && !selection.manuallySelected)
    }

    @Test(arguments: [220.0, 240, 280, 420])
    func stableSelectorKeepsOnlyManualToolsAtSupportedWidths(width: Double) async throws {
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks]
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { RecoveryMusicModule() }], publicRelease: true)
        host.registry.restore((ids + [BuiltinCatalog.lyrics, BuiltinCatalog.files]).map {
            ModulePreference(id: $0, enabled: true)
        })
        let selection = DualSurfaceSelection()
        let source = WorkbenchComposition(host: host, modules: nil, display: nil, selection: selection)
        #expect(Set(source.preferences.map(\.id)) == Set(ids))
        let panel = makePanel(selection: selection, host: host, preferences: source.preferences, width: width)
        defer { panel.orderOut(nil); panel.close() }
        for id in ids {
            let button = try await requireNode("nearpane-domain-" + id, in: panel)
            #expect(Self.press(button))
            #expect(selection.activeModuleID == id)
            #expect(Self.press(button))
            let afterRepeat = id == BuiltinCatalog.screenshots ? id : nil
            #expect(selection.activeModuleID == afterRepeat)
        }
        let forbidden = ["nearpane-domain-more", "nearpane-domain-" + BuiltinCatalog.lyrics,
                         "nearpane-domain-" + BuiltinCatalog.files]
        #expect(!Self.nodes(in: panel).contains { forbidden.contains(Self.identifier($0) ?? "") })
    }

    #if canImport(NearpaneTray)
    @Test func browsingOnlyScreenshotButtonOpensAndClosesWithoutCapture() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Riftlet"), withIntermediateDirectories: true)
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        let id = BuiltinCatalog.screenshots
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [id: { RecoveryMusicModule() }])
        try await host.registry.setEnabled(id, true)
        defer { host.registry.stopAll() }
        modules.tray.setBuiltInCaptureEnabled(false)
        try #require(modules.tray.builtInCaptureDisabled)
        let selection = modules.domainSelection
        let panel = makePanel(selection: selection, host: host,
            preferences: [.init(id: id, enabled: true)], modules: modules)
        defer { panel.orderOut(nil); panel.close() }
        let key = try await requireNode("nearpane-domain-" + id, in: panel)
        #expect(Self.press(key))
        #expect(selection.activeModuleID == id && !modules.tray.captureSessionActive)
        #expect(Self.press(key))
        #expect(selection.activeModuleID == nil && !modules.tray.captureSessionActive)
        await modules.finishStopping()
    }
    #endif

    @Test func protectedSettingsShowNoFullscreenOptInOrAutomaticAccessibilityRequest() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("host-configuration.json")
        var future = HostConfiguration()
        future.version += 1
        let bytes = try JSONEncoder().encode(future)
        try bytes.write(to: file)
        let host = HostSession(store: FileConfigurationStore(url: file, activeProfile: true),
                               includeSampleModules: false, publicRelease: true)
        await host.start()
        defer { host.stop() }
        let modules = EmbeddedModules(support: root, testSession: root)
        let panel = makePanel(selection: DualSurfaceSelection(), host: host, width: 320)
        defer { panel.orderOut(nil); panel.close() }
        let view = NSHostingView(rootView: FullscreenToolPreferencesView(host: host, display: "example"))
        panel.contentView = view
        try #require(host.configurationProtected && modules.boundary == nil)
        let limit = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < limit {
            view.layoutSubtreeIfNeeded()
            if Self.nativeViews(view).contains(where: { $0 is NSSwitch }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let control = try #require(Self.nativeViews(view).compactMap { $0 as? NSSwitch }.first)
        #expect(control.state == .off && !control.isEnabled)
        #expect(!host.panelPresentationSettings(on: "example").fullscreenTools.enabled)
        #expect(!modules.permissionRequirements(host: host).contains { $0.id == .accessibility })
        #expect(modules.permissionManagementRequirements(host: host).contains { $0.id == .accessibility })
        #expect(try Data(contentsOf: file) == bytes)
        await modules.finishStopping()
    }

    @Test func cameraFromMinimizedSelectorRemainsAnActionAndProtectsItsWorkspace() async throws {
        let selection = DualSurfaceSelection()
        selection.setMinimized(true)
        let panel = makePanel(selection: selection, preferences: [
            .init(id: BuiltinCatalog.memo, enabled: true),
            .init(id: BuiltinCatalog.screenshots, enabled: true)
        ], width: WorkbenchViewport.columnWidth)
        defer { panel.orderOut(nil); panel.close() }
        let camera = try await requireNode("nearpane-domain-" + BuiltinCatalog.screenshots, in: panel)
        for _ in 0..<2 {
            #expect(Self.press(camera))
            #expect(selection.activeModuleID == BuiltinCatalog.screenshots && selection.prefersColumn)
            #expect(selection.manuallySelected)
            #expect(!selection.presentAutomatically(BuiltinCatalog.memo))
        }
        let memo = try await requireNode("nearpane-domain-" + BuiltinCatalog.memo, in: panel)
        #expect(Self.press(memo))
        #expect(selection.activeModuleID == BuiltinCatalog.memo && selection.prefersColumn)
        #expect(Self.press(memo))
        #expect(selection.activeModuleID == nil && selection.prefersColumn)
    }

    @Test(arguments: [true, false])
    func workbenchRoutesNativeModuleActionsThroughTheSettingsOverlay(compact: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        var config = HostConfiguration()
        config.modules = [BuiltinCatalog.memo, BuiltinCatalog.screenshots].map { .init(id: $0, enabled: true) }
        let file = root.appendingPathComponent("host-configuration.json")
        let store = FileConfigurationStore(url: file)
        try await store.save(config)
        let host = modules.makeHost(store: store)
        await host.start()
        defer { if host.isRunning { host.stop() } }
        modules.permissions.start(presentAutomaticGuidance: false) { [] }
        defer { modules.permissions.stop() }
        let nav = SettingsNavigation()
        nav.showModules()
        let inventory = SettingsScreenInventory()
        inventory.update([.init(id: "example", frame: .init(width: 1512, height: 982),
                                visibleFrame: .init(width: 1512, height: 950))])
        var menuChanges: [Bool] = []
        let settings = SettingsView(host: host, inventory: inventory,
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules,
            menuVisibilityChanged: { menuChanges.append($0) }, placementChanged: {})
        let panel = makePanel(selection: DualSurfaceSelection(), host: host)
        defer { panel.orderOut(nil); panel.close() }
        let view = NSHostingView(rootView: settings
            .environment(\.accessibilityEnabled, true))
        view.sizingOptions = []
        view.safeAreaRegions = []
        let backdrop = MainWindowBackdrop(content: view)
        panel.contentView = backdrop
        panel.setContentSize(compact ? NSSize(width: 740, height: 520) : NSSize(width: 920, height: 660))
        let open = "module-open-" + (compact ? BuiltinCatalog.memo : BuiltinCatalog.screenshots)
        let toggle = "module-enabled-" + BuiltinCatalog.memo
        func invoke(_ id: String) async throws {
            let node = try await requireNode(id, in: panel)
            _ = Self.press(node)
            try await Task.sleep(for: .milliseconds(60))
            view.layoutSubtreeIfNeeded()
        }
        try await invoke(open)
        try #require(nav.page == (compact ? .memoArchive : .screenshotArchive))
        #expect(nav.workWindow === panel)
        try await invoke("main-go-back")
        try #require(nav.page == .modules)
        // Exercise both placement choices on the actual control, then read
        // the saved preference before leaving the module page.
        let entryID = "module-entry-" + BuiltinCatalog.memo
        for menu in [true, false] {
            _ = try await requireNode(entryID, in: panel)
            let popup = try #require(Self.nativeViews(view).compactMap { $0 as? NSPopUpButton }
                .first { $0.accessibilityIdentifier() == entryID })
            #expect(popup.isEnabled && popup.accessibilityLabel() == "记事本入口位置")
            #expect(popup.bounds.width >= 44 && popup.bounds.height >= 44)
            #expect(popup.imagePosition == .imageOnly && popup.selectedItem?.image != nil)
            #expect(popup.toolTip?.contains("记事本入口位置") == true)
            #expect(popup.itemTitles == ["按钮板", "状态栏菜单"])
            popup.selectItem(at: menu ? 1 : 0)
            try #require(popup.sendAction(popup.action, to: popup.target))
            try await settle {
                host.configuration.modules.first { $0.id == BuiltinCatalog.memo }?.inStatusMenu == menu
                    && host.hasSavedModuleState(BuiltinCatalog.memo, enabled: true)
            }
            let snapshot = try await FileConfigurationStore(url: file).load()
            #expect(snapshot.modules.first { $0.id == BuiltinCatalog.memo }?.inStatusMenu == menu)
        }
        let settingsButton = try await requireNode("main-nav-settings", in: panel)
        #expect(Self.value(settingsButton, "accessibilityLabel") as? String == "设置")
        try await invoke("main-nav-settings")
        try #require(nav.section == .settings)
        let menuBefore = host.configuration.showsMenuBarIcon
        try await invoke("settings-menu-bar-icon")
        func settle(_ done: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while !done(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(done())
        }
        // The store publishes its snapshot before the settings callback resumes.
        try await settle { host.configuration.showsMenuBarIcon != menuBefore && !menuChanges.isEmpty }
        #expect(host.configuration.showsMenuBarIcon != menuBefore)
        #expect(menuChanges == [!menuBefore])
        try await invoke("settings-nav-dimensions")
        _ = try await requireNode("nearpane-accent", in: panel)
        try await invoke("settings-nav-displays")
        try #require(nav.page == .displays)
        let position = try await requireNode("sidebar-position", in: panel)
        #expect(Self.value(position, "accessibilityLabel") as? String == "停靠位置")
        let slider = try #require(Self.nativeViews(view).compactMap { $0 as? NSSlider }
            .first { $0.accessibilityIdentifier() == "sidebar-width" })
        let widthBefore = slider.doubleValue
        _ = slider.accessibilityPerformIncrement()
        try await settle {
            WorkbenchVisualPolicy.width(in: 1512, settings: host.configuration.displays["example"] ?? .init()) > widthBefore
        }
        #expect(slider.doubleValue > widthBefore)
        let width = WorkbenchVisualPolicy.width(in: 1512, settings: try await store.load().displays["example"] ?? .init())
        #expect(width == slider.doubleValue)
        let choices: [(SurfaceEdge, String)] = [(.left, "左侧"), (.top, "上方"), (.bottom, "下方"), (.right, "右侧")]
        for (edge, label) in choices {
            let buttons = Self.nodes(in: panel).filter { Self.value($0, "accessibilityRole") as? String == "AXRadioButton" }
            let choice = try #require(buttons.first {
                Self.value($0, "accessibilityLabel") as? String == label || Self.value($0, "accessibilityTitle") as? String == label
            }, "Missing \(label) in \(buttons.count) native choices")
            _ = Self.press(choice)
            try await settle { host.configuration.displays["example"]?.edge == edge }
            #expect(try await store.load().displays["example"]?.edge == edge)
            view.layoutSubtreeIfNeeded()
        }
        let current = (host.configuration.displays["example"] ?? DisplaySettings()).fullscreenTools.enabled
        // A 20 pt switch can sit between both rows of a 24 pt AX sampling grid.
        // Require a hit at the center of the visible native control itself.
        let switches = Self.nativeViews(view).compactMap { $0 as? NSSwitch }
        let toggleNode = try #require(switches.compactMap { control -> NSObject? in
            let center = NSPoint(x: control.bounds.midX, y: control.bounds.midY)
            let local = control.convert(center, to: view)
            guard view.visibleRect.contains(local), control.visibleRect.contains(center) else { return nil }
            let point = panel.convertPoint(toScreen: view.convert(local, to: nil))
            return view.accessibilityHitTest(point) as? NSObject
        }.first { Self.identifier($0) == "np.fullscreen.enabled" })
        #expect(Self.value(toggleNode, "accessibilityLabel") as? String == "全屏时显示纵向按钮板")
        _ = Self.press(toggleNode)
        try await settle { host.configuration.displays["example"]?.fullscreenTools.enabled == !current }
        #expect(host.configuration.displays["example"]?.fullscreenTools.enabled == !current)
        try await invoke("settings-nav-permissions")
        try #require(nav.page == .permissions)
        // Page selection starts asynchronous system reads. Wait for the
        // actual snapshot without a new refresh or a forced layout in the
        // loading state. Keep the separate two-second native AX assertion.
        let permissionDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while modules.permissions.states[.accessibility] == nil && ContinuousClock.now < permissionDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(modules.permissions.states[.accessibility] != nil,
            "System permission read did not finish on the visible settings page")
        try #require(nav.page == .permissions && panel.isVisible)
        _ = try await requireNode("settings-permission-accessibility", in: panel)
        try await invoke("main-go-back")
        try #require(nav.page == .modules)
        try await invoke(toggle)
        // Disabling the live board can precede the asynchronous configuration save.
        try await settle { host.hasSavedModuleState(BuiltinCatalog.memo, enabled: false) }
        #expect(host.registry.states[BuiltinCatalog.memo] == .disabled)
        #expect(panel.contentView === backdrop && view.superview === backdrop && view.window === panel)
        let reopened = try await FileConfigurationStore(url: file).load()
        #expect(reopened.showsMenuBarIcon == !menuBefore)
        #expect(reopened.displays["example"]?.fullscreenTools.enabled == !current)
        #expect(reopened.displays["example"]?.edge == .right)
        #expect(WorkbenchVisualPolicy.width(in: 1512, settings: reopened.displays["example"] ?? .init()) == width)
        #expect(reopened.modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
        host.stop()
        await modules.finishStopping(restoreWindows: false)
    }

    @Test func disabledLibraryWaitsForEvidenceBeforeExposingTheBookmarkedPage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Support")
        let source = SidebarNotebook(directory: support)
        try #require(source.updateContinuousText("保留的笔记"))
        try #require(source.retrySave())
        let modules = EmbeddedModules(support: support, testSession: root)
        var config = HostConfiguration()
        config.modules = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.screenshots,
                          BuiltinCatalog.lyrics, BuiltinCatalog.voice].map { .init(id: $0, enabled: $0 == BuiltinCatalog.tasks) }
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        defer { if host.isRunning { host.stop() } }
        let nav = SettingsNavigation()
        nav.showNotebookLibrary()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules, placementChanged: {})
        #expect(settings.availablePages.contains(.tasksArchive))
        #expect(!settings.availablePages.contains(.memoArchive))
        let panel = makePanel(selection: DualSurfaceSelection(), host: host)
        defer { panel.orderOut(nil); panel.close() }
        panel.contentView = NSHostingView(rootView: settings.frame(width: 870, height: 640)
            .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        panel.setContentSize(NSSize(width: 870, height: 640))
        _ = try await requireNode("retained-history-" + BuiltinCatalog.memo, in: panel)
        #expect(nav.page == .memoArchive && host.registry.states[BuiltinCatalog.memo] == .disabled)
        #expect(try await modules.retainedWritingHistory(tasks: false).text == "保留的笔记")
        host.stop()
        await modules.finishStopping()
    }

    @Test func emptyLibraryStaysReachableAcrossFailedInstallationAndPartialRecovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root.appendingPathComponent("Support"), testSession: root, installation: installation)
        let memo = BuiltinCatalog.memo, tasks = BuiltinCatalog.tasks, camera = BuiltinCatalog.screenshots
        var config = HostConfiguration()
        config.modules = [memo, tasks, camera, BuiltinCatalog.lyrics].map { .init(id: $0, enabled: false) }
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        defer { if host.isRunning { host.stop() } }
        let switches = modules.moduleSwitches
        let nav = SettingsNavigation()
        nav.showNotebookLibrary()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules, placementChanged: {})
        let panel = makePanel(selection: DualSurfaceSelection(), host: host)
        defer { panel.orderOut(nil); panel.close() }
        let view = NSHostingView(rootView: settings.frame(width: 870, height: 640)
            .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        view.sizingOptions = []
        panel.contentView = view
        panel.setContentSize(NSSize(width: 870, height: 640))
        func archives() -> [SettingsPage] { settings.availablePages.filter { $0.section == .library } }
        try #require(archives().isEmpty)
        let empty = try await requireNode("empty-library-modules", in: panel)
        #expect(nav.section == .library)
        _ = Self.press(empty)
        try #require(nav.section == .modules)
        switches.download(camera, host: host, modules: modules)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while switches.changing.contains(camera), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(switches.issues[camera] != nil && !switches.changing.contains(camera))
        nav.select(.library)
        _ = try await requireNode("empty-library-modules", in: panel)
        #expect(nav.section == .library && archives().isEmpty)
        await switches.setEnabled(tasks, true, host: host, modules: modules)
        let limit = ContinuousClock.now.advanced(by: .seconds(2))
        while nav.page != .tasksArchive, ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(nav.page == .tasksArchive && archives() == [.tasksArchive])
        await switches.setEnabled(memo, true, host: host, modules: modules)
        nav.select(.modules)
        nav.select(.library)
        #expect(nav.page == .memoArchive && archives().contains(.memoArchive))
        #expect(!archives().contains(.screenshotArchive))
        await switches.setEnabled(memo, false, host: host, modules: modules)
        await switches.setEnabled(tasks, false, host: host, modules: modules)
        _ = try await requireNode("empty-library-modules", in: panel)
        #expect(nav.section == .library && archives().isEmpty)
        host.stop()
        await modules.finishStopping()
    }

    #if canImport(NearpaneVoice)
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"] != nil))
    func protectedConfigurationCannotAuthorizeRemovingAnInstalledModule() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"])
        let app = try #require(Bundle(path: path))
        // A /var alias is intentionally rejected by the signed installer.
        let directory = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(directory) }
        let root = URL(fileURLWithPath: String(cString: directory), isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Nearpane")
        let installation = OfficialModuleStore(root: support.appendingPathComponent("Modules"), bundle: app)
        let camera = BuiltinCatalog.screenshots
        await installation.prepare()
        try #require(installation.hasBundledArchive(camera) && !installation.isInstalled(camera))
        let modules = EmbeddedModules(support: support, testSession: root, installation: installation)

        try await installation.install(camera)
        try #require(installation.isInstalled(camera))
        var future = HostConfiguration()
        future.version += 1
        let file = support.appendingPathComponent("host-configuration.json")
        let bytes = try JSONEncoder().encode(future)
        try bytes.write(to: file)
        let host = modules.makeHost(store: FileConfigurationStore(url: file, activeProfile: true))
        await host.start()
        defer { host.stop() }
        try #require(host.configurationProtected)
        let switches = modules.moduleSwitches
        switches.remove(camera, host: host, modules: modules)
        let limit = ContinuousClock.now.advanced(by: .seconds(10))
        while switches.changing.contains(camera), ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!switches.changing.contains(camera))
        #expect(switches.visibleIssue(camera, host: host) != nil)
        #expect(installation.isInstalled(camera))
        #expect(try Data(contentsOf: file) == bytes)
        host.stop()
        await modules.finishStopping()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"] != nil))
    func firstSwitchAfterOfflineRecoveryAcceptsOnePressAndKeepsTheRestoredModule() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"])
        let app = try #require(Bundle(path: path))
        // A /var alias is intentionally rejected by the signed installer.
        let directory = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(directory) }
        let root = URL(fileURLWithPath: String(cString: directory), isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Nearpane")
        let installation = OfficialModuleStore(root: support.appendingPathComponent("Modules"), bundle: app)
        let camera = BuiltinCatalog.screenshots, memo = BuiltinCatalog.memo
        await installation.prepare()
        try #require(installation.hasBundledArchive(camera) && !installation.isInstalled(camera))
        let modules = EmbeddedModules(support: support, testSession: root, installation: installation)
        var config = HostConfiguration()
        config.modules = [memo, BuiltinCatalog.tasks, camera, BuiltinCatalog.lyrics].map {
            .init(id: $0, enabled: $0 != BuiltinCatalog.lyrics)
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        defer { if host.isRunning { host.stop() } }
        let switches = modules.moduleSwitches
        let selection = modules.domainSelection
        let panel = makePanel(selection: selection, host: host,
            preferences: config.modules.filter(\.enabled), modules: modules)
        defer { panel.orderOut(nil); panel.close() }
        let button = try await requireNode("nearpane-domain-" + camera, in: panel)
        try #require(Self.press(button))
        #expect(selection.activeModuleID == nil)
        func anchor(in view: NSView) -> ModuleRecoveryPopoverAnchor? {
            if let found = view as? ModuleRecoveryPopoverAnchor { return found }
            for child in view.subviews {
                if let found = anchor(in: child) { return found }
            }
            return nil
        }
        let content = try #require(panel.contentView)
        func popoverVisible() -> Bool { anchor(in: content)?.isPresenting == true }
        let show = ContinuousClock.now.advanced(by: .seconds(2))
        while !popoverVisible(), ContinuousClock.now < show {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(popoverVisible())
        switches.download(camera, host: host, modules: modules)
        let limit = ContinuousClock.now.advanced(by: .seconds(10))
        while switches.changing.contains(camera), ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(installation.isInstalled(camera))
        #expect(!switches.changing.contains(camera) && switches.issues[camera] == nil)
        #expect(!ModulePresentation.needsRecovery(camera, registry: host.registry, installation: installation))
        let close = ContinuousClock.now.advanced(by: .seconds(2))
        while popoverVisible(), ContinuousClock.now < close {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!popoverVisible())
        let notebook = try await requireNode("nearpane-domain-" + memo, in: panel)
        #expect(Self.press(notebook))
        #expect(selection.activeModuleID == memo)
        for value in [false, true] {
            await switches.setEnabled(camera, value, host: host, modules: modules)
            #expect(host.configuration.modules.first(where: { $0.id == camera })?.enabled == value)
            #expect(host.registry.preferences.first(where: { $0.id == camera })?.enabled == value)
            #expect(selection.activeModuleID == memo && switches.issues[camera] == nil)
        }
        #expect(!ModulePresentation.needsRecovery(camera, registry: host.registry, installation: installation))
        host.stop()
        await modules.finishStopping()
    }
    #endif

    @Test func moduleCardsProtectPrivateContentAndOnlyTheTaskBoardCompletesAndUndoes() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let domains = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root, candidate: true)
        var config = HostConfiguration()
        config.modules = [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks].map {
            ModulePreference(id: $0, enabled: true)
        }
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: domains.factories, publicRelease: true)
        await host.start()
        let notebook = domains.notebook
        let task = try #require(notebook.appendTaskBlock(body: "整理照片"))
        var opened: [String] = []
        let management = ModuleManagementView(host: host, modules: domains, switches: ModuleSwitchCoordinator(),
            open: { opened.append($0) }, canOpen: { _ in true })
        let panel = makePanel(selection: DualSurfaceSelection(), host: host)
        defer { panel.orderOut(nil); panel.close() }
        let hosting = NSHostingView(rootView: management.frame(width: 620, height: 620)
            .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        panel.contentView = hosting
        panel.setContentSize(NSSize(width: 620, height: 620))
        for key in [BuiltinCatalog.memo, BuiltinCatalog.screenshots] {
            let button = try await requireNode("module-open-" + key, in: panel)
            #expect(Self.press(button))
        }
        _ = try await requireNode("module-open-" + BuiltinCatalog.tasks, in: panel)
        let nodes = Self.nodes(in: panel)
        let strings = nodes.flatMap { node in
            ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap {
                Self.value(node, $0) as? String
            }
        }
        #expect(strings.contains { $0.contains("添加和处理待办") })
        #expect(!strings.contains { $0.contains("整理照片") || $0.contains("项未完成") })
        #expect(!nodes.contains { Self.identifier($0) == "module-complete-" + task.uuidString })
        #expect(notebook.record(task)?.isCompleted == false)
        panel.contentView = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .frame(width: 300, height: 220).environment(\.accessibilityEnabled, true))
        let complete = try await requireNode("task-board-toggle-" + task.uuidString, in: panel)
        #expect(Self.press(complete))
        let undo = try await requireNode("tasks-undo-completion", in: panel)
        #expect(notebook.record(task)?.isCompleted == true)
        #expect(Self.press(undo))
        #expect(notebook.record(task)?.isCompleted == false)
        #expect(opened == [BuiltinCatalog.memo, BuiltinCatalog.screenshots])
        host.stop()
        await domains.finishStopping(restoreWindows: false)
    }

    @Test(arguments: [false, true])
    func moduleTitlesOnlyOfferReachableContentAndLeaveDisabledControlsAvailable(twoButtons: Bool) async throws {
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { RecoveryMusicModule() }], publicRelease: true)
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.files, BuiltinCatalog.lyrics,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks]
        let disabled = twoButtons ? [BuiltinCatalog.memo] : [BuiltinCatalog.memo, BuiltinCatalog.tasks]
        host.registry.restore(ids.map { .init(id: $0, enabled: !disabled.contains($0)) })
        var destinations: [String] = []
        let management = ModuleManagementView(host: host, modules: nil, switches: ModuleSwitchCoordinator(),
            open: { destinations.append($0) }, canOpen: { $0 != BuiltinCatalog.files })
        let panel = makePanel(selection: DualSurfaceSelection(), host: host)
        defer { panel.orderOut(nil); panel.close() }
        let hosting = NSHostingView(rootView: management.frame(width: 580, height: 620)
            .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: 580, height: 620)
        panel.contentView = hosting
        panel.setContentSize(NSSize(width: 580, height: 620))
        #expect(!host.registry.manifests.contains { $0.id == BuiltinCatalog.files })
        #expect(!Self.nodes(in: panel).contains { Self.identifier($0) == "module-enabled-" + BuiltinCatalog.files })
        for id in disabled {
            let information = try await requireNode("module-info-" + id, in: panel)
            #expect(!Self.press(information))
            _ = try await requireNode("module-enabled-" + id, in: panel)
            #expect(!Self.nodes(in: panel).contains { Self.identifier($0) == "module-open-" + id })
        }
        #expect(destinations.isEmpty)
        for id in [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics] {
            let entry = try await requireNode("module-open-" + id, in: panel)
            let help = try #require(Self.value(entry, "accessibilityHelp") as? String)
            let actionHelp = id == BuiltinCatalog.lyrics ? "查看完整歌词" : "打开仓库"
            if twoButtons && id == BuiltinCatalog.screenshots {
                #expect(help.hasPrefix(actionHelp + "；"))
                #expect(help.hasSuffix("按 ⌘⌥↑ 或 ⌘⌥↓ 调整顺序"))
            } else {
                #expect(help == actionHelp)
            }
            #expect(Self.press(entry))
        }
        // Reset belongs to the sortable entries, before inactive modules.
        if twoButtons {
            let reset = try await requireNode("module-reset-order", in: panel)
            #expect(Self.value(reset, "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue)
        } else {
            #expect(!Self.nodes(in: panel).contains { Self.identifier($0) == "module-reset-order" })
        }
        #expect(destinations == [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics])
        #expect(!Self.nodes(in: panel).contains { Self.identifier($0)?.hasPrefix("module-favorite-") == true })
    }

    @Test(arguments: [false, true])
    func unavailableCameraStaysOnTheSidebarWithoutSelectingABlankWorkspace(missingInstallation: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("camera-recovery-button-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = missingInstallation ? OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build) : nil
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        let runtime = RecoveryMusicModule()
        runtime.failOnStart = !missingInstallation
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.screenshots: { runtime }])
        try await host.registry.setEnabled(BuiltinCatalog.screenshots, true)
        defer { host.registry.stopAll() }
        #expect(host.registry.states[BuiltinCatalog.screenshots] == (missingInstallation ? .resident : .degraded))
        if let installation { #expect(installation.state(BuiltinCatalog.screenshots) == .notInstalled) }
        var destinations: [String] = []
        modules.openManagementPage = { id, page in destinations.append(id + ":" + (page ?? "")) }
        let selection = modules.domainSelection
        let panel = makePanel(selection: selection, host: host,
            preferences: [.init(id: BuiltinCatalog.screenshots, enabled: true)], modules: modules)
        defer { panel.orderOut(nil); panel.close() }
        let button = try await requireNode("nearpane-domain-" + BuiltinCatalog.screenshots, in: panel)
        #expect(Self.press(button))
        #expect(selection.activeModuleID == nil)
        #expect(destinations.isEmpty)
        await modules.finishStopping()
    }

    @Test func idleSuspendedAndFailedMusicNeverClaimAKeyOrDisplaceAnActiveTool() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("music-runtime-board-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let runtime = RecoveryMusicModule()
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { runtime }])
        try await host.registry.setEnabled(BuiltinCatalog.lyrics, true)
        defer { host.registry.stopAll() }
        var managementRequests: [String] = []
        modules.openManagementPage = { id, page in managementRequests.append(id + ":" + (page ?? "")) }
        let selection = modules.domainSelection
        try await host.registry.setEnabled(BuiltinCatalog.memo, true)
        selection.selectManually(BuiltinCatalog.memo)
        func checkManualSelection() {
            let surface = WorkbenchComposition(host: host, modules: modules, display: nil, selection: selection)
            #expect(surface.activeID == BuiltinCatalog.memo)
            #expect(!surface.preferences.contains { $0.id == BuiltinCatalog.lyrics })
            #expect(selection.activeModuleID == BuiltinCatalog.memo)
            #expect(managementRequests.isEmpty)
        }
        for state in [ModuleState.resident, .suspended, .permissionRequired] {
            if state == .suspended { host.registry.suspend(BuiltinCatalog.lyrics) }
            if state == .permissionRequired {
                host.registry.resume(BuiltinCatalog.lyrics)
                host.registry.permissionRequired(BuiltinCatalog.lyrics)
            }
            #expect(host.registry.states[BuiltinCatalog.lyrics] == state)
            #expect(!ModulePresentation.needsRecovery(BuiltinCatalog.lyrics, registry: host.registry, installation: nil))
            checkManualSelection()
        }
        // A permission-required runtime is not suspendable. Re-enable it to
        // exercise a real suspend/resume failure on a resident runtime.
        try await host.registry.setEnabled(BuiltinCatalog.lyrics, false)
        try await host.registry.setEnabled(BuiltinCatalog.lyrics, true)
        try #require(host.registry.states[BuiltinCatalog.lyrics] == .resident)
        runtime.failOnResume = true
        host.registry.suspend(BuiltinCatalog.lyrics)
        try #require(host.registry.states[BuiltinCatalog.lyrics] == .suspended)
        host.registry.resume(BuiltinCatalog.lyrics)
        #expect(host.registry.states[BuiltinCatalog.lyrics] == .degraded)
        checkManualSelection()
        selection.closeDomain()
        let idle = WorkbenchComposition(host: host, modules: modules, display: nil, selection: selection)
        #expect(idle.activeID == nil)
        await modules.finishStopping()
    }

    #if canImport(NearpaneLyricsModule)
    // The fallback itself remains accessible when mounted in isolation. Never
    // force the idle card onto the desktop to exercise these native controls.
    @Test func isolatedIdleCardOffersAWorkingNativePlayerPicker() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("music-picker-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let lyrics = try #require(modules.lyrics)
        let panel = makePanel(selection: modules.domainSelection)
        defer { panel.orderOut(nil); panel.close() }
        let workspace = NSHostingView(rootView: HostLyricsCard(lyrics: lyrics)
            .frame(width: 228, height: 360).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        workspace.sizingOptions = []
        workspace.frame = CGRect(x: 0, y: 0, width: 228, height: 360)
        panel.contentView = workspace
        panel.setContentSize(NSSize(width: 228, height: 360))
        // SwiftUI can flatten the outer workspace into its native scroll
        // area. Assert the actual music viewport AND the reachable idle UI,
        // not a duplicate accessibility marker or the domain selector alone.
        let viewport = try await requireNode("nearpane-lyrics-card", in: panel)
        #expect(Self.value(viewport, "accessibilityRole") as? String == "AXScrollArea")
        let status = try await requireNode("nearpane-lyrics-idle-status", in: panel)
        let statusLabel = try #require(status as? NSTextField)
        #expect(!statusLabel.stringValue.isEmpty && !statusLabel.visibleRect.isEmpty)
        #expect(statusLabel.accessibilityValue() == statusLabel.stringValue)
        let playerNode = try await requireNode("nearpane-lyrics-idle-player", in: panel)
        // AppKit may expose the popup's cell as its accessibility object.
        // Exercise the live control, independent of the AX wrapper class.
        let popup = try #require(Self.nativeViews(workspace).compactMap { $0 as? NSPopUpButton }
            .first { $0.accessibilityIdentifier() == "nearpane-lyrics-idle-player" })
        let cell = try #require(popup.cell as? NSPopUpButtonCell)
        #expect(playerNode === popup || playerNode === cell)
        #expect(cell.controlView === popup)
        let actionNode: NSObject = popup.accessibilityRole() == .popUpButton ? popup : cell
        #expect(Self.value(actionNode, "accessibilityRole") as? String == "AXPopUpButton")
        #expect(Self.value(actionNode, "accessibilityLabel") as? String == "跟随播放器")
        #expect(popup.isEnabled && popup.numberOfItems > 1)
        let previous = popup.indexOfSelectedItem
        let next = previous == 1 ? 2 : 1
        try #require(next < popup.numberOfItems)
        popup.selectItem(at: next)
        #expect(popup.sendAction(popup.action, to: popup.target))
        #if canImport(NearpaneLyricsModule)
        #expect(modules.lyrics?.module.model.settings.preferredPlayer == (popup.selectedItem?.representedObject as? String))
        #endif
        popup.selectItem(at: previous)
        #expect(popup.sendAction(popup.action, to: popup.target))
        #expect(modules.domainSelection.activeModuleID == nil)
        #expect(!Self.nodes(in: panel).contains { Self.identifier($0) == "nearpane-lyrics-choose-player" })
        await modules.finishStopping()
    }
    #endif

    @Test func domainButtonsAreIconOnlyWithoutLosingVoiceOverNamesOrHitArea() async throws {
        let selection = DualSurfaceSelection()
        let panel = makePanel(selection: selection, preferences: [
            .init(id: BuiltinCatalog.screenshots, enabled: true),
            .init(id: BuiltinCatalog.memo, enabled: true)
        ])
        defer { panel.orderOut(nil); panel.close() }

        let screenshot = try await requireNode("nearpane-domain-" + BuiltinCatalog.screenshots, in: panel)
        let expectedName = ModulePresentation.title(try #require(
            HostSession(store: MemoryConfigurationStore(), includeSampleModules: false)
                .registry.manifests.first(where: { $0.id == BuiltinCatalog.screenshots })))
        #expect(Self.value(screenshot, "accessibilityLabel") as? String == expectedName)
        #expect(Self.value(screenshot, "accessibilityHelp") == nil)

        #expect(Self.value(screenshot, "accessibilityRole") as? String == "AXButton")
        let hitBounds = try #require(Self.accessibilityHitBounds(
            "nearpane-domain-" + BuiltinCatalog.screenshots, in: panel))
        #expect(abs(hitBounds.width - 56) <= 4 && abs(hitBounds.height - 56) <= 4)
        #expect(!Self.nodes(in: panel).contains {
            Self.value($0, "accessibilityRole") as? String == "AXStaticText" &&
            Self.value($0, "accessibilityLabel") as? String == expectedName
        })
    }

    @Test func dotShortcutUsesARealFourthKeyAndPreservesTheWorkspace() async throws {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store, includeSampleModules: false, publicRelease: true)
        await host.start()
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks]
        host.registry.restore(ids.map { ModulePreference(id: $0, enabled: true) })
        let selection = DualSurfaceSelection(activeModuleID: BuiltinCatalog.memo)
        func composition() -> WorkbenchComposition {
            WorkbenchComposition(host: host, modules: nil, display: nil, selection: selection)
        }
        #expect(composition().visibleButtonCount == 3)
        let enabled = await host.setShowsDotShortcut(true)
        #expect(enabled && store.value.showsDotShortcut)
        let source = composition()
        #expect(source.visibleButtonCount == 4)
        #expect(source.preferences.count == 3)
        let (layout, _) = source.measure(in: .init(width: 240, height: 720), settings: .init(), edge: .right)
        #expect(layout.showsDotShortcut && layout.buttonBoard?.height == 68)
        let (compact, _) = source.measure(in: .init(width: 240, height: 720, column: .right),
                                           settings: .init(), edge: .right)
        #expect(compact.compactButtonExtent == 240)
        let panel = makePanel(selection: selection, host: host, preferences: source.preferences)
        defer { panel.orderOut(nil); panel.close() }
        let dot = try await requireNode("nearpane-dot-shortcut", in: panel)
        #expect(Self.value(dot, "accessibilityLabel") as? String == "打开或收起 dot")
        #expect(Self.value(dot, "accessibilityHelp") == nil)
        let frame = try #require(Self.accessibilityHitBounds("nearpane-dot-shortcut", in: panel))
        #expect(abs(frame.width - 56) <= 4 && abs(frame.height - 56) <= 4)
        // The coarse grid above measures size. Sample both edges at pixel
        // centres so the first 4 pt sample does not bias the button centre.
        let content = try #require(panel.contentView)
        let hits = (0..<240).filter { x in
            let point = CGPoint(x: panel.frame.minX + Double(x) + 0.5, y: frame.midY)
            guard let target = content.accessibilityHitTest(point) as? NSObject else { return false }
            return Self.identifier(target) == "nearpane-dot-shortcut"
        }
        #expect(hits == Array(179..<235))
        try #require(Self.press(dot))
        #expect(selection.activeModuleID == DualSurfacePolicy.dot)
        #expect(selection.manuallySelected)
        #expect(composition().activeID == DualSurfacePolicy.dot)
        try #require(Self.press(dot))
        #expect(selection.activeModuleID == nil)
        try #require(Self.press(dot))
        let memo = try await requireNode("nearpane-domain-" + BuiltinCatalog.memo, in: panel)
        try #require(Self.press(memo))
        #expect(selection.activeModuleID == BuiltinCatalog.memo)
        let disabled = await host.setShowsDotShortcut(false)
        #expect(disabled && !store.value.showsDotShortcut)
        #expect(composition().visibleButtonCount == 3)
        #expect(selection.activeModuleID == BuiltinCatalog.memo)
    }

    @Test(arguments: [220.0, 240, 280])
    func dotKeepsTheCameraCoverInTheOriginalBoard(width: Double) throws {
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks]
        for edge in SurfaceEdge.allCases {
            for column in [nil, SurfaceEdge.right] {
                let viewport = WorkbenchViewport(width: width, height: edge.isHorizontal ? 140 : 680, column: column)
                func layout(_ capturing: Bool) -> DualSurfaceLayout {
                    DualSurfaceLayout(width: width, height: viewport.height, enabledModuleIDs: ids,
                        buttonCount: 3, activeModuleID: BuiltinCatalog.screenshots,
                        showsDotShortcut: true, captureSessionActive: capturing, captureButtonIndex: 0,
                        edge: edge, viewport: viewport)
                }
                let idle = layout(false)
                let active = layout(true)
                #expect(idle.buttonBoard != nil && active.buttonBoard == idle.buttonBoard)
                #expect(active.compactButtonExtent == idle.compactButtonExtent)
            }
        }
    }

    @Test func dotKeepsLegacyProfilesOptIn() throws {
        var configuration = HostConfiguration()
        configuration.showsDotShortcut = true
        let data = try JSONEncoder().encode(configuration)
        #expect(try JSONDecoder().decode(HostConfiguration.self, from: data).showsDotShortcut)
        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "showsDotShortcut")
        let oldData = try JSONSerialization.data(withJSONObject: legacy)
        #expect(try !JSONDecoder().decode(HostConfiguration.self, from: oldData).showsDotShortcut)
    }

    private func makePanel(selection: DualSurfaceSelection, host: HostSession? = nil,
        preferences: [ModulePreference]? = nil, modules: EmbeddedModules? = nil, width: Double = 240) -> NSPanel {
        _ = NSApplication.shared
        let resolvedPreferences = preferences ?? self.preferences
        let height = width == WorkbenchViewport.columnWidth ? WorkbenchButtonGrid.minimumHeight : WorkbenchVisualPolicy.keyStripThickness
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: width, height: height)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let resolvedHost = host ?? HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { RecoveryMusicModule() }])
        let hosting = NSHostingView(rootView: BoardHarness(host: resolvedHost, selection: selection,
            preferences: resolvedPreferences, modules: modules, thickness: width)
            .frame(width: width, height: height)
            .environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: height)
        panel.contentView = hosting
        panel.orderFront(nil)
        return panel
    }

    private func requireNode(_ identifier: String, in panel: NSPanel) async throws -> NSObject {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var nodes: [NSObject] = []
        repeat {
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.contentView?.displayIfNeeded()
            nodes = Self.nodes(in: panel)
            if let node = nodes.first(where: { Self.identifier($0) == identifier }) { return node }
            try? await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        let rendered = nodes.map { [Self.identifier($0), Self.value($0, "accessibilityRole") as? String,
            Self.value($0, "accessibilityLabel") as? String].compactMap { $0 }.joined(separator: ":") }
        return try #require(nodes.first(where: { Self.identifier($0) == identifier }),
            "Missing \(identifier); visible=\(panel.isVisible), frame=\(panel.frame), AX nodes=\(rendered)")
    }

    private static func nodes(in panel: NSPanel) -> [NSObject] {
        var queue: [AnyObject] = [panel]
        if let content = panel.contentView {
            queue.append(content)
            // SwiftUI can expose lazy/conditional children through semantic hit
            // testing before listing them in AXChildren. This sends no input.
            for view in nativeViews(content) where view === content || view.accessibilityRole() == .group {
                let visible = view.visibleRect.intersection(view.bounds)
                for y in stride(from: visible.minY + 12, to: visible.maxY, by: 24) {
                    for x in stride(from: visible.minX + 12, to: visible.maxX, by: 24) {
                        let point = panel.convertPoint(toScreen: view.convert(CGPoint(x: x, y: y), to: nil))
                        if let hit = view.accessibilityHitTest(point) { queue.append(hit as AnyObject) }
                    }
                }
            }
        }
        var seen = Set<ObjectIdentifier>()
        var result: [NSObject] = []
        while let object = queue.popLast(), seen.count < 500 {
            guard !(object is NSApplication), seen.insert(ObjectIdentifier(object)).inserted,
                  let node = object as? NSObject else { continue }
            if let owner = node as? NSWindow, owner !== panel { continue }
            if let owner = value(node, "accessibilityWindow"), owner !== panel { continue }
            result.append(node)
            if let view = object as? NSView { queue.append(contentsOf: view.subviews) }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                                     ("accessibilityVisibleChildren", "AXVisibleChildren"),
                                     ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                let children = value(node, name) as? [Any] ?? legacyValue(node, attribute) as? [Any] ?? []
                queue.append(contentsOf: children.prefix(100).map { $0 as AnyObject })
            }
        }
        return result
    }

    private static func accessibilityHitBounds(_ identifier: String, in panel: NSPanel) -> CGRect? {
        guard let content = panel.contentView else { return nil }
        let visible = content.visibleRect.intersection(content.bounds)
        guard !visible.isNull && !visible.isEmpty else { return nil }
        var minX = CGFloat.infinity, minY = CGFloat.infinity
        var maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        var found = false
        // Measure the real VoiceOver hit target rather than relying on optional
        // AXFrame/AXSize attributes, which SwiftUI does not expose consistently.
        // The root hit-test traverses its descendants; a 4 pt grid bounds work
        // while measuring the fixed 56 pt target to within one sample interval.
        for y in stride(from: visible.minY + 2, to: visible.maxY, by: 4) {
            for x in stride(from: visible.minX + 2, to: visible.maxX, by: 4) {
                let point = panel.convertPoint(toScreen: content.convert(CGPoint(x: x, y: y), to: nil))
                guard let hit = content.accessibilityHitTest(point) as? NSObject,
                      Self.identifier(hit) == identifier else { continue }
                found = true
                minX = min(minX, point.x); minY = min(minY, point.y)
                maxX = max(maxX, point.x); maxY = max(maxY, point.y)
            }
        }
        guard found else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 4, height: maxY - minY + 4)
    }

    private static func nativeViews(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { nativeViews($0) }
    }

    private static func identifier(_ object: NSObject) -> String? {
        (object as? any NSAccessibilityProtocol)?.accessibilityIdentifier()
            ?? value(object, "accessibilityIdentifier") as? String
            ?? legacyValue(object, "AXIdentifier") as? String
    }

    private static func value(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }

    private static func legacyValue(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        return object.responds(to: selector) ? object.perform(selector, with: name)?.takeUnretainedValue() : nil
    }

    private static func press(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}

@MainActor private struct BoardHarness: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]
    var modules: EmbeddedModules? = nil
    let thickness: Double

    var body: some View {
        DomainButtonBoard(host: host, selection: selection, preferences: preferences,
            edge: .right, thickness: thickness, settings: .init(), modules: modules,
            captureSessionActive: false, showsDotShortcut: host.configuration.showsDotShortcut)
    }
}

@MainActor private final class RecoveryMusicModule: HostModule {
    var failOnStart = false
    var failOnResume = false
    func start() throws { if failOnStart { throw CocoaError(.fileReadCorruptFile) } }
    func stop() {}
    func suspend() {}
    func resume() throws { if failOnResume { throw CocoaError(.fileReadCorruptFile) } }
    func perform(_ action: ModuleAction) throws {}
    func snapshot() throws -> ModuleProjection { .init(message: "") }
}
