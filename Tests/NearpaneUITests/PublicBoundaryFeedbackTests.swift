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
}

private actor FeedbackWorker: PublicBoundaryWorking {
    private var unavailable: Int? = 1
    private(set) var retries = 0
    func pause() { unavailable = nil }
    func resolve() { unavailable = 0 }
    func retryAdjustments() { retries += 1 }

    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        .init(managed: 2, pending: 2,
              message: unavailable == nil ? "正在移动窗口。" : unavailable == 0 ? "窗口已避让。" : "此窗口的最小尺寸无法容纳在当前工作区域。",
              unavailable: unavailable)
    }

    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        .init(managed: 2, pending: 2, message: "等待恢复窗口。")
    }
}
