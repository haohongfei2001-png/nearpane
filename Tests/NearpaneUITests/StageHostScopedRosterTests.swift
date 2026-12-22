import Foundation
import NearpaneCore
import NearpaneOrdinaryWindowRuntime
import Testing
@testable import NearpaneUI

@MainActor struct StageHostScopedRosterTests {
    private let fixture = StageHostGroupProjectionTests()
    private let target = NativeSpaceWindow(pid: 614, birth: 3400, number: 80)

    private func window(number: UInt32 = 80, pid: Int32 = 614, birth: UInt64? = 3400,
                        display: String? = nil, rank: Int = 0, ordinaryHome: String? = "4",
                        membership: WindowMembership = .known(recordIDs: ["4"]),
                        visible: Bool = true, frame: SurfaceRect = .init(x: 20, y: 20, width: 300, height: 200)) -> WindowObservation {
        .init(id: "\(pid)/\(birth ?? 0)/\(number)", displayID: display ?? fixture.display, bounds: frame,
            membership: membership, confidence: .unknown,
            metadata: .init(number: number, pid: pid, launchMicroseconds: birth, element: nil,
                globalFrame: frame, frontToBack: rank, minimized: nil, fullScreen: nil,
                isOnscreen: visible, onActiveDesktop: ordinaryHome == nil ? nil : true,
                overviewSpaceID: ordinaryHome, overviewOrdinaryRole: nil))
    }

