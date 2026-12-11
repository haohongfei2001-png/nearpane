import CryptoKit
import Foundation
import NearpaneCore
import Security

struct Refusal: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct PublicPin: Codable, Equatable {
    let evidenceID: UUID
    let publicKeyDER: Data
}

struct IssuerKey {
    private static let account = "com.holdsnow.nearpane.physical-qualification." + PublicReleasePreset.r4Version + "." + String(PublicReleasePreset.r4Build)
    private let key: SecureEnclave.P256.Signing.PrivateKey
    let pin: PublicPin

    /// The public identifier is reproducible from this release's nonexportable key, including after a restart.
    static func publicPin(_ publicKey: P256.Signing.PublicKey) -> PublicPin {
        let der = publicKey.derRepresentation
        var bytes = Array(SHA256.hash(data: Data((account + "\0").utf8) + der).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let id = UUID(uuid:(bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
                            bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
        return .init(evidenceID:id, publicKeyDER:der)
    }

    static func open(create: Bool) throws -> Self {
        // A standalone macOS CLI does not have a data-protection keychain access group.
        // The login keychain stores only the device-bound Secure Enclave representation.
        let query: [String:Any] = [
            kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:"com.holdsnow.nearpane.physical-qualification",
            kSecAttrAccount as String:account, kSecUseDataProtectionKeychain as String:false
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary,&result)
        let key: SecureEnclave.P256.Signing.PrivateKey
        if status == errSecSuccess, let handle = result as? Data {
            key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation:handle)
        } else if status == errSecItemNotFound && create {
            guard SecureEnclave.isAvailable,
                  let access = SecAccessControlCreateWithFlags(nil,kSecAttrAccessibleWhenUnlockedThisDeviceOnly,.privateKeyUsage,nil)
            else { throw Refusal("This Mac cannot create the device-bound physical issuer") }
            key = try SecureEnclave.P256.Signing.PrivateKey(accessControl:access)
            var item = query
            item[kSecAttrLabel as String] = account
            item[kSecValueData as String] = key.dataRepresentation
            let saved = SecItemAdd(item as CFDictionary,nil)
            guard saved == errSecSuccess else { throw Refusal("Cannot save device-bound issuer handle (Keychain status \(saved))") }
            let reopened = try open(create:false)
            guard reopened.pin == Self.publicPin(key.publicKey) else { throw Refusal("Stored hardware identity changed") }
            return reopened
        } else {
            throw Refusal("Physical issuer handle unavailable (Keychain status \(status))")
        }
        return .init(key:key,pin:publicPin(key.publicKey))
    }

    @MainActor func envelope(_ qualification: ReviewedQualification) throws -> Data {
        guard qualification.pin == pin else { throw Refusal("Different qualification authority") }
        try qualification.recheck()
        let signature = try key.signature(for:qualification.bytes)
        let encoded = try encode(StageR4ReleaseAuthority.Envelope(payload:qualification.bytes, signature:signature.derRepresentation))
        guard qualification.authority.verify(encoded) != nil else { throw Refusal("The issued device envelope failed product verification") }
        return encoded
    }

    /// Only the independently observed request type can reach the private operation.
    @MainActor func sign(_ grant: ReviewedCohort) throws -> Data {
        guard grant.pin == pin else { throw Refusal("The signed Host uses a different qualification pin") }
        try grant.recheck()
        return try key.signature(for:grant.bytes).derRepresentation
    }
}
