import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class ForegroundPublicationHold {
    private var opened = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    func wait() async {
        if !opened { await withCheckedContinuation { waiters.append($0) } }
    }
    func open() {
        opened = true
        let ready = waiters; waiters.removeAll()
        for waiter in ready { waiter.resume() }
    }
}

/// Only the native responses are supplied. The real queue, feed producer,
/// management commit, observer barriers and publication order run unchanged.
@MainActor private final class ForegroundPublicationRace {
    private struct Pending {
        let request: DesktopReadRequest
        let reply: CheckedContinuation<DesktopSnapshot, any Error>
    }
    let fixture = StageHostGroupProjectionTests()
    let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let hint: StageHostAsyncObservationHint?
    private var pending = [UInt64: Pending]()
    private var holds = [UUID: ForegroundPublicationHold]()
    private var actions = [Task<DesktopSnapshot?, Never>]()
    private var closed = false
    var sessionAvailable = true
    var started = [UUID](), ended = 0, readFinished = Set<UUID>()
    var jobResults = [UUID: DesktopSnapshot]()
    var requested = [UInt64: DesktopReadRequest]()
    var publicationHolds = [UInt64: ForegroundPublicationHold]()
    var nilHold: ForegroundPublicationHold?, allPublicationsHold: ForegroundPublicationHold?
    var publishing = [UInt64?](), finishedPublishing = [UInt64?](), didSample = 0
    var foregroundPublished = [UInt64?]()
    var joined = Set<UInt64>()
    var observerWaits = 0
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { [weak self] in self?.sessionAvailable == true },
       asynchronousFingerprint: { [hint] in await hint?.wait(); return nil }, navigation: navigation)

    init(blockHints: Bool = false) { hint = blockHints ? .init() : nil }
    func signal() { changes.continuation.yield(()) }
    func until(_ condition: () -> Bool) async throws {
        var events = changes.stream.makeAsyncIterator()
        while !condition() {
            guard await events.next() != nil else { throw ReaderFailure.unavailable }
        }
    }
    private func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        guard !closed else { throw ReaderFailure.unavailable }
        return try await withCheckedThrowingContinuation { reply in
            requested[request.revision] = request
            pending[request.revision] = .init(request: request, reply: reply)
            signal()
        }
    }
    func nextRequest(after revision: UInt64) async throws -> DesktopReadRequest {
        try await until { pending.keys.contains { $0 > revision } }
        let next = try #require(pending.keys.filter { $0 > revision }.min())
        return try #require(pending[next]?.request)
    }
    func sample(_ request: DesktopReadRequest, complete: Bool = true, capped: Bool = false, age: Double = 0,
                accessibility: AXReadStatus = .available) -> DesktopSnapshot {
        var row = fixture.window(17)
        row.metadata?.overviewOrdinaryRole = true; row.metadata?.minimized = false; row.metadata?.fullScreen = false
        var result = fixture.snapshot([row], complete: complete, request: request, accessibility: accessibility)
        let native = result.native!
        result.sampledFrom = result.sampledFrom.addingTimeInterval(-age)
        result.sampledTo = result.sampledTo.addingTimeInterval(-age)
        result.native = .init(population: native.population, accessibility: native.accessibility, spaces: native.spaces,
            rows: native.rows, windowLimitReached: capped, beganUptime: native.beganUptime - age,
            endedUptime: native.endedUptime - age, stageManagerEnabled: native.stageManagerEnabled, catalogComplete: complete)
        if !complete { result.native?.catalogIssues = ["windowRosterChanged"] }
        return result
    }
    func deliver(_ request: DesktopReadRequest, _ value: DesktopSnapshot?) {
        guard let pending = pending.removeValue(forKey: request.revision) else {
            Issue.record("The actual native request must be answered once."); return
        }
        if let value { pending.reply.resume(returning: value) }
        else { pending.reply.resume(throwing: ReaderFailure.unavailable) }
        signal()
    }
    func start(age: Double = 0) async throws -> DesktopSnapshot {
        feed.didSample = { [weak self] in self?.didSample += 1; self?.signal() }
        feed.didPublishForegroundRead = { [weak self] revision in self?.foregroundPublished.append(revision); self?.signal() }
        feed.didJoinPendingRead = { [weak self] revision in self?.joined.insert(revision); self?.signal() }
        feed.didWaitForMetadataRead = { [weak self] reason in
            if reason == "observer-navigation" { self?.observerWaits += 1 }
            self?.signal()
        }
        feed.beforePublishingRead = { [weak self] revision in
            guard let self else { return }
            publishing.append(revision); signal()
            if let allPublicationsHold { await allPublicationsHold.wait() }
            else if let revision, let hold = publicationHolds[revision] { await hold.wait() }
            else if revision == nil, let nilHold { await nilHold.wait() }
        }
        feed.didFinishPublishingRead = { [weak self] revision in
            self?.finishedPublishing.append(revision); self?.signal()
        }
        feed.observeManagement(true)
        let seed = try await nextRequest(after: 0), initial = sample(seed, age: age)
        try #require(initial.isStructurallyValid && initial.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime))
        deliver(seed, initial)
        try await until { finishedPublishing.contains(seed.revision) }
        return try #require(feed.snapshot)
    }
    @discardableResult func submit(read: Bool = false, fail: Bool = false) throws -> UUID {
        let hold = ForegroundPublicationHold()
        let token = navigation.submit(stage: true, needsInitialObservation: true,
            holdsObserverAdmissionUntilCompletion: true, outcome: { [weak self] _ in
                self?.ended += 1; self?.signal()
            }) { [self] token in
                started.append(token); signal()
                if read {
                    if let result = await feed.readAfterAction() { jobResults[token] = result }
                    readFinished.insert(token); signal()
                }
                await hold.wait()
                if fail { throw StageSwitchError.interrupted }
            }
        let accepted = try #require(token)
        holds[accepted] = hold
        return accepted
    }
    func finish(_ token: UUID) { holds[token]?.open() }
    func action(after: Bool = true, staging: CurrentDesktopWindows.InitialDirectoryStaging? = nil,
                within scope: StageMetadataReadScope? = nil,
                afterSelection boundary: NativeSidebarNavigation.R4InitialReadBoundary? = nil) -> Task<DesktopSnapshot?, Never> {
        let task = Task {
            if after { return await feed.readAfterAction(staging: staging, within: scope, afterSelection: boundary) }
            return await feed.readNow()
        }
        actions.append(task)
        return task
    }
    func close() {
        closed = true
        navigation.setDispatchAvailable(false)
        for action in actions { action.cancel() }
        for hold in holds.values { hold.open() }
        for hold in publicationHolds.values { hold.open() }
        nilHold?.open(); allPublicationsHold?.open()
        feed.beforePublishingRead = nil
        feed.beforeForegroundReadPublication = nil
        feed.observeManagement(false)
        for value in pending.values { value.reply.resume(throwing: ReaderFailure.unavailable) }
        pending.removeAll()
        hint?.release(); changes.continuation.finish()
    }
}

