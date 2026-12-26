import Foundation
import NearpaneCore
@testable import NearpaneUI
import Testing

@MainActor struct StagePhysicalReadBatchTests {
    @MainActor private final class Gate {
        private(set) var started = [NativeSpaceWindow]()
        private(set) var active = Set<NativeSpaceWindow>()
        private(set) var maximumActive = 0
        private(set) var cancelled = Set<NativeSpaceWindow>()
        var failures = Set<NativeSpaceWindow>()
        var batchReturned = false
        private var pending = [NativeSpaceWindow: CheckedContinuation<Void, Never>]()
        private var startedWaiters = [(Int, CheckedContinuation<Void, Never>)]()
        private var cancelledWaiters = [(Int, CheckedContinuation<Void, Never>)]()

        func observe(_ window: NativeSpaceWindow) async throws -> StageWindowPhysicalObservation {
            started.append(window)
            active.insert(window)
            maximumActive = max(maximumActive, active.count)
            notifyStarted()
            defer { active.remove(window) }
            // Model a native read which cannot return until its IPC completes,
            // even after the enclosing task is cancelled.
            await withTaskCancellationHandler {
                await withCheckedContinuation { pending[window] = $0 }
            } onCancel: {
                Task { @MainActor in
                    self.cancelled.insert(window)
                    self.notifyCancelled()
                }
            }
            if failures.contains(window) { throw StageSwitchError.ownership }
            guard !Task.isCancelled else { throw StageSwitchError.interrupted }
            return .init(id: .init(pid: window.pid, launch: window.birth, number: window.number, element: UUID()),
                         frame: .init(x: Double(window.number), y: 20, width: 500, height: 300),
                         membership: 7, onscreen: true, minimized: false, focus: nil)
        }

