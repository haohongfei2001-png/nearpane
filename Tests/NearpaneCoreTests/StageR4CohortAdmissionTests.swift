import CryptoKit
import Darwin
import Foundation
import Testing
@testable import NearpaneCore

@MainActor struct StageR4CohortAdmissionTests {
    typealias Cohort = StageR4CohortAdmission
    let key = P256.Signing.PrivateKey()
    let id = UUID()
    let source = String(repeating: "1", count: 40)
    let worker = String(repeating: "2", count: 64)

    func authority() throws -> StageR4ReleaseAuthority {
        try #require(StageR4ReleaseAuthority(metadata: [
            "CFBundleIdentifier":"com.holdsnow.nearpane.alpha", "NearpaneReleasePreset":PublicReleasePreset.r4Version,
            "CFBundleShortVersionString":PublicReleasePreset.r4Version, "CFBundleVersion":String(PublicReleasePreset.r4Build),
            "NearpaneStageEngineABI":1, "NearpaneSourceRevision":source, "NearpaneSpacesEngineSHA256":worker,
            "NearpaneR4QualificationPin":["evidenceID":id.uuidString,"publicKeyDER":key.publicKey.derRepresentation.base64EncodedString()]
        ]))
    }

    func request(nonce: UUID = UUID(), challenge: UUID = UUID(), phase: Cohort.Phase = .product) -> Cohort.Request {
        let root = "/private/tmp/nearpane-r4-product." + nonce.uuidString.lowercased()
        let frame = SurfaceRect(width: 100, height: 100)
        let fixtures = ["A","B"].enumerated().map { i, role in
            let dir = root + "/" + role
            let numbers: [UInt32] = i == 0 ? [31,32] : [33]
            return Cohort.Fixture(role:role,pid:Int32(i+100),birth:UInt64(i+200),executable:dir + "/fixture",
                cdhash:source,directory:dir,windows:numbers.enumerated().map { .init(index:$0.offset,number:$0.element,frame:frame) })
        }
        return Cohort.Request(evidenceID:id,nonce:nonce,challenge:challenge,phase:phase,bootID:UUID(),hostPID:42,
            hostBirth:1234,hostCDHash:source,workerSHA256:worker,sourceRevision:source,profile:root + "/profile/Nearpane",
            profileDevice:7,profileInode:8,configurationSHA256:worker,controllerSHA256:worker,systemHelperSHA256:nil,
            scope:.init(display:UUID(),nativeSpace:UUID()),home:10,fixtures:fixtures)
    }

    @Test func exactSignedCohortIsSeparateFromProductionAndCannotOpenTestHost() throws {
        let pin = try authority()
        for phase in [Cohort.Phase.product,.hostCrash,.restartLifecycle] {
            let r = request(phase:phase)
            let bytes = try JSONEncoder().encode(r) + Data([10])
            let signature = try key.signature(for:bytes).derRepresentation
            #expect(Cohort.signedRequest(bytes,signature:signature,expected:r,authority:pin))
            #expect(Cohort.verify(bytes:bytes,signature:signature,expected:r,authority:pin) == nil)
            let ordinary = StageR4ReleaseAuthority.Envelope(payload:bytes,signature:signature)
            #expect(try pin.verify(JSONEncoder().encode(ordinary)) == nil)
            let wrong = try P256.Signing.PrivateKey().signature(for:bytes).derRepresentation
            #expect(!Cohort.signedRequest(bytes,signature:wrong,expected:r,authority:pin))
            #expect(!Cohort.signedRequest(bytes,signature:signature,expected:request(nonce:r.nonce,phase:phase),authority:pin))
        }
    }

    @Test func signedStructuralChangesCannotExtendGrant() throws {
        let pin = try authority(), r = request()
        let base = try #require(JSONSerialization.jsonObject(with:JSONEncoder().encode(r)) as? [String:Any])
        for field in ["purpose","schema","challenge","profile","evidenceID","workerSHA256","emptyFrame","duplicateMember",
                      "newMember","samePID","fixturePath","unrecognizedAuthority"] {
            var fields = base
            var fixtures = try #require(fields["fixtures"] as? [[String:Any]])
            var members = try #require(fixtures[0]["windows"] as? [[String:Any]])
            switch field {
            case "purpose": fields[field] = "nearpane.r4.fixture.v1"
            case "schema": fields[field] = 2
            case "challenge": fields[field] = r.nonce.uuidString
            case "profile": fields[field] = "/private/tmp/profile/Nearpane"
            case "evidenceID": fields[field] = UUID().uuidString
            case "workerSHA256": fields[field] = String(repeating:"0",count:64)
            case "emptyFrame": members[0]["frame"] = ["x":0,"y":0,"width":0,"height":100]
            case "duplicateMember": members[1]["number"] = members[0]["number"]
            case "newMember": members.append(["index":2,"number":89,"frame":members[0]["frame"]!])
            case "samePID": fixtures[1]["pid"] = fixtures[0]["pid"]
            case "fixturePath": fixtures[0]["executable"] = "/Applications/Other.app/Contents/MacOS/Other"
            default: fields["allWindows"] = true
            }
            fixtures[0]["windows"] = members
            fields["fixtures"] = fixtures
            let bytes = try JSONSerialization.data(withJSONObject:fields)
            let changed = try JSONDecoder().decode(Cohort.Request.self,from:bytes)
            let signature = try key.signature(for:bytes).derRepresentation
            #expect(!Cohort.signedRequest(bytes,signature:signature,expected:changed,authority:pin), "\(field)")
        }
    }

    @Test func newHostMustKeepTheOriginalCohortAndProfile() throws {
        let original = request()
        let frozen = try #require(JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as? [String:Any])
        for change in ["freshHost","returnedLayout","sameHost","sameChallenge","replacedProfile","otherBoot","otherScope","newFixture","otherSource"] {
            var fields = frozen
            fields["phase"] = "hostCrash"
            fields["hostBirth"] = change == "sameHost" ? original.hostBirth : original.hostBirth + 100
            fields["challenge"] = change == "sameChallenge" ? original.challenge.uuidString : UUID().uuidString
            if change == "replacedProfile" { fields["profileInode"] = 123 }
            if change == "otherBoot" { fields["bootID"] = UUID().uuidString }
            if change == "otherScope" { fields["scope"] = ["display":UUID().uuidString,"nativeSpace":original.scope.nativeSpace.uuidString] }
            if change == "otherSource" { fields["sourceRevision"] = String(repeating:"a",count:40) }
            if change == "newFixture" {
                var fixtures = try #require(fields["fixtures"] as? [[String:Any]])
                fixtures[0]["birth"] = 123
                fields["fixtures"] = fixtures
            }
            if change == "returnedLayout" {
                var fixtures = try #require(fields["fixtures"] as? [[String:Any]])
                var members = try #require(fixtures[0]["windows"] as? [[String:Any]])
                members[0]["frame"] = ["x":0,"y":31,"width":778,"height":678]
                fixtures[0]["windows"] = members
                fields["fixtures"] = fixtures
            }
            let current = try JSONDecoder().decode(Cohort.Request.self,from:JSONSerialization.data(withJSONObject:fields))
            #expect(Cohort.continuesEnrollment(current,from:original) == (["freshHost","returnedLayout"].contains(change)), "\(change)")
        }
    }

    @Test func arrivalComesFromTheSameKernelPeerAndLiveCommand() throws {
        let r = request(phase:.restartLifecycle)
        // This private, disposable child implements only the challenge response. It has no AX/UI capability.
        let server = #"""
        import json, os, socket, sys
        mode, directory = sys.argv[1:]
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.bind(directory + "/arrival.sock")
        server.listen(1)
        print("ready", flush=True)
        conn, _ = server.accept()
        with conn:
            buf = conn.makefile("rb").readline(2048)
            if buf:
                message = json.loads(buf)
                if mode == "expired":
                    import time
                    time.sleep(0.9)
                message.update(pid=os.getpid(),birth=2048,index=2,number=40,originalNumbers=[31,32])
                if mode == "replay": message["challenge"] = message["nonce"]
                if mode == "wrongBirth": message["birth"] += 1
                if mode == "wrongSequence": message["sequence"] -= 1
                if mode == "wrongOriginal": message["originalNumbers"] = [32,31]
                try: conn.sendall(json.dumps(message).encode() + b"\n")
                except BrokenPipeError: pass
        """#
        for mode in ["valid","wrongPeer","replay","wrongBirth","wrongSequence","wrongOriginal","expired"] {
            let dir = URL(fileURLWithPath:"/private/tmp/npc-" + UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            defer { try? FileManager.default.removeItem(at:dir) }
            let child = Process(), output = Pipe()
            child.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
            child.arguments = ["-c",server,mode,dir.path]
            child.standardOutput = output
            try child.run()
            defer { if child.isRunning { child.terminate() }; child.waitUntilExit() }
            let ready = output.fileHandleForReading.readData(ofLength:6)
            try #require(ready == Data("ready\n".utf8))
            let f = Cohort.Fixture(role:"A",pid:mode == "wrongPeer" ? getpid() : child.processIdentifier,
                birth:2048,executable:"fixture",cdhash:source,directory:dir.path,windows:r.fixtures[0].windows)
            let accepted = try StageR4CohortArrival.confirm(request:r,fixture:f,sequence:42,number:40)
            #expect(accepted == (mode == "valid"), "\(mode)")
        }
    }
}
