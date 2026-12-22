import Foundation
@testable import NearpaneCore
import Testing
@testable import NearpaneUI

struct IndependentStageAcceptanceScopeTests {
    private let first = StageGroupScope(display: UUID(), nativeSpace: UUID())
    private let second = StageGroupScope(display: UUID(), nativeSpace: UUID())

    @MainActor @Test func wallpaperProbeUsesOnlyVerifiedGapsAroundTheRealSmallScreenLayout() {
        for origin in [CGPoint.zero, CGPoint(x: -1024, y: -240)] {
            let display = CGRect(origin: origin, size: CGSize(width: 1024, height: 768))
            let active = CGRect(x: origin.x, y: origin.y + 31, width: 776, height: 678)
            for gap in [CGRect(x: 776, y: 31, width: 6, height: 678),
                        CGRect(x: 32, y: 710, width: 72, height: 40), .zero] {
                let blank = gap.offsetBy(dx: origin.x, dy: origin.y)
                let result = IndependentStageAcceptance.blankDesktopPoint(beside: active, on: display) { point in
                    #expect(display.contains(point) && !active.contains(point))
                    return blank.contains(point)
                }
                if blank.isEmpty { #expect(result == nil) }
                else { #expect(result.map { blank.contains($0) } == true) }
            }
        }
    }

    @MainActor @Test func externalButtonDiscoveryDoesNotBindASelectionToTheEarlierOwnershipPeriod() throws {
        let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
        let beforeDiscovery = navigation.generation, oldEpoch = navigation.ownershipEpoch
        // Discovery has not clicked yet. A completed native handoff and return
        // must not poison the next genuine user action.
        navigation.setDispatchAvailable(false)
        navigation.setDispatchAvailable(true)
        let token = try #require(navigation.submit(stage: true, needsInitialObservation: true,
            holdsObserverAdmissionUntilCompletion: true) { _ in })
        let admitted = try #require(IndependentStageAcceptance.acceptedR4Input(navigation, after: beforeDiscovery))
        #expect(admitted.job == token && admitted.epoch == navigation.ownershipEpoch && admitted.epoch != oldEpoch)
        #expect(IndependentStageAcceptance.acceptedR4Input(navigation, after: token) == nil)
        // A system takeover after the actual click still revokes that input,
        // even if the desktop has returned before the helper acknowledgement.
        navigation.setDispatchAvailable(false)
        navigation.setDispatchAvailable(true)
        #expect(IndependentStageAcceptance.acceptedR4Input(navigation, after: beforeDiscovery) == nil)
    }

