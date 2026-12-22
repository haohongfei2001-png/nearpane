import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct PresentationPauseBoundaryTests {
    @Test func pauseRestoresOnlyAndRespectsLatestPreference() async throws {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("pause-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let worker = PauseWorker()
        let boundary = PublicBoundaryAvoidance(support: directory, worker: worker)
        func tick() async {
            await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: true)
        }
        await tick()
        boundary.setUserPaused(true)
        await tick()
        #expect(boundary.enabled)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("PublicBoundary/preferences.json").path))
        boundary.setUserPaused(false)
        await tick()
        boundary.setUserPaused(true)
        boundary.setEnabled(false)
        boundary.setUserPaused(false)
        await tick()
        #expect(!boundary.enabled)
        #expect(await worker.history == [true, false, true, false])
        boundary.setEnabled(true)
        let complete = await boundary.finish(processes: [], visibleAreas: [], trusted: true)
        #expect(!complete)
        boundary.setUserPaused(true)
        boundary.setUserPaused(false)
        await tick()
        #expect(boundary.recoveringAfterQuit)
        #expect(await worker.history.last == false)
    }
}

private actor PauseWorker: PublicBoundaryWorking {
    private(set) var history = [Bool]()
    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation],
              visibleAreas: [SurfaceRect], enabled: Bool, preferenceRevision: UInt64,
              trusted: Bool) -> PublicBoundaryReport {
        history.append(enabled)
        return .init(managed: 0, pending: 0, message: "")
    }
    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        .init(managed: 1, pending: 1, message: "等待窗口恢复。")
    }
}
