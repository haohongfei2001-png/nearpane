import AppKit
import Foundation
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct MainWindowNavigationTests {
    @Test func disabledRepositoryClosesWithoutDiscardingItsBrowsingBookmark() async throws {
        _ = NSApplication.shared
        let navigation = SettingsNavigation()
        let record = UUID()
        let selection = NSRange(location: 4, length: 3)
        let date = Date(timeIntervalSince1970: 0)
        let session = navigation.notebookEditorSession
        @MainActor func surface() -> AnyView {
            AnyView(NotebookTextEditor(text: .constant("0123456789\n正文"),
                identifier: "navigation-retained-editor", session: navigation.notebookEditorSession)
                .frame(width: 260, height: 120))
        }
        let hosting = NSHostingView(rootView: surface())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 120),
            styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = hosting
        window.orderFront(nil)
        @MainActor func editor(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView,
               text.accessibilityIdentifier() == "navigation-retained-editor" { return text }
            return view.subviews.lazy.compactMap { editor(in: $0) }.first
        }
        @MainActor func settle(_ condition: @MainActor () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !condition(), ContinuousClock.now < deadline {
                hosting.layoutSubtreeIfNeeded(); window.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(condition())
        }
        try await settle { editor(in: hosting) != nil }
        let paper = try #require(editor(in: hosting))
        paper.setSelectedRange(selection)

        navigation.recoverUnavailableDestination(availablePages: [.modules, .memoArchive, .tasksArchive, .general])
        navigation.showNotebookLibrary("notes")
        navigation.rememberNotebookBookmark(.init(query: "正文", selectedDate: date,
            targetBlockID: record, handledLinkRevision: 1, searchMatchIndex: 2), for: .memoArchive)
        navigation.recoverUnavailableDestination(availablePages: [.modules, .tasksArchive, .general])
        #expect(navigation.page == .tasksArchive)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.targetBlockID == record)
        hosting.rootView = AnyView(EmptyView())
        try await settle { editor(in: hosting) == nil }
        navigation.recoverUnavailableDestination(availablePages: [.modules, .memoArchive, .tasksArchive, .general])
        #expect(navigation.page == .tasksArchive)
        navigation.showLibrary()
        #expect(navigation.page == .memoArchive)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.query == "正文")
        #expect(navigation.notebookBookmark(for: .memoArchive)?.selectedDate == date)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.handledLinkRevision == 1)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.searchMatchIndex == 2)
        #expect(navigation.notebookEditorSession === session)
        // Selection belongs to the retained native editor, not the search bookmark.
        hosting.rootView = surface()
        try await settle { editor(in: hosting) != nil }
        #expect(editor(in: hosting) === paper)
        #expect(paper.selectedRange() == selection)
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
