import Foundation
import NearpaneCore
@testable import NearpaneUI
import Testing

@MainActor struct StageWindowMinimizationTransitionTests {
    private func display(id: String = "A", frame: SurfaceRect = .init(width: 1024, height: 768),
                         usable: SurfaceRect? = .init(x: 0, y: 31, width: 1024, height: 679),
                         scale: Double = 1, rotation: Int = 0) -> DisplayObservation {
        .init(id: id, frame: frame, rotationDegrees: rotation, backingScale: scale, usable: usable)
    }

    private func allows(_ old: [DisplayObservation], _ new: [DisplayObservation], separate: Bool = true) -> Bool {
        StageWindowEngineWitness.permitsMinimizationTopology(from: old, separateSpaces: true,
            to: new, currentSeparateSpaces: separate)
    }

    @Test(arguments: ["unchanged", "expanded", "display", "scale", "home"])
    func anIncompleteMinimizationRosterMayKeepOnlyItsOriginalNativeEnvironment(_ change: String) throws {
        let fixture = StageHostGroupProjectionTests()
        var previous = fixture.snapshot([fixture.window(8)], accessibility: .available)
        previous.displays = [display(id: fixture.display)]
        let request = DesktopReadRequest(session: previous.sessionID, revision: previous.revision + 1,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        var incomplete = fixture.snapshot([fixture.window(8)], complete: false, request: request, accessibility: .partial)
        incomplete.displays = change == "unchanged" ? previous.displays :
            [display(id: change == "display" ? UUID().uuidString : fixture.display,
                usable: .init(x: 0, y: 31, width: 1024, height: 680), scale: change == "scale" ? 2 : 1)]
        if change != "unchanged" { incomplete.topologyFingerprint = "expanded-usable-area" }
        if change == "home" {
            incomplete.scopes = [.init(id: "scope", displayID: fixture.display,
                records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
        }
        incomplete.native?.catalogIssues = ["windowRosterChanged"]
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let retained = Set([NativeSpaceWindow(pid: 614, birth: 3400, number: 8)])
        let minimizing = StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog(incomplete,
            after: previous, scope: scope, permissionsAvailable: true, retained: retained, minimizing: true)
        let idle = StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog(incomplete,
            after: previous, scope: scope, permissionsAvailable: true, retained: retained)
        #expect(minimizing == (change == "unchanged" || change == "expanded"))
        #expect(idle == (change == "unchanged"))
        #expect(incomplete.native?.catalogComplete == false)
        #expect(StageWindowEngineWitness.homeCatalog(incomplete, display: fixture.display, space: fixture.space,
            session: previous.sessionID, topology: incomplete.topologyFingerprint) == nil)
    }

    @Test func aCompleteSecondPostMayOnlySupplyTheExactOriginalMinimizedCue() {
        let visible = StageWindowState(window: .init(pid: 42, birth: 17, number: 100), lifetime: UUID(),
            frame: .init(x: 120, y: 386, width: 250, height: 202), visibility: .visible)
        func allows(_ latest: StageWindowState?) -> Bool {
            StageWindowEngineHost.minimizationCueMatches(original: visible, latest: latest)
        }
        var minimized = visible; minimized.visibility = .minimized
        #expect(allows(visible) && allows(minimized))
        #expect(!allows(nil))
        var changedFrame = minimized; changedFrame.frame.x += 1
        #expect(!allows(changedFrame))
        let newLifetime = StageWindowState(window: visible.window, lifetime: UUID(), frame: visible.frame, visibility: .minimized)
        let reusedNumber = StageWindowState(window: .init(pid: 42, birth: 18, number: 100), lifetime: visible.lifetime,
            frame: visible.frame, visibility: .minimized)
        #expect(allows(newLifetime) == false)
        #expect(allows(reusedNumber) == false)
        var hidden = minimized; hidden.hiddenSpaceID = 99
        #expect(!allows(hidden))
        for other in [StageWindowState.Visibility.parked, .orderedOut, .stageSpace] {
            var changed = visible; changed.visibility = other
            #expect(!allows(changed))
        }
        #expect(!StageWindowEngineHost.minimizationCueMatches(original: minimized, latest: minimized))
    }

    @Test func idleNoticeCapturesOnlyTheExactPreviouslyVisibleFocusedWholeSample() {
        let scope = StageGroupScope(display: UUID(), nativeSpace: UUID()), generation = UUID()
        let visible = StageWindowState(window: .init(pid: 42, birth: 17, number: 100), lifetime: UUID(),
            frame: .init(x: 120, y: 386, width: 250, height: 202), visibility: .visible)
        let intent = StageWindowMinimization(event: UUID(), window: visible.window, lifetime: visible.lifetime)
        func sample(_ state: StageWindowState, focus: NativeSpaceWindow?, foreign: StageGroupScope? = nil,
                    work: SurfaceRect = .init(x: 0, y: 31, width: 1024, height: 679)) -> StageWindowSample {
            .init(scope: scope, generation: generation, sequence: 25, workArea: work,
                windows: [state.window: state], focus: focus, nativeID: 12,
                foreignFocusScope: foreign, frontToBack: [state.window])
        }
        func allows(_ state: StageWindowSample, _ event: StageWindowMinimization? = nil) -> Bool {
            StageWindowEngineWitness.minimizationBaselineHasVisibleTarget(state, intent: event ?? intent)
        }
        let original = sample(visible, focus: visible.window)
        #expect(allows(original))
        var minimized = visible; minimized.visibility = .minimized
        #expect(!allows(sample(minimized, focus: nil)))
        #expect(!allows(sample(visible, focus: nil)))
        #expect(!allows(sample(visible, focus: .init(pid: 43, birth: 17, number: 101))))
        #expect(!allows(sample(visible, focus: visible.window, foreign: .init(display: UUID(), nativeSpace: UUID()))))
        var hidden = visible; hidden.hiddenSpaceID = 99
        #expect(!allows(sample(hidden, focus: visible.window)))
        let replaced = StageWindowMinimization(event: intent.event, window: visible.window, lifetime: UUID())
        let physical = StageWindowMinimization(event: intent.event, window: visible.window, lifetime: visible.lifetime,
                                              source: .physicalTransition)
        #expect(allows(original, replaced) == false)
        #expect(allows(original, physical) == false)
        #expect(!allows(sample(visible, focus: visible.window, work: .init(width: 0, height: 679))))
    }

    @Test(arguments: ["minimized", "unreadable", "onscreen", "restored", "noWitness", "replacedLifetime", "replacedProcess"])
    func aFirstOriginalNoticeUsesTheCompletedWitnessWithoutARegistrationSnapshot(_ change: String) {
        let visible = StageWindowState(window: .init(pid: 42, birth: 17, number: 100), lifetime: UUID(),
            frame: .init(x: 120, y: 386, width: 250, height: 202), visibility: .visible)
        let window = NativeSpaceWindow(pid: visible.window.pid,
            birth: change == "replacedProcess" ? 18 : visible.window.birth, number: visible.window.number)
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        let intent = StageWindowMinimization(event: UUID(), window: window,
            lifetime: change == "replacedLifetime" ? UUID() : visible.lifetime)
        let sample = StageWindowSample(scope: .init(display: UUID(), nativeSpace: UUID()), generation: UUID(),
            sequence: 25, workArea: .init(width: 1024, height: 768),
            windows: change == "noWitness" ? [:] : [visible.window: visible], focus: visible.window)
        var order = IndependentStageMinimizeOrder()
        #expect(!order.hasVisibleOriginal(key))

        // The original notice reaches Host before its independent read returns.
        // Only the completed same-window Witness can supply that visible arm;
        // subscription itself supplied no initial snapshot.
        if StageWindowEngineWitness.minimizationBaselineHasVisibleTarget(sample, intent: intent) {
            let snapshotRequested = order.observe(key, event: .snapshot, minimized: false, onscreen: true)
            #expect(!snapshotRequested)
        }
        let readback: (minimized: Bool, onscreen: Bool)? = change == "unreadable" ? nil :
            (change != "restored", change == "onscreen" || change == "restored")
        let requested = readback.map {
            order.observe(key, event: .miniaturized, minimized: $0.minimized, onscreen: $0.onscreen)
        } ?? false
        #expect(requested == (change == "minimized"))
        if requested {
            let repeatedRequest = order.observe(key, event: .miniaturized, minimized: true, onscreen: false)
            #expect(!repeatedRequest)
        }
    }

    @Test func confirmedNoticeWithoutVisibleBaselineCanRetireOnlyAtItsUnchangedTopology() {
        let window = NativeSpaceWindow(pid: 42, birth: 17, number: 100), lifetime = UUID()
        let intent = StageWindowMinimization(event: UUID(), window: window, lifetime: lifetime)
        let accepted = [display()]
        func allows(_ current: [DisplayObservation]?, confirmed: Bool = true,
                    baseline: StageWindowSample? = nil, event: StageWindowMinimization? = nil,
                    separate: Bool? = true) -> Bool {
            StageWindowEngineHost.permitsUnpromotedMinimizationRetirement(event ?? intent, confirmed: confirmed,
                baseline: baseline, from: accepted, separateSpaces: true,
                to: current, currentSeparateSpaces: separate)
        }
        #expect(allows(accepted))
        #expect(!allows(accepted, confirmed: false))
        #expect(!allows(nil))
        #expect(!allows(accepted, separate: nil))
        #expect(!allows(accepted, separate: false))
        #expect(!allows(accepted, event: .init(event: intent.event, window: window, lifetime: lifetime, source: .physicalTransition)))
        let baseline = StageWindowSample(scope: .init(display: UUID(), nativeSpace: UUID()), generation: UUID(),
            sequence: 25, workArea: .init(width: 1024, height: 679), windows: [:], focus: window)
        #expect(!allows(accepted, baseline: baseline)) // Existing baselines require their original revalidation.
        #expect(!allows([display(usable: .init(x: 0, y: 31, width: 1024, height: 680))]))
        #expect(!allows([display(usable: .init(x: 0, y: 31, width: 1024, height: 678))]))
        #expect(!allows([display(scale: 2)]))
        #expect(!allows([display(id: "B")]))
    }

    @Test(arguments: ["self-focus", "onscreen", "settled", "lifetime", "pid", "birth", "number", "membership",
                      "frame", "minimized", "visible-baseline", "hidden-baseline", "home-claim", "no-claim", "wrong-scope"])
    func onlyTheExactHiddenRetirementMayRequestAVisibilityClassificationResample(_ change: String) {
        let window = NativeSpaceWindow(pid: 42, birth: 17, number: 100), lifetime = UUID()
        let event = StageWindowMinimization(event: UUID(), window: window, lifetime: lifetime)
        let frame = SurfaceRect(x: 120, y: 386, width: 250, height: 202)
        var before = StageWindowState(window: window, lifetime: lifetime, frame: frame, visibility: .minimized)
        if change == "visible-baseline" { before.visibility = .visible }
        if change == "hidden-baseline" { before.hiddenSpaceID = 44 }
        var observedFrame = frame
        if change == "frame" { observedFrame.x += 1 }
        let observed = StageWindowPhysicalObservation(id: .init(pid: change == "pid" ? 43 : 42,
            launch: change == "birth" ? 18 : 17, number: change == "number" ? 101 : 100, element: UUID()),
            frame: observedFrame, membership: change == "membership" ? 45 : 44,
            onscreen: change == "onscreen", minimized: change == "minimized",
            focus: ["onscreen", "settled"].contains(change) ? nil : window)
        let claim: StageWindowEngineWitness.VisibilityClaim? = change == "no-claim" ? nil :
            .init(backend: .spaces, frame: frame, member: change == "home-claim" ? 12 : 44)
        let allowed = StageWindowEngineWitness.mayResampleMinimizationClassification(observed, claim: claim, home: 12,
            intent: event, lifetime: change == "lifetime" ? UUID() : lifetime, before: before,
            within: .init(purpose: change == "wrong-scope" ? .witness : .hide))
        #expect(allowed == ["self-focus", "onscreen"].contains(change))
        if allowed {
            #expect(throws: StageSwitchError.incomplete) {
                try StageWindowEngineWitness.classify(observed, claim: claim, home: 12,
                    display: display(), displays: [display()], listedAtHome: false)
            }
        }
    }

