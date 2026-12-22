import CryptoKit
import Foundation
import Testing
@testable import NearpanePhysicalIssuer

struct PhysicalIssuerTests {
    @Test func publicPinCanBeRecoveredWithoutReadingPrivateMaterial() throws {
        let a = P256.Signing.PrivateKey().publicKey, b = P256.Signing.PrivateKey().publicKey
        let pin = IssuerKey.publicPin(a)
        #expect(pin == IssuerKey.publicPin(try .init(derRepresentation:a.derRepresentation)))
        #expect(pin != IssuerKey.publicPin(b))
        #expect(pin.publicKeyDER == a.derRepresentation)
        #expect(try JSONDecoder().decode(PublicPin.self,from:encode(pin)) == pin)
    }

    @MainActor @Test func rawBytesAndQualificationPayloadHaveNoSigningEntrypoint() {
        for name in ["sign","sign-file","qualification","qualification-payload","PASS","approve"] {
            #expect(throws:Refusal.self) { try run([name,"/private/tmp/unused"]) }
        }
        #expect(throws:Refusal.self) { try run(["issue","candidate","acceptance","performance","system"]) }
    }

    @Test func signedOutputIsExclusiveAndDurable() throws {
        let dir = URL(fileURLWithPath:"/private/tmp/r4-issuer-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:dir) }
        let url = dir.appendingPathComponent("output")
        try writeNew(Data([1,2]),to:url)
        #expect(throws:Refusal.self) { try writeNew(Data([9]),to:url) }
        #expect(try Data(contentsOf:url) == Data([1,2]))
    }
}
