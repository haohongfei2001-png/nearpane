import AppKit
import Carbon
import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor
struct ProductPermissionsTests {
    private let capture = ProductPermissionRequirement(.screenCapture, title: "截图", purpose: "截图", modules: [BuiltinCatalog.screenshots])
    private let browser = ProductPermission.automation("com.google.Chrome")

    private func settled(_ permissions: ProductPermissions) async {
        for _ in 0..<20 {
            await Task.yield()
            await permissions.refresh()
            if !permissions.requirements.isEmpty { return }
        }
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
}
