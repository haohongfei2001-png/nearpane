import NearpaneCore

/// Overlap independent retained receivers' read-only IPC. Each receiver still
/// owns its serial native reader; no AX object, observation or writer is shared.
/// Structured children finish before the caller may classify a complete sample
/// or enter a writer, including when one read fails or the parent is cancelled.
@MainActor enum StagePhysicalReadBatch {
    static let maximumConcurrentReads = 4

    static func read(_ windows: [NativeSpaceWindow],
                     boundary: (@MainActor @Sendable () async throws -> Void)? = nil,
                     observe: @escaping @MainActor @Sendable (NativeSpaceWindow) async throws -> StageWindowPhysicalObservation)
        async throws -> [NativeSpaceWindow: StageWindowPhysicalObservation] {
        // The visible directory's limit is not a limit on retained identities:
        // earlier groups can remain bound while held outside that directory.
        guard Set(windows).count == windows.count else { throw StageSwitchError.incomplete }
        guard !Task.isCancelled else { throw StageSwitchError.interrupted }
        try await boundary?()
        guard !Task.isCancelled else { throw StageSwitchError.interrupted }
        let result = try await withThrowingTaskGroup(of: (NativeSpaceWindow, StageWindowPhysicalObservation).self) { group in
            let width = min(maximumConcurrentReads, windows.count)
            var next = width
            for window in windows.prefix(width) {
                group.addTask {
                    guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                    return (window, try await observe(window))
                }
            }
            var results = [NativeSpaceWindow: StageWindowPhysicalObservation]()
            do {
                while let (window, observation) = try await group.next() {
                    guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                    results[window] = observation
                    if next < windows.count {
                        let nextWindow = windows[next]
                        next += 1
                        group.addTask {
                            guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                            return (nextWindow, try await observe(nextWindow))
                        }
                    }
                }
                guard !Task.isCancelled, results.count == windows.count else { throw StageSwitchError.interrupted }
                return results
            } catch {
                group.cancelAll()
                throw error
            }
        }
        // The closing boundary observes after every child has completed. A
        // failed or cancelled batch never publishes its partial observations.
        try await boundary?()
        guard !Task.isCancelled else { throw StageSwitchError.interrupted }
        return result
    }
}
