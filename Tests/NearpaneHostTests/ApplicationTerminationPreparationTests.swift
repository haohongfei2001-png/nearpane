import Foundation
import Testing
@testable import NearpaneHost

@MainActor @Suite(.serialized)
struct ApplicationTerminationPreparationTests {
    @Test func aNoncooperativeSaveGetsABoundedRefusalAndCannotCommitAfterItCompletes() async throws {
        var replies: [ApplicationTerminationPreparation.Failure] = []
        var saving: CheckedContinuation<Bool, Never>?
        let preparation = ApplicationTerminationPreparation(timeout: .milliseconds(40)) { replies.append($0) }
        let checking = Task {
            await preparation.check(.notebook, reason: { "保存失败" }) {
                await withCheckedContinuation { saving = $0 }
            }
        }
        for _ in 0..<100 where saving == nil { await Task.yield() }
        let completeSave = try #require(saving)
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while replies.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(replies.count == 1 && replies.first?.stage == .notebook && replies.first?.timedOut == true)
        #expect(!preparation.commit())
        // Cancellation cannot interrupt this accepted write. Its late success
        // must not advance to a later, destructive shutdown stage or reply YES.
        completeSave.resume(returning: true)
        #expect(await checking.value == false)
        var retired = false
        #expect(await preparation.check(.modules, reason: { "收尾失败" }, operation: {
            retired = true
            return true
        }) == false)
        #expect(!retired && replies.count == 1)

        var laterReplies = 0
        let retry = ApplicationTerminationPreparation { _ in laterReplies += 1 }
        #expect(await retry.check(.notebook, reason: { "保存失败" }, operation: { true }))
        #expect(retry.commit())
        preparation.refuse(reason: "迟到的旧错误")
        #expect(laterReplies == 0 && retry.committed && replies.count == 1)
    }

    @Test func aRealFailureNamesItsPhaseAndACommittedAttemptHasNoLateTimeout() async throws {
        var replies: [ApplicationTerminationPreparation.Failure] = []
        let refused = ApplicationTerminationPreparation { replies.append($0) }
        #expect(await refused.check(.windows, reason: { "还有一扇窗口未恢复" }, operation: { false }) == false)
        #expect(replies == [.init(stage: .windows, reason: "还有一扇窗口未恢复", timedOut: false)])
        #expect(!refused.commit())

        let retry = ApplicationTerminationPreparation(timeout: .milliseconds(20)) { replies.append($0) }
        #expect(await retry.check(.windows, reason: { "窗口未恢复" }, operation: { true }))
        #expect(retry.commit())
        try await Task.sleep(for: .milliseconds(40))
        #expect(replies.count == 1 && retry.failure == nil)
    }
}
