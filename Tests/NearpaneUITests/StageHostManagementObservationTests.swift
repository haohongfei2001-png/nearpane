import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class ManagementPublicationHold {
    private var opened = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        opened = true
        let pending = waiters; waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

@MainActor private final class ManagementObservationRace {
    private struct Pending {
        let request: DesktopReadRequest
        let reply: CheckedContinuation<DesktopSnapshot, any Error>
    }
    let fixture = StageHostGroupProjectionTests()
    private let profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var pending = [UInt64: Pending]()
    private var actions = [Task<DesktopSnapshot?, Never>]()
    private var closed = false
    private var acquisitionFinished = false
    private var acquisitionFailure: (any Error)?
    var sessionAvailable = true
    var boundaries = 0
    var published = [UInt64]()
    var publishing = Set<UInt64>(), finishedPublishing = Set<UInt64>()
    var holds = [UInt64: ManagementPublicationHold]()
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { [weak self] in self?.sessionAvailable == true }, fingerprint: { nil },
       stageGroupProfile: profile, navigation: .init())

    func signal() { changes.continuation.yield(()) }
    func until(_ predicate: () -> Bool) async throws {
        var events = changes.stream.makeAsyncIterator()
        while !predicate() {
            guard await events.next() != nil else { throw ReaderFailure.unavailable }
        }
    }
    private func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        guard !closed else { throw ReaderFailure.unavailable }
        // Deliberately ignore cancellation until the test releases the native
        // reply, so an old producer can finish after invalidation/new evidence.
        return try await withCheckedThrowingContinuation { reply in
            pending[request.revision] = .init(request: request, reply: reply)
            signal()
        }
    }
    func nextRequest(after revision: UInt64) async throws -> DesktopReadRequest {
        try await until { pending.keys.contains { $0 > revision } }
        let next = try #require(pending.keys.filter { $0 > revision }.min())
        return try #require(pending[next]?.request)
    }
    func sample(_ request: DesktopReadRequest, complete: Bool = true) -> DesktopSnapshot {
        fixture.snapshot([fixture.window(17)], complete: complete, request: request)
    }
    func deliver(_ request: DesktopReadRequest, _ value: DesktopSnapshot?) {
        guard let next = pending.removeValue(forKey: request.revision) else {
            Issue.record("A native request may be answered only once."); return
        }
        if let value { next.reply.resume(returning: value) }
        else { next.reply.resume(throwing: ReaderFailure.unavailable) }
        signal()
    }
    func start(complete: Bool = true) async throws {
        feed.didSample = { [weak self] in
            guard let self else { return }
            if let revision = feed.snapshot?.revision { published.append(revision) }
            signal()
        }
        feed.didBeginAfterActionRead = { [weak self] _, _ in self?.boundaries += 1; self?.signal() }
        feed.beforePublishingRead = { [weak self] revision in
            guard let self, let revision else { return }
            publishing.insert(revision); signal()
            if let hold = holds[revision] { await hold.wait() }
        }
        feed.didFinishPublishingRead = { [weak self] revision in
            if let revision { self?.finishedPublishing.insert(revision) }
            self?.signal()
        }
        feed.observeManagement(true)
        let first = try await nextRequest(after: 0)
        deliver(first, sample(first, complete: complete))
        try await until { finishedPublishing.contains(first.revision) }
    }
    func acquire(_ scope: StageMetadataReadScope, drainingComplete: Bool = true) async throws {
        acquisitionFinished = false; acquisitionFailure = nil
        let task = Task {
            do { try await feed.acquireMetadataReadScope(scope, current: { true }) }
            catch { acquisitionFailure = error }
            acquisitionFinished = true; signal()
        }
        defer { task.cancel() }
        while !acquisitionFinished {
            try await until { acquisitionFinished || !pending.isEmpty }
            if !acquisitionFinished, let next = pending.values.min(by: { $0.request.revision < $1.request.revision }) {
                deliver(next.request, sample(next.request, complete: drainingComplete))
            }
        }
        await task.value
        if let acquisitionFailure { throw acquisitionFailure }
    }
    func action(within scope: StageMetadataReadScope? = nil,
                staging: CurrentDesktopWindows.InitialDirectoryStaging? = nil) -> Task<DesktopSnapshot?, Never> {
        let task = Task { await feed.readAfterAction(staging: staging, within: scope) }
        actions.append(task)
        return task
    }
    func close() {
        closed = true
        for action in actions { action.cancel() }
        for hold in holds.values { hold.open() }
        feed.beforePublishingRead = nil
        feed.observeManagement(false)
        for request in pending.values { request.reply.resume(throwing: ReaderFailure.unavailable) }
        pending.removeAll()
        changes.continuation.finish()
    }
}

