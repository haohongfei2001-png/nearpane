import CryptoKit
import Foundation
import Testing
@testable import NearpaneCore

struct StageRuntimeAdmissionTests {
    private func environment(build: String = "26A428", hardware: String = "Mac17,3", topology: String = String(repeating: "c", count: 64),
                             revision: String = String(repeating: "a", count: 40), hash: String = String(repeating: "b", count: 40),
                             sip: Bool = true, permissions: Set<StageVisibilityPermission>? = [.accessibility, .screenCapture]) -> StageEngineEnvironment {
        .init(osBuild: build, engineRevision: revision, hostCDHash: hash, hardware: hardware, topology: topology,
              windowClass: "ordinary-standard", sipEnabled: sip, permissions: permissions)
    }

    private func qualification(_ environment: StageEngineEnvironment? = nil, failure: StageEngineCheck? = nil) -> StageEngineQualification {
        var checks = Dictionary(uniqueKeysWithValues: StageEngineCheck.required(for: .spaces).map { ($0, StageEngineFinding.pass) })
        if let failure { checks[failure] = .fail }
        return .init(backend: .spaces, environment: environment ?? self.environment(), evidence: UUID(), checks: checks,
            comparison: .init(protocolDigest: "fixture", samplesPerDirection: 100,
                firstFrame: .init(p50: 1, p95: 2, p99: 3), interactive: .init(p50: 2, p95: 3, p99: 4),
                settled: .init(p50: 3, p95: 4, p99: 5), longestSettling: 6, frameGapP99: 2, droppedFramePercent: 0,
                idleCPU: 1, burstCPU: 2, windowServerCPU: 2, replaydCPU: 1, memoryMB: 2,
                reference: .init(appleFirstFrameP95: 55, appleInteractiveP95: 75, nominalInterval: 16.7,
                    frameGapP95: 5, longestGap: 18, recoverySeconds: 1)))
    }

    @Test func supportedFamilyIncludesPointUpdatesButDoesNotGuessTheNextABI() {
        for build in ["26A428", "26A434", "26B12", "26D105b"] { #expect(StageEngineRuntimeSupport.supportsSystemBuild(build)) }
        for build in ["", "26", "26A", "26a428", "26A12/other", "27A428", "25A428", "026A428"] {
            #expect(!StageEngineRuntimeSupport.supportsSystemBuild(build))
        }
    }

    @Test func usersHardwareAndDisplayChangesDoNotInvalidateAQualifiedRelease() {
        let record = qualification()
        let live = environment(build: "26B200", hardware: "Mac18,2", topology: String(repeating: "d", count: 64),
                               permissions: Set(StageVisibilityPermission.allCases))
        #expect(record.admits(live))
        #expect(StageEngineQualification.choose([record], in: live) == record)
        // The source receipt still reports its exact measured environment.
        #expect(record.environment == environment())
        let owner = StageEngineOwner(qualification: record, generation: UUID(), environment: live)
        #expect(owner.environment == live)
        #expect(owner.environment != record.environment)
        #expect(owner.evidence == record.evidence)
    }

    @Test func codeIdentityActualPermissionsAndNativeSupportRemainRequired() {
        let record = qualification()
        for live in [environment(revision: String(repeating: "e", count: 40)), environment(hash: String(repeating: "f", count: 40)),
                     environment(build: "27A1"), environment(topology: ""), environment(hardware: ""), environment(sip: false),
                     environment(permissions: [.accessibility]), environment(permissions: [.screenCapture]), environment(permissions: nil)] {
            #expect(!record.admits(live))
            #expect(StageEngineQualification.choose([record], in: live) == nil)
        }
        #expect(!qualification(environment(permissions: nil)).admits(environment()))
        #expect(!qualification(failure: .crashRecovery).admits(environment()))
        #expect(StageEngineQualification.choose([record], in: environment(), excluding: [record.evidence]) == nil)
    }

    @Test func signedEvidenceMayDescribeADifferentTestMacWithoutChangingItsFacts() throws {
        let key = P256.Signing.PrivateKey(), record = qualification(environment(build: "26B200", hardware: "Mac18,2"))
        let digest = String(repeating: "d", count: 64)
        let authority = try #require(StageR4ReleaseAuthority(metadata: [
            "CFBundleIdentifier": "com.holdsnow.nearpane.alpha", "CFBundleVersion": String(PublicReleasePreset.r4Build),
            "CFBundleShortVersionString": PublicReleasePreset.r4Version, "NearpaneReleasePreset": PublicReleasePreset.r4Version,
            "NearpaneStageEngineABI": 1, "NearpaneR4QualificationPin": ["evidenceID": record.evidence.uuidString,
                "publicKeyDER": key.publicKey.derRepresentation.base64EncodedString()],
            "NearpaneSpacesEngineSHA256": digest, "NearpaneSourceRevision": record.environment.engineRevision
        ]))
        let bytes = try JSONEncoder().encode(StageR4ReleaseAuthority.Payload(workerSHA256: digest, record: record))
        let signed = try JSONEncoder().encode(StageR4ReleaseAuthority.Envelope(payload: bytes, signature: key.signature(for: bytes).derRepresentation))
        #expect(authority.verify(signed) == record)
        let changed = StageR4ReleaseAuthority.Envelope(payload: bytes + Data([10]), signature: try key.signature(for: bytes).derRepresentation)
        #expect(try authority.verify(JSONEncoder().encode(changed)) == nil)
    }
}
