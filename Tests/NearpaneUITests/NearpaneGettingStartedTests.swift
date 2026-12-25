import AppKit
import SwiftUI
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct NearpaneGettingStartedTests {
    @Test func firstOpenUsesThePermissionPageAndCanBeSkippedAndReopened() {
        let nav = SettingsNavigation()
        nav.showGettingStarted()
        nav.prepareFirstOpen(currentModuleID: BuiltinCatalog.lyrics)
        #expect(nav.page == .permissions && nav.showsGettingStarted)
        nav.dismissGettingStarted()
        #expect(nav.page == .permissions && !nav.showsGettingStarted)
        nav.showGettingStarted()
        nav.showGettingStarted()
        #expect(nav.showsGettingStarted)
        nav.goBack()
        #expect(nav.page == .memoArchive && !nav.showsGettingStarted)
        #expect(!nav.canGoBack)
        nav.showGettingStarted()
        nav.showPermissions()
        #expect(!nav.showsGettingStarted)
    }

    @Test func reopeningHelpInsideMountedPermissionsKeepsTheSameNativeForm() async throws {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false, publicRelease: true)
        let navigation = SettingsNavigation()
        navigation.showPermissions()
        let desktop = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000)
            : CGPoint(x: desktop.maxX + 2_048, y: desktop.maxY + 2_048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 740, height: 520)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let view = NSHostingView(rootView: MainWindowPermissions(host: host, domains: nil,
            navigation: navigation, canUseModule: { _ in true })
            .frame(width: 740, height: 520).transaction { $0.disablesAnimations = true })
        panel.contentView = view
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        func settle() async throws {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
        }
        func scroll(in native: NSView) -> NSScrollView? {
            if let scroll = native as? NSScrollView { return scroll }
            return native.subviews.lazy.compactMap { scroll(in: $0) }.first
        }
        try await settle()
        let initialScroll = try #require(scroll(in: view))
        #expect(!panel.isKeyWindow && !panel.isVisible)
        for _ in 0..<3 {
            navigation.showGettingStarted()
            try await settle()
            #expect(navigation.page == .permissions && navigation.showsGettingStarted)
            #expect(scroll(in: view) === initialScroll)
            navigation.dismissGettingStarted()
            try await settle()
            #expect(navigation.page == .permissions && !navigation.showsGettingStarted)
            #expect(scroll(in: view) === initialScroll)
        }
    }

    @Test func moduleActionsRouteToExistingPagesOrTheRelevantManagementRow() {
        for tool in NearpaneGettingStarted.Tool.allCases {
            let nav = SettingsNavigation()
            nav.showGettingStarted()
            tool.open(in: nav, ready: false)
            #expect(nav.page == .modules && nav.managedModuleID == tool.id)
            #expect(!nav.showsGettingStarted)
            nav.showGettingStarted()
            tool.open(in: nav, ready: true)
            let target: SettingsPage = switch tool {
            case .notes: .memoArchive
            case .tasks: .tasksArchive
            case .capture: .tray
            case .music: .lyrics
            }
            #expect(nav.page == target && !nav.showsGettingStarted)
            for language in [GettingStartedLanguage.chinese, .english] {
                let ready = tool.title(ready: true, language: language)
                let manage = tool.title(ready: false, language: language)
                #expect(ready != manage && ready.contains(tool.name) && manage.contains(tool.name))
            }
        }
    }

    @Test func guideFollowsTheFirstLanguageOnlyAndDefaultsToChinese() {
        #expect(GettingStartedLanguage.preferred(["en-US", "zh-Hans"]) == .english)
        #expect(GettingStartedLanguage.preferred(["EN_GB"]) == .english)
        #expect(GettingStartedLanguage.preferred(["en"]).pageTitle.contains("Getting started"))
        #expect(GettingStartedLanguage.preferred(["zh-Hans", "en-US"]) == .chinese)
        #expect(GettingStartedLanguage.preferred(["de"]).pageTitle == "使用帮助")
        #expect(GettingStartedLanguage.preferred([]) == .chinese)
    }

    @Test(arguments: [true, false])
    func firstPermissionReadOnlyCountsWhenPresented(stayOnPage: Bool) async {
        let access = ProductPermissionRequirement(.accessibility, title: "辅助功能", purpose: "窗口避让")
        var marks = 0
        let permissions = ProductPermissions(read: { _ in .notGranted },
            request: { _ in Issue.record("Help cannot ask macOS for access") },
            open: { _ in Issue.record("Help cannot open system settings") },
            initialGuideWasShown: { false }, markInitialGuideShown: { marks += 1 })
        permissions.openGuidance = { Issue.record("The permanent page already shows the permission") }
        permissions.start { [access] }
        defer { permissions.stop() }
        permissions.setManagementRequirements { [access] }
        #expect(marks == 0)
        if !stayOnPage { permissions.setManagementRequirements(nil) }
        await permissions.refresh()
        await permissions.refresh()
        #expect(permissions.state(for: .accessibility) == .notGranted)
        #expect(marks == (stayOnPage ? 1 : 0))
        #expect(!permissions.isGuidancePresented && permissions.requesting.isEmpty)
    }
}
