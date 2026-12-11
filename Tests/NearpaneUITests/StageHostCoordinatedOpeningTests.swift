import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct CoordinatedOpeningFixture {
    static let extraFrame = SurfaceRect(x: 406, y: 392, width: 66, height: 20)

    static func native(_ old: DesktopReadEvidence, complete: Bool? = nil, stage: Bool? = nil,
                       began: Double? = nil) -> DesktopReadEvidence {
        var result = DesktopReadEvidence(population: old.population, accessibility: old.accessibility, spaces: old.spaces,
            rows: old.rows, windowLimitReached: old.windowLimitReached, beganUptime: began ?? old.beganUptime,
            endedUptime: old.endedUptime, stageManagerEnabled: stage ?? old.stageManagerEnabled,
            catalogComplete: complete ?? old.catalogComplete)
        result.catalogIssues = old.catalogIssues; result.catalogIssueWindows = old.catalogIssueWindows
        result.catalogCensus = old.catalogCensus
        return result
    }

    static func failure(_ sample: DesktopSnapshot, change: String = "") -> DesktopSnapshot {
        var result = sample
        let number: UInt32 = change == "retained" ? 53 : 93
        let before = CatalogIssueWindowFacts.Sample(pid: 614, birth: 3400, frame: extraFrame,
            reportedOnscreen: true, observedOnscreen: true, active: true, ordered: true, ownerUnhidden: true)
        let second = CatalogIssueWindowFacts.Sample(pid: change == "pid" ? 615 : 614,
            birth: change == "birth" ? 3401 : 3400,
            frame: change == "frame" ? .init(x: 407, y: 392, width: 66, height: 20) : extraFrame,
            reportedOnscreen: true, observedOnscreen: true, active: true, ordered: true, ownerUnhidden: true)
        let role = CatalogIssueWindowFacts.Role(firstPID: change == "missingFirst" ? nil : 614,
            source: change == "background" ? .background : .current,
            ownerRead: change != "missingOwner", windowRead: change != "missingRole",
            everyNumberKnown: change == "unknownNumber" ? false : true,
            allRolesRead: change == "partialRoles" ? false : true,
            ordinary: change == "ordinary" ? true : (change == "unknownRole" ? nil : false),
            minimized: change == "nilAttributes" ? nil : false,
            fullscreen: change == "nilAttributes" ? nil : false)
        let left: WindowMembership? = change == "foreign" ? .known(recordIDs: ["9"]) :
            (change == "multipleMembership" ? .known(recordIDs: ["4", "9"]) : .known(recordIDs: ["4"]))
        let right: WindowMembership? = change == "unavailable" ? nil :
            (change == "knownRight" ? .known(recordIDs: ["4"]) : .unknown)
        let facts = CatalogIssueWindowFacts(issueIndex: 0, number: number,
            first: change == "missingFirst" ? nil : before, second: second, left: left, right: right, role: role)
        result.native = native(result.native!, complete: false)
        result.native?.catalogIssues = [change == "wrongIssue" ? "membershipUnavailable:pid=614,window=93" :
            "membershipChanged:pid=614,window=\(number)"]
        if change == "anotherIssue" { result.native?.catalogIssues?.append("windowRosterChanged") }
        result.native?.catalogIssueWindows = change == "missingFacts" ? [] : [facts]
        if change == "duplicateFacts" { result.native?.catalogIssueWindows?.append(facts) }
        var census = CatalogCensusFacts.Sample()
        census.publicRows = 8; census.expandedRows = 8; census.eligibleSurfaceRows = 6
        census.acceptedWindows = sample.windows.count + 1
        var after = census
        if change == "censusChanged" { after.acceptedWindows += 1 }
        result.native?.catalogCensus = change == "missingCensus" ? nil : .init(first: census, second: after)
        return result
    }
}

