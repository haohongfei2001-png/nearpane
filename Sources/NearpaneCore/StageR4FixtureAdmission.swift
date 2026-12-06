import CryptoKit
import Darwin
import Foundation

/// Approval for one measurement by one already-running Host. The separately signed
/// product evidence decodes a different payload and requires complete StageEngineChecks.
package struct StageR4FixtureAdmission: Sendable {
    package struct Request: Codable, Equatable, Sendable {
        package let purpose: String
        package let evidenceID, challenge: UUID
        package let hostCDHash, workerSHA256, sourceRevision, profile: String
        package let hostPID: Int32
        package let hostBirth: UInt64
        package let profileDevice: Int32
        package let profileInode: UInt64
        package let fixtureCDHash, bystanderCDHash: String
    }
    package let request: Request
    package let issuerKeyDER: Data
    private init(_ request: Request, issuerKeyDER: Data) { self.request = request; self.issuerKeyDER = issuerKeyDER }

    package func matchesLiveProfile() -> Bool {
        let profile = URL(fileURLWithPath: request.profile, isDirectory: true)
        var info = stat(), parent = stat()
        return (try? ProfileLease.checkPath(profile)) != nil && profile.path == OrdinaryProcessImage.canonicalPath(profile) &&
            lstat(profile.path, &info) == 0 && lstat(profile.deletingLastPathComponent().path, &parent) == 0 &&
            [info, parent].allSatisfy({ $0.st_uid == getuid() && $0.st_mode & S_IFMT == S_IFDIR && $0.st_mode & 0o777 == 0o700 }) &&
            info.st_dev == request.profileDevice && info.st_ino == request.profileInode
    }

    package static func challenge(_ nonce: UUID, pin: StageR4ReleaseAuthority, profile: URL,
                                  pid: Int32, birth: UInt64, hostHash: String,
                                  fixture: String, bystander: String) throws -> Request {
        try ProfileLease.checkPath(profile)
        var s = stat(), parent = stat()
        guard profile.path == OrdinaryProcessImage.canonicalPath(profile),
              lstat(profile.path, &s) == 0, lstat(profile.deletingLastPathComponent().path, &parent) == 0,
              [s, parent].allSatisfy({ $0.st_mode & S_IFMT == S_IFDIR && $0.st_uid == getuid() && $0.st_mode & 0o777 == 0o700 }),
              pid > 1, birth > 0, nonce != UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)),
              hostHash.utf8.count == 40, hostHash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              fixture != bystander, [fixture,bystander].allSatisfy({ $0.utf8.count == 40 })
        else { throw CocoaError(.fileReadNoPermission) }
        return .init(purpose: "nearpane.r4.signed-fixture-round-trip.v1", evidenceID: pin.evidence, challenge: nonce,
                     hostCDHash: hostHash, workerSHA256: pin.workerSHA256, sourceRevision: pin.revision,
                     profile: profile.path, hostPID: pid, hostBirth: birth, profileDevice: s.st_dev,
                     profileInode: s.st_ino, fixtureCDHash: fixture, bystanderCDHash: bystander)
    }

    package static func verify(_ bytes: Data, signature: Data, expected: Request,
                               authority: StageR4ReleaseAuthority) -> Self? {
        guard bytes.count <= 4096, signature.count <= 128,
              let key = try? P256.Signing.PublicKey(derRepresentation: authority.publicKeyDER),
              let proof = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              key.isValidSignature(proof, for: bytes),
              let read = try? JSONDecoder().decode(Request.self, from: bytes), read == expected,
              read.purpose == "nearpane.r4.signed-fixture-round-trip.v1", read.evidenceID == authority.evidence,
              read.workerSHA256 == authority.workerSHA256, read.sourceRevision == authority.revision else { return nil }
        return .init(read, issuerKeyDER: authority.publicKeyDER)
    }
}
