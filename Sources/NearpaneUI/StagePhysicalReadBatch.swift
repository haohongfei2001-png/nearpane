import NearpaneCore

/// Overlap independent retained receivers' read-only IPC. Each receiver still
/// owns its serial native reader; no AX object, observation or writer is shared.
/// Structured children finish before the caller may classify a complete sample
/// or enter a writer, including when one read fails or the parent is cancelled.
@MainActor enum StagePhysicalReadBatch {
    static let maximumConcurrentReads = 4

    /// Resolve all requested originals from one inventory per live application.
    static func bindOriginals<Inventory: Sendable, Value: Sendable>(_ windows: [NativeSpaceWindow],
        prepare: @escaping @MainActor @Sendable ([NativeSpaceWindow]) async throws -> Inventory,
        bind: @escaping @MainActor @Sendable (NativeSpaceWindow, Inventory) async throws -> Value?)
        async throws -> [NativeSpaceWindow: Value] {
        guard Set(windows).count == windows.count else { throw StageSwitchError.incomplete }
        let perProcess = Dictionary(grouping: windows, by: \.pid)
        let groups = try await collect(Array(perProcess.keys)) { pid in
            let siblings = perProcess[pid, default: []]
            let inventory = try await prepare(siblings)
            var originals = [NativeSpaceWindow: Value]()
            for window in siblings {
                guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                if let value = try await bind(window, inventory) { originals[window] = value }
            }
            return originals
        }
        var result = [NativeSpaceWindow: Value]()
        for originals in groups.values {
            for (window, value) in originals { result[window] = value }
        }
        return result
    }

    static func read(_ windows: [NativeSpaceWindow],
                     boundary: (@MainActor @Sendable () async throws -> Void)? = nil,
                     observe: @escaping @MainActor @Sendable (NativeSpaceWindow) async throws -> StageWindowPhysicalObservation)
        async throws -> [NativeSpaceWindow: StageWindowPhysicalObservation] {
        // The visible directory's limit is not a limit on retained identities:
        // earlier groups can remain bound while held outside that directory.
        guard Set(windows).count == windows.count else { throw StageSwitchError.incomplete }
        guard !Task.isCancelled else { throw StageSwitchError.interrupted }
        try await boundary?()
        let result = try await collect(windows, observe: observe)
        // The closing boundary observes after every child has completed. A
        // failed or cancelled batch never publishes its partial observations.
        try await boundary?()
        guard !Task.isCancelled else { throw StageSwitchError.interrupted }
        return result
    }

    private static func collect<Key: Hashable & Sendable, Value: Sendable>(_ keys: [Key],
        observe: @escaping @MainActor @Sendable (Key) async throws -> Value)
        async throws -> [Key: Value] {
        guard !Task.isCancelled else { throw StageSwitchError.interrupted }
        return try await withThrowingTaskGroup(of: (Key, Value).self) { group in
            let width = min(maximumConcurrentReads, keys.count)
            var next = width
            for key in keys.prefix(width) {
                group.addTask {
                    guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                    return (key, try await observe(key))
                }
            }
            var results = [Key: Value]()
            do {
                while let (key, observation) = try await group.next() {
                    guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                    results[key] = observation
                    if next < keys.count {
                        let nextKey = keys[next]
                        next += 1
                        group.addTask {
                            guard !Task.isCancelled else { throw StageSwitchError.interrupted }
                            return (nextKey, try await observe(nextKey))
                        }
                    }
                }
                guard !Task.isCancelled, results.count == keys.count else { throw StageSwitchError.interrupted }
                return results
            } catch {
                group.cancelAll()
                throw error
            }
        }
    }
}
