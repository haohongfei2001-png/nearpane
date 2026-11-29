import Dispatch
import Foundation

/// One real console-session query per call. The native call may block, so it
/// runs on its own serial queue instead of the input actor or a cooperative
/// executor thread. Cancellation never abandons an already enqueued query.
struct StageHostSessionReader: Sendable {
    private let queue = DispatchQueue(label: "com.holdsnow.nearpane.stage-session-read", qos: .userInitiated)
    private let query: @Sendable () -> Bool

    init(query: @escaping @Sendable () -> Bool = WindowContentPreview.sessionAvailable) {
        self.query = query
    }

    func read() async -> Bool {
        let query = query
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: query()) }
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