    @Test func usableExpansionRetainsEveryPreviouslyUsablePoint() {
        let old = display()
        let expanded = display(usable: .init(x: 0, y: 31, width: 1024, height: 680))
        #expect(allows([old], [old]))
        #expect(allows([old], [expanded]))
        #expect(!allows([expanded], [old]))
        #expect(!allows([old], [display(usable: .init(x: 0, y: 32, width: 1024, height: 680))]))
        #expect(!allows([old], [display(usable: .init(x: 1, y: 31, width: 1023, height: 680))]))
    }

    @Test func physicalDisplayChangesCannotBecomeUsableAreaRevalidation() {
        let old = [display()]
        #expect(!allows(old, [display(frame: .init(x: 1, width: 1024, height: 768))]))
        #expect(!allows(old, [display(frame: .init(width: 1025, height: 768))]))
        #expect(!allows(old, [display(scale: 2)]))
        #expect(!allows(old, [display(rotation: 90)]))
        #expect(!allows(old, [display(id: "B")]))
        #expect(!allows(old, old, separate: false))
        #expect(!allows(old, []))
        #expect(!allows([], []))
        #expect(!allows(old, old + old))
    }

    @Test func clearMinimizeMayOnlyReturnToItsExactOriginalUsableTopology() {
        let original = [display()], promoted = [display(usable: .init(x: 0, y: 31, width: 1024, height: 680))]
        func returns(_ current: [DisplayObservation], original saved: [DisplayObservation]? = nil,
                     separate: Bool = true) -> Bool {
            StageWindowEngineWitness.permitsMinimizationRetirementTopology(from: promoted, separateSpaces: true,
                original: saved ?? original, originalSeparateSpaces: true,
                to: current, currentSeparateSpaces: separate)
        }
        #expect(returns(original))
        #expect(!allows(promoted, original)) // Normal transitions still cannot shrink.
        #expect(!returns(promoted)) // This seam proves the original return only.
        #expect(!returns([display(usable: .init(x: 0, y: 31, width: 1024, height: 678))]))
        #expect(!returns([display(usable: .init(x: 0, y: 32, width: 1024, height: 679))]))
        #expect(!returns([display(scale: 2)]))
        #expect(!returns([display(rotation: 90)]))
        #expect(!returns([display(id: "B")]))
        #expect(!returns([display(frame: .init(x: 1, width: 1024, height: 768))]))
        #expect(!returns(original, separate: false))
        #expect(!returns([], original: []))
        #expect(!returns(original + original, original: original + original))
        let invalid = [display(usable: .init(x: 0, y: -1, width: 1024, height: 679))]
        #expect(!returns(invalid, original: invalid))
    }

