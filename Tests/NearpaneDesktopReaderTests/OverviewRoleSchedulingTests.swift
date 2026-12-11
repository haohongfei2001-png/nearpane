import Foundation
import Darwin
import Testing
import NearpaneCore
import WindowGeometryCore
@testable import NearpaneDesktopReader

struct OverviewRoleSchedulingTests {
    @Test func absentInactiveAXWindowHasUnknownRoleWhileAnExplicitPanelRemainsIneligible() {
        var list = OverviewWindowRole.Owner()
        #expect(OverviewWindowRole.classification(of: 17, owner: list, current: false) == nil)
        #expect(OverviewWindowRole.classification(of: 17, owner: list, current: true) == false)
        list.windows[17] = .init(ordinary: false, minimized: false, fullscreen: false)
        #expect(OverviewWindowRole.classification(of: 17, owner: list, current: false) == false)
        list.windows[17] = .init(ordinary: nil, minimized: nil, fullscreen: nil)
        #expect(OverviewWindowRole.classification(of: 17, owner: list, current: true) == nil)
    }

    @Test func slowOwnerCannotExhaustAnotherCurrentOwnersReadTime() {
        let targets = (10...13).map { OverviewWindowRole.Target(pid: Int32($0), numbers: [UInt32($0)]) }
        var now = 0.0, visited: [Int32] = []
        let result = OverviewWindowRole.schedule(targets, deadline: 0.8, now: { now }) { target, limit in
            visited.append(target.pid)
            let finish = now + (target.pid == 10 ? 1.0 : 0.03)
            now = min(finish, limit)
            return finish <= limit ? .init() : nil
        }
        #expect(visited == [10, 11, 12, 13])
        #expect(Set(result.keys) == [11, 12, 13])
        #expect(now <= 0.8)
    }