    @Test(arguments: ["unknown", "otherRole", "owner", "birth", "space", "lifetime"])
    func anOriginalGroupSelectionCanReachItsExactResolverWithoutDirectoryAXFields(_ change: String) async throws {
        let confirmed = [window(), window(number: 81, rank: 1)].map { row in
            var row = row
            row.metadata?.overviewOrdinaryRole = true
            row.metadata?.minimized = false
            return row
        }
        try #require(fixture.snapshot(confirmed, accessibility: .available).isStructurallyValid)
        let feed = CurrentDesktopWindows(read: { request in
            await self.fixture.snapshot(confirmed, request: request, accessibility: .available)
        }, sessionAvailable: { true }, fingerprint: { 0 })
        feed.observe(true)
        defer { feed.observe(false) }
        let original = try #require(await feed.readNow())
        let source = NativeSidebarDestination(session: original.sessionID, topology: original.topologyFingerprint,
            display: fixture.display, space: "4", uuid: fixture.space)
        let member = try #require(NativeSidebarMember(confirmed[0], source: source))
        let group = try #require(feed.selectionGroup(member, in: original))
        let lifetime = try #require(feed.groupLifetime(of: member.key))
        var current = original
        current.windows = [window(), window(number: 81, rank: 1)]
        switch change {
        case "otherRole":
            current.windows[0].metadata?.overviewOrdinaryRole = false
            current.windows[0].metadata?.minimized = false
        case "owner": current.windows[0] = window(pid: 615)
        case "birth": current.windows[0] = window(birth: 3401)
        case "space": current.windows[0] = window(ordinaryHome: "5", membership: .known(recordIDs: ["5"]))
        case "lifetime": feed.invalidate()
        default: break
        }
        let candidate = feed.initialGroupSelectionWindow(member, group: group.id, in: current)
        if change == "unknown" {
            #expect(member.resolve(current) == nil && feed.groupWindow(member, in: current) == nil)
            #expect(candidate?.identity == target && candidate?.lifetime == lifetime)
            let originals: Set<NativeSpaceWindow> = [target, .init(pid: 614, birth: 3400, number: 81)]
            var exactReads = Set<NativeSpaceWindow>()
            let resolved = try StageWindowEngineWitness.scopedRoster(current.windows, on: fixture.display, current: "4",
                authorized: originals, retained: [], claimed: []) { key in exactReads.insert(key); return true }
            #expect(resolved == originals && exactReads == originals)
        } else { #expect(candidate == nil) }
    }

    @Test(arguments: ["none", "stableWatch", "created", "startingWatch", "changedSource"])
    func aStableCreationWatchDoesNotDisableBoundDirectoryProof(_ phase: String) {
        let watched: NativeSpaceWindow? = phase == "none" || phase == "startingWatch" ? nil : target
        let attempted: NativeSpaceWindow? = phase == "none" ? nil : phase == "changedSource" ?
            .init(pid: target.pid, birth: target.birth, number: 81) : target
        let pending = StageWindowEngineWitness.pendingBoundArrival(observed: phase == "created",
            attempted: attempted, watched: watched)
        #expect(pending == (phase != "none" && phase != "stableWatch"))
    }

    @Test func aPrivateRequestCoversKnownSameOwnerRowsWithoutAdmittingTheBystander() throws {
        let sibling = NativeSpaceWindow(pid: 614, birth: 3400, number: 81)
        let temporary = window(number: 146606, pid: 702, birth: 1794786957628325, rank: 2, ordinaryHome: nil, membership: .unknown,
                               frame: .init(x: 516, y: 339, width: 66, height: 20))
        let first = fixture.snapshot([window(), window(number: 81, rank: 1), temporary])
        let last = fixture.snapshot([window(), window(number: 81, rank: 1)])
        try #require(first.isStructurallyValid && last.isStructurallyValid)
        let opening = StageWindowEngineWitness.boundDirectoryWindows(after: first, retained: [target], required: [target])
        let closing = StageWindowEngineWitness.boundDirectoryWindows(after: last, retained: [target], required: [target])
        #expect(opening == [target, sibling] && closing == opening)
        // An observed arrival has to acquire its own original receiver through
        // the existing full path; it cannot be added by a partial proof.
        #expect(StageWindowEngineWitness.boundDirectoryWindows(after: last, retained: [target], required: [target, sibling]) == nil)
        let reused = fixture.snapshot([window(), window(number: 81, birth: 3401, rank: 1)])
        #expect(StageWindowEngineWitness.boundDirectoryWindows(after: reused, retained: [target], required: [target]) == nil)
    }

    @Test func partialHomeEvidenceIsUsableOnlyForItsExactExplicitScope() throws {
        var sample = fixture.snapshot([window()], complete: false, accessibility: .available)
        sample.native?.boundWindows = [target]; sample.native?.boundWindowReadComplete = true
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        func catalog(_ requested: Set<NativeSpaceWindow>?) -> NativeSpaceCatalog? {
            StageWindowEngineWitness.homeCatalog(sample, display: fixture.display, space: scope.nativeSpace,
                session: sample.sessionID, topology: sample.topologyFingerprint, boundWindows: requested)
        }
        #expect(sample.isStructurallyValid && catalog([target]) != nil)
        #expect(catalog(nil) == nil)
        #expect(catalog([.init(pid: target.pid, birth: target.birth, number: 81)]) == nil)
        #expect(catalog([target, .init(pid: target.pid, birth: target.birth, number: 81)]) == nil)
        sample.native?.boundWindowReadComplete = false
        #expect(catalog([target]) == nil)
    }

    @Test func idleEnvironmentRetentionAfterAPrivateWholeStillRequiresEveryOriginal() throws {
        var previous = fixture.snapshot([window()], complete: false, accessibility: .available)
        previous.native?.boundWindows = [target]; previous.native?.boundWindowReadComplete = true
        let request = DesktopReadRequest(session: previous.sessionID, revision: previous.revision + 1,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        let next = fixture.snapshot([window()], complete: false, request: request, accessibility: .available)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let retained = StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog(next, after: previous,
            scope: scope, permissionsAvailable: true, retained: [target])
        let absent = StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog(next, after: previous,
            scope: scope, permissionsAvailable: true)
        let extra = StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog(next, after: previous,
            scope: scope, permissionsAvailable: true, retained: [target, .init(pid: 614, birth: 3400, number: 81)])
        #expect(retained && !absent && !extra)
    }

    @Test(arguments: [false, true], ["disappearance", "appearance", "ownerCensus"])
    func aGlobalRosterChangePermitsFreshOwnedObservationButNeverSuppliesWindowProof(privateReadCompleted: Bool,
        change: String) throws {
        let bystander = window(number: 81, pid: 700, birth: 3500, rank: 1)
        var previous = fixture.snapshot(change == "disappearance" ? [window(), bystander] : [window()], accessibility: .available)
        let request = DesktopReadRequest(session: previous.sessionID, revision: previous.revision + 1,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        var publication = fixture.snapshot([window()], complete: false, request: request, accessibility: .partial)
        switch change {
        case "appearance":
            // A row first seen in the closing census has no stable identity
            // pair, so the reader reports it without adding a proven window.
            publication.native?.catalogIssues = ["windowRosterChanged", "windowIdentityOrBounds:pid=700,window=81"]
        case "ownerCensus": publication.native?.catalogIssues = ["applicationOwnerCensusUnavailable"]
        default: publication.native?.catalogIssues = ["windowRosterChanged"]
        }
        if privateReadCompleted {
            // The original private D-AX-D read has finished, while the global
            // publication still describes the same independently observed home.
            previous = publication
            previous.revision += 1
            previous.native?.catalogIssues = nil
            previous.native?.boundWindows = [target]
            previous.native?.boundWindowReadComplete = true
        }
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        #expect(StageWindowEngineWitness.permitsBoundObservationEnvironment(publication, after: previous,
            scope: scope, retained: [target]))
        #expect(publication.native?.catalogComplete == false)
        #expect(publication.native?.confirmsBoundWindows([target]) == false)
        #expect(StageWindowEngineWitness.homeCatalog(publication, display: fixture.display, space: fixture.space,
            session: previous.sessionID, topology: previous.topologyFingerprint, boundWindows: [target]) == nil)
        // A cold/released Host still needs its ordinary complete enrollment.
        let feed = CurrentDesktopWindows(read: { _ in throw StageSwitchError.unavailable },
            sessionAvailable: { true }, fingerprint: { nil })
        #expect(!feed.stageEngine.permitsOwnedWindowObservation(in: publication, on: fixture.display))
    }

    @Test(arguments: ["unbound", "incompleteBaseline", "accessibility", "spacesUnavailable", "capped", "session", "home",
                      "geometry", "topology", "stale", "privatePublication"])
    func nativeEnvironmentAvailabilityCannotHideAnUnprovenOwnerOrChangedDesktop(_ change: String) throws {
        var previous = fixture.snapshot([window()], accessibility: .available)
        let request = DesktopReadRequest(session: previous.sessionID, revision: previous.revision + 1,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        var publication = fixture.snapshot([window()], complete: false, request: request,
            accessibility: change == "accessibility" ? .denied : .partial)
        publication.native?.catalogIssues = ["windowRosterChanged"]
        var scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        switch change {
        case "incompleteBaseline": previous = publication
        case "spacesUnavailable": publication.native?.spaces = .unavailable
        case "capped":
            let native = try #require(publication.native)
            publication.native = .init(population: native.population, accessibility: native.accessibility,
                spaces: native.spaces, rows: native.rows, windowLimitReached: true,
                beganUptime: native.beganUptime, endedUptime: native.endedUptime,
                stageManagerEnabled: false, catalogComplete: false)
        case "session": publication.sessionID = UUID()
        case "home": scope = .init(display: scope.display, nativeSpace: UUID())
        case "geometry":
            publication.displays = [.init(id: fixture.display, frame: .init(width: 901, height: 700),
                rotationDegrees: 0, backingScale: 1, usable: .init(width: 901, height: 700))]
        case "topology": publication.topologyFingerprint = "changed"
        case "stale": publication.sampledFrom = .distantPast; publication.sampledTo = .distantPast
        case "privatePublication":
            publication.native?.boundWindows = [target]
            publication.native?.boundWindowReadComplete = true
        default: break
        }
        #expect(!StageWindowEngineWitness.permitsBoundObservationEnvironment(publication, after: previous,
            scope: scope, retained: change == "unbound" ? [] : [target]))
    }

    @Test func unreadableUncontrolledSurfacesStayInTheDirectoryWithoutEnteringTheAXRoster() throws {
        let rows = [window(), window(number: 81, pid: 700),
                    window(number: 82, birth: nil, membership: .unknown)]
        let snapshot = fixture.snapshot(rows)
        var reads = [NativeSpaceWindow]()
        let roster = try StageWindowEngineWitness.scopedRoster(snapshot.windows, on: fixture.display, current: "4",
            authorized: [target], retained: [], claimed: []) { key in
                reads.append(key)
                guard key == target else { throw StageSwitchError.incomplete }
                return true
            }
        #expect(roster == [target] && reads == [target])
        #expect(snapshot.windows == rows)
        // The unknown same-application surface is no more entitled to a binding
        // than the other application's surface, and receives no role/signing read.
    }

    @Test(arguments: ["authorized", "retained", "claimed", "arrival"])
    func originalAuthorityAndArrivalReadsCannotBeSkippedAsOpaque(_ authority: String) throws {
        func read(_ rows: [WindowObservation], role: (NativeSpaceWindow) throws -> Bool) throws -> Set<NativeSpaceWindow> {
            try StageWindowEngineWitness.scopedRoster(rows, on: fixture.display, current: "4",
                authorized: authority == "authorized" ? [target] : [],
                retained: authority == "retained" ? [target] : [],
                claimed: authority == "claimed" ? [target] : [],
                candidate: authority == "arrival" ? target : nil, role: role)
        }
        var reads = [NativeSpaceWindow]()
        #expect(throws: StageSwitchError.incomplete) {
            try read([window(), window(number: 90)]) { key in
                reads.append(key); throw StageSwitchError.incomplete
            }
        }
        #expect(reads == [target])
        #expect(throws: StageSwitchError.incomplete) { try read([window(membership: .unknown)]) { _ in true } }
        #expect(throws: StageSwitchError.incomplete) {
            try read([window(membership: .known(recordIDs: ["4", "5"]))]) { _ in true }
        }
        for changed in [[window(pid: 615)], [window(birth: 3401)], [window(birth: nil)],
                        [window(), window()], [window(), window(pid: 615)]] {
            #expect(throws: StageSwitchError.ownership) { try read(changed) { _ in true } }
        }
        // An absent original is not invented from its authority record. Retained
        // originals still require their existing physical receiver proof later.
        #expect(try read([]) { _ in true }.isEmpty)
    }

    @Test(arguments: [false, true])
    func aNonordinaryAuthorizedOriginalExcludesItsWholeGroupWithoutRemovingSavedMembers(isSelectedTarget: Bool) throws {
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let originals = [UInt32(80), 81, 82].map { number in
            StageGroupWindow(display: scope.display, identity: .init(pid: 614, birth: 3400, number: number),
                lifetime: UUID(), nativeSpace: scope.nativeSpace)
        }
        let store = StageGroupStore(profile: nil)
        try store.observe(originals)
        try store.join(originals[2], to: originals[1])
        let saved = store.directory
        let selected = try #require(store.groups(in: scope).first { $0.members.contains { $0.windowHint == target } })
        let nonordinary = isSelectedTarget ? originals[0].identity : originals[1].identity
        let authorized = Set(originals.map(\.identity))
        let rows = originals.map { window(number: $0.identity.number) }
        let ordinary = try StageWindowEngineWitness.scopedRoster(rows, on: fixture.display, current: "4",
            authorized: authorized, retained: [], claimed: []) { $0 != nonordinary }
        let participating = store.participatingGroups(in: scope) { key in
            ordinary.contains(key) ? originals.first { $0.identity == key }?.lifetime : nil
        }
        #expect(participating.count == 1)
        #expect(participating.contains { $0.id == selected.id } == !isSelectedTarget)
        #expect(participating[0].members.count == (isSelectedTarget ? 2 : 1))
        #expect(store.directory == saved)
    }

    @Test func anAuthorizedIdentityFailureCannotBecomeANonordinaryExclusion() {
        let other = NativeSpaceWindow(pid: 614, birth: 3400, number: 81)
        for failure in [StageSwitchError.ownership, .incomplete] {
            #expect(throws: failure) {
                try StageWindowEngineWitness.scopedRoster([window(), window(number: other.number)],
                    on: fixture.display, current: "4", authorized: [target, other], retained: [], claimed: []) { key in
                        if key == other { throw failure }
                        return true
                    }
            }
        }
    }

    @Test func unmanagedLocalFocusKeepsItsExactKeyWithoutRequiringAnOrdinaryOrWritableRole() throws {
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let first = fixture.snapshot([window()])
        var last = first
        last.revision += 1
        #expect(StageWindowEngineWitness.confirmsUnmanagedLocalFocus(target, in: scope, first: first, last: last))
        #expect(first.windows[0].metadata?.overviewOrdinaryRole == nil)
        #expect(first.windows[0].metadata?.minimized == nil)
    }

    @Test(arguments: ["sameRead", "missing", "owner", "birth", "missingBirth", "duplicate", "offscreen",
                      "moved", "otherHome", "unknownMembership", "otherDisplay", "incomplete", "nativeTakeover"])
    func unmanagedFocusStillRequiresCompleteStableVisibleIdentityOnTheOriginalHome(_ change: String) throws {
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let first = fixture.snapshot([window()])
        var last = first
        last.revision += 1
        switch change {
        case "sameRead": last.revision = first.revision
        case "missing": last.windows = []
        case "owner": last.windows = [window(pid: 615)]
        case "birth": last.windows = [window(birth: 3401)]
        case "missingBirth": last.windows = [window(birth: nil)]
        case "duplicate": last.windows.append(window())
        case "offscreen": last.windows = [window(visible: false)]
        case "moved": last.windows = [window(frame: .init(x: 21, y: 20, width: 300, height: 200))]
        case "otherHome": last.windows = [window(membership: .known(recordIDs: ["5"]))]
        case "unknownMembership": last.windows = [window(membership: .unknown)]
        case "otherDisplay": last.windows = [window(display: UUID().uuidString)]
        case "incomplete": last.native = fixture.snapshot([window()], complete: false).native
        case "nativeTakeover": last.native = fixture.snapshot([window()], stage: true).native
        default: Issue.record("Unknown focus mutation")
        }
        #expect(!StageWindowEngineWitness.confirmsUnmanagedLocalFocus(target, in: scope, first: first, last: last))
    }

    private func physicalFocus(_ key: NativeSpaceWindow, number: UInt32 = 81,
                               endpoint: StageNativeFocusEndpoint? = nil) -> StageWindowPhysicalObservation {
        .init(id: .init(pid: 614, launch: 3400, number: number, element: UUID()), frame: fixture.rect,
              membership: 4, onscreen: true, minimized: false, focus: key,
              nativeFocusEndpoint: endpoint ?? .window(key))
    }

    @Test(arguments: [false, true])
    func catalogExcludedFocusUsesItsMeasuredOrdinaryHomeWithoutBecomingAGroupMember(_ remote: Bool) async throws {
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let other = StageGroupScope(display: UUID(), nativeSpace: UUID())
        var first = fixture.snapshot([window(number: 81), window(number: 82, rank: 1)])
        if remote {
            first.displays.append(.init(id: other.display.uuidString, frame: .init(x: 900, width: 900, height: 700),
                                       rotationDegrees: 0, backingScale: 1, usable: .init(width: 900, height: 700)))
            first.scopes.append(.init(id: "other", displayID: other.display.uuidString,
                                      records: [.init(id: "16", isCurrent: true, ordinaryUUID: other.nativeSpace)]))
        }
        var last = first
        last.revision += 1
        try #require(first.isStructurallyValid && last.isStructurallyValid)
        let actual = remote ? other : scope
        let home = OrdinaryDesktopIdentity(display: actual.display.uuidString, record: remote ? "16" : "4", uuid: actual.nativeSpace)
        let frame = remote ? SurfaceRect(x: 924, y: 32, width: 320, height: 200) : fixture.rect
        let result = try await StageWindowEngineWitness.unlistedFocus(target, in: scope, first: first, last: last,
            controlled: [], observations: [physicalFocus(target), physicalFocus(target, number: 82)]) { key, homes in
            #expect(key == target && homes.contains(home))
            return .init(window: key, home: home, frame: frame)
        }
        #expect(result == actual)
        #expect(first.windows == last.windows && last.windows.allSatisfy { $0.metadata?.number != target.number })
    }

    @Test func readOnlyFocusMayCrossDisplaysOrExtendOffscreenWhileStillIntersectingItsProvenHome() async throws {
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let other = StageGroupScope(display: UUID(), nativeSpace: UUID())
        var first = fixture.snapshot([window(number: 81)])
        first.displays.append(.init(id: other.display.uuidString, frame: .init(x: 900, width: 900, height: 700),
                                   rotationDegrees: 0, backingScale: 1, usable: .init(width: 900, height: 700)))
        first.scopes.append(.init(id: "other", displayID: other.display.uuidString,
                                  records: [.init(id: "16", isCurrent: true, ordinaryUUID: other.nativeSpace)]))
        var last = first
        last.revision += 1
        let home = OrdinaryDesktopIdentity(display: fixture.display, record: "4", uuid: fixture.space)
        func read(_ frame: SurfaceRect) async throws -> StageGroupScope {
            try await StageWindowEngineWitness.unlistedFocus(target, in: scope, first: first, last: last,
                controlled: [], observations: [physicalFocus(target)]) { key, _ in
                .init(window: key, home: home, frame: frame)
            }
        }
        #expect(try await read(.init(x: 800, y: 20, width: 320, height: 200)) == scope)
        #expect(try await read(.init(x: -100, y: 20, width: 320, height: 200)) == scope)
        await #expect(throws: StageSwitchError.incomplete) {
            try await read(.init(x: 900, y: 20, width: 320, height: 200))
        }
        await #expect(throws: StageSwitchError.incomplete) {
            try await read(.init(x: 1900, y: 20, width: 320, height: 200))
        }
    }

    @Test(arguments: ["authority", "openingRow", "conflictingRow", "focus", "endpoint", "incomplete",
                      "nativeTakeover", "topology", "physicalOwner", "physicalBirth", "home", "frame"])
    func unlistedFocusCannotOverrideAuthorityCatalogContradictionsOrPhysicalIdentity(_ change: String) async throws {
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        var first = fixture.snapshot([window(number: 81)])
        var last = first
        last.revision += 1
        var controlled = Set<NativeSpaceWindow>(), reads = [physicalFocus(target)]
        var measured = target, frame = fixture.rect
        var home = OrdinaryDesktopIdentity(display: fixture.display, record: "4", uuid: fixture.space)
        switch change {
        case "authority": controlled.insert(target)
        case "openingRow": first.windows.append(window())
        case "conflictingRow": last.windows.append(window(pid: 615))
        case "focus": reads.append(physicalFocus(.init(pid: 615, birth: 3400, number: 80), number: 82))
        case "endpoint": reads = [physicalFocus(target, endpoint: .window(.init(pid: 614, birth: 3401, number: 80)))]
        case "incomplete": last.native = fixture.snapshot([], complete: false).native
        case "nativeTakeover": last.native = fixture.snapshot([], stage: true).native
        case "topology": last.topologyFingerprint = "changed"
        case "physicalOwner": measured = .init(pid: 615, birth: 3400, number: 80)
        case "physicalBirth": measured = .init(pid: 614, birth: 3401, number: 80)
        case "home": home = .init(display: fixture.display, record: "5", uuid: fixture.space)
        case "frame": frame = .init(x: 1000, y: 20, width: 320, height: 200)
        default: Issue.record("Unknown unlisted focus mutation")
        }
        await #expect(throws: StageSwitchError.incomplete) {
            try await StageWindowEngineWitness.unlistedFocus(target, in: scope, first: first, last: last,
                controlled: controlled, observations: reads) { _, _ in
                .init(window: measured, home: home, frame: frame)
            }
        }
    }
}
