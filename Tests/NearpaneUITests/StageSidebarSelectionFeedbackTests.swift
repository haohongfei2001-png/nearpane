import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct StageSidebarSelectionFeedbackTests {
    @Test func acknowledgesBeforeAnyAsynchronousDispatchAndClearsItsOwnCompletion() {
        let feedback = StageSidebarSelectionFeedback(), group = UUID()
        let request = feedback.begin(group: group)
        #expect(feedback.isPending(group))
        #expect(feedback.pending == request)
        feedback.finish(request)
        #expect(feedback.pending == nil)
    }

    @Test func supersededCompletionCannotClearTheLatestChoiceEvenForTheSameGroup() {
        let feedback = StageSidebarSelectionFeedback(), group = UUID()
        let first = feedback.begin(group: group)
        let latest = feedback.begin(group: group)
        #expect(first.id != latest.id)
        feedback.finish(first)
        #expect(feedback.pending == latest)
        feedback.finish(latest)
        #expect(feedback.pending == nil)
    }

    @Test func revokedPresentationCannotBeRecreatedByAnOlderCompletion() {
        let feedback = StageSidebarSelectionFeedback(), oldGroup = UUID(), newGroup = UUID()
        let old = feedback.begin(group: oldGroup)
        feedback.clear()
        let latest = feedback.begin(group: newGroup)
        feedback.finish(old)
        #expect(!feedback.isPending(oldGroup))
        #expect(feedback.pending == latest)
    }
}
