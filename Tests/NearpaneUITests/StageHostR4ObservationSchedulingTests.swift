import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class R4ObservationHold {
    private var opened = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    func wait() async {
        if !opened { await withCheckedContinuation { waiters.append($0) } }
    }
    func open() {
        opened = true
        let pending = waiters; waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

/// The real navigation queue and observer admission run against a controlled
/// native reader. A detector tick cannot rescue a missed gate notification.
@MainActor private final class R4ObservationRace {
    let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
    private let fixture = StageHostGroupProjectionTests(), hint = StageHostAsyncObservationHint()
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var requests = [UInt64: DesktopReadRequest]()
    private var replies = [UInt64: AsyncStream<DesktopSnapshot>.Continuation]()
    private var jobs = [UUID: R4ObservationHold]()
    private var closed = false
    var started = [UUID](), completed = 0, waits = [String]()
    var registered = [UUID](), published = [UInt64]()
    var publishing = Set<UInt64>(), finishedPublishing = Set<UInt64>()
    var publicationHolds = [UInt64: R4ObservationHold]()
    var requestCount: Int { requests.count }
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { true }, asynchronousFingerprint: { [hint] in
        await hint.wait(); return nil
    }, navigation: navigation)

    init() {
        navigation.didRegisterObserverWait = { [weak self] id in
            self?.registered.append(id); self?.signal()
        }
    }
    func signal() { changes.continuation.yield(()) }
    func until(_ condition: () -> Bool) async throws {
        var events = changes.stream.makeAsyncIterator()
        while !condition() {
            guard await events.next() != nil else { throw ReaderFailure.unavailable }
        }
    }
    @discardableResult
    func submit(stage: Bool = true, initial: Bool = true, protected: Bool? = true, fails: Bool = false) throws -> UUID {
        let hold = R4ObservationHold()
        let work: NativeSidebarNavigation.Work = { [weak self] token in
            guard let self else { return }
            started.append(token); signal()
            await hold.wait()
            if fails { throw StageSwitchError.interrupted }
        }
        let outcome: NativeSidebarNavigation.ReportOutcome = { [weak self] _ in
            self?.completed += 1; self?.signal()
        }
        let token: UUID?
        if let protected {
            token = navigation.submit(stage: stage, needsInitialObservation: initial,
                holdsObserverAdmissionUntilCompletion: protected, outcome: outcome, work)
        } else {
            token = navigation.submit(stage: stage, needsInitialObservation: initial, outcome: outcome, work)
        }
        let accepted = try #require(token)
        jobs[accepted] = hold
        return accepted
    }
    func finish(_ token: UUID) { jobs[token]?.open() }
    func observe() {
        feed.didWaitForMetadataRead = { [weak self] reason in
            self?.waits.append(reason); self?.signal()
        }
        feed.didSample = { [weak self] in
            guard let self else { return }
            if let revision = feed.snapshot?.revision { published.append(revision) }
            signal()
        }
        feed.beforePublishingRead = { [weak self] revision in
            guard let self, let revision else { return }
            publishing.insert(revision); signal()
            if let hold = publicationHolds[revision] { await hold.wait() }
        }
        feed.didFinishPublishingRead = { [weak self] revision in
            if let revision { self?.finishedPublishing.insert(revision) }
            self?.signal()
        }
        feed.observeManagement(true)
    }
    private func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        guard !closed else { throw ReaderFailure.unavailable }
        let response = AsyncStream<DesktopSnapshot>.makeStream()
        requests[request.revision] = request; replies[request.revision] = response.continuation
        signal()
        var values = response.stream.makeAsyncIterator()
        guard let sample = await values.next() else { throw ReaderFailure.unavailable }
        return sample
    }
    func nextRequest(after revision: UInt64 = 0) async throws -> DesktopReadRequest {
        try await until { replies.keys.contains { $0 > revision } }
        return try #require(replies.keys.filter { $0 > revision }.min().flatMap { requests[$0] })
    }
    @discardableResult
    func answer(_ request: DesktopReadRequest, complete: Bool = true) -> DesktopSnapshot {
        var sample = fixture.snapshot([], complete: complete, request: request, accessibility: .partial)
        sample.native?.catalogIssues = complete ? nil : ["windowRosterChanged"]
        let reply = replies.removeValue(forKey: request.revision)
        reply?.yield(sample); reply?.finish()
        return sample
    }
    func seed() async throws -> DesktopSnapshot {
        observe()
        let request = try await nextRequest()
        let sample = answer(request)
        try await until { finishedPublishing.contains(request.revision) }
        return sample
    }
    func close() {
        closed = true
        navigation.setDispatchAvailable(false)
        feed.observeManagement(false)
        for hold in jobs.values { hold.open() }
        for hold in publicationHolds.values { hold.open() }
        for reply in replies.values { reply.finish() }
        hint.release(); changes.continuation.finish()
    }
}

