import AppKit
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor
struct PublicBoundaryRecoveryTests {
    @Test func anUnplaceableSidebarReleasesOnlyItsDisplayUntilAnActualPanelReturns() throws {
        let first = ScreenGeometry(id: "first", frame: .init(width: 1440, height: 900),
            visibleFrame: .init(width: 1440, height: 900))
        let second = ScreenGeometry(id: "second", frame: .init(x: 1440, width: 1024, height: 900),
            visibleFrame: .init(x: 1440, width: 1024, height: 900))
        let screens = [first, second]
        var configuration = HostConfiguration()
        configuration.preferredDisplayID = first.id
        let frames: [String: SurfaceRect] = [first.id: .init(x: 1200, width: 240, height: 320),
            second.id: .init(x: 2224, width: 240, height: 320)]
        var presentation = PublicBoundaryPresentation()
        presentation.commit(frames, screens: screens, configuration: configuration, fullscreenDisplays: [])
        let original = try presentation.reservations(configuration: configuration, screens: screens)
        #expect(original.count == 2)

        presentation.commit([second.id: frames[second.id]!], screens: screens, configuration: configuration,
            fullscreenDisplays: [], unavailableDisplays: [first.id])
        let limited = try presentation.reservations(configuration: configuration, screens: screens)
        #expect(limited == original.filter { $0.displayID == second.id })
        presentation.commit(frames, screens: screens, configuration: configuration, fullscreenDisplays: [])
        #expect(try presentation.reservations(configuration: configuration, screens: screens) == original)
    }