        func finish(_ window: NativeSpaceWindow) { pending.removeValue(forKey: window)?.resume() }
        func finishAll() {
            let waiting = pending.values
            pending.removeAll()
            for continuation in waiting { continuation.resume() }
        }
        func waitForStarted(_ count: Int) async {
            if started.count >= count { return }
            await withCheckedContinuation { startedWaiters.append((count, $0)) }
        }
        func waitForCancelled(_ count: Int) async {
            if cancelled.count >= count { return }
            await withCheckedContinuation { cancelledWaiters.append((count, $0)) }
        }
        // A regression to fully serial binding would never reach the second
        // suspended receiver. Bound only the test harness, not native IPC.
        func waitForBindingState(_ ready: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !ready() && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(1))
            }
            try #require(ready())
        }
        private func notifyStarted() {
            let ready = startedWaiters.filter { started.count >= $0.0 }
            startedWaiters.removeAll { started.count >= $0.0 }
            for waiter in ready { waiter.1.resume() }
        }
        private func notifyCancelled() {
            let ready = cancelledWaiters.filter { cancelled.count >= $0.0 }
            cancelledWaiters.removeAll { cancelled.count >= $0.0 }
            for waiter in ready { waiter.1.resume() }
        }
    }

    private func windows(_ count: Int) -> [NativeSpaceWindow] {
        (0..<count).map { .init(pid: 50 + Int32($0), birth: 70, number: 100 + UInt32($0)) }
    }

    @Test func originalBindingsOverlapAcrossAppsAndKeepOrdinarySiblingsAfterExclusion() async throws {
        let apps = windows(2), first = apps[0], other = apps[1], gate = Gate()
        let sibling = NativeSpaceWindow(pid: first.pid, birth: first.birth, number: 102)
        let batch = Task {
            defer { gate.batchReturned = true }
            return try await StagePhysicalReadBatch.bindOriginals([first, sibling, other], prepare: { $0 }) { key, roster -> NativeSpaceWindow? in
                #expect(roster == (key == other ? [other] : [first, sibling]))
                _ = try await gate.observe(key)
                return key == first ? nil : key
            }
        }
        defer { batch.cancel(); gate.finishAll() }
        try await gate.waitForBindingState { gate.started.count >= 2 }
        try #require(gate.active == Set([first, other]))
        gate.finish(first)
        try await gate.waitForBindingState { gate.started.count >= 3 }
        #expect(gate.active == Set([sibling, other]))
        #expect(gate.maximumActive == 2)
        gate.finishAll()
        try await gate.waitForBindingState { gate.batchReturned }
        let bound = try await batch.value
        #expect(bound == [sibling: sibling, other: other])
        #expect(gate.started.count == 3 && gate.active.isEmpty)
    }

    @Test(arguments: [false, true])
    func bindingFailureOrRevocationDrainsOtherAppsAndDoesNotAdmitSiblings(_ cancel: Bool) async throws {
        let apps = windows(2), first = apps[0], other = apps[1], gate = Gate()
        let sibling = NativeSpaceWindow(pid: first.pid, birth: first.birth, number: 102)
        let batch = Task {
            defer { gate.batchReturned = true }
            return try await StagePhysicalReadBatch.bindOriginals([first, sibling, other], prepare: { $0 }) { key, roster -> NativeSpaceWindow? in
                #expect(roster == (key == other ? [other] : [first, sibling]))
                _ = try await gate.observe(key)
                return key
            }
        }
        defer { batch.cancel(); gate.finishAll() }
        try await gate.waitForBindingState { gate.started.count >= 2 }
        try #require(gate.active == Set([first, other]))
        if cancel { batch.cancel() }
        else {
            gate.failures.insert(first)
            gate.finish(first)
        }
        try await gate.waitForBindingState { gate.cancelled.contains(other) }
        #expect(!gate.batchReturned && gate.active.contains(other))
        gate.finishAll()
        try await gate.waitForBindingState { gate.batchReturned }
        await #expect(throws: cancel ? StageSwitchError.interrupted : .ownership) { try await batch.value }
        #expect(gate.batchReturned && gate.active.isEmpty && !gate.started.contains(sibling))
    }

    @Test func independentReadsOverlapWithinTheBoundAndReturnEveryFreshObservation() async throws {
        let keys = windows(7), gate = Gate()
        let batch = Task {
            defer { gate.batchReturned = true }
            return try await StagePhysicalReadBatch.read(keys) { try await gate.observe($0) }
        }
        await gate.waitForStarted(4)
        #expect(gate.started.count == 4 && gate.active.count == 4 && !gate.batchReturned)
        gate.finish(keys[0])
        await gate.waitForStarted(5)
        #expect(gate.maximumActive == 4 && gate.active.count == 4)
        gate.finishAll()
        await gate.waitForStarted(7)
        gate.finishAll()
        let observations = try await batch.value
        #expect(Set(gate.started) == Set(keys) && gate.started.count == keys.count)
        #expect(gate.maximumActive == StagePhysicalReadBatch.maximumConcurrentReads && gate.active.isEmpty && gate.batchReturned)
        #expect(Set(observations.keys) == Set(keys))
        for key in keys {
            let observed = try #require(observations[key])
            #expect(observed.id.pid == key.pid && observed.id.number == key.number && observed.id.launch == key.birth)
            #expect(observed.frame.x == Double(key.number))
        }
    }

    @Test(arguments: [false, true])
    func failureOrCancellationDrainsNativeReadsBeforeReturningAndStopsTheQueue(_ cancel: Bool) async {
        let keys = windows(7), gate = Gate()
        var boundaries = 0
        let batch = Task {
            defer { gate.batchReturned = true }
            return try await StagePhysicalReadBatch.read(keys, boundary: { boundaries += 1 }) { try await gate.observe($0) }
        }
        await gate.waitForStarted(4)
        if cancel { batch.cancel() }
        else {
            gate.failures.insert(keys[0])
            gate.finish(keys[0])
        }
        await gate.waitForCancelled(cancel ? 4 : 3)
        #expect(!gate.batchReturned && gate.started.count == 4)
        #expect(gate.active.count == (cancel ? 4 : 3))
        gate.finishAll()
        await #expect(throws: cancel ? StageSwitchError.interrupted : .ownership) { try await batch.value }
        #expect(gate.batchReturned && gate.active.isEmpty && gate.started.count == 4)
        #expect(boundaries == 1)
    }

    @Test func sharedSessionBoundariesSurroundEveryOriginalPhysicalRead() async throws {
        let keys = windows(3), gate = Gate()
        var boundaries = 0
        let batch = Task {
            try await StagePhysicalReadBatch.read(keys, boundary: {
                boundaries += 1
                #expect(gate.active.isEmpty)
                #expect(gate.started.count == (boundaries == 1 ? 0 : keys.count))
            }) { key in
                #expect(boundaries == 1)
                return try await gate.observe(key)
            }
        }
        await gate.waitForStarted(3)
        #expect(boundaries == 1 && gate.active.count == 3)
        gate.finishAll()
        let observations = try await batch.value
        #expect(boundaries == 2 && Set(observations.keys) == Set(keys))
        #expect(gate.started.count == keys.count && gate.active.isEmpty)
    }

    @Test(arguments: [false, true])
    func aRejectedSessionBoundaryCannotPublishAnyPhysicalSample(_ rejectClosing: Bool) async {
        let keys = windows(3), gate = Gate()
        var boundaries = 0, published = false
        let batch = Task {
            _ = try await StagePhysicalReadBatch.read(keys, boundary: {
                boundaries += 1
                if boundaries == (rejectClosing ? 2 : 1) { throw StageSwitchError.unavailable }
            }) { try await gate.observe($0) }
            published = true
        }
        if rejectClosing {
            await gate.waitForStarted(3)
            gate.finishAll()
        }
        await #expect(throws: StageSwitchError.unavailable) { try await batch.value }
        #expect(!published && gate.active.isEmpty)
        #expect(boundaries == (rejectClosing ? 2 : 1))
        #expect(gate.started.count == (rejectClosing ? 3 : 0))
    }

    @Test func duplicateIdentitiesCannotEnterAnyReceiver() async {
        let keys = [windows(1)[0], windows(1)[0]]
        let gate = Gate()
        await #expect(throws: StageSwitchError.incomplete) {
            try await StagePhysicalReadBatch.read(keys) { try await gate.observe($0) }
        }
        #expect(gate.started.isEmpty)
    }

    @Test func retainedWindowsMayOutnumberTheVisibleDirectoryWithoutANewCapacityLimit() async throws {
        let keys = windows(65), visible = Set(keys.prefix(3))
        var entered = [NativeSpaceWindow](), active = 0, maximumActive = 0
        let observations = try await StagePhysicalReadBatch.read(keys) { window in
            entered.append(window)
            active += 1
            maximumActive = max(maximumActive, active)
            defer { active -= 1 }
            await Task.yield()
            return .init(id: .init(pid: window.pid, launch: window.birth, number: window.number, element: UUID()),
                         frame: .init(x: 20, y: 20, width: 500, height: 300),
                         membership: visible.contains(window) ? 7 : 99,
                         onscreen: visible.contains(window), minimized: false, focus: nil)
        }
        #expect(entered.count == 65 && Set(entered) == Set(keys) && Set(observations.keys) == Set(keys))
        #expect(observations.values.filter(\.onscreen).count == 3)
        #expect(observations.values.filter { !$0.onscreen && $0.membership == 99 }.count == 62)
        #expect(active == 0 && maximumActive <= StagePhysicalReadBatch.maximumConcurrentReads)
    }
}
