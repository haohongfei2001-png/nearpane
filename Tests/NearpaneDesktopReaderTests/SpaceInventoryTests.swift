import Foundation
import CoreGraphics
import Testing
import NearpaneCore
import WindowGeometryCore
@testable import NearpaneDesktopReader

struct SpaceInventoryTests {
    @Test func rosterRequiresOrderingIndependentlyOfSpaceMembership() {
        func shown(active: Bool = false, ordered: Bool = false, member: Bool = true,
                   onDisplay: Bool = true, unhidden: Bool = true,
                   ax: Bool = false, role: OverviewWindowRole? = nil, staged: Bool = false) -> Bool {
            Reader.presentedInOverview(publiclyVisible: active, orderedAcrossSpaces: ordered,
                currentMember: member, onDisplay: onDisplay, ownerUnhidden: unhidden, readsAX: ax, role: role, drawnInStage: staged)
        }
        let ordinary = OverviewWindowRole(ordinary: true, minimized: false, fullscreen: false)
        #expect(shown(active: true))
        #expect(!shown(ordered: true)) // all-Spaces ordering does not attest a non-minimized document
        #expect(!shown(ordered: true, staged: true))
        #expect(shown(ordered: true, ax: true, role: ordinary))
        #expect(shown(ax: true, role: ordinary, staged: true))
        #expect(!shown(staged: true))
        #expect(!shown(member: false, ax: true, role: ordinary, staged: true))
        #expect(!shown())  // An ordered-out window still has its old Space membership.
        #expect(!shown(ax: true, role: ordinary))
        #expect(!shown(ordered: true, member: false))
        #expect(!shown(active: true, onDisplay: false))
        #expect(!shown(active: true, unhidden: false))
        #expect(!shown(active: true, ax: true, role: nil))
        for ineligible in [OverviewWindowRole(ordinary: true, minimized: true, fullscreen: false),
                           .init(ordinary: false, minimized: false, fullscreen: false),
                           .init(ordinary: true, minimized: nil, fullscreen: false),
                           .init(ordinary: true, minimized: false, fullscreen: true)] {
            #expect(!shown(active: true, ordered: true, ax: true, role: ineligible))
            #expect(!shown(active: true, ordered: true, role: ineligible))
        }
    }

    @Test func stableStageStripCGDoesNotReplaceTheLogicalWindowFrame() {
        // Both rectangles were stable across four samples of the same owned window on 26A428.
        let strip = Rect(1302, 756, 152, 141), owned = Rect(465, 388, 540, 213)
        let staged = Reader.catalogGeometry(firstLogical: owned, lastLogical: owned, firstCG: strip, lastCG: strip,
                                             stageDefinitelyOff: false)
        #expect(staged.logical == owned && !staged.usualPresentation)
        let visible = Reader.catalogGeometry(firstLogical: owned, lastLogical: owned, firstCG: owned, lastCG: owned,
                                              stageDefinitelyOff: false)
        #expect(visible.logical == owned && visible.usualPresentation)
        let unsupported = Reader.catalogGeometry(firstLogical: nil, lastLogical: nil, firstCG: strip, lastCG: strip,
                                                  stageDefinitelyOff: false)
        #expect(unsupported.logical == nil && !unsupported.usualPresentation)
        let changing = Reader.catalogGeometry(firstLogical: owned, lastLogical: strip, firstCG: strip, lastCG: strip,
                                               stageDefinitelyOff: true)
        #expect(changing.logical == nil && !changing.usualPresentation)
        let ordinary = Reader.catalogGeometry(firstLogical: nil, lastLogical: nil, firstCG: owned, lastCG: owned,
                                               stageDefinitelyOff: true)
        #expect(ordinary.usualPresentation)
    }
    @Test func windowDisplayNeedsStableOwnershipAcrossSamplesAndUnambiguousTies() throws {
        let left = Rect(0, 0, 800, 600), right = Rect(800, 0, 800, 600)
        let geometry = try DesktopGeometry(displays: [
            .init(displayID: "left", appKitFrame: left, cgBounds: left, backingScale: 2, rotation: .zero),
            .init(displayID: "right", appKitFrame: right, cgBounds: right, backingScale: 1, rotation: .zero)
        ], primaryID: "left")
        let a = try geometry.slices(of: Rect(100, 40, 400, 320))
        let b = try geometry.slices(of: Rect(1100, 40, 400, 320))
        let split = try geometry.slices(of: Rect(600, 40, 400, 320))
        #expect(Reader.overviewDisplay(before: a, after: b, memberDisplays: ["right"]) == nil)
        #expect(Reader.overviewDisplay(before: b, after: b, memberDisplays: []) == "right")
        #expect(Reader.overviewDisplay(before: split, after: split, memberDisplays: []) == nil)
        #expect(Reader.overviewDisplay(before: split, after: split, memberDisplays: ["right"]) == "right")
        #expect(Reader.overviewDisplay(before: [], after: [], memberDisplays: ["left","right"]) == nil)
        #expect(Reader.overviewDisplay(before: [], after: [], memberDisplays: ["right"]) == "right")
    }