@MainActor struct StageHostForegroundPublicationTests {
    @Test(.timeLimit(.minutes(1)), arguments: ["producer", "publication", "nil", "owner", "session"])
    func heldEditRetiresAnEarlierObserverBeforePreviewDrain(_ timing: String) async throws {
        let race = ForegroundPublicationRace(blockHints: true)
        let confirmation = ForegroundPublicationHold(), publication = ForegroundPublicationHold()
        defer { confirmation.open(); publication.open(); race.close() }
        let seed = try await race.start(), samples = race.didSample
        race.feed.changed()
        let old = try await race.nextRequest(after: seed.revision)
        let incomplete = race.sample(old, complete: false)
        if timing == "publication" {
            race.publicationHolds[old.revision] = publication
            race.deliver(old, incomplete)
            try await race.until { race.publishing.count == 2 }
        }
        var confirming = false, entered = false
        race.navigation.confirmDispatch = {
            confirming = true; race.signal()
            await confirmation.wait()
            return true
        }
        let ticket = IndependentStageGroupEditing.enqueue(navigation: race.navigation,
            current: { true }, input: { [1] }) { current in
            guard current() else { throw StageSwitchError.interrupted }
            entered = true
        }
        let job = try #require(ticket.job)
        #expect(race.navigation.blocksObserverAdmission)
        try await race.until { confirming }
        #expect(race.navigation.lastAcceptedR4Selection == nil)
        #expect(race.navigation.activeR4DisplayStamp == nil)
        #expect(race.navigation.initialR4ReadBoundary(for: job) == nil)
        if timing == "owner" { race.navigation.setDispatchAvailable(false) }
        if timing == "session" { race.sessionAvailable = false }
        if timing == "publication" { publication.open() }
        else { race.deliver(old, timing == "nil" ? nil : incomplete) }
        try await race.until { race.finishedPublishing.count == 2 }
        #expect(race.didSample == samples && race.feed.snapshot == seed)
        #expect(race.feed.prepareInitialDirectory(seed, current: { true }) == nil)
        if timing == "owner" || timing == "session" {
            #expect(race.feed.managementSnapshot == nil)
            ticket.cancel()
        } else {
            // A finished producer keeps its actual management result. Its
            // delayed UI callback has no right to cancel the accepted edit.
            #expect(race.feed.managementSnapshot == (timing == "publication" ? incomplete : seed))
        }
        confirmation.open()
        if timing == "owner" || timing == "session" {
            await #expect(throws: (any Error).self) { try await ticket.value() }
            #expect(!entered)
        } else {
            try await ticket.value()
            #expect(entered && !race.navigation.blocksObserverAdmission)
            race.feed.changed()
            let next = try await race.nextRequest(after: old.revision)
            let fresh = race.sample(next)
            race.deliver(next, fresh)
            try await race.until { race.finishedPublishing.count == 3 }
            #expect(race.feed.snapshot == fresh && race.didSample == samples + 1)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["beforeInput", "incomplete", "nil",
        "newChoice", "jobFinished", "ownership", "session"])
    func anOldObserverDrainsWithoutReplacingTheNewSelectionsRosterOrEnvironment(_ change: String) async throws {
        let race = ForegroundPublicationRace(blockHints: true), confirmation = ForegroundPublicationHold()
        defer { confirmation.open(); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        let original = try #require(seed.windows.first)
        let key = try #require(DesktopWindowKey(original))
        let appearance = try #require(race.feed.lifetime(of: key))
        race.feed.changed()
        let old = try await race.nextRequest(after: seed.revision)
        var stale = race.sample(old, complete: change != "incomplete")
        var confirming = false
        race.navigation.confirmDispatch = {
            confirming = true; race.signal()
            await confirmation.wait()
            return true
        }
        let job = try race.submit()
        try await race.until { confirming }
        // The unconfirmed roster cannot retire even a missing original. Its
        // actual native bracket precedes this input, regardless of when the
        // older producer delivers its result.
        stale.windows.removeAll()
        confirmation.open()
        try await race.until { race.started.contains(job) }
        let boundary = try #require(race.navigation.initialR4ReadBoundary(for: job))
        #expect(stale.native!.beganUptime < boundary.afterUptime)
        let joiner = race.action(after: false)
        try await race.until { race.joined.contains(old.revision) }
        switch change {
        case "newChoice": _ = try race.submit()
        case "jobFinished":
            race.finish(job)
            try await race.until { race.ended == 1 }
        case "ownership":
            race.navigation.setDispatchAvailable(false)
            race.navigation.setDispatchAvailable(true)
        case "session": race.sessionAvailable = false
        default: break
        }
        race.deliver(old, change == "nil" ? nil : stale)
        #expect(await joiner.value == nil)
        try await race.until { race.finishedPublishing.count == 2 }
        #expect(race.feed.snapshot == seed && race.didSample == callbacks)
        #expect(race.feed.lifetime(of: key) == appearance)
        #expect(race.feed.managementSnapshot == (["ownership", "session"].contains(change) ? nil : seed))
        #expect(race.feed.prepareInitialDirectory(seed, current: { true }) == nil)
        #expect(race.foregroundPublished.isEmpty)
        if ["beforeInput", "incomplete", "nil"].contains(change) {
            #expect(race.navigation.isCurrent(job) && race.navigation.issue == nil)
            let action = race.action(afterSelection: boundary)
            let current = try await race.nextRequest(after: old.revision), fresh = race.sample(current)
            race.deliver(current, fresh)
            #expect(await action.value == fresh)
            #expect(race.feed.managementSnapshot == fresh && race.feed.snapshot == seed)
            #expect(race.feed.lifetime(of: key) == appearance)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["same", "initialComplete", "superseded", "age", "producer", "scopeEnded"])
    func aPostInputObserverMayOpenOneWitnessWithoutAcquiringForegroundPublicationRights(_ change: String) async throws {
        let race = ForegroundPublicationRace()
        let metadata = StageMetadataReadScope(purpose: .witness)
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        race.feed.observeManagement(true)
        let request = try await race.nextRequest(after: 0)
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        let boundary = try #require(race.navigation.initialR4ReadBoundary(for: job))
        let sample = race.sample(request)
        let finished = try #require(sample.native).endedUptime
        race.feed.directoryBoundaryClock = { finished + 0.001 }
        var entered = false
        race.feed.didBeginAfterActionRead = { _, _ in entered = true; race.signal() }
        let action = race.action(afterSelection: boundary)
        try await race.until { entered }
        race.deliver(request, sample)
        #expect(await action.value == sample)
        // Its real creator is still the observer. Only the explicit post-input
        // offer can be consumed; it does not change latestSelectionRead.
        #expect(race.feed.prepareInitialDirectory(sample, current: { true }) == nil)
        let prepared = race.feed.prepareInitialDirectory(sample, afterSelection: boundary, current: { true })
        let offer = try #require(prepared)
        try await race.feed.acquireMetadataReadScope(metadata, current: { true })
        switch change {
        case "initialComplete":
            #expect(race.navigation.completeInitialObservation(for: job, in: boundary.stamp.epoch))
        case "superseded": _ = try race.submit()
        case "age":
            race.feed.directoryBoundaryClock = { finished + 12.001 }
        case "producer":
            let next = race.action(within: metadata)
            let newer = try await race.nextRequest(after: sample.revision)
            race.deliver(newer, race.sample(newer))
            _ = await next.value
        case "scopeEnded": race.feed.endMetadataReadScope(metadata)
        default: break
        }
        #expect(offer(metadata) == (change == "same" ? sample : nil))
        #expect(offer(metadata) == nil)
        #expect(race.feed.prepareInitialDirectory(sample, current: { true }) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["same", "partial", "producer", "pending", "failedProducer",
        "intent", "feedEpoch", "jobEnded", "session", "age", "scopeEnded", "recovery", "cancel"])
    func aPreparedDirectoryIsConsumedOnceOnlyByItsUnchangedForegroundChoice(_ change: String) async throws {
        let race = ForegroundPublicationRace()
        let metadata = StageMetadataReadScope(purpose: change == "recovery" ? .restoreShow : .witness)
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        let seed = try await race.start()
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        // A foreground joiner cannot relabel an older observer's directory.
        #expect(race.feed.prepareInitialDirectory(seed, current: { true }) == nil)
        let action = race.action()
        let request = try await race.nextRequest(after: seed.revision)
        let prepared = race.sample(request, accessibility: change == "partial" ? .partial : .available)
        race.deliver(request, prepared)
        #expect(await action.value == prepared)
        var current = true
        let preparedOffer = race.feed.prepareInitialDirectory(prepared, current: { current })
        let offer = try #require(preparedOffer)
        try await race.feed.acquireMetadataReadScope(metadata, current: { true })
        var pending: (Task<DesktopSnapshot?, Never>, DesktopReadRequest)?
        switch change {
        case "producer", "pending", "failedProducer":
            let next = race.action(within: metadata)
            let request = try await race.nextRequest(after: prepared.revision)
            if change == "pending" { pending = (next, request) }
            else {
                race.deliver(request, change == "failedProducer" ? nil : race.sample(request))
                _ = await next.value
            }
        case "intent": current = false
        case "feedEpoch": race.feed.invalidate(reason: "prepared-initial-directory-test")
        case "jobEnded": race.finish(job); try await race.until { race.ended == 1 }
        case "session": race.sessionAvailable = false
        case "age":
            let stale = try #require(prepared.native).endedUptime + 12.1
            race.feed.directoryBoundaryClock = { stale }
        case "scopeEnded": race.feed.endMetadataReadScope(metadata)
        default: break
        }
        let received: DesktopSnapshot?
        if change == "cancel" {
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return offer(metadata)
            }
            received = await cancelled.value
        } else { received = offer(metadata) }
        #expect(received == ((change == "same" || change == "partial") ? prepared : nil))
        current = true
        race.feed.directoryBoundaryClock = nil
        #expect(offer(metadata) == nil)
        if let pending {
            race.deliver(pending.1, race.sample(pending.1))
            _ = await pending.0.value
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func eachPublisherRechecksTheJobAfterAnEarlierPublicationSubmitsANewerChoice() async throws {
        let race = ForegroundPublicationRace()
        defer { race.close() }
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        let stamp = try #require(race.navigation.activeR4DisplayStamp)
        var completions = [Bool](), successor: UUID?
        for _ in 0..<2 {
            #expect(race.navigation.onR4DisplayCompletion(for: UUID(), stamp: stamp) { succeeded in
                completions.append(succeeded)
                if completions.count == 1 { successor = try? race.submit() }
                race.signal()
            })
        }
        race.finish(job)
        try await race.until { race.ended == 1 }
        // Dictionary order is irrelevant: whichever publisher runs first
        // synchronously supersedes the job before the second one is admitted.
        #expect(successor != nil && completions == [true, false])
    }

    @Test(.timeLimit(.minutes(1)))
    func completedManagementReadWaitsForItsCreatorWithoutGivingAJoinerDisplayRights() async throws {
        let race = ForegroundPublicationRace(), hold = ForegroundPublicationHold()
        defer { hold.open(); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        var resumed = Set<UInt64>()
        race.feed.beforeForegroundReadPublication = { revision in
            resumed.insert(revision); race.signal()
            await hold.wait()
        }
        let creator = race.action()
        let request = try await race.nextRequest(after: seed.revision), fresh = race.sample(request)
        let joiner = race.action(after: false)
        try await race.until { race.joined.contains(request.revision) }
        race.deliver(request, fresh)
        try await race.until { resumed.contains(request.revision) }
        #expect(await joiner.value == fresh)
        #expect(race.feed.managementSnapshot == fresh && race.feed.snapshot == seed)
        #expect(resumed == [request.revision] && race.requested.count == 2 && race.didSample == callbacks)
        hold.open()
        #expect(await creator.value == fresh)
        #expect(race.feed.snapshot == seed && race.feed.managementSnapshot == fresh && race.didSample == callbacks)
        #expect(race.foregroundPublished.isEmpty)
        race.finish(job)
        try await race.until { race.ended == 1 }
        #expect(race.feed.snapshot == fresh && race.foregroundPublished == [fresh.revision])
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["jobEnded", "systemEpoch", "feedEpoch", "metadataRevoked", "cancelled", "sameRevisionFailure"])
    func creatorRechecksPublicationRightsAfterItsProducerHasAlreadyFinished(_ change: String) async throws {
        let race = ForegroundPublicationRace(blockHints: true)
        let creatorHold = ForegroundPublicationHold(), observerHold = ForegroundPublicationHold()
        let scope = StageMetadataReadScope()
        defer { creatorHold.open(); observerHold.open(); race.feed.endMetadataReadScope(scope); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        if change == "metadataRevoked" { try await race.feed.acquireMetadataReadScope(scope, current: { true }) }
        var resumed = false
        race.feed.beforeForegroundReadPublication = { _ in
            resumed = true; race.signal()
            await creatorHold.wait()
        }
        race.allPublicationsHold = observerHold
        let creator = race.action(within: change == "metadataRevoked" ? scope : nil)
        let request = try await race.nextRequest(after: seed.revision), fresh = race.sample(request)
        race.deliver(request, fresh)
        try await race.until { resumed }
        #expect(race.feed.managementSnapshot == fresh && race.feed.snapshot == seed && race.didSample == callbacks)
        switch change {
        case "jobEnded": race.finish(job); try await race.until { race.ended == 1 }
        case "systemEpoch": race.navigation.setDispatchAvailable(false); race.navigation.setDispatchAvailable(true)
        case "feedEpoch":
            race.feed.invalidate(reason: "completed-creator-publication-test")
            // Invalidation synchronously publishes the new epoch's nil state.
            // That required callback precedes release of the old creator.
            #expect(race.feed.snapshot == nil && race.feed.managementSnapshot == nil && race.didSample == callbacks + 1)
        case "metadataRevoked": race.feed.endMetadataReadScope(scope)
        case "cancelled": creator.cancel()
        case "sameRevisionFailure":
            race.sessionAvailable = false
            #expect(await race.action(after: false).value == nil && race.feed.revision == request.revision)
        default: Issue.record("Unhandled fixture")
        }
        let callbacksAfterRevocation = race.didSample
        #expect(callbacksAfterRevocation == callbacks + (change == "feedEpoch" ? 1 : 0))
        creatorHold.open()
        let result = await creator.value
        if change == "feedEpoch" {
            #expect(result == nil && race.feed.snapshot == nil && race.feed.managementSnapshot == nil)
        } else {
            #expect(race.feed.snapshot == seed)
            #expect(result == (change == "metadataRevoked" ? nil : fresh))
            #expect(race.feed.managementSnapshot == (change == "sameRevisionFailure" ? nil : fresh))
        }
        #expect(race.didSample == callbacksAfterRevocation)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["good", "bad", "nil"])
    func aFinishedOldCreatorCannotOverwriteANewerProducerAfterResuming(_ kind: String) async throws {
        let race = ForegroundPublicationRace(), hold = ForegroundPublicationHold()
        defer { hold.open(); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        var heldRevision: UInt64?, resumed = false
        race.feed.beforeForegroundReadPublication = { revision in
            if revision == heldRevision { resumed = true; race.signal(); await hold.wait() }
        }
        let creator = race.action()
        let original = try await race.nextRequest(after: seed.revision), old = race.sample(original)
        heldRevision = original.revision
        race.deliver(original, old)
        try await race.until { resumed }
        let newer = race.action()
        let request = try await race.nextRequest(after: original.revision)
        let latest = kind == "nil" ? nil : race.sample(request, complete: kind != "bad")
        race.deliver(request, latest)
        #expect(await newer.value == latest && race.feed.snapshot == (kind == "good" ? seed : latest) && race.feed.managementSnapshot == latest)
        hold.open()
        #expect(await creator.value == old)
        #expect(race.feed.snapshot == (kind == "good" ? seed : latest) && race.feed.managementSnapshot == latest && race.didSample == callbacks)
        race.finish(job)
        try await race.until { race.ended == 1 }
        #expect(race.feed.snapshot == latest && race.foregroundPublished == [latest?.revision])
    }

    @Test(.timeLimit(.minutes(1)))
    func continuousR4JobsPublishOnlyTheLatestSuccessfulJobWithoutCallingTheObserverConsumers() async throws {
        let race = ForegroundPublicationRace()
        defer { race.close() }
        // A deferred candidate remains a real receipt across multiple frames;
        // it does not refresh the age of the older displayed or pending sample.
        let seed = try await race.start(age: 10), callbacks = race.didSample
        let firstJob = try race.submit(read: true)
        let first = try await race.nextRequest(after: seed.revision), fresh = race.sample(first)
        race.deliver(first, fresh)
        try await race.until { race.readFinished.contains(firstJob) }
        #expect(race.feed.snapshot == seed && race.feed.managementSnapshot == fresh && race.didSample == callbacks)
        let firstStamp = try #require(race.navigation.activeR4DisplayStamp)
        #expect(race.navigation.completeInitialObservation(for: firstJob, in: firstStamp.epoch))
        let secondJob = try race.submit(read: true)
        #expect(!race.navigation.isCurrent(firstJob) && race.navigation.isActiveR4DisplayStamp(firstStamp))
        let oldJobRead = race.action()
        let second = try await race.nextRequest(after: first.revision), newer = race.sample(second)
        race.deliver(second, newer)
        #expect(await oldJobRead.value == newer && race.feed.snapshot == seed && race.feed.managementSnapshot == newer)
        try await Task.sleep(for: .milliseconds(2100))
        #expect(!seed.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime))
        #expect(newer.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime))
        #expect(race.didSample == callbacks && race.navigation.blocksObserverAdmission)
        race.finish(firstJob)
        let third = try await race.nextRequest(after: second.revision), nextJobSample = race.sample(third)
        race.deliver(third, nextJobSample)
        try await race.until { race.readFinished.contains(secondJob) }
        #expect(!race.navigation.isActiveR4DisplayStamp(firstStamp) && race.feed.snapshot == seed)
        #expect(race.foregroundPublished.isEmpty && race.feed.managementSnapshot == nextJobSample)
        #expect(race.didSample == callbacks)
        race.finish(secondJob)
        try await race.until { race.ended == 2 }
        #expect(race.feed.snapshot == nextJobSample && race.foregroundPublished == [nextJobSample.revision])
        let observer = try await race.nextRequest(after: third.revision)
        race.deliver(observer, race.sample(observer))
        try await race.until { race.finishedPublishing.contains(observer.revision) }
        #expect(race.didSample == callbacks + 1 && !race.navigation.isDispatching)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["incomplete", "missing", "capped", "permission"])
    func currentForegroundFailuresNeverLeaveTheOldGoodSnapshotAsTheCurrentObservation(_ kind: String) async throws {
        let race = ForegroundPublicationRace(), hold = ForegroundPublicationHold()
        defer { hold.open(); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        var creatorResumed = false
        race.feed.beforeForegroundReadPublication = { _ in
            creatorResumed = true; race.signal(); await hold.wait()
        }
        let job = try race.submit(read: true)
        let request = try await race.nextRequest(after: seed.revision)
        let result = kind == "missing" ? nil : race.sample(request, complete: kind != "incomplete", capped: kind == "capped",
                                                          accessibility: kind == "permission" ? .denied : .available)
        race.deliver(request, result)
        try await race.until { creatorResumed }
        // A bad producer replaces presentation before its creator can resume,
        // even though good results now wait for successful job completion.
        #expect(!race.readFinished.contains(job))
        #expect(race.feed.snapshot == result && race.feed.managementSnapshot == result)
        #expect(race.didSample == callbacks && race.navigation.blocksObserverAdmission)
        #expect(race.feed.snapshot != seed)
        hold.open()
        try await race.until { race.readFinished.contains(job) }
        race.finish(job)
        try await race.until { race.ended == 1 }
        #expect(race.feed.snapshot == result && race.foregroundPublished == [result?.revision])
    }

    @Test(.timeLimit(.minutes(1)))
    func completedMetadataReadsCoalesceUntilTheOriginalJobSucceedsAfterItsScopeEnds() async throws {
        let race = ForegroundPublicationRace(blockHints: true), scope = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        try await race.feed.acquireMetadataReadScope(scope, current: { true })
        var previous = seed.revision, latest = seed
        for _ in 0..<3 {
            let action = race.action(within: scope)
            let request = try await race.nextRequest(after: previous), fresh = race.sample(request)
            race.deliver(request, fresh)
            #expect(await action.value == fresh)
            #expect(race.feed.hasMetadataReadScope(scope) && race.feed.managementSnapshot == fresh)
            #expect(race.feed.snapshot == seed && race.foregroundPublished.isEmpty && race.didSample == callbacks)
            previous = request.revision; latest = fresh
        }
        #expect(race.requested.count == 4)
        race.feed.endMetadataReadScope(scope)
        #expect(!race.feed.hasMetadataReadScope(scope) && race.feed.snapshot == seed)
        race.finish(job)
        try await race.until { race.ended == 1 }
        #expect(race.feed.snapshot == latest && race.feed.managementSnapshot == latest)
        #expect(race.foregroundPublished == [latest.revision] && race.didSample == callbacks)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["failedJob", "scopeStillOpen", "newScope", "pendingRevoked", "expired", "ownerEpoch", "feedEpoch"])
    func aQueuedGoodDisplayCannotSurviveItsActualCompletionFences(_ change: String) async throws {
        let race = ForegroundPublicationRace(blockHints: true)
        let scope = StageMetadataReadScope(), nextScope = StageMetadataReadScope()
        defer {
            race.feed.endMetadataReadScope(scope); race.feed.endMetadataReadScope(nextScope); race.close()
        }
        let seed = try await race.start()
        let job = try race.submit(fail: change == "failedJob")
        try await race.until { race.started.contains(job) }
        try await race.feed.acquireMetadataReadScope(scope, current: { true })
        let action = race.action(within: scope)
        let request = try await race.nextRequest(after: seed.revision), fresh = race.sample(request)
        race.deliver(request, fresh)
        #expect(await action.value == fresh && race.feed.managementSnapshot == fresh)
        #expect(race.feed.snapshot == seed && race.foregroundPublished.isEmpty)
        if change != "scopeStillOpen" && change != "pendingRevoked" { race.feed.endMetadataReadScope(scope) }
        switch change {
        case "newScope":
            // No newer native reply is needed: starting a different scope is
            // enough to discard the old completed display receipt permanently.
            try await race.feed.acquireMetadataReadScope(nextScope, current: { true })
            race.feed.endMetadataReadScope(nextScope)
        case "pendingRevoked":
            let later = race.action(within: scope)
            let next = try await race.nextRequest(after: request.revision)
            race.feed.endMetadataReadScope(scope)
            race.deliver(next, race.sample(next))
            #expect(await later.value == nil && race.feed.managementSnapshot == nil)
        case "expired":
            race.feed.foregroundPublicationClock = {
                (Date().addingTimeInterval(30), ProcessInfo.processInfo.systemUptime + 30)
            }
        case "ownerEpoch":
            race.navigation.setDispatchAvailable(false)
            race.navigation.setDispatchAvailable(true)
        case "feedEpoch": race.feed.invalidate(reason: "queued-good-display-test")
        default: break
        }
        race.finish(job)
        try await race.until { race.ended == 1 }
        #expect(race.foregroundPublished.isEmpty)
        #expect(race.feed.snapshot == (change == "feedEpoch" ? nil : seed))
        // Closing after a failed flush cannot replay the already-consumed job.
        race.feed.endMetadataReadScope(scope)
        #expect(race.foregroundPublished.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func aStagedResultIsWithheldFromBothManagementAndR4DisplayPublication() async throws {
        let race = ForegroundPublicationRace()
        defer { race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        let staging = CurrentDesktopWindows.InitialDirectoryStaging { $0.native?.catalogComplete == false }
        let action = race.action(staging: staging)
        let request = try await race.nextRequest(after: seed.revision), bad = race.sample(request, complete: false)
        race.deliver(request, bad)
        #expect(await action.value == bad && staging.stagedRevision == request.revision)
        #expect(race.feed.snapshot == seed && race.feed.managementSnapshot == seed && race.didSample == callbacks)
        let final = race.action()
        let next = try await race.nextRequest(after: request.revision), fresh = race.sample(next)
        race.deliver(next, fresh)
        #expect(await final.value == fresh && race.feed.snapshot == seed && race.feed.managementSnapshot == fresh)
        #expect(race.didSample == callbacks)
        race.finish(job)
        try await race.until { race.ended == 1 }
        #expect(race.feed.snapshot == fresh && race.foregroundPublished == [fresh.revision])
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["good", "bad", "nil"])
    func aLateObserverCannotPublishOrRunItsEnvironmentConsumersAfterTheNewForegroundReceipt(_ kind: String) async throws {
        let race = ForegroundPublicationRace(), hold = ForegroundPublicationHold()
        defer { hold.open(); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        race.feed.changed()
        let old = try await race.nextRequest(after: seed.revision)
        if kind == "nil" { race.nilHold = hold } else { race.publicationHolds[old.revision] = hold }
        let oldResult = kind == "nil" ? nil : race.sample(old, complete: kind != "bad")
        race.deliver(old, oldResult)
        try await race.until { race.publishing.count == 2 }
        #expect(race.feed.snapshot == seed && race.feed.managementSnapshot == oldResult)
        let job = try race.submit(read: true)
        let newer = try await race.nextRequest(after: old.revision), fresh = race.sample(newer)
        race.deliver(newer, fresh)
        try await race.until { race.readFinished.contains(job) }
        #expect(race.feed.snapshot == seed && race.feed.managementSnapshot == fresh)
        hold.open()
        try await race.until { race.finishedPublishing.count == 2 }
        // didSample is after the environment/held/split pipeline. The strict
        // publication fence returns before that whole original callback path.
        #expect(race.didSample == callbacks && race.feed.snapshot == seed && race.feed.managementSnapshot == fresh)
        race.finish(job)
        try await race.until { race.ended == 1 }
        #expect(race.feed.snapshot == fresh && race.foregroundPublished == [fresh.revision])
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["observer", "direct"])
    func anR4JoinerCannotRetroactivelyGiveAnOlderProducerItsDisplayStamp(_ origin: String) async throws {
        let race = ForegroundPublicationRace(), hold = ForegroundPublicationHold()
        defer { hold.open(); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        var original: Task<DesktopSnapshot?, Never>?
        if origin == "observer" { race.feed.changed() }
        else { original = race.action(after: false) }
        let old = try await race.nextRequest(after: seed.revision)
        race.publicationHolds[old.revision] = hold
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        let joiner = race.action(after: false)
        try await race.until { race.joined.contains(old.revision) }
        let fresh = race.sample(old)
        race.deliver(old, fresh)
        #expect(await joiner.value == fresh)
        if let original { #expect(await original.value == fresh) }
        #expect(race.feed.managementSnapshot == fresh && race.feed.snapshot == seed && race.didSample == callbacks)
        if origin == "observer" {
            try await race.until { race.publishing.contains(old.revision) }
            hold.open()
            try await race.until { race.finishedPublishing.contains(old.revision) }
            // This real post-input read may serve the foreground's initial
            // directory. Its older observer never acquires presentation rights.
            #expect(race.feed.snapshot == seed && race.didSample == callbacks)
            #expect(race.feed.managementSnapshot == fresh)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["jobEnded", "systemEpoch", "feedEpoch", "metadataRevoked"])
    func aLateCreatorCannotUseAnEndedJobOrRevokedReadToPublishDirectly(_ change: String) async throws {
        let race = ForegroundPublicationRace(blockHints: change == "jobEnded"), hold = ForegroundPublicationHold()
        let scope = StageMetadataReadScope()
        defer { hold.open(); race.feed.endMetadataReadScope(scope); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        if change == "metadataRevoked" { try await race.feed.acquireMetadataReadScope(scope, current: { true }) }
        let action = race.action(within: change == "metadataRevoked" ? scope : nil)
        let request = try await race.nextRequest(after: seed.revision)
        let stamp = try #require(race.navigation.activeR4DisplayStamp)
        race.allPublicationsHold = hold
        switch change {
        case "jobEnded": race.finish(job); try await race.until { race.ended == 1 }
        case "systemEpoch": race.navigation.setDispatchAvailable(false); race.navigation.setDispatchAvailable(true)
        case "feedEpoch": race.feed.invalidate(reason: "foreground-publication-test")
        default: race.feed.endMetadataReadScope(scope)
        }
        let afterInvalidationCallbacks = race.didSample
        let fresh = race.sample(request)
        race.deliver(request, fresh)
        let result = await action.value
        if change == "feedEpoch" {
            #expect(result == nil && race.feed.snapshot == nil && race.feed.managementSnapshot == nil)
        } else if change == "metadataRevoked" {
            #expect(result == nil && race.feed.snapshot == seed && race.feed.managementSnapshot == nil)
        } else {
            #expect(result == fresh && race.feed.snapshot == seed && race.feed.managementSnapshot == fresh)
            #expect(!race.navigation.isActiveR4DisplayStamp(stamp))
        }
        #expect(race.didSample == afterInvalidationCallbacks)
        if change == "jobEnded" {
            // The detector is held. Only the completed old creator's ordinary
            // notification can wake this new observer; its publication is held.
            try await race.until { race.publishing.count > 1 || race.requested.keys.contains { $0 > request.revision } }
            #expect(race.didSample == callbacks && race.feed.snapshot == seed)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aPreProducerFailureFencesTheOlderGoodObserverAtTheSameRevisionWithoutInventingAPublication() async throws {
        let race = ForegroundPublicationRace(), hold = ForegroundPublicationHold()
        defer { hold.open(); race.close() }
        let seed = try await race.start(), callbacks = race.didSample
        race.feed.changed()
        let old = try await race.nextRequest(after: seed.revision), good = race.sample(old)
        race.publicationHolds[old.revision] = hold
        race.deliver(old, good)
        try await race.until { race.publishing.contains(old.revision) }
        let job = try race.submit()
        try await race.until { race.started.contains(job) }
        race.sessionAvailable = false
        #expect(await race.action(after: false).value == nil)
        #expect(race.feed.revision == old.revision && race.feed.managementSnapshot == nil && race.feed.snapshot == seed)
        hold.open()
        try await race.until { race.finishedPublishing.contains(old.revision) }
        #expect(race.feed.snapshot == seed && race.feed.managementSnapshot == nil && race.didSample == callbacks)
        race.finish(job)
        try await race.until { race.finishedPublishing.contains(nil) }
        #expect(race.feed.snapshot == nil && race.feed.managementSnapshot == nil && race.didSample >= callbacks + 1)
        #expect(race.feed.revision == old.revision)
    }
}
