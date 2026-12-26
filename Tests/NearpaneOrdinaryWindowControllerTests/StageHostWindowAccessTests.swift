import AppKit
import ApplicationServices
import Foundation
import CoreGraphics
import Testing
@testable import NearpaneCore
@testable import NearpaneOrdinaryWindowController
@testable import NearpaneOrdinaryWindowRuntime

private final class OriginalApplicationLookup: OrdinaryApplicationReference {
    let processIdentifier: pid_t
    let executableURL: URL? = URL(fileURLWithPath: "/ordinary.app/Contents/MacOS/ordinary")
    let bundleIdentifier: String? = "net.example.ordinary"
    let activationPolicy: NSApplication.ActivationPolicy = .regular
    let isTerminated: Bool
    init(pid: pid_t, terminated: Bool = false) { processIdentifier = pid; isTerminated = terminated }
}

@MainActor struct StageHostWindowAccessTests {
    @Test func oneCensusPerProcessBindsSiblingsByNumberAndNeverRetainsAFormerList() throws {
        let keys = (1...8).map { NativeSpaceWindow(pid: 114, birth: 19, number: UInt32($0)) }
        var reads = 0, lookups = 0
        func resolve(_ rows: [Int]) throws -> [NativeSpaceWindow: Int] {
            try StageHostAccess.resolveOriginals(keys, list: { pid in
                #expect(pid == 114)
                reads += 1
                return rows
            }, identify: { row in
                lookups += 1
                return UInt32(exactly: row)
            })
        }
        let found = try resolve([99, -1] + Array((1...8).reversed()))
        #expect(reads == 1 && lookups == 10)
        #expect(keys.allSatisfy { found[$0] == Int($0.number) })
        #expect(throws: StageSwitchError.incomplete) { try resolve(Array(1...7)) }
        #expect(throws: StageSwitchError.incomplete) { try resolve(Array(1...8) + [5]) }
        #expect(reads == 3)
    }