    let id = "12000000-0000-0000-0000-000000000001"
    var displays: [DisplayObservation] { [.init(id: id, frame: .init(width: 800, height: 1280), rotationDegrees: 90, backingScale: 2)] }
    func scope(_ records: [Any], current: Any = 5) -> [[String: Any]] {
        [["Display Identifier": id, "Current Space": ["id64": current], "Spaces": records]]
    }
    let records: [[String: Any]] = [["id64": 5, "type": 0], ["id64": 9, "type": 4]]

    @Test func ordinaryCandidatesPreserveDisplayAndUnfilteredRecordOrder() throws {
        let raw = records + [["id64": 12, "type": 91], ["id64": 8, "type": 0]]
        let inventory = try #require(SpaceInventory(scope(raw), displays: displays))
        #expect(inventory.ordinaryRecordsByDisplay == [id: ["5", "8"]])
        #expect(inventory.scopes[0].records.map(\.id) == ["5", "9", "12", "8"])
    }

    @Test func onlyValidatedOrdinaryUUIDsCanIdentifyARecordAcrossVisits() throws {
        let uuid = UUID()
        let inventory = try #require(SpaceInventory(scope([
            ["id64": 5, "type": 0, "uuid": uuid.uuidString],
            ["id64": 6, "type": 4, "uuid": UUID().uuidString],
            ["id64": 7, "type": 0, "uuid": "unavailable"]
        ]), displays: displays))
        #expect(inventory.scopes[0].records.map(\.ordinaryUUID) == [uuid, nil, nil])
    }

    @Test func absentAppKitNumberNeedsBothSpaceDirectionsAndExactSurfaceOwner() throws {
        let raw = [5, 8, 9].map { ["id64": $0, "type": 0, "uuid": UUID().uuidString] as [String:Any] }
        let inventory = try #require(SpaceInventory(scope(raw), displays: displays))
        func run(forward: [UInt64:[NSNumber]], reverse: [Any]? = [8], describedNumber: UInt32 = 42, pid: Int32 = 12)
            -> (rows: [[String:Any]], complete: Bool) {
            Reader.backgroundRows(in: inventory, known: [11], members: { forward[$0] }, reverse: { _ in reverse },
                                  metadata: { _ in [kCGWindowNumber as String:describedNumber,kCGWindowOwnerPID as String:pid] })
        }
        let members: [UInt64:[NSNumber]] = [8:[11,42],9:[]]
        let good = run(forward:members)
        #expect(good.complete && good.rows.count == 1)
        #expect(good.rows[0][kCGWindowOwnerPID as String] as? Int32 == 12)
        for result in [run(forward:members,reverse:[9]),run(forward:members,reverse:[8,9]),
                       run(forward:members,reverse:nil),run(forward:members,describedNumber:77),run(forward:members,pid:0)] {
            #expect(result.rows.isEmpty && !result.complete)
        }
        let partial = run(forward: [8:[42]])
        #expect(!partial.complete && partial.rows.count == 1)
        #expect(run(forward:[8:[],9:[]]).complete)
    }

    @Test func membershipKeepsMultipleIDsAndEmptyOrInvalidIsUnknown() throws {
        let inventory = try #require(SpaceInventory(scope(records), displays: displays))
        #expect(inventory.membership([9,5]) == .known(recordIDs: ["5","9"]))
        for value: Any in [[], [5,5], [11], [true], ["5"], [5.1], [-1]] {
            #expect(inventory.membership(value) == .unknown)
        }
        #expect(inventory.scopes[0].records.map(\.isCurrent) == [true,false])
    }
    @Test func hiddenCatalogueExclusionNeedsBothDirectionsOutsideEveryManagedSpace() throws {
        let inventory = try #require(SpaceInventory(scope(records), displays: displays))
        func read(_ raw: Any?, reverse: [Any]? = [42]) -> [String]? {
            inventory.nonManagedMembership(window: 42, raw: raw, occupants: { _ in reverse })
        }
        #expect(read([11]) == ["11"])
        #expect(read([12,11]) == ["11","12"])
        for raw: Any in [[], [5], [5,11], [11,11], [true], ["11"], [11.1], [-1], [0]] {
            #expect(read(raw) == nil)
        }
        for reverse: [Any]? in [nil, [], [41], [42,42], [true], ["42"], [42.0], [42,0]] {
            #expect(read([11], reverse: reverse) == nil)
        }
        // Missing ordinary membership by itself remains unknown.
        #expect(inventory.membership([11]) == .unknown)
    }
    @Test func boundarySharesOnlyValidatedOccupantsAndResamplesOnNextBoundary() throws {
        let inventory = try #require(SpaceInventory(scope(records), displays: displays))
        var managedReads: [UInt32: Int] = [:], inclusiveReads: [UInt32: Int] = [:]
        var occupantReads: [UInt64: Int] = [:]
        var forward: [UInt64: [Any]] = [11: [42, 43], 12: [45, 45]]
        func collect() -> SpaceBoundary {
            SpaceBoundary.collect(inventory: inventory, windowIDs: [41, 42, 43, 44, 45, 46, 47, 42],
                managed: { window in
                    managedReads[window, default: 0] += 1
                    return window == 41 ? [5] : nil
                }, inclusive: { window in
                    inclusiveReads[window, default: 0] += 1
                    switch window {
                    case 42, 43, 44: return [11]
                    case 45, 46: return [12]
                    case 47: return []
                    default: return nil
                    }
                }, occupants: { space in
                    occupantReads[space, default: 0] += 1
                    return forward[space]
                })
        }
        let opening = collect()
        #expect(opening.membership[41] == .known(recordIDs: ["5"]))
        #expect(opening.nonManaged == [42: ["11"], 43: ["11"]])
        #expect(opening.unplaced == [47])
        #expect(occupantReads == [11: 1, 12: 1])
        #expect(managedReads.count == 7 && managedReads.values.allSatisfy { $0 == 1 })
        #expect(inclusiveReads.count == 6 && inclusiveReads[41] == nil)
        #expect(inclusiveReads.values.allSatisfy { $0 == 1 })

        // No validated or rejected roster may survive this boundary.
        forward = [11: [43, 44], 12: [45, 46]]
        let closing = collect()
        #expect(closing.nonManaged == [43: ["11"], 44: ["11"], 45: ["12"], 46: ["12"]])
        #expect(occupantReads == [11: 2, 12: 2])
        #expect(managedReads.values.allSatisfy { $0 == 2 })
        #expect(inclusiveReads.values.allSatisfy { $0 == 2 })
        #expect(!opening.excludesNonManagedWindow(42, through: closing,
            firstOnscreen: false, lastOnscreen: false, active: false))
        #expect(opening.excludesNonManagedWindow(43, through: closing,
            firstOnscreen: false, lastOnscreen: false, active: false))
        #expect(!opening.excludesNonManagedWindow(45, through: closing,
            firstOnscreen: false, lastOnscreen: false, active: false))
    }

    @Test func hiddenCatalogueExclusionCannotHideVisibleChangingOrUnmeasuredRows() throws {
        let inventory = try #require(SpaceInventory(scope(records), displays: displays))
        let first = SpaceBoundary(inventory: inventory, membership: [42: .unknown], nonManaged: [42:["11"]])
        func excluded(_ last: SpaceBoundary?, before: Bool? = false, after: Bool? = false, active: Bool? = false) -> Bool {
            first.excludesNonManagedWindow(42, through: last, firstOnscreen: before, lastOnscreen: after, active: active)
        }
        #expect(excluded(first))
        #expect(!excluded(first, before: true) && !excluded(first, after: true) && !excluded(first, active: true))
        #expect(!excluded(first, before: nil) && !excluded(first, after: nil) && !excluded(nil))
        #expect(!excluded(first, active: nil))
        // Keep the local function's Bool outside #expect: Swift 6.3's macro
        // expansion can discard its result when the argument uses .init.
        let missingMembership = excluded(.init(inventory: inventory, membership: [42:.unknown]))
        let changedMembership = excluded(.init(inventory: inventory, membership: [42:.unknown], nonManaged: [42:["12"]]))
        let managedMembership = excluded(.init(inventory: inventory, membership: [42:.known(recordIDs:["5"])], nonManaged: [42:["11"]]))
        let missingInventory = excluded(.init(inventory: nil, membership: [42:.unknown], nonManaged: [42:["11"]]))
        #expect(!missingMembership)
        #expect(!changedMembership)
        #expect(!managedMembership)
        #expect(!missingInventory)
    }
    @Test func unplacedSurfaceNeedsTwoEmptyInclusiveReadsAndCompleteNegativeOrdering() throws {
        let inventory = try #require(SpaceInventory(scope(records), displays: displays))
        let first = SpaceBoundary(inventory: inventory, membership: [42: .unknown], unplaced: [42])
        func excluded(_ last: SpaceBoundary? = nil, reported: Bool? = nil,
                      cg: Set<UInt32>? = [], active: Set<UInt32>? = [], ordered: Set<UInt32>? = []) -> Bool {
            first.excludesUnplacedSurface(42, through: last ?? first,
                firstReportedOnscreen: reported, lastReportedOnscreen: nil,
                firstOnscreen: cg, lastOnscreen: [], firstActive: active, lastActive: [],
                firstOrdered: ordered, lastOrdered: [])
        }
        // A missing optional IsOnscreen key is not false. The complete, separate
        // CG enumeration supplies the negative evidence instead.
        #expect(excluded())
        #expect(!excluded(reported: true))
        for result in [excluded(cg: nil), excluded(active: nil), excluded(ordered: nil),
                       excluded(cg: [42]), excluded(active: [42]), excluded(ordered: [42])] { #expect(!result) }
        let missingUnplacedEvidence = excluded(.init(inventory: inventory, membership: [42: .unknown]))
        let managedMembership = excluded(.init(inventory: inventory, membership: [42: .known(recordIDs: ["5"])], unplaced: [42]))
        let nonManagedMembership = excluded(.init(inventory: inventory, membership: [42: .unknown], nonManaged: [42: ["11"]]))
        let missingInventory = excluded(.init(inventory: nil, membership: [42: .unknown], unplaced: [42]))
        #expect(!missingUnplacedEvidence)
        #expect(!managedMembership)
        #expect(!nonManagedMembership)
        #expect(!missingInventory)
    }
    @Test(arguments: ["stable", "missingOriginal", "reusedOriginal", "newWorkWindow", "unknownAttachment",
                      "newHiddenWindow", "missingEmptyProof", "visibleAuxiliary", "orderedAuxiliary",
                      "missingOnscreen", "changedCensus", "ambiguousRaw"])
    @MainActor func aPrivateOwnerReadExcludesOnlyPositivelyUnplacedAuxiliarySurfaces(_ change: String) throws {
        let inventory = try #require(SpaceInventory(scope(records), displays: displays))
        let originals = [NativeSpaceWindow(pid: 41, birth: 1, number: 86),
                         .init(pid: 41, birth: 1, number: 156), .init(pid: 42, birth: 2, number: 211)]
        func surface(_ number: UInt32, pid: Int32 = 41, birth: UInt64 = 1, shown: Bool? = nil) -> CGWindowMetadata {
            .init(process: .init(pid: pid, launchEpochMicroseconds: birth), windowID: number, title: nil,
                  frame: Rect(10, 10, 100, 100), isOnscreen: shown, frontToBackIndex: 0)
        }
        var first = Reader.List()
        first.windows = [surface(86, shown: true), surface(156), surface(211, pid: 42, birth: 2), surface(157)]
        first.boundScopeComplete = true
        first.observedOnscreen = [86]
        first.observedAcrossSpaces = [86]
        var second = first
        var openingMembership: [UInt32: WindowMembership] = [86: .known(recordIDs: ["5"]), 156: .unknown, 211: .unknown, 157: .unknown]
        var closingMembership = openingMembership
        let firstUnplaced: Set<UInt32> = [157]
        var lastUnplaced = firstUnplaced
        var firstHidden: [UInt32: [String]] = [156: ["20"], 211: ["21"]], lastHidden = firstHidden
        switch change {
        case "missingOriginal": first.windows.remove(at: 1); second.windows.remove(at: 1)
        case "reusedOriginal": first.windows[0] = surface(86, birth: 3, shown: true); second.windows[0] = first.windows[0]
        case "newWorkWindow", "unknownAttachment", "newHiddenWindow":
            first.windows.append(surface(158)); second.windows.append(surface(158))
            let membership: WindowMembership = change == "newWorkWindow" ? .known(recordIDs: ["5"]) : .unknown
            openingMembership[158] = membership; closingMembership[158] = membership
            if change == "newHiddenWindow" { firstHidden[158] = ["22"]; lastHidden[158] = ["22"] }
        case "missingEmptyProof": lastUnplaced.remove(157)
        case "visibleAuxiliary": second.windows[3] = surface(157, shown: true)
        case "orderedAuxiliary": second.observedAcrossSpaces = [86, 157]
        case "missingOnscreen": second.observedOnscreen = nil
        case "changedCensus": second.windows.append(surface(158))
        case "ambiguousRaw": first.boundScopeComplete = false
        default: break
        }
        let opening = SpaceBoundary(inventory: inventory, membership: openingMembership, nonManaged: firstHidden, unplaced: firstUnplaced)
        let closing = SpaceBoundary(inventory: inventory, membership: closingMembership, nonManaged: lastHidden, unplaced: lastUnplaced)
        let confirmed = Reader.confirmsBoundWindowRead(originals, first: first, second: second,
            firstBoundary: opening, lastBoundary: closing, firstActive: [86], lastActive: [86])
        #expect(confirmed == (change == "stable"))
        // Stable covers the actual raw menu/backing-surface issue while retaining
        // both original hidden windows. None of the extra real/unknown windows is
        // made harmless merely by belonging to the same application.
    }

    @Test func orderingEvidenceNeverConvertsMissingMalformedOrDuplicateNumbersToAbsence() {
        #expect(Reader.windowNumberSet([]) == [])
        #expect(Reader.windowNumberSet([53, 55, 56]) == [53, 55, 56])
        for raw: [NSNumber]? in [nil, [0], [-1], [53, 53], [NSNumber(value: true)],
                                 [NSNumber(value: 1.25)], [NSNumber(value: UInt64(UInt32.max) + 1)]] {
            #expect(Reader.windowNumberSet(raw) == nil)
        }
    }
    @Test func unknownDisplayMalformedCurrentAndReusedIDsRejectInventory() {
        #expect(SpaceInventory(scope(records, current: 7), displays: displays) == nil)
        #expect(SpaceInventory(scope(records + [records[0]]), displays: displays) == nil)
        #expect(SpaceInventory(scope(records), displays: []) == nil)
        #expect(SpaceInventory(scope(records) + scope(records), displays: displays) == nil)
        #expect(SpaceInventory(scope([["id64": true, "type": 0]]), displays: displays) == nil)
    }
}

