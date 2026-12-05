import Foundation
import NearpaneCore
import Testing
@testable import NearpaneOrdinaryWindowRuntime

struct TargetedCurrentFocusTests {
    let display = UUID().uuidString, a = UUID(), b = UUID(), fingerprint = String(repeating: "a", count: 64)
    var order: [SpaceRecord] { [.init(id: "41", isCurrent: true, ordinaryUUID: a), .init(id: "53", isCurrent: false, fullscreenUUID: b)] }
    var scope: OrdinaryFocusScope { OrdinaryFocusScope(display: display, topology: fingerprint, order: order)! }

    @Test func unchangedInventoryAndKnownChangesAreDistinctFromUnreadableEvidence() {
        let first: [String: Any] = ["id64": UInt64(41), "type": 0, "uuid": a.uuidString]
        let second: [String: Any] = ["id64": UInt64(53), "type": 4, "uuid": b.uuidString]
        func result(_ current: [String: Any], _ records: [[String: Any]], _ owner: String? = nil) -> OrdinaryFocusScopeEvidence {
            let row: [String: Any] = ["Display Identifier": owner ?? display, "Current Space": current, "Spaces": records]
            return CurrentFocusScope.inventory([row], for: scope)
        }
        #expect(result(first, [first, second]) == .confirmed)
        #expect(result(first, [second, first]) == .changed)
        #expect(result(first, [first]) == .changed)
        #expect(result(first, [first, second], UUID().uuidString) == .changed)
        #expect(result(second, [first, second]) == .changed)
        var other = first
        other["uuid"] = UUID().uuidString
        #expect(result(other, [first, second]) == .changed)
        #expect(result(first, [other, second]) == .changed)
        other = second
        other["type"] = 0
        #expect(result(first, [first, other]) == .changed)
        other = second
        other.removeValue(forKey: "uuid")
        #expect(result(first, [first, other]) == .fullRosterRequired)
        #expect(result([:], [first, second]) == .fullRosterRequired)
        #expect(CurrentFocusScope.inventory(nil, for: scope) == .fullRosterRequired)
        #expect(CurrentFocusScope.topology(fingerprint, for: scope) == .confirmed)
        #expect(CurrentFocusScope.topology(String(repeating: "f", count: 64), for: scope) == .changed)
        #expect(CurrentFocusScope.topology(nil, for: scope) == .fullRosterRequired)
    }

    @Test func multipleDisplaysSelectOnlyTheUniqueTargetInventoryInEitherOrder() {
        let first: [String: Any] = ["id64": UInt64(41), "type": 0, "uuid": a.uuidString]
        let second: [String: Any] = ["id64": UInt64(53), "type": 4, "uuid": b.uuidString]
        let target: [String: Any] = ["Display Identifier": display, "Current Space": first, "Spaces": [first, second]]
        let otherHome: [String: Any] = ["id64": UInt64(72), "type": 0, "uuid": UUID().uuidString]
        let other: [String: Any] = ["Display Identifier": UUID().uuidString, "Current Space": otherHome, "Spaces": [otherHome]]
        #expect(CurrentFocusScope.inventory([target, other], for: scope) == .confirmed)
        #expect(CurrentFocusScope.inventory([other, target], for: scope) == .confirmed)
        #expect(CurrentFocusScope.inventory([other], for: scope) == .changed)
        #expect(CurrentFocusScope.inventory([target, other, target], for: scope) == .fullRosterRequired)
        #expect(CurrentFocusScope.inventory([target, other, other], for: scope) == .fullRosterRequired)
        var mixed = target
        mixed["Current Space"] = otherHome
        #expect(CurrentFocusScope.inventory([other, mixed], for: scope) == .changed)
        mixed = target
        mixed["Spaces"] = [first, otherHome, second]
        #expect(CurrentFocusScope.inventory([mixed, other], for: scope) == .changed)
        mixed = target
        mixed["Spaces"] = [first, second, first]
        #expect(CurrentFocusScope.inventory([other, mixed], for: scope) == .fullRosterRequired)
        mixed = target
        mixed["Display Identifier"] = "unreadable"
        #expect(CurrentFocusScope.inventory([other, mixed], for: scope) == .fullRosterRequired)
    }

