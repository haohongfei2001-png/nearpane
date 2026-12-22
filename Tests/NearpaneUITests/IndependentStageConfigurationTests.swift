import CoreGraphics
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct IndependentStageConfigurationTests {
    @Test func fullCompanionAcceptanceRequiresTheDisposableCompleteEngineeringHost() {
        for fullBuild in [false, true] {
            for signed in [false, true] {
                for hosted in [false, true] {
                    for scenario in [IndependentStageAcceptance.ProductScenario.full, .switching, .mixedSelection,
                                     .nativeSplitHost, .physicalGestures, .sidebarPressureLeft] {
                        #expect(IndependentStageModuleAcceptance.requested(scenario: scenario, signed: signed,
                            completeBuild: fullBuild, hosted: hosted) == (fullBuild && !signed && hosted && scenario == .full))
                    }
                }
            }
        }
        #expect(IndependentStageModuleAcceptance.moduleIDs == [BuiltinCatalog.screenshots,
            BuiltinCatalog.lyrics, BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.desktop])
        #expect(!IndependentStageModuleAcceptance.moduleIDs.contains(BuiltinCatalog.voice))
    }

    @Test func anUnacknowledgedTaskPressMustBeIdentifiedBeforeIndependentReadback() {
        let nonce = UUID(), id = "task-board-toggle-" + UUID().uuidString
        var pre: [String: Any] = ["identifier": id, "verifiedControl": true, "sameOriginalElement": true,
            "sameRetainedPanel": true, "enabled": true, "windowMatches": true, "ownerMatches": true, "insidePanel": true]
        var receipt: [String: Any] = ["nonce": nonce.uuidString.lowercased(), "selectedIdentifier": id,
            "issued": true, "status": "ISSUED", "axError": 0, "processExit": Int32(0), "prePress": pre]
        func identified() -> Bool {
            IndependentStageModuleAcceptance.taskPressIdentified(receipt, identifier: id, nonce: nonce)
        }
        #expect(identified())
        receipt["status"] = "UNKNOWN"
        receipt["processExit"] = Int32(2)
        receipt["axError"] = -25200
        #expect(!identified())
        receipt["reason"] = "accessibilityPressReturnedError"
        #expect(identified())
        for (key, bad) in ["issued": false, "status": "BLOCKED", "axError": -25204, "processExit": 1,
                           "nonce": UUID().uuidString, "selectedIdentifier": "another"] as [String: Any] {
            let original = receipt[key]
            receipt[key] = bad
            #expect(!identified())
            receipt[key] = original
        }
        pre["sameRetainedPanel"] = false
        receipt["prePress"] = pre
        #expect(!identified())
    }

    @Test func originalPickerPanelRequiresPhysicalClearance() {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 768)
        var panel: [String: Any] = [kCGWindowNumber as String: UInt32(48), kCGWindowOwnerPID as String: Int32(71),
                                   kCGWindowIsOnscreen as String: true, kCGWindowAlpha as String: 1.0,
                                   kCGWindowBounds as String: CGRect(x: 778, y: 35, width: 240, height: 376).dictionaryRepresentation]
        func coverage(_ described: [[String: Any]]?, _ visible: [[String: Any]]?) -> String {
            IndependentStageAcceptance.splitPanelCoverage(number: 48, owner: 71, screen: screen, descriptions: described, visible: visible)
        }
        #expect(coverage([panel], [panel]) == "intersectsDisplay")
        #expect(coverage([panel], []) == "unknown")
        #expect(coverage(nil, []) == "unknown")
        #expect(coverage([], []) == "clear")
        panel[kCGWindowBounds as String] = CGRect(x: 1100, y: 35, width: 240, height: 376).dictionaryRepresentation
        #expect(coverage([panel], [panel]) == "clear")
        panel.removeValue(forKey: kCGWindowIsOnscreen as String)
        #expect(coverage([panel], []) == "clear")
        panel[kCGWindowOwnerPID as String] = Int32(72)
        #expect(coverage([panel], []) == "unknown")
    }

    @Test func permissionReceiptIdentifiesTheActualCallingProcess() throws {
        let row = IndependentStageAcceptance.hostPermissionObservation()
        let encoded = try JSONSerialization.data(withJSONObject: row)
        let receipt = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let original = try OrdinaryProcessImage.read(getpid())
        #expect(receipt["pid"] as? Int32 == original.pid)
        #expect(receipt["birth"] as? UInt64 == original.launch)
        #expect(receipt["executable"] as? String == OrdinaryProcessImage.canonicalPath(original.executable))
        let digest = try? OrdinaryProcessImage.signingDigest(getpid()).map { String(format: "%02x", $0) }.joined()
        #expect(receipt["cdhash"] as? String == digest)
        #expect(digest != nil || receipt["cdhash"] is NSNull)
        let source = Bundle.main.object(forInfoDictionaryKey: "NearpaneSourceRevision") as? String
        #expect(receipt["sourceRevision"] as? String == source)
        #expect(source != nil || receipt["sourceRevision"] is NSNull)
        for field in ["accessibility", "screenCapture", "postEvent", "listenEvent"] {
            let value = try #require(receipt[field] as? NSNumber)
            #expect(CFGetTypeID(value) == CFBooleanGetTypeID())
        }
    }

    @Test func failedYellowCleanupRequiresTheSameMinimizedOriginalOnItsOnlyHome() {
        let target = NativeSpaceWindow(pid: 33543, birth: 1796302923528545, number: 52)
        let evidence: [String: Any] = ["number": target.number, "pid": target.pid, "observedBirth": target.birth,
            "executableMatches": true, "ownerUnchangedAfterAX": true, "ownerHidden": false, "axMatchCount": 1,
            "axOwnerPID": target.pid, "sameRetainedReceiver": true, "minimized": true, "forward": [UInt64(12)],
            "homeReverseMatches": 1, "visibleCount": 0]
        func permits(_ row: [String: Any]) -> Bool {
            IndependentStageAcceptance.permitsFailedYellowRestore(row, target: target, home: 12)
        }
        #expect(permits(evidence))
        for key in evidence.keys {
            var unknown = evidence
            unknown.removeValue(forKey: key)
            #expect(!permits(unknown))
        }
        let changed: [String: Any] = ["sameRetainedReceiver": false, "minimized": false,
            "observedBirth": target.birth + 1, "number": target.number + 1, "axMatchCount": 2,
            "ownerHidden": true, "forward": [UInt64(12), 13], "homeReverseMatches": 0, "visibleCount": 1]
        for (key, value) in changed {
            var other = evidence
            other[key] = value
            #expect(!permits(other))
        }
    }

    @Test func restartedLifecycleResolvesTheOriginalHomeWithoutRequiringTheParkedWindowInTheRoster() {
        let display = UUID(), desktop = UUID()
        let home = SpaceRecord(id: "12", isCurrent: true, ordinaryUUID: desktop)
        let other = SpaceRecord(id: "14", isCurrent: true, ordinaryUUID: UUID())
        let full = SpaceRecord(id: "12", isCurrent: true, fullscreenUUID: UUID())
        func scope(_ records: [SpaceRecord]) -> StageGroupScope? {
            IndependentStageAcceptance.lifecycleScope(displayID: display.uuidString, home: 12,
                scopes: [.init(id: "s", displayID: display.uuidString, records: records)])
        }
        #expect(scope([home]) == StageGroupScope(display: display, nativeSpace: desktop))
        #expect(scope([other]) == nil)
        #expect(scope([home, other]) == nil)
        #expect(scope([full]) == nil)
    }

    @Test func unpairedNativeHalfCancelsItsOriginalChooserAndCannotReceiveAnOrdinaryToggle() {
        typealias Route = IndependentStageAcceptance.SplitExitRoute
        // Run 47301718191 never reached pair. Its current home was 12, while
        // source 52 occupied the left half and had both companion 20 and native 16.
        let pending = Route(paired: false, pair: ["status": "NOT_RUN"])
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let left = CGRect(x: 0, y: 0, width: 510, height: 768)
        #expect(pending == .originalChooser)
        #expect(!pending.permitsUnpairedSourceExit(native: 16, current: 12, forward: [20, 16], frame: left, screen: screen))
        #expect(!pending.permitsUnpairedSourceExit(native: 16, current: 16, forward: [20, 16], frame: screen, screen: screen))
        #expect(!pending.permitsUnpairedSourceExit(native: 16, current: 16, forward: [16], frame: left, screen: screen))
        #expect(!pending.permitsUnpairedSourceExit(native: 16, current: 12, forward: [16], frame: screen, screen: screen))
        #expect(pending.permitsUnpairedSourceExit(native: 16, current: 16, forward: [16], frame: screen, screen: screen))

        let refused: [String: Any] = ["status": "BLOCKED", "operation": "pair", "issued": false]
        #expect(Route(paired: false, pair: refused) == .originalChooser)
        for receipt: [String: Any] in [
            [:], ["status": "NOT_RUN", "issued": true], ["status": "UNKNOWN", "issued": NSNull()],
            ["status": "ISSUED", "issued": true], ["status": "OBSERVED", "issued": false, "alreadyTogether": true],
            ["status": "BLOCKED", "operation": "cancelPicker", "issued": false],
            ["status": "BLOCKED", "operation": "pair", "issued": 0],
        ] {
            let route = Route(paired: false, pair: receipt)
            #expect(route == .unknownPairState)
            #expect(!route.permitsUnpairedSourceExit(native: 16, current: 16, forward: [16], frame: screen, screen: screen))
        }
        #expect(Route(paired: true, pair: ["status": "ISSUED", "issued": true]) == .confirmedPair)
    }

    @Test func nativeSplitCurrentTypeComesFromItsUniqueDisplayRoster() {
        let display = UUID()
        let ordinary: [String: Any] = ["id64": UInt64(12), "type": 0]
        let native: [String: Any] = ["id64": UInt64(16), "type": 4]
        func read(_ current: [String: Any], spaces: [[String: Any]]? = nil, owner: UUID? = nil)
            -> IndependentStageAcceptance.SplitDesktop? {
            IndependentStageAcceptance.splitDesktop([["Display Identifier": (owner ?? display).uuidString,
                "Current Space": current, "Spaces": spaces ?? [ordinary, native]]], display: display)
        }
        let split = IndependentStageAcceptance.SplitDesktop(id: 16, kind: 4)
        #expect(read(["id64": UInt64(16)]) == split)
        #expect(read(["ManagedSpaceID": UInt64(16)]) == split)
        #expect(read(["id64": UInt64(16), "ManagedSpaceID": UInt64(16), "type": 4]) == split)
        #expect(read(["id64": UInt64(16), "type": 0]) == nil)
        #expect(read(["id64": UInt64(16), "ManagedSpaceID": UInt64(12)]) == nil)
        #expect(read(["id64": UInt64(16)], spaces: [ordinary]) == nil)
        #expect(read(["id64": UInt64(16)], spaces: [ordinary, native, native]) == nil)
        #expect(read(["id64": UInt64(16)], owner: UUID()) == nil)
        #expect(read(["id64": UInt64(16), "type": true]) == nil)
        #expect(read(["id64": 16.5]) == nil)
    }

    @Test func aConfirmedOriginalSplitStillExitsAfterASeparateProductAssertionFails() {
        typealias Route = IndependentStageAcceptance.SplitExitRoute
        let issued: [String: Any] = ["status": "ISSUED", "operation": "pair", "issued": true]
        // Run 47404674749 had the original 51/53 pair in native Space 16,
        // but failed the complete product assertion and issued no exit request.
        #expect(Route(paired: false, pair: issued, originalPairConfirmed: false) == .unknownPairState)
        #expect(Route(paired: false, pair: issued, originalPairConfirmed: true) == .confirmedPair)
        #expect(Route(paired: false, pair: ["status": "NOT_RUN"]) == .originalChooser)
    }

    @Test func splitVisitRequiresTheOriginalInputAndExactNativeTileReceipt() {
        let nonce = UUID(), input: [UInt32] = [2, 0, 0, 4, 1]
        let receipt: [String: Any] = ["operation": "visitOriginalSplitSibling", "nonce": nonce.uuidString.lowercased(),
            "fixturePID": 72, "fixtureBirth": 144, "numbers": [32, 33], "home": 3, "nativeSpace": 7,
            "route": "systemMissionControlOriginalFullscreenTileAXPress", "issued": true, "axError": 0,
            "arrived": true, "verifiedInputAfter": input]
        func matches(_ row: [String: Any]) -> Bool {
            IndependentStageAcceptance.matchesSplitVisit(row, nonce: nonce, pid: 72, birth: 144,
                numbers: [32, 33], home: 3, native: 7, input: input)
        }
        #expect(matches(receipt))
        for key in receipt.keys { #expect(!matches(receipt.filter { $0.key != key })) }
        let changes: [[String: Any]] = [["nonce": UUID().uuidString], ["operation": "pair"], ["fixturePID": 71],
            ["fixtureBirth": 145], ["numbers": [33, 32]], ["home": 7], ["nativeSpace": 3], ["route": "shortcut"],
            ["issued": false], ["axError": false], ["arrived": 1], ["verifiedInputAfter": [2, 0, 0, 5, 1]]]
        for edit in changes { #expect(!matches(receipt.merging(edit) { _, new in new })) }
    }

    @Test func returnedPanelRequiresTheOriginalOrdinaryDisplayAndUniqueHome() {
        let scope = StageGroupScope(display: UUID(), nativeSpace: UUID())
        let home: [String: Any] = ["id64": UInt64(12), "type": 0, "uuid": scope.nativeSpace.uuidString]
        func matches(_ current: [String: Any], _ spaces: [[String: Any]], display: UUID? = nil) -> Bool {
            let row: [String: Any] = ["Display Identifier": (display ?? scope.display).uuidString,
                                      "Current Space": current, "Spaces": spaces]
            return IndependentStageAcceptance.originalOrdinaryHome([row], scope: scope, home: 12)
        }
        #expect(matches(home, [home]))
        #expect(!matches(home, [home, home]))
        #expect(!matches(home, [home], display: UUID()))
        #expect(!matches(home.merging(["type": 4]) { _, new in new }, [home]))
        #expect(!matches(home.merging(["uuid": UUID().uuidString]) { _, new in new }, [home]))
        #expect(!matches(home, [home.merging(["uuid": UUID().uuidString]) { _, new in new }]))
    }

    @Test func pressureArmsUseTheFourActualEdgesAndOnlyTheOriginalProductPhase() {
        for edge in SurfaceEdge.allCases {
            let raw = "sidebarPressure" + edge.rawValue.capitalized
            #expect(IndependentStageAcceptance.productScenario(raw, purpose: "product")?.pressureEdge == edge)
            #expect(IndependentStageAcceptance.productScenario(raw, purpose: "restartLifecycle") == nil)
            #expect(IndependentStageAcceptance.productScenario(raw, purpose: "hostCrash") == nil)
        }
        #expect(IndependentStageAcceptance.productScenario("full", purpose: "product")?.pressureEdge == nil)
    }

    @Test func physicalGestureSignalsBelongToTheOriginalLiveSignedPhase() throws {
        let key = SignedStageGestureSession.Identity(nonce: UUID(), challenge: UUID(), hostPID: 222, hostBirth: 999)
        let value = try JSONEncoder().encode(key)
        #expect(SignedStageGestureSession.Identity.matches(value, key))
        let row = try #require(JSONSerialization.jsonObject(with: value) as? [String: Any])
        for edit in [["challenge": UUID().uuidString], ["nonce": UUID().uuidString], ["hostPID": 223],
                     ["hostBirth": 998], ["unrecognized": 1], ["hostPID": true]] as [[String: Any]] {
            let changed = try JSONSerialization.data(withJSONObject: row.merging(edit) { _, new in new })
            #expect(!SignedStageGestureSession.Identity.matches(changed, key))
        }
        #expect(IndependentStageAcceptance.productScenario("physicalGestures", purpose: "product") == .physicalGestures)
        #expect(IndependentStageAcceptance.productScenario("physicalGestures", purpose: "restartLifecycle") == nil)
    }

    @Test func signedHostRequiresCanonicalInstalledProductAndIndependentReceiverGeometry() {
        #expect(!SignedStageProductCohort.canonicalCandidate())
        let original = CGRect(x: 10, y: 20, width: 640, height: 480)
        #expect(SignedStageProductCohort.matchingFrames(original, original.offsetBy(dx: 1, dy: -1)))
        #expect(!SignedStageProductCohort.matchingFrames(original, original.offsetBy(dx: 2, dy: 0)))
        #expect(!SignedStageProductCohort.matchingFrames(original, CGRect(x: 10, y: 20, width: 90, height: 480)))
        #expect(!SignedStageProductCohort.matchingFrames(.zero, .zero))
    }

    @Test func signedCohortBindsOriginalHomeAcrossCompleteDisplayInventory() throws {
        let first = UUID(), second = UUID(), ordinary = UUID()
        func row(_ display: UUID, _ home: UInt64) -> [String: Any] {
            let space: [String: Any] = ["id64": home, "type": 0, "uuid": ordinary.uuidString]
            return ["Display Identifier": display.uuidString, "Current Space": space, "Spaces": [space]]
        }
        let a = row(first, 4), b = row(second, 8705)
        for inventory in [[a, b], [b, a]] {
            #expect(try SignedStageProductCohort.desktopScope(home: 8705, inventory: inventory, displays: [first, second])
                    == StageGroupScope(display: second, nativeSpace: ordinary))
        }
        for inventory in [[a, a, b], [a], [a, row(second, 4)]] {
            #expect((try? SignedStageProductCohort.desktopScope(home: 8705, inventory: inventory, displays: [first, second])) == nil)
        }
        #expect((try? SignedStageProductCohort.desktopScope(home: 4, inventory: [a, b], displays: [first])) == nil)
        #expect((try? SignedStageProductCohort.desktopScope(home: 4, inventory: [a, b], displays: [first, first])) == nil)
    }

    @Test func exactMemberRequestSurvivesPresentationLagWithoutAcceptingAGroupButton() {
        // 0c4 native FAST/FULL restored the combined group physically while the
        // last published snapshot still omitted its members. The request must
        // already name the exact member that the next AX publication will expose.
        let group = UUID(uuidString: "FC6FD0B1-143E-45EF-9F09-3D9B01790A5B")!
        let display = "2109FE05-700B-4D86-963C-08B091DE5E60"
        let ids = IndependentStageAcceptance.r4ButtonIdentifiers(pid: 9799, number: 56,
            verifiedDisplay: display, verifiedHome: 12, group: group, exactMember: true)
        #expect(ids.contains("native-space-window:\(display):12:9799:56"))
        #expect(ids.contains("current-desktop-window:9799:56"))
        #expect(!ids.contains("native-held-group:" + group.uuidString))
        #expect(!ids.contains("stage-group-select:" + group.uuidString))
        #expect(!ids.contains("native-space-window:\(display):12:9632:55"))
        #expect(ids.count == 2)
    }

    @Test func switchingMeasurementIsExplicitAndCannotSelectCrashOrLifecyclePurposes() {
        for purpose in [nil, "product", "hostCrash", "hostRestart", "lifecycle"] as [String?] {
            #expect(IndependentStageAcceptance.productScenario(nil, purpose: purpose) == .full)
            #expect(IndependentStageAcceptance.productScenario("full", purpose: purpose) == .full)
            #expect(IndependentStageAcceptance.productScenario("switching", purpose: purpose) ==
                (purpose == nil || purpose == "product" ? .switching : nil))
            #expect(IndependentStageAcceptance.productScenario("nativeSplitHost", purpose: purpose) ==
                (purpose == nil || purpose == "product" ? .nativeSplitHost : nil))
            #expect(IndependentStageAcceptance.productScenario("mixedSelection", purpose: purpose) ==
                (purpose == nil || purpose == "product" ? .mixedSelection : nil))
            #expect(IndependentStageAcceptance.productScenario("naturalSibling", purpose: purpose) ==
                (purpose == nil || purpose == "product" ? .naturalSibling : nil))
            #expect(IndependentStageAcceptance.productScenario("lastVisibleYellow", purpose: purpose) ==
                (purpose == nil || purpose == "product" ? .lastVisibleYellow : nil))
            #expect(IndependentStageAcceptance.productScenario("rapidTakeover", purpose: purpose) ==
                (purpose == nil || purpose == "product" ? .rapidTakeover : nil))
            #expect(IndependentStageAcceptance.productScenario("rapidSelection", purpose: purpose) ==
                (purpose == nil || purpose == "product" ? .rapidSelection : nil))
        }
        #expect(IndependentStageAcceptance.productScenario("", purpose: nil) == nil)
        #expect(IndependentStageAcceptance.productScenario("unknown", purpose: "product") == nil)
        #expect(IndependentStageAcceptance.productScenario("switching", purpose: "unknown") == nil)
    }

    @Test func anAbsentProfileUnderTheSameRealDirectoryAcceptsAPathAlias() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("np-config-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let output = root.appendingPathComponent("output", isDirectory: true)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: output)
        let configuration = output.appendingPathComponent("config.json")
        try Data("{}".utf8).write(to: configuration)
        let profile = alias.appendingPathComponent("profile", isDirectory: true)
        #expect(!fm.fileExists(atPath: profile.path))
        #expect(IndependentStageAcceptance.configurationDirectoriesMatch(
            configuration: configuration, output: output, profile: profile))
        #expect(IndependentStageAcceptance.configurationDirectoriesMatch(
            configuration: alias.appendingPathComponent("config.json"), output: output, profile: profile))
    }

    @Test func aRealProfileOutsideTheOutputDoesNotPassBecauseItsAliasIsInside() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("np-config-scope-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let output = root.appendingPathComponent("output", isDirectory: true)
        let other = root.appendingPathComponent("output-other", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let configuration = output.appendingPathComponent("config.json")
        try Data("{}".utf8).write(to: configuration)
        let profile = output.appendingPathComponent("profile", isDirectory: true)
        try fm.createSymbolicLink(at: profile, withDestinationURL: other)
        #expect(!IndependentStageAcceptance.configurationDirectoriesMatch(
            configuration: configuration, output: output, profile: profile))
        #expect(!IndependentStageAcceptance.configurationDirectoriesMatch(
            configuration: configuration, output: output, profile: other.appendingPathComponent("profile")))
        #expect(!IndependentStageAcceptance.configurationDirectoriesMatch(
            configuration: other.appendingPathComponent("config.json"), output: output,
            profile: output.appendingPathComponent("new-profile")))
    }
    @Test func crashAndRestartMustReturnToTheOriginalPopulatedProfile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = root.appendingPathComponent("product/profile", isDirectory: true)
        let phase = root.appendingPathComponent("product-crash", isDirectory: true)
        try FileManager.default.createDirectory(at: phase, withIntermediateDirectories: true)
        let config = phase.appendingPathComponent("restart-config.json")
        func admitted(_ candidate: URL, _ purpose: String) -> Bool {
            IndependentStageAcceptance.configurationDirectoriesMatch(configuration: config, output: phase,
                profile: candidate, purpose: purpose)
        }
        #expect(!admitted(profile, "hostCrash"))
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        for purpose in ["hostCrash", "restartLifecycle"] {
            #expect(admitted(profile, purpose))
            #expect(!admitted(phase.appendingPathComponent("profile"), purpose))
            #expect(!admitted(root, purpose))
        }
    }

}
