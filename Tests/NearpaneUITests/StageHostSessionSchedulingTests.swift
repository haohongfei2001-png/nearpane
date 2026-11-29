import Dispatch
import Foundation
import NearpaneCore
import os
import Testing
@testable import NearpaneUI

@Suite(.serialized)
@MainActor struct StageHostSessionSchedulingTests {
    /// Only the reader's dedicated GCD thread blocks here. Test tasks wait on
    /// continuations, and every owner releases the native barrier from defer.
    private final class NativeGate: Sendable {
        private struct State: Sendable {
            var calls = 0, finished = 0
            var open = false
        }
        private let state = OSAllocatedUnfairLock(initialState: State())
        private let release = DispatchSemaphore(value: 0)
        private let results: [Bool]
        let starts: AsyncStream<Int>
        private let started: AsyncStream<Int>.Continuation

        init(_ results: [Bool] = [true]) {
            self.results = results
            (starts, started) = AsyncStream<Int>.makeStream()
        }

        func query() -> Bool {
            let entry = state.withLock { value in
                value.calls += 1
                return (value.calls, value.open)
            }
            started.yield(entry.0)
            if !entry.1 { release.wait() }
            state.withLock { $0.finished += 1 }
            return results[min(entry.0 - 1, results.count - 1)]
        }
        var calls: Int { state.withLock { $0.calls } }
        var finished: Int { state.withLock { $0.finished } }
        func releaseNext() { release.signal() }
        func open() {
            state.withLock { $0.open = true }
            release.signal()
        }
    }

    @MainActor private final class Fixture {
        @MainActor private final class AttemptFacts { var rejection: [String: Any]? }
        var contextFailure: String?
        var ordinaryAvailable = true, restoringAvailable = true, releaseInputUnchanged = true
        var result: (allowed: Bool, rejection: [String: Any]?)?
        var returned = false, monitorReads = 0
        var begins = [Bool](), refreshes = [Bool](), suffixes = [Bool](), sessions = [(Bool, Bool)](), ended = [Bool]()
        private var beginWaiters = [(Int, CheckedContinuation<Void, Never>)]()

        func waitForBegins(_ count: Int) async {
            if begins.count >= count { return }
            await withCheckedContinuation { beginWaiters.append((count, $0)) }
        }
        func attempt(restoring: Bool) -> StageHostSessionReader.Attempt {
            let facts = AttemptFacts()
            func available(_ reason: String) -> Bool {
                let result = restoring ? restoringAvailable && releaseInputUnchanged : ordinaryAvailable
                if !result { facts.rejection = ["reason": reason] }
                return result
            }
            return .init(tracing: false, begin: {
                self.begins.append(restoring)
                let ready = self.beginWaiters.filter { self.begins.count >= $0.0 }
                self.beginWaiters.removeAll { self.begins.count >= $0.0 }
                for waiter in ready { waiter.1.resume() }
                return available("availability")
            }, session: { result, elapsed in
                #expect(elapsed == nil)
                self.sessions.append((restoring, result))
                if !result { facts.rejection = ["reason": "session"] }
                return result
            }, revalidateAvailability: {
                self.refreshes.append(restoring)
                return available("availability-after-session")
            }, finish: {
                self.suffixes.append(restoring)
                return true
            }, rejection: { facts.rejection }, ended: { self.ended.append(restoring) })
        }
        func check(_ reader: StageHostSessionReader) async -> (allowed: Bool, rejection: [String: Any]?) {
            await reader.permits(context: { self.contextFailure.map { ["reason": $0] } },
                                 attempt: { self.attempt(restoring: $0) })
        }
    }

    @Test(.timeLimit(.minutes(1))) func aBlockingNativeQueryLeavesTheInputActorResponsive() async {
        let result = OSAllocatedUnfairLock(initialState: (main: true, responsive: false, calls: 0))
        let reader = StageHostSessionReader(query: {
            let main = Thread.isMainThread
            let responsive: Bool
            // A regression onto MainActor must fail immediately without blocking
            // it. Off-main, require a real actor handshake; concurrent source
            // tests delaying that turn are not a native session latency result.
            if !main {
                let signal = DispatchSemaphore(value: 0)
                Task { @MainActor in signal.signal() }
                signal.wait()
                responsive = true
            } else { responsive = false }
            result.withLock { $0 = (main, responsive, $0.calls + 1) }
            return true
        })
        let fixture = Fixture()
        let permitted = await fixture.check(reader)
        let observed = result.withLock { $0 }
        #expect(permitted.allowed)
        #expect(!observed.main)
        #expect(observed.responsive)
        #expect(observed.calls == 1)
        #expect(fixture.begins == [false])
        #expect(fixture.refreshes == [false])
        #expect(fixture.suffixes == [false])
    }

    @Test func aRejectedPrefixDoesNotStartAnySessionQuery() async {
        let native = NativeGate(), fixture = Fixture()
        defer { native.open() }
        fixture.ordinaryAvailable = false; fixture.restoringAvailable = false
        let result = await fixture.check(.init(query: { native.query() }))
        #expect(!result.allowed && native.calls == 0)
        #expect(fixture.begins == [false, true] && fixture.sessions.isEmpty && fixture.refreshes.isEmpty && fixture.suffixes.isEmpty)
    }

