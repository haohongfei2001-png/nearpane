import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI
#if canImport(LyricUI)
import LyricUI
import LyricPlayback
#endif

@MainActor struct SettingsExperienceTests {
    @Test func settingsPanesGrowTogetherThroughThePreviousBreakpoint() {
        #expect(SettingsView.sidebarWidth(for: 720) == 164)
        #expect(SettingsView.sidebarWidth(for: 790) == 164)
        #expect(SettingsView.sidebarWidth(for: 960) == 180)
        for halfPoint in 1440...1919 {
            let width = CGFloat(halfPoint) / 2
            let left = SettingsView.sidebarWidth(for: width)
            let nextLeft = SettingsView.sidebarWidth(for: width + 0.5)
            #expect(nextLeft >= left)
            #expect(width + 0.5 - nextLeft >= width - left)
        }
    }

    @Test func resizingTheWindowKeepsReadingAndSearchAnchorsContinuous() {
        func layout(_ width: CGFloat, _ height: CGFloat) -> WorkbenchLayout {
            WorkbenchLayout(size: CGSize(width: width, height: height))
        }
        let small = layout(740, 520), large = layout(920, 660)
        #expect(small.headerHeight == 64 && large.headerHeight == 80)
        #expect(small.gutter == 22 && large.gutter == 34)
        #expect(small.searchWidth == 164 && large.searchWidth == 205)
        #expect(SettingsView.sidebarWidth(for: 1600) == 195)
        for width in stride(from: CGFloat(740), through: 960, by: 1) {
            let a = layout(width, 599), b = layout(width + 1, 599), taller = layout(width, 600)
            #expect(a.gutter == taller.gutter && a.searchWidth == taller.searchWidth)
            #expect(a.compact == taller.compact && a.readingColumn == taller.readingColumn)
            #expect(a.headerHeight == b.headerHeight && taller.headerHeight - a.headerHeight < 1)
            #expect(b.searchWidth >= a.searchWidth && b.searchWidth - a.searchWidth < 1)
            #expect(b.gutter >= a.gutter && b.gutter - a.gutter < 1)
        }
    }

    @Test func archiveSettingsReturnToTheExactOrigin() {
        let navigation = SettingsNavigation()
        navigation.showScreenshotArchive()
        navigation.showModule(BuiltinCatalog.screenshots)
        #expect(navigation.selectedSectionIdentifier == "settings")
        #expect(navigation.canGoBack)
        navigation.showPermissions()
        navigation.goBack()
        #expect(navigation.moduleID == BuiltinCatalog.screenshots)
        navigation.goBack()
        #expect(navigation.selectedPageIdentifier == "screenshotArchive")
        #expect(navigation.moduleID == nil)
    }

    @Test func contextualSettingsReturnRestoresArchiveRecordSelection() {
        let navigation = SettingsNavigation()
        let record = UUID()
        navigation.showNotebookLibrary("completed", recordID: record)
        let revision = navigation.notebookNavigationRevision
        navigation.showModule(BuiltinCatalog.screenshots)
        navigation.showGeneral()
        navigation.goBack()
        #expect(navigation.moduleID == BuiltinCatalog.screenshots)
        navigation.goBack()
        #expect(navigation.selectedPageIdentifier == "tasksArchive")
        #expect(navigation.selectedNotebookRecordID == record)
        #expect(navigation.notebookFilter == "all")
        #expect(navigation.notebookNavigationRevision > revision)
    }

    @Test func lyricsDetailBackRetainsNestedOriginAndAvoidsDuplicateHistory() {
        let navigation = SettingsNavigation()
        navigation.select(.modules)
        navigation.showModule(BuiltinCatalog.lyrics)
        navigation.showLyrics("source")
        navigation.showLyrics("source")
        navigation.showPermissions()
        navigation.goBack()
        #expect(navigation.lyricsPage == "source")
        navigation.goBack()
        #expect(navigation.lyricsPage == "settings")
        navigation.goBack()
        #expect(navigation.selectedPageIdentifier == "modules")
        #expect(!navigation.canGoBack)
    }