    @Test func independentOwnerReadsKeepExactResultsAndAnUnavailableOwnerDoesNotDropItsNeighbours() {
        final class Visits: @unchecked Sendable {
            let lock = NSLock()
            private var values = [Int32: Int]()
            func record(_ pid: Int32) { lock.lock(); defer { lock.unlock() }; values[pid, default: 0] += 1 }
            var counts: [Int32: Int] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let visits = Visits()
        let targets = (10...22).map { OverviewWindowRole.Target(pid: Int32($0), numbers: [UInt32($0)]) }
        let result = OverviewWindowRole.scheduleIndependentOwners(targets, deadline: 1, now: { 0 }) { target, deadline in
            visits.record(target.pid)
            guard target.pid != 13 else { return nil }
            var owner = OverviewWindowRole.Owner()
            owner.windows[UInt32(target.pid)] = .init(ordinary: true, minimized: false, fullscreen: false)
            return owner
        }
        #expect(visits.counts == Dictionary(uniqueKeysWithValues: targets.map { ($0.pid, 1) }))
        #expect(Set(result.keys) == Set(targets.map(\.pid)).subtracting([13]))
        #expect(result.allSatisfy { pid, owner in Set(owner.windows.keys) == [UInt32(pid)] })
    }

    @Test func independentOwnerReadsCannotStartAfterTheOriginalGlobalDeadline() {
        let targets = (10...22).map { OverviewWindowRole.Target(pid: Int32($0), numbers: [UInt32($0)]) }
        let result = OverviewWindowRole.scheduleIndependentOwners(targets, deadline: 0.8, now: { 0.8 }) { _, _ in
            Issue.record("An expired read must not query AX")
            return .init()
        }
        #expect(result.isEmpty)
    }

    @Test func unreadableAndDuplicateSiblingsDoNotEraseOtherExactWindowRoles() {
        var now = 0.0, detailed: [Int] = []
        let numbers: [UInt32?] = [nil, 20, 21, 22, 21, 23]
        let owner = OverviewWindowRole.readRows(Array(numbers.indices), wanted: [20,21,23], deadline: 0.6, now: { now },
            number: { i, limit in
                if i == 0 { now = limit }
                else if i == 4 { now = limit + 0.001 } // Even a late duplicate revokes the earlier match.
                else { now += 0.002 }
                return numbers[i]
            }, role: { i, _ in
                detailed.append(i)
                return .init(ordinary: true, minimized: false, fullscreen: false)
            })
        #expect(!owner.everyNumberKnown && owner.allRolesRead)
        #expect(detailed == [1,2,5])  // No role query for the other desktop's window or the duplicate.
        #expect(owner.windows[20]?.ordinary == true && owner.windows[23]?.ordinary == true)
        #expect(owner.windows[21]?.ordinary == false && owner.windows[22] == nil)
        #expect(owner.windowNumbers == [20, 21, 22, 23])
        #expect(now < 0.6)
    }

    @Test func unrequestedAXNumberRemainsUnknownInsteadOfBecomingAnAbsentPanel() {
        let owner = OverviewWindowRole.readRows([10, 11], wanted: [10], deadline: 1, now: { 0 },
            number: { value, _ in UInt32(value) }, role: { _, _ in .init(ordinary: true, minimized: false, fullscreen: false) })
        #expect(owner.everyNumberKnown && owner.windowNumbers == [10, 11])
        #expect(OverviewWindowRole.classification(of: 11, owner: owner, current: true) == nil)
    }

    private func changingSurface(adding: Bool) -> (Reader.List, Reader.List) {
        let process = ProcessIdentity(pid: 41, launchEpochMicroseconds: 100)
        var stable = Reader.List()
        stable.windows = [.init(process: process, windowID: 10, title: nil, frame: Rect(0, 0, 500, 400))]
        stable.unhiddenOwners = [41]; stable.observedOnscreen = [10]
        stable.enumeratedWindowNumbers = [10]; stable.observedAcrossSpaces = [10]
        var extra = stable
        // An ordinary document can be small, and a nonordinary panel large.
        // Classification must come from AX, never either rectangle.
        extra.windows.append(.init(process: process, windowID: 20, title: nil, frame: Rect(6, 6, 66, 20)))
        extra.observedOnscreen = [10, 20]
        extra.enumeratedWindowNumbers = [10, 20]; extra.observedAcrossSpaces = [10, 20]
        return adding ? (stable, extra) : (extra, stable)
    }

    @Test(arguments: [false, true])
    func explicitNonordinaryChangesLeaveTheOrdinaryRosterIntact(adding: Bool) {
        let (first, second) = changingSurface(adding: adding)
        var owner = OverviewWindowRole.Owner()
        owner.windowNumbers = [10, 20]; owner.birth = 100
        owner.windows[20] = .init(ordinary: false, minimized: false, fullscreen: false)
        let excluded = Reader.overviewNonordinaryAdditions(first, second, activeAfter: [10, 20], closingRoles: [41: owner])
        #expect(excluded == (adding ? [20] : []))
        #expect(Reader.overviewRosterIssue(first, second, excluding: excluded) == nil)
        #expect(Reader.overviewClosingRoleTargets(first, first).isEmpty)
        #expect(Reader.overviewClosingRoleTargets(first, second) ==
            (adding ? [.init(pid: 41, numbers: [20], birth: 100)] : []))
    }

    @Test(arguments: ["ordinary", "unknownRole", "unrequested", "unreadableNumbers", "reusedOwner"])
    func newOrdinaryOrUnclassifiedWindowsStillInvalidateTheRoster(_ defect: String) {
        let (first, originalSecond) = changingSurface(adding: true)
        var second = originalSecond
        var owner = OverviewWindowRole.Owner()
        owner.windowNumbers = [10, 20]; owner.birth = 100
        owner.windows[20] = .init(ordinary: false, minimized: false, fullscreen: false)
        switch defect {
        case "ordinary": owner.windows[20] = .init(ordinary: true, minimized: false, fullscreen: false)
        case "unknownRole": owner.windows[20] = .init(ordinary: nil, minimized: nil, fullscreen: nil)
        case "unrequested": owner.windows.removeValue(forKey: 20)
        case "unreadableNumbers": owner.everyNumberKnown = false
        default:
            let original = second.windows[0]
            second.windows[0] = .init(process: .init(pid: 41, launchEpochMicroseconds: 101),
                windowID: original.windowID, title: nil, frame: original.frame)
        }
        let excluded = Reader.overviewNonordinaryAdditions(first, second, activeAfter: [10, 20], closingRoles: [41: owner])
        #expect(excluded.isEmpty)
        #expect(Reader.overviewRosterIssue(first, second, excluding: excluded) == "windowRosterChanged")
    }

