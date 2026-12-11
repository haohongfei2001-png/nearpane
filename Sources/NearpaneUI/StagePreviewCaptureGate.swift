import Foundation

/// Native capture resources belong to a drain from construction through stop.
/// Metadata queries carry only a revocable epoch: they cannot start a capture
/// after a management suspension, and do not make it wait for a read-only query.
/// An empty published-stream dictionary is not a native teardown proof.
@MainActor final class StagePreviewCaptureGate {
    static let shared = StagePreviewCaptureGate()
    struct ReadEpoch: Hashable, Sendable { fileprivate let epoch: UUID }
    struct Ticket: Hashable, Sendable {
        fileprivate let id: UUID, epoch: UUID
    }
    /// A live capture owns its stop independently of its pixel consumer. The
    /// latter may still be awaiting a read-only directory after cancellation.
    @MainActor final class CaptureStop {
        private let stop: () async -> Bool
        private let finished: (Bool) -> Void
        private var task: Task<Void, Never>?
        init(stop: @escaping () async -> Bool, finished: @escaping (Bool) -> Void) {
            self.stop = stop; self.finished = finished
        }
        func request() {
            guard task == nil else { return }
            let stop = self.stop, finished = self.finished
            task = Task { finished(await stop()) }
        }
        func wait() async {
            request()
            await task?.value
        }
    }
    enum CapturePhase: String { case capture, construction, starting, streaming, membershipRead, stopping }
    private struct Entry {
        var cancel: (() -> Void)?
        var cancellationSent = false
        var phase = CapturePhase.capture
        var pid: Int32?, window: UInt32?
    }
    private struct Hold {
        var releaseRequested = false
    }
    private final class ResumeObserver {
        weak var owner: AnyObject?
        let resume: @MainActor () -> Void
        init(owner: AnyObject, resume: @escaping @MainActor () -> Void) {
            self.owner = owner; self.resume = resume
        }
    }
    private var epoch = UUID()
    private var entries = [Ticket: Entry]()
    private var holds = [UUID: Hold]()
    private var waiters = [UUID: [CheckedContinuation<Bool, Never>]]()
    private var timeouts = [UUID: Task<Void, Never>]()
    typealias StopObservation = (@escaping @MainActor @Sendable () -> Void) -> Void
    private struct UnconfirmedStop { let observe: StopObservation? }
    private var unconfirmed = [Ticket: UnconfirmedStop]()
    private var failedTeardown: Bool { !unconfirmed.isEmpty }
    private var awaitingObservableStops: Bool {
        !unconfirmed.isEmpty && unconfirmed.values.allSatisfy { $0.observe != nil }
    }
    private let drainTimeout: Duration
    private var resumeObservers = [ObjectIdentifier: ResumeObserver]()

    init(drainTimeout: Duration = .seconds(2)) { self.drainTimeout = drainTimeout }

    var permitsCapture: Bool { holds.isEmpty && !failedTeardown }
    var pendingCount: Int { entries.count }
    var suspended: Bool { !holds.isEmpty }
    #if DEBUG
    var desktopVisualState: [String: Any] {
        ["permitsCapture": permitsCapture, "epoch": epoch.uuidString, "holds": holds.count,
         "pending": pendingWork, "unconfirmedStops": unconfirmed.count]
    }
    #endif

    /// Secondary preview readers have their own galleries. Register each owner
    /// weakly so they cannot replace the host's notification or outlive it.
    func observeResume<Owner: AnyObject>(owner: Owner, _ resume: @escaping @MainActor (Owner) -> Void) {
        resumeObservers = resumeObservers.filter { $0.value.owner != nil }
        resumeObservers[ObjectIdentifier(owner)] = .init(owner: owner) { [weak owner] in
            guard let owner else { return }
            resume(owner)
        }
    }

    func begin() -> Ticket? {
        guard permitsCapture, !Task.isCancelled else { return nil }
        let ticket = Ticket(id: UUID(), epoch: epoch)
        entries[ticket] = Entry()
        return ticket
    }

    func beginRead() -> ReadEpoch? {
        guard permitsCapture, !Task.isCancelled else { return nil }
        return ReadEpoch(epoch: epoch)
    }

    func current(_ read: ReadEpoch) -> Bool { permitsCapture && read.epoch == epoch }

    /// Promotion is synchronous on the owning actor. A query that crossed even
    /// a completed suspension can never enroll a new native capture resource.
    func begin(after read: ReadEpoch) -> Ticket? {
        guard current(read) else { return nil }
        return begin()
    }

    func current(_ ticket: Ticket) -> Bool {
        permitsCapture && ticket.epoch == epoch && entries[ticket] != nil
    }

    func sameEpoch(as ticket: Ticket) -> Bool { permitsCapture && ticket.epoch == epoch }

    func mark(_ ticket: Ticket, _ phase: CapturePhase, pid: Int32? = nil, window: UInt32? = nil) {
        guard var entry = entries[ticket], entry.phase != .stopping || phase == .stopping else { return }
        entry.phase = phase
        if let pid { entry.pid = pid }
        if let window { entry.window = window }
        entries[ticket] = entry
    }

    private var pendingWork: [[String: Any]] {
        entries.prefix(16).map { ticket, entry in
            var fields: [String: Any] = ["ticket": ticket.id.uuidString, "phase": entry.phase.rawValue]
            if let pid = entry.pid { fields["pid"] = pid }
            if let window = entry.window { fields["window"] = window }
            return fields
        }
    }

