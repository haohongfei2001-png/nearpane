import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class DockCompletionFixture {
    let host = HostSession(store: MemoryConfigurationStore())
    let lane = NativeSidebarNavigation()
    let primary: EdgeWindowController
    let panels: DisplayPanels

    init(reader: MissionControlVisibilityReader = .init(sample: { (.ordinary, "fixtureDock") })) {
        primary = EdgeWindowController(host: host)
        panels = DisplayPanels(host: host, primary: primary, navigation: lane,
                               missionControlReader: reader, present: { _ in })
        panels.setMissionControl(.ordinary, evidence: "initialDock", interval: (10, 10.01))
    }
    func request(at time: TimeInterval = 10.7) throws -> DisplayPanels.MissionControlPoll {
        try #require(panels.beginMissionControlPoll(at: time))
    }
    func close() { panels.stop(); primary.close() }
}

/// Lets a test occupy the UI actor until the independent native queue has
/// completed. No actor Task can start the read on behalf of this semaphore.
private final class EnqueuedDockReading: @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: (MissionControlVisibilityReader.Reading, Task<Void, Never>, Bool)?

    func complete(_ reading: MissionControlVisibilityReader.Reading, delivery: Task<Void, Never>) {
        lock.lock()
        result = (reading, delivery, Thread.isMainThread)
        lock.unlock()
        ready.signal()
    }
    func wait() -> (MissionControlVisibilityReader.Reading, Task<Void, Never>, Bool)? {
        guard ready.wait(timeout: .now() + 2) == .success else { return nil }
        lock.lock(); defer { lock.unlock() }
        return result
    }
}

@MainActor private final class DockDeliveryState {
    var started = false
    var consumed = false
}

