import CNearpaneWindowEngine
import Foundation
import NearpaneCore

/// One enrolled ordinary target and one private pipe. The caller cannot send arbitrary
/// worker opcodes or change the bound window, frame, group, home or generation.
package actor EnrolledSpacesTrial {
    struct Sequence {
        enum Operation { case launch, hide, read, show }
        private static let operations: [Operation] = [.launch, .hide, .read, .read, .show, .read, .read]
        private var index = 0, pending = false, stopped = false

        mutating func take(_ operation: Operation) throws {
            guard !stopped, !pending, Self.operations.indices.contains(index), Self.operations[index] == operation else {
                throw StageSwitchError.ownership
            }
            pending = true
        }
        mutating func received(_ status: UInt32) {
            guard pending, status == NP_PASS else { return }
            index += 1
            pending = false
        }
        mutating func stop() { stopped = true }
    }
    private var sequence = Sequence()
    private let engine: SpacesEngineWorker
    package let owner: StageEngineOwner
    private let profile: URL
    private let admission: StageR4FixtureAdmission
    private let window: NativeSpaceWindow
    private let lifetime: UUID
    private let member = UUID(), group = UUID()
    private let scope: StageGroupScope
    private let home: UInt64
    private let frame: SurfaceRect

    package init(admission: StageR4FixtureAdmission, environment: StageEngineEnvironment,
                 executable: URL, window: NativeSpaceWindow, lifetime: UUID,
                 scope: StageGroupScope, home: UInt64, frame: SurfaceRect) throws {
        let r = admission.request
        let profile = URL(fileURLWithPath: r.profile, isDirectory: true)
        let host = try OrdinaryProcessImage.read(getpid())
        guard admission.matchesLiveProfile(), host.pid == r.hostPID, host.launch == r.hostBirth,
              host.executable.path == "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost",
              environment.hostCDHash == r.hostCDHash, environment.engineRevision == r.sourceRevision,
              environment.osBuild == "26A428", environment.hardware == "Mac17,3", environment.sipEnabled,
              window.pid > 1, window.birth > 0, window.number > 0, home > 0,
              executable.path == SpacesWorkerLifecycle.installedWorker(in: profile).path
        else { throw StageSwitchError.ownership }
        let owner = StageEngineOwner(spacesCandidate: environment, generation: r.challenge, evidence: r.evidenceID)
        guard let engine = SpacesEngineWorker(owner: owner, profile: profile, executable: executable) else { throw StageSwitchError.unavailable }
        self.owner = owner; self.profile = profile; self.engine = engine; self.admission = admission
        self.window = window; self.lifetime = lifetime; self.scope = scope; self.home = home; self.frame = frame
    }

    private func verifyFixture() throws {
        let r = admission.request
        let path = "/private/tmp/nearpane-membership." + r.challenge.uuidString.lowercased() + "/Interactive Windows.app/Contents/MacOS/InteractiveWindows"
        let before = try OrdinaryProcessImage.read(window.pid)
        guard admission.matchesLiveProfile(), before.launch == window.birth, OrdinaryProcessImage.canonicalPath(before.executable) == path,
              try OrdinaryProcessImage.signingDigest(window.pid).map({ String(format: "%02x", $0) }).joined() == r.fixtureCDHash,
              try OrdinaryProcessImage.read(window.pid) == before else { throw StageSwitchError.ownership }
    }

    package func launch() async throws -> NativeStageEngineReceipt {
        try sequence.take(.launch)
        try verifyFixture()
        let row = try await engine.launchSpaces(expectedEpoch: engine.acquisitionEpoch)
        guard SpacesResearchReceipt.launchConfirmed(row, expectedEpoch: engine.acquisitionEpoch,
                    observedEpoch: try engine.currentEpoch(), expectedHome: home) else { throw StageSwitchError.incomplete }
        sequence.received(row.status)
        return row
    }
    private func one(_ operation: UInt32) async throws -> NativeStageEngineReceipt {
        let task = NativeStageEngineRequest(backend: UInt32(NP_SPACES), operation: operation, intent: UUID(),
                    group: group, scope: scope, member: member, lifetime: lifetime, generation: owner.generation,
                    window: window, nativeID: home, frame: frame)
        return try await engine.submit(task, timeoutMilliseconds: 2000, expectedEpoch: engine.acquisitionEpoch)
    }

    package func hide() async throws -> NativeStageEngineReceipt {
        try sequence.take(.hide)
        try verifyFixture()
        let row = try await one(UInt32(NP_HIDE))
        sequence.received(row.status)
        return row
    }
    package func show() async throws -> NativeStageEngineReceipt {
        try sequence.take(.show)
        try verifyFixture()
        let row = try await one(UInt32(NP_SHOW))
        sequence.received(row.status)
        return row
    }
    package func read() async throws -> NativeStageEngineReceipt {
        try sequence.take(.read)
        try verifyFixture()
        let row = try await one(UInt32(NP_READBACK))
        sequence.received(row.status)
        return row
    }
    package func release() async -> Bool {
        sequence.stop()
        let engine = engine
        let clean = await Task.detached {
            do {
                let result = try await engine.releaseSpaces(expectedEpoch: try engine.currentEpoch())
                guard result.status == NP_PASS, result.owned == 0, result.flags & UInt32(NP_OWNED) == 0 else { return false }
                return await engine.close()
            } catch { return await engine.close() }
        }.value
        guard clean else { return false }
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            if SpacesWorkerLifecycle.liveHostWorkerReturned(owner: owner, profile: profile) { return true }
            try? await Task.sleep(for: .milliseconds(40))
        } while ContinuousClock.now < deadline
        return false
    }
}