@MainActor struct StageHostManagementObservationTests {
    @Test(.timeLimit(.minutes(1)))
    func aFreshForegroundDirectoryReachesManagementBeforeTheUIObserverPublishesAgain() async throws {
        let race = ManagementObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start(complete: false)
        try await race.acquire(scope, drainingComplete: false)
        let old = try #require(race.feed.snapshot), publications = race.published
        #expect(old.native?.catalogComplete == false && race.feed.managementSnapshot == old)
        let management = { race.feed.managementSnapshot }
        let action = race.action(within: scope)
        let request = try await race.nextRequest(after: old.revision), fresh = race.sample(request)
        race.deliver(request, fresh)
        #expect(await action.value == fresh)
        #expect(management() == fresh && fresh.revision > old.revision)
        #expect(race.feed.snapshot == old && race.published == publications)
        race.feed.endMetadataReadScope(scope)
        #expect(management() == fresh) // Ending a finished scope preserves its result.
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["incomplete", "capped", "missing", "wrongSession", "stale", "sessionLost"])
    func aNewBadOrMissingProducerOutcomeCannotBorrowThePreviousGoodObservation(_ failure: String) async throws {
        let race = ManagementObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        try await race.acquire(scope)
        let old = try #require(race.feed.managementSnapshot), published = race.feed.snapshot
        let action = race.action(within: scope)
        let request = try await race.nextRequest(after: old.revision)
        var answer = race.sample(request, complete: failure != "incomplete")
        switch failure {
        case "capped":
            let native = try #require(answer.native)
            answer.native = .init(population: native.population, accessibility: native.accessibility, spaces: native.spaces,
                rows: native.rows, windowLimitReached: true, beganUptime: native.beganUptime, endedUptime: native.endedUptime,
                stageManagerEnabled: native.stageManagerEnabled, catalogComplete: native.catalogComplete)
        case "wrongSession": answer.sessionID = UUID()
        case "stale": answer.freshness = .stale
        case "sessionLost": race.sessionAvailable = false
        default: break
        }
        race.deliver(request, failure == "missing" ? nil : answer)
        let result = await action.value
        if failure == "incomplete" || failure == "capped" {
            #expect(result == answer && race.feed.managementSnapshot == answer)
            #expect(race.feed.managementSnapshot != old)
        } else {
            #expect(result == nil && race.feed.managementSnapshot == nil)
        }
        #expect(race.feed.snapshot == published)
    }

    @Test(.timeLimit(.minutes(1)))
    func anUnavailableSessionBeforeCreatingAReadRevokesManagementImmediately() async throws {
        let race = ManagementObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        try await race.acquire(scope)
        #expect(race.feed.managementSnapshot != nil)
        let revision = race.feed.revision
        race.sessionAvailable = false
        #expect(await race.action(within: scope).value == nil)
        #expect(race.feed.managementSnapshot == nil && race.feed.revision == revision)
    }