    @Test func invalidOrOutsideUsableGeometryIsRejectedOnEveryDisplay() {
        let old = display()
        #expect(!allows([old], [display(usable: nil)]))
        #expect(!allows([old], [display(usable: .init(x: 0, y: 31, width: 1024, height: 738))]))
        #expect(!allows([old], [display(usable: .init(x: -1, y: 31, width: 1025, height: 680))]))
        #expect(!allows([old], [display(usable: .init(x: 0, y: 31, width: .infinity, height: 680))]))
        let left = display(id: "B", frame: .init(x: -1024, width: 1024, height: 768))
        let leftExpanded = display(id: "B", frame: .init(x: -1024, width: 1024, height: 768),
            usable: .init(x: 0, y: 30, width: 1024, height: 680))
        #expect(allows([old, left], [old, leftExpanded]))
        #expect(!allows([old, left], [leftExpanded, old]))
        #expect(!allows([old, old], [old, old]))
    }

    private struct Context: Equatable {
        var revision: UInt64 = 1
        var navigation = UUID(), originalRegistration = UUID(), lifetime = UUID(), owner = UUID()
        var input: [UInt32] = [0, 0]
        var permitted = true
    }
    enum Revocation: CaseIterable, Sendable { case revision, navigation, input, originalRegistration, lifetime, owner, permission }

