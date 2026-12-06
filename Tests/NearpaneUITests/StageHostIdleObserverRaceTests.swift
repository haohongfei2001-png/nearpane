import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class IdleObserverHold {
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

/// The owner context is injected; admission, producer identity, staging,
/// metadata exclusion and publication run through the real feed.
@MainActor private final class IdleObserverRace {
    private struct Pending {
        let request: DesktopReadRequest
        let reply: CheckedContinuation<DesktopSnapshot, any Error>
    }
    let fixture = StageHostGroupProjectionTests()
    let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
    private let profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var pending = [UInt64: Pending]()
    private var tasks = [Task<DesktopSnapshot?, Never>]()
    private var closed = false
    var owner = UUID(), current = true, accept = true, superseded = false
    var contextBudget = 0, contexts = 0, revocations = 0
    var eligible = [UInt64](), accepted = [UInt64]()
    var joined = Set<UInt64>(), publishing = Set<UInt64>(), finishedPublishing = Set<UInt64>()
    var published = [UInt64](), nilPublications = 0
    var environments = [DesktopSnapshot]()
    var requests = [UInt64: DesktopReadRequest]()
    var holds = [UInt64: IdleObserverHold]()
    var metadataWaits = [String]()
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { true }, fingerprint: { nil }, stageGroupProfile: profile, navigation: navigation)

    func signal() { changes.continuation.yield(()) }
    func until(_ predicate: () -> Bool) async throws {
        var events = changes.stream.makeAsyncIterator()
        while !predicate() {
            guard await events.next() != nil else { throw ReaderFailure.unavailable }
        }
    }
    private func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        guard !closed else { throw ReaderFailure.unavailable }
        // Preserve an old native reply across cancellation for the epoch race.
        return try await withCheckedThrowingContinuation { reply in
            requests[request.revision] = request
            pending[request.revision] = .init(request: request, reply: reply)
            signal()
        }
    }
    func nextRequest(after revision: UInt64) async throws -> DesktopReadRequest {
        try await until { pending.keys.contains { $0 > revision } }
        let next = try #require(pending.keys.filter { $0 > revision }.min())
        return try #require(pending[next]?.request)
    }
    func key(_ number: UInt32) -> DesktopWindowKey { .init(pid: 614, birth: 3400, number: number) }
    func sample(_ request: DesktopReadRequest, complete: Bool = true) -> DesktopSnapshot {
        let rows = [UInt32(17), 18].enumerated().map { rank, number in
            var row = fixture.window(number, rank: rank)
            row.metadata?.overviewOrdinaryRole = true
            row.metadata?.minimized = false; row.metadata?.fullScreen = false
            return row
        }
        var result = fixture.snapshot(rows, complete: complete, request: request, accessibility: .partial)
        if !complete {
            result.native?.catalogIssues = ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=99"]
            let newcomer = CatalogIssueWindowFacts.Sample(pid: 614, birth: 3400, frame: fixture.rect,
                reportedOnscreen: true, observedOnscreen: true, active: true, ordered: true, ownerUnhidden: true)
            let role = CatalogIssueWindowFacts.Role(firstPID: nil, source: .notRequested,
                ownerRead: false, windowRead: false, everyNumberKnown: nil, allRolesRead: nil,
                ordinary: nil, minimized: nil, fullscreen: nil)
            result.native?.catalogIssueWindows = [.init(issueIndex: 1, number: 99, first: nil, second: newcomer,
                left: nil, right: nil, role: role)]
            var before = CatalogCensusFacts.Sample()
            before.publicRows = 4; before.expandedRows = 4; before.eligibleSurfaceRows = 4; before.acceptedWindows = 2
            var after = before; after.acceptedWindows = 3
            result.native?.catalogCensus = .init(first: before, second: after)
        }
        return result
    }
    func deliver(_ request: DesktopReadRequest, _ value: DesktopSnapshot?) {
        guard let next = pending.removeValue(forKey: request.revision) else {
            Issue.record("A native reply must be consumed only once."); return
        }
        if let value { next.reply.resume(returning: value) }
        else { next.reply.resume(throwing: ReaderFailure.unavailable) }
        signal()
    }
    func start() async throws {
        feed.didSample = { [weak self] in
            guard let self else { return }
            if let revision = feed.snapshot?.revision { published.append(revision) }
            else { nilPublications += 1 }
            signal()
        }
        feed.didJoinPendingRead = { [weak self] revision in self?.joined.insert(revision); self?.signal() }
        feed.didWaitForMetadataRead = { [weak self] reason in self?.metadataWaits.append(reason); self?.signal() }
        feed.beforePublishingRead = { [weak self] revision in
            guard let self, let revision else { return }
            publishing.insert(revision); signal()
            if let hold = holds[revision] { await hold.wait() }
        }
        feed.didFinishPublishingRead = { [weak self] revision in
            if let revision { self?.finishedPublishing.insert(revision) }
            self?.signal()
        }
        feed.didObserveEnvironmentOnly = { [weak self] snapshot in
            self?.environments.append(snapshot); self?.signal()
        }
        feed.observeManagement(true)
        let seed = try await nextRequest(after: 0)
        let good = sample(seed)
        #expect(good.isStructurallyValid)
        deliver(seed, good)
        try await until { finishedPublishing.contains(seed.revision) }
    }
    func enableContext(minimization: Bool = false) {
        contextBudget = 1
        let make: @MainActor () -> CurrentDesktopWindows.IdleObserverReadContext? = { [weak self] in
            guard let self, contextBudget > 0 else { return nil }
            contextBudget -= 1; contexts += 1
            let capturedOwner = owner
            return .init(current: { [weak self] in
                self?.owner == capturedOwner && self?.current == true
            }, sameOwner: { [weak self] in
                self?.owner == capturedOwner
            }, superseded: { [weak self] in
                self?.owner == capturedOwner && self?.superseded == true
            }, eligible: { [weak self] sample in
                guard let self else { return false }
                eligible.append(sample.revision); signal()
                return sample.native?.catalogComplete == false
            }, accepts: { [weak self] _, next in
                guard let self else { return false }
                accepted.append(next.revision); signal()
                return accept && next.native?.catalogComplete == true
            }, revoke: { [weak self] in
                guard let self, owner == capturedOwner else { return false }
                revocations += 1; signal(); return true
            })
        }
        if minimization { feed.makeMinimizationObserverReadContext = { _ in make() } }
        else { feed.makeIdleObserverReadContext = make }
    }
    func stageAndHold(minimization: Bool = false) async throws -> (DesktopReadRequest, IdleObserverHold, DesktopSnapshot) {
        let boundary = feed.revision
        if !minimization { enableContext() }
        feed.changed()
        let first = try await nextRequest(after: boundary)
        if minimization { enableContext(minimization: true) }
        let hold = IdleObserverHold(); holds[first.revision] = hold
        let bad = sample(first, complete: false)
        #expect(bad.isStructurallyValid)
        deliver(first, bad)
        try await until { publishing.contains(first.revision) }
        #expect(eligible == [first.revision])
        return (first, hold, bad)
    }
    func directRead() -> Task<DesktopSnapshot?, Never> {
        let task = Task { await feed.readNow() }
        tasks.append(task); return task
    }
    func close() {
        closed = true
        feed.makeIdleObserverReadContext = nil; feed.makeMinimizationObserverReadContext = nil
        feed.beforePublishingRead = nil
        for task in tasks { task.cancel() }
        for hold in holds.values { hold.open() }
        navigation.setDispatchAvailable(false)
        feed.observeManagement(false)
        for next in pending.values { next.reply.resume(throwing: ReaderFailure.unavailable) }
        pending.removeAll(); changes.continuation.finish()
        try? FileManager.default.removeItem(at: profile)
    }
}