    @MainActor @Test func anUnrelatedRequestCannotBorrowTheLastAcceptedR4Selection() throws {
        let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
        let previous = navigation.generation
        _ = try #require(navigation.submit(stage: true, needsInitialObservation: true,
            holdsObserverAdmissionUntilCompletion: true) { _ in })
        _ = try #require(navigation.submit(selection: false) { _ in })
        #expect(IndependentStageAcceptance.acceptedR4Input(navigation, after: previous) == nil)
        navigation.setDispatchAvailable(false)
    }

    @MainActor @Test func productionTimingRetainsExistingDurationsWithoutWindowContents() throws {
        let fields: [String: Any] = ["sequence": UInt64(7), "durationMS": 31.2, "physicalWindowsMS": 8.4,
            "boundDirectory": true, "windowTitle": "private", "openingRosterMetrics": ["title": "private"],
            "pid": 123, "unrelated": 99]
        let result = try #require(IndependentStageTrace.acceptanceTiming("witness-read-completed", fields: fields))
        #expect(Set(result.keys) == ["sequence", "durationMS", "physicalWindowsMS", "boundDirectory"])
        #expect(result["durationMS"] as? Double == 31.2 && result["boundDirectory"] as? Bool == true)
        #expect(IndependentStageTrace.acceptanceTiming("arbitrary", fields: fields) == nil)
    }

    @MainActor @Test func productionFailureReceiptKeepsOnlyBoundedKnownScalars() throws {
        let fields: [String: Any] = ["step": "physical-read", "window": UInt32(52), "reason": String(repeating: "x", count: 300),
            "windowTitle": "private title", "rosterSnapshot": ["windows": ["private title"]],
            "guardRejection": ["reason": "permission", "ordinary": ["reason": "availability", "availability": ["reason": "current"]]],
            "source": ["function": "beginHeldRefresh(feed:)", "line": UInt(1900), "file": "/private/source.swift"]]
        let row = try #require(IndependentStageTrace.acceptanceRejection("witness-read-rejected", fields: fields))
        #expect(row["rejection"] as? Bool == true && row["step"] as? String == "physical-read")
        #expect(row["guardReason"] as? String == "permission" && row["ordinaryAvailabilityReason"] as? String == "current")
        #expect((row["reason"] as? String)?.count == 256)
        #expect(row["windowTitle"] == nil && row["rosterSnapshot"] == nil && row["source"] == nil)
        #expect(row.values.allSatisfy { $0 is String || $0 is Bool || $0 is NSNumber })
        #expect(IndependentStageTrace.acceptanceRejection("witness-read-completed", fields: fields) == nil)
        #expect(IndependentStageTrace.acceptanceRejection("arbitrary-failure", fields: fields) == nil)
        let preparation = try #require(IndependentStageTrace.acceptanceRejection("group-choice-activation-error", fields: [
            "step": "current-intent", "reason": StageSwitchError.busy.localizedDescription,
            "errorType": "NearpaneCore.StageSwitchError",
            "guardRejection": ["reason": "environment", "availability": ["reason": "management/native-catalog"]]]))
        #expect(preparation["step"] as? String == "current-intent")
        #expect(preparation["guardReason"] as? String == "environment")
        #expect(preparation["availabilityReason"] as? String == "management/native-catalog")
    }

    @MainActor @Test func productionRoleFailureKeepsItsOriginalCandidateAndBothCodeTypes() throws {
        let codes: [Any] = ["ownership", Int32(-25204), String(repeating: "x", count: 300)]
        for code in codes {
            let fields: [String: Any] = ["step": "opening-roster", "pid": Int32(0), "window": UInt32(0),
                "rosterRejection": ["reason": "role-read-error", "errorCode": code,
                    "pid": Int32(59742), "window": UInt32(203), "rows": [["title": "private"]]]]
            let row = try #require(IndependentStageTrace.acceptanceRejection("witness-read-rejected", fields: fields))
            #expect(row["pid"] as? Int32 == 0 && row["window"] as? UInt32 == 0)
            #expect(row["rosterPID"] as? Int32 == 59742 && row["rosterWindow"] as? UInt32 == 203)
            #expect(row["rosterReason"] as? String == "role-read-error")
            if let text = code as? String {
                #expect(row["rosterErrorCode"] as? String == String(text.prefix(256)))
            } else {
                #expect(row["rosterErrorCode"] as? Int32 == -25204)
            }
            #expect(row["rosterRejection"] == nil && row["rows"] == nil && row["title"] == nil)
            #expect(IndependentStageTrace.acceptanceRejection("witness-read-completed", fields: fields) == nil)
        }
    }

    private func row(_ scope: StageGroupScope, home: UInt64, type: Int = 0) -> [String: Any] {
        let current: [String: Any] = ["id64": home, "type": type, "uuid": scope.nativeSpace.uuidString]
        return ["Display Identifier": scope.display.uuidString, "Current Space": current,
                "Spaces": [current, ["id64": home + 100, "type": 3, "uuid": UUID().uuidString]]]
    }

    @MainActor @Test func originalFixtureHomeSelectsItsDisplayRegardlessOfInventoryOrder() {
        let a = row(first, home: 4), b = row(second, home: 8705)
        for inventory in [[a, b], [b, a]] {
            #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: inventory) == first)
            #expect(IndependentStageAcceptance.fixtureScope(home: 8705, inventory: inventory) == second)
            #expect(IndependentStageAcceptance.originalOrdinaryHome(inventory, scope: second, home: 8705))
            #expect(IndependentStageAcceptance.splitDesktop(inventory, display: second.display) == IndependentStageAcceptance.SplitDesktop(id: 8705, kind: 0))
        }
        #expect(IndependentStageAcceptance.displayRow([a, b, b], display: second.display) == nil)
        #expect(!IndependentStageAcceptance.originalOrdinaryHome([a, b, b], scope: second, home: 8705))
        #expect(IndependentStageAcceptance.splitDesktop([a, b, b], display: second.display) == nil)
    }

    @MainActor @Test func ambiguousNonordinaryOrChangedHomeCannotAuthorizeTheFixture() {
        let a = row(first, home: 4), b = row(second, home: 8705)
        #expect(IndependentStageAcceptance.fixtureScope(home: 0, inventory: [a, b]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 9, inventory: [a, b]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [a, a, b]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [a, row(second, home: 4)]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [row(first, home: 4, type: 4), b]) == nil)
        var changed = a
        changed["Current Space"] = ["id64": UInt64(4), "type": 0, "uuid": UUID().uuidString]
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [changed, b]) == nil)
    }

    @MainActor @Test func selectedDisplayAllowsItsNativeTransitionAndProtectsEveryOtherDisplay() throws {
        var a = row(first, home: 4)
        let b = row(second, home: 8705)
        var roster = a["Spaces"] as! [[String: Any]]
        roster[1]["type"] = 4
        a["Spaces"] = roster
        let screens: [[String: Any]] = [
            ["display": first.display.uuidString, "bounds": [0.0, 0.0, 1920.0, 1080.0], "scale": 2.0, "rotation": 0.0],
            ["display": second.display.uuidString, "bounds": [1920.0, -200.0, 800.0, 1280.0], "scale": 1.0, "rotation": 90.0],
        ]
        func topology(_ inventory: [[String: Any]], _ geometry: [[String: Any]]) -> IndependentStageAcceptance.DisplayTopology? {
            IndependentStageAcceptance.displayTopology(display: second.display, inventory: inventory, screens: geometry)
        }
        let original = try #require(topology([a, b], screens))
        #expect(topology([b, a], Array(screens.reversed())) == original)
        var target = b
        let native: [String: Any] = ["id64": UInt64(9000), "type": 4, "uuid": UUID().uuidString]
        target["Spaces"] = (b["Spaces"] as! [[String: Any]]) + [native]
        target["Current Space"] = ["id64": UInt64(9000)]
        #expect(topology([a, target], screens) == original)
        #expect(IndependentStageAcceptance.splitDesktop([a, target], display: second.display) == IndependentStageAcceptance.SplitDesktop(id: 9000, kind: 4))

        var other = a
        other["Current Space"] = roster[1]
        #expect(topology([other, b], screens) != original)
        other["Current Space"] = ["id64": UInt64(104)]
        #expect(topology([other, b], screens) != nil) // Native headers may omit type/UUID; the unique roster supplies them.
        #expect(topology([other, b], screens) != original)
        other["Current Space"] = ["id64": UInt64(104), "type": 0]
        #expect(topology([other, b], screens) == nil)
        other["Current Space"] = ["id64": UInt64(105)]
        #expect(topology([other, b], screens) == nil)
        other = a
        other["Spaces"] = Array(roster.reversed())
        #expect(topology([other, b], screens) != original)
        other["Spaces"] = roster + [native]
        #expect(topology([other, b], screens) != original)
        other["Spaces"] = roster + [roster[0]]
        #expect(topology([other, b], screens) == nil)
        let edits: [[String: Any]] = [["bounds": [0.0, 0.0, 1200.0, 800.0]], ["scale": 1.5], ["rotation": 180.0]]
        for index in screens.indices {
            for edit in edits {
                var changed = screens
                changed[index].merge(edit) { _, new in new }
                #expect(topology([a, b], changed) != original)
            }
        }
        #expect(topology([a, a, b], screens) == nil)
        #expect(topology([a, b], [screens[0]]) == nil)
        #expect(topology([a, b], [screens[0], screens[0]]) == nil)
    }

    @MainActor private func target() -> IndependentStageAcceptance.Target {
        let window = IndependentStageAcceptance.Configuration.Window(index: 0, number: 52)
        let fixture = IndependentStageAcceptance.Configuration.Fixture(directory: "/tmp/fixture", executable: "/tmp/fixture/A",
            cdhash: nil, pid: 200, birth: 900, windows: [window])
        return .init(fixture: fixture, window: window, frame: .init(x: 120, y: 386, width: 250, height: 202), home: 12)
    }

    @MainActor @Test func shutdownUsesTwoStableCurrentFramesWithoutChangingOriginalIdentityOrHome() throws {
        let target = target(), actual = CGRect(x: 0, y: 31, width: 778, height: 678)
        let executable = URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
        for space in [UInt64(12), UInt64(14)] {
            let read = IndependentStageAcceptance.WindowPhysicalRead(birth: 900, executable: executable, expectedExecutable: executable,
                observed: (pid: 200, frame: actual, visible: space == 12), membership: [space], reverseMembership: [52])
            let current = try #require(IndependentStageAcceptance.currentLayoutTargets([target], first: [read], second: [read]))
            #expect(current.count == 1 && current[0].frame == actual && current[0].frame != target.frame)
            #expect(current[0].key == target.key && current[0].home == 12)
        }
    }

    @MainActor @Test func changedOrIncompletePhysicalIdentityCannotBecomeAShutdownFrameBaseline() {
        let target = target(), actual = CGRect(x: 0, y: 31, width: 778, height: 678)
        let executable = URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath()
        func read(birth: UInt64 = 900, pid: Int32 = 200, frame: CGRect? = nil, visible: Bool = true,
                  spaces: [UInt64] = [12], reverse: [UInt32] = [52], image: URL? = nil) -> IndependentStageAcceptance.WindowPhysicalRead {
            .init(birth: birth, executable: image ?? executable, expectedExecutable: executable,
                observed: (pid: pid, frame: frame ?? actual, visible: visible), membership: spaces, reverseMembership: reverse)
        }
        let original = read()
        for changed in [read(birth: 901), read(pid: 201), read(frame: actual.offsetBy(dx: 1, dy: 0)),
                        read(visible: false), read(spaces: [14]), read(spaces: [12, 14]), read(reverse: []),
                        read(reverse: [52, 52]), read(image: URL(fileURLWithPath: "/tmp/other"))] {
            #expect(IndependentStageAcceptance.currentLayoutTargets([target], first: [original], second: [changed]) == nil)
        }
        #expect(IndependentStageAcceptance.currentLayoutTargets([target], first: [], second: [original]) == nil)
        #expect(IndependentStageAcceptance.currentLayoutTargets([target, target], first: [original, original], second: [original, original]) == nil)
    }

    @MainActor private func minimizedShutdownEvidence() -> [String: Any] {
        let target = target()
        return ["number": target.window.number, "pid": target.fixture.pid, "observedBirth": target.fixture.birth,
            "observedExecutable": URL(fileURLWithPath: target.fixture.executable).resolvingSymlinksInPath().path,
            "executableMatches": true, "ownerUnchangedAfterAX": true, "ownerHidden": false,
            "axMatchCount": 1, "axOwnerPID": target.fixture.pid, "sameRetainedReceiver": true, "minimized": true,
            "forward": [target.home], "homeReverse": [target.window.number], "homeReverseMatches": 1,
            "visibleCount": 0, "descriptionCount": 0, "retainedPID": target.fixture.pid,
            "retainedNumberBefore": target.window.number, "retainedNumberAfter": target.window.number,
            "ordinaryHomeBefore": true, "ordinaryHomeAfter": true,
            "completeSpacesBefore": [UInt64(12), UInt64(14)], "completeSpacesAfter": [UInt64(12), UInt64(14)],
            "axFrame": [0.0, 31.0, 778.0, 678.0]]
    }

    @MainActor @Test func shutdownCanIndependentlyReadTheOriginalMinimizedWindowWithoutACGDescription() throws {
        let target = target(), evidence = minimizedShutdownEvidence()
        let original = try #require(IndependentStageAcceptance.minimizedShutdownReading(evidence, target: target))
        let current = try #require(IndependentStageAcceptance.currentLayoutTargets([target], first: [original], second: [original]))
        #expect(current[0].key == target.key && current[0].home == target.home)
        #expect(current[0].frame == CGRect(x: 0, y: 31, width: 778, height: 678))
        #expect(original.observed?.visible == false)
        #expect(original.minimizedReturnInventory == [12, 14])
        var present = evidence
        present["descriptionCount"] = 1; present["descriptionNumberMatches"] = true
        present["descriptionPID"] = target.fixture.pid; present["layer"] = 0; present["frame"] = evidence["axFrame"]
        #expect(IndependentStageAcceptance.minimizedShutdownReading(present, target: target) != nil)
        present["frame"] = [0.0, 31.0, 779.0, 678.0]
        #expect(IndependentStageAcceptance.minimizedShutdownReading(present, target: target) == nil)
        var changedInventory = original
        changedInventory.minimizedReturnInventory = [12, 15]
        #expect(IndependentStageAcceptance.currentLayoutTargets([target], first: [original], second: [changedInventory]) == nil)
        var ordinary = original
        ordinary.minimizedReturnInventory = nil
        #expect(IndependentStageAcceptance.currentLayoutTargets([target], first: [original], second: [ordinary]) == nil)
        var changedFrame = evidence
        changedFrame["axFrame"] = [1.0, 31.0, 778.0, 678.0]
        let moved = try #require(IndependentStageAcceptance.minimizedShutdownReading(changedFrame, target: target))
        #expect(IndependentStageAcceptance.currentLayoutTargets([target], first: [original], second: [moved]) == nil)
    }

    @MainActor @Test func minimizedShutdownNeedsOriginalIdentityActualFrameAndBothCompleteHomeViews() {
        let target = target(), original = minimizedShutdownEvidence()
        let changes: [String: Any] = [
            "number": UInt32(53), "pid": Int32(201), "observedBirth": UInt64(901), "observedExecutable": "/tmp/other",
            "executableMatches": false, "ownerUnchangedAfterAX": false, "ownerHidden": true,
            "axMatchCount": 2, "axOwnerPID": Int32(201), "sameRetainedReceiver": false, "minimized": false,
            "forward": [UInt64(14)], "homeReverse": [UInt32(53)], "homeReverseMatches": 0,
            "visibleCount": 1, "descriptionCount": 1, "retainedPID": Int32(201),
            "retainedNumberBefore": UInt32(53), "retainedNumberAfter": UInt32(53),
            "ordinaryHomeBefore": false, "ordinaryHomeAfter": false,
            "completeSpacesBefore": [UInt64(12), UInt64(12)], "completeSpacesAfter": [UInt64(12), UInt64(15)],
            "axFrame": [0.0, 31.0, 0.0, 678.0]]
        for (key, value) in changes {
            var changed = original; changed[key] = value
            #expect(IndependentStageAcceptance.minimizedShutdownReading(changed, target: target) == nil)
            changed = original; changed.removeValue(forKey: key)
            #expect(IndependentStageAcceptance.minimizedShutdownReading(changed, target: target) == nil)
        }
    }

    @MainActor @Test(arguments: ["product", "lifecycle", "restartLifecycle", "hostCrash", "hostRestart"])
    func everyFullLifecyclePurposeRequiresCommittedLayoutBeforeItsNextStep(_ purpose: String) throws {
        let scenario = try #require(IndependentStageAcceptance.productScenario(nil, purpose: purpose))
        let requiresLayout = scenario.requiresCommittedLayoutReadback
        #expect(requiresLayout)
        let explicit = try #require(IndependentStageAcceptance.productScenario("full", purpose: purpose))
        let explicitRequiresLayout = explicit.requiresCommittedLayoutReadback
        #expect(explicitRequiresLayout)
    }

    @MainActor @Test(arguments: ["full", "switching", "mixedSelection", "rapidSelection"])
    func automaticSelectionRequiresTheExactCommittedGroupAndItsRealLayout(_ name: String) throws {
        let scenario = try #require(IndependentStageAcceptance.productScenario(name, purpose: "product"))
        let requiresLayout = scenario.requiresCommittedLayoutReadback
        #expect(requiresLayout)
        let target = target(), work = SurfaceRect(x: 0, y: 31, width: 1024, height: 679)
        let actual = SurfaceRect(x: 0, y: 31, width: 778, height: 678)
        let member = StageGroupDirectory.Member(id: UUID(), windowHint: target.key, layout: StageGroupWindow.relativeFrame(actual, in: work))
        let group = StageGroupDirectory.Group(id: UUID(), members: [member], selectedMember: member.id,
            nativeSpace: first.nativeSpace, needsReorganization: nil, verifiedActive: true, name: nil, needsAutomaticLayout: nil)
        let display = DisplayObservation(id: first.display.uuidString, frame: .init(width: 1024, height: 768),
            rotationDegrees: 0, backingScale: 1, usable: work)
        let expected = try #require(IndependentStageAcceptance.targetsForCommittedLayout([target], group: group,
            scope: first, display: display, visible: [52]))
        #expect(expected[0].frame == CGRect(x: 0, y: 31, width: 778, height: 678))
        #expect(expected[0].key == target.key && expected[0].home == target.home)
        #expect(expected[0].frame != target.frame)
        for kind in 0..<4 {
            var changed = group
            switch kind {
            case 0: changed.verifiedActive = false
            case 1: changed.needsAutomaticLayout = true
            case 2: changed.needsReorganization = true
            default: changed.nativeSpace = UUID()
            }
            #expect(IndependentStageAcceptance.targetsForCommittedLayout([target], group: changed,
                scope: first, display: display, visible: [52]) == nil)
        }
        #expect(IndependentStageAcceptance.targetsForCommittedLayout([target], group: group,
            scope: second, display: display, visible: [52]) == nil)
        #expect(IndependentStageAcceptance.targetsForCommittedLayout([target], group: group,
            scope: first, display: display, visible: [52, 54]) == nil)
    }

    @MainActor @Test func detachedAutomaticMemberUsesItsCommittedFullFrameAndPreservesHiddenPeers() throws {
        let base = target(), work = SurfaceRect(x: 0, y: 31, width: 1024, height: 679)
        let frames = [CGRect(x: 0, y: 31, width: 389, height: 678),
                      CGRect(x: 0, y: 31, width: 778, height: 678),
                      CGRect(x: 389, y: 31, width: 389, height: 678)]
        let windows = frames.indices.map { IndependentStageAcceptance.Configuration.Window(index: $0, number: UInt32(52 + $0)) }
        let fixture = IndependentStageAcceptance.Configuration.Fixture(directory: base.fixture.directory,
            executable: base.fixture.executable, cdhash: nil, pid: base.fixture.pid, birth: base.fixture.birth, windows: windows)
        let before = frames.enumerated().map { index, frame in
            IndependentStageAcceptance.Target(fixture: fixture, window: windows[index], frame: frame, home: base.home)
        }
        let actual = SurfaceRect(x: 0, y: 31, width: 778, height: 678)
        let detached = StageGroupDirectory.Member(id: UUID(), windowHint: before[2].key,
            layout: StageGroupWindow.relativeFrame(actual, in: work))
        let group = StageGroupDirectory.Group(id: UUID(), members: [detached], selectedMember: detached.id,
            nativeSpace: first.nativeSpace, needsReorganization: nil, verifiedActive: true, name: nil, needsAutomaticLayout: nil)
        let display = DisplayObservation(id: first.display.uuidString, frame: .init(width: 1024, height: 768),
            rotationDegrees: 0, backingScale: 1, usable: work)
        let expected = try #require(IndependentStageAcceptance.targetsForCommittedLayout(before, group: group,
            scope: first, display: display, visible: [54]))
        let measuredFrames = expected.map(\.frame), measuredKeys = expected.map(\.key), originalKeys = before.map(\.key)
        let measuredHomes = expected.map(\.home), originalHomes = before.map(\.home)
        #expect(measuredFrames == [frames[0], frames[1], frames[1]])
        #expect(measuredKeys == originalKeys && measuredHomes == originalHomes)
        #expect(before[2].frame != expected[2].frame)
        #expect(IndependentStageAcceptance.targetsForCommittedLayout(before, group: group,
            scope: first, display: display, visible: [52, 54]) == nil)
    }

    @MainActor @Test func fullScreenReturnUsesMeasuredPeerFramesAndTheResumedCommittedGroupLayout() throws {
        let base = target(), work = SurfaceRect(x: 0, y: 31, width: 1024, height: 679)
        let source = IndependentStageAcceptance.Target(fixture: base.fixture, window: base.window,
            frame: .init(x: 0, y: 31, width: 778, height: 678), home: base.home)
        let peerWindow = IndependentStageAcceptance.Configuration.Window(index: 1, number: 54)
        let peer = IndependentStageAcceptance.Target(fixture: base.fixture, window: peerWindow,
            frame: source.frame, home: source.home)
        let originals = [source, peer]
        let actual = [CGRect(x: 120, y: 386, width: 250, height: 202), CGRect(x: 400, y: 386, width: 250, height: 202)]
        let executable = URL(fileURLWithPath: base.fixture.executable).resolvingSymlinksInPath()
        let reads = originals.enumerated().map { index, target in
            IndependentStageAcceptance.WindowPhysicalRead(birth: target.fixture.birth, executable: executable,
                expectedExecutable: executable, observed: (pid: target.fixture.pid, frame: actual[index], visible: index == 0),
                membership: [index == 0 ? target.home : 99], reverseMembership: [target.window.number])
        }
        let measured = try #require(IndependentStageAcceptance.currentLayoutTargets(originals, first: reads, second: reads))
        let layout = SurfaceRect(x: actual[0].minX, y: actual[0].minY, width: actual[0].width, height: actual[0].height)
        let member = StageGroupDirectory.Member(id: UUID(), windowHint: source.key,
            layout: StageGroupWindow.relativeFrame(layout, in: work))
        let group = StageGroupDirectory.Group(id: UUID(), members: [member], selectedMember: member.id,
            nativeSpace: first.nativeSpace, verifiedActive: true)
        let display = DisplayObservation(id: first.display.uuidString, frame: .init(width: 1024, height: 768),
            rotationDegrees: 0, backingScale: 1, usable: work)
        let expected = try #require(IndependentStageAcceptance.targetsForCommittedLayout(measured, group: group,
            scope: first, display: display, visible: [source.window.number]))
        let frames = expected.map(\.frame), keys = expected.map(\.key), homes = expected.map(\.home)
        let originalKeys = originals.map(\.key), originalHomes = originals.map(\.home)
        #expect(frames == actual)
        #expect(keys == originalKeys && homes == originalHomes)
        #expect(expected[0].frame != source.frame && expected[1].frame != peer.frame)
        var stale = group
        stale.members[0].layout = .init(x: 0, y: 0, width: 778 / work.width, height: 678 / work.height)
        let old = try #require(IndependentStageAcceptance.targetsForCommittedLayout(measured, group: stale,
            scope: first, display: display, visible: [source.window.number]))
        // Current physical geometry cannot overwrite a contradictory committed
        // active layout: the subsequent exact waitForState must reject this.
        #expect(old[0].frame != actual[0])
        stale.verifiedActive = false
        #expect(IndependentStageAcceptance.targetsForCommittedLayout(measured, group: stale,
            scope: first, display: display, visible: [source.window.number]) == nil)
    }
}
