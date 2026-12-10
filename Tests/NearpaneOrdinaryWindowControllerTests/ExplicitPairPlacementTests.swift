import ApplicationServices
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneOrdinaryWindowRuntime

struct ExplicitPairPlacementTests {
    let a = ManagedWindowID(pid: 71, launch: 100, number: 44, element: UUID())
    let b = ManagedWindowID(pid: 72, launch: 201, number: 45, element: UUID())
    let desktop = OrdinaryDesktopIdentity(display: "test", record: "41", uuid: UUID())
    let left = SurfaceRect(x: 100, y: 40, width: 500, height: 780)
    let right = SurfaceRect(x: 600, y: 40, width: 501, height: 780)
    var plan: OrdinaryWindowPairPlacement { .init(desktop: desktop, left: a, right: b, leftFrame: left, rightFrame: right) }

    private func sample(at uptime: TimeInterval) -> AdmissionSample {
        var sample = AdmissionSample(pid: a.pid, launch: a.launch, number: a.number, bundle: "fixture", uptime: uptime)
        sample.element = a.element; sample.axNumber = a.number
        sample.axFrame = left; sample.cgFrame = left; sample.display = desktop.display
        sample.minimum = .init(width: 100, height: 100); sample.stageManager = false
        return sample
    }

    @Test(arguments: ["ordinary", "deadlineOnly", "permitOnly", "coordinated"])
    func onlyTheLiveCoordinatedPairUsesTheShortObserverYield(_ route: String) throws {
        var time = 100.0, waits = [Double](), reads = 0, permits = 0
        let permit: (() throws -> Void)? = route == "coordinated" || route == "permitOnly" ? { permits += 1 } : nil
        let deadline: TimeInterval? = route == "coordinated" || route == "deadlineOnly" ? 101 : nil
        let pair = try readWindowPair(expected: left, stageDeadline: deadline, stageReadPermit: permit,
            now: { time }, wait: { waits.append($0); time += $0 }, read: { reads += 1; return sample(at: time) })
        #expect(reads == 2 && pair.first.uptime < pair.second.uptime)
        #expect(pair.first.id == a && pair.second.id == a && pair.first.cgFrame == left && pair.second.cgFrame == left)
        #expect(waits == [0.004, route == "coordinated" ? 0.004 : 0.095])
        #expect(permits == (route == "coordinated" ? 3 : 0))
    }

    @MainActor @Test
    func aPlacementWaitReleasesMainActorAndRechecksInputBeforeTheNextSetter() async throws {
        var fence = StageHostWindow.PrimitiveFence(now: ProcessInfo.processInfo.systemUptime, input: [1, 2, 3, 4, 5])
        var input = fence.originalInput, setters = 0, deliveredInput = false
        let permit: @MainActor () throws -> Void = { try fence.check(now: ProcessInfo.processInfo.systemUptime, input: input, current: true) }
        try await afterStageWindowWait(0.006, permit: permit) { setters += 1; fence.next() }
        let delivery = Task { @MainActor in
            deliveredInput = true
            input[0] += 1
        }
        do {
            try await afterStageWindowWait(0.006, permit: permit) { setters += 1; fence.next() }
            Issue.record("A newer input must revoke the next setter after a real MainActor suspension.")
        } catch {
            #expect(deliveredInput)
            #expect(error as? StageSwitchError == .interrupted)
        }
        await delivery.value
        #expect(deliveredInput && setters == 1 && fence.steps == 1)
    }