    @Test func unavailableModuleRepositoryPreservesItsPreviousRouteAndBookmark() {
        let navigation = SettingsNavigation()
        let record = UUID()
        navigation.showNotebookLibrary("record:" + record.uuidString)
        let bookmark = SettingsNavigation.NotebookBookmark(query: "关键字",
            selectedDate: Date(timeIntervalSince1970: 1_700_000_000), targetBlockID: record, handledLinkRevision: 7)
        navigation.rememberNotebookBookmark(bookmark, for: .memoArchive)

        navigation.recoverUnavailableDestination(availablePages: [.modules, .tasksArchive, .general])
        #expect(navigation.page == .tasksArchive)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.query == "关键字")
        #expect(navigation.notebookBookmark(for: .memoArchive)?.targetBlockID == record)

        navigation.select(.modules)
        navigation.select(.library)
        navigation.recoverUnavailableDestination(availablePages: [.modules, .tasksArchive, .general])
        #expect(navigation.page == .tasksArchive)

        navigation.select(.modules)
        navigation.select(.library)
        navigation.recoverUnavailableDestination(availablePages: [.modules, .memoArchive, .tasksArchive, .general])
        #expect(navigation.page == .memoArchive)
        #expect(navigation.selectedNotebookRecordID == record)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.query == "关键字")
    }

    @Test func sectionSwitchRetainsTheSelectedModuleAndClearsContextualBack() {
        let navigation = SettingsNavigation()
        navigation.showModule(BuiltinCatalog.screenshots)
        navigation.select(.library)
        navigation.select(.settings)
        #expect(navigation.moduleID == BuiltinCatalog.screenshots)
        #expect(!navigation.canGoBack)
        navigation.selectModule(BuiltinCatalog.lyrics)
        #expect(navigation.moduleID == BuiltinCatalog.lyrics)
        #expect(!navigation.canGoBack)
    }

