import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor
struct PublicBoundaryRecoveryTests {
    private func temporarySupport() throws -> URL {
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("nearpane-recovery-" + UUID().uuidString, isDirectory: true)
        // The simulated worker does not call the production worker's load(),
        // which creates this directory before the setting is first changed.
        try FileManager.default.createDirectory(at: support.appendingPathComponent("PublicBoundary", isDirectory: true),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return support.resolvingSymlinksInPath().standardizedFileURL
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
            await boundary.refresh(processes: [], reservation: nil, visibleAreas: [], trusted: true)
        }
        let partial = await worker.readback()
        #expect(partial.originalWindows == ["first"])
        #expect(partial.adjustments == 0 && partial.pending == ["second"])
        #expect(try Data(contentsOf: preference) == saved)

        // Turning the setting off is still restoration-only; only an explicit
        // subsequent enable may resize the already restored first window.
        boundary.setEnabled(false)
        await boundary.refresh(processes: [], reservation: nil, visibleAreas: [], trusted: true)
        #expect(await worker.readback().adjustments == 0)
        boundary.setEnabled(true)
        await boundary.refresh(processes: [], reservation: nil, visibleAreas: [], trusted: true)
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
        await boundary.refresh(processes: [], reservation: nil, visibleAreas: [], trusted: true)
        #expect(boundary.pendingRecoveryCount == 0 && boundary.recoveringAfterQuit)
        #expect(boundary.status.contains("恢复记录尚未确认保存"))
        #expect(!boundary.status.hasPrefix("窗口已恢复"))
        #expect(!(await boundary.finish(processes: [], visibleAreas: [], trusted: true)))

        await worker.setJournalBlocked(false)
        await boundary.refresh(processes: [], reservation: nil, visibleAreas: [], trusted: true)
        #expect(boundary.enabled && boundary.recoveringAfterQuit)
        #expect(boundary.pendingRecoveryCount == 0 && !boundary.needsPermission)
        #expect(boundary.status.contains("请重试退出"))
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

    func allowSecondWindow() { secondAccessible = true }
    func setJournalBlocked(_ value: Bool) { journalBlocked = value }
    func readback() -> Readback { .init(originalWindows: originalWindows, pending: pending, adjustments: adjustments) }

    func tick(processes: [PublicBoundaryProcess], reservation: PublicBoundaryReservation?, visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        guard let adjust = gate.allowsAdjustment(enabled: enabled, preferenceRevision: preferenceRevision) else {
            return report(trusted: trusted)
        }
        if trusted {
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
        if trusted { restoreAccessibleWindows() }
        return report(trusted: trusted)
    }

    private func restoreAccessibleWindows() {
        for key in pending where key == "first" || secondAccessible {
            pending.remove(key); originalWindows.insert(key)
        }
    }

    private func report(trusted: Bool) -> PublicBoundaryReport {
        let message = journalBlocked ? "窗口恢复记录尚未确认保存。" :
            !trusted ? "等待辅助功能授权，以恢复尚未还原的窗口。" :
            pending.isEmpty ? "窗口已还原。" : PublicBoundaryRecoveryReason.inaccessible.message(count: pending.count)
        return .init(managed: pending.count, pending: pending.count, message: message, recoveryBlocked: journalBlocked)
    }
}