@MainActor struct StageHostCoordinatedOpeningTests {
    private let fixture = StageHostGroupProjectionTests()
    private let session = UUID()
    private let date = Date(timeIntervalSince1970: 1_700_000_000)
    private var scope: StageGroupScope { .init(display: UUID(uuidString: fixture.display)!, nativeSpace: fixture.space) }
    private var retained: Set<NativeSpaceWindow> {
        Set([UInt32(53), 55, 56].map { .init(pid: 614, birth: 3400, number: $0) })
    }
    private var expected: [NativeSpaceWindow: StageWindowState] {
        Dictionary(uniqueKeysWithValues: retained.map {
            ($0, .init(window: $0, lifetime: UUID(), frame: fixture.rect, visibility: .visible))
        })
    }
    private func window(_ number: UInt32, ordinary: Bool = true, birth: UInt64 = 3400,
                        frame: SurfaceRect? = nil, membership: WindowMembership = .known(recordIDs: ["4"])) -> WindowObservation {
        let rect = frame ?? (ordinary ? fixture.rect : CoordinatedOpeningFixture.extraFrame)
        return .init(id: "\(number)/\(birth)", displayID: fixture.display, bounds: rect,
            membership: membership, confidence: .unknown,
            metadata: .init(number: number, pid: 614, launchMicroseconds: birth, element: nil, globalFrame: rect,
                frontToBack: Int(number), minimized: false, fullScreen: false, isOnscreen: true, onActiveDesktop: true,
                overviewSpaceID: "4", overviewOrdinaryRole: ordinary))
    }
    private func sample(revision: UInt64 = 5, began: Double = 10, ended: Double = 11,
                        withExtra: Bool = false) -> DesktopSnapshot {
        var rows = [window(53), window(55), window(56)]
        if withExtra { rows.append(window(93, ordinary: false)) }
        var result = fixture.snapshot(rows, request: .init(session: session, revision: revision,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false), accessibility: .partial)
        result.sampledFrom = date.addingTimeInterval(began); result.sampledTo = date.addingTimeInterval(ended)
        result.native = .init(population: .workWindows, accessibility: .partial, spaces: .observed, rows: [],
            windowLimitReached: false, beganUptime: began, endedUptime: ended, stageManagerEnabled: false, catalogComplete: true)
        return result
    }
    private func eligibleOpening() throws -> DesktopSnapshot {
        let first = CoordinatedOpeningFixture.failure(sample())
        try #require(first.isStructurallyValid)
        try #require(StageWindowEngineWitness.coordinatedOpeningCandidate(first, display: fixture.display, scope: scope,
            session: session, topology: "fixture", nativeID: 4, retained: retained, authorized: retained,
            expected: expected, clock: { (date.addingTimeInterval(11.5), 11.5) }) != nil)
        return first
    }
    private func opening(_ first: DesktopSnapshot, authorized: Set<NativeSpaceWindow>? = nil,
                         states: [NativeSpaceWindow: StageWindowState]? = nil,
                         current: @MainActor () -> Bool = { true },
                         read: @MainActor () async -> DesktopSnapshot?) async throws -> DesktopSnapshot {
        var tick = 0
        let instants = [11.5, 12.0, 15.0]
        return try await StageWindowEngineWitness.coordinatedOpeningDirectory(first, display: fixture.display, scope: scope,
            session: session, topology: "fixture", nativeID: 4, retained: retained, authorized: authorized ?? retained,
            expected: states ?? expected, current: current, read: read, clock: {
                let now = instants[min(tick, instants.count - 1)]; tick += 1
                return (date.addingTimeInterval(now), now)
            })
    }

    @Test(arguments: [false, true])
    func aKnownNonordinarySurfaceCanDisappearOrReturnWithCompleteHomeMembership(withExtra: Bool) async throws {
        let first = try eligibleOpening()
        let fresh = sample(revision: 6, began: 13, ended: 14, withExtra: withExtra)
        try #require(fresh.isStructurallyValid)
        var reads = 0
        let result = try await opening(first) { reads += 1; return fresh }
        #expect(reads == 1 && result == fresh)
        #expect(first.native?.catalogComplete == false && first.windows.count == 3)
        #expect(first.native?.catalogIssueWindows?.first?.right.state == .unknown)
    }

    @Test(arguments: ["retained", "missingFirst", "pid", "birth", "frame", "background", "missingOwner",
        "missingRole", "unknownNumber", "partialRoles", "ordinary", "unknownRole", "nilAttributes", "foreign",
        "multipleMembership", "unavailable", "knownRight", "wrongIssue", "anotherIssue", "missingFacts",
        "duplicateFacts", "missingCensus", "censusChanged"])
    func unprovenOrOtherFailuresNeverRequestAnotherDirectory(_ change: String) async throws {
        let first = CoordinatedOpeningFixture.failure(try eligibleOpening(), change: change)
        var reads = 0
        let result = try await opening(first) { reads += 1; return sample(revision: 6, began: 13, ended: 14) }
        #expect(result == first && reads == 0)
    }

    @Test(arguments: ["session", "topology", "space", "stale", "stage", "complete", "authorized",
                      "unknownMembership", "duplicateNumber", "visibleMissing", "retainedFrame"])
    func aChangedOwnerDirectoryOrRetainedRowCannotUseThisOpening(_ change: String) async throws {
        var first = try eligibleOpening()
        var authorized = retained
        switch change {
        case "session": first.sessionID = UUID()
        case "topology": first.topologyFingerprint = "other"
        case "space": first.scopes = [.init(id: "scope", displayID: fixture.display,
            records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
        case "stale": first.freshness = .stale
        case "stage": first.native = CoordinatedOpeningFixture.native(first.native!, stage: true)
        case "complete": first.native = CoordinatedOpeningFixture.native(first.native!, complete: true)
        case "authorized": authorized.insert(.init(pid: 614, birth: 3400, number: 93))
        case "unknownMembership": first.windows[0] = window(53, membership: .unknown)
        case "duplicateNumber": first.windows.append(window(53, birth: 3401))
        case "visibleMissing": first.windows.removeFirst()
        default: first.windows[0] = window(53, frame: .init(x: 25, y: 32, width: 320, height: 200))
        }
        var reads = 0
        let result = try await opening(first, authorized: authorized) { reads += 1; return sample(revision: 6, began: 13, ended: 14) }
        #expect(reads == 0 && result == first)
    }

    @Test(arguments: ["incomplete", "missing", "sameRevision", "wallBoundary", "nativeBoundary", "topology", "space",
                      "visibleMissing", "retainedFrame", "retainedBirth", "extraOrdinary", "extraMembership", "extraBirth"])
    func aFreshDirectoryMustBeCompleteLaterAndPreserveTheRetainedContext(_ change: String) async throws {
        let first = try eligibleOpening()
        var fresh = sample(revision: 6, began: 13, ended: 14, withExtra: true)
        try #require(fresh.isStructurallyValid)
        switch change {
        case "incomplete": fresh = CoordinatedOpeningFixture.failure(fresh)
        case "missing": break
        case "sameRevision": fresh.revision = 5
        case "wallBoundary": fresh.sampledFrom = date.addingTimeInterval(12)
        case "nativeBoundary": fresh.native = CoordinatedOpeningFixture.native(fresh.native!, began: 12)
        case "topology": fresh.topologyFingerprint = "other"
        case "space": fresh.scopes = [.init(id: "scope", displayID: fixture.display,
            records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
        case "visibleMissing": fresh.windows.removeFirst()
        case "retainedFrame": fresh.windows[0] = window(53, frame: .init(x: 25, y: 32, width: 320, height: 200))
        case "retainedBirth": fresh.windows[0] = window(53, birth: 3401)
        case "extraOrdinary": fresh.windows[3].metadata?.overviewOrdinaryRole = true
        case "extraMembership": fresh.windows[3] = window(93, ordinary: false, membership: .known(recordIDs: ["9"]))
        default: fresh.windows[3] = window(93, ordinary: false, birth: 3401)
        }
        var reads = 0
        await #expect(throws: StageSwitchError.self) {
            try await opening(first) { reads += 1; return change == "missing" ? nil : fresh }
        }
        #expect(reads == 1)
    }

    @Test(arguments: ["before", "during", "cancelled"])
    func theSpecificPreflightMustRemainCurrentAcrossTheOnlyAwait(_ change: String) async throws {
        let first = try eligibleOpening()
        var current = change != "before", reads = 0
        let task = Task {
            try await opening(first, current: { current }) {
                reads += 1
                if change == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
                else { current = false }
                return sample(revision: 6, began: 13, ended: 14)
            }
        }
        await #expect(throws: StageSwitchError.interrupted) { try await task.value }
        #expect(reads == (change == "before" ? 0 : 1))
    }

    @Test func missingHiddenRowsRemainUnprovedUntilTheOriginalPhysicalRead() async throws {
        _ = try eligibleOpening()
        var states = expected
        let key = NativeSpaceWindow(pid: 614, birth: 3400, number: 53)
        states[key]?.visibility = .stageSpace; states[key]?.hiddenSpaceID = 9
        var first = sample(), fresh = sample(revision: 6, began: 13, ended: 14)
        first.windows.removeFirst(); fresh.windows.removeFirst()
        first = CoordinatedOpeningFixture.failure(first)
        try #require(first.isStructurallyValid && fresh.isStructurallyValid)
        try #require(StageWindowEngineWitness.coordinatedOpeningCandidate(first, display: fixture.display, scope: scope,
            session: session, topology: "fixture", nativeID: 4, retained: retained, authorized: retained,
            expected: states, clock: { (date.addingTimeInterval(11.5), 11.5) }) != nil)
        var reads = 0
        let result = try await opening(first, states: states) { reads += 1; return fresh }
        #expect(result == fresh && reads == 1)
        #expect(!result.windows.contains { $0.metadata?.number == key.number })
        // No StageWindowSample or physical confirmation is fabricated by this metadata helper.
    }
}
