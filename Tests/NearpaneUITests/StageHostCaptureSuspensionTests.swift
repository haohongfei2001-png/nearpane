import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class CaptureNavigationLatch {
    private var opened = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    func wait() async {
        if !opened { await withCheckedContinuation { waiters.append($0) } }
    }
    func open() {
        opened = true
        let waiting = waiters; waiters.removeAll()
        for continuation in waiting { continuation.resume() }
    }
}

@MainActor private final class CaptureNavigationRace {
    let drain = CaptureNavigationLatch(), work = CaptureNavigationLatch()
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    var activities = 0, endedActivities = 0, acquired = 0, drainEntered = 0, resumed = 0, active = 0
    var runs = [UUID](), outcomes = [NativeSidebarNavigation.Outcome]()
    var drainResult = true, cancelDuringDrain = false, failWork = false
    var retainRelease = false
    var releaseCompletion: NativeSidebarNavigation.ActivityCompletion?
    lazy var navigation = NativeSidebarNavigation(beginUserActivity: { [weak self] in
        self?.activities += 1
        return { self?.endedActivities += 1; self?.signal() }
    })

    init() {
        navigation.beginStageCaptureSuspension = { [weak self] in
            guard let self else { return .init(drain: { false }, resume: {}) }
            acquired += 1; active += 1; signal()
            return .init(drain: { [self] in
                drainEntered += 1; signal()
                await drain.wait()
                if cancelDuringDrain { withUnsafeCurrentTask { $0?.cancel() } }
                return drainResult
            }, resume: { [self] in resumed += 1; active -= 1; signal() })
        }
    }
    func signal() { changes.continuation.yield(()) }
    func until(_ predicate: () -> Bool) async throws {
        var iterator = changes.stream.makeAsyncIterator()
        while !predicate() {
            guard await iterator.next() != nil else { throw CancellationError() }
        }
    }
    @discardableResult
    func submit(stage: Bool = true, userActivity: Bool = true,
                tryVisibleMemberFocus: NativeSidebarNavigation.VisibleMemberFocus? = nil) throws -> UUID {
        let token = navigation.submit(stage: stage, userActivity: userActivity,
            needsInitialObservation: stage, holdsObserverAdmissionUntilCompletion: stage,
            tryVisibleMemberFocus: tryVisibleMemberFocus,
            outcome: { [weak self] in self?.outcomes.append($0); self?.signal() }) { [weak self] token in
                guard let self else { throw CancellationError() }
                runs.append(token)
                if retainRelease { releaseCompletion = navigation.retainRunningUserActivity() }
                signal()
                await work.wait()
                if failWork { throw StageSwitchError.incomplete }
            }
        return try #require(token)
    }
    func close() {
        navigation.setDispatchAvailable(false)
        drain.open(); work.open(); releaseCompletion?()
    }
}