@MainActor struct StageHostR4ObservationSchedulingTests {
    @Test(.timeLimit(.minutes(1)))
    func aCompleteInitialReadKeepsNewObserversOutWhileForegroundReadsCanContinue() async throws {
        let race = R4ObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        let token = try race.submit(), epoch = race.navigation.ownershipEpoch
        #expect(race.navigation.activeR4DisplayStamp == nil && race.navigation.blocksObserverAdmission)
        race.observe()
        try await race.until { race.started == [token] && race.registered.count == 1 }
        let stamp = try #require(race.navigation.activeR4DisplayStamp)
        #expect(stamp.job == token && stamp.epoch == epoch && race.requestCount == 0)
        let action = Task { await race.feed.readAfterAction() }
        defer { action.cancel() }
        let request = try await race.nextRequest(), fresh = race.answer(request)
        #expect(await action.value == fresh)
        #expect(race.navigation.completeInitialObservation(for: token, in: epoch))
        #expect(!race.navigation.completeInitialObservation(for: token, in: epoch))
        #expect(race.navigation.blocksObserverAdmission && race.navigation.isActiveR4DisplayStamp(stamp))
        race.feed.changed()
        // A waiter owns neither a producer nor an admitted publication token.
        // The real metadata drain therefore completes while the R4 job is held.
        try await race.feed.acquireMetadataReadScope(scope, current: { true })
        #expect(race.feed.hasMetadataReadScope(scope) && race.published.isEmpty && race.requestCount == 1)
        race.feed.endMetadataReadScope(scope)
        race.finish(token)
        let observer = try await race.nextRequest(after: request.revision)
        race.answer(observer)
        try await race.until { race.finishedPublishing.contains(observer.revision) }
        #expect(!race.navigation.blocksObserverAdmission && !race.navigation.isDispatching)
        #expect(!race.navigation.isActiveR4DisplayStamp(stamp) && race.published == [observer.revision])
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func anAlreadyAdmittedObserverDrainsWithoutPublishingAcrossAR4Input(incomplete: Bool) async throws {
        let race = R4ObservationRace(), scope = StageMetadataReadScope(), hold = R4ObservationHold()
        defer { race.feed.endMetadataReadScope(scope); hold.open(); race.close() }
        let seed = try await race.seed()
        race.feed.changed()
        let prior = try await race.nextRequest(after: seed.revision)
        var drained = false, finished = false
        race.feed.beforePublishingRead = { _ in
            drained = true; race.signal(); await hold.wait()
        }
        let didFinish = race.feed.didFinishPublishingRead
        race.feed.didFinishPublishingRead = { revision in
            didFinish?(revision); finished = true; race.signal()
        }
        let token = try race.submit()
        var acquired = false
        let acquire = Task {
            defer { race.signal() }
            try await race.feed.acquireMetadataReadScope(scope, current: { race.feed.snapshot?.native?.catalogComplete == true })
            acquired = true
        }
        defer { acquire.cancel() }
        try await race.until { race.started == [token] && race.waits.contains("drain") }
        race.feed.changed()
        let observed = race.answer(prior, complete: !incomplete)
        try await race.until { drained }
        #expect(!acquired && race.feed.snapshot == seed && race.navigation.blocksObserverAdmission)
        hold.open()
        try await acquire.value
        try await race.until { finished && race.registered.count == 1 }
        #expect(acquired && race.feed.hasMetadataReadScope(scope))
        #expect(race.feed.snapshot == seed && race.published == [seed.revision])
        #expect(race.feed.managementSnapshot == (incomplete ? seed : observed))
        #expect(race.requestCount == 2 && race.navigation.isDispatching)
        // Draining is scheduling only. The metadata holder must still obtain
        // its own real directory before any foreground window proof.
        let reading = Task { await race.feed.readAfterAction(within: scope) }
        defer { reading.cancel() }
        let freshRequest = try await race.nextRequest(after: prior.revision)
        let fresh = race.answer(freshRequest)
        #expect(await reading.value == fresh && race.feed.managementSnapshot == fresh)
        // This fixture's partial AX status keeps the existing immediate
        // foreground failure publication; only the old observer was withheld.
        #expect(race.feed.snapshot == fresh)
        race.feed.endMetadataReadScope(scope)
        race.finish(token)
        let after = try await race.nextRequest(after: freshRequest.revision)
        race.answer(after)
        try await race.until { race.finishedPublishing.contains(after.revision) }
    }

    @Test(.timeLimit(.minutes(1)))
    func aSupersededActiveJobKeepsItsDisplayStampUntilTheNextActualJob() async throws {
        let race = R4ObservationRace()
        defer { race.close() }
        let first = try race.submit(), epoch = race.navigation.ownershipEpoch
        race.observe()
        try await race.until { race.started == [first] && race.registered.count == 1 }
        let original = try #require(race.navigation.activeR4DisplayStamp)
        #expect(race.navigation.completeInitialObservation(for: first, in: epoch))
        let discarded = try race.submit(), next = try race.submit()
        #expect(!race.navigation.isCurrent(first) && race.navigation.isCurrent(next))
        #expect(race.navigation.isActiveR4DisplayStamp(original) && race.navigation.activeR4DisplayStamp == original)
        #expect(!race.navigation.isActiveR4DisplayStamp(.init(job: next, epoch: epoch)))
        race.finish(first)
        try await race.until { race.started == [first, next] && race.registered.count == 2 }
        let replacement = try #require(race.navigation.activeR4DisplayStamp)
        #expect(replacement.job == next && replacement != original && !race.started.contains(discarded))
        #expect(!race.navigation.isActiveR4DisplayStamp(original) && race.requestCount == 0)
        #expect(!race.navigation.isActiveR4DisplayStamp(.init(job: next, epoch: UUID())))
        #expect(!race.navigation.completeInitialObservation(for: first, in: epoch))
        #expect(race.navigation.completeInitialObservation(for: next, in: epoch) && race.navigation.blocksObserverAdmission)
        race.finish(next)
        let observer = try await race.nextRequest()
        race.answer(observer)
        try await race.until { race.finishedPublishing.contains(observer.revision) }
        #expect(!race.navigation.isActiveR4DisplayStamp(replacement) && race.completed == 3)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aSystemEpochChangeOpensTheGateWithoutRevivingTheSameActiveJob(reenableWhileBusy: Bool) async throws {
        let race = R4ObservationRace()
        defer { race.close() }
        let old = try race.submit(), oldEpoch = race.navigation.ownershipEpoch
        race.observe()
        try await race.until { race.started == [old] && race.registered.count == 1 }
        let stamp = try #require(race.navigation.activeR4DisplayStamp)
        #expect(race.navigation.completeInitialObservation(for: old, in: oldEpoch))
        race.navigation.setDispatchAvailable(false)
        var next: UUID?
        if reenableWhileBusy {
            race.navigation.setDispatchAvailable(true)
            next = try race.submit()
        }
        #expect(!race.navigation.blocksObserverAdmission && race.navigation.isDispatching)
        #expect(race.navigation.activeR4DisplayStamp == nil && !race.navigation.isActiveR4DisplayStamp(stamp))
        let observer = try await race.nextRequest()
        race.answer(observer)
        try await race.until { race.finishedPublishing.contains(observer.revision) }
        #expect(race.started == [old] && race.completed == 0)
        if !reenableWhileBusy {
            race.navigation.setDispatchAvailable(true)
            next = try race.submit()
        }
        let token = try #require(next), epoch = race.navigation.ownershipEpoch
        #expect(!race.navigation.isActiveR4DisplayStamp(.init(job: old, epoch: epoch)))
        #expect(!race.navigation.completeInitialObservation(for: old, in: epoch))
        race.finish(old)
        try await race.until { race.started == [old, token] }
        let replacement = try #require(race.navigation.activeR4DisplayStamp)
        #expect(replacement.job == token && replacement.epoch == epoch && !race.navigation.isActiveR4DisplayStamp(stamp))
        race.feed.changed()
        try await race.until { race.registered.count == 2 }
        #expect(race.navigation.completeInitialObservation(for: token, in: epoch) && race.navigation.blocksObserverAdmission)
        race.finish(token)
        let final = try await race.nextRequest(after: observer.revision)
        race.answer(final)
        try await race.until { race.finishedPublishing.contains(final.revision) }
        #expect(!race.navigation.isActiveR4DisplayStamp(replacement) && !race.navigation.blocksObserverAdmission)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["default", "explicitOff", "nonStage", "noInitial", "neither"])
    func onlyAnExplicitStageJobWithAnInitialObservationGetsTheLongerGate(_ kind: String) async throws {
        let race = R4ObservationRace()
        defer { race.close() }
        let stage = kind != "nonStage" && kind != "neither"
        let initial = kind != "noInitial" && kind != "neither"
        let requested: Bool? = kind == "default" ? nil : kind != "explicitOff"
        let token = try race.submit(stage: stage, initial: initial, protected: requested)
        try await race.until { race.started == [token] }
        #expect(race.navigation.activeR4DisplayStamp == nil)
        #expect(race.navigation.blocksObserverAdmission == initial)
        #expect(race.navigation.completeInitialObservation(for: token, in: race.navigation.ownershipEpoch) == initial)
        #expect(!race.navigation.blocksObserverAdmission)
        race.observe()
        let observer = try await race.nextRequest()
        race.answer(observer)
        try await race.until { race.finishedPublishing.contains(observer.revision) }
        #expect(race.navigation.isDispatching && race.registered.isEmpty && race.published == [observer.revision])
        race.finish(token)
        try await race.until { race.completed == 1 }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func everyActualJobExitReleasesItsGateWithoutNeedingAnInitialCompletion(fails: Bool) async throws {
        let race = R4ObservationRace()
        defer { race.close() }
        let token = try race.submit(fails: fails)
        race.observe()
        try await race.until { race.started == [token] && race.registered.count == 1 }
        let stamp = try #require(race.navigation.activeR4DisplayStamp)
        race.finish(token)
        let observer = try await race.nextRequest()
        race.answer(observer)
        try await race.until { race.finishedPublishing.contains(observer.revision) }
        #expect(!race.navigation.isDispatching && !race.navigation.blocksObserverAdmission)
        #expect(!race.navigation.isActiveR4DisplayStamp(stamp) && (race.navigation.issue != nil) == fails)
    }
}
