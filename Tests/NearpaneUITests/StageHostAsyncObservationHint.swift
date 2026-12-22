import os

/// Suppress detector hints without occupying a cooperative executor thread.
/// Synchronous release keeps fixture cleanup usable from defer.
final class StageHostAsyncObservationHint: Sendable {
    private struct State: Sendable {
        var released = false
        var waiters = [CheckedContinuation<Void, Never>]()
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func wait() async {
        await withCheckedContinuation { continuation in
            let released = state.withLock { state in
                guard !state.released else { return true }
                state.waiters.append(continuation)
                return false
            }
            if released { continuation.resume() }
        }
    }

    func release() {
        let waiters = state.withLock { state in
            state.released = true
            let pending = state.waiters
            state.waiters.removeAll()
            return pending
        }
        for waiter in waiters { waiter.resume() }
    }
}
