import CryptoKit
import Foundation

/// Trust anchor sealed before signing the final Host. Evidence is issued only
/// after measuring that signed Host and the executable of its Spaces module.
public struct StageR4ReleaseAuthority: Sendable {
    public let evidence: UUID
    public let publicKeyDER: Data
    public let workerSHA256: String
    public let revision: String
    public static let assetName = "Nearpane-\(PublicReleasePreset.r4Version)-\(PublicReleasePreset.r4Build)-r4-evidence.json"
    public static let maximumBytes = 98_304

    public struct Payload: Codable, Sendable {
        public let workerSHA256: String
        public let record: StageEngineQualification
        public init(workerSHA256: String, record: StageEngineQualification) {
            self.workerSHA256 = workerSHA256; self.record = record
        }
    }
    public struct Envelope: Codable {
        public let version: Int
        public let payload, signature: Data
        public init(payload: Data, signature: Data) { self.version = 2; self.payload = payload; self.signature = signature }
    }
    public init?(metadata: [String: Any]) {
        guard metadata["CFBundleIdentifier"] as? String == "com.holdsnow.nearpane.alpha",
              metadata["NearpaneReleasePreset"] as? String == PublicReleasePreset.r4Version, metadata["CFBundleVersion"] as? String == String(PublicReleasePreset.r4Build),
              metadata["CFBundleShortVersionString"] as? String == PublicReleasePreset.r4Version, metadata["NearpaneStageEngineABI"] as? Int == 1,
              let pin = metadata["NearpaneR4QualificationPin"] as? [String: String],
              Set(pin.keys) == ["evidenceID", "publicKeyDER"],
              let id = pin["evidenceID"].flatMap(UUID.init(uuidString:)),
              id.uuidString != "00000000-0000-0000-0000-000000000000",
              let encoded = pin["publicKeyDER"], let der = Data(base64Encoded: encoded),
              let key = try? P256.Signing.PublicKey(derRepresentation: der), key.derRepresentation == der,
              let digest = metadata["NearpaneSpacesEngineSHA256"] as? String,
              let revision = metadata["NearpaneSourceRevision"] as? String,
              Self.isHex(digest, count: 64), Self.isHex(revision, count: 40) else { return nil }
        self.evidence = id; self.publicKeyDER = der; self.workerSHA256 = digest; self.revision = revision
    }
    private static func isHex(_ value: String, count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    public func validates(_ payload: Payload) -> Bool {
        let record = payload.record, environment = payload.record.environment
        return record.evidence == evidence && payload.workerSHA256 == workerSHA256 && environment.engineRevision == revision
            && environment.hardware == "Mac17,3" && environment.osBuild == "26A428" && environment.sipEnabled
            && Self.isHex(environment.topology, count: 64) && environment.windowClass == "ordinary-standard" && record.admits(environment)
    }
    public func verify(_ data: Data) -> StageEngineQualification? {
        guard data.count <= Self.maximumBytes, let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.version == 2, envelope.payload.count <= 65_536,
              let key = try? P256.Signing.PublicKey(derRepresentation: publicKeyDER),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: envelope.signature),
              key.isValidSignature(signature, for: envelope.payload),
              let payload = try? JSONDecoder().decode(Payload.self, from: envelope.payload), validates(payload)
        else { return nil }
        return payload.record
    }
}