@MainActor struct StageHostIdleObserverRaceTests {
    @Test(.timeLimit(.minutes(1)), arguments: ["returning", "inputChanged", "epochChanged", "badDirectory", "writer"])
    func resumingOrdinaryObservationDoesNotTurnItsOldObserverIntoAnOriginalWindowFailure(_ change: String) async throws {
        let race = IdleObserverRace()
        let metadata = StageMetadataReadScope(purpose: change == "writer" ? .hide : .witness)
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start()
        let before = try #require(race.feed.managementSnapshot)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: race.fixture.display)), nativeSpace: race.fixture.space)
        let key = NativeSpaceWindow(pid: 614, birth: 3400, number: 17)
        let expected = StageWindowSample(scope: scope, generation: UUID(), sequence: 70,
            workArea: race.fixture.rect,
            windows: [key: .init(window: key, lifetime: UUID(), frame: race.fixture.rect, visibility: .visible)],
            focus: nil, nativeID: 4)
        // Like Show Desktop, observation stays active while dispatch is off.
        // Its native producer is still pending when ordinary dispatch resumes.
        if change != "badDirectory" { race.navigation.setDispatchAvailable(false) }
        race.feed.changed()
        let old = try await race.nextRequest(after: before.revision)
        if change != "badDirectory" { race.navigation.setDispatchAvailable(true) }
        let navigationEpoch = race.navigation.ownershipEpoch, owner = race.owner
        var inputCurrent = true, physicalReads = 0, directoryRetries = 0
        let confirmation = Task {
            try await StageWindowEngineHost.readIdleGroup(scope: scope, current: {
                inputCurrent && race.owner == owner && race.navigation.ownershipEpoch == navigationEpoch
            }, retains: { _ in false }, readDirectory: {
                directoryRetries += 1
                return nil
            }, read: {
                try await race.feed.acquireMetadataReadScope(metadata, current: {
                    race.feed.managementSnapshot != nil
                })
                physicalReads += 1
                return expected
            })
        }
        defer { confirmation.cancel() }
        try await race.until { race.metadataWaits.contains("drain") }
        #expect(race.feed.hasMetadataReadReservation(metadata) && !race.feed.hasMetadataReadScope(metadata))
        if change == "inputChanged" { inputCurrent = false }
        if change == "epochChanged" { race.navigation.setDispatchAvailable(false) }
        race.deliver(old, change == "badDirectory" ? nil : race.sample(old))
        var result: StageWindowSample?, failure: StageSwitchError?, rejected = false
        do { result = try await confirmation.value }
        catch { rejected = true; failure = error as? StageSwitchError }
        #expect(result == nil && physicalReads == 0 && directoryRetries == 0)
        #expect(!race.feed.hasMetadataReadReservation(metadata) && race.feed.managementSnapshot == nil)
        #expect(rejected == (change != "returning") && failure == (change == "returning" ? nil : .interrupted))
        if change == "returning" {
            // No immediate retry or old sample is used. The existing observer
            // supplies the next genuine directory before a new full read.
            let next = try await race.nextRequest(after: old.revision), fresh = race.sample(next)
            race.deliver(next, fresh)
            try await race.until { race.published.contains(next.revision) }
            #expect(race.feed.managementSnapshot == fresh && fresh.revision > old.revision)
            race.feed.changed()
            let following = try await race.nextRequest(after: next.revision), latest = race.sample(following)
            let waits = race.metadataWaits.count
            let resumedRead = Task {
                try await StageWindowEngineHost.readIdleGroup(scope: scope,
                    current: { inputCurrent && race.owner == owner && race.navigation.ownershipEpoch == navigationEpoch },
                    retains: { _ in false }, read: {
                        try await race.feed.acquireMetadataReadScope(metadata, current: { race.feed.managementSnapshot != nil })
                        defer { race.feed.endMetadataReadScope(metadata) }
                        #expect(race.feed.hasMetadataReadScope(metadata) && race.feed.managementSnapshot == latest)
                        physicalReads += 1
                        return expected
                    })
            }
            defer { resumedRead.cancel() }
            try await race.until { race.metadataWaits.count > waits }
            race.deliver(following, latest)
            let resumed = try await resumedRead.value
            #expect(resumed?.sequence == expected.sequence && resumed?.windows == expected.windows)
            #expect(physicalReads == 1 && directoryRetries == 0)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func anIdleCreatorsFailureStaysOutOfConsumersUntilItsSingleFreshRead() async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let displayed = race.feed.snapshot, management = race.feed.managementSnapshot
        let directory = race.feed.groups.directory, lifetime = race.feed.lifetime(of: race.key(18))
        let (first, hold, _) = try await race.stageAndHold()
        #expect(race.contexts == 1 && race.feed.snapshot == displayed && race.feed.managementSnapshot == management)
        #expect(race.feed.groups.directory == directory && race.feed.lifetime(of: race.key(18)) == lifetime)
        #expect(race.feed.lifetime(of: race.key(99)) == nil && !race.published.contains(first.revision))
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        let good = race.sample(second)
        race.deliver(second, good)
        try await race.until { race.published.contains(second.revision) }
        #expect(race.feed.snapshot == good && race.feed.managementSnapshot == good)
        #expect(race.eligible == [first.revision] && race.accepted == [second.revision] && race.revocations == 0)
        #expect(!race.published.contains(first.revision) && race.feed.lifetime(of: race.key(18)) == lifetime)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aNativeMinimizationArrivingDuringTheReadKeepsItsReservationUntilAFreshCompleteDirectory(
        reservationPrecedesReply: Bool) async throws {
        let race = IdleObserverRace(), scope = StageMetadataReadScope(purpose: .witness)
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        let displayed = race.feed.snapshot, management = race.feed.managementSnapshot
        let directory = race.feed.groups.directory, lifetime = race.feed.lifetime(of: race.key(18))
        let boundary = race.feed.revision
        race.feed.changed()
        let first = try await race.nextRequest(after: boundary)
        // The notice is confirmed during this observer's native read. Capture
        // draining may finish before or after its incomplete reply is staged.
        race.enableContext(minimization: true)
        var acquired = false
        func acquire() -> Task<Void, any Error> {
            Task {
                try await race.feed.acquireMetadataReadScope(scope, current: {
                    race.current && race.feed.managementSnapshot?.native?.catalogComplete == true
                })
                acquired = true; race.signal()
            }
        }
        var acquisition: Task<Void, any Error>?
        defer { acquisition?.cancel() }
        if reservationPrecedesReply {
            acquisition = acquire()
            try await race.until { race.metadataWaits.contains("drain") }
            let waiting = race.feed.isMetadataReadScopeWaitingForObserver(scope)
            #expect(waiting && !acquired)
        }
        let hold = IdleObserverHold(); race.holds[first.revision] = hold
        race.deliver(first, race.sample(first, complete: false))
        try await race.until { race.publishing.contains(first.revision) }
        #expect(race.contexts == 1 && race.feed.snapshot == displayed && race.feed.managementSnapshot == management)
        #expect(race.feed.groups.directory == directory && race.feed.lifetime(of: race.key(18)) == lifetime)
        #expect(!acquired && !race.feed.hasMetadataReadScope(scope))
        if !reservationPrecedesReply {
            #expect(!race.feed.hasMetadataReadReservation(scope))
            acquisition = acquire()
            try await race.until { race.metadataWaits.contains("drain") }
        }
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        #expect(!acquired && second.revision > first.revision)
        let good = race.sample(second)
        race.deliver(second, good)
        let reserved = try #require(acquisition)
        try await reserved.value
        #expect(acquired && race.feed.hasMetadataReadScope(scope))
        let noLongerWaiting = !race.feed.isMetadataReadScopeWaitingForObserver(scope)
        #expect(noLongerWaiting && race.feed.managementSnapshot == good)
        #expect(race.eligible == [first.revision] && race.accepted == [second.revision] && race.revocations == 0)
        #expect(!race.published.contains(first.revision) && race.published.contains(second.revision))
    }

    @Test(.timeLimit(.minutes(1)), arguments: [StageMetadataReadScope.Purpose.hide, .witness])
    func theSameObserverCanFinishItsOneReadWhileAMetadataReservationWaits(_ purpose: StageMetadataReadScope.Purpose) async throws {
        let race = IdleObserverRace(), scope = StageMetadataReadScope(purpose: purpose)
        let unrelated = StageMetadataReadScope(purpose: purpose)
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        let (first, hold, _) = try await race.stageAndHold()
        var acquired = false
        let acquisition = Task {
            try await race.feed.acquireMetadataReadScope(scope, current: { true })
            acquired = true; race.signal()
        }
        defer { acquisition.cancel() }
        try await race.until { !race.metadataWaits.isEmpty }
        #expect(!acquired && !race.feed.hasMetadataReadScope(scope))
        // Waiting does not relinquish the original reservation. It still has
        // no ready read/write permission, and never lends identity to a peer.
        #expect(race.feed.hasMetadataReadReservation(scope))
        #expect(!race.feed.hasMetadataReadReservation(unrelated))
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        #expect(!acquired && race.feed.hasMetadataReadReservation(scope) && !race.feed.hasMetadataReadScope(scope))
        let good = race.sample(second)
        race.deliver(second, good)
        try await acquisition.value
        #expect(acquired && race.feed.hasMetadataReadReservation(scope) && race.feed.hasMetadataReadScope(scope))
        #expect(race.published.contains(second.revision) && race.feed.managementSnapshot == good && race.revocations == 0)
        race.feed.endMetadataReadScope(scope)
        #expect(!race.feed.hasMetadataReadReservation(scope) && !race.feed.hasMetadataReadScope(scope))
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aSameOwnerSuccessorConsumesTheStagedReadWithoutRevokingItsWindows(_ minimization: Bool) async throws {
        let race = IdleObserverRace(), scope = StageMetadataReadScope(purpose: .witness)
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        let displayed = race.feed.snapshot, management = race.feed.managementSnapshot
        let lifetime = race.feed.lifetime(of: race.key(17))
        let (first, hold, _) = try await race.stageAndHold(minimization: minimization)
        let acquisition = Task { try await race.feed.acquireMetadataReadScope(scope, current: { true }) }
        defer { acquisition.cancel() }
        try await race.until { race.metadataWaits.contains("drain") }
        #expect(race.feed.hasMetadataReadReservation(scope) && !race.feed.hasMetadataReadScope(scope))
        // The injected owner reports a positively reserved successor, rather
        // than treating an unqualified current=false as a harmless interruption.
        race.current = false; race.superseded = true
        hold.open()
        try await acquisition.value
        #expect(race.revocations == 0 && race.accepted.isEmpty && race.environments.isEmpty)
        #expect(!race.published.contains(first.revision) && race.feed.snapshot == displayed)
        #expect(race.feed.managementSnapshot == management && race.feed.lifetime(of: race.key(17)) == lifetime)
        #expect(race.requests.keys.filter { $0 > first.revision }.isEmpty)

        // The successor must perform its own native read. The staged incomplete
        // observer result is neither its opening proof nor a reason to return windows.
        let freshRead = Task { await race.feed.readAfterAction(within: scope) }
        defer { freshRead.cancel() }
        let fresh = try await race.nextRequest(after: first.revision)
        let good = race.sample(fresh)
        race.deliver(fresh, good)
        #expect(await freshRead.value == good)
        #expect(race.feed.managementSnapshot == good && race.revocations == 0)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["ordinary", "stage-manager", "identity"], [false, true])
    func aSupersededFollowupDeliversFreshNativeFactsWithoutPublishingOrLendingItsWindows(_ change: String,
                                                                                       _ minimization: Bool) async throws {
        let race = IdleObserverRace(), scope = StageMetadataReadScope(purpose: .witness)
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        let displayed = race.feed.snapshot, management = race.feed.managementSnapshot
        let directory = race.feed.groups.directory, lifetime = race.feed.lifetime(of: race.key(17))
        let (first, hold, _) = try await race.stageAndHold(minimization: minimization)
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        let waiter = race.directRead()
        try await race.until { race.joined.contains(second.revision) }
        let acquisition = Task { try await race.feed.acquireMetadataReadScope(scope, current: { true }) }
        defer { acquisition.cancel() }
        try await race.until { race.metadataWaits.contains("drain") }
        race.current = false; race.superseded = true
        var fresh = race.sample(second)
        if change == "stage-manager" {
            fresh = race.fixture.snapshot(fresh.windows, stage: true, request: second, accessibility: .partial)
        } else if change == "identity" {
            fresh.windows[0].metadata = .init(number: 17, pid: 615, launchMicroseconds: 3401,
                element: nil, globalFrame: race.fixture.rect, frontToBack: 0, minimized: false,
                fullScreen: false, isOnscreen: true, onActiveDesktop: true, overviewSpaceID: "4")
        }
        #expect(fresh.isStructurallyValid)
        race.deliver(second, fresh)
        #expect(await waiter.value == nil)
        try await acquisition.value
        #expect(race.environments == [fresh]) // Includes the actual negative facts, unmodified.
        #expect(race.revocations == 0 && race.accepted.isEmpty)
        #expect(!race.published.contains(first.revision) && !race.published.contains(second.revision))
        #expect(race.feed.snapshot == displayed && race.feed.managementSnapshot == management)
        #expect(race.feed.managementSnapshot?.revision != race.feed.revision)
        #expect(race.feed.groups.directory == directory && race.feed.lifetime(of: race.key(17)) == lifetime)
        #expect(race.feed.lifetime(of: .init(pid: 615, birth: 3401, number: 17)) == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func anAfterActionWaiterCannotReuseAnEnvironmentOnlyResultEvenWhenItsClocksAreFresh() async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let (first, hold, _) = try await race.stageAndHold()
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        var afterActionBegan = false
        race.feed.didBeginAfterActionRead = { [weak race] _, _ in afterActionBegan = true; race?.signal() }
        let afterAction = Task { await race.feed.readAfterAction() }
        defer { afterAction.cancel() }
        try await race.until { afterActionBegan }
        race.current = false; race.superseded = true
        // Both clocks begin after the joining action, making this eligible for
        // ordinary prior-read reuse except for its actual environment-only receipt.
        race.deliver(second, race.sample(second))
        let replacement = try await race.nextRequest(after: second.revision)
        let good = race.sample(replacement)
        race.deliver(replacement, good)
        #expect(await afterAction.value == good)
        #expect(replacement.revision > second.revision && race.revocations == 0)
        #expect(!race.published.contains(second.revision))
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aSelectionStartingDuringTheIdleFollowupRequiresItsOwnFreshReadWithoutOldOwnerRevocation(_ freshAvailable: Bool) async throws {
        let race = IdleObserverRace(), scope = StageMetadataReadScope(purpose: .hide)
        defer { race.feed.endMetadataReadScope(scope); race.close() }
        try await race.start()
        let (first, hold, _) = try await race.stageAndHold()
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        var acquired = false, proceeded = false
        var foregroundRevision: UInt64?
        var outcome: NativeSidebarNavigation.Outcome?
        let submitted = race.navigation.submit(stage: true, needsInitialObservation: true,
            holdsObserverAdmissionUntilCompletion: true, outcome: { result in
                outcome = result; race.signal()
            }) { token in
                try await race.feed.acquireMetadataReadScope(scope, current: { race.navigation.isCurrent(token) })
                defer { race.feed.endMetadataReadScope(scope) }
                acquired = true; race.signal()
                guard let fresh = await race.feed.readAfterAction(within: scope),
                      fresh.native?.catalogComplete == true,
                      race.navigation.isCurrent(token) else { throw StageSwitchError.unavailable }
                foregroundRevision = fresh.revision
                proceeded = true; race.signal()
            }
        let token = try #require(submitted)
        try await race.until { race.metadataWaits.contains("drain") }
        #expect(race.navigation.isCurrent(token) && !acquired && !proceeded)
        race.deliver(second, race.sample(second))
        let fresh = try await race.nextRequest(after: second.revision)
        // The observer drains its original publication, but cannot revoke the
        // new job or supply that job's required post-input native evidence.
        #expect(race.revocations == 0 && race.accepted.isEmpty)
        #expect(!race.published.contains(second.revision) && acquired && !proceeded)
        #expect(race.feed.hasMetadataReadScope(scope) && fresh.revision > second.revision)
        race.deliver(fresh, freshAvailable ? race.sample(fresh) : nil)
        try await race.until { outcome != nil }
        let completed = try #require(outcome)
        #expect(proceeded == freshAvailable && race.revocations == 0)
        #expect(foregroundRevision == (freshAvailable ? fresh.revision : nil))
        if freshAvailable {
            if case .failure = completed { Issue.record("A fresh current selection should complete") }
        } else {
            if case .success = completed { Issue.record("A failed fresh native read must still reject the selection") }
            #expect(race.feed.managementSnapshot == nil)
        }
        #expect(!race.feed.hasMetadataReadScope(scope))
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["incomplete", "missing", "rejected", "current", "owner-incomplete", "owner-missing", "successor-incomplete", "successor-missing"], [false, true])
    func aFailedSecondReadCannotKeepOldManagementOrAskForAThird(_ failure: String, _ minimization: Bool) async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let old = race.feed.managementSnapshot?.revision
        let (first, hold, _) = try await race.stageAndHold(minimization: minimization)
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        if failure == "rejected" { race.accept = false }
        if failure == "current" { race.current = false }
        let ownerChanged = failure.hasPrefix("owner-")
        if ownerChanged { race.owner = UUID() }
        if failure.hasPrefix("successor-") { race.current = false; race.superseded = true }
        let missing = failure.hasSuffix("missing")
        let incomplete = failure.hasSuffix("incomplete")
        let result = missing ? nil : race.sample(second, complete: !incomplete)
        race.deliver(second, result)
        try await race.until {
            race.nilPublications > 0 || race.published.contains(second.revision) || race.finishedPublishing.contains(first.revision)
        }
        #expect(race.feed.managementSnapshot?.revision != old)
        #expect(race.feed.managementSnapshot?.native?.catalogComplete != true)
        #expect(race.environments.isEmpty)
        #expect(race.eligible == [first.revision] && !race.published.contains(first.revision))
        if ownerChanged {
            #expect(race.revocations == 0 && race.nilPublications == 0 && !race.published.contains(second.revision))
            #expect(race.accepted.isEmpty)
        } else if incomplete || missing {
            // These ordinary outcomes retain the original environment failure
            // path; the injected owner is not an installed native controller.
            #expect(race.revocations == 0)
        } else { #expect(race.revocations == 1 && !race.published.contains(second.revision)) }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func anOldStagedObserverCannotRevokeANewerProducer(beforeItFinishes: Bool) async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let (first, hold, _) = try await race.stageAndHold()
        let newer = race.directRead()
        let request = try await race.nextRequest(after: first.revision)
        let good = race.sample(request)
        if !beforeItFinishes {
            race.deliver(request, good)
            #expect(await newer.value == good && race.feed.managementSnapshot == good)
        }
        hold.open()
        try await race.until { race.finishedPublishing.contains(first.revision) }
        #expect(race.revocations == 0 && race.nilPublications == 0 && race.accepted.isEmpty)
        if beforeItFinishes {
            race.deliver(request, good)
            #expect(await newer.value == good)
        }
        #expect(race.feed.managementSnapshot == good && !race.published.contains(first.revision))
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["context", "navigation", "owner"])
    func losingCurrentBeforeTheSecondReadOnlyRevokesItsUnchangedIdleOwner(_ change: String) async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let old = race.feed.managementSnapshot
        let (first, hold, _) = try await race.stageAndHold()
        if change == "navigation" { race.navigation.setDispatchAvailable(false) }
        else if change == "owner" { race.owner = UUID() }
        else { race.current = false }
        hold.open()
        try await race.until { race.finishedPublishing.contains(first.revision) }
        #expect(race.accepted.isEmpty && !race.published.contains(first.revision))
        if change == "owner" || change == "navigation" {
            #expect(race.revocations == 0 && race.nilPublications == 0 && race.feed.managementSnapshot == old)
        } else {
            #expect(race.revocations == 1 && race.nilPublications == 0 && race.feed.managementSnapshot == nil)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["wall", "native"], [false, true])
    func aLaterRevisionMustAlsoHaveBegunAfterTheSecondReadBoundary(_ clock: String, _ superseded: Bool) async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let (first, hold, bad) = try await race.stageAndHold()
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        if superseded { race.current = false; race.superseded = true }
        var staleStart = race.sample(second)
        if clock == "wall" { staleStart.sampledFrom = bad.sampledFrom }
        else {
            let native = try #require(staleStart.native)
            staleStart.native = .init(population: native.population, accessibility: native.accessibility,
                spaces: native.spaces, rows: native.rows, windowLimitReached: native.windowLimitReached,
                beganUptime: try #require(bad.native?.beganUptime), endedUptime: native.endedUptime,
                stageManagerEnabled: native.stageManagerEnabled, catalogComplete: native.catalogComplete)
        }
        #expect(staleStart.isStructurallyValid)
        race.deliver(second, staleStart)
        try await race.until { race.finishedPublishing.contains(first.revision) }
        #expect(race.feed.managementSnapshot == nil && race.revocations == 1 && race.accepted.isEmpty)
        #expect(race.environments.isEmpty)
        #expect(!race.published.contains(first.revision) && !race.published.contains(second.revision))
    }

    @Test(.timeLimit(.minutes(1)))
    func anObserverJoiningAForegroundProducerCannotStageThatProducersFailure() async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let boundary = race.feed.revision
        race.enableContext()
        let foreground = race.directRead()
        let request = try await race.nextRequest(after: boundary)
        race.feed.changed()
        try await race.until { race.joined.contains(request.revision) }
        let bad = race.sample(request, complete: false)
        race.deliver(request, bad)
        #expect(await foreground.value == bad)
        try await race.until { race.published.contains(request.revision) }
        #expect(race.contexts == 1 && race.eligible.isEmpty && race.accepted.isEmpty && race.revocations == 0)
        #expect(race.feed.managementSnapshot == bad && race.feed.snapshot == bad)
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledSharedWaiterStillReceivesTheOriginalFailureAndCannotCancelTheCreatorsFollowup() async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let boundary = race.feed.revision
        race.enableContext(); race.feed.changed()
        let first = try await race.nextRequest(after: boundary)
        let hold = IdleObserverHold(); race.holds[first.revision] = hold
        let waiter = race.directRead()
        try await race.until { race.joined.contains(first.revision) }
        waiter.cancel()
        let bad = race.sample(first, complete: false)
        race.deliver(first, bad)
        #expect(await waiter.value == bad)
        try await race.until { race.publishing.contains(first.revision) }
        #expect(race.feed.managementSnapshot?.revision != first.revision)
        hold.open()
        let second = try await race.nextRequest(after: first.revision)
        let good = race.sample(second)
        race.deliver(second, good)
        try await race.until { race.published.contains(second.revision) }
        #expect(race.feed.managementSnapshot == good && race.accepted == [second.revision] && race.revocations == 0)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["prepared", "noOwner"])
    func anOpenObserverAdmissionIsNotAnIdleOwnerProof(_ absent: String) async throws {
        let race = IdleObserverRace(), work = IdleObserverHold()
        defer { work.open(); race.close() }
        try await race.start()
        let boundary = race.feed.revision
        var workCompleted = false
        if absent == "prepared" {
            var entered = false
            let token = race.navigation.submit(stage: true, userActivity: false, needsInitialObservation: true,
                outcome: { _ in workCompleted = true; race.signal() }) { token in
                #expect(race.navigation.completeInitialObservation(for: token, in: race.navigation.ownershipEpoch))
                entered = true; race.signal()
                await work.wait()
            }
            #expect(token != nil)
            try await race.until { entered }
            #expect(race.navigation.isDispatching && !race.navigation.blocksObserverAdmission)
            race.enableContext()
        }
        race.feed.changed()
        let request = try await race.nextRequest(after: boundary)
        if absent == "prepared" {
            // Becoming idle only after the producer began cannot retroactively
            // create the positive admission proof for this observation.
            work.open()
            try await race.until { workCompleted && race.navigation.idleGeneration != nil }
        }
        let bad = race.sample(request, complete: false)
        race.deliver(request, bad)
        try await race.until { race.published.contains(request.revision) }
        #expect(race.contexts == 0 && race.eligible.isEmpty && race.accepted.isEmpty)
        #expect(race.feed.managementSnapshot == bad && race.feed.snapshot == bad)
    }

    @Test(.timeLimit(.minutes(1)))
    func anInvalidatedEpochsLateFollowupCannotClearANewerManagementObservation() async throws {
        let race = IdleObserverRace()
        defer { race.close() }
        try await race.start()
        let (first, hold, _) = try await race.stageAndHold()
        hold.open()
        let stale = try await race.nextRequest(after: first.revision)
        race.feed.invalidate(reason: "idle-observer-race")
        let replacement = race.directRead()
        let next = try await race.nextRequest(after: stale.revision)
        let good = race.sample(next)
        race.deliver(next, good)
        #expect(await replacement.value == good && race.feed.managementSnapshot == good)
        // The old native helper ignores cancellation until this explicit reply.
        race.deliver(stale, race.sample(stale))
        try await race.until { race.finishedPublishing.contains(first.revision) }
        #expect(race.revocations == 0 && race.feed.managementSnapshot == good)
        #expect(!race.published.contains(first.revision) && !race.published.contains(stale.revision))
    }
}