    @Test func resizePreviewsKeepTheOrdinaryWorkAreaUntilReleaseEvenWhenTheFinalFrameIsUnchanged() async throws {
        _ = NSApplication.shared
        let screen = ScreenGeometry(id: "resize-boundary", frame: .init(width: 1440, height: 900),
            visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840))
        var configuration = HostConfiguration()
        configuration.preferredDisplayID = screen.id
        configuration.modules = [.init(id: BuiltinCatalog.memo, enabled: true, pinned: false)]
        let host = HostSession(store: MemoryConfigurationStore(configuration), provider: UnavailableDesktopProvider(),
            includeSampleModules: false)
        await host.start()
        let controller = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: controller, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        var presentation = PublicBoundaryPresentation()
        var publications = 0
        panels.primaryPlacementChanged = { [weak panels] in
            guard let panels else { return }
            publications += 1
            presentation.commit(panels.committedPresentationFrames, screens: [screen],
                configuration: host.configuration, fullscreenDisplays: [])
        }
        controller.presentIfNeeded()
        let window = try #require(controller.window)
        try #require(window.isVisible && publications == 1)
        let original = try presentation.reservations(configuration: host.configuration, screens: [screen])
        let initial = window.frame
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        let hit = CGPoint(x: 2, y: initial.height / 2)
        let grip = try #require(content.hitTest(hit) as? PanelResizeGrip)
        let start = window.convertPoint(toScreen: hit)
        func send(_ type: NSEvent.EventType, _ delta: CGFloat) throws {
            let point = CGPoint(x: start.x - delta, y: start.y)
            let event = try #require(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: point),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            switch type {
            case .leftMouseDown: grip.mouseDown(with: event)
            case .leftMouseDragged: grip.mouseDragged(with: event)
            case .leftMouseUp: grip.mouseUp(with: event)
            default: Issue.record("Unexpected local resize event")
            }
        }
        try send(.leftMouseDown, 0)
        for delta: CGFloat in [17, 48, 32] {
            try send(.leftMouseDragged, delta)
            #expect(window.frame.width == initial.width + delta && publications == 1)
            // Sample the same producer as DisplayPanels' periodic refresh.
            presentation.commit(panels.committedPresentationFrames, screens: [screen],
                configuration: host.configuration, fullscreenDisplays: [])
            #expect(try presentation.reservations(configuration: host.configuration, screens: [screen]) == original)
        }
        let lastPreview = window.frame
        try send(.leftMouseUp, 32)
        #expect(window.frame == lastPreview && publications == 2)
        let settled = try #require(presentation.reservations(configuration: host.configuration, screens: [screen]).first)
        #expect(settled.ordinary.x + settled.ordinary.width == lastPreview.minX - DesktopWorkArea.avoidanceClearance)
        try send(.leftMouseUp, 32)
        #expect(publications == 2)
        await Task.yield()
        #expect(await host.finishConfigurationSaving())
    }

    @Test func activeAvoidanceRetiresOnlyProvenClosedWindowsOfALiveApplication() {
        let record = geometryRecord()
        let missing = PublicBoundaryWindowInventory(launch: record.launch, numbers: [record.window + 1], complete: true)
        #expect(missing.confirmsClosure(record, accessible: false, lookup: .absent))
        #expect(missing.confirmsClosure(record, accessible: false, lookup: .present(owner: record.pid + 1)))
        #expect(!missing.confirmsClosure(record, accessible: false, lookup: .present(owner: record.pid)))
        #expect(!missing.confirmsClosure(record, accessible: false, lookup: .unavailable))
        #expect(!missing.confirmsClosure(record, accessible: true, lookup: .absent))
        #expect(!missing.confirmsClosure(record, accessible: nil, lookup: .present(owner: record.pid + 1)))
    }

    @Test func liveAndIncompleteInventoriesDoNotTriggerPerWindowQueries() {
        let record = geometryRecord()
        var calls = 0
        func retainedElement() -> Bool? { calls += 1; return false }
        func lookup() -> PublicBoundaryWindowLookup { calls += 1; return .absent }
        let inventories: [PublicBoundaryWindowInventory] = [
            .init(launch: record.launch, numbers: [record.window], complete: true),
            .init(launch: record.launch, numbers: [], complete: false),
            .init(launch: record.launch + 1, numbers: [], complete: true)
        ]
        for inventory in inventories {
            let closed = inventory.confirmsClosure(record, accessible: retainedElement(), lookup: lookup())
            #expect(!closed)
        }
        #expect(calls == 0)
    }

    @Test func migratingTheWorkbenchReleasesItsPreviousDisplayEvenIfTheNewOneIsFullscreen() throws {
        let main = ScreenGeometry(id: "main", frame: .init(width: 1440, height: 900),
            visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840), backingScale: 2)
        let left = ScreenGeometry(id: "other", frame: .init(x: -1200, y: 0, width: 1200, height: 900),
            visibleFrame: .init(x: -1200, y: 30, width: 1200, height: 840), backingScale: 1)
        let screens = [main, left]
        let areas = screens.map(\.visibleFrame)
        var configuration = HostConfiguration()
        var presentation = PublicBoundaryPresentation()
        let first = SurfaceRect(x: 1100, y: 300, width: 340, height: 240)
        presentation.commit([main.id: first], screens: screens, configuration: configuration, fullscreenDisplays: [])
        let before = try presentation.reservations(configuration: configuration, screens: screens)
        #expect(before.map(\.displayID) == [main.id])
        let applied = try #require(before.first?.ordinary)
        let journal = PublicBoundaryRecord(pid: 42, launch: 8, window: 7, bundle: "test.app",
            original: main.visibleFrame, applied: applied)
        configuration.preferredDisplayID = left.id
        for fullscreen in [true, false] {
            let frames = [left.id: SurfaceRect(x: -248, y: 350, width: 248, height: 200)]
            presentation.commit(frames, screens: screens, configuration: configuration, fullscreenDisplays: fullscreen ? [left.id] : [])
            let after = try presentation.reservations(configuration: configuration, screens: screens)
            #expect(after.map(\.displayID) == (fullscreen ? [] : [left.id]))
            #expect(try PublicBoundaryPolicy.adjustment(applied, record: journal, reservations: after,
                minimum: .init(width: 300, height: 200), visibleAreas: areas) == main.visibleFrame)
        }
        presentation.commit([:], screens: [main], configuration: configuration, fullscreenDisplays: [])
        #expect(try presentation.reservations(configuration: configuration, screens: [main]).map(\.displayID) == [main.id])
        #expect(configuration.preferredDisplayID == left.id)
    }

    @Test func transientWithdrawalAndFullscreenNeverReplaceTheCommittedDesktopFootprint() throws {
        let screen = ScreenGeometry(id: "screen", frame: .init(width: 1440, height: 900),
            visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840))
        let rail = SurfaceRect(x: 1372, y: 300, width: 68, height: 240)
        let panel = SurfaceRect(x: 1100, y: 300, width: 340, height: 240)
        var configuration = HostConfiguration()
        var presentation = PublicBoundaryPresentation()
        presentation.commit([screen.id: rail], screens: [screen], configuration: configuration, fullscreenDisplays: [])
        let compact = try presentation.reservations(configuration: configuration, screens: [screen])
        #expect(compact.first?.ordinary.width == 1364)
        presentation.commit([:], screens: [screen], configuration: configuration, fullscreenDisplays: [])
        #expect(try presentation.reservations(configuration: configuration, screens: [screen]) == compact)
        configuration.surfaceHidden = true
        #expect(try presentation.reservations(configuration: configuration, screens: [screen]).isEmpty)
        configuration.surfaceHidden = false
        #expect(try presentation.reservations(configuration: configuration, screens: [screen]) == compact)
        presentation.commit([screen.id: panel], screens: [screen], configuration: configuration, fullscreenDisplays: [screen.id])
        #expect(try presentation.reservations(configuration: configuration, screens: [screen]).isEmpty)
        presentation.commit([:], screens: [screen], configuration: configuration, fullscreenDisplays: [])
        #expect(try presentation.reservations(configuration: configuration, screens: [screen]) == compact)
        presentation.commit([screen.id: panel], screens: [screen], configuration: configuration, fullscreenDisplays: [])
        let expanded = try presentation.reservations(configuration: configuration, screens: [screen])
        #expect(expanded.first?.ordinary.width == 1092)

        // Do not reuse a global frame after the display moves or the edge changes.
        let moved = ScreenGeometry(id: screen.id, frame: .init(x: 500, y: 0, width: 1440, height: 900),
            visibleFrame: .init(x: 500, y: 30, width: 1440, height: 840))
        #expect(try presentation.reservations(configuration: configuration, screens: [moved]) ==
            PublicBoundaryPolicy.reservations(configuration: configuration, screens: [moved]))
        configuration.edge = .left
        presentation.commit([:], screens: [screen], configuration: configuration, fullscreenDisplays: [])
        #expect(try presentation.reservations(configuration: configuration, screens: [screen]) ==
            PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen]))
    }

    @Test func stageTileAndRestoredWindowShareAnIdentityButNeverAnAdjustmentFrame() {
        let screen = SurfaceRect(width: 1920, height: 1080)
        let right = PublicBoundaryReservation(displayID: "main", screen: screen, usable: screen,
            ordinary: .init(width: 1672, height: 1080))
        let restored = SurfaceRect(x: 246, y: 70, width: 1428, height: 970)
        let tile = PublicBoundarySurface(pid: 12, number: 34,
            frame: .init(x: 1757, y: 395, width: 148, height: 149), onScreen: true)
        #expect(tile.needsDetails(axFrame: restored, reservations: [right], recovering: false))
        #expect(!tile.presentsWindow(at: restored))
        #expect(tile.needsDetails(axFrame: restored, reservations: [], recovering: true))
        let live = PublicBoundarySurface(pid: 12, number: 34, frame: restored, onScreen: true)
        #expect(live.presentsWindow(at: restored))
        #expect(live.presentsWindow(at: .init(x: 244, y: 70, width: 1428, height: 970)))
        #expect(!live.presentsWindow(at: .init(x: 243, y: 70, width: 1428, height: 970)))
        #expect(!PublicBoundarySurface(pid: 12, number: 34, frame: restored, onScreen: false)
            .presentsWindow(at: restored))
    }

    @Test func compositorDelayRequiresTheSameWindowAndAcknowledgedDestination() {
        let original = SurfaceRect(x: 70, y: 140, width: 1590, height: 810)
        let target = SurfaceRect(x: 0, y: 140, width: 1540, height: 810)
        var record = PublicBoundaryRecord(pid: 42, launch: 123, window: 5, bundle: "test.app",
            original: original, applied: target,
            pendingFrames: PublicBoundaryPolicy.writePlan(from: original, to: target).frames)
        func surface(_ frame: SurfaceRect, pid: Int32 = 42, number: UInt32 = 5, visible: Bool = true) -> PublicBoundarySurface {
            .init(pid: pid, number: number, frame: frame, onScreen: visible)
        }
        #expect(surface(original).isPublishing(record, axFrame: target))
        #expect(surface(record.pendingFrames[1]).isPublishing(record, axFrame: target))
        #expect(!surface(original).isPublishing(record, axFrame: record.pendingFrames[1]))
        #expect(!surface(target).isPublishing(record, axFrame: target))
        #expect(!surface(original, pid: 21).isPublishing(record, axFrame: target))
        #expect(!surface(original, number: 3).isPublishing(record, axFrame: target))
        #expect(!surface(original, visible: false).isPublishing(record, axFrame: target))
        #expect(!surface(.init(width: 159, height: 122)).isPublishing(record, axFrame: target))
        record.pendingFrames = []
        #expect(!surface(original).isPublishing(record, axFrame: target))
    }

    @Test func idleBoundarySkipsUnrelatedWindowsButKeepsEveryRecoveryRoute() {
        let screen = SurfaceRect(width: 1440, height: 900)
        let clear = SurfaceRect(width: 1200, height: 900)
        let right = PublicBoundaryReservation(displayID: "main", screen: screen, usable: screen, ordinary: clear)
        let front = PublicBoundarySurface(pid: 1, number: 1, frame: clear, onScreen: true)
        let covered = PublicBoundarySurface(pid: 1, number: 2, frame: screen, onScreen: true)
        let hidden = PublicBoundarySurface(pid: 1, number: 3, frame: screen, onScreen: false)

        #expect(!PublicBoundarySurface.needsInventory([], adjusting: true, recovering: false))
        #expect(!PublicBoundarySurface.needsInventory([hidden], adjusting: true, recovering: false))
        #expect(PublicBoundarySurface.needsInventory([hidden, front], adjusting: true, recovering: false))
        #expect(!PublicBoundarySurface.needsInventory([front], adjusting: false, recovering: false))
        #expect(PublicBoundarySurface.needsInventory([], adjusting: false, recovering: true))
        #expect(PublicBoundarySurface.needsInventory([hidden], adjusting: false, recovering: true))

        #expect(!front.needsDetails(axFrame: clear, reservations: [right], recovering: false))
        #expect(!hidden.needsDetails(axFrame: screen, reservations: [right], recovering: false))
        #expect(front.needsDetails(axFrame: screen, reservations: [right], recovering: false))
        #expect(covered.needsDetails(axFrame: clear, reservations: [right], recovering: false))
        #expect(hidden.needsDetails(axFrame: screen, reservations: [], recovering: true))
        #expect(front.needsDetails(axFrame: clear, reservations: [], recovering: true))
    }

    private func temporarySupport() throws -> URL {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("nearpane-recovery-" + UUID().uuidString, isDirectory: true)
        // The simulated worker does not call the production worker's load(),
        // which creates this directory before the setting is first changed.
        try FileManager.default.createDirectory(at: support.appendingPathComponent("PublicBoundary", isDirectory: true),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return support.resolvingSymlinksInPath().standardizedFileURL
    }

    @Test func failedPreferenceSaveRemainsVisibleAcrossWindowUpdatesAndCanBeRetried() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let boundary = PublicBoundaryAvoidance(support: support, worker: SimulatedBoundaryRecoveryWorker())
        let preference = support.appendingPathComponent("PublicBoundary/preferences.json")
        try FileManager.default.createDirectory(at: preference, withIntermediateDirectories: false)

        boundary.setEnabled(false)
        let issue = try #require(boundary.settingsIssue)
        #expect(boundary.enabled)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(boundary.settingsIssue == issue)

        try FileManager.default.removeItem(at: preference)
        boundary.setEnabled(false)
        #expect(!boundary.enabled && boundary.settingsIssue == nil)
        let persisted = try JSONSerialization.jsonObject(with: Data(contentsOf: preference))
        let saved = try #require(persisted as? [String: Any])
        #expect(saved["enabled"] as? Bool == false)
    }

    @Test func aPartialQuitKeepsRestoredWindowsAndDoesNotRewriteTheSavedPreference() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let worker = SimulatedBoundaryRecoveryWorker()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        boundary.setEnabled(true)
        let preference = support.appendingPathComponent("PublicBoundary/preferences.json")
        let saved = try Data(contentsOf: preference)

        #expect(!(await boundary.finish(processes: [], visibleAreas: [], trusted: true)))
        #expect(boundary.enabled && boundary.recoveringAfterQuit)
        #expect(boundary.pendingRecoveryCount == 1)
        #expect(boundary.status.contains("已恢复窗口保持原位"))
        #expect(boundary.status.contains("暂不可访问"))
        #expect(!boundary.status.contains("全屏"))
        for _ in 0..<3 {
            await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        }
        let partial = await worker.readback()
        #expect(partial.originalWindows == ["first"])
        #expect(partial.adjustments == 0 && partial.pending == ["second"])
        #expect(try Data(contentsOf: preference) == saved)

        // Turning the setting off is still restoration-only; only an explicit
        // subsequent enable may resize the already restored first window.
        boundary.setEnabled(false)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)
        boundary.setEnabled(true)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(!boundary.recoveringAfterQuit)
        #expect(await worker.readback().adjustments == 1)
    }

    @Test func backgroundRecoveryNeverCompletesQuitOrOverlooksAnUnconfirmedJournal() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let worker = SimulatedBoundaryRecoveryWorker()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        boundary.setEnabled(true)
        let preference = support.appendingPathComponent("PublicBoundary/preferences.json")
        let saved = try Data(contentsOf: preference)
        #expect(!(await boundary.finish(processes: [], visibleAreas: [], trusted: false)))
        #expect(boundary.needsPermission)
        #expect(boundary.status.contains("辅助功能授权") && !boundary.status.contains("全屏"))

        await worker.allowSecondWindow()
        await worker.setJournalBlocked(true)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(boundary.pendingRecoveryCount == 0 && boundary.recoveringAfterQuit)
        #expect(boundary.status.contains("恢复记录尚未确认保存"))
        #expect(!boundary.status.hasPrefix("窗口已恢复"))
        #expect(boundary.recoverySummary?.contains("恢复记录尚未确认保存") == true)
        #expect(boundary.recoverySummary?.contains("重试退出") == false)
        #expect(!(await boundary.finish(processes: [], visibleAreas: [], trusted: true)))

        await worker.setJournalBlocked(false)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(boundary.enabled && boundary.recoveringAfterQuit)
        #expect(boundary.pendingRecoveryCount == 0 && !boundary.needsPermission)
        #expect(boundary.status.contains("请重试退出"))
        #expect(boundary.recoverySummary == "窗口已恢复。")
        #expect(await worker.readback().adjustments == 0)
        #expect(try Data(contentsOf: preference) == saved)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: true))
        // Host cleanup asks twice; a completed preparation is idempotent.
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: true))
    }

    @Test func queuedOldRefreshCannotReopenAvoidanceAndFailureReasonsRemainDistinct() {
        var gate = PublicBoundaryRecoveryGate()
        let ordinary = gate.allowsAdjustment(enabled: true, preferenceRevision: 1)
        #expect(ordinary == true)
        gate.beginRecovery(preferenceRevision: 1)
        let queuedBeforeQuit = gate.allowsAdjustment(enabled: true, preferenceRevision: 1)
        let obsoleteBeforeQuit = gate.allowsAdjustment(enabled: true, preferenceRevision: 0)
        let explicitlyDisabled = gate.allowsAdjustment(enabled: false, preferenceRevision: 2)
        let queuedBeforeDisable = gate.allowsAdjustment(enabled: true, preferenceRevision: 1)
        let explicitlyEnabled = gate.allowsAdjustment(enabled: true, preferenceRevision: 3)
        #expect(queuedBeforeQuit == false)
        #expect(obsoleteBeforeQuit == nil)
        #expect(explicitlyDisabled == false)
        #expect(queuedBeforeDisable == nil)
        #expect(explicitlyEnabled == true)

        #expect(PublicBoundaryRecoveryReason.fullscreen.message(count: 1).contains("全屏"))
        #expect(PublicBoundaryRecoveryReason.inaccessible.message(count: 1).contains("暂不可访问"))
        #expect(PublicBoundaryRecoveryReason.writeFailed.message(count: 1).contains("未接受"))
        for reason in PublicBoundaryRecoveryReason.allCases where reason != .fullscreen {
            #expect(!reason.message(count: 1).contains("全屏"))
        }
    }

    @Test func systemOverviewAndUnknownPauseRecoveryUntilOrdinaryDesktopReturns() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let worker = SimulatedBoundaryRecoveryWorker()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        boundary.setEnabled(true)
        let saved = try Data(contentsOf: support.appendingPathComponent("PublicBoundary/preferences.json"))
        await worker.allowSecondWindow()
        await worker.setDesktop(.exposed)
        let quitDuringOverview = await boundary.finish(processes: [], visibleAreas: [], trusted: true)
        #expect(!quitDuringOverview)
        #expect(boundary.pendingRecoveryCount == 2 && boundary.recoveringAfterQuit)
        #expect(await worker.readback().originalWindows.isEmpty)

        await worker.setDesktop(.unknown)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().originalWindows.isEmpty)
        #expect(boundary.pendingRecoveryCount == 2)
        await worker.setDesktop(.ordinary)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        let restored = await worker.readback()
        #expect(restored.originalWindows == ["first", "second"])
        #expect(restored.adjustments == 0 && restored.pending.isEmpty)
        #expect(boundary.enabled && boundary.recoveringAfterQuit)
        #expect(try Data(contentsOf: support.appendingPathComponent("PublicBoundary/preferences.json")) == saved)
        let retryQuit = await boundary.finish(processes: [], visibleAreas: [], trusted: true)
        #expect(retryQuit)
    }

    @Test func ordinaryOwnedWindowsFinishInOneQuitWithoutAnotherRefresh() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let worker = SimulatedBoundaryRecoveryWorker()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        await worker.allowSecondWindow()
        let finished = await boundary.finish(processes: [], visibleAreas: [], trusted: true)
        let restored = await worker.readback()
        #expect(finished)
        #expect(restored.originalWindows == ["first", "second"])
        #expect(restored.pending.isEmpty && restored.adjustments == 0)
    }

    @Test func temporaryStageHandoffResumesAvoidanceOnlyAfterTheOwnedWindowsReturn() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let worker = SimulatedBoundaryRecoveryWorker()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        boundary.setEnabled(true)
        let preference = support.appendingPathComponent("PublicBoundary/preferences.json")
        let saved = try Data(contentsOf: preference)
        await worker.allowSecondWindow()
        #expect(await boundary.reserveForStage(processes: [], visibleAreas: [], trusted: true))
        #expect(!boundary.recoveringAfterQuit)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)
        boundary.resumeAfterStage()
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 2)
        #expect(boundary.enabled && !boundary.recoveringAfterQuit)
        #expect(try Data(contentsOf: preference) == saved)
    }

    @Test func rejectedStageHandoffRestoresEveryWindowBeforeAutomaticallyResumingAvoidance() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let worker = SimulatedBoundaryRecoveryWorker()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        boundary.setEnabled(true)
        let preference = support.appendingPathComponent("PublicBoundary/preferences.json")
        let saved = try Data(contentsOf: preference)
        #expect(!(await boundary.reserveForStage(processes: [], visibleAreas: [], trusted: true)))
        let partial = await worker.readback()
        #expect(partial.originalWindows == ["first"] && partial.pending == ["second"])
        boundary.resumeAfterStage()
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)
        #expect(!boundary.recoveringAfterQuit)

        await worker.allowSecondWindow()
        await worker.setJournalBlocked(true)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        let uncommitted = await worker.readback()
        #expect(uncommitted.originalWindows == ["first", "second"] && uncommitted.pending.isEmpty)
        #expect(uncommitted.adjustments == 0)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)

        await worker.setJournalBlocked(false)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 2)
        #expect(boundary.enabled && !boundary.recoveringAfterQuit)
        #expect(try Data(contentsOf: preference) == saved)
    }

    @Test func aPendingQuitCannotBeReopenedByStageHandoffOrResume() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let worker = SimulatedBoundaryRecoveryWorker()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        #expect(!(await boundary.finish(processes: [], visibleAreas: [], trusted: true)))
        #expect(!(await boundary.reserveForStage(processes: [], visibleAreas: [], trusted: true)))
        boundary.resumeAfterStage()
        await worker.allowSecondWindow()
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)
        #expect(boundary.recoveringAfterQuit)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: true))
    }

    @Test func aLaterSaveRefusalReopensAvoidanceSettingsWithoutMovingRestoredWindows() async throws {
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support) }
        let configuration = support.appendingPathComponent("host-configuration.json")
        let store = FileConfigurationStore(url: configuration)
        try await store.save(HostConfiguration())
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        // A real failed atomic write leaves the current workspace choice in
        // memory and makes the quit-time retry refuse, after windows restored.
        try FileManager.default.removeItem(at: configuration)
        try FileManager.default.createDirectory(at: configuration, withIntermediateDirectories: false)
        #expect(await host.updateWorkspacePreferences { $0.excludedApps.insert("org.example.retained-choice") } == false)
        let worker = SimulatedBoundaryRecoveryWorker()
        await worker.allowSecondWindow()
        let boundary = PublicBoundaryAvoidance(support: support, worker: worker)
        boundary.setEnabled(true)
        let preference = support.appendingPathComponent("PublicBoundary/preferences.json")
        let savedPreference = try Data(contentsOf: preference)
        boundary.start(host: host)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: true))
        #expect(await host.stopAfterSavingConfiguration() == false)
        #expect(host.isRunning && host.configurationSaveFailed)
        #expect(host.unsavedWorkspacePreferences?.excludedApps.contains("org.example.retained-choice") == true)

        // The production rollback calls this only after its finish/drain awaits
        // have returned. It must unlock controls without reapplying avoidance.
        boundary.resumeAfterCancelledQuit()
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        let recovered = await worker.readback()
        #expect(boundary.enabled && boundary.recoveringAfterQuit)
        #expect(recovered.originalWindows == ["first", "second"] && recovered.adjustments == 0)
        #expect((try? Data(contentsOf: preference)) == savedPreference)

        boundary.setEnabled(false)
        #expect(!boundary.enabled && !boundary.recoveringAfterQuit && boundary.settingsIssue == nil)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)
        boundary.setEnabled(true)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 2)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: true))
    }

    @Test func desktopGateRejectsStaleOrFutureOrdinaryObservationsAndChangesGeneration() {
        var gate = PublicBoundaryDesktopGate()
        let accepted = gate.observe((.ordinary, "fixture", 1, 1.01), now: 1.02)
        let initialGeneration = gate.generation
        let stale = gate.observe((.ordinary, "fixture", 1, 1.01), now: 2)
        let future = gate.observe((.ordinary, "fixture", 3, 3.01), now: 2)
        let overview = gate.observe((.exposed, "fixture", 3, 3.01), now: 3.02)
        let returned = gate.observe((.ordinary, "fixture", 4, 4.01), now: 4.02)
        #expect(accepted && returned)
        #expect(!stale && !future && !overview)
        #expect(gate.generation > initialGeneration)
    }

    @Test func realAppExposeIdentifierCannotBeOverruledByTheSiblingDockList() throws {
        let expose = try #require(MissionControlVisibility.overviewChild(identifier: "appexpose"))
        let missionControl = try #require(MissionControlVisibility.overviewChild(identifier: "mc"))
        #expect(MissionControlVisibility.classify([.dockList, expose]) == .exposed)
        #expect(MissionControlVisibility.classify([.dockList, missionControl]) == .exposed)
        #expect(MissionControlVisibility.overviewChild(identifier: "other") == nil)
        #expect(MissionControlVisibility.overviewChild(identifier: "appexpose-extra") == nil)
        var gate = PublicBoundaryDesktopGate()
        let permitted = gate.observe((MissionControlVisibility.classify([.dockList, expose]),
            "signedDockAppExposeIdentifier", 1, 1.01), now: 1.02)
        #expect(!permitted)
    }

    @Test func transientGeometryNeverRetiresButTwoStableUserSamplesPreserveTheUserResize() {
        var proof = PublicBoundaryGeometryStability()
        let record = geometryRecord()
        let token = UUID()
        let moved = SurfaceRect(x: 20, y: 40, width: 900, height: 700)
        func observe(_ ax: SurfaceRect, cg: SurfaceRect? = nil, round: UInt64, time: Double) -> Bool {
            proof.observe(record: record, sample: .init(pid: record.pid, launch: record.launch, window: record.window, frame: cg ?? ax),
                axFrame: ax, ordinaryConfirmed: true, elementGeneration: token, desktopGeneration: 1, round: round, uptime: time)
        }
        let firstTransient = observe(moved, round: 1, time: 1)
        let backAtApplied = observe(record.applied, round: 2, time: 1.65)
        let movedAgain = observe(moved, round: 3, time: 2.3)
        let inconsistentSystems = observe(moved, cg: record.applied, round: 4, time: 2.95)
        let userFirst = observe(moved, round: 5, time: 3.6)
        let sameRound = observe(moved, round: 5, time: 4)
        let userStable = observe(moved, round: 6, time: 4.25)
        #expect(!firstTransient && !backAtApplied && !movedAgain && !inconsistentSystems)
        #expect(!userFirst && !sameRound && userStable)
        // The proof does not mutate the journal's original or the user's frame.
        #expect(record.original.width == 1470 && moved.width == 900)
    }

    @Test func quitCanOnlySpendTheRemainingConfirmationIntervalOnAFreshMove() throws {
        var proof = PublicBoundaryGeometryStability()
        let record = geometryRecord()
        let moved = SurfaceRect(x: 20, y: 40, width: 900, height: 700)
        let token = UUID()
        func delay(_ now: Double, round: UInt64 = 3, desktop: UInt64 = 5) -> Double? {
            proof.confirmationDelay(for: record, round: round, desktopGeneration: desktop, now: now)
        }
        #expect(delay(1) == nil)
        let sample = PublicBoundaryRecoverySample(pid: record.pid, launch: record.launch, window: record.window, frame: moved)
        let first = proof.observe(record: record, sample: sample, axFrame: moved, ordinaryConfirmed: true,
                                  elementGeneration: token, desktopGeneration: 5, round: 3, uptime: 1)
        #expect(!first)
        let remaining = try #require(delay(1.2))
        #expect(abs(remaining - 0.1) < 0.00001)
        #expect(delay(1.5) == 0)
        #expect(delay(1.2, round: 4) == nil && delay(1.2, desktop: 6) == nil)
        #expect(delay(0.9) == nil && delay(3.1) == nil && delay(.nan) == nil)
        let changed = proof.observe(record: record, sample: sample, axFrame: record.applied, ordinaryConfirmed: true,
                                    elementGeneration: token, desktopGeneration: 5, round: 4, uptime: 1.4)
        #expect(!changed && delay(1.4, round: 4) == nil)
    }

    @Test func userGeometryProofCannotCrossAnOverviewElementOrRecordGeneration() {
        var proof = PublicBoundaryGeometryStability()
        let record = geometryRecord()
        let moved = SurfaceRect(x: 20, y: 40, width: 900, height: 700)
        let firstElement = UUID(), secondElement = UUID()
        func observe(_ item: PublicBoundaryRecord, token: UUID, desktop: UInt64, round: UInt64, time: Double,
                     ordinary: Bool = true, birth: UInt64? = nil) -> Bool {
            proof.observe(record: item, sample: .init(pid: item.pid, launch: birth ?? item.launch, window: item.window, frame: moved),
                axFrame: moved, ordinaryConfirmed: ordinary, elementGeneration: token, desktopGeneration: desktop, round: round, uptime: time)
        }
        let first = observe(record, token: firstElement, desktop: 0, round: 1, time: 1)
        let afterOverview = observe(record, token: firstElement, desktop: 1, round: 2, time: 1.65)
        let changedElement = observe(record, token: secondElement, desktop: 1, round: 3, time: 2.3)
        var changedRecord = record
        changedRecord.pendingFrames = [record.original]
        let changedJournal = observe(changedRecord, token: secondElement, desktop: 1, round: 4, time: 2.95)
        let missingOrdinary = observe(changedRecord, token: secondElement, desktop: 1, round: 5, time: 3.6, ordinary: false)
        let recycledPID = observe(changedRecord, token: secondElement, desktop: 1, round: 6, time: 4.25, birth: record.launch + 1)
        let newFirst = observe(changedRecord, token: secondElement, desktop: 1, round: 7, time: 4.9)
        let missedRound = observe(changedRecord, token: secondElement, desktop: 1, round: 9, time: 5.55)
        let stable = observe(changedRecord, token: secondElement, desktop: 1, round: 10, time: 6.2)
        #expect(!first && !afterOverview && !changedElement && !changedJournal && !missingOrdinary && !recycledPID)
        #expect(!newFirst && !missedRound && stable)
    }

    @Test func rapidRefreshConfirmsUnchangedGeometryWithoutAcceptingGradualDrift() {
        let record = geometryRecord(), token = UUID()
        var stationary = PublicBoundaryGeometryStability()
        var moving = PublicBoundaryGeometryStability()
        for i in 0...5 {
            let frame = SurfaceRect(x: 30, y: 40, width: 900, height: 700)
            var shifted = frame
            shifted.x += Double(i) * 0.75
            func observe(_ proof: inout PublicBoundaryGeometryStability, _ current: SurfaceRect) -> Bool {
                proof.observe(record: record, sample: .init(pid: record.pid, launch: record.launch,
                    window: record.window, frame: current), axFrame: current, ordinaryConfirmed: true,
                    elementGeneration: token, desktopGeneration: 1, round: UInt64(i + 1),
                    uptime: 1 + Double(i) * 0.08)
            }
            let settled = observe(&stationary, frame)
            let drifting = observe(&moving, shifted)
            #expect(settled == (i >= 4))
            #expect(!drifting)
        }
    }

    @Test func alreadyOriginalGeometryAlsoNeedsTwoRoundsAndNeverOverridesAnAXConflict() {
        var proof = PublicBoundaryGeometryStability()
        let record = geometryRecord()
        let token = UUID()
        let areas = [record.original]
        let sample = PublicBoundaryRecoverySample(pid: record.pid, launch: record.launch, window: record.window, frame: record.original)
        func observe(_ ax: SurfaceRect?, ordinary: Bool = true, round: UInt64, time: Double) -> Bool {
            proof.observeCompleted(record: record, sample: sample, readableAXFrame: ax, visibleAreas: areas,
                ordinaryConfirmed: ordinary, elementGeneration: token, desktopGeneration: 1, round: round, uptime: time)
        }
        let transientOriginal = observe(record.original, round: 1, time: 1)
        let conflictingAX = observe(record.applied, round: 2, time: 1.65)
        let unknownFullscreen = observe(nil, ordinary: false, round: 3, time: 2.3)
        let positiveAXOrdinaryButUnreadableFrame = observe(nil, round: 4, time: 2.95)
        let repeatedSameRound = observe(nil, round: 4, time: 3.6)
        let stableOriginal = observe(nil, round: 5, time: 3.6)
        #expect(!transientOriginal && !conflictingAX && !unknownFullscreen)
        #expect(!positiveAXOrdinaryButUnreadableFrame && !repeatedSameRound && stableOriginal)
    }

    @Test func delayedWindowServerAdjustmentEventuallyConfirmsWithoutLosingTheOriginal() throws {
        var proof = PublicBoundaryGeometryStability()
        let record = pendingAdjustmentRecord(), token = UUID()
        func observe(_ cg: SurfaceRect?, round: UInt64, time: Double) -> PublicBoundaryRecord? {
            proof.confirmApplied(record: record, preparedAdjustment: record,
                sample: cg.map { .init(pid: record.pid, launch: record.launch, window: record.window, frame: $0) },
                axFrame: record.applied, ordinaryConfirmed: true, elementGeneration: token,
                desktopGeneration: 1, round: round, uptime: time)
        }
        // Reproduce AX accepting both writes while WindowServer still publishes
        // the original frame. A later tick must revisit the pending journal even
        // though the final frame no longer needs another boundary correction.
        let lagging = observe(record.original, round: 1, time: 1)
        let unavailable = observe(nil, round: 2, time: 1.65)
        let firstFinal = observe(record.applied, round: 3, time: 2.3)
        let repeatedSameRound = observe(record.applied, round: 3, time: 2.6)
        let confirmed = try #require(observe(record.applied, round: 4, time: 2.95))
        #expect(lagging == nil && unavailable == nil && firstFinal == nil && repeatedSameRound == nil)
        #expect(confirmed.original == record.original && confirmed.applied == record.applied)
        #expect(confirmed.id == record.id && confirmed.bundle == record.bundle && confirmed.pendingFrames.isEmpty)
        #expect(!confirmed.owns(record.original) && !confirmed.owns(record.pendingFrames[1]))
        let restarted = try JSONDecoder().decode(PublicBoundaryRecord.self, from: JSONEncoder().encode(confirmed))
        #expect(restarted == confirmed && restarted.valid && restarted.owns(record.applied))
    }

    @Test func pendingAdjustmentNeverConfirmsAnIntermediateForeignOrUncertainFrame() {
        let record = pendingAdjustmentRecord(), token = UUID()
        let final = PublicBoundaryRecoverySample(pid: record.pid, launch: record.launch, window: record.window, frame: record.applied)
        let intermediate = record.pendingFrames[1]
        let cases: [(PublicBoundaryRecoverySample?, SurfaceRect, Bool)] = [
            (nil, record.applied, true),
            (.init(pid: record.pid + 1, launch: record.launch, window: record.window, frame: record.applied), record.applied, true),
            (.init(pid: record.pid, launch: record.launch + 1, window: record.window, frame: record.applied), record.applied, true),
            (.init(pid: record.pid, launch: record.launch, window: record.window + 1, frame: record.applied), record.applied, true),
            (final, record.applied, false),
            (final, intermediate, true),
            (.init(pid: record.pid, launch: record.launch, window: record.window, frame: intermediate), intermediate, true),
            (.init(pid: record.pid, launch: record.launch, window: record.window, frame: record.original), record.applied, true)
        ]
        #expect(record.owns(intermediate))
        for (sample, ax, ordinary) in cases {
            var proof = PublicBoundaryGeometryStability()
            let first = proof.confirmApplied(record: record, preparedAdjustment: record, sample: final, axFrame: record.applied,
                ordinaryConfirmed: true, elementGeneration: token, desktopGeneration: 1, round: 1, uptime: 1)
            let rejected = proof.confirmApplied(record: record, preparedAdjustment: record, sample: sample, axFrame: ax,
                ordinaryConfirmed: ordinary, elementGeneration: token, desktopGeneration: 1, round: 2, uptime: 1.65)
            let newFirst = proof.confirmApplied(record: record, preparedAdjustment: record, sample: final, axFrame: record.applied,
                ordinaryConfirmed: true, elementGeneration: token, desktopGeneration: 1, round: 3, uptime: 2.3)
            #expect(first == nil && rejected == nil && newFirst == nil)
        }
    }

    @Test func pendingAdjustmentConfirmationCannotCrossADesktopElementOrJournalChange() {
        var proof = PublicBoundaryGeometryStability()
        let record = pendingAdjustmentRecord(), firstElement = UUID(), secondElement = UUID()
        func observe(_ value: PublicBoundaryRecord, token: UUID, desktop: UInt64, round: UInt64, time: Double) -> PublicBoundaryRecord? {
            proof.confirmApplied(record: value, preparedAdjustment: value,
                sample: .init(pid: value.pid, launch: value.launch, window: value.window, frame: value.applied),
                axFrame: value.applied, ordinaryConfirmed: true, elementGeneration: token,
                desktopGeneration: desktop, round: round, uptime: time)
        }
        let first = observe(record, token: firstElement, desktop: 1, round: 1, time: 1)
        let overviewEnded = observe(record, token: firstElement, desktop: 2, round: 2, time: 1.65)
        let changedElement = observe(record, token: secondElement, desktop: 2, round: 3, time: 2.3)
        var changed = record
        changed.pendingFrames = [record.original]
        let changedJournal = observe(changed, token: secondElement, desktop: 2, round: 4, time: 2.95)
        let missedRound = observe(changed, token: secondElement, desktop: 2, round: 6, time: 3.6)
        let stable = observe(changed, token: secondElement, desktop: 2, round: 7, time: 4.25)
        #expect(first == nil && overviewEnded == nil && changedElement == nil && changedJournal == nil && missedRound == nil)
        #expect(stable?.pendingFrames.isEmpty == true)
        // A system-overview invalidation requires a new pair even if the same
        // frame/record is observed immediately afterward.
        proof.reset()
        let afterReset = observe(record, token: secondElement, desktop: 2, round: 8, time: 4.9)
        #expect(afterReset == nil)
    }

    @Test func loadedOrRestoringRecordsCannotUseTheCurrentAdjustmentConfirmation() {
        let record = pendingAdjustmentRecord(), token = UUID()
        var restoration = record
        restoration.prepareRecovery(from: record.applied, to: record.original)
        let final = PublicBoundaryRecoverySample(pid: record.pid, launch: record.launch, window: record.window, frame: record.applied)
        let cases: [(PublicBoundaryRecord, PublicBoundaryRecord?)] = [(record, nil), (restoration, record)]
        for (item, prepared) in cases {
            var proof = PublicBoundaryGeometryStability()
            let first = proof.confirmApplied(record: item, preparedAdjustment: prepared, sample: final, axFrame: record.applied,
                ordinaryConfirmed: true, elementGeneration: token, desktopGeneration: 1, round: 1, uptime: 1)
            let second = proof.confirmApplied(record: item, preparedAdjustment: prepared, sample: final, axFrame: record.applied,
                ordinaryConfirmed: true, elementGeneration: token, desktopGeneration: 1, round: 2, uptime: 1.65)
            #expect(first == nil && second == nil)
        }
    }

    private func pendingAdjustmentRecord() -> PublicBoundaryRecord {
        .init(pid: 42, launch: 123456, window: 101, bundle: "test.boundary",
              original: .init(x: 70, y: 103, width: 1400, height: 763),
              applied: .init(x: 0, y: 103, width: 1224, height: 763),
              pendingFrames: [.init(x: 70, y: 103, width: 1400, height: 763),
                              .init(x: 70, y: 103, width: 1224, height: 763)])
    }

    private func geometryRecord() -> PublicBoundaryRecord {
        .init(pid: 42, launch: 123456, window: 101, bundle: "test.boundary",
              original: .init(x: 0, y: 33, width: 1470, height: 923),
              applied: .init(x: 0, y: 33, width: 1224, height: 923))
    }
}

