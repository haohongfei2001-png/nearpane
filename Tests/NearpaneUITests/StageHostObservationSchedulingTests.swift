import Foundation
import Dispatch
import NearpaneCore
import os
import Testing
@testable import NearpaneUI

@MainActor struct StageHostObservationSchedulingTests {
    @Test(.timeLimit(.minutes(1))) func aSlowWindowNumberHintDoesNotBlockTheInputActor() async throws {
        let fixture = StageHostGroupProjectionTests()
        let release = DispatchSemaphore(value: 0)
        let (calls, entered) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let (returns, returned) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let feed = CurrentDesktopWindows(read: { request in
            await fixture.snapshot([], request: request)
        }, sessionAvailable: { true }, fingerprint: {
            let ranOnMain = Thread.isMainThread
            entered.yield(ranOnMain)
            if !ranOnMain { release.wait() }
            returned.yield(())
            return 1
        })
        defer { feed.observe(false); release.signal(); entered.finish(); returned.finish() }
        try await withTaskCancellationHandler {
            feed.observe(true)
            var call = calls.makeAsyncIterator(), completion = returns.makeAsyncIterator()
            let ranOnMain = try #require(await call.next())
            try Task.checkCancellation()
            // This MainActor turn must run while the off-main hint still awaits release.
            #expect(!ranOnMain)
            #expect(!feed.stageEngine.holdsDispatch)
            release.signal()
            _ = try #require(await completion.next())
        } onCancel: {
            release.signal()
            entered.finish()
            returned.finish()
        }
    }

    @Test func aStoppedDetectorCannotPublishItsDelayedHint() async throws {
        let fixture = StageHostGroupProjectionTests()
        let state = OSAllocatedUnfairLock(initialState: (started: false, finished: false, reads: 0))
        let release = DispatchSemaphore(value: 0)
        let (starts, started) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let (completions, completed) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let (samples, sampled) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let feed = CurrentDesktopWindows(read: { request in
            state.withLock { $0.reads += 1 }
            return await fixture.snapshot([], request: request)
        }, sessionAvailable: { true }, fingerprint: {
            state.withLock { $0.started = true }
            started.yield(())
            release.wait()
            state.withLock { $0.finished = true }
            completed.yield(())
            return 7
        })
        feed.didSample = { sampled.yield(()) }
        feed.observe(true)
        defer {
            release.signal(); feed.observe(false)
            started.finish(); completed.finish(); sampled.finish()
        }
        var start = starts.makeAsyncIterator(), sample = samples.makeAsyncIterator()
        _ = try #require(await start.next())
        _ = try #require(await sample.next())
        // The authoritative reader runs even while the advisory hint is blocked.
        try #require(feed.snapshot != nil && feed.revision > 0)
        try #require(state.withLock { $0.started && !$0.finished })
        let revision = feed.revision, reads = state.withLock { $0.reads }
        feed.observe(false)
        release.signal()
        var completion = completions.makeAsyncIterator()
        _ = try #require(await completion.next())
        await Task.yield()
        #expect(state.withLock { $0.finished && $0.reads == reads })
        #expect(feed.snapshot == nil && feed.revision == revision && !feed.stageEngine.holdsDispatch)
    }
}
