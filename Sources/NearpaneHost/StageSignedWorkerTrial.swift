import AppKit
import CNearpaneWindowEngine
import CryptoKit
import Darwin
import NearpaneCore
import NearpaneWindowEngine

@MainActor enum StageSignedWorkerTrial {
    typealias JSON = [String: Any]

    static func admit(_ nonce: UUID, channel: StageScopeReply, pin: StageR4ReleaseAuthority,
                      hostBirth: UInt64, hostCDHash: String) async throws -> StageR4FixtureAdmission {
        struct Registration: Decodable {
            let challenge: UUID, kind, cdhash, bystanderCDHash, r4Profile: String
        }
        let reg = try JSONDecoder().decode(Registration.self, from: channel.registration())
        guard reg.challenge == nonce, reg.kind == "interactiveWindowPair", reg.cdhash == NP_INTERACTIVE_OWNER_CDHASH,
              reg.bystanderCDHash == NP_INTERACTIVE_BYSTANDER_CDHASH, reg.r4Profile.hasPrefix("/") else {
            throw StagePairRefusal("reviewedFixturePinsOrCanonicalProfileRequired")
        }
        let profile = URL(fileURLWithPath: reg.r4Profile, isDirectory: true)
        func expected() throws -> StageR4FixtureAdmission.Request {
            try StageR4FixtureAdmission.challenge(nonce, pin: pin, profile: profile, pid: getpid(), birth: hostBirth,
                        hostHash: hostCDHash, fixture: reg.cdhash, bystander: reg.bystanderCDHash)
        }
        func freshStaging() throws {
            let entries = try FileManager.default.contentsOfDirectory(atPath: profile.path)
            guard Set(entries) == ["Modules", "qualification-stage.json"] else { throw StagePairRefusal("profileAlreadyContainsOtherState") }
        }
        try freshStaging()
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(expected()) + Data([10])
        try channel.publishEnrollmentRequest(bytes)
        try await channel.wait(for: .r4Signature, seconds: 180)
        guard let admission = StageR4FixtureAdmission.verify(bytes, signature: try channel.registration(.r4Signature),
                                       expected: try expected(), authority: pin) else { throw StagePairRefusal("invalidPrivateFixtureApproval") }
        try freshStaging()
        try persist(bytes, profile: profile, name: "r4-first-fixture-session.json")
        return admission
    }

    private static func persist(_ bytes: Data, profile: URL, name: String) throws {
        let fd = open(profile.appendingPathComponent(name).path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw StagePairRefusal("stagedProfileSessionAlreadyConsumed") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: bytes); try file.synchronize(); try file.close()
        try ProfileLease.syncDirectory(profile)
    }

