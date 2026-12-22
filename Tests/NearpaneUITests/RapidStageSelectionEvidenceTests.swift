import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct RapidStageSelectionEvidenceTests {
    /// A starts, B queues, then C replaces B. The production queue discards B
    /// synchronously before assigning C's navigation token.
    private func sample(clearWithOldCompletion: Bool = false, failToReturnActivity: Bool = false,
                        finalSucceeded: Bool = true, changeEpoch: Bool = false, observedPredecessor: Bool = true) -> RapidStageSelectionEvidence {
        let evidence = RapidStageSelectionEvidence(), epoch = UUID()
        let requests = (0..<3).map { _ in StageSidebarSelectionFeedback.Request(id: UUID(), group: UUID()) }
        let jobs = (0..<3).map { _ in UUID() }
        for i in requests.indices {
            let start = ProcessInfo.processInfo.systemUptime
            evidence.began(requests[i])
            if i == 2 {
                evidence.discarded(jobs[1])
                evidence.navigation("navigation-user-activity-end", ["job": jobs[1].uuidString])
                evidence.finished(requests[1], before: requests[2], after: requests[2])
            }
            let owner = i == 2 && changeEpoch ? UUID() : epoch
            evidence.navigation("navigation-selection-accepted", ["job": jobs[i].uuidString, "epoch": owner.uuidString,
                "stage": true, "selection": true,
                "precedingJob": i > 0 && observedPredecessor ? jobs[0].uuidString as Any : NSNull()])
            #expect(evidence.bindPress(index: i, group: requests[i].group, token: jobs[i], epoch: owner, input: start))
            if i == 0 { evidence.navigation("navigation-dequeue", ["job": jobs[0].uuidString]) }
        }
        evidence.finished(requests[0], before: requests[2], after: clearWithOldCompletion ? nil : requests[2])
        evidence.navigation("navigation-job-finished", ["job": jobs[0].uuidString, "successful": false])
        if !failToReturnActivity { evidence.navigation("navigation-user-activity-end", ["job": jobs[0].uuidString]) }
        evidence.navigation("navigation-dequeue", ["job": jobs[2].uuidString])
        evidence.finished(requests[2], before: requests[2], after: nil)
        evidence.navigation("navigation-job-finished", ["job": jobs[2].uuidString, "successful": finalSucceeded])
        evidence.navigation("navigation-user-activity-end", ["job": jobs[2].uuidString])
        return evidence
    }

    @Test func requiresObservedOverlapExactEpochFinalSuccessAndReturnedActivity() {
        #expect(sample().complete)
        #expect(!sample(clearWithOldCompletion: true).complete)
        #expect(!sample(failToReturnActivity: true).complete)
        #expect(!sample(finalSucceeded: false).complete)
        #expect(!sample(changeEpoch: true).complete)
        #expect(!sample(observedPredecessor: false).complete)
    }

    @Test func aDifferentButtonCannotLendItsPendingReceiptToThisInput() {
        let evidence = RapidStageSelectionEvidence(), epoch = UUID(), token = UUID()
        let request = StageSidebarSelectionFeedback.Request(id: UUID(), group: UUID())
        let start = ProcessInfo.processInfo.systemUptime
        evidence.began(request)
        evidence.navigation("navigation-selection-accepted", ["job": token.uuidString, "epoch": epoch.uuidString,
            "stage": true, "selection": true])
        #expect(!evidence.bindPress(index: 0, group: UUID(), token: token, epoch: epoch, input: start))
        #expect(!evidence.complete)
    }
}
