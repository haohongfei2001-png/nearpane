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
        RapidStageSelectionEvidence.active?.began(request)
        return request
    }

    func finish(_ request: Request) {
        let before = pending
        if pending == request { pending = nil }
        RapidStageSelectionEvidence.active?.finished(request, before: before, after: pending)
    }

    func clear() {
        RapidStageSelectionEvidence.active?.cleared(pending)
        pending = nil
    }

    func isPending(_ group: UUID) -> Bool { pending?.group == group }
}
