import CryptoKit
import Darwin
import Foundation

/// Per-process measurement authority. This type cannot be decoded as a production qualification.
@MainActor package final class StageR4CohortAdmission {
    package enum Phase: String, Codable, Sendable { case product, hostCrash, restartLifecycle }

    package struct Member: Codable, Equatable, Sendable {
        package let index: Int, number: UInt32, frame: SurfaceRect
        package init(index: Int, number: UInt32, frame: SurfaceRect) {
            self.index = index; self.number = number; self.frame = frame
        }
    }

    package struct Fixture: Codable, Equatable, Sendable {
        package let role: String, pid: Int32, birth: UInt64, executable: String, cdhash: String, directory: String
        package let windows: [Member]
        package init(role: String, pid: Int32, birth: UInt64, executable: String, cdhash: String, directory: String, windows: [Member]) {
            self.role = role; self.pid = pid; self.birth = birth; self.executable = executable
            self.cdhash = cdhash; self.directory = directory; self.windows = windows
        }
    }

    package struct Request: Codable, Equatable, Sendable {
        package let schema: Int, purpose: String, evidenceID: UUID, nonce: UUID, challenge: UUID, phase: Phase, bootID: UUID
        package let hostPID: Int32, hostBirth: UInt64, hostCDHash: String, workerSHA256: String, sourceRevision: String
        package let profile: String, profileDevice: Int32, profileInode: UInt64
        package let configurationSHA256: String, controllerSHA256: String, systemHelperSHA256: String?
        package let scope: StageGroupScope, home: UInt64, fixtures: [Fixture]

        package init(evidenceID: UUID, nonce: UUID, challenge: UUID, phase: Phase, bootID: UUID,
                     hostPID: Int32, hostBirth: UInt64, hostCDHash: String, workerSHA256: String, sourceRevision: String,
                     profile: String, profileDevice: Int32, profileInode: UInt64, configurationSHA256: String,
                     controllerSHA256: String, systemHelperSHA256: String?, scope: StageGroupScope, home: UInt64, fixtures: [Fixture]) {
            self.schema = 1; self.purpose = "nearpane.r4.signed-product-cohort.v1"; self.evidenceID = evidenceID
            self.nonce = nonce; self.challenge = challenge; self.phase = phase; self.bootID = bootID
            self.hostPID = hostPID; self.hostBirth = hostBirth; self.hostCDHash = hostCDHash; self.workerSHA256 = workerSHA256
            self.sourceRevision = sourceRevision; self.profile = profile; self.profileDevice = profileDevice
            self.profileInode = profileInode; self.configurationSHA256 = configurationSHA256
            self.controllerSHA256 = controllerSHA256; self.systemHelperSHA256 = systemHelperSHA256
            self.scope = scope; self.home = home; self.fixtures = fixtures
        }

        package var root: URL { URL(fileURLWithPath: "/private/tmp/nearpane-r4-product." + nonce.uuidString.lowercased(), isDirectory: true) }
        package var phaseDirectory: URL { root.appendingPathComponent("host." + challenge.uuidString.lowercased(), isDirectory: true) }
    }

    package let request: Request
    package let issuerKeyDER: Data
    private let host: OrdinaryProcessImage
    private let processes: [Int32: OrdinaryProcessImage]
    private var originals: Set<NativeSpaceWindow>
    private var arrivalSequence: Int?
    private var arrivalAttempted = false
    private var revoked = false

    private init(_ r: Request, key: Data, host: OrdinaryProcessImage, processes: [Int32: OrdinaryProcessImage]) {
        request = r; issuerKeyDER = key; self.host = host; self.processes = processes
        originals = Set(r.fixtures.flatMap { f in f.windows.map { NativeSpaceWindow(pid: f.pid, birth: f.birth, number: $0.number) } })
    }

    private static var consumedChallenges = Set<UUID>()

    package static let purpose = "nearpane.r4.signed-product-cohort.v1"

    private static func hex(_ s: String, count: Int) -> Bool {
        s.utf8.count == count && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    private static let zero = UUID(uuid: (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0))
    private static func usable(_ frame: SurfaceRect) -> Bool {
        [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite) && frame.width > 0 && frame.height > 0
    }
    package static func privateDirectory(_ path: URL) -> stat? {
        var s = stat()
        guard lstat(path.path, &s) == 0, s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFDIR,
              s.st_mode & 0o777 == 0o700, OrdinaryProcessImage.canonicalPath(path) == path.path else { return nil }
        return s
    }

    package static func signedRequest(_ bytes: Data, signature: Data, expected: Request, authority: StageR4ReleaseAuthority) -> Bool {
        let r = expected
        guard !bytes.isEmpty, bytes.count <= 16_384, !signature.isEmpty, signature.count <= 128,
              let key = try? P256.Signing.PublicKey(derRepresentation: authority.publicKeyDER),
              let proof = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              key.isValidSignature(proof, for: bytes), (try? JSONDecoder().decode(Request.self, from: bytes)) == r,
              let json = try? JSONSerialization.jsonObject(with: bytes) as? NSDictionary,
              let knownBytes = try? JSONEncoder().encode(r),
              let known = try? JSONSerialization.jsonObject(with: knownBytes) as? NSDictionary, json == known,
              r.schema == 1, r.purpose == purpose, r.evidenceID == authority.evidence, r.workerSHA256 == authority.workerSHA256,
              r.sourceRevision == authority.revision, r.nonce != zero, r.challenge != zero, r.challenge != r.nonce,
              r.bootID != zero, r.scope.display != zero, r.scope.nativeSpace != zero, r.home > 0,
              r.hostPID > 1, r.hostBirth > 0, r.profileInode > 0, hex(r.hostCDHash, count: 40),
              hex(r.configurationSHA256,count:64), hex(r.controllerSHA256,count:64),
              r.systemHelperSHA256.map({ hex($0,count:64) }) ?? true,
              r.profile == r.root.appendingPathComponent("profile/Nearpane").path, r.fixtures.count == 2,
              Set(r.fixtures.map(\.role)) == ["A","B"], Set(r.fixtures.map(\.pid)).count == 2 else { return false }
        var numbers = Set<UInt32>()
        for f in r.fixtures {
            let dir = r.root.appendingPathComponent(f.role).path
            guard f.pid > 1, f.pid != r.hostPID, f.birth > 0, hex(f.cdhash,count:40), f.directory == dir,
                  f.executable.hasPrefix(dir + "/"), !f.executable.split(separator: "/").contains(".."),
                  f.windows.map(\.index).sorted() == (f.role == "A" ? [0,1] : [0]) else { return false }
            for w in f.windows {
                guard w.number > 0, numbers.insert(w.number).inserted, usable(w.frame) else { return false }
            }
        }
        return true
    }

    package static func currentBootID() -> UUID? {
        var value = [CChar](repeating: 0, count: 128), size = 128
        guard sysctlbyname("kern.bootsessionuuid", &value, &size, nil, 0) == 0, (2...128).contains(size) else { return nil }
        return UUID(uuidString: String(decoding:value.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as:UTF8.self))
    }

    private static func image(pid: Int32, birth: UInt64, path: String, cdhash: String) -> OrdinaryProcessImage? {
        guard let image = try? OrdinaryProcessImage.read(pid), image.launch == birth,
              OrdinaryProcessImage.canonicalPath(image.executable) == path,
              let hash = try? OrdinaryProcessImage.signingDigest(pid), hash.map({ String(format:"%02x",$0) }).joined() == cdhash,
              (try? OrdinaryProcessImage.read(pid)) == image else { return nil }
        return image
    }

    package static func privateBytes(_ url: URL) -> Data? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close() }
        var s = stat()
        guard fstat(fd,&s) == 0, s.st_uid == getuid(), s.st_nlink == 1, s.st_mode & S_IFMT == S_IFREG,
              s.st_mode & 0o777 == 0o600, (1...262_144).contains(s.st_size),
              let bytes = try? file.read(upToCount:Int(s.st_size)+1), bytes.count == s.st_size else { return nil }
        return bytes
    }

    /// Across Host launches the signed cohort retains the original enrollment, even if a PID or profile path is reused.
    static func continuesEnrollment(_ current: Request, from original: Request) -> Bool {
        func ordered(_ request: Request) -> [Fixture] { request.fixtures.sorted { $0.role < $1.role } }
        func sameOriginal(_ left: Fixture, _ right: Fixture) -> Bool {
            guard left.role == right.role, left.pid == right.pid, left.birth == right.birth,
                  left.executable == right.executable, left.cdhash == right.cdhash, left.directory == right.directory,
                  left.windows.count == right.windows.count else { return false }
            // A completed phase may have laid out the same original window.
            // Each new signed request still proves its own current frame below.
            return zip(left.windows, right.windows).allSatisfy { pair in
                pair.0.index == pair.1.index && pair.0.number == pair.1.number
            }
        }
        let sameFixtures = current.fixtures.count == original.fixtures.count &&
            zip(ordered(current), ordered(original)).allSatisfy { sameOriginal($0.0, $0.1) }
        return current.phase != original.phase && current.nonce == original.nonce && current.challenge != original.challenge
            && (current.hostPID != original.hostPID || current.hostBirth != original.hostBirth)
            && current.evidenceID == original.evidenceID && current.bootID == original.bootID
            && current.hostCDHash == original.hostCDHash && current.workerSHA256 == original.workerSHA256
            && current.sourceRevision == original.sourceRevision && current.controllerSHA256 == original.controllerSHA256
            && current.profile == original.profile && current.profileDevice == original.profileDevice
            && current.profileInode == original.profileInode && current.scope == original.scope && current.home == original.home
            && sameFixtures
    }

    private static func transcript(_ phase: Phase, for request: Request) -> URL {
        request.root.appendingPathComponent("r4-cohort-" + phase.rawValue + ".json")
    }

    private static func priorEnrollment(_ phase: Phase, current: Request, authority: StageR4ReleaseAuthority) -> Bool {
        guard let file = privateBytes(transcript(phase,for:current)), file.count <= 32_768,
              let envelope = try? JSONDecoder().decode(StageR4ReleaseAuthority.Envelope.self, from:file), envelope.version == 2,
              let original = try? JSONDecoder().decode(Request.self,from:envelope.payload), original.phase == phase,
              signedRequest(envelope.payload,signature:envelope.signature,expected:original,authority:authority)
        else { return false }
        return continuesEnrollment(current,from:original)
    }

    private static func writeOnce(_ bytes: Data, to fileURL: URL) throws {
        let fd = open(fileURL.path, O_CREAT | O_WRONLY | O_NOFOLLOW | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw StageSwitchError.ownership }
        let file = FileHandle(fileDescriptor:fd, closeOnDealloc:true)
        try file.write(contentsOf:bytes)
        try file.synchronize()
        try file.close()
        try ProfileLease.syncDirectory(fileURL.deletingLastPathComponent())
    }

    /// The caller constructs the expected enrollment from the original receiver and independent physical reads.
    package static func verify(bytes: Data, signature: Data, expected r: Request, authority: StageR4ReleaseAuthority) -> StageR4CohortAdmission? {
        guard signedRequest(bytes, signature: signature, expected: r, authority: authority), PublicReleasePreset.isR4,
              let app = OrdinaryProcessImage.canonicalPath(Bundle.main.bundleURL),
              URL(fileURLWithPath:app).pathExtension.lowercased() == "app", let declared = Bundle.main.executableURL,
              OrdinaryProcessImage.canonicalPath(declared) == app + "/Contents/MacOS/NearpaneHost",
              Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.alpha", let metadata = Bundle.main.infoDictionary,
              let own = StageR4ReleaseAuthority(metadata: metadata), own.publicKeyDER == authority.publicKeyDER,
              own.evidence == r.evidenceID, own.revision == r.sourceRevision, own.workerSHA256 == r.workerSHA256,
              getuid() != 0, geteuid() == getuid(), r.hostPID == getpid(), currentBootID() == r.bootID,
              let host = image(pid:r.hostPID,birth:r.hostBirth,path:app + "/Contents/MacOS/NearpaneHost",cdhash:r.hostCDHash),
              !consumedChallenges.contains(r.challenge), privateDirectory(r.root) != nil, privateDirectory(r.phaseDirectory) != nil,
              privateDirectory(r.root.appendingPathComponent("profile")) != nil,
              let profile = privateDirectory(URL(fileURLWithPath:r.profile)),
              profile.st_dev == r.profileDevice, profile.st_ino == r.profileInode else { return nil }
        var peers = [Int32:OrdinaryProcessImage]()
        for f in r.fixtures {
            guard privateDirectory(URL(fileURLWithPath:f.directory)) != nil,
                  let bound = image(pid:f.pid,birth:f.birth,path:f.executable,cdhash:f.cdhash) else { return nil }
            peers[f.pid] = bound
        }
        guard let config = privateBytes(r.phaseDirectory.appendingPathComponent("config.json")),
              SHA256.hash(data: config).map({ String(format: "%02x", $0) }).joined() == r.configurationSHA256 else { return nil }
        // Consume this exact approval once, even if setup later fails. A restart needs a new live signature.
        let consumed = r.phaseDirectory.appendingPathComponent("r4-cohort-consumed.json")
        do {
            if r.phase != .product {
                guard priorEnrollment(.product,current:r,authority:authority) else { return nil }
            }
            if r.phase == .restartLifecycle {
                guard priorEnrollment(.hostCrash,current:r,authority:authority) else { return nil }
            }
            try writeOnce(bytes,to:consumed)
            let frozen = StageR4ReleaseAuthority.Envelope(payload:bytes,signature:signature)
            try writeOnce(JSONEncoder().encode(frozen),to:transcript(r.phase,for:r))
        } catch { return nil }
        consumedChallenges.insert(r.challenge)
        return .init(r, key: authority.publicKeyDER, host: host, processes: peers)
    }

    package func matchesLiveProfile(_ profile: URL) -> Bool {
        guard !revoked, profile.path == request.profile, let directory = Self.privateDirectory(profile),
              directory.st_dev == request.profileDevice, directory.st_ino == request.profileInode,
              (try? OrdinaryProcessImage.read(getpid())) == host else { return false }
        return true
    }

    package func permits(window: NativeSpaceWindow, in scope: StageGroupScope) -> Bool {
        guard scope == request.scope, originals.contains(window), matchesLiveProfile(URL(fileURLWithPath:request.profile)),
              let original = processes[window.pid], original.launch == window.birth,
              (try? OrdinaryProcessImage.read(window.pid)) == original else { return false }
        return true
    }

    package func retire(_ window: NativeSpaceWindow) { originals.remove(window) }
    package func invalidate() { revoked = true }

    package func armArrival(after sequence: Int) throws {
        guard !revoked, !arrivalAttempted, arrivalSequence == nil, sequence >= 0, sequence < Int.max,
              request.phase == .restartLifecycle, originals.count == 3 else { throw StageSwitchError.ownership }
        arrivalSequence = sequence + 1
    }

    package func enrollArrival(number: UInt32, frame: SurfaceRect, sequence: Int,
                               receiver: @MainActor (NativeSpaceWindow) -> Bool) async throws {
        guard !revoked, !arrivalAttempted, arrivalSequence == sequence, number > 0, Self.usable(frame),
              matchesLiveProfile(URL(fileURLWithPath:request.profile)), let a = request.fixtures.first(where: { $0.role == "A" }),
              let original = processes[a.pid], (try? OrdinaryProcessImage.read(a.pid)) == original,
              !request.fixtures.flatMap(\.windows).contains(where: { $0.number == number }) else { throw StageSwitchError.ownership }
        arrivalAttempted = true
        let w = NativeSpaceWindow(pid: a.pid, birth: a.birth, number: number)
        guard receiver(w) else { throw StageSwitchError.ownership }
        let r = request
        let confirmed = try await Task.detached(priority:.userInitiated) {
            try StageR4CohortArrival.confirm(request:r,fixture:a,sequence:sequence,number:number)
        }.value
        guard confirmed, originals.count == 3, !Task.isCancelled, Self.image(pid:a.pid,birth:a.birth,path:a.executable,cdhash:a.cdhash) == original,
              receiver(w), matchesLiveProfile(URL(fileURLWithPath:request.profile)) else { throw StageSwitchError.ownership }
        originals.insert(w)
    }
}
