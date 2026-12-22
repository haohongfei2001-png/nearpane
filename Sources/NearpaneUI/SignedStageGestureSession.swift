import Darwin
import Foundation
import NearpaneCore

/// No input is generated here. The physical operator chooses a group and performs the gestures.
@MainActor struct SignedStageGestureSession {
    enum Signal: String { case release, stop }
    struct Identity: Codable, Equatable {
        let nonce: UUID, challenge: UUID, hostPID: Int32, hostBirth: UInt64
        static func matches(_ bytes: Data, _ expected: Self) -> Bool {
            guard let row = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  Set(row.keys) == ["nonce", "challenge", "hostPID", "hostBirth"] else { return false }
            return (try? JSONDecoder().decode(Self.self, from: bytes)) == expected
        }
    }

    private let cohort: SignedStageProductCohort, supervisor: OrdinaryProcessImage
    private let identity: Identity

    init(_ cohort: SignedStageProductCohort) throws {
        let r = cohort.grant.request
        guard r.phase == .product, getppid() > 1 else { throw StageSwitchError.ownership }
        for signal in [Signal.release, .stop] {
            var existing = stat()
            let file = r.phaseDirectory.appendingPathComponent("physical-gesture-" + signal.rawValue + ".json")
            guard lstat(file.path, &existing) == -1, errno == ENOENT else { throw StageSwitchError.ownership }
        }
        supervisor = try OrdinaryProcessImage.read(getppid())
        self.cohort = cohort
        identity = .init(nonce: r.nonce, challenge: r.challenge, hostPID: r.hostPID, hostBirth: r.hostBirth)
    }

    func publish(_ name: String, status: String, fields: [String: Any]) throws {
        var record = fields
        record["schema"] = 1; record["status"] = status
        record["nonce"] = identity.nonce.uuidString.lowercased(); record["challenge"] = identity.challenge.uuidString.lowercased()
        record["hostPID"] = identity.hostPID; record["hostBirth"] = identity.hostBirth
        let bytes = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        try SignedStageProductCohort.writeOnce(bytes, to: cohort.grant.request.phaseDirectory.appendingPathComponent(name))
    }

    func wait(for signal: Signal) async throws {
        let directory = cohort.grant.request.phaseDirectory
        func read(_ value: Signal) throws -> Bool {
            let path = directory.appendingPathComponent("physical-gesture-" + value.rawValue + ".json")
            var statbuf = stat()
            if lstat(path.path, &statbuf) != 0, errno == ENOENT { return false }
            guard let data = StageR4CohortAdmission.privateBytes(path), Identity.matches(data, identity) else {
                throw StageSwitchError.ownership
            }
            return true
        }
        while !Task.isCancelled {
            guard getppid() == supervisor.pid, (try? OrdinaryProcessImage.read(supervisor.pid)) == supervisor,
                  cohort.grant.matchesLiveProfile(URL(fileURLWithPath: cohort.grant.request.profile)) else {
                throw StageSwitchError.ownership
            }
            if signal == .release, try read(.stop) { throw StageSwitchError.interrupted }
            if try read(signal) { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw CancellationError()
    }
}