@MainActor @Suite(.serialized) struct StageHostCaptureSuspensionTests {
    @Test(.timeLimit(.minutes(1)))
    func confirmedVisibleMemberFocusKeepsCapturesAndEndsItsOriginalJob() async throws {
        let race = CaptureNavigationRace(), confirmation = CaptureNavigationLatch()
        defer { confirmation.open(); race.close() }
        var confirming = false, focused = [UUID]()
        race.navigation.stageOwnsWindowDispatch = { true }
        race.navigation.confirmDispatch = {
            confirming = true; race.signal()
            await confirmation.wait()
            return true
        }
        let token = try race.submit(tryVisibleMemberFocus: { token in
            #expect(race.navigation.isCurrent(token) && race.navigation.blocksObserverAdmission)
            #expect(race.acquired == 0 && race.drainEntered == 0)
            focused.append(token)
            return true
        })
        try await race.until { confirming }
        #expect(focused.isEmpty && race.acquired == 0)
        confirmation.open()
        try await race.until { race.outcomes.count == 1 }
        #expect(focused == [token] && race.runs.isEmpty)
        #expect(race.acquired == 0 && race.drainEntered == 0 && race.resumed == 0)
        #expect(!race.navigation.isDispatching && !race.navigation.blocksObserverAdmission && race.endedActivities == 1)
        if case .failure = race.outcomes[0] { Issue.record("The exact visible member was focused") }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func unavailableVisibleFocusMustDrainBeforeAnyGroupFallback(_ drainSucceeds: Bool) async throws {
        let race = CaptureNavigationRace()
        defer { race.close() }
        race.drainResult = drainSucceeds
        var confirmed = false, attempts = 0
        race.navigation.confirmDispatch = { confirmed = true; return true }
        let token = try race.submit(tryVisibleMemberFocus: { _ in
            #expect(confirmed && race.acquired == 0)
            attempts += 1
            return false // No AX primitive was attempted.
        })
        try await race.until { race.drainEntered == 1 }
        #expect(attempts == 1 && race.runs.isEmpty && race.active == 1)
        race.drain.open(); race.work.open()
        try await race.until { race.outcomes.count == 1 }
        #expect(race.runs == (drainSucceeds ? [token] : []))
        #expect(race.acquired == 1 && race.resumed == 1 && race.active == 0)
        if case .success = race.outcomes[0] { #expect(drainSucceeds) }
        else { #expect(!drainSucceeds) }
    }

    @Test(.timeLimit(.minutes(1)))
    func attemptedVisibleFocusFailureNeverRunsACompensatingGroupSelection() async throws {
        let race = CaptureNavigationRace()
        defer { race.close() }
        var writes = 0
        try race.submit(tryVisibleMemberFocus: { _ in
            writes += 1
            throw StageSwitchError.incomplete
        })
        try await race.until { race.outcomes.count == 1 }
        #expect(writes == 1 && race.runs.isEmpty && race.acquired == 0 && race.drainEntered == 0)
        #expect(race.endedActivities == 1 && !race.navigation.isDispatching)
        if case .success = race.outcomes[0] { Issue.record("Attempted focus failed its physical readback") }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["rejected", "superseded", "revoked", "cancelled"])
    func changedDispatchCannotStartTheVisibleFocusOrItsFallback(_ change: String) async throws {
        let race = CaptureNavigationRace(), confirmation = CaptureNavigationLatch()
        defer { confirmation.open(); race.close() }
        var confirming = false, attempts = 0
        race.navigation.confirmDispatch = {
            confirming = true; race.signal()
            await confirmation.wait()
            if change == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
            return change != "rejected"
        }
        let original = try race.submit(tryVisibleMemberFocus: { _ in attempts += 1; return true })
        try await race.until { confirming }
        var replacement: UUID?
        if change == "superseded" { replacement = try race.submit() }
        if change == "revoked" { race.navigation.setDispatchAvailable(false) }
        confirmation.open()
        race.drain.open(); race.work.open()
        try await race.until { race.outcomes.count == (replacement == nil ? 1 : 2) }
        #expect(attempts == 0 && !race.runs.contains(original))
        #expect(race.runs == (replacement.map { [$0] } ?? []))
        #expect(race.acquired == (replacement == nil ? 0 : 1) && race.resumed == race.acquired)
        if case .success = race.outcomes[0] { Issue.record("The original focus lost dispatch authority") }
    }

    @Test(.timeLimit(.minutes(1)))
    func nativeCaptureDrainAndDockConfirmationOverlapBeforeWindowWork() async throws {
        let race = CaptureNavigationRace(), confirmation = CaptureNavigationLatch()
        defer { confirmation.open(); race.close() }
        var confirming = false
        race.navigation.confirmDispatch = {
            #expect(race.acquired == 1 && race.active == 1)
            confirming = true; race.signal()
            await confirmation.wait()
            return true
        }
        let token = try race.submit()
        try await race.until { confirming && race.drainEntered == 1 }
        #expect(race.runs.isEmpty && race.resumed == 0)
        race.drain.open()
        await Task.yield()
        #expect(race.runs.isEmpty && race.active == 1)
        confirmation.open()
        try await race.until { race.runs == [token] }
        race.work.open()
        try await race.until { race.outcomes.count == 1 }
        #expect(race.resumed == 1 && race.active == 0)
        if case .failure = race.outcomes[0] { Issue.record("Both independent prerequisites passed") }
    }

    @Test(.timeLimit(.minutes(1)))
    func rejectingDockNeverStartsWindowWorkOrAbandonsConcurrentTeardown() async throws {
        let race = CaptureNavigationRace(), confirmation = CaptureNavigationLatch()
        defer { confirmation.open(); race.close() }
        race.navigation.confirmDispatch = { await confirmation.wait(); return false }
        try race.submit()
        try await race.until { race.drainEntered == 1 }
        confirmation.open()
        try await race.until { race.outcomes.count == 1 }
        #expect(race.runs.isEmpty && race.active == 1 && race.resumed == 0)
        #expect(!race.navigation.isDispatching)
        race.drain.open()
        try await race.until { race.resumed == 1 }
        #expect(race.active == 0 && race.endedActivities == 1)
        if case .success = race.outcomes[0] { Issue.record("The system owns window dispatch") }
    }

    @Test(.timeLimit(.minutes(1)))
    func acceptedInputRespondsBeforeDrainAndFreshWorkWaitsForActualTeardown() async throws {
        let race = CaptureNavigationRace()
        defer { race.close() }
        let token = try race.submit()
        // submit has responded synchronously, without waiting for stream teardown.
        #expect(race.activities == 1 && race.navigation.isDispatching && race.acquired == 0)
        try await race.until { race.drainEntered == 1 }
        #expect(race.active == 1 && race.runs.isEmpty && race.resumed == 0)
        #expect(race.navigation.blocksObserverAdmission)
        race.drain.open()
        try await race.until { race.runs == [token] }
        #expect(race.active == 1 && race.resumed == 0)
        race.work.open()
        try await race.until { race.outcomes.count == 1 }
        #expect(race.resumed == 1 && race.active == 0 && race.endedActivities == 1)
        #expect(!race.navigation.isDispatching)
        if case .failure = race.outcomes[0] { Issue.record("The drained current job should complete") }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["drain-failure", "work-failure", "cancelled-drain"])
    func everyFailedOrCancelledPathResumesOnlyItsOwnAcquiredSuspension(_ failure: String) async throws {
        let race = CaptureNavigationRace()
        defer { race.close() }
        race.drainResult = failure != "drain-failure"
        race.cancelDuringDrain = failure == "cancelled-drain"
        race.failWork = failure == "work-failure"
        race.drain.open(); race.work.open()
        try race.submit()
        try await race.until { race.outcomes.count == 1 }
        #expect(race.acquired == 1 && race.resumed == 1 && race.active == 0)
        #expect(race.runs.count == (failure == "work-failure" ? 1 : 0))
        #expect(race.endedActivities == 1 && !race.navigation.isDispatching)
        if case .success = race.outcomes[0] { Issue.record("Rejected teardown/work must fail its job") }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func supersessionOrSystemRevocationDuringDrainCannotStartOldWindowWork(_ revoke: Bool) async throws {
        let race = CaptureNavigationRace()
        defer { race.close() }
        let first = try race.submit()
        try await race.until { race.drainEntered == 1 }
        var replacement: UUID?
        if revoke { race.navigation.setDispatchAvailable(false) }
        else { replacement = try race.submit() }
        #expect(race.resumed == 0 && race.active == 1 && race.runs.isEmpty)
        race.drain.open()
        if let replacement {
            try await race.until { race.runs == [replacement] }
            #expect(race.acquired == 2 && race.resumed == 1 && race.active == 1)
        }
        race.work.open()
        try await race.until { race.outcomes.count == (revoke ? 1 : 2) }
        #expect(!race.runs.contains(first))
        #expect(race.acquired == race.resumed && race.active == 0)
        if case .success = race.outcomes[0] { Issue.record("The revoked original job must not run") }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func anAlreadyStartedRecoveryRetainsCaptureSuspensionUntilItsActualCompletion(_ userActivity: Bool) async throws {
        let race = CaptureNavigationRace()
        defer { race.close() }
        race.retainRelease = true
        race.drain.open(); race.work.open()
        try race.submit(userActivity: userActivity)
        try await race.until { race.outcomes.count == 1 }
        let complete = try #require(race.releaseCompletion)
        #expect(!race.navigation.isDispatching && race.active == 1 && race.resumed == 0)
        #expect(race.endedActivities == 0 && race.navigation.retainRunningUserActivity() == nil)
        let original = race.navigation.generation
        if userActivity { #expect(!race.navigation.finishedActivity(for: original)) }
        complete()
        #expect(race.navigation.finishedActivity(for: original))
        #expect(!race.navigation.finishedActivity(for: UUID()))
        #expect(race.active == 0 && race.resumed == 1 && race.endedActivities == (userActivity ? 1 : 0))
        complete()
        #expect(race.resumed == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func ordinaryWindowJobsDoNotAcquireTheStageCaptureSuspension() async throws {
        let race = CaptureNavigationRace()
        defer { race.close() }
        race.work.open()
        try race.submit(stage: false)
        try await race.until { race.outcomes.count == 1 }
        #expect(race.runs.count == 1 && race.acquired == 0 && race.drainEntered == 0 && race.resumed == 0)
    }
}
