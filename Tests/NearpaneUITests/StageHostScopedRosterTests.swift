import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct StageHostScopedRosterTests {
    private let fixture = StageHostGroupProjectionTests()
    private let target = NativeSpaceWindow(pid: 614, birth: 3400, number: 80)

    private func window(number: UInt32 = 80, pid: Int32 = 614, birth: UInt64? = 3400,
                        display: String? = nil,
                        membership: WindowMembership = .known(recordIDs: ["4"]),
                        visible: Bool = true, frame: SurfaceRect = .init(x: 20, y: 20, width: 300, height: 200)) -> WindowObservation {
        .init(id: "\(pid)/\(birth ?? 0)/\(number)", displayID: display ?? fixture.display, bounds: frame,
            membership: membership, confidence: .unknown,
            metadata: .init(number: number, pid: pid, launchMicroseconds: birth, element: nil,
                globalFrame: frame, frontToBack: 0, minimized: nil, fullScreen: nil,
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
}