    @Test func censusRejectsMixedGenerationsProcessesAndRepeatedTargetsBeforeListing() {
        let first = NativeSpaceWindow(pid: 75, birth: 19, number: 11)
        for second in [first, .init(pid: 75, birth: 20, number: 12), .init(pid: 76, birth: 19, number: 12)] {
            #expect(throws: StageSwitchError.ownership) {
                try StageHostAccess.resolveOriginals([first, second], list: { _ -> [UInt32] in
                    Issue.record("invalid cohort reached native enumeration")
                    return []
                }, identify: { $0 })
            }
        }
    }

    @Test func ordinaryRoleUsesOneBatchAndRetriesOnlyUnavailableAttributes() throws {
        let expected = [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, "AXFullScreen"]
        let ordinary: [AnyObject] = [kAXWindowRole as NSString, kAXStandardWindowSubrole as NSString,
                                     NSNumber(value: false), NSNumber(value: false)]
        var batches = 0, singles = [String]()
        func classify(_ values: [AnyObject]?) throws -> Bool {
            try StageHostAccess.role(batch: { keys in
                #expect(keys == expected)
                batches += 1
                return values
            }, individual: { key in
                singles.append(key)
                return expected.firstIndex(of: key).map { ordinary[$0] }
            })
        }
        let complete = try classify(ordinary)
        #expect(complete && batches == 1 && singles.isEmpty)
        var partial = ordinary, error = AXError.attributeUnsupported
        partial[1] = AXValueCreate(.axError, &error)!
        partial[3] = NSNull()
        let recovered = try classify(partial)
        #expect(recovered && batches == 2 && singles == [kAXSubroleAttribute, "AXFullScreen"])
        for unsupported in [nil, Array(ordinary.dropFirst())] as [[AnyObject]?] {
            singles.removeAll()
            let fallback = try classify(unsupported)
            #expect(fallback && singles == expected)
        }
    }

    @Test func nonordinaryAndUnreadableRolesStayDistinct() throws {
        let ordinary: [AnyObject] = [kAXWindowRole as NSString, kAXStandardWindowSubrole as NSString,
                                     NSNumber(value: false), NSNumber(value: false)]
        let excluded: [AnyObject] = [kAXGroupRole as NSString, kAXDialogSubrole as NSString,
                                     NSNumber(value: true), NSNumber(value: true)]
        for index in ordinary.indices {
            var values = ordinary
            values[index] = excluded[index]
            if index < 2 { values[2] = NSNull() }
            let accepted = try StageHostAccess.role(batch: { _ in values }, individual: { _ in
                Issue.record("A definitive non-window or nonstandard role must short-circuit")
                return nil
            })
            #expect(!accepted)
            values = ordinary
            values[index] = NSNull()
            #expect(throws: StageSwitchError.incomplete) {
                try StageHostAccess.role(batch: { _ in values }, individual: { _ in nil })
            }
        }
    }

    @Test func anUnavailableFrontAppOnlyBlocksTheManagementObservation() throws {
        var attempts = 0
        func unavailable() throws -> FrontFocus {
            attempts += 1
            throw StageSwitchError.incomplete
        }
        let display = try StageWindowPhysicalReader.Purpose.groupProjection.openingFocus(unavailable)
        #expect(display == nil && attempts == 0)
        #expect(throws: StageSwitchError.incomplete) {
            try StageWindowPhysicalReader.Purpose.management.openingFocus(unavailable)
        }
        #expect(attempts == 1)
    }

    @Test func aPresentOriginalApplicationDoesNotAddKernelProbesOrRepeatTheLookup() throws {
        let key = NativeSpaceWindow(pid: 101, birth: 200, number: 75), app = OriginalApplicationLookup(pid: 101)
        var lookups = 0, probes = 0, retries = 0, censuses = 0
        let observed = try StageHostAccess.originalApplication(key, find: { pid in
            #expect(pid == key.pid); lookups += 1; return app
        }, applications: {
            censuses += 1; return []
        }, kernel: { _ in
            probes += 1
            throw StageSwitchError.unavailable
        }, retrying: { retries += 1 })
        #expect(observed === app && lookups == 1 && probes == 0 && retries == 0 && censuses == 0)
    }

    @Test func oneMissingApplicationLookupCanRecoverOnlyAcrossTheSameKernelImage() throws {
        let key = NativeSpaceWindow(pid: 101, birth: 200, number: 75), app = OriginalApplicationLookup(pid: 101)
        let image = OrdinaryProcessImage(pid: key.pid, launch: key.birth, executable: app.executableURL!, device: 1, inode: 2)
        var events = [String]()
        let observed = try StageHostAccess.originalApplication(key, find: { pid in
            #expect(pid == key.pid)
            let first = events.isEmpty; events.append("lookup")
            return first ? nil : app
        }, applications: {
            events.append("census"); return []
        }, kernel: { pid in
            #expect(pid == key.pid); events.append("kernel"); return image
        }, retrying: { events.append("retry") })
        #expect(observed === app && events == ["lookup", "kernel", "retry", "lookup", "kernel"])
    }

    @Test(arguments: ["missing", "wrongPID", "oldBirth", "changedPID", "changedBirth", "changedPath", "changedDevice", "changedInode"])
    func missingApplicationRetryNeverAcceptsAbsentOrChangedOriginals(_ change: String) {
        let key = NativeSpaceWindow(pid: 101, birth: 200, number: 75)
        let app = OriginalApplicationLookup(pid: change == "wrongPID" ? 102 : 101)
        var lookups = 0, probes = 0, censuses = 0
        var diagnostics = [String]()
        do {
            _ = try StageHostAccess.originalApplication(key, find: { _ in
                lookups += 1
                return lookups == 1 || change == "missing" ? nil : app
            }, applications: {
                censuses += 1; return []
            }, kernel: { _ in
                probes += 1
                return OrdinaryProcessImage(pid: probes == 2 && change == "changedPID" ? 102 : 101,
                    launch: change == "oldBirth" || (probes == 2 && change == "changedBirth") ? 201 : 200,
                    executable: probes == 2 && change == "changedPath" ? URL(fileURLWithPath: "/other.app/Contents/MacOS/other") : app.executableURL!,
                    device: probes == 2 && change == "changedDevice" ? 3 : 1,
                    inode: probes == 2 && change == "changedInode" ? 3 : 2)
            }, diagnostic: { diagnostics.append($0) })
            Issue.record("An absent or changed original application was accepted: \(change)")
        } catch {
            #expect((error as? StageSwitchError) == .ownership)
        }
        #expect(lookups == (change == "oldBirth" ? 1 : 2))
        #expect(probes == (["wrongPID", "oldBirth"].contains(change) ? 1 : 2))
        #expect(censuses == (change == "missing" ? 1 : 0))
        let expected = change == "missing" ? "application-census-missing" :
            change == "wrongPID" ? "application-retry-pid-mismatch" :
            change == "oldBirth" ? "application-original-kernel-mismatch" : "application-retry-kernel-mismatch"
        #expect(diagnostics.last == expected)
        #expect(diagnostics.contains("application-retry-missing") == (change == "missing"))
    }

    @Test func aMissingPIDLookupCanUseOneUniqueCensusApplicationAcrossTheOriginalKernelImage() throws {
        let key = NativeSpaceWindow(pid: 101, birth: 200, number: 75), app = OriginalApplicationLookup(pid: 101)
        let image = OrdinaryProcessImage(pid: key.pid, launch: key.birth, executable: app.executableURL!, device: 1, inode: 2)
        var events = [String]()
        let observed = try StageHostAccess.originalApplication(key, find: { pid in
            #expect(pid == key.pid); events.append("lookup"); return nil
        }, applications: {
            events.append("census"); return [OriginalApplicationLookup(pid: 102), app]
        }, kernel: { pid in
            #expect(pid == key.pid); events.append("kernel"); return image
        }, retrying: { events.append("retry") })
        #expect(observed === app)
        #expect(events == ["lookup", "kernel", "retry", "lookup", "kernel", "census", "kernel"])
    }

    @Test(arguments: ["missing", "duplicatePID", "terminated", "beforePID", "beforeBirth", "beforePath",
                       "beforeInode", "afterBirth", "afterPath", "afterDevice"])
    func aCensusCannotReplaceTheOriginalProcessOrAnUnambiguousLiveApplication(_ change: String) {
        let key = NativeSpaceWindow(pid: 101, birth: 200, number: 75)
        let app = OriginalApplicationLookup(pid: 101, terminated: change == "terminated")
        var lookups = 0, probes = 0, censuses = 0
        var diagnostics = [String]()
        do {
            _ = try StageHostAccess.originalApplication(key, find: { _ in
                lookups += 1; return nil
            }, applications: {
                censuses += 1
                if change == "missing" { return [OriginalApplicationLookup(pid: 102)] }
                if change == "duplicatePID" { return [app, OriginalApplicationLookup(pid: 101)] }
                return [app]
            }, kernel: { _ in
                probes += 1
                let changed = (probes == 2 && change.hasPrefix("before")) || (probes == 3 && change.hasPrefix("after"))
                return OrdinaryProcessImage(pid: changed && change.hasSuffix("PID") ? 102 : 101,
                    launch: changed && change.hasSuffix("Birth") ? 201 : 200,
                    executable: changed && change.hasSuffix("Path") ? URL(fileURLWithPath: "/other.app/Contents/MacOS/other") : app.executableURL!,
                    device: changed && change.hasSuffix("Device") ? 3 : 1,
                    inode: changed && change.hasSuffix("Inode") ? 3 : 2)
            }, diagnostic: { diagnostics.append($0) })
            Issue.record("An unavailable or changed census application was accepted: \(change)")
        } catch {
            #expect((error as? StageSwitchError) == .ownership)
        }
        #expect(lookups == 2)
        #expect(censuses == (change.hasPrefix("before") ? 0 : 1))
        #expect(probes == (change.hasPrefix("after") ? 3 : 2))
        #expect(diagnostics.contains("application-retry-missing"))
        let expected = change.hasPrefix("before") ? "application-census-kernel-before-mismatch" :
            change.hasPrefix("after") ? "application-census-kernel-after-mismatch" :
            change == "missing" ? "application-census-missing" :
            change == "duplicatePID" ? "application-census-ambiguous" : "application-census-terminated"
        #expect(diagnostics.last == expected)
    }

    @Test func unmanagedFocusReadsAPanelWithoutWeakeningExactCGAXIdentity() {
        let key = NativeSpaceWindow(pid: 17, birth: 746, number: 75)
        let rect = SurfaceRect(x: 20, y: 30, width: 300, height: 200)
        let row: [String: Any] = [kCGWindowNumber as String: UInt32(75), kCGWindowOwnerPID as String: Int32(17),
            kCGWindowLayer as String: 3, kCGWindowIsOnscreen as String: true,
            kCGWindowBounds as String: ["X": 20.0, "Y": 30.0, "Width": 300.0, "Height": 200.0] as NSDictionary]
        func read(_ descriptions: [[String: Any]]?, _ visible: [[String: Any]]?, ax: SurfaceRect? = nil) -> SurfaceRect? {
            StageHostAccess.unmanagedFocusFrame(key, ax: ax ?? rect, descriptions: descriptions, visible: visible)
        }
        #expect(read([row], [row]) == rect) // A nonzero-layer panel receives evidence, never ordinary-window admission.
        #expect(read([row, row], [row]) == nil)
        #expect(read([row], []) == nil)
        #expect(read(nil, [row]) == nil)
        #expect(read([row], [row], ax: .init(x: 21, y: 30, width: 300, height: 200)) == nil)
        for (field, value) in [(kCGWindowOwnerPID as String, Int32(18) as Any),
                               (kCGWindowNumber as String, UInt32(76) as Any),
                               (kCGWindowIsOnscreen as String, false as Any),
                               (kCGWindowAlpha as String, 0.0 as Any)] {
            var changed = row
            changed[field] = value
            #expect(read([changed], [row]) == nil)
            #expect(read([row], [changed]) == nil)
        }
    }

    @Test func unmanagedFocusNeedsOneRealCurrentOrdinaryHomeAndBothMembershipDirections() {
        let key = NativeSpaceWindow(pid: 17, birth: 746, number: 75)
        let home = OrdinaryDesktopIdentity(display: UUID().uuidString, record: "4", uuid: UUID())
        let current: [String: Any] = ["id64": UInt64(4), "type": 0, "uuid": home.uuid.uuidString]
        let row: [String: Any] = ["Display Identifier": home.display, "Current Space": current, "Spaces": [current]]
        func read(_ forward: [UInt64]?, _ reverse: [UInt32]?, rows: [[String: Any]]? = nil,
                  homes: [OrdinaryDesktopIdentity]? = nil) -> OrdinaryDesktopIdentity? {
            StageHostAccess.unmanagedFocusHome(key, homes: homes ?? [home], inventory: rows ?? [row], forward: forward, reverse: reverse)
        }
        #expect(read([4], [75, 80]) == home)
        #expect(read([4, 5], [75]) == nil)
        #expect(read([5], [75]) == nil)
        #expect(read(nil, [75]) == nil)
        #expect(read([4], nil) == nil)
        #expect(read([4], [80]) == nil)
        #expect(read([4], [75, 75]) == nil)
        #expect(read([4], [75], homes: [home, home]) == nil)
        #expect(read([4], [75], rows: [row, row]) == nil)
        for (field, value) in [("type", 4 as Any), ("uuid", UUID().uuidString as Any)] {
            var changed = current, changedRow = row
            changed[field] = value
            changedRow["Spaces"] = [changed]
            #expect(read([4], [75], rows: [changedRow]) == nil)
        }
    }

    @Test func inactiveOrdinaryRecordWithoutUUIDPreservesOrderButCannotBecomeTheFocusDesktop() throws {
        let display = UUID().uuidString, currentUUID = UUID(), topology = String(repeating: "a", count: 64)
        let inactive = SpaceRecord(id: "1", isCurrent: false, observedNativeType: 0)
        let active = SpaceRecord(id: "12", isCurrent: true, ordinaryUUID: currentUUID)
        let scope = try #require(OrdinaryFocusScope(display: display, topology: topology, order: [inactive, active]))
        #expect(scope.order.map(\.id) == ["1", "12"] && scope.order[0].observedNativeType == 0)
        #expect(scope.desktop.record == "12" && scope.desktop.uuid == currentUUID)
        #expect(scope.order[0].ordinaryUUID == nil && scope.order[0].fullscreenUUID == nil)
        let current: [String: Any] = ["id64": UInt64(12), "type": 0, "uuid": currentUUID.uuidString]
        func rows(_ first: [String: Any]) -> [[String: Any]] {
            [["Display Identifier": display, "Current Space": current, "Spaces": [first, current]]]
        }
        #expect(CurrentFocusScope.inventory(rows(["id64": UInt64(1), "type": 0, "uuid": ""]), for: scope) == .confirmed)
        #expect(CurrentFocusScope.inventory(rows(["id64": UInt64(1), "type": 4, "uuid": ""]), for: scope) == .changed)
        #expect(CurrentFocusScope.inventory(rows(["id64": UInt64(1), "type": 0, "uuid": UUID().uuidString]), for: scope) == .changed)
        #expect(CurrentFocusScope.inventory(rows(["id64": UInt64(2), "type": 0, "uuid": ""]), for: scope) == .changed)
        #expect(OrdinaryFocusScope(display: display, topology: topology,
            order: [.init(id: "1", isCurrent: true, observedNativeType: 0), .init(id: "12", isCurrent: false, ordinaryUUID: currentUUID)]) == nil)
        #expect(OrdinaryFocusScope(display: display, topology: topology,
            order: [.init(id: "1", isCurrent: false), active]) == nil)
        let legacy = Data("{\"id\":\"1\",\"isCurrent\":false}".utf8)
        #expect(try JSONDecoder().decode(SpaceRecord.self, from: legacy).observedNativeType == nil)
    }

    @Test func ordinaryHelperRecognizesOnlyTheSealedCandidatesSingleModeAndExactExecutables() {
        let root = URL(fileURLWithPath: "/private/tmp/nearpane-parent-contract/Candidate.app")
        let host = root.appendingPathComponent("Contents/MacOS/NearpaneHost")
        let helper = root.appendingPathComponent("Contents/Helpers/NearpaneOrdinaryWindowController")
        func accepts(_ workspace: Any?, _ acceptance: Any?, identifier: String? = IndependentStagePolicy.candidateBundleID,
                     actualHost: URL? = nil, declared: URL? = nil, actualHelper: URL? = nil) -> Bool {
            ordinaryControllerParentMatches(helper: actualHelper ?? helper, host: actualHost ?? host, root: root,
                declaredHost: declared ?? host, identifier: identifier, workspace: workspace, acceptance: acceptance)
        }
        #expect(accepts(1, nil))
        #expect(accepts(nil, 1))
        for (workspace, acceptance) in [(nil, nil), (1, 1), (1, 0), (0, 1), (2, nil), (nil, 0)] as [(Int?, Int?)] {
            #expect(!accepts(workspace, acceptance))
        }
        #expect(!accepts("1", nil))
        #expect(!accepts(1, nil, identifier: "net.example.unrelated"))
        #expect(!accepts(1, nil, actualHost: URL(fileURLWithPath: "/private/tmp/Other.app/Contents/MacOS/NearpaneHost")))
        #expect(!accepts(1, nil, actualHost: root.appendingPathComponent("Contents/Helpers/NearpaneHost")))
        #expect(!accepts(1, nil, declared: root.appendingPathComponent("Contents/Helpers/NearpaneHost")))
        #expect(!accepts(1, nil, actualHelper: root.appendingPathComponent("Contents/MacOS/NearpaneOrdinaryWindowController")))
    }

    @Test func ordinaryHelperKeepsTheExistingAlphaParentRule() {
        let root = URL(fileURLWithPath: "/Applications/Nearpane.app")
        let host = root.appendingPathComponent("Contents/MacOS/NearpaneHost")
        let helper = root.appendingPathComponent("Contents/Helpers/NearpaneOrdinaryWindowController")
        #expect(ordinaryControllerParentMatches(helper: helper, host: host, root: root, declaredHost: host,
            identifier: "com.holdsnow.nearpane.alpha", workspace: nil, acceptance: nil))
        #expect(!ordinaryControllerParentMatches(helper: helper, host: host, root: root, declaredHost: host,
            identifier: "net.example.nearpane-sidebar-observer", workspace: nil, acceptance: nil))
    }

    @Test func hostUsesItsActualBundleAndApprovedSigningDigestAtAnyInstallLocation() {
        let app = "/Applications/Nearpane.app", digest = String(repeating: "a", count: 40)
        let exe = app + "/Contents/MacOS/NearpaneHost", id = "com.holdsnow.nearpane.alpha"
        for root in [app, "/Applications/Nearpane Beta.app", "/Users/test/Applications/Nearpane.app", "/private/tmp/Nearpane.app"] {
            #expect(StageHostAccess.matches(bundle: id, root: root, executable: root + "/Contents/MacOS/NearpaneHost", expected: digest, actual: digest))
        }
        for (bundle, root, binary, hash) in [
            (id, app, app + "/Contents/Helpers/NearpaneOrdinaryWindowController", digest),
            ("net.example.nearpane.hosted-window-switch", app, exe, digest),
            (id, "/tmp/Nearpane.app", exe, digest), (id, app, exe, String(repeating: "b", count: 40)),
            (id, "/Applications/Nearpane", "/Applications/Nearpane/Contents/MacOS/NearpaneHost", digest),
            (id, "Nearpane.app", "Nearpane.app/Contents/MacOS/NearpaneHost", digest)
        ] {
            #expect(!StageHostAccess.matches(bundle: bundle, root: root, executable: binary, expected: digest, actual: hash))
        }
        #expect(!StageHostAccess.matches(bundle: id, root: app, executable: exe, expected: "test", actual: "test"))
    }

    @Test func legacyWorkerRejectsStageOperationsBeforeReadingAnOwnerOrPrompting() {
        let worker = Worker(getppid())
        let home = OrdinaryDesktopIdentity(display: UUID().uuidString, record: "3", uuid: UUID())
        for action in [OrdinaryWindowRequest.Action.stageRead, .stagePlace, .watchCreated] {
            let r = OrdinaryWindowRequest(action, pid: 0, launch: 0, bundle: "", desktop: home)
            let reply = worker.handle(r)
            #expect(reply.failure?.contains("Host") == true)
            #expect(reply.stageObservation == nil && reply.pair == nil && reply.created == nil)
        }
    }

    @Test func aStageLayoutOrFocusRequiresTheOriginalOwnerWindowLifetimeAndOrdinarySpace() {
        let epoch = UUID(), life = UUID(), scope = StageGroupScope(display: UUID(), nativeSpace: UUID())
        let id = ManagedWindowID(pid: 12, launch: 24, number: 9, element: UUID())
        let home = OrdinaryDesktopIdentity(display: scope.display.uuidString, record: "8", uuid: scope.nativeSpace)
        let env = StageEngineEnvironment(osBuild: "fixture", engineRevision: "fixture", hostCDHash: "fixture",
            hardware: "fixture", topology: "fixture", windowClass: "ordinary", sipEnabled: true)
        let owner = StageEngineOwner(qualification: .init(backend: .corner, environment: env, evidence: UUID(), checks: [:]), generation: epoch)
        let rect = SurfaceRect(x: 20, y: 20, width: 400, height: 300)
        let state = StageWindowState(window: .init(pid: id.pid, birth: id.launch, number: id.number), lifetime: life,
                                     frame: rect, visibility: .visible)
        func make(_ action: StageWindowAction, epoch generation: UUID? = nil, record: UInt64 = 8,
                  restoring: Bool = false) -> StageWindowCommand {
            .init(intent: UUID(), group: UUID(), member: UUID(), generation: generation ?? epoch, scope: scope,
                  nativeID: record, action: action, before: state, restoring: restoring, restoreFrame: nil)
        }
        for action in [StageWindowAction.focus, .place(rect)] {
            let wanted = make(action)
            #expect(StageHostWindow.matches(wanted, id: id, lifetime: life, home: home, owner: owner))
            let next = ManagedWindowID(pid: id.pid, launch: id.launch + 1, number: id.number, element: UUID())
            #expect(!StageHostWindow.matches(wanted, id: next, lifetime: life, home: home, owner: owner))
            #expect(!StageHostWindow.matches(wanted, id: id, lifetime: nil, home: home, owner: owner))
            #expect(!StageHostWindow.matches(wanted, id: id, lifetime: UUID(), home: home, owner: owner))
            for wrong in [make(action, epoch: UUID()), make(action, record: 9), make(action, restoring: true)] {
                #expect(!StageHostWindow.matches(wrong, id: id, lifetime: life, home: home, owner: owner))
            }
            let moved = OrdinaryDesktopIdentity(display: home.display, record: home.record, uuid: UUID())
            #expect(!StageHostWindow.matches(wanted, id: id, lifetime: life, home: moved, owner: owner))
        }
        for action in [StageWindowAction.hide, .show] {
            #expect(!StageHostWindow.matches(make(action), id: id, lifetime: life, home: home, owner: owner))
        }
    }

    @Test func onlyAnOriginalWriterWithZeroEnteredPrimitivesCanAttestAnUnwrittenCommand() throws {
        let epoch = UUID(), scope = StageGroupScope(display: UUID(), nativeSpace: UUID())
        let environment = StageEngineEnvironment(osBuild: "fixture", engineRevision: "fixture", hostCDHash: "fixture",
            hardware: "fixture", topology: "fixture", windowClass: "ordinary", sipEnabled: true)
        let owner = StageEngineOwner(spacesCandidate: environment, generation: epoch, evidence: UUID())
        let state = StageWindowState(window: .init(pid: 12, birth: 24, number: 9), lifetime: UUID(),
                                    frame: .init(x: 20, y: 20, width: 400, height: 300), visibility: .visible)
        for action in [StageWindowAction.focus, .place(state.frame)] {
            let command = StageWindowCommand(intent: UUID(), group: UUID(), member: UUID(), generation: epoch,
                scope: scope, nativeID: 8, action: action, before: state, restoring: false, restoreFrame: nil)
            var fence = StageHostWindow.PrimitiveFence(now: 20, input: [2, 3, 4, 5, 6])
            var proof: UnsubmittedStageOrdinaryCommand?
            do {
                try fence.check(now: 21, input: fence.originalInput, current: false, unwritten: (owner, command))
            } catch let unwritten as UnsubmittedStageOrdinaryCommand { proof = unwritten }
            #expect(proof?.owner == owner && proof?.command == command && fence.steps == 0)
            #expect(throws: StageSwitchError.interrupted) {
                try fence.check(now: 21, input: [2, 3, 5, 5, 6], current: true, unwritten: (owner, command))
            }
            #expect(throws: StageSwitchError.interrupted) {
                try fence.check(now: 25, input: fence.originalInput, current: true, unwritten: (owner, command))
            }
            fence.next()
            #expect(throws: StageSwitchError.interrupted) {
                try fence.check(now: 21, input: fence.originalInput, current: false, unwritten: (owner, command))
            }
        }
    }

    @Test(arguments: ["same", "birth", "receiver", "home", "frame", "offscreen", "minimized", "focus", "noFocus"])
    func aVisibleMemberFocusCanDeferOnlyBeforeTheOriginalPhysicalObservationMatches(_ change: String) {
        let id = ManagedWindowID(pid: 12, launch: 24, number: 9, element: UUID())
        let focused = NativeSpaceWindow(pid: 12, birth: 24, number: 10)
        let frame = SurfaceRect(x: 20, y: 30, width: 400, height: 300)
        let before = StageWindowState(window: .init(pid: id.pid, birth: id.launch, number: id.number),
                                      lifetime: UUID(), frame: frame, visibility: .visible)
        let command = StageWindowCommand(intent: UUID(), group: UUID(), member: UUID(), generation: UUID(),
            scope: .init(display: UUID(), nativeSpace: UUID()), nativeID: 8, action: .focus,
            before: before, restoring: false, restoreFrame: nil)
        let observedID = ManagedWindowID(pid: id.pid, launch: change == "birth" ? id.launch + 1 : id.launch,
            number: id.number, element: change == "receiver" ? UUID() : id.element)
        let observation = StageWindowPhysicalObservation(id: observedID,
            frame: change == "frame" ? .init(x: 24, y: 30, width: 400, height: 300) : frame,
            membership: change == "home" ? 9 : 8, onscreen: change != "offscreen", minimized: change == "minimized",
            focus: change == "noFocus" ? nil : (change == "focus" ? before.window : focused))
        let matches = StageHostWindow.matchesVisibleFocus(observation, command: command, id: id, expectedFocus: focused)
        #expect(matches == (change == "same"))
    }

    @Test func physicalInputRevocationDeadlineAndPrimitiveLimitEachEndTheIntent() throws {
        var fence = StageHostWindow.PrimitiveFence(now: 20, input: [2, 3, 4, 5, 6])
        try fence.check(now: 21, input: fence.originalInput, current: true)
        #expect(throws: StageSwitchError.interrupted) { try fence.check(now: 21, input: [2, 3, 5, 5, 6], current: true) }
        #expect(throws: StageSwitchError.interrupted) { try fence.check(now: 25, input: fence.originalInput, current: true) }
        #expect(throws: StageSwitchError.interrupted) { try fence.check(now: 21, input: fence.originalInput, current: false) }
        for _ in 0..<8 { try fence.check(now: 21, input: fence.originalInput, current: true); fence.next() }
        #expect(throws: StageSwitchError.interrupted) { try fence.check(now: 21, input: fence.originalInput, current: true) }
    }
}