    @MainActor @Test(arguments: ["cancel", "input", "intent", "deadline", "secondRead", "frame"])
    func aShortPairCannotReturnPlacementProofAfterItsPermitOrOriginalChanges(_ change: String) async {
        let action = Task { @MainActor in
            var time = 100.0, waits = 0, reads = 0, writes = 0, current = true
            let fence = StageHostWindow.PrimitiveFence(now: time, input: [1, 2, 3, 4, 5])
            var input = fence.originalInput
            do {
                _ = try readWindowPair(expected: left, stageDeadline: 100.5,
                    stageReadPermit: { try fence.check(now: time, input: input, current: current) }, now: { time }, wait: {
                        time += $0; waits += 1
                        guard waits == 2 else { return }
                        switch change {
                        case "cancel": withUnsafeCurrentTask { $0?.cancel() }
                        case "input": input[0] += 1
                        case "intent": current = false
                        case "deadline": time += 1
                        default: break
                        }
                    }, read: {
                        reads += 1
                        if reads == 2 && change == "secondRead" { throw Refusal("original unavailable") }
                        var result = sample(at: time)
                        if reads == 2 && change == "frame" { result.cgFrame?.width += 3 }
                        return result
                    })
                writes += 1
                return (false, reads, writes)
            } catch { return (true, reads, writes) }
        }
        let result = await action.value
        #expect(result.0 && result.2 == 0)
        #expect(result.1 == (change == "secondRead" || change == "frame" ? 2 : 1))
    }