    @Test func physicalDiagnosticsFollowTheTargetAndTheWholeTopologyStillMustMatch() throws {
        let screen = SurfaceRect(width: 1470, height: 956)
        let usable = SurfaceRect(x: 0, y: 33, width: 1470, height: 923)
        let target = DisplayObservation(id: display, frame: screen, rotationDegrees: 0, backingScale: 2, usable: usable)
        let other = DisplayObservation(id: UUID().uuidString, frame: .init(x: 1470, width: 1920, height: 1080),
                                       rotationDegrees: 0, backingScale: 1, usable: .init(width: 1920, height: 1080))
        let expected = try #require(OrdinaryFocusScope(display: display, topology: fingerprint, order: order,
                                                       physicalDisplay: target, separateSpaces: true))
        for displays in [[target, other], [other, target]] {
            let trace = CurrentFocusScope.Trace(includeConfirmed: true)
            #expect(CurrentFocusScope.physical((displays, true, fingerprint), for: expected, point: .opening, trace: trace) == .confirmed)
            #expect(trace.findings.allSatisfy { $0.state == .confirmed })
            #expect(trace.findings.contains { $0.reason == .physicalDisplayCount && $0.expected == 1 && $0.observed == 1 })
        }
        let opening = CurrentFocusScope.physical(([other, target], true, fingerprint), for: expected,
                                                point: .opening, trace: .init())
        var movedOther = other
        movedOther.usable = .init(y: 24, width: 1920, height: 1056)
        let trace = CurrentFocusScope.Trace()
        let closing = CurrentFocusScope.physical(([movedOther, target], true, String(repeating: "b", count: 64)),
                                                for: expected, point: .closing, trace: trace)
        #expect(CurrentFocusScope.decide(opening, closing) == .changed)
        #expect(trace.findings.map(\.reason) == [.physicalTopology])
        for displays in [[other], [target, other, target]] {
            let missingOrRepeated = CurrentFocusScope.Trace()
            #expect(CurrentFocusScope.physical((displays, true, "changed"), for: expected,
                                              point: .closing, trace: missingOrRepeated) == .changed)
            #expect(missingOrRepeated.findings.contains { $0.reason == .physicalDisplayCount && $0.state == .changed })
            #expect(!missingOrRepeated.findings.contains { $0.reason == .physicalFrame || $0.reason == .usableFrame })
        }
    }

    @Test func bothDirectionsAndTheOriginalAXAndSurfaceMustAgree() {
        func membership(_ forward: [UInt64]?, _ reverse: [UInt32]?) -> OrdinaryFocusScopeEvidence {
            CurrentFocusScope.membership(number: 75, record: 41, forward: forward, reverse: reverse)
        }
        #expect(membership([41], [100, 75]) == .confirmed)
        #expect(membership(nil, [75]) == .fullRosterRequired)
        #expect(membership([41], nil) == .fullRosterRequired)
        #expect(membership([41, 53], nil) == .changed)
        #expect(membership([53], [75]) == .changed)
        #expect(membership(nil, [100]) == .changed)
        #expect(membership([41], [75, 75]) == .fullRosterRequired)
        #expect(CurrentFocusScope.decide(.fullRosterRequired, .changed) == .changed)
        #expect(CurrentFocusScope.retainedIdentity(75, candidates: [(75, true), (80, false)]) == .confirmed)
        #expect(CurrentFocusScope.retainedIdentity(75, candidates: [(75, false)]) == .changed)
        #expect(CurrentFocusScope.retainedIdentity(75, candidates: [(75, true), (75, false)]) == .changed)
        #expect(CurrentFocusScope.retainedIdentity(75, candidates: [(81, true), (nil, false)]) == .changed)
        #expect(CurrentFocusScope.retainedIdentity(75, candidates: []) == .changed)
        #expect(CurrentFocusScope.retainedIdentity(75, candidates: [(nil, true)]) == .fullRosterRequired)
        let frame = SurfaceRect(width: 100, height: 80)
        func surface(_ owner: Int32 = 17, layer: Int = 0, visible: Bool = true, drawn: Bool = true, actual: SurfaceRect? = nil) -> OrdinaryFocusScopeEvidence {
            CurrentFocusScope.surface(owner: owner, pid: 17, layer: layer, visible: visible, drawn: drawn, frame: actual ?? frame, expected: frame)
        }
        #expect(surface() == .confirmed)
        #expect(surface(18) == .changed)
        #expect(surface(layer: 3) == .changed)
        #expect(surface(visible: false) == .changed)
        #expect(surface(drawn: false) == .changed)
        #expect(surface(actual: .init(x: 1, width: 100, height: 80)) == .changed)
    }

    @Test func aBoundForcedRaiseReadsAfterItsFreshGrantRatherThanBeforeIt() throws {
        var events = [String]()
        try validateFocusAfterActivation(scope: scope, requireRaise: true) { events.append("earlyRead") }
        events.append("mainWindow")
        try CurrentFocusScope.authorizeStep(input: { [0, 0, 0, 0, 0] },
            permit: { events.append("activationGrant") }, revalidate: { events.append("activationRead") })
        events.append("activate")
        try validateFocusAfterActivation(scope: scope, requireRaise: true) { events.append("earlyRead") }
        // These stand for the intervening read-only foreground/focus observations.
        events.append("frontAndFocus")
        try CurrentFocusScope.authorizeStep(input: { [0, 0, 0, 0, 0] },
            permit: { events.append("grant") }, revalidate: { events.append("freshRead") })
        events.append("raise")
        #expect(events == ["mainWindow", "activationGrant", "activationRead", "activate",
                           "frontAndFocus", "grant", "freshRead", "raise"])
    }

    @Test(arguments: ["ordinary", "ordinaryWithoutRaise", "boundWithoutRaise"])
    func otherFocusRoutesStillRejectBeforeTheRaiseBoundary(_ route: String) {
        var reachedRaise = false
        #expect(throws: Refusal.self) {
            try validateFocusAfterActivation(scope: route == "boundWithoutRaise" ? scope : nil,
                                             requireRaise: route == "ordinary") { throw Refusal("original window changed") }
            reachedRaise = true
        }
        #expect(!reachedRaise)
    }

    @Test func theFreshStepGrantIsBoundToUninterruptedInputAndPostGrantSystemEvidence() throws {
        var input: [UInt32] = [0, 0, 0, 0, 0], events = [String]()
        try validateFocusAfterActivation(scope: scope, requireRaise: true) { events.append("earlyRead") }
        try CurrentFocusScope.authorizeStep(input: { input }, permit: { events.append("intent") }, revalidate: { events.append("read") })
        #expect(events == ["intent", "read"])
        events.removeAll()
        var wrote = false
        #expect(throws: StageSwitchError.interrupted) {
            // Focus can already have arrived before a following raise grant.
            // A key during its fresh read must reach the Stage input settlement,
            // without authorizing another setter or claiming an identity loss.
            try CurrentFocusScope.authorizeStep(input: { input }, permit: { events.append("intent") }, revalidate: {
                events.append("read"); input[3] += 1
            })
            wrote = true
        }
        #expect(events == ["intent", "read"] && !wrote)
        #expect(throws: StageSwitchError.interrupted) {
            // A newer input can arrive while the permission reply is in flight,
            // before the one complete post-grant read begins.
            try CurrentFocusScope.authorizeStep(input: { input }, permit: { input[3] += 1 }, revalidate: {})
        }
        #expect(throws: CancellationError.self) {
            try CurrentFocusScope.authorizeStep(input: { input }, permit: { throw CancellationError() },
                                                revalidate: { Issue.record("A canceled intent cannot reach the post-grant read") })
        }
        #expect(throws: Refusal.self) {
            try CurrentFocusScope.authorizeStep(input: { input }, permit: {}, revalidate: { throw Refusal("changed") })
        }
    }

    @Test(arguments: ["owner", "window", "home", "frame"])
    func aChangeDuringTheGrantCannotReachTheWindowSetter(_ change: String) throws {
        let frame = SurfaceRect(width: 100, height: 80)
        var granted = false, reads = 0, wrote = false
        #expect(throws: Refusal.self) {
            try validateFocusAfterActivation(scope: scope, requireRaise: true) { reads += 1 }
            try CurrentFocusScope.authorizeStep(input: { [0, 0, 0, 0, 0] }, permit: { granted = true }, revalidate: {
                reads += 1
                let changed = granted ? change : "none"
                let current: [String: Any] = ["id64": UInt64(changed == "home" ? 42 : 41), "type": 0, "uuid": a.uuidString]
                let full: [String: Any] = ["id64": UInt64(53), "type": 4, "uuid": b.uuidString]
                let row: [String: Any] = ["Display Identifier": display, "Current Space": current, "Spaces": [current, full]]
                let evidence = CurrentFocusScope.decide(
                    CurrentFocusScope.retainedIdentity(75, candidates: [(75, changed != "window")]),
                    CurrentFocusScope.inventory([row], for: scope),
                    CurrentFocusScope.surface(owner: changed == "owner" ? 18 : 17, pid: 17, layer: 0, visible: true, drawn: true,
                        frame: changed == "frame" ? .init(x: 1, width: 100, height: 80) : frame, expected: frame))
                try require(evidence == .confirmed, "The original window or its ordinary home changed during permission.")
            })
            wrote = true
        }
        #expect(granted && reads == 1 && !wrote)
    }

    @Test func archivedPairGeometryMissingPublicFlagsAndHardConflictsHaveDistinctReasons() throws {
        // P2 scoped-final measured the target's exact AX/CG rectangle before/after the failed click.
        let rect = SurfaceRect(x: 585, y: 367, width: 320, height: 193)
        var trace = CurrentFocusScope.Trace()
        #expect(CurrentFocusScope.surface(owner: 42, pid: 42, layer: 0, visible: nil, drawn: true,
                                          frame: rect, expected: rect, trace: trace) == .fullRosterRequired)
        #expect(trace.findings.map(\.reason) == [.surfaceVisibility])
        #expect(trace.findings.first?.observed == nil)
        trace = CurrentFocusScope.Trace()
        #expect(CurrentFocusScope.surface(owner: 42, pid: 42, layer: 0, visible: false, drawn: nil,
                                          frame: rect, expected: rect, trace: trace) == .changed)
        #expect(trace.findings.contains { $0.reason == .surfaceVisibility && $0.state == .changed && $0.observed == 0 })
        trace = CurrentFocusScope.Trace()
        #expect(CurrentFocusScope.surface(owner: 41, pid: 42, layer: 0, visible: nil, drawn: nil,
                                          frame: rect, expected: rect, trace: trace) == .changed)
        #expect(trace.findings.contains { $0.reason == .surfaceOwner && $0.state == .changed })
        let screen = SurfaceRect(width: 1470, height: 956)
        let usable = SurfaceRect(x: 0, y: 33, width: 1470, height: 923)
        let published = DisplayObservation(id: display, frame: screen, rotationDegrees: 0, backingScale: 2, usable: usable)
        let expected = try #require(OrdinaryFocusScope(display: display, topology: fingerprint, order: order,
                                                       physicalDisplay: published, separateSpaces: true))
        var actual = published
        actual.usable = screen
        trace = CurrentFocusScope.Trace()
        #expect(CurrentFocusScope.physical(([actual], true, "other"), for: expected, point: .opening, trace: trace) == .changed)
        #expect(trace.findings.map(\.reason) == [.usableFrame, .physicalTopology])
        #expect(trace.findings.first?.observed == 10)
        let encoded = String(decoding: try JSONEncoder().encode(trace.findings), as: UTF8.self)
        #expect(!encoded.contains(display) && !encoded.contains("1470"))
    }

    @Test func probeOnlyAcceptsTheNonDispatchingListInspectionAndRelease() {
        let allowed: [OrdinaryWindowRequest.Action] = [.list, .inspectFocusScope, .release]
        let readOnly = allowed.allSatisfy { $0.allowedForFocusScopeProbe }
        #expect(readOnly)
        let denied: [OrdinaryWindowRequest.Action] = [.focusCurrent, .write, .prepare, .verify, .refresh, .observeBoundary,
            .acknowledgeBoundary, .watchCreated, .takeCreated, .endCreated, .checkFocusPermission, .requestFocusPermission]
        #expect(denied.allSatisfy { !$0.allowedForFocusScopeProbe })
    }

    @Test func onlyOneCurrentOrdinaryRecordCanBeEnrolledAndOnlyTheSelectedControlGetsTheRequest() throws {
        #expect(OrdinaryFocusScope(display: display, topology: "partial", order: order) == nil)
        #expect(OrdinaryFocusScope(display: display, topology: fingerprint, order: [order[0], order[0]]) == nil)
        #expect(OrdinaryFocusScope(display: display, topology: fingerprint, order: [.init(id: "53", isCurrent: true, fullscreenUUID: b)]) == nil)
        #expect(OrdinaryFocusScope(display: display, topology: fingerprint, order: [.init(id: "41", isCurrent: true)]) == nil)
        let id = ManagedWindowID(pid: 17, launch: 746, number: 75, element: UUID())
        let request = OrdinaryWindowRequest(.inspectFocusScope, pid: id.pid, launch: id.launch, bundle: "org.example.fixture",
            id: id, expected: .init(width: 100, height: 80), focusDisplay: display, focusSpace: "41", focusScope: scope)
        let returned = try JSONDecoder().decode(OrdinaryWindowRequest.self, from: JSONEncoder().encode(request))
        #expect(returned.id == id && returned.focusScope == scope && returned.destination == nil)
        #expect(!returned.action.allowedForStillPreview && returned.action != .focusCurrent)
        let legacy = OrdinaryWindowRequest(.list, pid: id.pid, launch: id.launch, bundle: "org.example.fixture")
        #expect(try JSONDecoder().decode(OrdinaryWindowRequest.self, from: JSONEncoder().encode(legacy)).focusScope == nil)
    }
}