    /// A construction may return after suspension. Registering its cancellation
    /// at that point must cancel it immediately, never admit a late stream start.
    @discardableResult func onCancellation(_ ticket: Ticket, _ cancel: @escaping () -> Void) -> Bool {
        guard var entry = entries[ticket] else { cancel(); return false }
        entry.cancel = cancel
        let allowed = current(ticket)
        if !allowed && !entry.cancellationSent {
            entry.cancellationSent = true
            entries[ticket] = entry
            cancel()
        } else { entries[ticket] = entry }
        return allowed
    }

    /// Called after the original framework work and its stop request return.
    /// An uncertain stop cannot reopen capture admission. Keep its native
    /// observer so a management drain can join the terminal witness.
    func finish(_ ticket: Ticket, stopped: Bool = true, observeStop: StopObservation? = nil) {
        #if DEBUG
        guard let completed = entries.removeValue(forKey: ticket) else { return }
        IndependentStageTrace.record("preview-capture-ticket-finished", [
            "ticket": ticket.id.uuidString, "capturePhase": completed.phase.rawValue,
            "pid": completed.pid as Any? ?? NSNull(), "window": completed.window as Any? ?? NSNull(),
            "stopped": stopped, "pending": entries.count, "unconfirmedStops": unconfirmed.count])
        #else
        guard entries.removeValue(forKey: ticket) != nil else { return }
        #endif
        if !stopped {
            unconfirmed[ticket] = UnconfirmedStop(observe: observeStop)
            observeStop? { [weak self] in
                guard let self, unconfirmed.removeValue(forKey: ticket) != nil else { return }
                #if DEBUG
                IndependentStageTrace.record("preview-capture-terminal-observed", [
                    "ticket": ticket.id.uuidString, "pending": entries.count,
                    "unconfirmedStops": unconfirmed.count, "suspended": suspended])
                #endif
                let wasSuspended = suspended
                completeDrainsIfReady()
                // Releasing the last hold already notifies its owners. With no
                // hold, this terminal may instead end a prior failed teardown.
                if !wasSuspended && permitsCapture {
                    epoch = UUID()
                    notifyResumeObservers()
                }
            }
        }
        completeDrainsIfReady()
    }

    func suspend() -> NativeSidebarNavigation.StageCaptureSuspension {
        let hold = UUID()
        holds[hold] = Hold()
        epoch = UUID()
        for ticket in Array(entries.keys) {
            guard var entry = entries[ticket], !entry.cancellationSent, let cancel = entry.cancel else { continue }
            entry.cancellationSent = true
            entries[ticket] = entry
            cancel()
        }
        IndependentStageTrace.record("preview-capture-suspension-began", [
            "hold": hold.uuidString, "pending": entries.count, "holds": holds.count,
            "failedTeardown": failedTeardown
        ])
        return .init(drain: { await self.drain(hold) }, resume: { self.release(hold) })
    }

    private func drain(_ hold: UUID) async -> Bool {
        guard holds[hold] != nil else { return false }
        let began = ProcessInfo.processInfo.systemUptime
        let result: Bool
        if entries.isEmpty && !awaitingObservableStops { result = !failedTeardown }
        else {
            // Cancellation does not abandon already issued framework work. The
            // navigation owner rechecks its cancellation/epoch after this drain.
            result = await withCheckedContinuation { continuation in
                waiters[hold, default: []].append(continuation)
                if timeouts[hold] == nil {
                    timeouts[hold] = Task { [weak self, drainTimeout] in
                        do { try await Task.sleep(for: drainTimeout) } catch { return }
                        guard let self else { return }
                        let waiting = waiters.removeValue(forKey: hold) ?? []
                        timeouts[hold] = nil
                        IndependentStageTrace.record("preview-capture-suspension-timeout", [
                            "hold": hold.uuidString, "pending": entries.count,
                            "work": pendingWork, "unconfirmedStops": unconfirmed.count
                        ])
                        for continuation in waiting { continuation.resume(returning: false) }
                    }
                }
            }
        }
        IndependentStageTrace.record("preview-capture-suspension-drained", [
            "hold": hold.uuidString, "pending": entries.count, "completed": result,
            "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1000,
            "failedTeardown": failedTeardown
        ])
        return result
    }

    private func release(_ hold: UUID) {
        guard var current = holds[hold] else { return }
        // Even an early release cannot reopen admission while revoked creation
        // or stop work is outstanding. Nested/replacement holds remain intact.
        current.releaseRequested = true
        holds[hold] = current
        completeDrainsIfReady()
    }

    private func completeDrainsIfReady() {
        // A rejected stop with a native observer is still in flight. Unknown
        // teardown without that channel remains an immediate failed drain.
        guard entries.isEmpty, !awaitingObservableStops else { return }
        let waiting = waiters
        waiters.removeAll()
        for timeout in timeouts.values { timeout.cancel() }
        timeouts.removeAll()
        for continuations in waiting.values {
            for continuation in continuations { continuation.resume(returning: !failedTeardown) }
        }
        let wasSuspended = !holds.isEmpty
        holds = holds.filter { !$0.value.releaseRequested }
        if wasSuspended && holds.isEmpty {
            epoch = UUID()
            if !failedTeardown { notifyResumeObservers() }
        }
    }

    private func notifyResumeObservers() {
        resumeObservers = resumeObservers.filter { $0.value.owner != nil }
        for observer in Array(resumeObservers.values) { observer.resume() }
    }

}
