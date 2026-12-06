import Dispatch
import Foundation
import os

/// Every call observes a console-session query begun after its admission. Only
/// requests still waiting when the worker takes its next batch may share that
/// fresh query; a running or completed query cannot admit another caller. The
/// native wait stays off the input actor, and cancellation still drains it.
struct StageHostSessionReader: Sendable {
    private struct Pending: Sendable {
        var waiting = [CheckedContinuation<Bool, Never>]()
        var scheduled = false
    }
    private let pending = OSAllocatedUnfairLock(initialState: Pending())
    private let queue: DispatchQueue
    private let query: @Sendable () -> Bool
    private let admitted: (@Sendable () -> Void)?
    private let tracing: Bool

    init(query: @escaping @Sendable () -> Bool = WindowContentPreview.sessionAvailable,
         queue: DispatchQueue = DispatchQueue(label: "com.holdsnow.nearpane.stage-session-read", qos: .userInitiated),
         admitted: (@Sendable () -> Void)? = nil) {
        self.query = query
        self.queue = queue
        self.admitted = admitted
        tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
    }

    func read() async -> Bool {
        let query = query, pending = pending, tracing = tracing
        return await withCheckedContinuation { continuation in
            let schedule = pending.withLock { state in
                state.waiting.append(continuation)
                if state.scheduled { return false }
                state.scheduled = true
                return true
            }
            // A deterministic test seam after actual admission, never a delay
            // or permission source. Production has no admission observer.
            admitted?()
            guard schedule else { return }
            queue.async {
                let batch = pending.withLock { state in
                    let waiting = state.waiting
                    state.waiting.removeAll(keepingCapacity: true)
                    state.scheduled = false
                    return waiting
                }
                // The cut above closes this batch before the native call. A
                // caller arriving now schedules another block on this queue.
                // Existing per-caller timings still cover every request. Only
                // shared native calls need a new record to count saved queries.
                let began = tracing && batch.count > 1 ? ProcessInfo.processInfo.systemUptime : nil
                let observed = query()
                let ended = began.map { _ in ProcessInfo.processInfo.systemUptime }
                for continuation in batch { continuation.resume(returning: observed) }
                if let began, let ended {
                    let fields: [String: Any] = ["event": "stageSessionNativeRead", "requestCount": batch.count,
                        "beganUptime": began, "endedUptime": ended, "durationMS": (ended - began) * 1000,
                        "allowed": observed]
                    if var data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) {
                        data.append(0x0a)
                        try? FileHandle.standardError.write(contentsOf: data)
                    }
                }
            }
        }
    }

    /// Each receiver owns its attempt and rejection facts. Only the session
    /// query crosses executors; all permission and context checks stay on the
    /// input actor. The synchronous public permit does not use this path.
    @MainActor struct Attempt {
        let tracing: Bool
        let begin: () -> Bool
        let session: (Bool, Double?) -> Bool
        let revalidateAvailability: () -> Bool
        let finish: () -> Bool
        let rejection: () -> [String: Any]?
        let ended: () -> Void
    }

    @MainActor func permits(context: () -> [String: Any]?,
                            attempt: (Bool) -> Attempt) async -> (allowed: Bool, rejection: [String: Any]?) {
        func currentRejection() -> [String: Any]? {
            if Task.isCancelled { return ["reason": "cancelled"] }
            return context()
        }
        func check(restoring: Bool) async -> (allowed: Bool, rejection: [String: Any]?, contextLost: Bool) {
            let check = attempt(restoring)
            defer { check.ended() }
            guard check.begin() else { return (false, check.rejection(), false) }
            let began = check.tracing ? ProcessInfo.processInfo.systemUptime : nil
            let observed = await read()
            let elapsed = began.map { (ProcessInfo.processInfo.systemUptime - $0) * 1000 }
            let sessionAllowed = check.session(observed, elapsed)
            // Do not retain a prefix's true value across the native wait. In
            // particular, a newer bad directory or expired freshness must win.
            if let rejection = currentRejection() { return (false, rejection, true) }
            guard check.revalidateAvailability(), sessionAllowed else { return (false, check.rejection(), false) }
            return (check.finish(), check.rejection(), false)
        }
        if let rejection = currentRejection() { return (false, rejection) }
        let ordinary = await check(restoring: false)
        if ordinary.contextLost || ordinary.allowed { return (ordinary.allowed, ordinary.rejection) }
        if let rejection = currentRejection() { return (false, rejection) }
        // A failed ordinary attempt cannot lend its session result to recovery.
        let restoring = await check(restoring: true)
        if restoring.contextLost || restoring.allowed { return (restoring.allowed, restoring.rejection) }
        var rejection: [String: Any] = ["reason": "permission"]
        if let facts = ordinary.rejection { rejection["ordinary"] = facts }
        if let facts = restoring.rejection { rejection["restoring"] = facts }
        return (false, rejection)
    }
}
