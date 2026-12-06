import AppKit
import CryptoKit
import Darwin
import Foundation
import NearpaneCore
import NearpaneWindowEngine

/// The shipped code can pin a physical receipt ID and independent signing key before the final Host is
/// signed. The detached physical result can then refer to its actual runtime cdhash without self-reference.
package enum StageWindowEngineAttestation {
    struct Pin {
        let evidence: UUID, publicKeyDER: Data
        var release: StageR4ReleaseAuthority?
    }
    static var releasePins: [Pin] {
        guard let info = Bundle.main.infoDictionary, let authority = StageR4ReleaseAuthority(metadata: info) else { return [] }
        return [Pin(evidence: authority.evidence, publicKeyDER: authority.publicKeyDER, release: authority)]
    }
    struct Envelope: Codable { let version: Int, payload, signature: Data }
    static func verify(_ data: Data, pin: Pin) -> StageEngineQualification? {
        if let authority = pin.release { return authority.verify(data) }
        guard data.count <= 98_304, let envelope = try? JSONDecoder().decode(Envelope.self,from:data),
              envelope.version == 1, envelope.payload.count <= 65_536,
              let key = try? P256.Signing.PublicKey(derRepresentation:pin.publicKeyDER),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation:envelope.signature),
              key.isValidSignature(signature,for:envelope.payload),
              let receipt = try? JSONDecoder().decode(StageEngineQualification.self,from:envelope.payload),
              receipt.evidence == pin.evidence else { return nil }
        return receipt
    }
    static func read(_ pin: Pin, profile: URL) -> StageEngineQualification? {
        let url = profile.appendingPathComponent("StageEngineEvidence").appendingPathComponent(pin.evidence.uuidString + ".json")
        guard (try? ProfileLease.checkPath(url)) != nil else { return nil }
        let fd = open(url.path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var info = stat()
        guard fstat(fd,&info) == 0, (info.st_mode & S_IFMT) == S_IFREG, (1...98_304).contains(info.st_size),
              let data = try? file.read(upToCount:Int(info.st_size)+1), data.count == info.st_size else { return nil }
        return verify(data,pin:pin)
    }

    private static func systemString(_ key: String) -> String? {
        var count = 0
        guard sysctlbyname(key,nil,&count,nil,0) == 0, (2...512).contains(count) else { return nil }
        var storage = [CChar](repeating:0,count:count)
        guard sysctlbyname(key,&storage,&count,nil,0) == 0 else { return nil }
        return String(decoding:storage.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)),as:UTF8.self)
    }

    private static let timingEnabled = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] == "1"

    /// Timings only: do not retain an observed permission or change the sampling
    /// thread. An entry also identifies a blocked read if the Host cannot return.
    private static func measured<Value>(_ phase: String, _ read: () throws -> Value) rethrows -> Value {
        guard timingEnabled else { return try read() }
        let start = ProcessInfo.processInfo.systemUptime
        SpacesWorkerLifecycle.trace("attestation-read-enter", ["read": phase, "readStart": start])
        defer {
            SpacesWorkerLifecycle.trace("attestation-read-exit", ["read": phase,
                "readStart": start, "milliseconds": (ProcessInfo.processInfo.systemUptime - start) * 1000])
        }
        return try read()
    }

    static func currentPermissions(includeEventAccess: Bool = true) -> Set<StageVisibilityPermission> {
        var permissions = Set<StageVisibilityPermission>()
        if measured("permission-accessibility", { AXIsProcessTrusted() }) { permissions.insert(.accessibility) }
        if includeEventAccess {
            if measured("permission-listen-event", { CGPreflightListenEventAccess() }) { permissions.insert(.listenEvent) }
            if measured("permission-post-event", { CGPreflightPostEventAccess() }) { permissions.insert(.postEvent) }
        }
        if measured("permission-screen-capture", { CGPreflightScreenCaptureAccess() }) { permissions.insert(.screenCapture) }
        return permissions
    }

    private struct ProcessIdentity {
        let build, revision, hardware, hostCDHash: String
        let sipEnabled: Bool
    }
    @MainActor private static var processIdentity: ProcessIdentity?

    @MainActor private static func installedProcessIdentity() -> ProcessIdentity? {
        // These facts cannot change in this running image. An exec/relaunch gets
        // a new cache, and each worker still validates its actual signed parent.
        // Failed reads are retried; live permissions and displays stay uncached.
        if let processIdentity { return processIdentity }
        let bundle = Bundle.main, root = bundle.bundleURL.resolvingSymlinksInPath()
        let executable = root.appendingPathComponent("Contents/MacOS/NearpaneHost")
        guard measured("bundle-path", {
            root.pathExtension.lowercased() == "app" &&
                (bundle.bundleIdentifier == "com.holdsnow.nearpane.alpha" || IndependentStagePolicy.candidateRequested) &&
                bundle.executableURL?.resolvingSymlinksInPath() == executable &&
                (try? OrdinaryProcessImage.read(getpid()))?.executable == executable
        }),
              let revision = measured("source-revision", { Bundle.main.object(forInfoDictionaryKey:"NearpaneSourceRevision") as? String }),
              let build = measured("os-build", { systemString("kern.osversion") }),
              let hardware = measured("hardware", { systemString("hw.model") }),
              let image = try? measured("self-signing", { try OrdinaryProcessImage.signingDigest(getpid()) }),
              let process = measured("process-symbols", { dlopen(nil,RTLD_LAZY) }) else { return nil }
        defer { dlclose(process) }
        guard let fn = measured("sip-symbol", { dlsym(process,"csr_get_active_config") }) else { return nil }
        let sip = unsafeBitCast(fn,to:(@convention(c)(UnsafeMutablePointer<UInt32>)->Int32).self)
        var posture: UInt32 = .max
        guard measured("sip-posture", { sip(&posture) }) == 0, posture == 0 || IndependentStagePolicy.candidateRequested else { return nil }
        let identity = ProcessIdentity(build: build, revision: revision, hardware: hardware,
            hostCDHash: image.map { String(format:"%02x",$0) }.joined(), sipEnabled: posture == 0)
        processIdentity = identity
        return identity
    }

    /// Sample the same environment used for normal admission, without opening a profile or a worker.
    @MainActor package static func measuredReleaseEnvironment() async throws -> StageEngineEnvironment {
        guard PublicReleasePreset.isR4, !IndependentStagePolicy.candidateRequested, releasePins.count == 1,
              Bundle.main.bundleURL.resolvingSymlinksInPath().path == "/Applications/Nearpane.app" else {
            throw StageSwitchError.unavailable
        }
        let snapshot = try await NativeDesktopProvider.packaged(fixtureWindows: { [] }).snapshot()
        guard let environment = installedEnvironment(snapshot) else { throw StageSwitchError.incomplete }
        return environment
    }

    @MainActor static func installedEnvironment(_ snapshot: DesktopSnapshot) -> StageEngineEnvironment? {
        measured("installed-environment") {
            guard let identity = installedProcessIdentity() else { return nil }
            let topology: String? = measured("display-topology") {
                var parts = [String]()
                for screen in NSScreen.screens {
                    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                          let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                          let mode = CGDisplayCopyDisplayMode(number.uint32Value), CGDisplayIsInMirrorSet(number.uint32Value) == 0,
                          screen.maximumFramesPerSecond > 0 else { return nil }
                    let name = CFUUIDCreateString(nil,uuid) as String
                    guard let d = snapshot.displays.first(where:{ $0.id.caseInsensitiveCompare(name) == .orderedSame }),
                          d.backingScale == screen.backingScaleFactor,
                          CGRect(x:d.frame.x,y:d.frame.y,width:d.frame.width,height:d.frame.height) == CGDisplayBounds(number.uint32Value)
                    else { return nil }
                    parts.append([d.id.lowercased(),String(mode.pixelWidth),String(mode.pixelHeight),String(mode.refreshRate),
                                  String(screen.maximumFramesPerSecond),String(d.backingScale),String(d.rotationDegrees),
                                  String(d.frame.x),String(d.frame.y)].joined(separator:"/"))
                }
                guard parts.count == snapshot.displays.count, Set(parts).count == parts.count, !parts.isEmpty else { return nil }
                return SHA256.hash(data:Data(parts.sorted().joined(separator:"|").utf8)).map { String(format:"%02x",$0) }.joined()
            }
            guard let topology else { return nil }
            // Spaces never intercepts or posts the user's events. Only the
            // archived Corner path needs the additional event-access probes.
            let permissions = currentPermissions(includeEventAccess: !PublicReleasePreset.isR4 && !IndependentStagePolicy.candidateRequested)
            return .init(osBuild:identity.build,engineRevision:identity.revision,hostCDHash:identity.hostCDHash,
                         hardware:identity.hardware,topology:topology,windowClass:"ordinary-standard",sipEnabled:identity.sipEnabled,permissions:permissions)
        }
    }
}
