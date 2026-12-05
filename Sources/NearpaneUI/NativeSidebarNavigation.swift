import AppKit
import NearpaneCore
import OSLog

struct UnconfirmedSpaceMove: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

struct NativeSidebarDestination: Equatable {
    let session: UUID
    let topology: String
    let display: String
    let space: String
    let uuid: UUID
    let kind: NativeSpaceKind

    init(session: UUID, topology: String, display: String, space: String, uuid: UUID, kind: NativeSpaceKind = .ordinary) {
        self.session = session; self.topology = topology; self.display = display; self.space = space; self.uuid = uuid; self.kind = kind
    }

    init?(_ row: NativeSpaceCatalog.Row, in catalog: NativeSpaceCatalog) {
        guard let uuid = row.record.nativeUUID, let kind = row.record.nativeKind else { return nil }
        self.kind = kind
        self.uuid = uuid; space = row.id; display = catalog.display.id
        topology = catalog.topology; session = catalog.session
    }

    func resolve(_ snapshot: DesktopSnapshot) -> NativeSpaceCatalog? {
        guard session == snapshot.sessionID, topology == snapshot.topologyFingerprint,
              let live = NativeSpaceCatalog(snapshot, displayID: display, now: .now, uptime: ProcessInfo.processInfo.systemUptime),
              live.rows.contains(where: { $0.id == space && $0.record.nativeUUID == uuid && $0.record.nativeKind == kind }) else { return nil }
        return live
    }
}

struct NativeSidebarMember: Equatable {
    let source: NativeSidebarDestination
    let key: DesktopWindowKey
    let originalWindow: UUID?
    let selectionOnly: Bool
    var location: NativeSidebarWindowLocation? {
        guard source.kind == .ordinary, let display = UUID(uuidString: source.display) else { return nil }
        return .init(window: .init(pid: key.pid, birth: key.birth, number: key.number), display: display,
                     space: source.space, spaceUUID: source.uuid)
    }
    init?(_ window: WindowObservation, source: NativeSidebarDestination) {
        guard let m = window.metadata, m.pid > 1, m.number > 0, let birth = m.launchMicroseconds, birth > 0,
              case .known(let ids) = window.membership, ids.contains(source.space),
              window.displayID == source.display else { return nil }
        self.source = source
        originalWindow = window.sidebarOriginalWindow
        selectionOnly = originalWindow != nil && m.overviewOrdinaryRole != true
        key = .init(pid: m.pid, birth: birth, number: m.number)
    }

    func resolve(_ snapshot: DesktopSnapshot) -> WindowObservation? {
        guard let live = source.resolve(snapshot), let row = live.rows.first(where: { $0.id == source.space }) else { return nil }
        return row.windows.first(where: {
            $0.metadata?.number == key.number && $0.metadata?.pid == key.pid && $0.metadata?.launchMicroseconds == key.birth &&
                (originalWindow == nil || $0.sidebarOriginalWindow == originalWindow)
        })
    }
}

/// One presentation of each background window, with its actual Space retained for dispatch.
struct SidebarBackgroundWindows: Identifiable {
    let destination: NativeSidebarDestination
    let windows: [WindowObservation]
    var id: UUID { destination.uuid }

    static func sections(in catalog: NativeSpaceCatalog) -> [Self] {
        var seen = Set<DesktopWindowKey>()
        return catalog.rows.compactMap { row in
            guard !row.record.isCurrent, let destination = NativeSidebarDestination(row, in: catalog) else { return nil }
            let windows = row.windows.filter { window in
                guard let metadata = window.metadata, metadata.minimized != true,
                      (window.sidebarOriginalWindow != nil || (metadata.overviewOrdinaryRole ?? window.canWitnessCurrentSpace)),
                      case .known(let spaces) = window.membership, !spaces.contains(catalog.current.id),
                      let member = NativeSidebarMember(window, source: destination) else { return false }
                return seen.insert(member.key).inserted
            }
            return windows.isEmpty ? nil : Self(destination: destination, windows: windows)
        }
    }
}

struct SelectionForeground: Equatable {
    let pid: Int32
    let birth: UInt64

    static func read(_ pid: Int32?) -> Self? {
        guard let pid, let owner = AdmissionBirth.read(pid), owner.start > 0 else { return nil }
        return .init(pid: pid, birth: owner.start)
    }
}

