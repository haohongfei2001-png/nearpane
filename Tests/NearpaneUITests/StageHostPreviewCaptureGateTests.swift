import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct StageHostPreviewCaptureGateTests {
    @MainActor private final class Signal {
        private var open = false
        private var waiters = [CheckedContinuation<Void, Never>]()
        func wait() async { if !open { await withCheckedContinuation { waiters.append($0) } } }
        func release() {
            open = true
            let waiting = waiters; waiters.removeAll()
            for waiter in waiting { waiter.resume() }
        }
    }

    @Test func aPendingContentQueryDoesNotBlockNativeDrainAndCannotStartAfterIt() async throws {
        let gate = StagePreviewCaptureGate()
        let read = try #require(gate.beginRead())
        let completeQuery = Signal()
        var queryReturned = false, admitted: StagePreviewCaptureGate.Ticket?
        let query = Task {
            await completeQuery.wait()
            queryReturned = true
            admitted = gate.begin(after: read)
        }
        let hold = gate.suspend()
        let drained = await hold.drain()
        #expect(drained && !queryReturned && gate.pendingCount == 0)
        #expect(gate.beginRead() == nil && !gate.current(read))
        hold.resume()
        let fresh = try #require(gate.beginRead())
        #expect(gate.current(fresh) && !gate.current(read))
        completeQuery.release()
        await query.value
        #expect(queryReturned && admitted == nil)
        let native = try #require(gate.begin(after: fresh))
        #expect(gate.current(native) && gate.pendingCount == 1)
        gate.finish(native)
    }

    @Test func aCapturePromotedFromAReadStillRequiresItsOriginalNativeStop() async throws {
        let gate = StagePreviewCaptureGate()
        let read = try #require(gate.beginRead())
        let native = try #require(gate.begin(after: read))
        let hold = gate.suspend(), entered = Signal()
        var drained: Bool?, terminal: (@MainActor @Sendable () -> Void)?
        let waiter = Task { entered.release(); drained = await hold.drain() }
        await entered.wait()
        #expect(!gate.current(read) && gate.begin(after: read) == nil && drained == nil)
        gate.finish(native, stopped: false, observeStop: { terminal = $0 })
        #expect(!gate.permitsCapture && drained == nil)
        #expect(terminal != nil)
        terminal?()
        await waiter.value
        #expect(drained == true)
        hold.resume()
        #expect(gate.permitsCapture && !gate.current(read))
    }

    @Test func aConstructionAdmittedBeforeAwaitCannotRegisterOrStartAfterSuspension() async throws {
        let gate = StagePreviewCaptureGate()
        let preparing = try #require(gate.begin())
        let hold = gate.suspend()
        #expect(gate.pendingCount == 1 && !gate.current(preparing))
        #expect(gate.begin() == nil)
        var cancelled = 0, drained: Bool?
        let waiter = Task { drained = await hold.drain() }
        await Task.yield()
        #expect(drained == nil)
        // The constructor returns after the job acquired its hold. Installing
        // the resource callback must revoke it synchronously, without start.
        #expect(!gate.onCancellation(preparing) { cancelled += 1 })
        #expect(cancelled == 1 && drained == nil)
        gate.finish(preparing)
        await waiter.value
        #expect(drained == true && gate.pendingCount == 0)
        #expect(gate.begin() == nil)
        hold.resume()
        let next = try #require(gate.begin())
        #expect(!gate.sameEpoch(as: preparing) && gate.current(next))
        gate.finish(next)
    }

    @Test func inFlightStartAndDelayedStopBothBelongToTheDrain() async throws {
        let gate = StagePreviewCaptureGate()
        let live = try #require(gate.begin())
        let starting = Signal(), completeStart = Signal(), stopping = Signal(), completeStop = Signal()
        var starts = 0, stops = 0, finishedOutput = 0, drained: Bool?
        let lifetime = WindowFrameStream.Lifetime(start: {
            starts += 1; starting.release(); await completeStart.wait()
        }, stop: { attempted in
            #expect(attempted)
            stops += 1; stopping.release(); await completeStop.wait()
            return true
        }, finishOutput: { finishedOutput += 1 })
        let starter = Task { try await lifetime.start() }
        let captureStop = StagePreviewCaptureGate.CaptureStop(stop: { await lifetime.stop() }, finished: {
            gate.finish(live, stopped: $0)
        })
        gate.onCancellation(live) { starter.cancel(); captureStop.request() }
        await starting.wait()
        let hold = gate.suspend()
        let waiter = Task { drained = await hold.drain() }
        await Task.yield()
        #expect(starts == 1 && stops == 0 && drained == nil && gate.pendingCount == 1)
        completeStart.release()
        await stopping.wait()
        #expect(stops == 1 && finishedOutput == 1 && drained == nil && gate.pendingCount == 1)
        completeStop.release()
        await captureStop.wait()
        _ = try? await starter.value
        await waiter.value
        #expect(drained == true)
        #expect(await lifetime.stop())
        #expect(stops == 1 && finishedOutput == 1)
        hold.resume()
    }

    @Test(.timeLimit(.minutes(1))) func cancelledConsumerCannotHoldNativeStopBehindItsDirectoryRead() async throws {
        let gate = StagePreviewCaptureGate()
        let live = try #require(gate.begin())
        let reading = Signal(), finishRead = Signal(), stopping = Signal(), finishStop = Signal()
        var readsReturned = 0, published = 0, stops = 0, finishes = 0
        let lifetime = WindowFrameStream.Lifetime(start: {}, stop: { attempted in
            #expect(attempted)
            stops += 1; stopping.release(); await finishStop.wait()
            return true
        }, finishOutput: {})
        try await lifetime.start()
        let captureStop = StagePreviewCaptureGate.CaptureStop(stop: { await lifetime.stop() }, finished: {
            finishes += 1
            gate.finish(live, stopped: $0)
        })
        let consumer = Task {
            reading.release()
            // A read-only IPC does not become completed when its caller is cancelled.
            await finishRead.wait()
            readsReturned += 1
            if !Task.isCancelled && gate.current(live) { published += 1 }
            await captureStop.wait()
        }
        gate.onCancellation(live) { consumer.cancel(); captureStop.request() }
        await reading.wait()
        let hold = gate.suspend()
        let waiter = Task { await hold.drain() }
        await stopping.wait()
        #expect(readsReturned == 0 && gate.pendingCount == 1 && finishes == 0)
        finishStop.release()
        #expect(await waiter.value)
        #expect(readsReturned == 0 && stops == 1 && finishes == 1 && gate.pendingCount == 0)
        hold.resume()
        let next = try #require(gate.begin())
        finishRead.release()
        await consumer.value
        #expect(readsReturned == 1 && published == 0 && stops == 1 && finishes == 1)
        #expect(gate.current(next) && gate.pendingCount == 1)
        gate.finish(next)
    }

    @Test func independentStopStillRequiresTheOriginalNativeTerminalAfterRejection() async throws {
        let gate = StagePreviewCaptureGate()
        let live = try #require(gate.begin())
        var stops = 0, finishes = 0, terminal: (@MainActor @Sendable () -> Void)?
        let captureStop = StagePreviewCaptureGate.CaptureStop(stop: { stops += 1; return false }, finished: {
            finishes += 1
            gate.finish(live, stopped: $0, observeStop: { terminal = $0 })
        })
        gate.onCancellation(live) { captureStop.request() }
        let hold = gate.suspend()
        await captureStop.wait()
        #expect(stops == 1 && finishes == 1 && gate.pendingCount == 0 && !gate.permitsCapture)
        var drained: Bool?
        let waiting = Signal()
        let waiter = Task { waiting.release(); drained = await hold.drain() }
        await waiting.wait()
        #expect(drained == nil)
        hold.resume()
        #expect(gate.suspended && !gate.permitsCapture)
        terminal?()
        await waiter.value
        #expect(drained == true && gate.permitsCapture)
        await captureStop.wait()
        #expect(stops == 1 && finishes == 1)
    }

    @Test func failedStartStillUsesOneOriginalNativeTeardown() async throws {
        enum Failed: Error { case start }
        var stops = 0
        let lifetime = WindowFrameStream.Lifetime(start: { throw Failed.start }, stop: { attempted in
            #expect(attempted); stops += 1; return false
        }, finishOutput: {})
        do { try await lifetime.start(); Issue.record("The injected native start should fail") }
        catch is Failed {}
        #expect(await lifetime.stop() == false)
        #expect(await lifetime.stop() == false)
        #expect(stops == 1)
    }

    @Test func failedNativeStopNeverBecomesSuccessfulDrainOrNewCaptureAdmission() async throws {
        let gate = StagePreviewCaptureGate()
        let live = try #require(gate.begin())
        let hold = gate.suspend()
        gate.finish(live, stopped: false)
        #expect(await hold.drain() == false)
        #expect(gate.pendingCount == 0)
        hold.resume()
        #expect(!gate.permitsCapture && gate.begin() == nil)
        let next = gate.suspend()
        #expect(await next.drain() == false)
        next.resume()
    }

    @Test func rejectedStopWaitsForItsOriginalNativeTermination() async throws {
        let gate = StagePreviewCaptureGate()
        let live = try #require(gate.begin())
        let hold = gate.suspend(), entered = Signal()
        var terminal: (@MainActor @Sendable () -> Void)?
        var drained: Bool?
        gate.finish(live, stopped: false, observeStop: { terminal = $0 })
        let waiter = Task { entered.release(); drained = await hold.drain() }
        await entered.wait()
        #expect(drained == nil && gate.pendingCount == 0 && !gate.permitsCapture)
        terminal?()
        await waiter.value
        #expect(drained == true && gate.suspended && !gate.permitsCapture)
        hold.resume()
        #expect(gate.permitsCapture && !gate.sameEpoch(as: live))
    }

    @Test func lateNativeTerminationReleasesOnlyItsOriginalCaptureAndResumesOnce() async throws {
        let gate = StagePreviewCaptureGate()
        let first = try #require(gate.begin()), second = try #require(gate.begin())
        let hold = gate.suspend(), entered = Signal(), owner = Signal()
        var one: (@MainActor @Sendable () -> Void)?
        var two: (@MainActor @Sendable () -> Void)?
        var drained: Bool?, resumed = 0
        gate.observeResume(owner: owner) { _ in resumed += 1 }
        gate.finish(first, stopped: false, observeStop: { one = $0 })
        gate.finish(second, stopped: false, observeStop: { two = $0 })
        let waiter = Task { entered.release(); drained = await hold.drain() }
        await entered.wait()
        hold.resume()
        one?()
        one?()
        await Task.yield()
        #expect(drained == nil && gate.suspended && !gate.permitsCapture && resumed == 0)
        two?()
        await waiter.value
        #expect(drained == true && !gate.suspended && gate.permitsCapture && resumed == 1)
        two?()
        #expect(resumed == 1)
        #expect(!gate.sameEpoch(as: first))
        withExtendedLifetime(owner) {}
    }

    @Test func nativeTerminalAfterTimeoutRestoresAdmissionWithoutChangingTheFailedDrain() async throws {
        let gate = StagePreviewCaptureGate(drainTimeout: .milliseconds(10))
        let live = try #require(gate.begin())
        let hold = gate.suspend()
        var terminal: (@MainActor @Sendable () -> Void)?
        gate.finish(live, stopped: false, observeStop: { terminal = $0 })
        let drained = await hold.drain()
        #expect(!drained && !gate.permitsCapture)
        hold.resume()
        #expect(!gate.permitsCapture && gate.begin() == nil)
        terminal?()
        #expect(!drained && gate.permitsCapture && !gate.suspended)
    }

    @Test func anotherStreamsTerminalCannotResolveAnUnobservableStop() async throws {
        let gate = StagePreviewCaptureGate()
        let unknown = try #require(gate.begin()), observable = try #require(gate.begin())
        let hold = gate.suspend()
        var terminal: (@MainActor @Sendable () -> Void)?
        gate.finish(unknown, stopped: false)
        gate.finish(observable, stopped: false, observeStop: { terminal = $0 })
        #expect(await hold.drain() == false)
        hold.resume()
        terminal?()
        #expect(!gate.permitsCapture && gate.begin() == nil)
        let next = gate.suspend()
        #expect(await next.drain() == false)
        next.resume()
    }

    @Test func nestedAndEarlyReleaseCannotReopenAdmissionOverPendingWork() async throws {
        let gate = StagePreviewCaptureGate()
        let live = try #require(gate.begin())
        var cancellations = 0, resumed = 0
        let owner = Signal()
        gate.observeResume(owner: owner) { _ in resumed += 1 }
        gate.onCancellation(live) { cancellations += 1 }
        let first = gate.suspend(), next = gate.suspend()
        first.resume()
        next.resume()
        #expect(cancellations == 1 && gate.suspended && gate.begin() == nil && resumed == 0)
        gate.finish(live)
        #expect(!gate.suspended && gate.permitsCapture && resumed == 1)
        first.resume(); next.resume()
        #expect(resumed == 1)
        withExtendedLifetime(owner) {}
    }

    @Test func allLiveOwnersResumeAfterTheFinalHoldWithoutRetainingSecondaryReaders() {
        let gate = StagePreviewCaptureGate()
        let primary = Signal(), secondary = Signal()
        var transient: Signal? = Signal()
        weak var released = transient
        var primaryResumes = 0, secondaryResumes = 0, releasedResumes = 0
        gate.observeResume(owner: primary) { _ in primaryResumes += 1 }
        gate.observeResume(owner: secondary) { _ in secondaryResumes += 1 }
        if let transient { gate.observeResume(owner: transient) { _ in releasedResumes += 1 } }
        transient = nil
        #expect(released == nil)
        let first = gate.suspend(), second = gate.suspend()
        first.resume()
        #expect(primaryResumes == 0 && secondaryResumes == 0 && releasedResumes == 0)
        second.resume()
        #expect(primaryResumes == 1 && secondaryResumes == 1 && releasedResumes == 0)
        withExtendedLifetime((primary, secondary)) {}
    }

    @Test(.timeLimit(.minutes(1))) func timedOutDrainRejectsTheJobButRetainsAdmissionUntilActualCompletion() async throws {
        let gate = StagePreviewCaptureGate(drainTimeout: .milliseconds(10))
        let live = try #require(gate.begin())
        let hold = gate.suspend()
        #expect(await hold.drain() == false)
        hold.resume()
        #expect(gate.pendingCount == 1 && gate.suspended && gate.begin() == nil)
        gate.finish(live)
        #expect(gate.permitsCapture && !gate.suspended)
    }

    @Test func independentStillReadRemainsOwnedUntilItsNativeCallbackReturns() async throws {
        let gate = StagePreviewCaptureGate()
        let image = try #require(gate.begin()), catalogue = try #require(gate.begin())
        let hold = gate.suspend()
        var drained: Bool?
        let waiter = Task { drained = await hold.drain() }
        gate.finish(catalogue)
        await Task.yield()
        #expect(drained == nil && gate.pendingCount == 1 && !gate.current(image))
        gate.finish(image)
        await waiter.value
        #expect(drained == true)
        hold.resume()
    }
}