    static func measure(_ admission: StageR4FixtureAdmission, target: StageInteractivePeer,
                        windows: StageInteractiveWindows, bystander: StageInteractivePeer, protected: StageInteractiveWindows,
                        scope: StageGroupScope, home: UInt64, initial: NSDictionary, preflight: JSON,
                        current: () throws -> Void, channel: StageScopeReply) async -> JSON {
        let bound = windows.rows[0], r = admission.request
        var receipts = [JSON](), observations = [JSON](), trial: EnrolledSpacesTrial?, hidden: UInt64?
        var problem: String?, verifiedReturn = false, clean = false
        let hid = StageCanaryOverview.hid()
        let originalFocus = StageCanaryOverview.beginFocusObservation()
        @MainActor func observation(_ phase: String, parked: Bool, id: UInt64) throws {
            let originalWindow = windows.rows[0]
            try target.verify(); try bystander.verify()
            guard let image = target.image, let other = bystander.image, try !channel.exists(.abort),
                  !parked || id != home, StageCanaryOverview.hid() == hid, StageCanaryOverview.inputAvailable(),
                  originalFocus.finish()["sameOriginalAX"] as? Bool == true,
                  let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != image.pid,
                  AXIsProcessTrusted(), CGPreflightListenEventAccess(), CGPreflightPostEventAccess(),
                  CGPreflightScreenCaptureAccess() else { throw StagePairRefusal("fixturePermissionFocusOrInputChanged") }
            let raw = try target.exchange("sample")["windows"]
            guard let raw, let rows = try? JSONDecoder().decode([StageInteractiveWindows.Row].self,
                        from: JSONSerialization.data(withJSONObject: raw)), rows.count == 2,
                  zip(rows, windows.rows).allSatisfy({ row, original in
                      row.role == original.row.role && row.lifetime == original.row.lifetime && row.sameOriginal &&
                      row.window == original.row.window && row.frame == original.row.frame && !row.minimized
                  }), rows[1].onActiveSpace, rows[1].visible, rows[0].onActiveSpace != parked else {
                throw StagePairRefusal("owningWindowOrVisibilityChanged")
            }
            if parked {
                guard StageInteractiveRouting.targetAbsent(originalWindow, pid: image.pid) else {
                    throw StagePairRefusal("owningWindowOrVisibilityChanged")
                }
            }
            guard StageInteractiveWindows.retains(originalWindow, pid: image.pid) else { throw StagePairRefusal("originalAXWindowOrFrameChanged") }
            if !parked { _ = try StageInteractiveWindows(raw: raw, pid: image.pid, previous: windows) }
            _ = try StageInteractiveWindows(raw: bystander.exchange("sample")["windows"], pid: other.pid, previous: protected, bystander: true)
            var connection: Int32 = 0, err: Int32 = 0
            guard let directory = np_host_scope_copy_managed(&connection, &err) as? [NSDictionary], err == 0,
                  let full = try StageCanaryOverview.inventoryIdentity(directory) as? [String: Any],
                  let active = full["current"] as? NSDictionary, active.isEqual(initial["current"]),
                  let display = full["display"] as? String, display == initial["display"] as? String,
                  np_host_scope_direct(connection, display as CFString, &err) == home, err == 0,
                  let inverse = np_host_scope_reverse(connection, originalWindow.row.window, &err) as? [NSNumber], err == 0,
                  inverse.map(\.uint64Value) == [id], np_host_scope_forward_hits(connection, id, originalWindow.row.window, &err) == 1, err == 0,
                  !parked || (np_host_scope_forward_hits(connection, home, originalWindow.row.window, &err) == 0 && err == 0)
            else { throw StagePairRefusal("originalHomeOrExclusiveMembershipChanged") }
            try target.verify(); try bystander.verify()
            observations.append(["phase": phase, "window": originalWindow.row.window, "pid": image.pid, "birth": image.launch,
                "nativeID": id, "reverse": inverse, "forwardHits": 1, "onActiveSpace": rows[0].onActiveSpace])
        }
        @MainActor func receipt(_ name: String, _ row: NativeStageEngineReceipt, _ flags: UInt32, id: UInt64?) throws {
            receipts.append(["operation": name, "status": row.status, "detail": row.detail, "owned": row.owned,
                "flags": row.flags, "nativeID": row.nativeID, "epoch": row.epoch, "intent": row.intent.uuidString,
                "frame": [row.frame.x, row.frame.y, row.frame.width, row.frame.height]])
            if name == "parkedRead" || name == "returnedRead" {
                let actual = CGRect(x: row.frame.x, y: row.frame.y, width: row.frame.width, height: row.frame.height)
                guard StageInteractiveWindows.equalFrame(actual, bound.cg) else { throw StagePairRefusal("workerFrameChanged-" + name) }
            }
            guard row.status == NP_PASS, row.flags & flags == flags, row.epoch == 1,
                  row.nativeID > 0, id == nil || row.nativeID == id else { throw StagePairRefusal("workerReceiptRejected-" + name) }
        }
        do {
            try current()
            guard bound.row.role == "target", let image = target.image,
                  let sys = preflight["system"] as? JSON, let os = sys["build"] as? String,
                  let sip = sys["sip"] as? JSON, sip["enabled"] as? Bool == true,
                  let sample = (preflight["spaceScope"] as? JSON)?["samples"] as? [JSON],
                  let topology = sample.first?["display"] as? JSON else { throw StagePairRefusal("missingPhysicalHostScope") }
            var machine = [CChar](repeating: 0, count: 256), length = machine.count
            guard sysctlbyname("hw.model", &machine, &length, nil, 0) == 0, (2...256).contains(length) else {
                throw StagePairRefusal("physicalHardwareUnavailable")
            }
            let topologyBytes = try JSONSerialization.data(withJSONObject: topology, options: .sortedKeys)
            let environment = StageEngineEnvironment(osBuild: os, engineRevision: r.sourceRevision, hostCDHash: r.hostCDHash,
                hardware: String(decoding: machine.prefix(length - 1).map(UInt8.init(bitPattern:)), as: UTF8.self),
                topology: SHA256.hash(data: topologyBytes).map { String(format: "%02x", $0) }.joined(),
                windowClass: "enrolled-fixture-only", sipEnabled: true)
            let profile = URL(fileURLWithPath: r.profile, isDirectory: true)
            let store = OfficialModuleStore(root: profile.appendingPathComponent("Modules"), bundle: .main)
            let executable = try store.enrolledFixtureWorker(admission)
            try current()
            try observation("before", parked: false, id: home)
            let original = try EnrolledSpacesTrial(admission: admission, environment: environment, executable: executable,
                window: .init(pid: image.pid, birth: image.launch, number: bound.row.window), lifetime: bound.row.lifetime,
                scope: scope, home: home, frame: .init(x: bound.cg.minX, y: bound.cg.minY, width: bound.cg.width, height: bound.cg.height))
            trial = original
            try receipt("launch", await original.launch(), UInt32(NP_HEALTHY), id: home)
            try current()
            try observation("beforeHide", parked: false, id: home)
            let targetRecord: JSON = ["challenge": r.challenge.uuidString, "hostPID": r.hostPID, "hostBirth": r.hostBirth,
                "fixturePID": image.pid, "fixtureBirth": image.launch, "fixtureCDHash": target.digest,
                "targetWindow": bound.row.window, "lifetime": bound.row.lifetime.uuidString, "frame": bound.row.frame,
                "home": home, "scopeDisplay": scope.display.uuidString, "scopeSpace": scope.nativeSpace.uuidString]
            try persist(JSONSerialization.data(withJSONObject: targetRecord, options: .sortedKeys), profile: profile, name: "r4-first-fixture-target.json")
            try current()
            try target.verify()
            let parked = try await original.hide()
            try receipt("hide", parked, UInt32(NP_HIDDEN | NP_OWNED | NP_MEMBERSHIP_VALID), id: nil)
            guard parked.nativeID != home else { throw StagePairRefusal("hiddenEqualsHome") }
            hidden = parked.nativeID
            for _ in 0..<2 {
                try receipt("parkedRead", await original.read(), UInt32(NP_HIDDEN | NP_AX_VALID | NP_CG_VALID | NP_MEMBERSHIP_VALID), id: parked.nativeID)
                try observation("parked", parked: true, id: parked.nativeID)
            }
            try receipt("show", await original.show(), UInt32(NP_VISIBLE | NP_MEMBERSHIP_VALID), id: home)
            for _ in 0..<2 {
                try receipt("returnedRead", await original.read(), UInt32(NP_VISIBLE | NP_AX_VALID | NP_CG_VALID | NP_MEMBERSHIP_VALID), id: home)
                try observation("returned", parked: false, id: home)
            }
            verifiedReturn = true
        } catch { problem = (error as? StagePairRefusal)?.reason ?? String(describing: error) }
        if let trial { clean = await trial.release() }
        do {
            for _ in 0..<2 {
                try current()
                try observation("afterRelease", parked: false, id: home)
                guard try StageCanaryOverview.inventoryIdentity(StageCanaryOverview.inventory()).isEqual(initial) else {
                    throw StagePairRefusal("postReleaseDesktopInventoryMismatch")
                }
            }
        } catch {
            clean = false
            if problem == nil { problem = (error as? StagePairRefusal)?.reason ?? "postReleaseUnconfirmed" }
        }
        let safe = trial == nil || clean
        return ["status": problem == nil && verifiedReturn && clean ? "PASS" : "UNKNOWN",
                "safeToRollback": safe, "reason": problem ?? (clean ? "originalWorkerExitedAndWindowReturned" : "originalWorkerTerminalUnconfirmed"),
                "workerTerminalObserved": clean, "qualificationGranted": false, "scope": "oneEnrolledOrdinaryWindow",
                "generation": r.challenge.uuidString, "receipts": receipts, "observations": observations,
                "hiddenSpace": hidden as Any? ?? NSNull()]
    }
}