struct CrossSpaceFocusContinuity {
    let source: SelectionForeground
    let target: SelectionForeground
    private(set) var reachedTarget = false
    private(set) var revoked = false

    mutating func observe(_ owner: SelectionForeground?) -> Bool {
        guard !revoked else { return false }
        if owner == target { reachedTarget = true }
        else if owner != source || reachedTarget { revoked = true }
        return !revoked
    }
}

@MainActor final class CrossSpaceFocusWatch {
    var continuity: CrossSpaceFocusContinuity
    private var observer: NSObjectProtocol?
    init(source: SelectionForeground, target: SelectionForeground) {
        continuity = .init(source: source, target: target)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { _ = self?.continuity.observe(.read(app?.processIdentifier)) }
        }
    }
    func current() -> Bool {
        continuity.observe(.read(NSWorkspace.shared.frontmostApplication?.processIdentifier))
    }
    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }
}

/// One accepted user job, plus any short release work that must finish after it.
/// The process token stays inside a MainActor completion; retained window ownership
/// and unresolved journal state do not extend this activity.
@MainActor private final class SidebarUserActivity {
    typealias Completion = @MainActor () -> Void
    private let job: UUID
    private var holds: Set<Int> = [0]
    private var nextHold = 1
    private var end: Completion?

    init(job: UUID, end: @escaping Completion) {
        self.job = job; self.end = end
        IndependentStageTrace.record("navigation-user-activity-begin", ["job": job.uuidString])
    }

    var hasEnded: Bool { end == nil }

    func completeJob() { release(0) }

    func retainCompletion() -> Completion? {
        guard holds.contains(0) else { return nil }
        let hold = nextHold
        nextHold += 1
        holds.insert(hold)
        return { self.release(hold) }
    }

    private func release(_ hold: Int) {
        guard holds.remove(hold) != nil, holds.isEmpty else { return }
        let finish = end
        end = nil
        finish?()
        IndependentStageTrace.record("navigation-user-activity-end", [
            "job": job.uuidString, "completionHolds": nextHold - 1
        ])
    }
}

@MainActor @Observable final class NativeSidebarNavigation {
    // All displays share the action lane. A superseded switch can finish, but cannot
    // subsequently focus a window after a newer explicit choice.
    static let shared = NativeSidebarNavigation()
    typealias Work = @MainActor (UUID) async throws -> Void
    /// A false result must precede every AX primitive. Once focus is attempted,
    /// failure throws instead of falling through to a whole-group transaction.
    typealias VisibleMemberFocus = @MainActor (UUID) throws -> Bool
    typealias Outcome = Result<Void, Error>
    typealias ReportOutcome = @MainActor (Outcome) -> Void
    typealias ActivityCompletion = @MainActor () -> Void
    typealias BeginUserActivity = @MainActor () -> ActivityCompletion
    /// Acquiring a preview suspension closes admission synchronously. The job
    /// retains its cleanup before awaiting the real capture create/start/stop
    /// drain, so cancellation cannot abandon an acquired suspension.
    @MainActor final class StageCaptureSuspension {
        let drain: @MainActor () async -> Bool
        private var finish: ActivityCompletion?
        private var holds: Set<Int> = [0]
        private var nextHold = 1

        init(drain: @escaping @MainActor () async -> Bool, resume: @escaping ActivityCompletion) {
            self.drain = drain; finish = resume
        }
        func resume() { release(0) }
        fileprivate func retainCompletion() -> ActivityCompletion? {
            guard holds.contains(0) else { return nil }
            let hold = nextHold
            nextHold += 1; holds.insert(hold)
            return { self.release(hold) }
        }
        private func release(_ hold: Int) {
            guard holds.remove(hold) != nil, holds.isEmpty else { return }
            let completion = finish
            finish = nil
            completion?()
        }
    }
    @ObservationIgnored var beginStageCaptureSuspension: (@MainActor () -> StageCaptureSuspension)?
    @ObservationIgnored private var runningCaptureSuspension: StageCaptureSuspension?
    @ObservationIgnored private let beginUserActivity: BeginUserActivity
    @ObservationIgnored private var runningUserActivity: SidebarUserActivity?
    // A read-only settlement witness. A release closure owns its activity until the final hold ends.
    @ObservationIgnored private weak var latestUserActivity: SidebarUserActivity?
    @ObservationIgnored private(set) var lastAcceptedUserRequest: UUID?
    /// Retain the accepted input identity after completion/cancellation so an
    /// older observer cannot regain its publication right when the lane empties.
    @ObservationIgnored private(set) var lastAcceptedR4Selection: R4DisplayStamp?
    private(set) var generation = UUID()
    private var activeSelection: NativeSelectionPermit?
    private(set) var dispatchAvailable = true
    private(set) var ownershipEpoch = UUID()
    @ObservationIgnored let windowSwitch = WindowSwitchTransition()

