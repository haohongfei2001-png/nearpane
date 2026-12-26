import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct PresentationPauseBoundaryTests {
    @Test func pauseStopsAllWindowWorkAndRespectsLatestPreference() async throws {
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
        #expect(await worker.history == [true, true])
        boundary.setEnabled(true)
        boundary.stopForExit()
        boundary.setUserPaused(true)
        boundary.setUserPaused(false)
        await tick()
        #expect(await worker.history == [true, true])
    }
}

private actor PauseWorker: PublicBoundaryWorking {
    private(set) var history = [Bool]()
    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation],
              visibleAreas: [SurfaceRect], enabled: Bool, preferenceRevision: UInt64,
              trusted: Bool, management: SpaceManagementInput?) -> PublicBoundaryReport {
        history.append(enabled)
        return .init(managed: 0, message: "")
    }
}