@MainActor @Suite(.serialized) struct IndependentStageDockCompletionTests {
    @Test func aCompletedCurrentPollIsConsumedBeforeTheOldObservationExpires() throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        // Exact ef5 FAST intervals: the native read finished before the timer,
        // but the old actor callback was not applied until after that timer.
        fixture.panels.setMissionControl(.ordinary, evidence: "initialDock",
            interval: (1214.0263022083334, 1214.03013525))
        let epoch = fixture.lane.ownershipEpoch
        let request = try fixture.request(at: 1214.8083624583335)
        request.completion.store((.ordinary, "signedDockAXListWithoutMC", 1214.8958832916667, 1214.8978839583333))
        #expect(fixture.panels.servicePendingMissionControlPoll(now: 1214.98410325))
        #expect(fixture.panels.windowDispatchEligible && fixture.lane.ownershipEpoch == epoch)
        #expect(fixture.panels.missionControlReadInterval?.start == 1214.8958832916667)
        #expect(fixture.panels.missionControlReadInterval?.end == 1214.8978839583333)
        #expect(!fixture.panels.consumeMissionControlPoll(request, now: 1215.072639))
        #expect(!fixture.panels.servicePendingMissionControlPoll(now: 1215.072639))
    }

    @Test func anExpiredOrdinaryDeliveryPausesNewWritesWithoutDeclaringSystemTakeover() throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        let epoch = fixture.lane.ownershipEpoch
        let request = try fixture.request(at: 1408352.4751913333)
        // 45a4 idle: the real read took 1.842ms. Its ordinary result waited
        // 897.6ms for the actor; no Mission Control exposure was observed.
        request.completion.store((.ordinary, "signedDockAXListWithoutMC", 1408352.4755328752, 1408352.4773751667))
        #expect(fixture.panels.servicePendingMissionControlPoll(now: 1408353.3750175))
        #expect(fixture.panels.stageDisposition == .awaitingObservation)
        #expect(fixture.panels.missionControlDispatchState == "unknown")
        #expect(fixture.panels.missionControlReadInterval?.start == nil)
        #expect(!fixture.panels.windowDispatchEligible && fixture.panels.windowIntentEligible && fixture.lane.dispatchAvailable)
        #expect(fixture.lane.ownershipEpoch == epoch)
        #expect(!fixture.panels.consumeMissionControlPoll(request, now: 1408353.7243794168))

        let fresh = try fixture.request(at: 1408354.0191724584)
        #expect(fresh.generation == request.generation)
        fresh.completion.store((.ordinary, "signedDockAXListWithoutMC", 1408354.019723, 1408354.0211067083))
        #expect(fixture.panels.servicePendingMissionControlPoll(now: 1408354.0214315834))
        #expect(fixture.panels.stageDisposition == .ordinary)
        #expect(fixture.panels.windowDispatchEligible && fixture.lane.dispatchAvailable)
        #expect(fixture.panels.missionControlReadInterval?.start == 1408354.019723)
    }

    @Test(arguments: [MissionControlVisibility.unknown, .exposed])
    func onlyPositiveExposureTakesOverAfterAnExpiredOrdinaryRead(_ visibility: MissionControlVisibility) throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        fixture.panels.acceptMissionControl((.ordinary, "old-ordinary", 10, 10.01), requestedAt: 10, now: 10.9)
        #expect(fixture.panels.stageDisposition == .awaitingObservation)
        // A second unknown observation is still missing information. Only an
        // actual native overview establishes a new ownership period.
        let epoch = fixture.lane.ownershipEpoch
        let fresh = try fixture.request(at: 10.91)
        fresh.completion.store((visibility, "fresh-Dock-result", 10.92, 10.93))
        #expect(fixture.panels.servicePendingMissionControlPoll(now: 10.94))
        #expect(fixture.panels.stageDisposition == (visibility == .exposed ? .system : .awaitingObservation))
        #expect(!fixture.panels.windowDispatchEligible)
        #expect(fixture.lane.dispatchAvailable == (visibility == .unknown))
        #expect((fixture.lane.ownershipEpoch == epoch) == (visibility == .unknown))
        #expect(fixture.panels.missionControlDispatchEvidence == "fresh-Dock-result")
    }

    @Test(arguments: ["desktop", "stageManager", "suspended", "stopped"])
    func realSystemBoundariesStillWithdrawAnExpiredOrdinaryOwner(_ change: String) {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        fixture.panels.acceptMissionControl((.ordinary, "old-ordinary", 10, 10.01), requestedAt: 10, now: 10.9)
        #expect(fixture.panels.stageDisposition == .awaitingObservation)
        let epoch = fixture.lane.ownershipEpoch
        switch change {
        case "desktop": fixture.panels.nativeDesktopChanged()
        case "stageManager": fixture.panels.setSystemManagesWindows(true)
        case "suspended": fixture.panels.setSuspended(true)
        default: fixture.panels.stop()
        }
        #expect(fixture.panels.stageDisposition == .system)
        #expect(!fixture.panels.windowDispatchEligible && !fixture.lane.dispatchAvailable)
        #expect(fixture.lane.ownershipEpoch != epoch)
    }

    @Test(arguments: [MissionControlVisibility.unknown, .exposed])
    func completedUnknownPausesWritesWhilePositiveExposureRevokesOwnership(_ visibility: MissionControlVisibility) throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        let epoch = fixture.lane.ownershipEpoch, request = try fixture.request()
        request.completion.store((visibility, "completed-" + visibility.rawValue, 10.71, 10.72))
        #expect(fixture.panels.servicePendingMissionControlPoll(now: 10.8))
        #expect(!fixture.panels.windowDispatchEligible)
        #expect(fixture.lane.dispatchAvailable == (visibility == .unknown))
        #expect((fixture.lane.ownershipEpoch == epoch) == (visibility == .unknown))
        #expect(fixture.panels.missionControlDispatchState == visibility.rawValue)
        #expect(fixture.panels.missionControlDispatchEvidence == "completed-" + visibility.rawValue)
        #expect(fixture.panels.missionControlReadInterval?.start == 10.71)
        #expect(!fixture.panels.consumeMissionControlPoll(request, now: 10.81))
    }

    @Test(arguments: ["late", "backwards", "future", "nanBegin", "infEnd", "nonfiniteNow", "exactBudget", "justExpired"])
    func aCompletedPollStillUsesTheWholeOriginalPhysicalClockBudget(_ change: String) throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        var reading: MissionControlVisibilityReader.Reading = (.ordinary, "clock-test", 10.7, 10.71)
        var now: TimeInterval = 10.8
        switch change {
        case "late": reading.startUptime = 10; reading.endUptime = 10.7
        case "backwards": reading.endUptime = 10.6
        case "future": reading.endUptime = 10.9
        case "nanBegin": reading.startUptime = .nan
        case "infEnd": reading.endUptime = .infinity
        case "nonfiniteNow": now = .infinity
        case "exactBudget": reading.startUptime = 10; reading.endUptime = 10.2; now = 10.75
        default: reading.startUptime = 10; reading.endUptime = 10.2; now = 10.75.nextUp
        }
        let request = try fixture.request()
        request.completion.store(reading)
        #expect(fixture.panels.servicePendingMissionControlPoll(now: now))
        #expect(fixture.panels.windowDispatchEligible == (change == "exactBudget"))
        if change != "exactBudget" {
            #expect(fixture.panels.missionControlDispatchState == "unknown")
            #expect(fixture.panels.missionControlDispatchEvidence == "sampleExpired")
            #expect(fixture.panels.stageDisposition == .awaitingObservation)
            #expect(fixture.panels.windowIntentEligible && fixture.lane.dispatchAvailable)
        }
        #expect(!fixture.panels.consumeMissionControlPoll(request, now: now))
    }

    @Test(arguments: ["generation", "stop", "suspend", "resume", "beforeAcceptGeneration", "beforeAcceptSuspend"])
    func aCompletedOldPeriodCannotReopenDispatchAfterInvalidation(_ change: String) throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        let request = try fixture.request()
        request.completion.store((.ordinary, "late-old-period", 10.71, 10.72))
        switch change {
        case "generation": fixture.panels.nativeDesktopChanged()
        case "stop": fixture.panels.stop()
        case "suspend": fixture.panels.setSuspended(true)
        case "resume": fixture.panels.setSuspended(true); fixture.panels.setSuspended(false)
        default: break
        }
        var preferenceReads = 0
        #expect(fixture.panels.consumeMissionControlPoll(request, now: 10.8) {
            preferenceReads += 1
            if change == "beforeAcceptGeneration" { fixture.panels.nativeDesktopChanged() }
            if change == "beforeAcceptSuspend" { fixture.panels.setSuspended(true) }
        })
        #expect(preferenceReads == (change.hasPrefix("beforeAccept") ? 1 : 0))
        #expect(!fixture.panels.windowDispatchEligible && !fixture.lane.dispatchAvailable)
        #expect(fixture.panels.missionControlDispatchEvidence != "late-old-period")
        #expect(!fixture.panels.consumeMissionControlPoll(request, now: 10.81))
    }

    @Test func anUnfinishedReadPausesWritesUntilTheSamePollCompletesFreshly() throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        let epoch = fixture.lane.ownershipEpoch, request = try fixture.request()
        #expect(fixture.panels.servicePendingMissionControlPoll(now: 10.8))
        #expect(!fixture.panels.windowDispatchEligible && fixture.lane.ownershipEpoch == epoch)
        #expect(fixture.panels.missionControlDispatchEvidence == "sampleExpired")
        #expect(fixture.panels.stageDisposition == .awaitingObservation && fixture.lane.dispatchAvailable)
        #expect(fixture.panels.beginMissionControlPoll(at: 10.81) == nil)
        // Expiry of the previous observation did not revoke this still-running
        // native request. Its actual later observation is fresh and usable.
        request.completion.store((.ordinary, "pending-read-finished", 10.81, 10.82))
        #expect(fixture.panels.consumeMissionControlPoll(request, now: 10.83))
        #expect(fixture.panels.windowDispatchEligible && fixture.lane.ownershipEpoch == epoch)
        #expect(fixture.panels.missionControlDispatchEvidence == "pending-read-finished")
        #expect(!fixture.panels.consumeMissionControlPoll(request, now: 10.84))
    }

    @Test func aConsumedPollCannotOverwriteItsResultOrClearTheNextRequest() throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        let first = try fixture.request(at: 10.6)
        first.completion.store((.ordinary, "first-completion", 10.65, 10.66))
        #expect(fixture.panels.servicePendingMissionControlPoll(now: 10.7))
        let next = try fixture.request(at: 10.71)
        #expect(next.generation == first.generation)
        first.completion.store((.exposed, "cannot-replace-consumed", 10.72, 10.73))
        var preferenceReads = 0
        #expect(!fixture.panels.consumeMissionControlPoll(first, now: 10.74) { preferenceReads += 1 })
        #expect(preferenceReads == 0 && fixture.panels.beginMissionControlPoll(at: 10.74) == nil)
        let wrongSlot = DisplayPanels.MissionControlPoll(id: next.id, generation: next.generation,
            requestedAt: next.requestedAt, completion: .init())
        wrongSlot.completion.store((.ordinary, "wrong-slot", 10.74, 10.75))
        #expect(!fixture.panels.consumeMissionControlPoll(wrongSlot, now: 10.76))
        next.completion.store((.unknown, "first-stored-result", 10.74, 10.75))
        next.completion.store((.ordinary, "cannot-overwrite-ready", 10.76, 10.77))
        #expect(fixture.panels.consumeMissionControlPoll(next, now: 10.78) { preferenceReads += 1 })
        #expect(preferenceReads == 1 && !fixture.panels.windowDispatchEligible)
        #expect(fixture.panels.missionControlDispatchEvidence == "first-stored-result")
        #expect(!fixture.panels.consumeMissionControlPoll(next, now: 10.79) { preferenceReads += 1 })
        #expect(preferenceReads == 1 && fixture.panels.beginMissionControlPoll(at: 10.8) != nil)
    }

    @Test func anOlderBackgroundCompletionCannotOverwriteTheClicksNewerOrdinaryObservation() throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        let epoch = fixture.lane.ownershipEpoch, older = try fixture.request(at: 10.2)
        older.completion.store((.unknown, "old-background-timeout", 10.21, 10.3))
        // The click's direct read finished later on the same native queue; its
        // actor resumed before the pending background-delivery task.
        fixture.panels.acceptMissionControl((.ordinary, "fresh-click-observation", 10.31, 10.32),
            requestedAt: 10.3, now: 10.33)
        #expect(fixture.panels.consumeMissionControlPoll(older, now: 10.34))
        #expect(fixture.panels.windowDispatchEligible && fixture.lane.ownershipEpoch == epoch)
        #expect(fixture.panels.missionControlDispatchEvidence == "fresh-click-observation")
        #expect(fixture.panels.missionControlReadInterval?.end == 10.32)
    }

    @Test func anUnknownObservationAcceptsAnotherClickButTheClickStillNeedsFreshDispatchConfirmation() async throws {
        let fixture = DockCompletionFixture()
        defer { fixture.close() }
        let epoch = fixture.lane.ownershipEpoch
        fixture.panels.setMissionControl(.unknown, evidence: "background-AX-timeout")
        var writes = 0
        // A missing observation cannot authorize a writer, even though the
        // previous workset and its input lane remain intact.
        fixture.lane.confirmDispatch = { fixture.panels.windowDispatchEligible }
        let refused: NativeSidebarNavigation.Outcome = await withCheckedContinuation { completion in
            fixture.lane.submit(outcome: { completion.resume(returning: $0) }) { _ in writes += 1 }
        }
        if case .success = refused { Issue.record("An unknown Dock result authorized a window command") }
        #expect(writes == 0 && fixture.lane.ownershipEpoch == epoch && fixture.lane.dispatchAvailable)

        // Supply the next actual read through the existing deterministic receipt
        // seam. The explicit retry needs no separate activation or background tick.
        fixture.lane.confirmDispatch = {
            fixture.panels.acceptMissionControl((.ordinary, "explicit-click-read", 10.4, 10.41),
                requestedAt: 10.39, now: 10.42)
            return fixture.panels.windowDispatchEligible
        }
        let completed: NativeSidebarNavigation.Outcome = await withCheckedContinuation { completion in
            fixture.lane.submit(outcome: { completion.resume(returning: $0) }) { _ in writes += 1 }
        }
        if case .failure(let error) = completed { Issue.record("Fresh explicit dispatch failed: \(error)") }
        #expect(writes == 1 && fixture.lane.ownershipEpoch == epoch && fixture.panels.windowDispatchEligible)
    }

    @Test(.timeLimit(.minutes(1)))
    func theNativeQueueStoresOneResultWhileActorApplicationIsHeld() async throws {
        let reader = MissionControlVisibilityReader(sample: { (.ordinary, "serial-queue-sample") })
        let fixture = DockCompletionFixture(reader: reader)
        let sampled = AsyncStream<MissionControlVisibilityReader.Reading>.makeStream()
        let apply = AsyncStream<Void>.makeStream()
        defer { apply.continuation.finish(); sampled.continuation.finish(); fixture.close() }
        let old = ProcessInfo.processInfo.systemUptime - 1
        fixture.panels.setMissionControl(.ordinary, evidence: "old-read", interval: (old, old + 0.01))
        let epoch = fixture.lane.ownershipEpoch
        let request = try fixture.request(at: ProcessInfo.processInfo.systemUptime)
        let callback = Task {
            let reading = await reader.read(completion: request.completion)
            sampled.continuation.yield(reading)
            var application = apply.stream.makeAsyncIterator()
            _ = await application.next()
            return fixture.panels.consumeMissionControlPoll(request, now: reading.endUptime + 0.05)
        }
        defer { callback.cancel() }
        var samples = sampled.stream.makeAsyncIterator()
        let reading = try #require(await samples.next())
        #expect(reading.visibility == .ordinary && reading.evidence == "serial-queue-sample")
        #expect(fixture.panels.missionControlReadInterval?.start == old)
        #expect(fixture.panels.servicePendingMissionControlPoll(now: reading.endUptime + 0.05))
        #expect(fixture.panels.windowDispatchEligible && fixture.lane.ownershipEpoch == epoch)
        #expect(fixture.panels.missionControlReadInterval?.start == reading.startUptime)
        apply.continuation.yield(()); apply.continuation.finish()
        #expect(await callback.value == false)
        #expect(request.completion.take() == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func synchronousEnqueueCompletesBeforeAnyActorDeliveryCanRunAndCannotReviveAnOldPeriod(_ invalidate: Bool) async throws {
        let reader = MissionControlVisibilityReader(sample: { (.ordinary, "synchronous-enqueue-sample") })
        let fixture = DockCompletionFixture(reader: reader), received = EnqueuedDockReading()
        let apply = AsyncStream<Void>.makeStream()
        defer { apply.continuation.finish(); fixture.close() }
        let old = ProcessInfo.processInfo.systemUptime - 1
        fixture.panels.setMissionControl(.ordinary, evidence: "old-read", interval: (old, old + 0.01))
        let epoch = fixture.lane.ownershipEpoch
        let request = try fixture.request(at: ProcessInfo.processInfo.systemUptime)
        let deliveryState = DockDeliveryState()
        reader.enqueue(completion: request.completion) { reading in
            let delivery = DisplayPanels.startOwnershipRead(duringUserAction: true) {
                deliveryState.started = true
                var application = apply.stream.makeAsyncIterator()
                _ = await application.next()
                deliveryState.consumed = fixture.panels.consumeMissionControlPoll(request, now: reading.endUptime + 0.05)
            }
            received.complete(reading, delivery: delivery)
        }
        // This is deliberately a synchronous bounded wait, not an await. The
        // native queue must finish while this test still occupies MainActor.
        let (reading, delivery, deliveredOnMain) = try #require(received.wait())
        defer { delivery.cancel() }
        #expect(!deliveredOnMain && !deliveryState.started)
        #expect(reading.startUptime >= request.requestedAt && reading.endUptime >= reading.startUptime)
        #expect(fixture.panels.missionControlReadInterval?.start == old)
        if invalidate { fixture.panels.nativeDesktopChanged() }
        #expect(fixture.panels.servicePendingMissionControlPoll(now: reading.endUptime + 0.05))
        #expect(fixture.panels.windowDispatchEligible == !invalidate)
        #expect((fixture.lane.ownershipEpoch == epoch) == !invalidate)
        #expect((fixture.panels.missionControlDispatchEvidence == "synchronous-enqueue-sample") == !invalidate)
        apply.continuation.yield(()); apply.continuation.finish()
        await delivery.value
        #expect(deliveryState.started && !deliveryState.consumed && request.completion.take() == nil)
        #expect(fixture.panels.windowDispatchEligible == !invalidate)
    }
}