    @Test func aDocumentCanLeaveTheClosingRosterWithoutBeingReclassifiedAsAPanel() {
        let (first, second) = changingSurface(adding: false)
        var owner = OverviewWindowRole.Owner()
        owner.windowNumbers = [10]
        let excluded = Reader.overviewNonordinaryAdditions(first, second, activeAfter: [10], closingRoles: [:])
        #expect(excluded.isEmpty)
        #expect(Reader.overviewRosterIssue(first, second, excluding: excluded) == nil)
        #expect(OverviewWindowRole.classification(of: 20, owner: owner, current: false) == nil)
    }

    @Test(arguments: ["rawStillPresent", "onscreenStillPresent", "orderedStillPresent", "unknownRaw", "unknownOnscreen", "unknownOrdered"])
    func aFilteredOrUnreadableClosingRowIsNotAWindowDeparture(_ defect: String) {
        let (first, originalSecond) = changingSurface(adding: false)
        var second = originalSecond
        switch defect {
        case "rawStillPresent":
            second.enumeratedWindowNumbers = [10, 20]
            second.census = .init(); second.census?.ownersUnavailable = 1
        case "onscreenStillPresent": second.observedOnscreen = [10, 20]
        case "orderedStillPresent": second.observedAcrossSpaces = [10, 20]
        case "unknownRaw": second.enumeratedWindowNumbers = nil
        case "unknownOnscreen": second.observedOnscreen = nil
        default: second.observedAcrossSpaces = nil
        }
        #expect(Reader.overviewRosterIssue(first, second) == "windowRosterChanged")
    }

    @Test(arguments: ["current", "closedAfterCG", "missingGeneration", "expiredRead"])
    func aNewUnlistedSurfaceNeedsTheSameLiveOwnerAndPostAXCurrentPresence(_ state: String) {
        let (first, second) = changingSurface(adding: true)
        var owner = OverviewWindowRole.Owner()
        owner.windowNumbers = [10]; owner.birth = state == "missingGeneration" ? nil : 100
        let active: Set<UInt32> = state == "closedAfterCG" ? [10] : [10, 20]
        let excluded = Reader.overviewNonordinaryAdditions(first, second, activeAfter: active,
            closingRoles: state == "expiredRead" ? [:] : [41: owner])
        #expect(excluded == (state == "current" ? [20] : []))
    }

    @Test func onlyRequestRoleDetailsForWindowsWhichCouldBeDisplayed() {
        let roles: [(pid: Int32, id: UInt32, space: String?, onscreen: Bool)] = [
            (41, 11, "remote", true), (42, 12, "remote", true), (42, 13, "current", true),
            (43, 14, nil, false), (44, 15, "current", false), (45, 16, "current", true)]
        var list = Reader.List()
        for (z, w) in roles.enumerated() {
            list.windows.append(.init(process: .init(pid: w.pid, launchEpochMicroseconds: 1),
                windowID: w.id, title: nil, frame: Rect(10,10,100,100), isOnscreen: w.onscreen, frontToBackIndex: z))
        }
        list.unhiddenOwners = [41,42,43,44]  // 45 is an application explicitly hidden by its owner.
        list.orderedAcrossSpaces = [11,12,13,14,15,16]
        let memberships = Dictionary(uniqueKeysWithValues: roles.map { ($0.id, $0.space.map { WindowMembership.known(recordIDs: [$0]) } ?? .unknown) })
        let planned = Reader.roleTargets(list, active: [13,16], currentIDs: ["current"], memberships: memberships)
        #expect(planned == [.init(pid: 42, numbers: [13]), .init(pid: 44, numbers: [15])])
        let publicOnly = Reader.roleTargets(list, active: [13,16], currentIDs: nil, memberships: [:])
        #expect(publicOnly == [.init(pid: 42, numbers: [13])])
    }
}