    @Test(arguments: ["unchanged", "window", "receiver", "observer", "axFrame", "cgFrame", "display", "unverified"], [false,true])
    func aPreparedStagePairBelongsToBothActualOriginalReads(_ change: String, firstRead: Bool) {
        let incarnation = UUID()
        var first = sample(at: 100), second = sample(at: 100.01)
        first.liveObservation = incarnation; second.liveObservation = incarnation
        first.recoveryVerified = true; second.recoveryVerified = true
        var changed = firstRead ? first : second
        switch change {
        case "window": changed.axNumber = b.number
        case "receiver": changed.element = UUID()
        case "observer": changed.liveObservation = UUID()
        case "axFrame": changed.axFrame = right
        case "cgFrame": changed.cgFrame = right
        case "display": changed.display = "another-display"
        case "unverified": changed.recoveryVerified = false
        default: break
        }
        let pair = AdmissionPair(first: firstRead ? changed : first, second: firstRead ? second : changed)
        #expect(WindowMonitor.matchesStagePreparation(pair, id: a, observer: incarnation, frame: left, desktop: desktop)
                == (change == "unchanged"))
    }

    @Test(arguments: ["confirmed", "replayed", "earlier", "newObserver", "newReceiver",
                      "lostObservation", "changedAX", "changedCG", "display", "minimum", "stageManager"])
    func aLandingNeedsTwoIndependentSamplesOfTheSameActualFrame(_ change: String) throws {
        let observer = UUID()
        var first = sample(at: 10)
        var second = sample(at: change == "replayed" ? 10 : change == "earlier" ? 9 : 10.01)
        first.liveObservation = observer
        second.liveObservation = observer
        first.recoveryVerified = true
        second.recoveryVerified = true
        switch change {
        case "newObserver": first.liveObservation = UUID()
        case "newReceiver": second.element = UUID()
        case "lostObservation": first.recoveryVerified = false
        case "changedAX": first.axFrame = right
        case "changedCG": second.cgFrame = right
        case "display": second.display = "other"
        case "minimum": first.minimum = nil
        case "stageManager": second.stageManager = true
        default: break
        }
        let pair = try? WindowMonitor.confirmedStageLanding(first, second, id: a, observer: observer,
                                                           frame: left, desktop: desktop)
        if change == "confirmed" {
            #expect(pair == AdmissionPair(first: first, second: second))
        } else {
            #expect(pair == nil)
        }
    }

    @Test func oldWireRequestsHaveNoPairAndExplicitWritesRetainTheTwoExactSlots() throws {
        let normal = OrdinaryWindowRequest(.write, pid: a.pid, launch: a.launch, bundle: "fixture", id: a,
                                           expected: left, destination: right)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let original = try encoder.encode(normal)
        #expect((try JSONSerialization.jsonObject(with: original) as? [String: Any])?["pairPlacement"] == nil)
        #expect(try decoder.decode(OrdinaryWindowRequest.self, from: original).pairPlacement == nil)
        let scoped = OrdinaryWindowRequest(.write, pid: a.pid, launch: a.launch, bundle: "fixture", id: a,
                                           expected: right, destination: left, pairPlacement: plan)
        let reopened = try decoder.decode(OrdinaryWindowRequest.self, from: encoder.encode(scoped))
        #expect(reopened.desktop == nil && reopened.pairPlacement == plan)
        #expect(try PairPlacementGeometry.companion(plan, for: a, destination: left) == b)
        #expect(try PairPlacementGeometry.companion(plan, for: b, destination: right) == a)
        #expect(throws: Refusal.self) { try PairPlacementGeometry.companion(plan, for: a, destination: right) }
        let reused = ManagedWindowID(pid: a.pid, launch: a.launch + 1, number: a.number, element: a.element)
        #expect(throws: Refusal.self) { try PairPlacementGeometry.companion(plan, for: reused, destination: left) }
        let sameCG = ManagedWindowID(pid: b.pid, launch: b.launch, number: a.number, element: b.element)
        let duplicate = OrdinaryWindowPairPlacement(desktop: desktop, left: a, right: sameCG, leftFrame: left, rightFrame: right)
        #expect(throws: Refusal.self) { try PairPlacementGeometry.companion(duplicate, for: a, destination: left) }
        let overlap = OrdinaryWindowPairPlacement(desktop: desktop, left: a, right: b, leftFrame: left, rightFrame: left)
        #expect(throws: Refusal.self) { try PairPlacementGeometry.companion(overlap, for: a, destination: left) }
    }

    @Test func onlyAffirmativelyUnpublishedAllowsTryingAnUnwitnessedSize() {
        let target = SurfaceRect(width: 500, height: 600)
        let actual = OrdinaryMinimumEvidence.classify(.success, size: CGSize(width: 650, height: 300), declared: nil)
        #expect(!actual.permits(target, lastPublished: nil))
        #expect(actual.permits(.init(width: 651, height: 300), lastPublished: nil))
        #expect(OrdinaryMinimumEvidence.classify(.attributeUnsupported, size: nil, declared: nil).permits(target, lastPublished: nil))
        #expect(OrdinaryMinimumEvidence.classify(.noValue, size: nil, declared: ["AXSize"]).permits(target, lastPublished: nil))
        for unknown in [OrdinaryMinimumEvidence.classify(.noValue, size: nil, declared: nil),
                        .classify(.noValue, size: nil, declared: ["AXMinSize"]), .classify(.cannotComplete, size: nil, declared: []),
                        .classify(.success, size: CGSize(width: CGFloat.nan, height: 400), declared: nil)] {
            #expect(!unknown.permits(target, lastPublished: nil))
        }
        let priorFloor = SurfaceRect(width: 650, height: 300)
        let allowedAfterWithdrawal = OrdinaryMinimumEvidence.unpublished.permits(target, lastPublished: priorFloor)
        #expect(allowedAfterWithdrawal == false)
    }

    @Test func bothMembersMustStayExclusiveOnTheCurrentOrdinarySpaceAndBothAppearOnceInItsList() {
        let record: [String:Any] = ["id64": UInt64(41), "type": 0, "uuid": desktop.uuid.uuidString]
        func matches(_ fa: [UInt64], _ fb: [UInt64], _ reverse: [UInt32], current: UInt64 = 41) -> Bool {
            let current: [String:Any] = ["id64": current, "type": 0, "uuid": desktop.uuid.uuidString]
            let row: [String:Any] = ["Display Identifier": "test", "Current Space": current, "Spaces": [record]]
            return OrdinaryDesktopMembership.pairMatches(a.number, b.number, on: desktop, inventory: [row],
                                                         forwardA: fa, forwardB: fb, reverse: reverse)
        }
        #expect(matches([41], [41], [44,9,45]))
        #expect(!matches([42], [41], [44,45]))
        #expect(!matches([41], [42], [44,45]))
        #expect(!matches([41], [41,42], [44,45]))
        #expect(!matches([41], [41], [44]))
        #expect(!matches([41], [41], [44,44,45]))
        #expect(!matches([41], [41], [44,45], current: 42))
    }

    @Test func wideShortOriginalAndNarrowTallReadbackNeverInventNarrowShortFloor() {
        let original = SurfaceRect(x: 32, y: 150, width: 900, height: 460)
        let split = SurfaceRect(x: 600, y: 40, width: 501, height: 780)
        var sizes = OrdinaryWitnessedSizes()
        sizes.original = original
        #expect(!sizes.allowsOrdinary(split, currentFloor: sizes.minimum(at: original)))
        sizes.confirmed(split)
        #expect(sizes.minimum(at: split) == .init(width: 501, height: 780))
        #expect(sizes.allowsOrdinary(split, currentFloor: sizes.minimum(at: split)))
        #expect(sizes.allowsOrdinary(original, currentFloor: sizes.minimum(at: split)))
        #expect(!sizes.allowsOrdinary(.init(width: 501, height: 460), currentFloor: sizes.minimum(at: split)))
        #expect(!sizes.allowsOrdinary(.init(width: 1, height: 1), currentFloor: sizes.minimum(at: split)))
    }

    @Test func everyRouteSubmitsOnlyTheRequestedSizeIncludingTheReturnToOriginal() {
        let initial = SurfaceRect(x: 32, y: 150, width: 900, height: 460)
        for (from, to) in [(initial,right),(right,initial),(left,right),(right,right)] {
            let route = PairPlacementGeometry.steps(from: from, to: to)
            var previous = from, resized = 0
            for next in route {
                let size = previous.width != next.width || previous.height != next.height
                let position = previous.x != next.x || previous.y != next.y
                #expect(size != position)
                if size { resized += 1; #expect(next.width == to.width && next.height == to.height) }
                #expect(next.x >= min(from.x,to.x) && next.y >= min(from.y,to.y))
                #expect(next.x+next.width <= max(from.x+from.width,to.x+to.width))
                #expect(next.y+next.height <= max(from.y+from.height,to.y+to.height))
                previous = next
            }
            #expect(previous == to)
            #expect(resized == ((from.width == to.width && from.height == to.height) ? 0 : 1))
        }
    }

    @Test func acceptedAXSetWithNoMovementClampMismatchedSourcesOrMissingNotificationIsNotAVerifiedStep() {
        func read(_ ax: SurfaceRect, _ cg: SurfaceRect, notices: Int) -> OrdinaryGeometryReadback {
            .assess(from: left, to: right, ax: ax, cg: cg, notifications: notices)
        }
        #expect(read(left,left,notices:1) == .pending)
        #expect(read(right,left,notices:1) == .pending)
        #expect(read(right,right,notices:0) == .pending)
        #expect(read(right,right,notices:2) == .pending)
        let clamped = SurfaceRect(x: right.x, y: right.y, width: right.width + 24, height: right.height)
        #expect(read(clamped,clamped,notices:1) == .unexpected)
        #expect(read(right,right,notices:1) == .confirmed)
    }

    @Test(arguments: [SurfaceRect(x: 0, y: 31, width: 778, height: 678),
                      SurfaceRect(x: 0, y: 31, width: 777, height: 679),
                      SurfaceRect(x: 0, y: 31, width: 777, height: 678)])
    func finalR4ResizeCanConfirmOnlyTheObservedInwardPoint(_ actual: SurfaceRect) {
        let before = SurfaceRect(x: 0, y: 31, width: 250, height: 202)
        let requested = SurfaceRect(x: 0, y: 31, width: 778, height: 679)
        #expect(OrdinaryGeometryReadback.matchesInwardSize(actual, requested: requested))
        #expect(OrdinaryGeometryReadback.assess(from: before, to: requested, ax: actual, cg: actual,
                                               notifications: 1, allowInwardSize: true) == .confirmed)
        #expect(OrdinaryGeometryReadback.assess(from: before, to: requested, ax: actual, cg: actual,
                                               notifications: 1) == .unexpected)
        for notices in [0, 2] {
            #expect(OrdinaryGeometryReadback.assess(from: before, to: requested, ax: actual, cg: actual,
                                                   notifications: notices, allowInwardSize: true) == .pending)
        }
        #expect(OrdinaryGeometryReadback.assess(from: before, to: requested, ax: requested, cg: actual,
                                               notifications: 1, allowInwardSize: true) == .pending)
    }

    @Test(arguments: [SurfaceRect(x: 0, y: 31, width: 389, height: 678),
                      SurfaceRect(x: 0, y: 31, width: 388, height: 679),
                      SurfaceRect(x: 0, y: 31, width: 388, height: 678)])
    func rightHalfR4ResizeThenMoveKeepsTheConfirmedInwardSize(_ actual: SurfaceRect) throws {
        let before = SurfaceRect(x: 0, y: 31, width: 778, height: 678)
        let target = SurfaceRect(x: 389, y: 31, width: 389, height: 679)
        let route = PairPlacementGeometry.steps(from: before, to: target)
        #expect(route == [.init(x: 0, y: 31, width: 389, height: 679), target])
        let resize = try #require(PairPlacementGeometry.nextStep(from: before, to: route[0],
            confirmed: before, allowInwardSize: true))
        #expect(OrdinaryGeometryReadback.assess(from: before, to: resize, ax: actual, cg: actual,
                                               notifications: 1, allowInwardSize: true) == .confirmed)
        let move = try #require(PairPlacementGeometry.nextStep(from: resize, to: target,
            confirmed: actual, allowInwardSize: true))
        #expect(move == .init(x: target.x, y: target.y, width: actual.width, height: actual.height))
        #expect(OrdinaryGeometryReadback.assess(from: actual, to: move, ax: move, cg: move,
                                               notifications: 1) == .confirmed)
        #expect(OrdinaryGeometryReadback.matchesInwardSize(move, requested: target))
        #expect(PairPlacementGeometry.nextStep(from: resize, to: target,
            confirmed: actual, allowInwardSize: false) == nil)
    }

    @Test(arguments: [SurfaceRect(x: 1, y: 31, width: 389, height: 678),
                      SurfaceRect(x: 0, y: 32, width: 389, height: 678),
                      SurfaceRect(x: 0, y: 31, width: 390, height: 679),
                      SurfaceRect(x: 0, y: 31, width: 389, height: 680),
                      SurfaceRect(x: 0, y: 31, width: 387, height: 678),
                      SurfaceRect(x: 0, y: 31, width: 389, height: 677)])
    func followingMoveCannotCarryAnUnconfirmedResize(_ actual: SurfaceRect) {
        let resized = SurfaceRect(x: 0, y: 31, width: 389, height: 679)
        let target = SurfaceRect(x: 389, y: 31, width: 389, height: 679)
        #expect(PairPlacementGeometry.nextStep(from: resized, to: target,
            confirmed: actual, allowInwardSize: true) == nil)
    }

    @Test func aFollowingResizeCannotReuseAnInwardSizeFromAnotherStep() {
        let resized = SurfaceRect(x: 0, y: 31, width: 389, height: 679)
        let actual = SurfaceRect(x: 0, y: 31, width: 389, height: 678)
        let anotherSize = SurfaceRect(x: 0, y: 31, width: 500, height: 679)
        #expect(PairPlacementGeometry.nextStep(from: resized, to: anotherSize,
            confirmed: actual, allowInwardSize: true) == nil)
    }

    @Test(arguments: [SurfaceRect(x: 1, y: 31, width: 778, height: 678),
                      SurfaceRect(x: 0, y: 32, width: 778, height: 678),
                      SurfaceRect(x: 0, y: 31, width: 779, height: 679),
                      SurfaceRect(x: 0, y: 31, width: 778, height: 680),
                      SurfaceRect(x: 0, y: 31, width: 776, height: 678),
                      SurfaceRect(x: 0, y: 31, width: 778, height: 677)])
    func finalR4ResizeRejectsMovedExpandedAndLargerClamps(_ actual: SurfaceRect) {
        let before = SurfaceRect(x: 0, y: 31, width: 250, height: 202)
        let requested = SurfaceRect(x: 0, y: 31, width: 778, height: 679)
        #expect(!OrdinaryGeometryReadback.matchesInwardSize(actual, requested: requested))
        #expect(OrdinaryGeometryReadback.assess(from: before, to: requested, ax: actual, cg: actual,
                                               notifications: 1, allowInwardSize: true) == .unexpected)
    }

    @Test func onePointInsetDoesNotMakeAnUnchangedOriginalAConfirmedResize() {
        let original = SurfaceRect(x: 0, y: 31, width: 778, height: 678)
        let requested = SurfaceRect(x: 0, y: 31, width: 778, height: 679)
        #expect(OrdinaryGeometryReadback.assess(from: original, to: requested, ax: original, cg: original,
                                               notifications: 1, allowInwardSize: true) == .pending)
    }
}