    init(beginUserActivity: @escaping BeginUserActivity = {
        let process = ProcessInfo.processInfo
        let activity = process.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                             reason: "Completing a sidebar window action")
        return { process.endActivity(activity) }
    }) {
        self.beginUserActivity = beginUserActivity
    }

    func setDispatchAvailable(_ available: Bool) {
        guard dispatchAvailable != available else { return }
        dispatchAvailable = available
        windowSwitch.cancel()
        ownershipEpoch = UUID()
        generation = UUID()
        let displayCompletions = r4DisplayCompletions.values
        r4DisplayCompletions.removeAll()
        for completion in displayCompletions { completion.finish(false) }
        // The revoked job can still be finishing recovery. Keep its actual
        // identity, with admission open, until its own defer reaches dequeue.
        activeObservationJob?.waiting = false
        finishObserverWaits(false)
        activeSelection?.revoke()
        let discarded = pending
        pending.removeAll()
        for job in discarded { job.activity?.completeJob() }
        issue = nil
        canSwitch = false
        canMove = false
        recordedCapability = nil
        for job in discarded { job.completion?.finish(.failure(StageSwitchError.interrupted)) }
    }
    @ObservationIgnored var stageOwnsWindowDispatch: @MainActor () -> Bool = { false }
    @ObservationIgnored var confirmDispatch: (@MainActor () async -> Bool)?
    private var recordedCapability: String?
    private static let log = Logger(subsystem: "com.holdsnow.nearpane.alpha", category: "NativeSpaceActions")
    @MainActor private final class JobCompletion {
        private var report: ReportOutcome?
        init(_ report: @escaping ReportOutcome) { self.report = report }
        func finish(_ outcome: Outcome) {
            let report = self.report
            self.report = nil
            report?(outcome)
        }
    }
    private struct Job {
        let token: UUID, epoch: UUID, selection: Bool, stage: Bool
        let needsInitialObservation: Bool
        let holdsObserverAdmissionUntilCompletion: Bool
        let initialReadBoundary: R4InitialReadBoundary?
        let activity: SidebarUserActivity?
        let completion: JobCompletion?
        let tryVisibleMemberFocus: VisibleMemberFocus?
        let run: Work
    }
    private struct ObservationJob {
        let token: UUID, epoch: UUID
        let stage: Bool
        var waiting: Bool
        let holdsObserverAdmissionUntilCompletion: Bool
        var initialReadBoundary: R4InitialReadBoundary?
    }
    /// Identifies an actual protected R4 job, including its superseded tail.
    /// It can admit display updates only; it never grants a window operation.
    struct R4DisplayStamp: Equatable {
        let job: UUID, epoch: UUID
    }
    /// The actual input boundary, usable only while this same protected job is
    /// preparing its first observation. It never authorizes a post-write read.
    struct R4InitialReadBoundary: Equatable {
        let stamp: R4DisplayStamp
        let date: Date, uptime: TimeInterval
        let input: [UInt32]
        let captureDrainedDate: Date?
        let captureDrainedUptime: TimeInterval?
        var afterDate: Date { max(date, captureDrainedDate ?? date) }
        var afterUptime: TimeInterval { max(uptime, captureDrainedUptime ?? uptime) }
    }
    private struct R4DisplayCompletion {
        let stamp: R4DisplayStamp
        let finish: @MainActor (Bool) -> Void
    }
    @ObservationIgnored private var r4DisplayCompletions = [UUID: R4DisplayCompletion]()

    /// One latest presentation callback per feed, not a window operation or a
    /// retained metadata scope. Completion runs before the original stamp ends.
    @discardableResult
    func onR4DisplayCompletion(for publisher: UUID, stamp: R4DisplayStamp,
                               finish: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard activeObservationJob?.stage == true, isActiveR4DisplayStamp(stamp) else { return false }
        r4DisplayCompletions[publisher] = .init(stamp: stamp, finish: finish)
        return true
    }

    func cancelR4DisplayCompletion(for publisher: UUID) {
        r4DisplayCompletions.removeValue(forKey: publisher)
    }
    private var pending: [Job] = []
    private var running = false
    @ObservationIgnored private var activeObservationJob: ObservationJob?
    @ObservationIgnored private var observerWaiters = [UUID: CheckedContinuation<Bool, Never>]()
    @ObservationIgnored var didRegisterObserverWait: ((UUID) -> Void)?
    /// Capture refreshes yield while an explicit window action owns this lane.
    /// Include queued work so they cannot slip between two rapid choices.
    var isDispatching: Bool { running || !pending.isEmpty }
    var idleGeneration: UUID? { dispatchAvailable && !isDispatching ? generation : nil }
    func finishedActivity(for token: UUID) -> Bool {
        idleGeneration == token && latestUserActivity?.hasEnded != false
    }

    /// Starting an idle observation and checking the action lane are one actor turn.
    /// A caller still owns completion of a read that began before the next action.
    func whenIdle(_ observe: @MainActor () -> Void) {
        guard !isDispatching else { return }
        observe()
    }

    /// Ordinary opted-in jobs protect their initial observation. Explicit R4
    /// selections can keep new observers out until that actual job finishes.
    /// An already admitted producer still drains; a new protected R4 input
    /// ends its earlier observer's publication right.
    var blocksObserverAdmission: Bool {
        if let activeObservationJob {
            guard dispatchAvailable, activeObservationJob.epoch == ownershipEpoch else { return false }
            return activeObservationJob.waiting || activeObservationJob.holdsObserverAdmissionUntilCompletion
        }
        return dispatchAvailable && pending.first?.needsInitialObservation == true
    }

    var activeR4DisplayStamp: R4DisplayStamp? {
        guard dispatchAvailable, let active = activeObservationJob,
              active.epoch == ownershipEpoch, active.holdsObserverAdmissionUntilCompletion else { return nil }
        return .init(job: active.token, epoch: active.epoch)
    }

    func isActiveR4DisplayStamp(_ stamp: R4DisplayStamp) -> Bool {
        activeR4DisplayStamp == stamp
    }

    func initialR4ReadBoundary(for job: UUID) -> R4InitialReadBoundary? {
        guard let active = activeObservationJob, active.waiting, active.token == job,
              active.stage, active.holdsObserverAdmissionUntilCompletion,
              isCurrent(job), let boundary = active.initialReadBoundary,
              isActiveR4DisplayStamp(boundary.stamp), boundary.input == NativeSelectionPermit.inputCounters()
        else { return nil }
        return boundary
    }

    func isCurrentInitialR4ReadBoundary(_ boundary: R4InitialReadBoundary) -> Bool {
        initialR4ReadBoundary(for: boundary.stamp.job) == boundary
    }

    /// Called only at an explicit foreground read's existing successful boundary.
    /// This is scheduling, not a permission or confirmation of a window action.
    @discardableResult
    func completeInitialObservation(for token: UUID, in epoch: UUID) -> Bool {
        guard dispatchAvailable, ownershipEpoch == epoch, var active = activeObservationJob,
              active.token == token, active.epoch == epoch, active.waiting else { return false }
        active.waiting = false
        activeObservationJob = active
        IndependentStageTrace.record("navigation-initial-observation-complete", [
            "job": token.uuidString, "epoch": epoch.uuidString,
            "observerAdmissionBlocked": blocksObserverAdmission])
        if !blocksObserverAdmission { finishObserverWaits(true) }
        return true
    }

    private func finishObservationJob(_ job: Job, outcome: Outcome) {
        guard activeObservationJob?.token == job.token, activeObservationJob?.epoch == job.epoch else { return }
        let stamp = R4DisplayStamp(job: job.token, epoch: job.epoch)
        let completions = r4DisplayCompletions.filter { $0.value.stamp == stamp }
        for publisher in completions.keys { r4DisplayCompletions.removeValue(forKey: publisher) }
        let succeeded: Bool
        if case .success = outcome {
            succeeded = !Task.isCancelled && dispatchAvailable && job.epoch == ownershipEpoch &&
                (!job.selection || isCurrent(job.token))
        } else { succeeded = false }
        for completion in completions.values {
            // Publishing one feed can synchronously notify an observer that
            // submits another choice. That first callback cannot lend its old
            // success/current decision to any remaining publisher.
            completion.finish(succeeded && !Task.isCancelled && dispatchAvailable && job.epoch == ownershipEpoch &&
                (!job.selection || isCurrent(job.token)))
        }
        activeObservationJob = nil
        finishObserverWaits(true)
    }

    /// Only scheduling: an admission notification never grants window authority.
    /// The caller owns its cancellation handle and rechecks its own epoch on return.
    func waitForObserverAdmission(_ id: UUID, current: @escaping @MainActor () -> Bool = { true }) async -> Bool {
        let expected = ownershipEpoch
        let resumed = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                guard !Task.isCancelled, current() else { continuation.resume(returning: false); return }
                guard blocksObserverAdmission else { continuation.resume(returning: true); return }
                guard observerWaiters[id] == nil else { continuation.resume(returning: false); return }
                observerWaiters[id] = continuation
                didRegisterObserverWait?(id)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelObserverWait(id) }
        }
        return resumed && !Task.isCancelled && expected == ownershipEpoch && current()
    }

    func cancelObserverWait(_ id: UUID) {
        observerWaiters.removeValue(forKey: id)?.resume(returning: false)
    }

    private func finishObserverWaits(_ ready: Bool) {
        let waiting = observerWaiters.values
        observerWaiters.removeAll()
        for waiter in waiting { waiter.resume(returning: ready) }
    }
    /// An ownership observer may start release from a different MainActor task.
    /// Keep the running user's activity and preview suspension alive until that
    /// particular release returns. Unresolved ledger state does not retain either.
    func retainRunningUserActivity() -> ActivityCompletion? {
        let activity = runningUserActivity?.retainCompletion()
        let captures = runningCaptureSuspension?.retainCompletion()
        guard activity != nil || captures != nil else { return nil }
        return { activity?(); captures?() }
    }
    private(set) var issue: String?
    private(set) var canSwitch = false
    private(set) var canMove = false

    @discardableResult func probe(display: String) async -> Bool {
        guard dispatchAvailable else { return false }
        let epoch = ownershipEpoch
        let request = NativeSpaceCommand(id: UUID(), action: .probe, display: display, source: "", target: "")
        let reply = await NativeSpaceActionClient.shared.run(request)
        guard dispatchAvailable, ownershipEpoch == epoch, !Task.isCancelled, reply.id == request.id else { return false }
        canSwitch = reply.state == .ready && reply.canSwitch
        canMove = reply.state == .ready && reply.canMove
        let capability = "ready=\(reply.state == .ready) canSwitch=\(canSwitch) canMove=\(canMove)"
        if recordedCapability != capability {
            Self.log.notice("nativeSpaceCapabilities \(capability, privacy: .public)")
            recordedCapability = capability
        }
        return canSwitch
    }

    @discardableResult
    func submit(selection: Bool = true, stage: Bool = false, userActivity: Bool = true,
                needsInitialObservation: Bool = false,
                holdsObserverAdmissionUntilCompletion: Bool = false,
                tryVisibleMemberFocus: VisibleMemberFocus? = nil,
                prepare: (() -> Void)? = nil, outcome: ReportOutcome? = nil,
                _ work: @escaping Work) -> UUID? {
        let completion = outcome.map { JobCompletion($0) }
        IndependentStageTrace.record("navigation-submit", ["stage": stage, "selection": selection,
            "dispatchAvailable": dispatchAvailable, "stageOwnsDispatch": stageOwnsWindowDispatch(),
            "pending": pending.count, "running": running, "needsInitialObservation": needsInitialObservation])
        guard dispatchAvailable, stage || !stageOwnsWindowDispatch() else {
            completion?.finish(.failure(StageSwitchError.interrupted)); return nil
        }
        if selection && pending.last?.selection == true {
            let discarded = pending.removeLast()
            RapidStageSelectionEvidence.active?.discarded(discarded.token)
            discarded.activity?.completeJob()
            discarded.completion?.finish(.failure(StageSwitchError.superseded))
        }
        guard pending.count < 8 else {
            issue = "已有操作在等待，请稍后再试。"
            completion?.finish(.failure(StageSwitchError.busy)); return nil
        }
        activeSelection?.revoke()
        generation = UUID(); issue = nil
        if userActivity { lastAcceptedUserRequest = generation }
        let initialReadBoundary = selection && stage && needsInitialObservation && holdsObserverAdmissionUntilCompletion
            ? R4InitialReadBoundary(stamp: .init(job: generation, epoch: ownershipEpoch), date: Date(),
                uptime: ProcessInfo.processInfo.systemUptime, input: NativeSelectionPermit.inputCounters(),
                captureDrainedDate: nil, captureDrainedUptime: nil) : nil
        if let initialReadBoundary { lastAcceptedR4Selection = initialReadBoundary.stamp }
        IndependentStageTrace.record("navigation-selection-accepted", [
            "job": generation.uuidString, "stage": stage, "selection": selection,
            "epoch": ownershipEpoch.uuidString, "pending": pending.count, "running": running,
            "precedingJob": activeObservationJob?.token.uuidString as Any? ?? NSNull()
        ])
        let activity = userActivity ? SidebarUserActivity(job: generation, end: beginUserActivity()) : nil
        latestUserActivity = activity
        if let prepare { prepare() } else { windowSwitch.cancel() }
        let submitted = Job(token: generation, epoch: ownershipEpoch, selection: selection, stage: stage,
                            needsInitialObservation: needsInitialObservation,
                            holdsObserverAdmissionUntilCompletion: stage && needsInitialObservation && holdsObserverAdmissionUntilCompletion,
                            initialReadBoundary: initialReadBoundary,
                            activity: activity,
                            completion: completion,
                            tryVisibleMemberFocus: stage && selection ? tryVisibleMemberFocus : nil, run: work)
        pending.append(submitted)
        if !blocksObserverAdmission { finishObserverWaits(true) }
        guard !running else { return submitted.token }
        running = true
        Task(priority: .userInitiated) {
            while !pending.isEmpty {
                let job = pending.removeFirst()
                activeObservationJob = .init(token: job.token, epoch: job.epoch, stage: job.stage, waiting: job.needsInitialObservation,
                    holdsObserverAdmissionUntilCompletion: job.holdsObserverAdmissionUntilCompletion,
                    initialReadBoundary: nil)
                if !blocksObserverAdmission { finishObserverWaits(true) }
                runningUserActivity = job.activity
                var result: Outcome = .failure(StageSwitchError.interrupted)
                var captureSuspension: StageCaptureSuspension?
                defer {
                    captureSuspension?.resume()
                    runningCaptureSuspension = nil
                    finishObservationJob(job, outcome: result)
                    runningUserActivity = nil
                    job.activity?.completeJob()
                    job.completion?.finish(result)
                    let succeeded: Bool
                    if case .success = result { succeeded = true } else { succeeded = false }
                    IndependentStageTrace.record("navigation-job-finished", [
                        "job": job.token.uuidString, "successful": succeeded,
                        "epoch": job.epoch.uuidString, "pending": pending.count
                    ])
                }
                IndependentStageTrace.record("navigation-dequeue", ["stage": job.stage,
                    "job": job.token.uuidString, "userActivity": job.activity != nil,
                    "taskPriority": Task.currentPriority.rawValue,
                    "dispatchAvailable": dispatchAvailable, "sameEpoch": job.epoch == ownershipEpoch,
                    "epoch": job.epoch.uuidString, "needsInitialObservation": job.needsInitialObservation,
                    "currentSelection": !job.selection || isCurrent(job.token), "stageOwnsDispatch": stageOwnsWindowDispatch()])
                guard dispatchAvailable, job.epoch == ownershipEpoch, !job.selection || isCurrent(job.token),
                      job.stage || !stageOwnsWindowDispatch() else { continue }
                var executionStep = "capture-admission"
                do {
                    var captureDrain: Task<(confirmed: Bool, date: Date, uptime: TimeInterval), Never>?
                    @MainActor func beginCaptureDrain() {
                        guard job.stage, let beginStageCaptureSuspension else { return }
                        let suspension = beginStageCaptureSuspension()
                        captureSuspension = suspension
                        runningCaptureSuspension = suspension
                        let began = ProcessInfo.processInfo.systemUptime
                        IndependentStageTrace.record("navigation-preview-drain-began", ["job": job.token.uuidString])
                        // Closing capture admission is synchronous. Its native
                        // teardown and the independent Dock observation can wait
                        // concurrently; neither needs the other's result. Retain
                        // teardown even if Dock rejects or a new click supersedes
                        // this job before we join it.
                        let finishDrain = suspension.retainCompletion()
                        captureDrain = Task {
                            defer { finishDrain?() }
                            let drained = await suspension.drain()
                            let date = Date(), uptime = ProcessInfo.processInfo.systemUptime
                            IndependentStageTrace.record("navigation-preview-drain-ended", [
                                "job": job.token.uuidString, "drained": drained,
                                "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1_000])
                            return (drained && !Task.isCancelled, date, uptime)
                        }
                    }
                    // Ordinary group jobs keep native teardown and Dock
                    // confirmation concurrent. Only an exact visible focus
                    // may complete while its existing preview streams continue.
                    if job.tryVisibleMemberFocus == nil { beginCaptureDrain() }
                    if let confirmDispatch {
                        executionStep = "system-confirmation"
                        let began = ProcessInfo.processInfo.systemUptime
                        let confirmed = await confirmDispatch()
                        IndependentStageTrace.record("navigation-system-confirmation", ["confirmed": confirmed,
                            "job": job.token.uuidString,
                            "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1_000,
                            "dispatchAvailable": dispatchAvailable, "sameEpoch": job.epoch == ownershipEpoch,
                            "currentSelection": !job.selection || isCurrent(job.token)])
                        guard confirmed, dispatchAvailable, job.epoch == ownershipEpoch,
                              !job.selection || isCurrent(job.token), job.stage || !stageOwnsWindowDispatch() else { continue }
                    }
                    if let focus = job.tryVisibleMemberFocus {
                        executionStep = "visible-member-focus"
                        guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                        IndependentStageTrace.record("navigation-selection-began", [
                            "job": job.token.uuidString, "route": "visible-member-focus"])
                        if try focus(job.token) {
                            result = .success(())
                            continue
                        }
                        // False means no AX write was attempted. Every fallback,
                        // including another display's original-window return,
                        // still waits for the same native capture drain below.
                        guard !Task.isCancelled, dispatchAvailable, job.epoch == ownershipEpoch,
                              isCurrent(job.token) else { throw StageSwitchError.interrupted }
                        executionStep = "capture-admission"
                        beginCaptureDrain()
                    }
                    var captureBoundary: (date: Date, uptime: TimeInterval)?
                    if let captureDrain {
                        executionStep = "capture-drain"
                        let drained = await captureDrain.value
                        // Teardown is scheduling, never window authority. A
                        // newer choice or system takeover still revokes this job.
                        // The first window directory still starts only after all
                        // original create/start/stop work has actually completed.
                        guard !Task.isCancelled, dispatchAvailable, job.epoch == ownershipEpoch,
                              !job.selection || isCurrent(job.token) else { throw StageSwitchError.interrupted }
                        guard drained.confirmed else { throw StageSwitchError.unavailable }
                        captureBoundary = (drained.date, drained.uptime)
                    }
                    if let input = job.initialReadBoundary, var active = activeObservationJob,
                       active.token == job.token, active.epoch == job.epoch {
                        active.initialReadBoundary = .init(stamp: input.stamp, date: input.date, uptime: input.uptime,
                            input: input.input, captureDrainedDate: captureBoundary?.date,
                            captureDrainedUptime: captureBoundary?.uptime)
                        activeObservationJob = active
                    }
                    executionStep = "selection"
                    IndependentStageTrace.record("navigation-selection-began", [
                        "job": job.token.uuidString, "route": "drained-selection"])
                    try await job.run(job.token)
                    result = .success(())
                }
                catch where job.epoch == ownershipEpoch && (!job.selection || job.token == generation) {
                    result = .failure(error)
                    IndependentStageTrace.record("navigation-job-failed", ["reason": error.localizedDescription,
                        "errorType": String(reflecting: type(of: error)), "step": executionStep,
                        "job": job.token.uuidString, "epoch": job.epoch.uuidString])
                    issue = error.localizedDescription
                }
                catch {
                    result = .failure(error)
                    IndependentStageTrace.record("navigation-job-superseded", ["reason": error.localizedDescription])
                }
            }
            running = false
            finishObserverWaits(true)
        }
        return submitted.token
    }

    func isCurrent(_ token: UUID) -> Bool { dispatchAvailable && generation == token }

    func queuedGroupChoice(after token: UUID, in epoch: UUID) -> UUID? {
        guard dispatchAvailable, ownershipEpoch == epoch, generation != token, let latest = pending.last,
              latest.token == generation, latest.epoch == epoch, latest.stage, latest.selection else { return nil }
        return latest.token
    }
}