@MainActor
struct OverviewOwnerLookupRetryTests {
    private struct Fixture {
        let request = DesktopReadRequest(session: UUID(), revision: 57, parentPID: getppid(),
            fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        var first: Reader.List, second: Reader.List
        var issues = Reader.OverviewIssues()
        var snapshot: DesktopSnapshot
        var activeBefore: Set<UInt32>? = [10, 11], activeAfter: Set<UInt32>? = [10, 11]
        var rolesComplete = true

        init(closing: Bool = false) {
            var good = Reader.List(), census = CatalogCensusFacts.Sample()
            // The two real FULL failures: 0 -> 19 windows in rev57, and
            // 19 -> 0 in rev110. Only the normal non-regular owner count differs.
            census.publicRows = closing ? 34 : 33; census.expandedRows = closing ? 38 : 37
            census.eligibleSurfaceRows = closing ? 25 : 23; census.acceptedWindows = 19
            census.ownerRejectedRows = closing ? 6 : 4
            census.ownersChecked = closing ? 7 : 6; census.ownersAccepted = 3
            census.ownersNotRegular = closing ? 4 : 3
            good.windows = (0..<19).map { i in
                .init(process: .init(pid: Int32(41 + i % 3), launchEpochMicroseconds: 100),
                      windowID: UInt32(10 + i), title: nil, frame: Rect(10, 10, 100, 100),
                      isOnscreen: true, frontToBackIndex: i)
            }
            good.census = census; good.backgroundCollectionComplete = true
            good.observedOnscreen = [10, 11]; good.observedAcrossSpaces = Set(10...28)
            var bad = good
            bad.windows = []
            bad.census?.acceptedWindows = 0; bad.census?.ownersAccepted = 0; bad.census?.ownersNotRegular = 0
            bad.census?.ownersUnavailable = census.ownersChecked
            bad.census?.ownerRejectedRows = census.eligibleSurfaceRows
            first = closing ? good : bad; second = closing ? bad : good
            issues.record("windowRosterChanged")
            if !closing { for _ in good.windows { issues.record("windowIdentityOrBounds", missingFirstRow: true) } }
            snapshot = .observed(request, from: Date(timeIntervalSince1970: 100), to: Date(timeIntervalSince1970: 100.05),
                build: "fixture", topology: "topology", consistent: true, separateSpaces: true,
                displays: [.init(id: "display", frame: .init(width: 1000, height: 800), rotationDegrees: 0,
                                 backingScale: 2, usable: .init(width: 1000, height: 780))],
                scopes: [.init(id: "scope", displayID: "display", records: [.init(id: "home", isCurrent: true,
                    ordinaryUUID: UUID())])], windows: [], evidence: Self.evidence(complete: false, begin: 10, end: 10.05))
            snapshot.native?.catalogIssues = closing ? ["windowRosterChanged"] :
                ["windowRosterChanged"] + Array(repeating: "windowIdentityOrBounds", count: 19)
        }

        static func evidence(complete: Bool, begin: Double = 10.1, end: Double = 10.15,
                             stage: Bool? = false, limited: Bool = false) -> DesktopReadEvidence {
            .init(population: .workWindows, accessibility: .available, spaces: .observed, rows: [],
                  windowLimitReached: limited, beganUptime: begin, endedUptime: end,
                  stageManagerEnabled: stage, catalogComplete: complete)
        }

        func attempt() -> Reader.OverviewAttempt {
            var value = snapshot
            value.native?.catalogCensus = .init(first: first.census!, second: second.census!)
            let retry = Reader.unavailableOverviewOwners(first: first, second: second, issues: issues, snapshot: value,
                activeBefore: activeBefore, activeAfter: activeAfter, rolesComplete: rolesComplete)
            return .init(snapshot: value, unavailableOwners: retry, issueCount: issues.count, ownerLookupsComplete: false)
        }

        func next(complete: Bool = true) -> Reader.OverviewAttempt {
            var value = snapshot
            value.sampledFrom = Date(timeIntervalSince1970: 100.1); value.sampledTo = Date(timeIntervalSince1970: 100.15)
            value.native = Self.evidence(complete: complete)
            let frame = SurfaceRect(x: 20, y: 30, width: 140, height: 160)
            value.windows = [.init(id: "55/999/777", displayID: "display", bounds: frame,
                membership: .known(recordIDs: ["home"]), confidence: .unknown,
                metadata: .init(number: 777, pid: 55, launchMicroseconds: 999, element: nil, globalFrame: frame,
                    frontToBack: 0, minimized: false, fullScreen: false, isOnscreen: true, onActiveDesktop: true,
                    overviewSpaceID: "home", hasCatalogGeometry: true, overviewIsPresented: true,
                    overviewOrdinaryRole: complete ? true : nil))]
            if !complete {
                value.native?.accessibility = .partial
                value.native?.catalogIssues = ["membershipChanged"]
            }
            return .init(snapshot: value, unavailableOwners: nil, issueCount: complete ? 0 : 1, ownerLookupsComplete: true)
        }
    }

