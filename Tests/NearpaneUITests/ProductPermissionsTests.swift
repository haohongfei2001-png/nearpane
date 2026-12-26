import AppKit
#if canImport(NearpaneVoice)
import AVFoundation
import NearpaneVoice
#endif
import ApplicationServices
import Carbon
import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor
struct ProductPermissionsTests {
    @Test func preferredPlayerLimitsActiveGuidanceButNotManagement() async {
        let music = "com.apple.Music", spotify = "com.spotify.client"
        var preferred: String?
        var enabled = true
        let permissions = ProductPermissions(read: { _ in .denied },
            request: { _ in Issue.record("A guide must not request access") },
            open: { _ in Issue.record("A guide must not open System Settings") })
        func rows(_ management: Bool) -> [ProductPermissionRequirement] {
            EmbeddedModules.playerAutomationTargets(preferred: preferred, management: management, includes: { _ in true })
                .map { .init(.automation($0.0), title: $0.1, purpose: "播放控制", modules: [BuiltinCatalog.lyrics]) }
        }
        permissions.start(presentAutomaticGuidance: false) { enabled ? rows(false) : [] }
        defer { permissions.stop() }
        await permissions.refresh()
        #expect(permissions.requirements.map(\.id) == [.automation(music), .automation(spotify)])
        for selection in ["com.tencent.QQMusicMac", "com.netease.163music", music, spotify] {
            preferred = selection
            await permissions.refresh()
            let expected: [ProductPermission] = [music, spotify].contains(selection) ? [.automation(selection)] : []
            #expect(permissions.requirements.map(\.id) == expected)
            #expect(rows(true).map(\.id) == [.automation(music), .automation(spotify)])
        }
        enabled = false
        await permissions.refresh()
        #expect(permissions.requirements.isEmpty)
        preferred = nil
        enabled = true
        await permissions.refresh()
        #expect(permissions.requirements.count == 2)
    }

    private let capture = ProductPermissionRequirement(.screenCapture, title: "截图", purpose: "截图", modules: [BuiltinCatalog.screenshots])
    private let browser = ProductPermission.automation("com.google.Chrome")

    @Test func openingAStoppedApplicationRefreshesItsGrantWithoutRequestingOne() async {
        let target = ProductPermissionRequirement(browser, title: "Chrome", purpose: "附加文件")
        var state = ProductPermissionState.targetNotRunning
        var launches: [String] = []
        var requests = 0
        let permissions = ProductPermissions(read: { _ in state }, request: { _ in
            requests += 1; state = .granted
        }, open: { _ in Issue.record("Opening an application is not a Settings handoff") },
            isApplicationInstalled: { _ in true }, launchApplication: { bundle in
                launches.append(bundle); state = .notRequested; return true
            })
        permissions.start(presentAutomaticGuidance: false) { [target] }
        defer { permissions.stop() }
        await permissions.refresh()
        #expect(permissions.canOpenTargetApplication(for: browser))
        await permissions.openTargetApplication(for: browser)
        #expect(launches == ["com.google.Chrome"] && requests == 0)
        #expect(permissions.state(for: browser) == .notRequested)
        #expect(!permissions.canOpenTargetApplication(for: browser))
        #expect(!permissions.isGuidancePresented && !permissions.yieldsSidebarToSettings)
        await permissions.authorize(browser)
        #expect(requests == 1 && permissions.state(for: browser) == .granted)
    }

    @Test func missingTargetsDoNotLaunchAndAFailedLaunchRemainsRetryable() async {
        let target = ProductPermissionRequirement(browser, title: "Chrome", purpose: "附加文件")
        var installed = false, succeeds = false
        var state = ProductPermissionState.targetNotRunning
        var launches = 0
        let permissions = ProductPermissions(read: { _ in state },
            request: { _ in Issue.record("Recovery must not grant access") }, open: { _ in },
            isApplicationInstalled: { _ in installed }, launchApplication: { _ in
                launches += 1
                if succeeds { state = .granted }
                return succeeds
            })
        permissions.start(presentAutomaticGuidance: false) { [target] }
        defer { permissions.stop() }
        await permissions.refresh()
        #expect(!permissions.canOpenTargetApplication(for: browser))
        await permissions.openTargetApplication(for: browser)
        #expect(launches == 0)
        installed = true
        await permissions.openTargetApplication(for: browser)
        #expect(launches == 1 && permissions.applicationOpeningIssues[browser] != nil)
        #expect(permissions.state(for: browser) == .targetNotRunning && permissions.requesting.isEmpty)
        succeeds = true
        await permissions.openTargetApplication(for: browser)
        #expect(launches == 2 && permissions.applicationOpeningIssues[browser] == nil)
        #expect(permissions.state(for: browser) == .granted)
    }


