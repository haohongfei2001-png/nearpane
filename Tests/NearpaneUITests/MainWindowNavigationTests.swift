import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct MainWindowNavigationTests {
    @Test func disabledRepositoryClosesWithoutDiscardingItsBrowsingBookmark() {
        let navigation = SettingsNavigation()
        let record = UUID()
        let selection = NSRange(location: 4, length: 3)
        navigation.updateAvailablePages([.modules, .memoArchive, .tasksArchive, .general])
        navigation.showNotebookLibrary("notes")
        navigation.rememberNotebookBookmark(.init(query: "正文", selectedDate: Date(timeIntervalSince1970: 0),
            targetBlockID: record, handledLinkRevision: 1, selection: selection,
            visibleRange: NSRange(location: 0, length: 40)), for: .memoArchive)
        navigation.updateAvailablePages([.modules, .tasksArchive, .general])
        #expect(navigation.page == .modules)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.targetBlockID == record)
        navigation.updateAvailablePages([.modules, .memoArchive, .tasksArchive, .general])
        #expect(navigation.page == .modules)
        navigation.showLibrary()
        #expect(navigation.page == .memoArchive)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.selection == selection)
    }

    @Test func visualControlsHaveOneOwnerAndExposeOnlyWidthAndBoundedTypography() {
        let global = Set(DisplaySettingsScope.global.metrics)
        let voice = Set(DisplaySettingsScope.voice.metrics)
        let tray = Set(DisplaySettingsScope.tray.metrics)
        let spaces = Set(DisplaySettingsScope.spaces.metrics)
        #expect(global.isDisjoint(with: voice.union(tray).union(spaces)))
        #expect(voice.isDisjoint(with: tray.union(spaces)))
        #expect(tray.isDisjoint(with: spaces))
        #expect(global == [.panelWidth])
        #expect(voice == [.textSize])
        #expect(spaces == [.labelSize])
        #expect(tray.isEmpty)
        #expect(global.union(voice).union(spaces) == [.panelWidth, .textSize, .labelSize])
    }

    @Test func firstOpenExplainsCompositionAndSectionSwitchesKeepTheirPlace() {
        let navigation = SettingsNavigation()
        #expect(navigation.page == .modules)
        navigation.showScreenshotArchive()
        navigation.showAppearance()
        navigation.showModule(BuiltinCatalog.lyrics)
        navigation.select(.library)
        #expect(navigation.page == .screenshotArchive)
        navigation.select(.settings)
        #expect(navigation.page == .lyrics && navigation.moduleID == BuiltinCatalog.lyrics)
        navigation.select(.modules)
        #expect(navigation.page == .modules && navigation.moduleID == nil)
    }

    @Test func allSpacesEntriesShareTheModuleParent() {
        let navigation = SettingsNavigation()
        navigation.showWindowManagement()
        #expect(navigation.moduleID == BuiltinCatalog.desktop)
        #expect(navigation.section == .modules)
        navigation.showDesktop()
        #expect(navigation.moduleID == BuiltinCatalog.desktop)
        #expect(navigation.section == .modules)
        navigation.page = .windowRules
        #expect(navigation.moduleID == BuiltinCatalog.desktop)
        navigation.showModules()
        #expect(navigation.moduleID == nil)
    }

    @Test func lyricsDeepLinksKeepTheSameModuleAndInvalidPagesFallBackToSettings() {
        let navigation = SettingsNavigation()
        for page in ["fullLyrics", "source", "adjustment", "candidates"] {
            navigation.showLyrics(page)
            #expect(navigation.moduleID == BuiltinCatalog.lyrics)
            #expect(navigation.lyricsPage == page)
            #expect(navigation.section == .settings)
        }
        navigation.showLyrics("not-a-page")
        #expect(navigation.lyricsPage == "settings")
        navigation.showModule(BuiltinCatalog.lyrics)
        #expect(navigation.lyricsPage == "settings")
    }

    @Test func modulesWithoutBehaviorSettingsOpenTheirContentAndReturnToTheOrigin() {
        let navigation = SettingsNavigation()
        navigation.showNotebookLibrary("tasks")
        navigation.showModule(BuiltinCatalog.memo)
        #expect(navigation.page == .memoArchive && navigation.moduleID == nil)
        navigation.goBack()
        #expect(navigation.page == .tasksArchive && navigation.moduleID == nil)
        #expect(navigation.notebookFilter == "unfinished")
        navigation.showNotebookLibrary("vocabulary")
        #expect(navigation.section == .library)
        navigation.showGeneral()
        navigation.showLibrary()
        #expect(navigation.page == .wordArchive)
    }

    @Test func noteAndTaskContentHaveIndependentRepositoryRoutes() {
        let navigation = SettingsNavigation()
        for (alias, filter) in [("all", "all"), ("notes", "notes"), ("tasks", "unfinished"),
                                ("pending", "unfinished"), ("unfinished", "unfinished"), ("completed", "completed")] {
            navigation.showNotebookLibrary(alias)
            #expect(navigation.page == (["all", "notes"].contains(alias) ? .memoArchive : .tasksArchive))
            #expect(navigation.notebookFilter == filter)
            #expect(navigation.selectedNotebookRecordID == nil)
        }
        navigation.showModule(BuiltinCatalog.tasks)
        #expect(navigation.page == .tasksArchive && navigation.moduleID == nil)
    }

    @Test func sidebarRecordDeepLinkSurvivesSectionSwitchesWithoutASecondWindowRoute() {
        let navigation = SettingsNavigation()
        let id = UUID()
        navigation.showNotebookLibrary("record:" + id.uuidString)
        #expect(navigation.page == .memoArchive)
        #expect(navigation.selectedNotebookRecordID == id)
        #expect(navigation.notebookFilter == "all")
        navigation.showModules()
        navigation.showLibrary()
        #expect(navigation.page == .memoArchive && navigation.selectedNotebookRecordID == id)
        navigation.showNotebookLibrary("completed", recordID: id)
        #expect(navigation.notebookFilter == "all")
        navigation.showNotebookLibrary("record:invalid")
        #expect(navigation.selectedNotebookRecordID == nil)
        #expect(navigation.notebookFilter == "all")
        navigation.showNotebookRecord(id)
        #expect(navigation.selectedNotebookRecordID == id)
        let revision = navigation.notebookNavigationRevision
        navigation.showNotebookRecord(id)
        #expect(navigation.notebookNavigationRevision == revision + 1)
    }
}