    @Test(arguments: [false, true])
    func eachObservedAllOwnerFailureGetsOneWholeNewAttempt(_ closing: Bool) throws {
        let fixture = Fixture(closing: closing), first = fixture.attempt(), next = fixture.next()
        #expect(first.unavailableOwners == (closing ? .closing : .opening))
        #expect(first.snapshot.isStructurallyValid && next.snapshot.isStructurallyValid)
        var calls = 0, budgets = [Double?](), observed = [Int]()
        let result = try Reader.completeOverview(fixture.request, read: { budget in
            calls += 1; budgets.append(budget)
            return calls == 1 ? first : next
        }, observeRetry: { index, attempt in
            observed.append(index)
            #expect(attempt?.snapshot == (index == 1 ? first.snapshot : next.snapshot))
        })
        #expect(calls == 2 && budgets.count == 2 && budgets[0] == nil && budgets[1] == 10)
        #expect(observed == [1, 2] && result == next.snapshot)
        #expect(result.windows.map { $0.metadata?.number } == [777])
        #expect(result.windows.first?.metadata?.launchMicroseconds == 999) // No row or role from the good half.
    }

    @Test(arguments: [false, true])
    func aResolvedNonregularOwnerDoesNotMaskLossOfAllOrdinaryOwners(_ closing: Bool) throws {
        var fixture = Fixture(closing: closing)
        // FULL d092: five of six application lookups are unavailable, the sixth
        // is non-regular, and no ordinary window is accepted. Mirror both sides.
        if closing {
            fixture.second.census?.ownersUnavailable -= 1
            fixture.second.census?.ownersNotRegular = 1
        } else {
            fixture.first.census?.ownersUnavailable -= 1
            fixture.first.census?.ownersNotRegular = 1
        }
        let first = fixture.attempt(), next = fixture.next()
        #expect(first.unavailableOwners == (closing ? .closing : .opening))
        var calls = 0, budgets = [Double?]()
        let result = try Reader.completeOverview(fixture.request, read: { budget in
            calls += 1; budgets.append(budget)
            return calls == 1 ? first : next
        })
        #expect(calls == 2 && budgets.count == 2 && budgets[0] == nil && budgets[1] == 10)
        #expect(result == next.snapshot)
        #expect(result.windows.map { $0.metadata?.number } == [777])
        #expect(result.windows.first?.metadata?.launchMicroseconds == 999)
    }