    @Test(arguments: [false, true])
    func recoveryAlwaysMakesItsOwnFreshSessionQuery(_ restoreSession: Bool) async throws {
        let native = NativeGate([false, restoreSession]), fixture = Fixture()
        defer { native.open() }
        let task = Task { fixture.result = await fixture.check(.init(query: { native.query() })) }
        var starts = native.starts.makeAsyncIterator()
        let first = try #require(await starts.next())
        #expect(first == 1)
        native.releaseNext()
        let second = try #require(await starts.next())
        #expect(second == 2)
        #expect(fixture.begins == [false, true] && fixture.suffixes.isEmpty && native.finished == 1)
        native.releaseNext()
        await task.value
        let result = try #require(fixture.result)
        #expect(result.allowed == restoreSession && native.calls == 2 && native.finished == 2)
        #expect(fixture.sessions.count == 2 && fixture.refreshes == [false, true])
        #expect(fixture.suffixes == (restoreSession ? [true] : []))
        if !restoreSession {
            #expect((result.rejection?["ordinary"] as? [String: Any])?["reason"] as? String == "session")
            #expect((result.rejection?["restoring"] as? [String: Any])?["reason"] as? String == "session")
        }
    }

    @Test func aRevokedReadContextCannotConsumeTheDelayedSessionResult() async throws {
        let native = NativeGate(), fixture = Fixture()
        defer { native.open() }
        let task = Task { fixture.result = await fixture.check(.init(query: { native.query() })) }
        var starts = native.starts.makeAsyncIterator()
        _ = try #require(await starts.next())
        fixture.contextFailure = "read-context"
        native.releaseNext()
        await task.value
        let result = try #require(fixture.result)
        #expect(!result.allowed && result.rejection?["reason"] as? String == "read-context")
        #expect(native.calls == 1 && native.finished == 1 && fixture.begins == [false])
        #expect(fixture.refreshes.isEmpty && fixture.suffixes.isEmpty)
    }

    @Test(arguments: [false, true])
    func ordinaryAndRestoringAvailabilityAreReadAgainAfterTheNativeWait(_ restoring: Bool) async throws {
        let native = NativeGate(), fixture = Fixture()
        defer { native.open() }
        if restoring { fixture.ordinaryAvailable = false }
        let task = Task { fixture.result = await fixture.check(.init(query: { native.query() })) }
        var starts = native.starts.makeAsyncIterator()
        _ = try #require(await starts.next())
        if restoring { fixture.releaseInputUnchanged = false }
        else { fixture.ordinaryAvailable = false; fixture.restoringAvailable = false }
        native.releaseNext()
        await task.value
        let result = try #require(fixture.result)
        let facts = result.rejection?[restoring ? "restoring" : "ordinary"] as? [String: Any]
        #expect(!result.allowed && facts?["reason"] as? String == "availability-after-session")
        #expect(native.calls == 1 && fixture.refreshes == [restoring] && fixture.suffixes.isEmpty)
    }

    @Test func cancelledPhysicalBatchesDrainEveryAlreadyEnqueuedNativeQuery() async throws {
        let native = NativeGate(), fixture = Fixture()
        let reader = StageHostSessionReader(query: { native.query() })
        defer { native.open() }
        let keys = (0..<4).map { NativeSpaceWindow(pid: 50, birth: 70, number: UInt32(100 + $0)) }
        let batch = Task {
            defer { fixture.returned = true }
            return try await StagePhysicalReadBatch.read(keys) { key in
                let result = await fixture.check(reader)
                guard result.allowed else { throw StageSwitchError.interrupted }
                fixture.monitorReads += 1
                return StageWindowPhysicalObservation(id: .init(pid: key.pid, launch: key.birth, number: key.number, element: UUID()),
                    frame: .init(x: 0, y: 0, width: 500, height: 300), membership: 7, onscreen: true, minimized: false, focus: nil)
            }
        }
        await fixture.waitForBegins(4)
        var starts = native.starts.makeAsyncIterator()
        _ = try #require(await starts.next())
        batch.cancel()
        await Task.yield()
        #expect(!fixture.returned && native.finished == 0 && fixture.monitorReads == 0)
        native.open()
        await #expect(throws: StageSwitchError.interrupted) { try await batch.value }
        #expect(fixture.returned && native.calls == 4 && native.finished == 4 && fixture.monitorReads == 0)
        #expect(fixture.suffixes.isEmpty && fixture.ended.count == 4)
    }

    @Test func concurrentReceiversKeepTheirOwnRejectionFacts() async throws {
        let native = NativeGate(), first = Fixture(), second = Fixture()
        let reader = StageHostSessionReader(query: { native.query() })
        defer { native.open() }
        let a = Task { first.result = await first.check(reader) }, b = Task { second.result = await second.check(reader) }
        await first.waitForBegins(1); await second.waitForBegins(1)
        first.contextFailure = "owner"; second.contextFailure = "bindings"
        native.open()
        await a.value; await b.value
        let left = try #require(first.result), right = try #require(second.result)
        #expect(!left.allowed && left.rejection?["reason"] as? String == "owner")
        #expect(!right.allowed && right.rejection?["reason"] as? String == "bindings")
        #expect(native.calls == 2 && native.finished == 2)
    }
}
