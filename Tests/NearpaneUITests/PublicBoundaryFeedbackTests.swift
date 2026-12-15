import Foundation
import Testing
@testable import NearpaneUI
import NearpaneCore

@MainActor struct PublicBoundaryFeedbackTests {
    private func support() throws -> URL {
        let result = FileManager.default.temporaryDirectory
            .appendingPathComponent("boundary-feedback-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        return result.resolvingSymlinksInPath().standardizedFileURL
    }

    @Test func aPauseDoesNotDismissAnUnresolvedFailureAndSuccessfulReadbackDoes() async throws {
        let directory = try support()
        defer { try? FileManager.default.removeItem(at: directory) }
        let worker = FeedbackWorker()
        let boundary = PublicBoundaryAvoidance(support: directory, worker: worker)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        let issue = try #require(boundary.adjustmentIssue)
        #expect(issue.contains("最小尺寸"))
        #expect(boundary.actionableAdjustmentIssue == issue)

        await worker.pause()
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(boundary.adjustmentIssue == issue)
        await worker.resolve()
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        #expect(boundary.adjustmentIssue == nil)
        #expect(boundary.actionableAdjustmentIssue == nil)
    }

    @Test func explicitRetryPreservesPreferencesAndCannotResumeCancelledQuitRecovery() async throws {
        let directory = try support()
        defer { try? FileManager.default.removeItem(at: directory) }
        let worker = FeedbackWorker()
        let boundary = PublicBoundaryAvoidance(support: directory, worker: worker)
        boundary.setEnabled(true)
        let preference = directory.appendingPathComponent("PublicBoundary/preferences.json")
        let saved = try Data(contentsOf: preference)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        await boundary.retryAdjustments()
        #expect(await worker.retries == 1)
        #expect(boundary.pendingRecoveryCount == 2)
        #expect(try Data(contentsOf: preference) == saved)

        #expect(!(await boundary.finish(processes: [], visibleAreas: [], trusted: true)))
        #expect(boundary.recoveringAfterQuit)
        await boundary.retryAdjustments()
        #expect(await worker.retries == 1)
        #expect(boundary.pendingRecoveryCount == 2)
        #expect(try Data(contentsOf: preference) == saved)
    }

    @Test func negotiatedWidthPersistsThroughSuccessAndPausesAndReleasesOnlyOnFreshEvidence() async throws {
        let directory = try support()
        defer { try? FileManager.default.removeItem(at: directory) }
        let worker = FeedbackWorker()
        let boundary = PublicBoundaryAvoidance(support: directory, worker: worker)
        boundary.setEnabled(true)
        let preference = directory.appendingPathComponent("PublicBoundary/preferences.json")
        let saved = try Data(contentsOf: preference)
        let area = SurfaceRect(width: 1440, height: 900)
        let reservation = PublicBoundaryReservation(displayID: "main", screen: area, usable: area,
            ordinary: .init(width: 1012, height: 900))
        let constraint = try #require(PublicBoundaryWidthConstraint(reservation: reservation, minimumWindowWidth: 1200))
        var changes = 0
        boundary.widthConstraintsDidChange = { changes += 1 }
        await worker.setWidthConstraints([constraint])
        await boundary.refresh(processes: [], reservations: [reservation], visibleAreas: [area], trusted: true)
        #expect(boundary.maximumPanelWidth(on: "main", edge: .right) == 232)
        #expect(boundary.maximumPanelWidth(on: "other", edge: .right) == nil)
        #expect(boundary.maximumPanelWidth(on: "main", edge: .left) == nil)
        await worker.resolve()
        for _ in 0..<4 {
            await boundary.refresh(processes: [], reservations: [reservation], visibleAreas: [area], trusted: true)
        }
        #expect(changes == 1 && boundary.adjustmentIssue == nil)
        await worker.pause()
        await worker.setWidthConstraints(nil)
        await boundary.refresh(processes: [], reservations: [reservation], visibleAreas: [area], trusted: true)
        #expect(changes == 1 && boundary.maximumPanelWidth(on: "main", edge: .right) == 232)
        await worker.setWidthConstraints([])
        await boundary.refresh(processes: [], reservations: [reservation], visibleAreas: [area], trusted: true)
        #expect(changes == 2 && boundary.maximumPanelWidth(on: "main", edge: .right) == nil)
        let unchangedPreference = try Data(contentsOf: preference)
        #expect(boundary.pendingRecoveryCount == 2 && unchangedPreference == saved)
        await worker.setWidthConstraints([constraint])
        await boundary.refresh(processes: [], reservations: [reservation], visibleAreas: [area], trusted: true)
        boundary.setEnabled(false)
        #expect(boundary.maximumPanelWidth(on: "main", edge: .right) == nil)
        #expect(boundary.pendingRecoveryCount == 2)
    }
}

private actor FeedbackWorker: PublicBoundaryWorking {
    private var unavailable: Int? = 1
    private var widthConstraints: [PublicBoundaryWidthConstraint]?
    private(set) var retries = 0
    func pause() { unavailable = nil }
    func resolve() { unavailable = 0 }
    func retryAdjustments() { retries += 1 }
    func setWidthConstraints(_ values: [PublicBoundaryWidthConstraint]?) { widthConstraints = values }

    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        .init(managed: 2, pending: 2,
              message: unavailable == nil ? "正在移动窗口。" : unavailable == 0 ? "窗口已避让。" : "此窗口的最小尺寸无法容纳在当前工作区域。",
              unavailable: unavailable, widthConstraints: widthConstraints)
    }

    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        .init(managed: 2, pending: 2, message: "等待恢复窗口。")
    }
}
