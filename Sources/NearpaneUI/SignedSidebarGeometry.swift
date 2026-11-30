import Foundation
import NearpaneCore

/// Synchronizes the real product actions with an independent AX/CG observer.
/// The observer's reply cannot supply a window, group or additional dispatch permission.
@MainActor struct SignedSidebarGeometry {
    let cohort: SignedStageProductCohort
    init(_ cohort: SignedStageProductCohort) { self.cohort = cohort }

    func read(label: String, step: String, group: UUID, selected: UUID, generation: UUID) async throws {
        let r = cohort.grant.request, token = UUID()
        let stem = "sidebar-" + label + "-" + step
        let request: [String: Any] = ["nonce": r.nonce.uuidString, "challenge": r.challenge.uuidString,
            "hostPID": r.hostPID, "hostBirth": r.hostBirth, "request": token.uuidString, "step":step, "case":label,
            "group":group.uuidString, "selected": selected.uuidString, "generation": generation.uuidString]
        try SignedStageProductCohort.writeOnce(JSONSerialization.data(withJSONObject: request, options: .sortedKeys),
                                              to: r.phaseDirectory.appendingPathComponent(stem + ".request.json"))
        let path = r.phaseDirectory.appendingPathComponent(stem + ".ack.json")
        let until = ContinuousClock.now.advanced(by: .seconds(20))
        while !Task.isCancelled, ContinuousClock.now < until,
              cohort.grant.matchesLiveProfile(URL(fileURLWithPath: r.profile)) {
            if let bytes = StageR4CohortAdmission.privateBytes(path) {
                guard let row = try JSONSerialization.jsonObject(with: bytes) as? [String: String], row == ["request": token.uuidString] else {
                    throw StageSwitchError.incomplete
                }
                return
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw StageSwitchError.interrupted
    }
}