    @Test func browserAutomationOnlyAppearsForAttachmentAndRemainsReadableInSettings() async throws {
        let target = ProductPermissionRequirement(browser, title: "浏览器", purpose: "附加",
            modules: [BuiltinCatalog.screenshots])
        let permissions = ProductPermissions(read: { _ in .denied },
            request: { _ in Issue.record("A guide must not request access") },
            open: { _ in Issue.record("A guide must not open System Settings") },
            initialGuideWasShown: { false })
        permissions.start { [capture, target] }
        defer { permissions.stop() }
        await permissions.refresh()
        #expect(permissions.requirements.map(\.id) == [.screenCapture, browser])
        #expect(permissions.guidanceRequirements.map(\.id) == [.screenCapture])
        permissions.dismissGuidance()
        permissions.guide(moduleID: BuiltinCatalog.screenshots)
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        #expect(permissions.guidanceRequirements.map(\.id) == [.screenCapture])
        permissions.dismissGuidance()
        permissions.guide(moduleID: BuiltinCatalog.screenshots, forAttachment: true)
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        #expect(permissions.guidanceRequirements.map(\.id) == [browser])
    }

    private func settled(_ permissions: ProductPermissions) async {
        for _ in 0..<20 {
            await Task.yield()
            await permissions.refresh()
            if !permissions.requirements.isEmpty { return }
        }
    }

    @Test func permissionSettingsHandoffIsExplicitAndRestoresAfterLeaving() {
        var handoff = PermissionSettingsHandoff()
        handoff.observe(.settings, at: 10)
        #expect(!handoff.yieldsSidebar) // ordinary visit, no permission action
        handoff.begin(at: 20, focus: .regularApplication)
        #expect(!handoff.yieldsSidebar)
        handoff.observe(.transient, at: 21)
        #expect(!handoff.yieldsSidebar)
        handoff.observe(.settings, at: 22)
        #expect(handoff.yieldsSidebar)
        handoff.observe(.transient, at: 180) // system authentication sheet
        #expect(handoff.yieldsSidebar)
        handoff.observe(.settings, at: 181)
        #expect(handoff.yieldsSidebar)
        handoff.observe(.regularApplication, at: 182)
        #expect(!handoff.yieldsSidebar)
        handoff.observe(.settings, at: 183)
        #expect(!handoff.yieldsSidebar)
    }

    @Test func delayedSecondRequestKeepsSidebarWithdrawnThroughAuthentication() {
        var handoff = PermissionSettingsHandoff()
        handoff.begin(at: 10, focus: .regularApplication)
        handoff.observe(.settings, at: 11)
        handoff.observe(.transient, at: 12)
        handoff.begin(at: 13, focus: .transient)
        #expect(handoff.yieldsSidebar)
        handoff.observe(.transient, at: 165)
        handoff.observe(.settings, at: 166)
        #expect(handoff.yieldsSidebar)
        handoff.observe(.regularApplication, at: 167)
        #expect(!handoff.yieldsSidebar)
        handoff.observe(.settings, at: 168)
        #expect(!handoff.yieldsSidebar)
    }

    @Test func permissionSettingsHandoffExpiresBeforeEntryAndCanBeCleared() {
        var handoff = PermissionSettingsHandoff()
        handoff.begin(at: 10, focus: .regularApplication)
        handoff.observe(.settings, at: 130)
        #expect(!handoff.yieldsSidebar)
        handoff.begin(at: 131, focus: .settings)
        #expect(handoff.yieldsSidebar)
        handoff.clear()
        #expect(!handoff.yieldsSidebar)
        handoff.observe(.settings, at: 132)
        #expect(!handoff.yieldsSidebar)
    }

    #if canImport(NearpaneVoice)
    @Test func deniedMicrophoneSharesTheSettingsHandoffAcrossBoardAndPermissionPage() async {
        let permissions = ProductPermissions(read: { _ in .denied },
            request: { _ in Issue.record("Unexpected permission request") },
            open: { _ in Issue.record("Unexpected extra pane") })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        var changes = [Bool]()
        permissions.settingsHandoffChanged = { changes.append($0) }
        var opens = 0
        let board = permissions.microphoneSettings { opens += 1; return true }
        let page = permissions.microphoneSettings { opens += 1; return false }
        for status: AVAuthorizationStatus in [.authorized, .notDetermined, .restricted] {
            #expect(board.openingIssue(for: status) == nil)
        }
        #expect(opens == 0)
        #expect(page.openingIssue(for: .denied) == "未能打开系统设置，请重试。")
        permissions.observeSettingsHandoff(.settings)
        #expect(changes.isEmpty)
        #expect(board.openingIssue(for: .denied) == nil)
        permissions.observeSettingsHandoff(.settings)
        permissions.observeSettingsHandoff(.transient)
        #expect(page.openingIssue(for: .denied) != nil)
        #expect(changes == [true] && permissions.yieldsSidebarToSettings)
        permissions.observeSettingsHandoff(.regularApplication)
        permissions.observeSettingsHandoff(.settings)
        #expect(changes == [true, false] && !permissions.yieldsSidebarToSettings)
        #expect(opens == 3)
    }
    #endif