extension SpaceInventoryTests {
    @Test func currentSpaceNeedsAnIndependentWitnessAndExactOrderedMembership() throws {
        let d = displays[0], inventory = try #require(SpaceInventory(scope(records), displays: displays))
        let frame = SurfaceRect(x: 20, y: 30, width: 80, height: 80)
        let a = ActiveSpaceAnchor(number: 6, displayID: id, globalFrame: frame)
        let window = CGWindowMetadata(process: .init(pid: 205, launchEpochMicroseconds: 47), windowID: 6,
                                      title: nil, frame: frame.geometry)
        func rows(_ members: WindowMembership, _ witnesses: [ActiveSpaceAnchor], parent: Int32 = 205,
                  complete: Bool = true, screens: [DisplayObservation]? = nil, independent: Bool = true) -> [ObservedSpaceRow] {
            SpaceBoundary(inventory: inventory, membership: [6: members]).confirmedRows(displays: screens ?? [d],
                separateSpaces: independent, complete: complete, candidates: witnesses, windows: [window], parent: parent)
        }
        let known = WindowMembership.known(recordIDs: ["5"])
        #expect(rows(known, [a]).map(\.recordID) == ["5"])
        #expect(rows(known, []).isEmpty && rows(.unknown, [a]).isEmpty)
        #expect(rows(.known(recordIDs: ["5","9"]), [a]).isEmpty)
        #expect(rows(.known(recordIDs: ["9"]), [a]).isEmpty)
        #expect(rows(known, [a], parent: 206).isEmpty && rows(known, [a], complete: false).isEmpty)
        #expect(rows(known, [a], screens: [d,d], independent: false).isEmpty)
        let rebuilt = ActiveSpaceAnchor(number: 7, displayID: id, globalFrame: frame)
        let moved = ActiveSpaceAnchor(number: 6, displayID: id, globalFrame: .init(x: 30, y: 30, width: 80, height: 80))
        #expect(rows(known, [rebuilt, moved]).isEmpty)
        let foreign = ActiveSpaceAnchor(number: 6, displayID: id, globalFrame: frame, witness: .appKitActiveList)
        #expect(rows(known, [foreign], parent: 206).count == 1 && rows(known, [foreign]).isEmpty)
    }
}