    @Test func menuAndBoardShareASelectionAndNeverDuplicateAnEntry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("module-menu-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var saved = HostConfiguration()
        saved.modules = [.init(id: BuiltinCatalog.memo, enabled: true),
                         .init(id: BuiltinCatalog.tasks, enabled: true, inStatusMenu: true)]
        let store = MemoryConfigurationStore(saved)
        let modules = EmbeddedModules(support: root, testSession: root)
        let host = HostSession(store: store, includeSampleModules: false, coreFactories: modules.factories,
            publicRelease: true)
        await host.start()
        defer { host.stop() }
        let tasks = BuiltinCatalog.tasks, memo = BuiltinCatalog.memo, dot = DualSurfacePolicy.dot
        func entries() -> [String] { modules.statusEntries(host: host, panels: nil).map(\.id) }
        func press(_ id: String) -> Bool { modules.activateStatusEntry(id, host: host, panels: nil) }
        let selection = modules.domainSelection
        selection.setMinimized(true)
        #expect(entries() == [tasks])
        #expect(await host.setShowsMenuBarIcon(false))
        #expect(host.menuBarIconVisible && !host.configuration.showsMenuBarIcon)
        #expect(!press(memo))
        #expect(press(tasks))
        #expect(selection.activeModuleID == tasks && selection.prefersColumn)
        #expect(modules.statusEntries(host: host, panels: nil).first?.selected == true)
        #expect(WorkbenchEntryAction.activate(memo, host: host, modules: modules, selection: selection))
        #expect(selection.activeModuleID == memo)
        #expect(press(tasks))
        #expect(selection.activeModuleID == tasks)
        #expect(press(tasks))
        #expect(selection.activeModuleID == nil)
        #expect(await host.setShowsDotShortcut(true))
        #expect(await host.setDotInStatusMenu(true))
        #expect(entries() == [tasks, dot])
        #expect(press(dot))
        #expect(selection.activeModuleID == dot)
        #expect(await host.handle(.setInStatusMenu(memo, true)) == .accepted)
        #expect(entries() == [memo, tasks, dot])
        #expect(await host.moveModule(tasks, before: memo))
        #expect(entries() == [tasks, memo, dot])
        #expect(selection.activeModuleID == dot)
        let source = WorkbenchComposition(host: host, modules: modules, display: nil, selection: selection)
        #expect(source.selectorIDs.isEmpty && source.activeID == dot)
        let frame = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "menu-only", frame: frame, visibleFrame: frame)
        let placement = try #require(WorkbenchPlacement(screen: screen, settings: .init(), edge: .right,
            source: source, obstacles: [], wasCompact: false, floating: false))
        #expect(placement.layout.buttonBoard == nil && placement.layout.activeModuleID == dot)
        #expect(await host.handle(.setInStatusMenu(tasks, false)) == .accepted)
        #expect(!press(tasks))
        let restored = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(store.value))
        #expect(restored.dotInStatusMenu)
        #expect(await host.setShowsDotShortcut(false))
        #expect(!press(dot))
        #expect(host.menuBarIconVisible)
        #expect(await host.handle(.setInStatusMenu(memo, false)) == .accepted)
        #expect(!host.menuBarIconVisible && !store.value.showsMenuBarIcon)
        #expect(await host.setShowsDotShortcut(true))
        #expect(host.menuBarIconVisible && entries() == [dot])
    }

    @Test func disabledModulesHideTheirOwnRepositoryPagesWithoutStartingThem() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("module-repository-availability-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let host = modules.makeHost(store: MemoryConfigurationStore())
        await host.start()
        defer { host.stop() }
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), domains: modules, placementChanged: {})

        #expect(settings.availablePages.contains(.memoArchive))
        #expect(!settings.availablePages.contains(.tasksArchive))
        #expect(host.registry.states[BuiltinCatalog.tasks] == .disabled)

        #expect(await host.handle(.setEnabled(BuiltinCatalog.memo, false)) == .accepted)
        #expect(!settings.availablePages.contains(.memoArchive))
        #expect(!settings.availablePages.contains(.wordArchive))

        #expect(await host.handle(.setEnabled(BuiltinCatalog.tasks, true)) == .accepted)
        #expect(settings.availablePages.contains(.tasksArchive))
        #expect(!settings.availablePages.contains(.memoArchive))
    }

    @Test func unavailableInstalledCapabilitiesDoNotOccupyTheRepositoryOrEraseSavedChoices() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("unavailable-repository-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        var configuration = HostConfiguration()
        let requested = Set([BuiltinCatalog.lyrics, BuiltinCatalog.screenshots])
        configuration.modules = PublicReleasePreset.hostModuleIDs.sorted().map {
            ModulePreference(id: $0, enabled: requested.contains($0))
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        await host.start()
        defer { host.stop() }
        let navigation = SettingsNavigation()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: navigation, domains: modules, placementChanged: {})
        #expect(!installation.isInstalled(BuiltinCatalog.lyrics))
        #expect(!installation.isInstalled(BuiltinCatalog.screenshots))
        #expect(Set(host.registry.preferences.filter { $0.enabled }.map(\.id)) == requested)
        #expect(settings.availablePages.contains(.lyrics) && settings.availablePages.contains(.tray))
        #expect(settings.availablePages.filter { $0.section == .library }.isEmpty)
        navigation.showLibrary()
        navigation.recoverUnavailableDestination(availablePages: settings.availablePages)
        #expect(navigation.section == .library)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.tasks, true)) == .accepted)
        navigation.recoverUnavailableDestination(availablePages: settings.availablePages)
        #expect(settings.availablePages.filter { $0.section == .library } == [.tasksArchive])
        #expect(navigation.page == .tasksArchive)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.tasks, false)) == .accepted)
        navigation.recoverUnavailableDestination(availablePages: settings.availablePages)
        #expect(settings.availablePages.filter { $0.section == .library }.isEmpty)
        #expect(navigation.section == .library)
        #expect(Set(host.registry.preferences.filter { $0.enabled }.map(\.id)) == requested)
    }

    @Test func stableSettingsDoNotExposeUnreleasedModulesOrDeveloperPages() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-catalog-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        let host = modules.makeHost(store: MemoryConfigurationStore())
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), domains: modules, placementChanged: {})
        for page in [SettingsPage.lyrics, .tray, .voice, .voiceArchive, .memoArchive, .general, .dimensions, .displays, .permissions] {
            #expect(settings.availablePages.contains(page))
        }
        #expect(!host.registry.manifests.contains { $0.id == "com.holdsnow.nearpane.files" })
        // Screenshot preferences remain available without an installed package.
        for page in [SettingsPage.screenshotArchive,
                     .wordArchive, .windowManagement, .windowRules,
                     .desktop, .diagnostics, .data] {
            #expect(!settings.availablePages.contains(page))
        }
    }

    #if canImport(NearpaneTray)
    @Test func inactiveScreenshotPreferencesDoNotOpenCaptureOrCreateLegacyFileStorage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inactive-settings-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Nearpane")
        let screenshots = root.appendingPathComponent("Riftlet")
        for directory in [support, screenshots] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let installation = OfficialModuleStore(root: support.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: support, testSession: support, installation: installation)
        var configuration = HostConfiguration()
        configuration.modules = PublicReleasePreset.hostModuleIDs.sorted().map { .init(id: $0, enabled: false) }
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        await host.start()
        defer { host.stop() }
        let navigation = SettingsNavigation()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: navigation, domains: modules, placementChanged: {})
        navigation.showModule(BuiltinCatalog.screenshots)
        navigation.recoverUnavailableDestination(availablePages: settings.availablePages)
        #expect(navigation.moduleID == BuiltinCatalog.screenshots && navigation.selectedPageIdentifier == "tray")
        #expect(settings.availablePages.contains(.lyrics))
        #expect(!settings.availablePages.contains(.screenshotArchive))
        modules.tray.setDefaultCapture(.region)
        modules.tray.setScreenshotDisplaySeconds(600)
        #expect(modules.tray.preferencesIssue == nil)
        #expect(!modules.tray.active && !modules.tray.connected)
        #expect(host.registry.preferences.allSatisfy { !$0.enabled })
        #expect(!FileManager.default.fileExists(atPath: screenshots.appendingPathComponent("queue.sqlite").path))
        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("Tray Files").path))
        let restored = EmbeddedModules(support: support, testSession: support, installation: installation)
        #expect(restored.tray.defaultCapture == .region && restored.tray.screenshotDisplaySeconds == 600)
        #expect(!restored.tray.active)
        #expect(!FileManager.default.fileExists(atPath: screenshots.appendingPathComponent("files").path))
    }
    #endif

    @Test func changingPreferencesWithAllModulesDisabledPersistsAcrossHostRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-persistence-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("host-configuration.json")
        let store = FileConfigurationStore(url: file)
        var configuration = HostConfiguration()
        configuration.modules = PublicReleasePreset.hostModuleIDs.sorted().map { .init(id: $0, enabled: false) }
        try await store.save(configuration)
        let host = HostSession(store: store, provider: UnavailableDesktopProvider(), includeSampleModules: false, publicRelease: true)
        await host.start()
        let modulePreferences = host.configuration.modules
        var display = DisplaySettings()
        display.edge = .left
        display.measures[.panelWidth] = Measure(270)
        display.glass.overallTransparency = 65
        display.fullscreenTools.setEnabledByUser(false)
        await host.setDisplaySettings(display, id: "settings-fixture-display")
        await host.setAccent(.blue)
        _ = await host.setShowsMenuBarIcon(false)
        #expect(host.registry.preferences.allSatisfy { !$0.enabled })
        #expect(try await store.load() == host.configuration)
        host.stop()
        let restored = HostSession(store: FileConfigurationStore(url: file), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, publicRelease: true)
        await restored.start()
        defer { restored.stop() }
        #expect(!host.isRunning && restored.isRunning)
        #expect(restored.registry.preferences.allSatisfy { !$0.enabled })
        #expect(restored.configuration.modules == modulePreferences)
        #expect(restored.configuration.accent == .blue)
        #expect(!restored.configuration.showsMenuBarIcon)
        #expect(restored.configuration.displays["settings-fixture-display"] == host.configuration.displays["settings-fixture-display"])
        #expect(restored.configuration.displays["settings-fixture-display"]?.fullscreenTools.enabled == false)
    }

    #if canImport(LyricUI)
    @Test func musicPreferencesSaveWhileTheModuleIsStopped() async throws {
        let suite = "nearpane-settings-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        model.settings.preferredPlayer = PlayerID.appleMusic.rawValue
        model.settings.largeText = true
        model.settings.showTranslation = true
        model.settings.onlineLyrics = false
        await Task.yield()
        let restored = LyricAppModel(storageURL: root, defaults: defaults)
        #expect(restored.settings.preferredPlayer == PlayerID.appleMusic.rawValue)
        #expect(restored.settings.largeText)
        #expect(restored.settings.showTranslation)
        #expect(!restored.settings.onlineLyrics)
        #expect(!model.ownsSession && !restored.ownsSession)
    }
    #endif
}