    @Test func relatedSettingsYieldOnlyOnEntryAndRestoreWithoutRequestingAnotherPermission() async {
        let permissions = ProductPermissions(read: { _ in .notGranted },
            request: { _ in Issue.record("An external pane must not request a grant") },
            open: { _ in Issue.record("An external pane must not open a second pane") })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        let states = permissions.states
        let title = permissions.authorizationActionTitle(for: .screenCapture)
        var changes = [Bool]()
        permissions.settingsHandoffChanged = { changes.append($0) }
        var launches = 0
        let opened = permissions.openRelatedSystemSettings { launches += 1; return true }
        permissions.observeSettingsHandoff(.settings)
        permissions.observeSettingsHandoff(.transient)
        // A second action while the panel is withdrawn must not show it
        // briefly or cancel restoration after authentication.
        permissions.openRelatedSystemSettings { launches += 1; return true }
        let failed = permissions.openRelatedSystemSettings { launches += 1; return false }
        #expect(opened && !failed && launches == 3)
        #expect(changes == [true] && permissions.yieldsSidebarToSettings)
        permissions.observeSettingsHandoff(.regularApplication)
        permissions.observeSettingsHandoff(.settings)
        #expect(changes == [true, false] && !permissions.yieldsSidebarToSettings)
        #expect(permissions.states == states && permissions.requirements.map(\.id) == [.screenCapture])
        #expect(permissions.requesting.isEmpty && !permissions.isGuidancePresented)
        #expect(permissions.authorizationActionTitle(for: .screenCapture) == title)
    }

    @Test func failedExternalLaunchCannotArmAnUnrelatedVisitOrCancelAnEarlierHandoff() async {
        let permissions = ProductPermissions(read: { _ in .denied }, request: { _ in }, open: { _ in })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        var changes = [Bool]()
        permissions.settingsHandoffChanged = { changes.append($0) }
        permissions.openRelatedSystemSettings { false }
        permissions.observeSettingsHandoff(.settings)
        #expect(changes.isEmpty && !permissions.yieldsSidebarToSettings)
        permissions.openSystemSettings(for: .screenCapture)
        permissions.openRelatedSystemSettings { false }
        permissions.observeSettingsHandoff(.settings)
        #expect(changes == [true])
        permissions.observeSettingsHandoff(.regularApplication)
        #expect(changes == [true, false])
        #expect(permissions.state(for: .screenCapture) == .denied)
    }

    @Test func settingsLaunchFailureTracksOnlyTheCurrentPermissionAction() async {
        var state = ProductPermissionState.denied
        var enabled = true
        var succeeds = false
        let permissions = ProductPermissions(read: { _ in state },
            request: { _ in Issue.record("Opening Settings must not request a new grant") },
            openResult: { _ in succeeds })
        permissions.start(presentAutomaticGuidance: false) { enabled ? [capture] : [] }
        defer { permissions.stop() }
        await settled(permissions)
        await permissions.authorize(.screenCapture)
        await permissions.refresh()
        #expect(permissions.openingIssue(for: .screenCapture) != nil)
        #expect(permissions.openingIssue(for: .accessibility) == nil)
        state = .granted
        await permissions.refresh()
        #expect(permissions.openingIssue(for: .screenCapture) == nil)
        permissions.openSystemSettings(for: .screenCapture)
        #expect(permissions.openingIssue(for: .screenCapture) != nil)
        #expect(permissions.state(for: .screenCapture) == .granted)
        succeeds = true
        permissions.openSystemSettings(for: .screenCapture)
        #expect(permissions.openingIssue(for: .screenCapture) == nil)
        await permissions.refresh()
        succeeds = false
        permissions.openSystemSettings(for: .screenCapture)
        #expect(permissions.openingIssue(for: .screenCapture) != nil)
        enabled = false
        await permissions.refresh()
        #expect(permissions.openingIssue(for: .screenCapture) == nil)
    }