/// The same production Host methods run against a small controllable worker:
/// one ordinary window restores immediately, one remains temporarily unreadable.
private actor SimulatedBoundaryRecoveryWorker: PublicBoundaryWorking {
    struct Readback: Sendable {
        let originalWindows: Set<String>
        let pending: Set<String>
        let adjustments: Int
    }
    private var gate = PublicBoundaryRecoveryGate()
    private var pending: Set<String> = ["first", "second"]
    private var originalWindows = Set<String>()
    private var adjustments = 0
    private var secondAccessible = false
    private var journalBlocked = false
    private var desktop = MissionControlVisibility.ordinary
    private var desktopGate = PublicBoundaryDesktopGate()

    func allowSecondWindow() { secondAccessible = true }
    func setJournalBlocked(_ value: Bool) { journalBlocked = value }
    func setDesktop(_ value: MissionControlVisibility) { desktop = value }
    func readback() -> Readback { .init(originalWindows: originalWindows, pending: pending, adjustments: adjustments) }

    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        guard let adjust = gate.allowsAdjustment(enabled: enabled, preferenceRevision: preferenceRevision) else {
            return report(trusted: trusted)
        }
        if trusted && ordinaryDesktop() {
            if adjust {
                adjustments += originalWindows.count
                pending.formUnion(originalWindows)
                originalWindows.removeAll()
            } else { restoreAccessibleWindows() }
        }
        return report(trusted: trusted)
    }

    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        gate.beginRecovery(preferenceRevision: preferenceRevision)
        if trusted && ordinaryDesktop() { restoreAccessibleWindows() }
        return report(trusted: trusted)
    }

    private func restoreAccessibleWindows() {
        for key in pending where key == "first" || secondAccessible {
            pending.remove(key); originalWindows.insert(key)
        }
    }

    private func ordinaryDesktop() -> Bool {
        desktopGate.observe((desktop, "controlled-worker", 1, 1.01), now: 1.02)
    }

    private func report(trusted: Bool) -> PublicBoundaryReport {
        let message = desktop != .ordinary ? PublicBoundaryRecoveryReason.desktopUnavailable.message(count: pending.count) :
            journalBlocked ? "窗口恢复记录尚未确认保存。" :
            !trusted ? "等待辅助功能授权，以恢复尚未还原的窗口。" :
            pending.isEmpty ? "窗口已还原。" : PublicBoundaryRecoveryReason.inaccessible.message(count: pending.count)
        return .init(managed: pending.count, pending: pending.count, message: message, recoveryBlocked: journalBlocked)
    }
}