    @Test(arguments: ["partialOwner", "missingBundle", "excludedBundle", "ownerAccounting", "bothUnavailable", "bothNormal", "extraIssue", "truncatedIssues", "identity",
                      "censusChanged", "limited", "background", "onscreen", "allSpaces", "active", "permission", "roles", "stage"])
    func unrelatedOrIncompleteEvidenceDoesNotRetry(_ reason: String) throws {
        var fixture = Fixture()
        switch reason {
        case "partialOwner":
            fixture.first.windows = [fixture.second.windows[0]]
            fixture.first.census?.ownersUnavailable -= 1; fixture.first.census?.ownersAccepted = 1
            fixture.first.census?.acceptedWindows = 1; fixture.first.census?.ownerRejectedRows -= 1
        case "missingBundle": fixture.first.census?.ownersUnavailable -= 1; fixture.first.census?.ownersMissingBundle = 1
        case "excludedBundle": fixture.first.census?.ownersUnavailable -= 1; fixture.first.census?.ownersExcludedBundle = 1
        case "ownerAccounting": fixture.first.census?.ownersUnavailable -= 1
        case "bothUnavailable": fixture.second = fixture.first
        case "bothNormal": fixture.first = fixture.second
        case "extraIssue": fixture.issues.record("membershipChanged")
        case "truncatedIssues":
            for _ in 0..<32 { fixture.issues.record("windowIdentityOrBounds", missingFirstRow: true) }
            fixture.issues.record("membershipChanged")
            #expect(fixture.issues.otherFailure) // Kept even beyond the public issue cap.
        case "identity":
            let row = fixture.second.windows[0]
            fixture.second.windows[0] = .init(process: .init(pid: row.process.pid, launchEpochMicroseconds: nil),
                windowID: row.windowID, title: nil, frame: row.frame, isOnscreen: row.isOnscreen, frontToBackIndex: 0)
        case "censusChanged": fixture.second.census?.publicRows += 1
        case "limited": fixture.first.limited = true
        case "background": fixture.second.backgroundCollectionComplete = false
        case "onscreen": fixture.second.observedOnscreen = [10]
        case "allSpaces": fixture.second.observedAcrossSpaces = nil
        case "active": fixture.activeAfter = nil
        case "permission": fixture.snapshot.native?.accessibility = .denied
        case "roles": fixture.rolesComplete = false
        case "stage": fixture.snapshot.native = Fixture.evidence(complete: false, begin: 10, end: 10.05, stage: true)
        default: Issue.record("Unhandled fixture")
        }
        let first = fixture.attempt()
        #expect(first.unavailableOwners == nil)
        var calls = 0
        let result = try Reader.completeOverview(fixture.request, read: { _ in calls += 1; return first },
            observeRetry: { _, _ in Issue.record("A nonretryable attempt emitted retry diagnostics") })
        #expect(calls == 1 && result == first.snapshot)
    }

    @Test func secondBadObservationIsReturnedWholeWithoutThirdAttempt() throws {
        let fixture = Fixture(), first = fixture.attempt(), bad = fixture.next(complete: false)
        // Even a second census failure that independently qualifies cannot loop.
        let repeatable = Reader.OverviewAttempt(snapshot: bad.snapshot, unavailableOwners: .closing,
            issueCount: bad.issueCount, ownerLookupsComplete: false)
        var calls = 0
        let result = try Reader.completeOverview(fixture.request, read: { _ in calls += 1; return calls == 1 ? first : repeatable })
        #expect(calls == 2 && result == bad.snapshot)
        #expect(result.native?.accessibility == .partial && result.native?.catalogComplete == false)
        #expect(result.windows.first?.metadata?.overviewOrdinaryRole == nil)
    }

    @Test func normalCompletionAndNativeThrowRemainSingleAttempts() throws {
        let fixture = Fixture(), good = fixture.next()
        var calls = 0
        let result = try Reader.completeOverview(fixture.request, read: { _ in calls += 1; return good },
            observeRetry: { _, _ in Issue.record("A normal read emitted retry diagnostics") })
        #expect(calls == 1 && result == good.snapshot)
        calls = 0
        #expect(throws: DesktopActionError.self) {
            try Reader.completeOverview(fixture.request, read: { _ in
                calls += 1
                throw DesktopActionError.unsupported
            }, observeRetry: { _, _ in Issue.record("A native throw became a retry") })
        }
        #expect(calls == 1)
    }

