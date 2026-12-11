import Foundation

/// Captures the three real sidebar requests only during the opt-in acceptance run.
@MainActor final class RapidStageSelectionEvidence {
    static var active: RapidStageSelectionEvidence?
    typealias Request = StageSidebarSelectionFeedback.Request

    struct Choice {
        let request: Request
        let began: TimeInterval
        var token: String?, epoch: String?, preceding: String?
        var pressed: TimeInterval?, accepted: TimeInterval?, dequeued: TimeInterval?
        var finished: TimeInterval?, activityEnded: TimeInterval?
        var success: Bool?, discarded = false
        var feedbackFinished = false
        var beforeFinish: Request?, afterFinish: Request?

        var receipt: [String: Any] {
            ["group": request.group.uuidString, "request": request.id.uuidString, "feedbackBegan": began,
             "job": token as Any? ?? NSNull(), "epoch": epoch as Any? ?? NSNull(),
             "precedingJob": preceding as Any? ?? NSNull(), "inputUptime": pressed as Any? ?? NSNull(),
             "accepted": accepted as Any? ?? NSNull(), "dequeued": dequeued as Any? ?? NSNull(),
             "finished": finished as Any? ?? NSNull(), "successful": success as Any? ?? NSNull(),
             "discardedFromQueue": discarded, "activityEnded": activityEnded as Any? ?? NSNull(),
             "feedbackFinished": feedbackFinished,
             "pendingBeforeCompletion": beforeFinish?.id.uuidString as Any? ?? NSNull(),
             "pendingAfterCompletion": afterFinish?.id.uuidString as Any? ?? NSNull()]
        }
    }

    private(set) var choices = [Choice]()
    private(set) var issue: String?
    private func reject(_ reason: String) { if issue == nil { issue = reason } }

    func began(_ request: Request) {
        guard choices.count < 3 else { reject("unexpectedFourthFeedback"); return }
        choices.append(Choice(request: request, began: ProcessInfo.processInfo.systemUptime))
    }

    func finished(_ request: Request, before: Request?, after: Request?) {
        guard let index = choices.firstIndex(where: { $0.request == request }) else { return }
        if choices[index].feedbackFinished { reject("duplicateFeedbackCompletion") }
        if before != choices.last?.request { reject("latestFeedbackAlreadyLost") }
        choices[index].feedbackFinished = true
        choices[index].beforeFinish = before
        choices[index].afterFinish = after
    }

    func cleared(_ pending: Request?) {
        if choices.contains(where: { $0.request == pending }) { reject("pendingFeedbackRevoked") }
    }

    func discarded(_ job: UUID) {
        if let index = choices.firstIndex(where: { $0.token == job.uuidString }) { choices[index].discarded = true }
    }

    func navigation(_ phase: String, _ fields: [String: Any]) {
        guard let job = fields["job"] as? String else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if phase == "navigation-selection-accepted" {
            guard fields["selection"] as? Bool == true, fields["stage"] as? Bool == true,
                  let index = choices.indices.last, choices[index].token == nil else {
                reject("unpairedNavigationAdmission"); return
            }
            choices[index].token = job
            choices[index].epoch = fields["epoch"] as? String
            choices[index].preceding = fields["precedingJob"] as? String
            choices[index].accepted = now
            return
        }
        guard let index = choices.firstIndex(where: { $0.token == job }) else { return }
        switch phase {
        case "navigation-dequeue": choices[index].dequeued = now
        case "navigation-job-finished":
            choices[index].finished = now
            choices[index].success = fields["successful"] as? Bool
        case "navigation-user-activity-end": choices[index].activityEnded = now
        default: break
        }
    }

    func bindPress(index: Int, group: UUID, token: UUID, epoch: UUID, input: TimeInterval) -> Bool {
        guard issue == nil, choices.count == index + 1, choices[index].request.group == group,
              choices[index].token == token.uuidString, choices[index].epoch == epoch.uuidString,
              input <= choices[index].began else {
            reject("pressDoesNotMatchAcceptedFeedback"); return false
        }
        choices[index].pressed = input
        return true
    }

    var complete: Bool {
        guard issue == nil, choices.count == 3, Set(choices.map(\.request.id)).count == 3,
              Set(choices.map(\.request.group)).count == 3, Set(choices.compactMap(\.token)).count == 3,
              Set(choices.compactMap(\.epoch)).count == 1,
              choices.allSatisfy({ $0.pressed != nil && $0.feedbackFinished && $0.activityEnded != nil }),
              choices.indices.dropFirst().contains(where: { index in
                  guard let preceding = choices[index].preceding else { return false }
                  return choices[..<index].contains { $0.token == preceding && $0.dequeued != nil }
              })
        else { return false }
        for index in 0..<2 {
            let old = choices[index]
            guard let preserved = old.beforeFinish, old.afterFinish == preserved,
                  choices[(index + 1)...].contains(where: { $0.request == preserved }) else { return false }
            if old.discarded {
                guard old.dequeued == nil, old.finished == nil else { return false }
            } else {
                guard old.dequeued != nil, old.finished != nil, old.success == false else { return false }
            }
        }
        let final = choices[2]
        return !final.discarded && final.dequeued != nil && final.finished != nil && final.success == true &&
            final.beforeFinish == final.request && final.afterFinish == nil
    }
}
