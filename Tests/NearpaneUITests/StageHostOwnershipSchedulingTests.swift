import Foundation
@testable import NearpaneUI
import Testing

@MainActor struct StageHostOwnershipSchedulingTests {
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func utilityCallerPrioritySurvivesNativeQueueBeforeActorDelivery(duringUserAction: Bool) async throws {
        let submitted = AsyncStream<TaskPriority>.makeStream()
        let nativeDelivery = AsyncStream<Bool>.makeStream()
        let started = AsyncStream<TaskPriority>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let finished = AsyncStream<TaskPriority>.makeStream()
        let nativeQueue = DispatchQueue(label: "com.holdsnow.nearpane.test-native-ownership-completion", qos: .userInitiated)
        defer {
            submitted.continuation.finish(); nativeDelivery.continuation.finish(); started.continuation.finish()
            resume.continuation.finish(); finished.continuation.finish()
        }
        let submitter = Task.detached(priority: .utility) {
            await MainActor.run {
                let parentPriority = Task.currentPriority
                // Match production: capture the caller before submitting the
                // user-initiated native queue, then create delivery on that queue.
                nativeQueue.async {
                    dispatchPrecondition(condition: .onQueue(nativeQueue))
                    nativeDelivery.continuation.yield(Thread.isMainThread)
                    DisplayPanels.startOwnershipRead(duringUserAction: duringUserAction, originPriority: parentPriority) {
                        started.continuation.yield(Task.currentPriority)
                        var waiting = resume.stream.makeAsyncIterator()
                        _ = await waiting.next()
                        finished.continuation.yield(Task.currentPriority)
                    }
                }
                submitted.continuation.yield(parentPriority)
            }
        }
        // Waiting on submitter.value or the poll Task here would promote that
        // task and hide the idle priority inheritance we need to verify.
        var origin = submitted.stream.makeAsyncIterator()
        var native = nativeDelivery.stream.makeAsyncIterator()
        var entry = started.stream.makeAsyncIterator()
        var completion = finished.stream.makeAsyncIterator()
        let parentPriority = try #require(await origin.next())
        let deliveredOnMain = try #require(await native.next())
        #expect(!deliveredOnMain)
        let enteredPriority = try #require(await entry.next())
        #expect(parentPriority == .utility)
        #expect(enteredPriority == (duringUserAction ? .userInitiated : .utility))
        resume.continuation.yield(())
        let resumedPriority = try #require(await completion.next())
        #expect(resumedPriority == (duringUserAction ? .userInitiated : .utility))
        await submitter.value
    }
}
