import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class EditQueueSignal {
    private let stream = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    func changed() { stream.continuation.yield(()) }
    func until(_ predicate: () -> Bool) async throws {
        var iterator = stream.stream.makeAsyncIterator()
        while !predicate() {
            guard await iterator.next() != nil else { throw CancellationError() }
        }
    }
}

@MainActor private final class EditQueueLatch {
    private var opened = false
    private let stream = AsyncStream<Void>.makeStream()
    func wait() async {
        guard !opened else { return }
        var iterator = stream.stream.makeAsyncIterator()
        _ = await iterator.next()
    }
    func open() { opened = true; stream.continuation.yield(()); stream.continuation.finish() }
}

@MainActor private final class EditQueueActivity {
    let signal = EditQueueSignal()
    var begun = 0, ended = 0
    lazy var navigation = NativeSidebarNavigation(beginUserActivity: { [self] in
        begun += 1
        return { self.ended += 1; self.signal.changed() }
    })
}

@MainActor @Suite(.serialized) struct StageHostGroupEditQueueTests {
    private nonisolated func failed(_ outcome: Result<Void, Error>) -> Bool {
        if case .failure = outcome { return true }
        return false
    }

    private func displaySelectionWindow(_ fixture: StageHostGroupProjectionTests, change: String = "") -> WindowObservation {
        var window = fixture.window(change == "number" ? 9 : 8,
            membership: change == "membership" ? .known(recordIDs: ["4", "5"]) : nil)
        window.metadata = .init(number: change == "number" ? 9 : 8, pid: change == "pid" ? 615 : 614,
            launchMicroseconds: change == "birth" ? 3401 : 3400, element: nil, globalFrame: fixture.rect, frontToBack: 0,
            minimized: change == "minimized", fullScreen: change == "fullscreen", isOnscreen: change != "offscreen",
            onActiveDesktop: true, overviewSpaceID: "4", overviewOrdinaryRole: true)
        return window
    }

    private func displaySelection(_ fixture: StageHostGroupProjectionTests, before: DesktopSnapshot) throws -> NativeSidebarMember {
        let source = NativeSidebarDestination(session: before.sessionID, topology: before.topologyFingerprint,
            display: fixture.display, space: "4", uuid: fixture.space)
        return try #require(NativeSidebarMember(displaySelectionWindow(fixture), source: source))
    }

    private func returnedSelection(_ fixture: StageHostGroupProjectionTests, before: DesktopSnapshot,
                                   original: AnyObject) throws -> StageWindowEngineHost.OwnedMemberSelection {
        let source = try displaySelection(fixture, before: before)
        let generation = UUID(), member = UUID(), scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let window = NativeSpaceWindow(pid: source.key.pid, birth: source.key.birth, number: source.key.number)
        let owner = StageEngineOwner(spacesCandidate: .init(osBuild: "fixture", engineRevision: "fixture", hostCDHash: "fixture",
            hardware: "fixture", topology: "fixture", windowClass: "ordinary", sipEnabled: true), generation: generation, evidence: UUID())
        return .init(owner: owner, session: ObjectIdentifier(original), revision: 1, group: UUID(), member: member,
            members: [member: window], identity: .init(generation: generation, scope: scope, session: before.sessionID,
                topology: before.topologyFingerprint, home: 4, window: window, lifetime: UUID(), original: ObjectIdentifier(original)))
    }

