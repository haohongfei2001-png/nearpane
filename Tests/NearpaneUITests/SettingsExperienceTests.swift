import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI
#if canImport(LyricUI)
import LyricUI
import LyricPlayback
#endif

@MainActor struct SettingsExperienceTests {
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
        navigation.selectModule(BuiltinCatalog.files)
        #expect(navigation.moduleID == BuiltinCatalog.files)
        #expect(!navigation.canGoBack)
    }

    @Test func disabledModulesHideTheirOwnRepositoryPagesWithoutStartingThem() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("module-repository-availability-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let host = modules.makeHost(store: MemoryConfigurationStore())
        await host.start()
        defer { host.stop() }
        let navigation = SettingsNavigation()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: navigation, domains: modules, placementChanged: {})

        #expect(settings.availablePages.contains(.memoArchive))
        #expect(!settings.availablePages.contains(.tasksArchive))
        #expect(host.registry.states[BuiltinCatalog.tasks] == .disabled)
        navigation.showModule(BuiltinCatalog.memo)
        #expect(settings.availablePages.contains(.module))

        #expect(host.handle(.setEnabled(BuiltinCatalog.memo, false)) == .accepted)
        #expect(!settings.availablePages.contains(.memoArchive))
        #expect(!settings.availablePages.contains(.wordArchive))
        #expect(!settings.availablePages.contains(.module))
        navigation.recoverUnavailableDestination(availablePages: settings.availablePages)
        #expect(navigation.page != .module)

        #expect(host.handle(.setEnabled(BuiltinCatalog.tasks, true)) == .accepted)
        #expect(settings.availablePages.contains(.tasksArchive))
        #expect(!settings.availablePages.contains(.memoArchive))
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
        for page in [SettingsPage.lyrics, .memoArchive, .general, .dimensions, .displays, .permissions] {
            #expect(settings.availablePages.contains(page))
        }
        // The official screenshot package is not preinstalled in this fixture and
        // the file module is disabled. Their repositories must remain unavailable.
        for page in [SettingsPage.tray, .files, .screenshotArchive, .fileArchive,
                     .voice, .voiceArchive, .wordArchive, .windowManagement, .windowRules,
                     .desktop, .diagnostics, .data] {
            #expect(!settings.availablePages.contains(page))
        }
    }

    @Test func changingPreferencesWithAllModulesDisabledPersistsAcrossHostRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-persistence-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("host-configuration.json")
        let store = FileConfigurationStore(url: file)
        var configuration = HostConfiguration()
        configuration.modules = PublicReleasePreset.hostModuleIDs.sorted().map { .init(id: $0, enabled: false) }
        try store.save(configuration)
        let host = HostSession(store: store, provider: UnavailableDesktopProvider(), includeSampleModules: false, publicRelease: true)
        await host.start()
        let modulePreferences = host.configuration.modules
        var display = DisplaySettings()
        display.edge = .left
        display.measures[.panelWidth] = Measure(270)
        display.glass.overallTransparency = 65
        display.fullscreenTools.setEnabledByUser(false)
        host.setDisplaySettings(display, id: "settings-fixture-display")
        host.setAccent(.blue)
        _ = host.setShowsMenuBarIcon(false)
        #expect(host.registry.preferences.allSatisfy { !$0.enabled })
        #expect(try store.load() == host.configuration)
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
