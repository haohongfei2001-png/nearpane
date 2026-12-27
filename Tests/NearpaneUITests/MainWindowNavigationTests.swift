import AppKit
import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct MainWindowNavigationTests {
    @Test func delayedSettingsReturnRespectsNewerEditorAndCaret() async throws {
        _ = NSApplication.shared
        let nav = SettingsNavigation()
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 160),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        nav.workWindow = panel
        let note = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
        let search = NSTextView(frame: CGRect(x: 0, y: 80, width: 300, height: 60))
        panel.contentView?.addSubview(note)
        panel.contentView?.addSubview(search)
        note.string = "编辑笔记正文"
        search.string = "搜索"
        for target in [nil, search, note] as [NSTextView?] {
            try #require(panel.makeFirstResponder(note))
            note.setSelectedRange(NSRange(location: 1, length: 2))
            nav.showGeneral()
            nav.exitSettings(availablePages: [.memoArchive, .general])
            if let target {
                try #require(panel.makeFirstResponder(target))
                target.setSelectedRange(NSRange(location: 0, length: 0))
            }
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            let expected = target ?? note
            #expect(panel.firstResponder === expected)
            #expect(expected.selectedRange() == (target == nil ? NSRange(location: 1, length: 2) : NSRange(location: 0, length: 0)))
        }

        // Reopening and leaving settings before the first callback runs
        // invalidates it, even though the destination is the same again.
        try #require(panel.makeFirstResponder(note))
        for _ in 0..<2 {
            nav.showGeneral()
            nav.exitSettings(availablePages: [.memoArchive, .general])
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(panel.firstResponder !== note)
    }

    @Test func settingsRestoresFocusWithoutReplayingDocumentOffsets() async throws {
        _ = NSApplication.shared
        let nav = SettingsNavigation()
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 160),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        nav.workWindow = panel
        let note = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
        panel.contentView?.addSubview(note)
        let second = NSRange(location: 1, length: 1)
        for replacement in ["新甲乙丙", "丙甲乙", "甲乙丙"] {
            note.string = "甲乙丙"
            try #require(panel.makeFirstResponder(note))
            note.setSelectedRange(second)
            nav.showGeneral()
            // The last case represents a peer edit followed by undo. Matching
            // text again does not give navigation ownership of the selection.
            note.string = replacement
            let current = NSRange(location: 2, length: 1)
            note.setSelectedRange(current)
            nav.exitSettings(availablePages: [.memoArchive, .general])
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            #expect(panel.firstResponder === note)
            #expect(note.selectedRange() == current)
            note.deleteBackward(nil)
            #expect(note.string == (replacement as NSString).replacingCharacters(in: current, with: ""))
        }

        note.string = "甲乙丙"
        let ranges = [0, 2].map { NSValue(range: NSRange(location: $0, length: 1)) }
        note.selectedRanges = ranges
        try #require(note.selectedRanges == ranges)
        nav.showGeneral()
        nav.exitSettings(availablePages: [.memoArchive, .general])
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(panel.firstResponder === note)
        #expect(note.selectedRanges == ranges)
    }

    @Test func openingContentFromSettingsResumesTheWorkspaceBackStack() {
        let navigation = SettingsNavigation()
        navigation.select(.modules)
        let id = UUID()
        navigation.showNotebookLibrary("tasks", recordID: id)
        navigation.select(.settings)
        navigation.showPermissions()
        navigation.showApplicationServices()
        navigation.showLibrary()
        #expect(navigation.page == .tasksArchive && navigation.selectedNotebookRecordID == id)
        #expect(!navigation.hasSettingsOrigin)
        navigation.goBack()
        #expect(navigation.page == .modules && !navigation.canGoBack)
    }

    @Test func aDifferentArchiveLinkDismissesSettingsWithoutReopeningItOnBack() {
        let navigation = SettingsNavigation()
        let id = UUID()
        navigation.showNotebookRecord(id)
        navigation.showGeneral()
        navigation.showModule(BuiltinCatalog.lyrics)
        navigation.showScreenshotArchive()
        #expect(navigation.page == .screenshotArchive && !navigation.hasSettingsOrigin)
        navigation.goBack()
        #expect(navigation.page == .memoArchive && navigation.selectedNotebookRecordID == id)
        navigation.goBack()
        #expect(navigation.page == .memoArchive && navigation.selectedNotebookRecordID == nil)
        #expect(!navigation.canGoBack)
        navigation.select(.settings)
        #expect(navigation.page == .lyrics)
    }

    @Test func sidebarRecoveryTargetsItsDisplayAndBackKeepsThePreviousSettingsLocation() {
        let navigation = SettingsNavigation()
        navigation.showAppearance()
        navigation.showDisplays(on: "blocked-display")
        #expect(navigation.page == .displays && navigation.selectedDisplayID == "blocked-display")
        navigation.showDisplays(on: "other-display")
        #expect(navigation.selectedDisplayID == "other-display")
        navigation.goBack()
        #expect(navigation.page == .displays && navigation.selectedDisplayID == "blocked-display")
        navigation.goBack()
        #expect(navigation.page == .dimensions && navigation.selectedDisplayID == nil)
    }

    @Test func installingFromScreenshotPreferencesTargetsTheRowAndPreservesTheReturnRoute() {
        let navigation = SettingsNavigation()
        let camera = BuiltinCatalog.screenshots
        navigation.showModule(camera)
        navigation.manageModule(camera)
        #expect(navigation.page == .modules && navigation.moduleID == nil)
        #expect(navigation.managedModuleID == camera)
        navigation.goBack()
        #expect(navigation.page == .tray && navigation.moduleID == camera)
        #expect(navigation.managedModuleID == nil)
        navigation.select(.modules)
        #expect(navigation.managedModuleID == nil && !navigation.canGoBack)
    }

    @Test func returningFromModuleManagementKeepsTheOriginalArchiveAndItsHistory() {
        let navigation = SettingsNavigation()
        let record = UUID()
        navigation.select(.modules)
        navigation.showNotebookRecord(record)
        navigation.select(.settings)
        navigation.selectModule(BuiltinCatalog.screenshots)
        navigation.manageModule(BuiltinCatalog.screenshots)
        #expect(navigation.backTitle == "截图")
        navigation.goBack()
        #expect(navigation.page == .tray && navigation.returnLabel == "记事本")
        navigation.showPermissions()
        navigation.exitSettings(availablePages: [.memoArchive, .modules, .tray, .permissions])
        #expect(navigation.page == .memoArchive && navigation.selectedNotebookRecordID == record)
        #expect(navigation.backTitle == "模块")
        navigation.goBack()
        #expect(navigation.page == .modules && !navigation.canGoBack)
    }

    @Test func archiveAfterManagementReturnSkipsPreferencesAndHandlesDisabledOrigin() {
        for disabled in [false, true] {
            let navigation = SettingsNavigation()
            navigation.page = .screenshotArchive
            navigation.showModule(BuiltinCatalog.screenshots)
            navigation.manageModule(BuiltinCatalog.screenshots)
            navigation.goBack()
            if disabled {
                navigation.exitSettings(availablePages: [.memoArchive, .modules, .general])
            } else {
                navigation.showNotebookLibrary()
                #expect(navigation.backTitle == "截图")
                navigation.goBack()
            }
            #expect(navigation.page == (disabled ? .memoArchive : .screenshotArchive))
            #expect(!navigation.hasSettingsOrigin && !navigation.canGoBack)
        }
    }

    @Test func screenshotSettingsDistinguishDownloadFromActivationAndDoNotAdvertiseASecondDownload() {
        func action(_ state: OfficialModuleInstallation, enabled: Bool = false) -> ModuleSettingsAction {
            ModuleSettingsAction(id: BuiltinCatalog.screenshots, installation: state, enabled: enabled)
        }
        #expect(action(.notInstalled).status == "未安装")
        #expect(action(.notInstalled).title == "在模块中安装")
        #expect(action(.downloading).title == "查看进度")
        #expect(action(.verifying).title == "查看进度")
        #expect(action(.failed("离线")).status == "安装未完成")
        #expect(action(.installed(version: "1")).title == "在模块中启用")
        #expect(action(.installed(version: "1"), enabled: true).status == nil)
        #expect(ModuleSettingsAction(id: BuiltinCatalog.lyrics, installation: .notInstalled,
            enabled: false).title == "在模块中安装")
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

    @Test func firstOpenStartsWithContentAndSectionSwitchesKeepTheirPlace() {
        let navigation = SettingsNavigation()
        #expect(navigation.page == .memoArchive)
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

    @Test func firstOpenFollowsTheCurrentDomainWithoutOverridingAnExplicitRoute() {
        let navigation = SettingsNavigation()
        navigation.prepareFirstOpen(currentModuleID: BuiltinCatalog.tasks)
        #expect(navigation.page == .tasksArchive)
        navigation.showPermissions()
        navigation.prepareFirstOpen(currentModuleID: BuiltinCatalog.memo)
        #expect(navigation.page == .permissions)
        navigation.showModuleContent(BuiltinCatalog.screenshots)
        #expect(navigation.page == .screenshotArchive)
        navigation.showModuleContent(BuiltinCatalog.lyrics)
        #expect(navigation.lyricsPage == "fullLyrics")
    }

    @Test func retiredFileBookmarkFallsBackWithoutRestoringTheRetiredPage() throws {
        let name = "NearpaneRetiredBookmark-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("fileArchive", forKey: "NearpaneLastLibraryPage")
        let navigation = SettingsNavigation(defaults: defaults)
        #expect(SettingsPage(rawValue: "fileArchive") == nil)
        #expect(SettingsPage(rawValue: "files") == nil)
        #expect(navigation.page == .memoArchive)
        navigation.prepareFirstOpen(currentModuleID: BuiltinCatalog.tasks)
        #expect(navigation.page == .tasksArchive)
        #expect(defaults.string(forKey: "NearpaneLastLibraryPage") == "tasksArchive")
        #expect(!navigation.canGoBack)
    }

    @Test func lastContentDestinationSurvivesReopeningTheApplication() throws {
        let name = "NearpaneNavigationTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = SettingsNavigation(defaults: defaults)
        first.showScreenshotArchive()
        first.showGeneral()
        let reopened = SettingsNavigation(defaults: defaults)
        reopened.prepareFirstOpen(currentModuleID: BuiltinCatalog.memo)
        #expect(reopened.page == .screenshotArchive)
        reopened.recoverUnavailableDestination(availablePages: [.memoArchive, .general])
        #expect(reopened.page == .memoArchive)
        #expect(defaults.string(forKey: "NearpaneLastLibraryPage") == "screenshotArchive")
    }

    @Test func unavailableLibrariesCannotBecomeBackTargets() {
        let navigation = SettingsNavigation()
        navigation.page = .lyricReader
        navigation.showVoiceArchive()
        navigation.recoverUnavailableDestination(availablePages: [.general, .modules])
        #expect(navigation.backTitle == nil)
        navigation.showScreenshotArchive()
        navigation.recoverUnavailableDestination(availablePages: [.general, .modules])
        #expect(!navigation.canGoBack)
        navigation.goBack()
        #expect(navigation.page == .screenshotArchive)
        navigation.recoverUnavailableDestination(availablePages: [.screenshotArchive, .general, .modules])
        #expect(navigation.page == .screenshotArchive && !navigation.canGoBack)
    }

    @Test func disabledLibraryIsSkippedWhenReturningThroughSettings() {
        let navigation = SettingsNavigation()
        navigation.page = .modules
        navigation.showVoiceArchive()
        navigation.showScreenshotArchive()
        navigation.showGeneral()
        let remaining: [SettingsPage] = [.screenshotArchive, .modules, .general]
        navigation.recoverUnavailableDestination(availablePages: remaining)
        navigation.exitSettings(availablePages: remaining)
        #expect(navigation.page == .screenshotArchive)
        #expect(navigation.backTitle == "模块")
        navigation.goBack()
        #expect(navigation.page == .modules && !navigation.canGoBack)
    }

    @Test func emptyLibraryNeverRedirectsToSettingsAndRetainsTheUsersLastPage() {
        let navigation = SettingsNavigation()
        navigation.showScreenshotArchive()
        for _ in 0..<2 {
            navigation.showGeneral()
            navigation.select(.library)
            navigation.recoverUnavailableDestination(availablePages: [.general, .modules])
            #expect(navigation.section == .library)
        }
        navigation.recoverUnavailableDestination(availablePages: [.general, .modules, .screenshotArchive])
        #expect(navigation.page == .screenshotArchive)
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
            #expect(navigation.section == (page == "fullLyrics" ? .library : .settings))
        }
        navigation.showLyrics("not-a-page")
        #expect(navigation.lyricsPage == "settings")
        navigation.showModule(BuiltinCatalog.lyrics)
        #expect(navigation.lyricsPage == "settings")
    }

    @Test func lyricReaderAndPreferencesRememberIndependentDestinations() {
        let navigation = SettingsNavigation()
        navigation.showPermissions()
        navigation.showModuleContent(BuiltinCatalog.lyrics)
        #expect(navigation.page == .lyricReader && navigation.section == .library)
        navigation.select(.settings)
        #expect(navigation.page == .permissions)
        navigation.select(.library)
        #expect(navigation.lyricsPage == "fullLyrics")
        navigation.showModule(BuiltinCatalog.lyrics)
        #expect(navigation.page == .lyrics && navigation.lyricsPage == "settings")
        navigation.goBack()
        #expect(navigation.page == .lyricReader)
        navigation.recoverUnavailableDestination(availablePages: [.lyrics, .memoArchive])
        #expect(navigation.page == .memoArchive)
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