    @Test(arguments: ["none", "newInput", "missingPhysical", "changedFrame", "recycledLifetime", "home", "session", "oldSequence"])
    func returningToAQueuedSelectionRequiresTwoFreshStablePhysicalSamples(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests(), original = EditQueueLatch()
        let before = fixture.snapshot([displaySelectionWindow(fixture)], accessibility: .available)
        let selected = try returnedSelection(fixture, before: before, original: original)
        var current = true, reads = 0, samples = 0, completed = false
        do {
            _ = try await StageWindowEngineHost.readReturnedSelection(selected, current: { current }, read: { _ in
                reads += 1
                // This fixture represents a new asynchronous native directory,
                // not a same-clock snapshot reused across the freshness boundary.
                try? await Task.sleep(for: .milliseconds(1))
                if change == "newInput" { current = false }
                return fixture.snapshot([displaySelectionWindow(fixture)], request: .init(
                    session: change == "session" ? UUID() : before.sessionID,
                    revision: before.revision + UInt64(reads), parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
                    accessibility: .available)
            }, sample: { _ in
                samples += 1
                if change == "missingPhysical" { return nil }
                var frame = fixture.rect
                if change == "changedFrame", samples == 2 { frame.width -= 1 }
                let state = StageWindowState(window: selected.identity.window,
                    lifetime: change == "recycledLifetime" && samples == 2 ? UUID() : selected.identity.lifetime,
                    frame: frame, visibility: .visible)
                return .init(scope: selected.identity.scope, generation: selected.owner.generation,
                    sequence: change == "oldSequence" ? 1 : UInt64(samples), workArea: .init(width: 900, height: 700),
                    windows: [state.window: state], focus: nil, nativeID: change == "home" ? 5 : 4)
            })
            completed = true
        } catch { #expect(error as? StageSwitchError == .interrupted) }
        #expect(completed == (change == "none"))
        if completed { #expect(reads == 2 && samples == 2) }
        if change == "newInput" || change == "session" { #expect(reads == 1 && samples == 0) }
        if change == "missingPhysical" || change == "home" { #expect(reads == 1 && samples == 1) }
    }

    @Test(arguments: ["home", "returnStillMoving", "ownerStillHidden", "stillMinimized", "missingPhysical", "newInput"])
    func aPostInputReturnDirectoryCanSupplyOnlyTheFirstIndependentSample(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests(), original = EditQueueLatch()
        let before = fixture.snapshot([displaySelectionWindow(fixture)], accessibility: .available)
        let selected = try returnedSelection(fixture, before: before, original: original)
        let row: WindowObservation
        switch change {
        case "returnStillMoving":
            var away = fixture.window(8, member: "88")
            // This directory still places the original away from home. It must
            // not also claim an overview match to the current ordinary Space.
            away.metadata = .init(number: 8, pid: 614, launchMicroseconds: 3400, element: nil,
                globalFrame: fixture.rect, frontToBack: 0, minimized: false, fullScreen: false,
                isOnscreen: true, onActiveDesktop: false, overviewSpaceID: nil, overviewOrdinaryRole: true)
            row = away
        case "ownerStillHidden": row = displaySelectionWindow(fixture, change: "offscreen")
        case "stillMinimized": row = displaySelectionWindow(fixture, change: "minimized")
        default: row = displaySelectionWindow(fixture)
        }
        var borrowed = fixture.snapshot([row], request: .init(session: before.sessionID,
                revision: before.revision + 1, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
            accessibility: .available)
        if change == "returnStillMoving" {
            let scope = try #require(borrowed.scopes.first)
            borrowed.scopes = [.init(id: scope.id, displayID: scope.displayID, records: scope.records +
                [.init(id: "88", isCurrent: false, ordinaryUUID: UUID())])]
        }
        #expect(borrowed.isStructurallyValid)
        let input = NativeSidebarNavigation.R4InitialReadBoundary(stamp: .init(job: UUID(), epoch: UUID()),
            date: borrowed.sampledFrom.addingTimeInterval(-0.1),
            uptime: try #require(borrowed.native).beganUptime - 0.1, input: [])
        var current = true, reads = 0, samples = 0, completed = false
        var sampledRevisions = [UInt64](), physicalSequences = [UInt64]()
        do {
            let final = try await StageWindowEngineHost.readReturnedSelection(selected, afterSelection: input,
                current: { current }, read: { boundary in
                    reads += 1
                    if reads == 1 {
                        #expect(boundary == input)
                        if change == "newInput" { current = false }
                        return borrowed
                    }
                    // Neither a rejected offer nor the second physical sample
                    // can reuse the original input's earlier native directory.
                    #expect(boundary == nil)
                    await Task.yield()
                    return fixture.snapshot([displaySelectionWindow(fixture)], request: .init(session: before.sessionID,
                        revision: before.revision + UInt64(reads), parentPID: 1, fixtureWindows: nil,
                        anchors: [], experimentalSpaces: false), accessibility: .available)
                }, sample: { snapshot in
                    samples += 1
                    sampledRevisions.append(snapshot.revision)
                    if change == "missingPhysical", samples == 1 { return nil }
                    // Even a later positive AX return cannot replace an older
                    // directory's contrary Space or visible/minimized evidence.
                    let state = StageWindowState(window: selected.identity.window, lifetime: selected.identity.lifetime,
                        frame: fixture.rect, visibility: .visible)
                    physicalSequences.append(UInt64(samples))
                    return .init(scope: selected.identity.scope, generation: selected.owner.generation,
                        sequence: UInt64(samples), workArea: .init(width: 900, height: 700),
                        windows: [state.window: state], focus: nil, nativeID: 4)
                })
            #expect(final.revision == before.revision + UInt64(reads))
            completed = true
        } catch { #expect(error as? StageSwitchError == .interrupted) }
        #expect(completed == (change != "newInput"))
        if change == "home" {
            #expect(reads == 2 && samples == 2)
            #expect(sampledRevisions == [before.revision + 1, before.revision + 2])
        }
        if ["returnStillMoving", "ownerStillHidden", "stillMinimized", "missingPhysical"].contains(change) {
            #expect(reads == 3)
            // The rejected offer may fail its catalog before any AX sample.
            // Both accepted samples must still come from the two new reads.
            #expect(Array(sampledRevisions.suffix(2)) == [before.revision + 2, before.revision + 3])
            #expect(sampledRevisions.dropLast(2).count <= 1)
            #expect(sampledRevisions.dropLast(2).allSatisfy { $0 == before.revision + 1 })
            let finalSequences = Array(physicalSequences.suffix(2))
            try #require(finalSequences.count == 2)
            #expect(finalSequences[0] < finalSequences[1])
        }
        if change == "missingPhysical" { #expect(samples == 3 && physicalSequences == [2, 3]) }
        if change == "newInput" { #expect(reads == 1 && samples == 0) }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func theLatestQueuedChoiceWaitsForActualReturnAndNeverUsesAWorkerExitAlone(workerOnly: Bool) async throws {
        let fixture = StageHostGroupProjectionTests(), hold = EditQueueLatch(), signal = EditQueueSignal()
        let before = fixture.snapshot([displaySelectionWindow(fixture)], accessibility: .available)
        let selected = try returnedSelection(fixture, before: before, original: hold)
        let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
        defer { hold.open(); navigation.setDispatchAvailable(false) }
        var entered = false, workerExited = false, returned = false, discardedRan = false
        var finished = false, picked = false, reads = 0
        navigation.submit(stage: true) { _ in
            // The original partially issued command cannot lend its writer to
            // the next click. Its existing return continues before dequeue.
            entered = true; workerExited = true; signal.changed()
            await hold.wait()
            returned = !workerOnly
        }
        try await signal.until { entered }
        navigation.submit(stage: true) { _ in discardedRan = true }
        navigation.submit(stage: true, outcome: { _ in finished = true; signal.changed() }) { token in
            guard returned else { throw StageSwitchError.recoveryRequired }
            _ = try await StageWindowEngineHost.readReturnedSelection(selected, current: { navigation.isCurrent(token) }, read: { _ in
                reads += 1
                try? await Task.sleep(for: .milliseconds(1))
                return fixture.snapshot([displaySelectionWindow(fixture)], request: .init(session: before.sessionID,
                    revision: before.revision + UInt64(reads), parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
                    accessibility: .available)
            }, sample: { _ in
                let state = StageWindowState(window: selected.identity.window, lifetime: selected.identity.lifetime,
                    frame: fixture.rect, visibility: .visible)
                return .init(scope: selected.identity.scope, generation: selected.owner.generation, sequence: UInt64(reads),
                    workArea: .init(width: 900, height: 700), windows: [state.window: state], focus: nil, nativeID: 4)
            })
            picked = navigation.isCurrent(token)
        }
        #expect(workerExited && !returned && !picked && reads == 0)
        hold.open()
        try await signal.until { finished }
        #expect(!discardedRan && picked == !workerOnly && reads == (workerOnly ? 0 : 2))
    }

    @Test(.timeLimit(.minutes(1)))
    func anotherDisplayIsReadOnlyAfterTheOriginalReturnActuallyCompletes() async throws {
        let fixture = StageHostGroupProjectionTests()
        let before = fixture.snapshot([displaySelectionWindow(fixture)], accessibility: .available)
        let member = try displaySelection(fixture, before: before)
        let hold = EditQueueLatch(), signal = EditQueueSignal()
        defer { hold.open() }
        var returning = false, returned = false, reads = 0
        let task = Task {
            try await StageWindowEngineHost.readAfterDisplayReturn(member, current: { true }, returnWindows: {
                returning = true; signal.changed(); await hold.wait()
                returned = true
                return true
            }, read: {
                #expect(returned)
                reads += 1
                return fixture.snapshot([displaySelectionWindow(fixture)], request: .init(session: before.sessionID,
                    revision: before.revision + 1, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
                    accessibility: .available)
            })
        }
        defer { task.cancel() }
        try await signal.until { returning }
        #expect(!returned && reads == 0)
        hold.open()
        let fresh = try await task.value
        #expect(returned && reads == 1 && fresh.revision > before.revision)
        #expect(member.resolve(fresh)?.metadata?.launchMicroseconds == member.key.birth)
    }

    @Test(arguments: ["beforeReturn", "duringReturn", "duringRead", "returnUnconfirmed"])
    func aDisplayHandoffCannotContinueAfterNewInputOrAnUnconfirmedReturn(_ boundary: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let before = fixture.snapshot([displaySelectionWindow(fixture)], accessibility: .available)
        let member = try displaySelection(fixture, before: before)
        let originalInput: [UInt32] = [1, 2, 3, 4, 5]
        var input = boundary == "beforeReturn" ? [2, 2, 3, 4, 5] : originalInput
        var originalOwnerRetained = true, returns = 0, reads = 0
        var failure: StageSwitchError?
        do {
            _ = try await StageWindowEngineHost.readAfterDisplayReturn(member, current: { input == originalInput }, returnWindows: {
                returns += 1
                if boundary == "returnUnconfirmed" { return false }
                originalOwnerRetained = false
                if boundary == "duringReturn" { input[0] += 1 }
                return true
            }, read: {
                reads += 1
                if boundary == "duringRead" { input[0] += 1 }
                return fixture.snapshot([displaySelectionWindow(fixture)], request: .init(session: before.sessionID,
                    revision: before.revision + 1, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
                    accessibility: .available)
            })
        } catch { failure = error as? StageSwitchError }
        #expect(failure == (boundary == "returnUnconfirmed" ? .recoveryRequired : .interrupted))
        #expect(returns == (boundary == "beforeReturn" ? 0 : 1))
        #expect(reads == (boundary == "duringRead" ? 1 : 0))
        #expect(originalOwnerRetained == (boundary == "beforeReturn" || boundary == "returnUnconfirmed"))
    }

    @Test(arguments: ["pid", "birth", "number", "membership", "home", "display", "topology", "session",
                      "duplicate", "stale", "missing", "incomplete", "fullscreen", "minimized", "offscreen"])
    func theNextDisplayStillNeedsTheOriginalReceiverAndActualHome(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let before = fixture.snapshot([displaySelectionWindow(fixture)], accessibility: .available)
        let member = try displaySelection(fixture, before: before)
        var returns = 0, reads = 0, failure: StageSwitchError?
        do {
            _ = try await StageWindowEngineHost.readAfterDisplayReturn(member, current: { true }, returnWindows: {
                returns += 1
                return true
            }, read: {
                reads += 1
                if change == "missing" { return nil }
                if change == "stale" { return before }
                let window = displaySelectionWindow(fixture, change: change)
                var fresh = fixture.snapshot([window], complete: change != "incomplete",
                    request: .init(session: change == "session" ? UUID() : before.sessionID,
                        revision: before.revision + 1, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
                    accessibility: .available)
                switch change {
                case "home": fresh.scopes = [.init(id: "scope", displayID: fixture.display,
                    records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
                case "display": fresh.windows[0] = .init(id: window.id, displayID: UUID().uuidString,
                    bounds: window.bounds, membership: window.membership, confidence: window.confidence, metadata: window.metadata)
                case "topology": fresh.topologyFingerprint = "changed"
                case "duplicate": fresh.windows.append(window)
                default: break
                }
                return fresh
            })
        } catch { failure = error as? StageSwitchError }
        #expect(failure == .interrupted && returns == 1 && reads == 1)
    }

    @Test(arguments: [false, true])
    func rejectedSubmissionHasExactlyOneOutcome(systemOwnsLane: Bool) {
        let activity = EditQueueActivity(), navigation = activity.navigation
        defer { navigation.setDispatchAvailable(false) }
        if systemOwnsLane { navigation.stageOwnsWindowDispatch = { true } }
        else { navigation.setDispatchAvailable(false) }
        var outcomes = [NativeSidebarNavigation.Outcome](), ran = false
        let token = navigation.submit(stage: false, outcome: { outcomes.append($0) }) { _ in ran = true }
        #expect(token == nil && !ran && !navigation.isDispatching)
        #expect(outcomes.count == 1 && outcomes.allSatisfy(failed))
        #expect(activity.begun == 0 && activity.ended == 0)
        navigation.setDispatchAvailable(true)
        #expect(outcomes.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func queueCapacityAndEpochDiscardFinishEachSubmissionOnce() async throws {
        let activity = EditQueueActivity(), navigation = activity.navigation, hold = EditQueueLatch()
        defer { hold.open(); navigation.setDispatchAvailable(false) }
        var started = false, executed = 0, outcomes = [Int: [NativeSidebarNavigation.Outcome]]()
        func report(_ index: Int, _ outcome: NativeSidebarNavigation.Outcome) {
            outcomes[index, default: []].append(outcome); activity.signal.changed()
        }
        navigation.submit(selection: false, stage: true, outcome: { report(0, $0) }) { _ in
            started = true; executed += 1; activity.signal.changed(); await hold.wait()
        }
        try await activity.signal.until { started }
        for index in 1...8 {
            let token = navigation.submit(selection: false, stage: true, outcome: { report(index, $0) }) { _ in executed += 1 }
            #expect(token != nil)
        }
        let rejected = navigation.submit(selection: false, stage: true, outcome: { report(9, $0) }) { _ in executed += 1 }
        #expect(rejected == nil && outcomes[9]?.count == 1 && outcomes[9]?.allSatisfy(failed) == true)
        #expect(activity.begun == 9 && activity.ended == 0)
        navigation.setDispatchAvailable(false)
        for index in 1...8 { #expect(outcomes[index]?.count == 1 && outcomes[index]?.allSatisfy(failed) == true) }
        #expect(outcomes[0] == nil && activity.ended == 8 && executed == 1)
        hold.open()
        try await activity.signal.until { outcomes[0]?.count == 1 }
        #expect(outcomes.values.allSatisfy { $0.count == 1 } && activity.ended == 9 && executed == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func coalescingReportsOnlyTheDiscardedSelection() async throws {
        let activity = EditQueueActivity(), navigation = activity.navigation, hold = EditQueueLatch()
        defer { hold.open(); navigation.setDispatchAvailable(false) }
        var started = false, first = [NativeSidebarNavigation.Outcome](), discarded = [NativeSidebarNavigation.Outcome]()
        var latest = [NativeSidebarNavigation.Outcome](), discardedRan = false, latestRan = false
        navigation.submit(selection: false, stage: true, outcome: { first.append($0); activity.signal.changed() }) { _ in
            started = true; activity.signal.changed(); await hold.wait()
        }
        try await activity.signal.until { started }
        navigation.submit(stage: true, outcome: { discarded.append($0); activity.signal.changed() }) { _ in discardedRan = true }
        navigation.submit(stage: true, outcome: { latest.append($0); activity.signal.changed() }) { _ in latestRan = true }
        #expect(discarded.count == 1 && discarded.allSatisfy(failed) && !discardedRan)
        #expect(first.isEmpty && latest.isEmpty && !latestRan)
        hold.open()
        try await activity.signal.until { first.count == 1 && latest.count == 1 }
        #expect(discarded.count == 1 && latestRan && !latest.allSatisfy(failed) && activity.ended == 3)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func skippedConfirmationCompletesWithoutRunningWork(changeEpoch: Bool) async throws {
        let activity = EditQueueActivity(), navigation = activity.navigation, confirmation = EditQueueLatch()
        defer { confirmation.open(); navigation.setDispatchAvailable(false) }
        var entered = false, ran = false, outcomes = [NativeSidebarNavigation.Outcome]()
        navigation.confirmDispatch = {
            entered = true; activity.signal.changed(); await confirmation.wait(); return changeEpoch
        }
        navigation.submit(stage: true, outcome: { outcomes.append($0); activity.signal.changed() }) { _ in ran = true }
        try await activity.signal.until { entered }
        if changeEpoch { navigation.setDispatchAvailable(false) }
        #expect(outcomes.isEmpty && !ran)
        confirmation.open()
        try await activity.signal.until { outcomes.count == 1 }
        #expect(outcomes.allSatisfy(failed) && !ran && activity.ended == 1)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func sharedEditUsesProductionSchedulingUntilItsActualOutcome(fails: Bool) async throws {
        let activity = EditQueueActivity(), navigation = activity.navigation
        let confirmation = EditQueueLatch(), work = EditQueueLatch()
        defer { confirmation.open(); work.open(); navigation.setDispatchAvailable(false) }
        var confirming = false, entered = false, returned = false, outcomeObservedAfterActivity = false
        navigation.stageOwnsWindowDispatch = { true }
        navigation.confirmDispatch = {
            confirming = true; activity.signal.changed(); await confirmation.wait(); return true
        }
        let ticket = IndependentStageGroupEditing.enqueue(navigation: navigation, current: { true }, input: { [1, 2] }) { current in
            #expect(current() && navigation.isDispatching && navigation.blocksObserverAdmission)
            #expect(Task.currentPriority.rawValue >= TaskPriority.userInitiated.rawValue)
            #expect(activity.begun == 1 && activity.ended == 0)
            entered = true; activity.signal.changed(); await work.wait()
            #expect(current())
            if fails { throw StageSwitchError.ownership }
        }
        let waiting = Task {
            defer { returned = true; outcomeObservedAfterActivity = activity.ended == 1; activity.signal.changed() }
            try await ticket.value()
        }
        defer { waiting.cancel() }
        try await activity.signal.until { confirming }
        #expect(ticket.job != nil && !entered && !returned && navigation.blocksObserverAdmission)
        confirmation.open()
        try await activity.signal.until { entered }
        #expect(!returned && activity.ended == 0)
        work.open()
        if fails { await #expect(throws: StageSwitchError.ownership) { try await waiting.value } }
        else { try await waiting.value }
        #expect(returned && outcomeObservedAfterActivity && !navigation.isDispatching)
        #expect(!navigation.blocksObserverAdmission)
        #expect((navigation.issue != nil) == fails)
    }

    @Test(.timeLimit(.minutes(1)))
    func sharedEditKeepsTheInputStampBeforeWriting() async throws {
        let activity = EditQueueActivity(), navigation = activity.navigation, confirmation = EditQueueLatch()
        defer { confirmation.open(); navigation.setDispatchAvailable(false) }
        var counters: [UInt32] = [1], confirming = false, wrote = false
        navigation.confirmDispatch = {
            confirming = true; activity.signal.changed(); await confirmation.wait(); return true
        }
        let ticket = IndependentStageGroupEditing.enqueue(navigation: navigation, current: { true }, input: { counters }) { current in
            guard current() else { throw StageSwitchError.interrupted }
            wrote = true
        }
        try await activity.signal.until { confirming }
        counters = [2]
        confirmation.open()
        await #expect(throws: StageSwitchError.interrupted) { try await ticket.value() }
        #expect(!wrote && activity.ended == 1)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func cancellingAnEditRevokesOnlyItsTicketAndDoesNotClaimRecoveryFinished(queued: Bool) async throws {
        let activity = EditQueueActivity(), navigation = activity.navigation, work = EditQueueLatch()
        defer { work.open(); navigation.setDispatchAvailable(false) }
        var otherEntered = false, otherCompleted = false, editEntered = false, wrote = false
        if queued {
            navigation.submit(selection: false, stage: true) { _ in
                otherEntered = true; activity.signal.changed(); await work.wait(); otherCompleted = true
            }
            try await activity.signal.until { otherEntered }
        }
        let ticket = IndependentStageGroupEditing.enqueue(navigation: navigation, current: { true }, input: { [7] }) { current in
            guard current() else { throw StageSwitchError.interrupted }
            editEntered = true; activity.signal.changed(); await work.wait()
            guard current() else { throw StageSwitchError.interrupted }
            wrote = true
        }
        let waiting = Task { try await ticket.value() }
        defer { waiting.cancel() }
        if !queued { try await activity.signal.until { editEntered } }
        let generation = navigation.generation, epoch = navigation.ownershipEpoch
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(ticket.isCancelled && !wrote && navigation.isDispatching && activity.ended == 0)
        #expect(navigation.generation == generation && navigation.ownershipEpoch == epoch && navigation.dispatchAvailable)
        // Cancelling the waiter is not completion of an already-running job or its recovery.
        work.open()
        try await activity.signal.until { activity.ended == (queued ? 2 : 1) }
        #expect(!wrote && (!queued || otherCompleted) && (!queued || !editEntered))
        var nextRan = false, nextOutcomes = [NativeSidebarNavigation.Outcome]()
        navigation.submit(stage: true, outcome: { nextOutcomes.append($0); activity.signal.changed() }) { _ in nextRan = true }
        try await activity.signal.until { nextOutcomes.count == 1 }
        #expect(nextRan && !nextOutcomes.allSatisfy(failed))
        await #expect(throws: CancellationError.self) { try await ticket.value() }
    }
}