    @Test(arguments: Revocation.allCases)
    func aLateGoodOriginalReadCannotRecreateTheCapturedContext(_ change: Revocation) async {
        var context = Context()
        let captured = context
        var reads = 0
        let result = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { context == captured }) {
            reads += 1
            await Task.yield()
            switch change {
            case .revision: context.revision += 1
            case .navigation: context.navigation = UUID()
            case .input: context.input[0] += 1
            case .originalRegistration: context.originalRegistration = UUID()
            case .lifetime: context.lifetime = UUID()
            case .owner: context.owner = UUID()
            case .permission: context.permitted = false
            }
            return .minimized
        }
        #expect(reads == 1)
        #expect(result == .rejected)
    }

    @Test func revokedContextDoesNotIssueAProbeAndUnknownPhysicalStateDoesNotCreateACandidate() async {
        var reads = 0
        let revoked = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { false }) {
            reads += 1; return .minimized
        }
        #expect(revoked == .rejected && reads == 0)
        let unavailable = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { true }) {
            reads += 1; await Task.yield(); return .unavailable
        }
        #expect(unavailable == .unavailable && reads == 1)
        let candidate = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { true }) {
            reads += 1; await Task.yield(); return .minimized
        }
        #expect(candidate == .minimized && reads == 2)
    }

    @Test(arguments: [false, true])
    func onlyAnIndependentJoinedNoticeCanCompleteAnUnreadableProbe(_ beforeProbeReturns: Bool) async {
        var now: TimeInterval = 100.314
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { now })
        let event = UUID()
        if beforeProbeReturns {
            #expect(cue.join(event))
            #expect(cue.complete(event, positive: true))
        }
        var finished = false
        let action = Task {
            let result = await cue.resolve(.unavailable, current: { true })
            finished = true
            return result
        }
        if !beforeProbeReturns {
            while !cue.isWaiting && !finished { await Task.yield() }
            #expect(cue.isWaiting && cue.result == nil)
            // The native failure arrived 26 ms before its original AX notice.
            // A deterministic clock preserves that ordering under loaded CI.
            now += 0.026
            #expect(cue.join(event))
            #expect(cue.result == nil && cue.isWaiting)
            now += 0.026
            #expect(cue.complete(event, positive: true))
        }
        #expect(await action.value)
        #expect(!cue.isWaiting && cue.event == event && cue.result == true)
    }

    @Test func aRealNegativeProbeCannotBeOverriddenByAnEarlierPositiveNotice() async {
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { 100.3 }), event = UUID()
        #expect(cue.join(event))
        #expect(cue.complete(event, positive: true))
        #expect(!(await cue.resolve(.rejected, current: { true })))
        #expect(!cue.isWaiting)
    }

    @Test(arguments: [IndependentStageMinimizeObserver.TransitionProbe.minimized, .unavailable, .rejected])
    func anIndependentNegativeNoticeAlwaysRejectsTheCue(_ probe: IndependentStageMinimizeObserver.TransitionProbe) async {
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { 100.3 }), event = UUID()
        #expect(cue.join(event))
        #expect(cue.complete(event, positive: false))
        #expect(!(await cue.resolve(probe, current: { true })))
        #expect(!cue.isWaiting)
    }

    @Test func onlyTheOnceJoinedEventCanCompleteItsOwnCue() async {
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { 100.3 }), event = UUID()
        #expect(cue.join(event))
        #expect(!cue.join(UUID()))
        #expect(!cue.complete(UUID(), positive: true))
        #expect(cue.result == nil)
        #expect(cue.complete(event, positive: true))
        #expect(!cue.complete(event, positive: false))
        #expect(!cue.complete(UUID(), positive: false))
        #expect(await cue.resolve(.unavailable, current: { true }))
        #expect(cue.result == true && !cue.isWaiting)
    }

    @Test(arguments: ["context", "cancel", "stop", "deadline", "notice-without-read"])
    func waitingForANoticeCannotOutliveItsOriginalContextOrBudget(_ boundary: String) async {
        var now: TimeInterval = 100.314, current = true, finished = false
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { now }), event = UUID()
        let action = Task {
            let result = await cue.resolve(.unavailable, current: { current })
            finished = true
            return result
        }
        while !cue.isWaiting && !finished { await Task.yield() }
        #expect(cue.isWaiting)
        switch boundary {
        case "context": current = false
        case "cancel": action.cancel()
        case "stop": cue.cancel()
        case "notice-without-read":
            #expect(cue.join(event))
            now = 100.5
        default: now = 100.5
        }
        #expect(!(await action.value))
        #expect(!cue.isWaiting && cue.cancelled)
        #expect(!cue.join(event))
        #expect(!cue.complete(event, positive: true))
    }

    @Test func aNoticeNeverRestartsTheFirstProbeDeadline() async {
        var now: TimeInterval = 100.49
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { now }), event = UUID()
        #expect(cue.join(event))
        #expect(cue.complete(event, positive: true))
        now = 100.501
        #expect(!(await cue.resolve(.unavailable, current: { true })))
        #expect(!(await cue.resolve(.minimized, current: { true })))
        #expect(!cue.isWaiting && cue.deadline == 100.5)
    }

    @Test(.timeLimit(.minutes(1)))
    func aScreenTurnInstallsOnePendingProbeBeforeTheSealedReadCanResume() async {
        var now: TimeInterval = 100, starts = 0, ends = 0, installed = false
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { now })
        let intent = StageWindowMinimization(event: UUID(), window: .init(pid: 42, birth: 17, number: 100),
            lifetime: UUID(), source: .physicalTransition)
        let observation = StageFinalMinimizationRead(current: { true }, begin: {
            starts += 1; installed = true
            return Task {
                await cue.resolve(.unavailable, current: { true }) ? intent : nil
            }
        }, end: { ends += 1; cue.cancel() })
        // The native task has not had a MainActor turn yet. Admission is already
        // closed by the synchronous pending installation, not by a later Task.
        #expect(observation.beginObservation() && installed && starts == 1)
        #expect(!cue.isWaiting && cue.result == nil)
        #expect(observation.beginObservation() && starts == 1)
        var finished = false
        let joined = Task {
            let result = await observation.observe()
            finished = true
            return result
        }
        while !cue.isWaiting && !finished { await Task.yield() }
        #expect(cue.isWaiting && !finished && starts == 1)
        let originalNotice = UUID()
        now += 0.026
        #expect(cue.join(originalNotice))
        now += 0.026
        #expect(cue.complete(originalNotice, positive: true))
        #expect(await joined.value == intent)
        #expect(await observation.observe() == intent && starts == 1)
        #expect(cue.deadline == 100.5 && intent.source == .physicalTransition)
        observation.finish(); observation.finish()
        #expect(ends == 1 && !observation.beginObservation() && starts == 1)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["context", "scope-end", "cancel"])
    func aPrearmedReadCannotWaitBeyondItsCapturedContextOrStartAnotherProbe(_ boundary: String) async {
        var current = true, starts = 0, ends = 0, finished = false
        let cue = StageWindowEngineHost.MinimizationNoticeCue(deadline: 100.5, clock: { 100.2 })
        let observation = StageFinalMinimizationRead(current: { current }, begin: {
            starts += 1
            return Task {
                _ = await cue.resolve(.unavailable, current: { current })
                return nil
            }
        }, end: { ends += 1; cue.cancel() })
        #expect(observation.beginObservation())
        let joined = Task {
            let result = await observation.observe()
            finished = true
            return result
        }
        while !cue.isWaiting && !finished { await Task.yield() }
        #expect(cue.isWaiting && starts == 1)
        switch boundary {
        case "context": current = false
        case "scope-end": observation.finish()
        default: joined.cancel()
        }
        #expect(await joined.value == nil)
        observation.finish()
        #expect(ends == 1 && starts == 1 && !observation.beginObservation())
        #expect(!cue.isWaiting && !cue.join(UUID()))
    }

    @Test func aRejectedPrearmedStartCannotMintAnotherObservationBudget() async {
        var starts = 0, ends = 0
        let observation = StageFinalMinimizationRead(current: { true }, begin: {
            starts += 1; return nil
        }, end: { ends += 1 })
        #expect(!observation.beginObservation())
        #expect(await observation.observe() == nil)
        #expect(!observation.beginObservation() && starts == 1)
        observation.finish(); observation.finish()
        #expect(ends == 1)
    }
}