    @Test(.timeLimit(.minutes(1)))
    func revokingAnInFlightMetadataOwnerWithholdsItsLateReply() async throws {
        let race = ManagementObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        try await race.acquire(scope)
        let old = try #require(race.feed.managementSnapshot)
        let action = race.action(within: scope)
        let request = try await race.nextRequest(after: old.revision)
        race.feed.endMetadataReadScope(scope)
        #expect(race.feed.managementSnapshot == nil)
        race.deliver(request, race.sample(request))
        #expect(await action.value == nil)
        #expect(race.feed.managementSnapshot == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func anOldEpochCannotReplaceANewerCompletedManagementRead() async throws {
        let race = ManagementObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        try await race.acquire(scope)
        let revision = race.feed.revision
        let oldAction = race.action(within: scope)
        let old = try await race.nextRequest(after: revision)
        race.feed.invalidate(reason: "test-management-epoch")
        #expect(race.feed.managementSnapshot == nil)
        let newer = try await race.nextRequest(after: old.revision), fresh = race.sample(newer)
        race.deliver(newer, fresh)
        try await race.until { race.finishedPublishing.contains(newer.revision) }
        #expect(race.feed.managementSnapshot == fresh)
        race.deliver(old, race.sample(old, complete: false))
        #expect(await oldAction.value == nil)
        #expect(race.feed.managementSnapshot == fresh)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellingOneWaiterDoesNotRevokeAnotherWaitersValidSharedProducer() async throws {
        let race = ManagementObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        try await race.acquire(scope)
        let revision = race.feed.revision, boundaries = race.boundaries
        let owner = race.action(within: scope)
        let request = try await race.nextRequest(after: revision)
        let waiter = race.action(within: scope)
        try await race.until { race.boundaries == boundaries + 2 }
        waiter.cancel()
        let fresh = race.sample(request)
        race.deliver(request, fresh)
        #expect(await owner.value == fresh)
        #expect(await waiter.value == nil)
        #expect(race.feed.managementSnapshot == fresh)
    }

    @Test(.timeLimit(.minutes(1)))
    func aStagedIncompleteDirectoryDoesNotPublishOrReplaceManagementEvidence() async throws {
        let race = ManagementObservationRace(), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        try await race.acquire(scope)
        let old = try #require(race.feed.managementSnapshot), published = race.feed.snapshot
        let staging = CurrentDesktopWindows.InitialDirectoryStaging { $0.native?.catalogComplete == false }
        let action = race.action(within: scope, staging: staging)
        let request = try await race.nextRequest(after: old.revision), staged = race.sample(request, complete: false)
        race.deliver(request, staged)
        #expect(await action.value == staged && staging.stagedRevision == request.revision)
        #expect(race.feed.managementSnapshot == old && race.feed.snapshot == published)
        let nextAction = race.action(within: scope)
        let next = try await race.nextRequest(after: request.revision), bad = race.sample(next, complete: false)
        race.deliver(next, bad)
        #expect(await nextAction.value == bad && race.feed.managementSnapshot == bad)
    }

    @Test(.timeLimit(.minutes(1)))
    func aLateUIPublisherCannotRollManagementBackToItsOlderIncompleteDirectory() async throws {
        let race = ManagementObservationRace(), hold = ManagementPublicationHold()
        defer { hold.open(); race.close() }
        try await race.start()
        let baseline = try #require(race.feed.snapshot)
        race.feed.changed()
        let old = try await race.nextRequest(after: baseline.revision), bad = race.sample(old, complete: false)
        race.holds[old.revision] = hold
        race.deliver(old, bad)
        try await race.until { race.publishing.contains(old.revision) }
        #expect(race.feed.managementSnapshot == bad && race.feed.snapshot == baseline)
        let action = race.action()
        let newer = try await race.nextRequest(after: old.revision), fresh = race.sample(newer)
        race.deliver(newer, fresh)
        #expect(await action.value == fresh && race.feed.managementSnapshot == fresh)
        hold.open()
        try await race.until { race.finishedPublishing.contains(old.revision) }
        // A later producer also fences the old UI/environment publisher. The
        // direct read remains management-only outside an opted-in R4 job.
        #expect(race.feed.snapshot == baseline && race.feed.managementSnapshot == fresh)
        #expect(!race.published.contains(old.revision))
    }
}
