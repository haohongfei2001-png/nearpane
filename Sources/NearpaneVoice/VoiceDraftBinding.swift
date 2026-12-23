import Foundation
import SaytileKit

/// Bound only by an explicit menu action. Saytile owns the creation boundary,
/// stable UTF-16 cursor, target identity, verification and correction journal.
@MainActor
final class VoiceDraftBinding {
    private let store: SaytileStore
    private let input: NativeInputCoordinator
    private var pending = false
    private var task: Task<Void, Never>?
    var isBound: Bool { input.binding != nil }

    init(store: SaytileStore, input: NativeInputCoordinator) {
        self.store = store
        self.input = input
    }

    func bind(onLost: @escaping @MainActor () -> Void) async throws {
        try await input.bindCurrentTarget()
        input.onBindingInvalidated = onLost
    }

    @discardableResult func stop() -> Task<Void, Never>? {
        input.onBindingInvalidated = nil
        input.invalidate()
        pending = false
        task?.cancel()
        return task
    }

    @discardableResult func publish() -> Task<Void, Never>? {
        guard isBound else { return nil }
        pending = true
        if let task { return task }
        let work = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { task = nil }
            while pending, !Task.isCancelled, let binding = input.binding {
                pending = false
                do {
                    for revision in try await store.ownedCorrectionCandidates(bindingID: binding.id) {
                        guard !Task.isCancelled, input.binding?.id == binding.id else { return }
                        let result = await input.repairOwned(revision: revision)
                        guard result == .confirmed || result == .noNewText else { input.invalidate(); return }
                    }
                    let rows = try await store.directInputCandidates(bindingID: binding.id, createdSince: binding.boundAt)
                    for row in rows {
                        guard let revision = try await store.latestDispatchableRevision(recordingID: row.id) else { continue }
                        guard !Task.isCancelled, input.binding?.id == binding.id else { return }
                        let result = await input.insertStable(recordingID: row.id, revisionID: revision.id,
                            stableUTF16End: revision.text.utf16.count, recordingStartedAt: row.createdAt)
                        switch result {
                        case .confirmed, .noNewText: continue
                        default: input.invalidate(); return
                        }
                    }
                } catch { input.invalidate(); return }
            }
        }
        task = work
        return work
    }
}