    @Test(arguments: ["session", "revision", "topology", "display", "home", "separateSpaces", "wallTime", "uptime", "stage",
                      "bothOwnersUnavailable", "partialAX", "publicIssue", "internalIssue", "windowLimit"])
    func aCompleteRetryCannotCrossTheOriginalContext(_ change: String) throws {
        let fixture = Fixture(), first = fixture.attempt()
        var next = fixture.next().snapshot
        switch change {
        case "session": next.sessionID = UUID()
        case "revision": next.revision += 1
        case "topology": next.topologyFingerprint = "changed"
        case "display": next.displays[0].usable = .init(width: 1000, height: 779)
        case "home": next.scopes = [.init(id: "scope", displayID: "display", records: [.init(id: "home", isCurrent: true, ordinaryUUID: UUID())])]
        case "separateSpaces": next.separateSpaces = false
        case "wallTime": next.sampledFrom = first.snapshot.sampledTo
        case "uptime": next.native = Fixture.evidence(complete: true, begin: 10.05, end: 10.15)
        case "stage": next.native = Fixture.evidence(complete: true, stage: true)
        case "bothOwnersUnavailable": next.windows = []
        case "partialAX": next.native?.accessibility = .partial
        case "publicIssue": next.native?.catalogIssues = ["membershipChanged"]
        case "internalIssue": break
        case "windowLimit": next.native = Fixture.evidence(complete: true, limited: true)
        default: Issue.record("Unhandled fixture")
        }
        var calls = 0, observed = [Int]()
        #expect(throws: DesktopActionError.self) {
            try Reader.completeOverview(fixture.request, read: { _ in
                calls += 1
                return calls == 1 ? first : .init(snapshot: next, unavailableOwners: nil, issueCount: change == "internalIssue" ? 1 : 0,
                    ownerLookupsComplete: change != "bothOwnersUnavailable")
            }, observeRetry: { index, _ in observed.append(index) })
        }
        #expect(calls == 2 && observed == [1, 2])
    }

    @Test(arguments: [1, 2])
    func hardFailureOrCancellationPropagatesWithoutRestartingTheBudget(_ failingAttempt: Int) throws {
        let fixture = Fixture(), first = fixture.attempt()
        var calls = 0, observed = [Int](), budgets = [Double?]()
        #expect(throws: CancellationError.self) {
            try Reader.completeOverview(fixture.request, read: { budget in
                calls += 1; budgets.append(budget)
                if calls == failingAttempt { throw CancellationError() }
                return first
            }, observeRetry: { index, attempt in
                observed.append(index)
                if index == 2 { #expect(attempt == nil) }
            })
        }
        #expect(calls == failingAttempt)
        #expect(observed == (failingAttempt == 1 ? [] : [1, 2]))
        #expect(budgets[0] == nil)
        if failingAttempt == 2 { #expect(budgets[1] == 10) }
    }

    @Test func exhaustedRoleTimeCannotBecomeAFreshRetryBudget() throws {
        let fixture = Fixture(), first = fixture.attempt()
        var calls = 0, roleReads = 0
        let result = try Reader.completeOverview(fixture.request, read: { budget in
            calls += 1
            if calls == 1 { return first }
            let original = try #require(budget)
            let roles = OverviewWindowRole.schedule([.init(pid: 55, numbers: [777])], deadline: original + 0.8,
                now: { 10.9 }, readOwner: { _, _ in roleReads += 1; return .init() })
            #expect(roles.isEmpty)
            var value = fixture.next(complete: false).snapshot
            value.sampledFrom = Date(timeIntervalSince1970: 100.9); value.sampledTo = Date(timeIntervalSince1970: 100.95)
            value.native = Fixture.evidence(complete: false, begin: 10.9, end: 10.95)
            value.native?.accessibility = .partial
            return .init(snapshot: value, unavailableOwners: nil, issueCount: 1, ownerLookupsComplete: true)
        })
        #expect(calls == 2 && roleReads == 0 && result.native?.accessibility == .partial)
    }
}
