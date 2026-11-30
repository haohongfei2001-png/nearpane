import Foundation
import Observation

/// Presentation-only acknowledgement of an accepted click. This state neither
/// grants dispatch authority nor changes the physically confirmed active group.
@MainActor @Observable final class StageSidebarSelectionFeedback {
    struct Request: Equatable {
        let id: UUID
        let group: UUID
    }

    private(set) var pending: Request?

    @discardableResult
    func begin(group: UUID) -> Request {
        let request = Request(id: UUID(), group: group)
        pending = request
        return request
    }

    func finish(_ request: Request) {
        guard pending == request else { return }
        pending = nil
    }

    func clear() { pending = nil }

    func isPending(_ group: UUID) -> Bool { pending?.group == group }
}