    @Test func failedPermissionSettingsOpenDoesNotArmButSuccessAndEarlierHandoffArePreserved() async {
        var succeeds = false, opens = 0, requests = 0
        let permissions = ProductPermissions(read: { _ in .denied },
            request: { _ in requests += 1 }, openResult: { _ in opens += 1; return succeeds })
        permissions.start(presentAutomaticGuidance: false) { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        var changes: [Bool] = []
        permissions.settingsHandoffChanged = { changes.append($0) }
        // Both the retry action and the exact settings row must honor the
        // failed native open. Simulate a later unrelated Settings visit.
        await permissions.authorize(.screenCapture)
        permissions.observeSettingsHandoff(.settings)
        permissions.openSystemSettings(for: .screenCapture)
        permissions.observeSettingsHandoff(.settings)
        #expect(opens == 2 && requests == 0 && changes.isEmpty && !permissions.yieldsSidebarToSettings)
        #expect(permissions.openingIssue(for: .screenCapture) != nil)
        succeeds = true
        await permissions.authorize(.screenCapture)
        permissions.observeSettingsHandoff(.settings)
        permissions.observeSettingsHandoff(.transient)
        #expect(opens == 3 && permissions.yieldsSidebarToSettings && changes == [true])
        #expect(permissions.openingIssue(for: .screenCapture) == nil)
        succeeds = false
        permissions.openSystemSettings(for: .screenCapture)
        permissions.observeSettingsHandoff(.transient)
        #expect(opens == 4 && permissions.yieldsSidebarToSettings && changes == [true])
        permissions.observeSettingsHandoff(.regularApplication)
        permissions.observeSettingsHandoff(.settings)
        #expect(changes == [true, false] && !permissions.yieldsSidebarToSettings)
        #expect(permissions.state(for: .screenCapture) == .denied && requests == 0)
    }

    @Test func automationCanAskAgainIfTargetQuitBeforeTheFirstPrompt() async {
        var current = ProductPermissionState.notRequested
        var requests = 0, settings = 0
        let permissions = ProductPermissions(read: { _ in current }, request: { _ in
            requests += 1
            current = requests == 1 ? .targetNotRunning : .denied
        }, open: { _ in settings += 1 })
        let item = ProductPermissionRequirement(browser, title: "Chrome", purpose: "附加文件")
        permissions.start { [item] }
        defer { permissions.stop() }
        await settled(permissions)
        await permissions.authorize(browser)
        await permissions.authorize(browser)
        #expect(requests == 1 && settings == 0)
        current = .notRequested
        await permissions.refresh()
        #expect(permissions.authorizationActionTitle(for: browser) == "允许…")
        await permissions.authorize(browser)
        #expect(requests == 2 && settings == 0)
        #expect(permissions.authorizationActionTitle(for: browser) == "打开系统设置")
        await permissions.authorize(browser)
        current = .granted
        await permissions.authorize(browser)
        #expect(requests == 2 && settings == 1)
    }

    @Test func stoppedAutomationTargetNeverOffersAnUnrelatedSystemSettingsAction() async {
        let requirement = ProductPermissionRequirement(browser, title: "Chrome", purpose: "附加文件")
        var state = ProductPermissionState.targetNotRunning
        var requests = 0, opened = 0
        let permissions = ProductPermissions(read: { _ in state },
            request: { _ in requests += 1 }, open: { _ in opened += 1 })
        permissions.start { [requirement] }
        defer { permissions.stop() }
        await settled(permissions)
        #expect(permissions.state(for: browser) == .targetNotRunning)
        permissions.openSystemSettings(for: browser)
        await permissions.authorize(browser)
        #expect(requests == 0 && opened == 0)
        state = .denied
        await permissions.refresh()
        await permissions.authorize(browser)
        #expect(requests == 0 && opened == 1)
    }

    @Test func liveGrantReusesPermissionEvenWhenButtonWasDrawnBeforeGrant() async {
        var granted = false
        var requests = 0
        var changes = Set<ProductPermission>()
        let permissions = ProductPermissions(read: { _ in granted ? .granted : .notGranted },
            request: { _ in requests += 1 }, open: { _ in })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        permissions.changed = { changes.formUnion($0) }
        granted = true
        await permissions.authorize(.screenCapture)
        #expect(requests == 0)
        #expect(permissions.state(for: .screenCapture) == .granted)
        #expect(changes.contains(.screenCapture))
    }

    @Test func repeatedActionUsesSettingsInsteadOfRequestingSameGrantAgain() async {
        var requests = 0, opened = 0
        let permissions = ProductPermissions(read: { _ in .notGranted }, request: { _ in requests += 1 }, open: { _ in opened += 1 })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        await permissions.authorize(.screenCapture)
        await permissions.authorize(.screenCapture)
        #expect(requests == 1)
        #expect(opened == 1)
    }

    @Test func concurrentRequestsShareOneNativePrompt() async {
        var requests = 0
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in .notGranted }, request: { _ in
            requests += 1
            await withCheckedContinuation { resume = $0 }
        }, open: { _ in })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        let first = Task { await permissions.authorize(.screenCapture) }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        #expect(resume != nil)
        await permissions.authorize(.screenCapture)
        #expect(requests == 1)
        resume?.resume()
        await first.value
    }

    @Test func unknownIsNeverPresentedAsDeniedOrPrompted() async {
        var requests = 0, opened = 0
        let permissions = ProductPermissions(read: { _ in .unavailable }, request: { _ in requests += 1 }, open: { _ in opened += 1 })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        permissions.guide(.screenCapture)
        await Task.yield()
        await permissions.authorize(.screenCapture)
        #expect(!permissions.isGuidancePresented)
        #expect(requests == 0 && opened == 0)
        #expect(ProductPermissions.automationState(-50) == .unavailable)
        #expect(ProductPermissions.automationState(OSStatus(errAEEventNotPermitted)) == .denied)
        #expect(ProductPermissions.automationState(OSStatus(errAEEventWouldRequireUserConsent)) == .notRequested)
    }

    @Test func sharedAutomationGrantHasOneRowAndBothConsumers() async {
        let first = ProductPermissionRequirement(browser, title: "浏览器", purpose: "附加", modules: [BuiltinCatalog.screenshots])
        let second = ProductPermissionRequirement(browser, title: "浏览器", purpose: "附加", modules: ["fixture.other-consumer"])
        let permissions = ProductPermissions(read: { _ in .granted }, request: { _ in }, open: { _ in })
        permissions.start { [first, second] }
        defer { permissions.stop() }
        await settled(permissions)
        #expect(permissions.requirements.count == 1)
        #expect(permissions.requirements.first?.modules == [BuiltinCatalog.screenshots, "fixture.other-consumer"])
    }

    @Test func revocationAndGrantAreLiveAndDoNotChangeModuleRequirements() async {
        var state: ProductPermissionState = .granted
        let permissions = ProductPermissions(read: { _ in state }, request: { _ in }, open: { _ in })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        state = .notGranted
        await permissions.refresh()
        #expect(permissions.state(for: .screenCapture) == .notGranted)
        #expect(permissions.requirements.map(\.id) == [.screenCapture])
        state = .granted
        await permissions.refresh()
        #expect(permissions.state(for: .screenCapture) == .granted)
    }

    @Test func explicitlyInstalledModuleCanPreparePermissionWhileStillDisabled() async {
        let hostAccess = ProductPermissionRequirement(.accessibility, title: "避让", purpose: "避让")
        let permissions = ProductPermissions(read: { _ in .notGranted }, request: { _ in }, open: { _ in })
        permissions.start { [hostAccess] }
        defer { permissions.stop() }
        await settled(permissions)
        permissions.guide(moduleID: BuiltinCatalog.screenshots, preparing: [capture])
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        #expect(permissions.guidanceRequirements.map(\.id) == [.screenCapture])
        permissions.dismissGuidance()
        await permissions.refresh()
        #expect(permissions.requirements.map(\.id) == [.accessibility])
    }

    @Test func initialGuidanceIsRecordedOnlyAfterPendingSnapshotCompletes() async throws {
        var first = true, shown = false, marks = 0
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            if first {
                first = false
                await withCheckedContinuation { resume = $0 }
            }
            return .notGranted
        }, request: { _ in }, open: { _ in }, initialGuideWasShown: { shown }, markInitialGuideShown: {
            shown = true; marks += 1
        })
        permissions.start { [capture] }
        defer { permissions.stop() }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.scheduleRefresh()
        #expect(marks == 0)
        #expect(!permissions.isGuidancePresented)
        complete.resume()
        await permissions.refresh()
        #expect(marks == 1)
        #expect(permissions.isGuidancePresented)
        #expect(permissions.guidanceRequirements.map(\.id) == [.screenCapture])
    }

    @Test func stoppingDuringPermissionReadCannotPresentNativePrompt() async throws {
        var pause = false, requests = 0
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            if pause { await withCheckedContinuation { resume = $0 } }
            return .notGranted
        }, request: { _ in requests += 1 }, open: { _ in })
        permissions.start { [capture] }
        defer { permissions.stop() }
        await settled(permissions)
        pause = true
        let action = Task { await permissions.authorize(.screenCapture) }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.stop()
        complete.resume()
        await action.value
        #expect(requests == 0)
    }

    @Test func moduleDisabledDuringInitialReadDoesNotOpenAnObsoleteGuide() async throws {
        var enabled = true, shown = false, opened = 0
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            await withCheckedContinuation { resume = $0 }
            return .notGranted
        }, request: { _ in }, open: { _ in }, initialGuideWasShown: { shown },
            markInitialGuideShown: { shown = true })
        permissions.openGuidance = { opened += 1 }
        permissions.start { enabled ? [capture] : [] }
        defer { permissions.stop() }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        enabled = false
        permissions.scheduleRefresh()
        complete.resume()
        await permissions.refresh()
        #expect(shown && permissions.requirements.isEmpty)
        #expect(!permissions.isGuidancePresented && opened == 0)
    }

    @Test func managementReadsAndAuthorizesStoppedCapabilityWithoutOpeningGuidance() async {
        var granted = false, requests = 0, opened = 0
        let permissions = ProductPermissions(read: { _ in granted ? .granted : .notGranted },
            request: { _ in requests += 1; granted = true }, open: { _ in })
        permissions.openGuidance = { opened += 1 }
        permissions.start { [] }
        defer { permissions.stop() }
        await permissions.refresh()
        permissions.setManagementRequirements { [capture] }
        await permissions.refresh()
        #expect(permissions.state(for: .screenCapture) == .notGranted)
        #expect(permissions.requirements.map(\.id) == [.screenCapture])
        #expect(requests == 0 && opened == 0 && !permissions.isGuidancePresented)
        await permissions.authorize(.screenCapture)
        #expect(requests == 1 && permissions.state(for: .screenCapture) == .granted)
        #expect(opened == 0 && !permissions.isGuidancePresented)
        permissions.setManagementRequirements(nil)
        await permissions.refresh()
        #expect(permissions.requirements.isEmpty)
    }

    @Test func repeatedWindowAndPageExposureReusesTheSamePermissionSnapshot() async {
        var reads = 0
        let permissions = ProductPermissions(read: { _ in reads += 1; return .notGranted },
            request: { _ in }, open: { _ in })
        permissions.start { [] }
        defer { permissions.stop() }
        await permissions.refresh()
        permissions.setManagementRequirements { [capture] }
        await permissions.refresh()
        let baseline = reads
        for _ in 0..<5 { permissions.setManagementRequirements { [capture] } }
        for _ in 0..<20 { await Task.yield() }
        #expect(reads == baseline)
        #expect(permissions.requirements == [capture])

        let changed = ProductPermissionRequirement(.accessibility, title: "辅助功能", purpose: "全屏工具")
        permissions.setManagementRequirements { [capture, changed] }
        await permissions.refresh()
        #expect(permissions.requirements == [capture, changed])
        #expect(reads > baseline)
        permissions.setManagementRequirements(nil)
        await permissions.refresh()
        #expect(permissions.requirements.isEmpty)
    }

    @Test func laterBrowserLaunchOnlyRefreshesStateAndExplicitAttachmentStillGuides() async {
        let target = ProductPermissionRequirement(browser, title: "浏览器", purpose: "附加", modules: [BuiltinCatalog.screenshots])
        var running = false, opened = 0
        let permissions = ProductPermissions(read: { _ in .notRequested }, request: { _ in }, open: { _ in })
        permissions.openGuidance = { opened += 1 }
        permissions.start { running ? [target] : [] }
        defer { permissions.stop() }
        await permissions.refresh()
        permissions.setManagementRequirements { [target] }
        await permissions.refresh()
        #expect(permissions.state(for: browser) == .notRequested && opened == 0)
        permissions.setManagementRequirements(nil)
        running = true
        await permissions.refresh()
        #expect(opened == 0 && !permissions.isGuidancePresented)
        #expect(permissions.state(for: browser) == .notRequested)
        permissions.guide(browser)
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        #expect(opened == 1 && permissions.guidanceRequirements.map(\.id) == [browser])
        permissions.setManagementRequirements { [target] }
        await permissions.refresh()
        #expect(!permissions.isGuidancePresented)
        running = false
        await permissions.refresh()
        running = true
        await permissions.refresh()
        #expect(opened == 1 && !permissions.isGuidancePresented)
    }

    private func presentGuide(_ permissions: ProductPermissions) async throws {
        permissions.guide(.screenCapture)
        // The requirement may already be loaded before the presentation task runs.
        for _ in 0..<100 where !permissions.isGuidancePresented {
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(permissions.isGuidancePresented)
    }

    @Test(arguments: [false, true], [ProductPermissionState.denied, .notGranted])
    func leavingBeforeTheLivePermissionReadFinishesRetiresOnlyThatPress(management: Bool, state: ProductPermissionState) async throws {
        var delayNext = false, requests = 0, settings = 0
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            if delayNext {
                delayNext = false
                await withCheckedContinuation { resume = $0 }
            }
            return state
        }, request: { _ in requests += 1 }, open: { _ in settings += 1 })
        permissions.start(presentAutomaticGuidance: false) { [capture] }
        defer { permissions.stop() }
        if management { permissions.setManagementRequirements { [capture] } }
        await permissions.refresh()
        if !management {
            try await presentGuide(permissions)
        }
        delayNext = true
        let action = permissions.beginAuthorization(.screenCapture)
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        if management {
            permissions.setManagementRequirements(nil)
            permissions.setManagementRequirements { [capture] }
        } else {
            permissions.dismissGuidance()
        }
        complete.resume()
        await action.value
        #expect(requests == 0 && settings == 0 && permissions.requesting.isEmpty)
        #expect(!permissions.isGuidancePresented)
        await permissions.refresh()
        if !management { try await presentGuide(permissions) }
        await permissions.authorize(.screenCapture)
        #expect(requests == (state == .notGranted ? 1 : 0))
        #expect(settings == (state == .denied ? 1 : 0))
    }

    @Test func aQueuedPermissionPressCannotMoveToTheNextPresentation() async throws {
        var prompts = 0
        let permissions = ProductPermissions(read: { _ in .notGranted },
            request: { _ in prompts += 1 }, open: { _ in prompts += 1 })
        permissions.start(presentAutomaticGuidance: false) { [capture] }
        defer { permissions.stop() }
        await permissions.refresh()
        try await presentGuide(permissions)
        let action = permissions.beginAuthorization(.screenCapture)
        permissions.dismissGuidance()
        try await presentGuide(permissions)
        await action.value
        #expect(prompts == 0 && permissions.isGuidancePresented)
        await permissions.beginAuthorization(.screenCapture).value
        #expect(prompts == 1)
    }

    @Test func withdrawingManagementDuringLiveReadCannotRequestAnObsoletePermission() async throws {
        var pause = false, requests = 0
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            if pause { await withCheckedContinuation { resume = $0 } }
            return .notGranted
        }, request: { _ in requests += 1 }, open: { _ in })
        permissions.start { [] }
        defer { permissions.stop() }
        permissions.setManagementRequirements { [capture] }
        await permissions.refresh()
        pause = true
        let action = Task { await permissions.authorize(.screenCapture) }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.setManagementRequirements(nil)
        pause = false
        complete.resume()
        await action.value
        await permissions.refresh()
        #expect(requests == 0 && permissions.requesting.isEmpty && permissions.requirements.isEmpty)
    }

    @Test(arguments: [false, true])
    func dismissingPermissionSurfaceKeepsObservationOfAnExplicitAuthorization(management: Bool) async throws {
        var granted = false, observedGrant = false, requests = 0
        let permissions = ProductPermissions(read: { _ in granted ? .granted : .notGranted },
            request: { _ in requests += 1 }, open: { _ in })
        permissions.changed = { [weak permissions] changed in
            if changed.contains(.screenCapture), permissions?.state(for: .screenCapture) == .granted { observedGrant = true }
        }
        permissions.start { [] }
        defer { permissions.stop() }
        await permissions.refresh()
        if management {
            permissions.setManagementRequirements { [capture] }
            await permissions.refresh()
        } else {
            permissions.guide(moduleID: BuiltinCatalog.screenshots, preparing: [capture])
            for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
            try #require(permissions.isGuidancePresented)
        }
        await permissions.authorize(.screenCapture)
        if management { permissions.setManagementRequirements(nil) }
        else { permissions.dismissGuidance() }
        granted = true
        // No explicit refresh or activation: the already-requested native grant
        // must still be observed after its guide/page has been dismissed.
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !observedGrant && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(observedGrant && requests == 1 && !permissions.isGuidancePresented)
        await permissions.refresh()
        #expect(permissions.requirements.isEmpty)
    }

    @Test func nativeSettingsVerificationCanReadRealPermissionsWithoutAutomaticGuidance() async {
        var marks = 0
        let access = ProductPermissionRequirement(.accessibility, title: "辅助功能", purpose: "窗口避让")
        let permissions = ProductPermissions(read: ProductPermissions.systemState,
            request: { _ in Issue.record("Read-only settings opened a permission request") },
            open: { _ in Issue.record("Read-only settings opened System Settings") },
            initialGuideWasShown: { false }, markInitialGuideShown: { marks += 1 })
        permissions.start(presentAutomaticGuidance: false) { [access] }
        defer { permissions.stop() }
        await permissions.refresh()
        #expect(permissions.requirements.map(\.id) == [.accessibility])
        #expect(permissions.state(for: .accessibility) == (AXIsProcessTrusted() ? .granted : .notGranted))
        #expect(marks == 0 && !permissions.isGuidancePresented)
    }

    @Test(arguments: [false, true])
    func closingWhileExplicitGuidanceReadsCannotReopenTheWindow(moduleGuide: Bool) async throws {
        var pause = false, opened = 0
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            if pause {
                pause = false
                await withCheckedContinuation { resume = $0 }
            }
            return .notGranted
        }, request: { _ in }, open: { _ in })
        permissions.openGuidance = { opened += 1 }
        permissions.start { [capture] }
        defer { permissions.stop() }
        await permissions.refresh()
        pause = true
        if moduleGuide { permissions.guide(moduleID: BuiltinCatalog.screenshots) }
        else { permissions.guide(.screenCapture) }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.dismissGuidance()
        complete.resume()
        await permissions.refresh()
        for _ in 0..<20 { await Task.yield() }
        #expect(opened == 0 && !permissions.isGuidancePresented)
        #expect(permissions.state(for: .screenCapture) == .notGranted)
        // A new explicit request remains valid after cancelling the old one.
        permissions.guide(.screenCapture)
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        #expect(opened == 1 && permissions.isGuidancePresented)
    }

    @Test(arguments: [false, true])
    func leavingScreenshotBoardRetiresOnlyPendingCameraOrAttachmentGuide(attachment: Bool) async throws {
        let target = attachment ? ProductPermissionRequirement(browser, title: "Chrome", purpose: "附加文件",
            modules: [BuiltinCatalog.screenshots]) : capture
        var pause = false, opens = 0, requests = 0
        var state: ProductPermissionState = attachment ? .notRequested : .notGranted
        var resume: CheckedContinuation<Void, Never>?
        var finishGrant: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            if pause { pause = false; await withCheckedContinuation { resume = $0 } }
            return state
        }, request: { _ in
            requests += 1
            await withCheckedContinuation { finishGrant = $0 }
            state = .granted
        }, open: { _ in
            Issue.record("No settings open expected for first grant")
        })
        permissions.openGuidance = { opens += 1 }
        permissions.start(presentAutomaticGuidance: false) { [target] }
        defer { permissions.stop() }
        await permissions.refresh()
        pause = true
        permissions.guideScreenshotBoard(forAttachment: attachment)
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.retireScreenshotBoardGuidance()
        complete.resume()
        await permissions.refresh()
        for _ in 0..<20 { await Task.yield() }
        #expect(opens == 0 && !permissions.isGuidancePresented && requests == 0)
        #expect(permissions.state(for: target.id) == state)
        // A new explicit camera/attachment action remains useful. An already
        // displayed guide and its explicitly handed-off OS grant are not
        // withdrawn just because the source board is subsequently left.
        permissions.guideScreenshotBoard(forAttachment: attachment)
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        try #require(permissions.isGuidancePresented)
        #expect(opens == 1 && permissions.guidanceRequirements.map(\.id) == [target.id])
        permissions.retireScreenshotBoardGuidance()
        #expect(permissions.isGuidancePresented)
        let authorized = Task { await permissions.authorize(target.id) }
        for _ in 0..<100 where finishGrant == nil { await Task.yield() }
        let completeGrant = try #require(finishGrant)
        permissions.retireScreenshotBoardGuidance()
        #expect(permissions.requesting.contains(target.id))
        completeGrant.resume()
        await authorized.value
        #expect(requests == 1 && permissions.state(for: target.id) == .granted && !permissions.isGuidancePresented)
    }

    @Test func rapidScreenshotReentryWhileOldReadIsPendingAndIndependentGuideSurvive() async throws {
        var pause = false, opens = 0
        var resume: CheckedContinuation<Void, Never>?
        let accessibility = ProductPermissionRequirement(.accessibility, title: "辅助功能", purpose: "窗口避让")
        let permissions = ProductPermissions(read: { _ in
            if pause { pause = false; await withCheckedContinuation { resume = $0 } }
            return .notGranted
        }, request: { _ in Issue.record("Read-only guidance must not authorize") }, open: { _ in })
        permissions.openGuidance = { opens += 1 }
        permissions.start(presentAutomaticGuidance: false) { [capture, accessibility] }
        defer { permissions.stop() }
        await settled(permissions)
        pause = true
        permissions.guideScreenshotBoard()
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.retireScreenshotBoardGuidance()
        permissions.guide(.accessibility)
        permissions.guideScreenshotBoard()
        complete.resume()
        await permissions.refresh()
        for _ in 0..<100 where permissions.guidanceRequirements.count < 2 { await Task.yield() }
        #expect(Set(permissions.guidanceRequirements.map(\.id)) == [.screenCapture, .accessibility])
        #expect(permissions.isGuidancePresented && opens > 0)
    }

    @Test func leavingScreenshotBoardDoesNotRetireASeparatePendingAccessibilityGuide() async throws {
        let accessibility = ProductPermissionRequirement(.accessibility, title: "辅助功能", purpose: "窗口避让")
        var pause = false
        var resume: CheckedContinuation<Void, Never>?
        let permissions = ProductPermissions(read: { _ in
            if pause { pause = false; await withCheckedContinuation { resume = $0 } }
            return .notGranted
        }, request: { _ in }, open: { _ in })
        permissions.start(presentAutomaticGuidance: false) { [capture, accessibility] }
        defer { permissions.stop() }
        await settled(permissions)
        pause = true
        permissions.guideScreenshotBoard()
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.guide(.accessibility)
        permissions.retireScreenshotBoardGuidance()
        complete.resume()
        await permissions.refresh()
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        #expect(permissions.guidanceRequirements.map(\.id) == [.accessibility])
        #expect(permissions.isGuidancePresented)
    }

    @Test func closingDuringInitialReadDoesNotReopenForANewBrowserUntilRequested() async throws {
        var firstRead = true, browserRunning = false, shown = false, opened = 0
        var resume: CheckedContinuation<Void, Never>?
        let target = ProductPermissionRequirement(browser, title: "浏览器", purpose: "附加", modules: [BuiltinCatalog.screenshots])
        let permissions = ProductPermissions(read: { _ in
            if firstRead {
                firstRead = false
                await withCheckedContinuation { resume = $0 }
            }
            return .notGranted
        }, request: { _ in }, open: { _ in }, initialGuideWasShown: { shown }, markInitialGuideShown: { shown = true })
        permissions.openGuidance = { opened += 1 }
        permissions.start { browserRunning ? [capture, target] : [capture] }
        defer { permissions.stop() }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        let complete = try #require(resume)
        permissions.dismissGuidance()
        complete.resume()
        await permissions.refresh()
        await permissions.refresh()
        #expect(opened == 0 && !permissions.isGuidancePresented && !shown)
        #expect(permissions.state(for: .screenCapture) == .notGranted)
        browserRunning = true
        await permissions.refresh()
        #expect(opened == 0 && !permissions.isGuidancePresented)
        permissions.guide(browser)
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        #expect(opened == 1 && permissions.guidanceRequirements.map(\.id) == [browser])
    }

    @Test func enteringAndLeavingManagementInvalidatesAnAlreadyQueuedGuide() async {
        var opened = 0
        let permissions = ProductPermissions(read: { _ in .notGranted }, request: { _ in }, open: { _ in })
        permissions.openGuidance = { opened += 1 }
        permissions.start { [capture] }
        defer { permissions.stop() }
        await permissions.refresh()
        permissions.guide(.screenCapture)
        permissions.setManagementRequirements { [capture] }
        permissions.setManagementRequirements(nil)
        await permissions.refresh()
        for _ in 0..<20 { await Task.yield() }
        #expect(opened == 0 && !permissions.isGuidancePresented)
        #expect(permissions.state(for: .screenCapture) == .notGranted)
    }
}
