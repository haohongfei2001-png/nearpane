import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct StageHostNonordinaryRosterTests {
    private let fixture = StageHostGroupProjectionTests()
    private let key = NativeSpaceWindow(pid: 614, birth: 3400, number: 80)

    private func window(number: UInt32 = 80, pid: Int32 = 614, birth: UInt64? = 3400,
                        display: String? = nil, membership: WindowMembership = .known(recordIDs: ["4"]),
                        ordinary: Bool? = false, minimized: Bool? = false, fullScreen: Bool? = false) -> WindowObservation {
        // A small AppKit surface remains in the complete WindowServer directory.
        // Its size, visibility and position must not decide whether it is ordinary.
        let frame = SurfaceRect(x: 20, y: 20, width: 66, height: 20)
        return .init(id: "\(pid)/\(birth ?? 0)/\(number)", displayID: display ?? fixture.display,
            bounds: frame, membership: membership, confidence: .unknown,
            metadata: .init(number: number, pid: pid, launchMicroseconds: birth, element: nil,
                globalFrame: frame, frontToBack: 0, minimized: minimized, fullScreen: fullScreen,
                isOnscreen: true, onActiveDesktop: true, overviewSpaceID: "4", overviewOrdinaryRole: ordinary))
    }

    private func excludes(_ snapshot: DesktopSnapshot, retained: Bool = false, authorized: Bool = false) -> Bool {
        StageWindowEngineWitness.excludesExplicitNonordinaryCandidate(key, in: snapshot,
            display: fixture.display, current: "4", retained: retained, authorized: authorized)
    }

    @Test(arguments: ["nonstandard", "modal", "onlyMinimizedRead", "onlyFullscreenRead"])
    func anExplicitOtherRoleFromTheExactDirectoryRowCanExcludeAnExtraSurface(_ evidence: String) {
        // The reader emits the same ordinary=false row for a nonstandard subrole
        // and AXModal=true. At least one successfully read attribute distinguishes
        // either from the missing-number and duplicate-number fallbacks.
        let row = window(minimized: evidence == "onlyFullscreenRead" ? nil : false,
                         fullScreen: evidence == "onlyMinimizedRead" ? nil : false)
        #expect(excludes(fixture.snapshot([row])))
    }

    @Test(arguments: ["ordinary", "unknown", "missingNumberFallback", "duplicateNumberFallback"])
    func aReaderFallbackOrAnOrdinaryRoleStillRequiresTheOriginalHostRoleRead(_ evidence: String) {
        let row: WindowObservation
        switch evidence {
        case "ordinary": row = window(ordinary: true)
        case "unknown": row = window(ordinary: nil)
        default: row = window(ordinary: false, minimized: nil, fullScreen: nil)
        }
        #expect(!excludes(fixture.snapshot([row])))
    }

    @Test(arguments: ["owner", "birth", "number", "missingBirth", "zeroBirth", "zeroOwner",
                      "otherDisplay", "otherHome", "multipleHomes", "unknownMembership", "missingRow",
                      "duplicateRow", "reusedNumber", "missingMetadata", "incomplete", "unknownCompleteness",
                      "missingNativeEvidence"])
    func exclusionCannotBorrowRoleEvidenceFromAnotherIdentityOrScope(_ change: String) {
        var rows = [window()]
        switch change {
        case "owner": rows = [window(pid: 615)]
        case "birth": rows = [window(birth: 3401)]
        case "number": rows = [window(number: 81)]
        case "missingBirth": rows = [window(birth: nil)]
        case "zeroBirth": rows = [window(birth: 0)]
        case "zeroOwner": rows = [window(pid: 0)]
        case "otherDisplay": rows = [window(display: UUID().uuidString)]
        case "otherHome": rows = [window(membership: .known(recordIDs: ["5"]))]
        case "multipleHomes": rows = [window(membership: .known(recordIDs: ["4", "5"]))]
        case "unknownMembership": rows = [window(membership: .unknown)]
        case "missingRow": rows = []
        case "duplicateRow": rows.append(window())
        case "reusedNumber": rows.append(window(pid: 615, birth: 3401))
        case "missingMetadata": rows[0].metadata = nil
        default: break
        }
        var snapshot = fixture.snapshot(rows, complete: change != "incomplete")
        if change == "unknownCompleteness" {
            snapshot.native = .init(population: .workWindows, accessibility: .partial, spaces: .observed, rows: [],
                windowLimitReached: false, beganUptime: 0, endedUptime: 0, stageManagerEnabled: false, catalogComplete: nil)
        }
        if change == "missingNativeEvidence" { snapshot.native = nil }
        #expect(!excludes(snapshot))
    }

    @Test(arguments: ["retained", "authorized", "retainedAndAuthorized"])
    func aKnownOtherRoleNeverRemovesAnOriginalOrAuthorizedTargetFromHostChecks(_ ownership: String) {
        let snapshot = fixture.snapshot([window()])
        #expect(!excludes(snapshot, retained: ownership != "authorized", authorized: ownership != "retained"))
    }

    @Test func ordinaryAndUnknownRowsKeepTheirFreshRoleFailuresAfterExcludingAnExtraSurface() throws {
        let extra = window()
        let ordinary = window(number: 53, ordinary: true)
        let unknown = window(number: 55, ordinary: false, minimized: nil, fullScreen: nil)
        let snapshot = fixture.snapshot([ordinary, extra, unknown])
        var hostReads = Set<UInt32>()
        #expect(throws: StageSwitchError.incomplete) {
            try StageWindowEngineWitness.ordinaryRoster(snapshot.windows, on: fixture.display, current: "4") { candidate in
                if StageWindowEngineWitness.excludesExplicitNonordinaryCandidate(candidate, in: snapshot,
                    display: fixture.display, current: "4", retained: false, authorized: false) { return false }
                hostReads.insert(candidate.number)
                if candidate.number == 55 { throw StageSwitchError.incomplete }
                return true
            }
        }
        #expect(hostReads == [53, 55])
    }
}
