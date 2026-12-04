import Foundation
import NearpaneCore
import NearpaneOrdinaryWindowRuntime
import Testing
@testable import NearpaneUI

@MainActor struct StageHostScopedRosterTests {
    private let fixture = StageHostGroupProjectionTests()
    private let target = NativeSpaceWindow(pid: 614, birth: 3400, number: 80)

    private func window(number: UInt32 = 80, pid: Int32 = 614, birth: UInt64? = 3400,
                        display: String? = nil, rank: Int = 0,
                        membership: WindowMembership = .known(recordIDs: ["4"]),
                        visible: Bool = true, frame: SurfaceRect = .init(x: 20, y: 20, width: 300, height: 200)) -> WindowObservation {
        .init(id: "\(pid)/\(birth ?? 0)/\(number)", displayID: display ?? fixture.display, bounds: frame,
            membership: membership, confidence: .unknown,
            metadata: .init(number: number, pid: pid, launchMicroseconds: birth, element: nil,
                globalFrame: frame, frontToBack: rank, minimized: nil, fullScreen: nil,
                isOnscreen: visible, onActiveDesktop: true, overviewSpaceID: "4", overviewOrdinaryRole: nil))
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
