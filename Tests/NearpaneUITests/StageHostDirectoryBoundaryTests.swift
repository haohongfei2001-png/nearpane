import Foundation
@testable import NearpaneCore
import NearpaneOrdinaryWindowRuntime
import Testing
@testable import NearpaneUI

@MainActor private final class DirectoryBoundaryFeed {
    let fixture = StageHostGroupProjectionTests()
    let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
    var reads = 0, available = true, failNext = false
    var holdNext = false, held: CheckedContinuation<Void, Never>?
    var scopedRows: [WindowObservation]? = nil, replyScopeChange: String? = nil
    var fullRows = [WindowObservation]()
    private var selectionHolds = [UUID: CheckedContinuation<Void, Never>]()
    private var closed = false
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { [weak self] in self?.available == true }, fingerprint: { nil }, navigation: navigation)
    func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        reads += 1
        if holdNext { holdNext = false; await withCheckedContinuation { held = $0 } }
        if failNext { failNext = false; throw ReaderFailure.unavailable }
        let complete = request.boundWindows == nil ? replyScopeChange != "unexpectedPartial" : replyScopeChange == "full"
        var result = fixture.snapshot(fullRows, complete: complete, request: request, accessibility: .available)
        if let originals = request.boundWindows {
            result.windows = scopedRows ?? fullRows
            result.native?.boundWindows = originals
            result.native?.boundWindowReadComplete = true
            if replyScopeChange == "identity" { result.native?.boundWindows = [.init(pid: 614, birth: 3401, number: 8)] }
            if replyScopeChange == "incomplete" { result.native?.boundWindowReadComplete = false }
        } else if replyScopeChange == "unexpectedPartial" {
            result.native?.boundWindows = [.init(pid: 614, birth: 3400, number: 8)]
            result.native?.boundWindowReadComplete = true
        }
        return result
    }
    @discardableResult func select() throws -> UUID {
        let accepted = navigation.submit(stage: true, needsInitialObservation: true,
            holdsObserverAdmissionUntilCompletion: true) { [self] token in
                guard !closed else { return }
                await withCheckedContinuation { selectionHolds[token] = $0 }
            }
        return try #require(accepted)
    }
    func endSelection() {
        let holds = selectionHolds.values
        selectionHolds.removeAll()
        for hold in holds { hold.resume() }
    }
    func start(_ scope: StageMetadataReadScope, selection: Bool = false) async throws {
        if selection {
            let token = try select()
            while selectionHolds[token] == nil { await Task.yield() }
        }
        feed.observeManagement(true)
        try await feed.acquireMetadataReadScope(scope, current: { true })
    }
    func finish(_ scope: StageMetadataReadScope) {
        feed.endMetadataReadScope(scope); feed.observeManagement(false)
        held?.resume(); held = nil
        closed = true; navigation.setDispatchAvailable(false); endSelection()
    }
    func sample(_ scope: StageMetadataReadScope) async throws -> DesktopSnapshot {
        let sample = try #require(await feed.readAfterAction(within: scope))
        // The fixture tests identity/reservation changes, not the concurrent
        // suite's MainActor scheduling delay. Pin this sample's boundary age;
        // the age/future cases explicitly replace this clock and still exercise
        // the production 100 ms interval after completed confirmation.
        let boundaryNow = try #require(sample.native?.endedUptime) + 0.01
        feed.directoryBoundaryClock = { boundaryNow }
        return sample
    }
}

@MainActor struct StageHostDirectoryBoundaryTests {
    @Test(arguments: ["same", "current", "home", "type", "currentType", "currentUUID", "order", "extra", "display"])
    func aContinuationKeepsTheOriginalManagedDesktopTopology(_ change: String) {
        let display = UUID(), home = UUID(), other = UUID()
        let scopes = [ManagedDisplayScope(id: "scope", displayID: display.uuidString, records: [
            .init(id: "4", isCurrent: true, ordinaryUUID: home),
            .init(id: "5", isCurrent: false, ordinaryUUID: other)])]
        var first: [String: Any] = ["id64": UInt64(4), "type": Int64(0), "uuid": home.uuidString]
        var current = first
        let second: [String: Any] = ["id64": UInt64(5), "type": Int64(0), "uuid": other.uuidString]
        if change == "current" { current = second }
        if change == "home" { first["uuid"] = UUID().uuidString }
        if change == "type" { first["type"] = Int64(4) }
        if change == "currentType" { current["type"] = Int64(4) }
        if change == "currentUUID" { current["uuid"] = UUID().uuidString }
        var spaces = [first, second]
        if change == "order" { spaces.reverse() }
        if change == "extra" { spaces.append(["id64": UInt64(6), "type": Int64(0)]) }
        let rows: [[String: Any]] = [["Display Identifier": change == "display" ? UUID().uuidString : display.uuidString,
                                     "Current Space": current, "Spaces": spaces]]
        #expect(StageWindowEngineWitness.continuationInventoryMatches(rows, scopes: scopes) == (change == "same"))
    }

    @Test(arguments: [StageWindowAction.show, .hide, .focus], [false, true])
    func onlyAVisibilityTerminalReadKeepsTheExistingFrameTolerance(_ action: StageWindowAction, _ settling: Bool) {
        let before = StageWindowState(window: .init(pid: 614, birth: 3400, number: 8), lifetime: UUID(),
            frame: .init(x: 10, y: 20, width: 300, height: 200), visibility: .visible)
        let command = StageWindowCommand(intent: UUID(), group: UUID(), member: UUID(), generation: UUID(),
            scope: .init(display: UUID(), nativeSpace: UUID()), nativeID: 4, action: action,
            before: before, restoring: false, restoreFrame: before.frame)
        var rounded = before.frame; rounded.x += 0.5
        #expect(StageWindowEngineWitness.continuationFrameMatches(rounded, expected: before.frame,
            command: command, settling: settling) == (settling && action != .focus))
        rounded.x += 2
        #expect(!StageWindowEngineWitness.continuationFrameMatches(rounded, expected: before.frame,
            command: command, settling: settling))
    }

    private func fallbackSample() -> StageWindowSample {
        .init(scope: .init(display: UUID(), nativeSpace: UUID()), generation: UUID(), sequence: 1,
            workArea: .init(x: 0, y: 0, width: 800, height: 600), windows: [:], focus: nil, nativeID: 4)
    }

    @Test func repeatedPrivateMissesAvoidRedundantProbesButStillReadEveryDirectory() async throws {
        let window = NativeSpaceWindow(pid: 614, birth: 3400, number: 8)
        let key = StageWindowEngineWitness.BoundOpeningPolicy.Key(
            bindings: [window: .init(lifetime: UUID(), receiver: ObjectIdentifier(DirectoryBoundaryFeed.self), readOnly: false)],
            topology: "ordinary", home: .init(display: UUID().uuidString, record: "4", uuid: UUID()))
        var policy = StageWindowEngineWitness.BoundOpeningPolicy()
        var probes = [Int](), fullReads = [Int](), received = Set<UUID>()
        for request in 1...18 {
            let sample = try await StageWindowEngineWitness.readWithFullDirectoryFallback { opening, _ in
                if opening && !policy.preferFull(for: key) {
                    probes.append(request)
                    if request == 2 {
                        policy.reset()
                        return fallbackSample()
                    }
                    throw StageWindowEngineWitness.BoundDirectoryUnavailable()
                }
                fullReads.append(request)
                let fresh = fallbackSample()
                if !opening { policy.recoveredMiss(for: key) }
                return fresh
            } invalidating: { Issue.record("Every private miss had a successful full read") }
            received.insert(sample.generation)
        }
        // The one private hit breaks the initial miss streak. Later misses
        // suppress two probes at a time, then check for recovery again.
        #expect(probes == [1, 2, 3, 4, 7, 8, 11, 12, 15, 16])
        let expectedFullReads = (1...18).filter { $0 != 2 }
        #expect(fullReads == expectedFullReads)
        #expect(received.count == 18)
    }

    @Test func transientSameOwnerRowsRemainInRequestsWithoutChangingTheBoundOriginals() throws {
        let fixture = StageHostGroupProjectionTests()
        let window = NativeSpaceWindow(pid: 614, birth: 3400, number: 8)
        let original = StageWindowEngineWitness.DirectoryBindingIdentity(
            lifetime: UUID(), receiver: ObjectIdentifier(DirectoryBoundaryFeed.self), readOnly: false)
        var policy = StageWindowEngineWitness.BoundOpeningPolicy()
        var fullReads = [Bool]()
        for number: UInt32 in [100, 103, 106, 109, 112] {
            let snapshot = fixture.snapshot([fixture.window(8), fixture.window(number, rank: 1)])
            let request = try #require(StageWindowEngineWitness.boundDirectoryWindows(
                after: snapshot, retained: [window], required: [window]))
            #expect(request == [window, NativeSpaceWindow(pid: 614, birth: 3400, number: number)])
            let key = StageWindowEngineWitness.BoundOpeningPolicy.Key(bindings: [window: original],
                topology: snapshot.topologyFingerprint, home: .init(display: fixture.display, record: "4", uuid: fixture.space))
            let full = policy.preferFull(for: key)
            fullReads.append(full)
            if !full { policy.recoveredMiss(for: key) }
        }
        #expect(fullReads == [false, false, true, true, false])
    }

    @Test(arguments: ["newBinding", "lifetime", "receiver", "readOnly", "topology", "home", "reset"])
    func openingPreferenceCannotTransferToAnotherOriginalOrOutliveReset(_ change: String) {
        let window = NativeSpaceWindow(pid: 614, birth: 3400, number: 8)
        let sibling = NativeSpaceWindow(pid: 614, birth: 3400, number: 9)
        let home = OrdinaryDesktopIdentity(display: UUID().uuidString, record: "4", uuid: UUID())
        let original = StageWindowEngineWitness.DirectoryBindingIdentity(
            lifetime: UUID(), receiver: ObjectIdentifier(DirectoryBoundaryFeed.self), readOnly: false)
        let key = StageWindowEngineWitness.BoundOpeningPolicy.Key(
            bindings: [window: original], topology: "ordinary", home: home)
        var policy = StageWindowEngineWitness.BoundOpeningPolicy()
        for _ in 0..<2 {
            let preferFull = policy.preferFull(for: key)
            #expect(!preferFull)
            policy.recoveredMiss(for: key)
        }
        var changed = original
        if change == "lifetime" { changed.lifetime = UUID() }
        if change == "receiver" { changed.receiver = ObjectIdentifier(StageWindowEngineWitness.self) }
        if change == "readOnly" { changed.readOnly = true }
        if change == "reset" { policy.reset() }
        var bindings = [window: changed]
        if change == "newBinding" {
            bindings[sibling] = .init(lifetime: UUID(), receiver: ObjectIdentifier(StageWindowEngineWitness.self), readOnly: false)
        }
        let next = StageWindowEngineWitness.BoundOpeningPolicy.Key(
            bindings: bindings, topology: change == "topology" ? "changed" : "ordinary",
            home: change == "home" ? .init(display: home.display, record: home.record, uuid: UUID()) : home)
        let nextUsesFull = policy.preferFull(for: next)
        let originalUsesFull = policy.preferFull(for: key)
        #expect(!nextUsesFull && !originalUsesFull)
    }

    @Test(arguments: [StageMetadataReadScope.Purpose.show, .focusConfirmation])
    func aPrivateMissKeepsWriteConfirmationUntilTheFullReadFinishes(_ purpose: StageMetadataReadScope.Purpose) async throws {
        let original = StageMetadataReadScope(purpose: purpose), sample = fallbackSample()
        var confirmation: StageMetadataReadScope? = original
        var reads = [Bool](), invalidations = 0, now: TimeInterval = 10
        let result = try await StageWindowEngineWitness.readWithFullDirectoryFallback { bound, fallbackMS in
            reads.append(bound)
            #expect(confirmation == original)
            if bound {
                #expect(fallbackMS == 0)
                now += 0.025
                throw StageWindowEngineWitness.BoundDirectoryUnavailable()
            }
            // The full path is still a new read under the original reservation;
            // its duration must also include the failed private attempt.
            #expect(abs(fallbackMS - 25) < 0.0001)
            await Task.yield()
            #expect(confirmation == original)
            return sample
        } invalidating: {
            invalidations += 1; confirmation = nil
        } clock: { now }
        #expect(reads == [true, false] && invalidations == 0 && confirmation == original)
        #expect(result.sequence == sample.sequence && result.generation == sample.generation)
    }

    @Test(arguments: ["privateFailure", "fullFailure", "fullMiss"])
    func aFailedLogicalReadInvalidatesItsConfirmationExactlyOnce(_ failure: String) async {
        var confirmation: StageMetadataReadScope? = .init(purpose: .show)
        var reads = [Bool](), invalidations = 0
        await #expect(throws: (any Error).self) {
            try await StageWindowEngineWitness.readWithFullDirectoryFallback { bound, _ in
                reads.append(bound)
                #expect(confirmation != nil)
                if bound && failure != "privateFailure" || !bound && failure == "fullMiss" {
                    throw StageWindowEngineWitness.BoundDirectoryUnavailable()
                }
                throw StageSwitchError.interrupted
            } invalidating: {
                invalidations += 1; confirmation = nil
            }
        }
        #expect(reads == (failure == "privateFailure" ? [true] : [true, false]))
        #expect(invalidations == 1 && confirmation == nil)
    }

    @Test
    func cancellingAPrivateMissInvalidatesWithoutStartingAnotherRead() async {
        var confirmation: StageMetadataReadScope? = .init(purpose: .focusConfirmation)
        var reads = [Bool](), invalidations = 0
        let task = Task {
            try await StageWindowEngineWitness.readWithFullDirectoryFallback { bound, _ in
                reads.append(bound)
                withUnsafeCurrentTask { $0?.cancel() }
                throw StageWindowEngineWitness.BoundDirectoryUnavailable()
            } invalidating: {
                invalidations += 1; confirmation = nil
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(reads == [true] && invalidations == 1 && confirmation == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func aPrivateBoundReadNeverPublishesOrRetiresOtherAppearances() async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: .witness)
        defer { harness.finish(scope) }
        harness.fullRows = [harness.fixture.window(8), harness.fixture.window(9, rank: 1)]
        harness.scopedRows = [harness.fixture.window(8)] // A held original can be absent from visible rows.
        try await harness.start(scope, selection: true)
        let full = try await harness.sample(scope)
        let key = DesktopWindowKey(pid: 614, birth: 3400, number: 9)
        let appearance = try #require(harness.feed.groupLifetime(of: key)), ui = harness.feed.snapshot
        let originals = [NativeSpaceWindow(pid: 614, birth: 3400, number: 8), .init(pid: 614, birth: 3400, number: 9)]
        let read = try #require(await harness.feed.readBoundWindows(originals, within: scope, current: { true }))
        let partial = read.snapshot
        #expect(partial.revision > full.revision && partial.native?.catalogComplete == false)
        #expect(harness.feed.revision == full.revision && harness.feed.managementSnapshot == full)
        #expect(harness.feed.snapshot == ui && harness.feed.groupLifetime(of: key) == appearance)
        let groupScope = StageGroupScope(display: try #require(UUID(uuidString: harness.fixture.display)),
                                        nativeSpace: harness.fixture.space)
        let held = StageWindowState(window: originals[1], lifetime: appearance, frame: harness.fixture.rect,
                                    visibility: .stageSpace, hiddenSpaceID: 9)
        let observed = StageWindowSample(scope: groupScope, generation: UUID(), sequence: 2,
            workArea: harness.fixture.rect, windows: [originals[1]: held], focus: nil, nativeID: 4)
        let confirmed = harness.feed.confirmGroupLifetimes(previous: nil, current: observed, inventory: partial,
            previousAppearances: [:], enrolled: [originals[1]: appearance])
        #expect(confirmed[key] == appearance)
        #expect(harness.feed.retainClosingDirectory(partial, within: scope) == nil)
        let next = try await harness.sample(scope)
        #expect(next.revision > partial.revision && next.native?.boundWindows == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["initial-show", "focus-hide", "show-focus", "second-post", "second-witness"])
    func aPrivateClosingKeepsTheExistingPrimitiveAndFinalPairReuse(_ route: String) async throws {
        let harness = DirectoryBoundaryFeed()
        let purpose: StageMetadataReadScope.Purpose = route == "initial-show" || route == "second-witness" ? .witness :
            route == "focus-hide" ? .focusConfirmation : route == "show-focus" ? .show : .hide
        let scope = StageMetadataReadScope(purpose: purpose)
        var successor: StageMetadataReadScope?
        defer { if let successor { harness.feed.endMetadataReadScope(successor) }; harness.finish(scope) }
        try await harness.start(scope, selection: true)
        let published = try await harness.sample(scope)
        let read = try #require(await harness.feed.readBoundWindows([.init(pid: 614, birth: 3400, number: 8)],
            within: scope, current: { true }))
        let sample = read.snapshot
        let now = try #require(sample.native?.endedUptime) + 0.01
        harness.feed.directoryBoundaryClock = { now }
        // The old full publication and a partial without its actual receipt
        // cannot be relabelled as this new closing observation.
        #expect(harness.feed.retainClosingDirectory(published, within: scope) == nil)
        #expect(harness.feed.retainClosingDirectory(sample, within: scope) == nil)
        let token = try #require(harness.feed.retainClosingDirectory(sample, within: scope, boundRead: read))
        let consumer: StageMetadataReadScope
        if route == "second-post" || route == "second-witness" { consumer = scope }
        else {
            let next = StageMetadataReadScope(purpose: route == "show-focus" ? .focusPreparation :
                route == "initial-show" ? .show : .hide)
            successor = next; consumer = next
            #expect(harness.feed.endMetadataReadScope(scope, handingOff: token))
            try await harness.feed.acquireMetadataReadScope(next, current: { true })
        }
        let calls = harness.reads
        #expect(harness.feed.hasClosingDirectory(token, within: consumer))
        #expect(harness.feed.consumeClosingDirectory(token, within: consumer) == sample)
        #expect(harness.feed.consumeClosingDirectory(token, within: consumer) == nil)
        #expect(harness.reads == calls && harness.feed.managementSnapshot == published)
        #expect(harness.feed.retainClosingDirectory(sample, within: consumer, boundRead: read) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["age", "native-read", "full-producer", "newChoice", "scope", "mutatedSnapshot"])
    func privateClosingProvenanceCannotBeReplayedOrOutliveItsNativeRequest(_ change: String) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: .show)
        defer { harness.finish(scope) }
        try await harness.start(scope, selection: true)
        let published = try await harness.sample(scope)
        let originals = [NativeSpaceWindow(pid: 614, birth: 3400, number: 8)]
        let read = try #require(await harness.feed.readBoundWindows(originals, within: scope, current: { true }))
        var now = try #require(read.snapshot.native?.endedUptime) + 0.01
        harness.feed.directoryBoundaryClock = { now }
        if change == "mutatedSnapshot" {
            var copied = read.snapshot; copied.native?.boundWindows = [.init(pid: 614, birth: 3400, number: 9)]
            #expect(harness.feed.retainClosingDirectory(copied, within: scope, boundRead: read) == nil)
            #expect(harness.feed.retainClosingDirectory(read.snapshot, within: scope, boundRead: read) == nil)
            return
        }
        let token = try #require(harness.feed.retainClosingDirectory(read.snapshot, within: scope, boundRead: read))
        switch change {
        case "age": now += 0.101
        case "native-read":
            _ = try #require(await harness.feed.readBoundWindows(originals, within: scope, current: { true }))
            #expect(harness.feed.revision == published.revision && harness.feed.managementSnapshot == published)
        case "full-producer": _ = try await harness.sample(scope)
        case "newChoice": _ = try harness.select()
        default: harness.feed.endMetadataReadScope(scope)
        }
        #expect(!harness.feed.hasClosingDirectory(token, within: scope))
        #expect(harness.feed.consumeClosingDirectory(token, within: scope) == nil)
        #expect(harness.feed.retainClosingDirectory(read.snapshot, within: scope, boundRead: read) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["intent", "newChoice", "scope", "epoch", "session", "producer", "cancel"], [false, true])
    func aPrivateReadCannotOutliveItsOwnerJobOrOriginalProducer(_ change: String, _ incomplete: Bool) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: .witness)
        defer { harness.finish(scope) }
        try await harness.start(scope, selection: true)
        _ = try await harness.sample(scope)
        var current = true
        harness.holdNext = true
        if incomplete { harness.replyScopeChange = "incomplete" }
        var incompleteCount = 0
        let action = Task { await harness.feed.readBoundWindows([.init(pid: 614, birth: 3400, number: 8)],
            within: scope, incomplete: { incompleteCount += 1 }, current: { current }) }
        while harness.held == nil { await Task.yield() }
        switch change {
        case "intent": current = false
        case "newChoice": _ = try harness.select()
        case "scope": harness.feed.endMetadataReadScope(scope)
        case "epoch": harness.feed.invalidate()
        case "session": harness.available = false
        case "producer": _ = try await harness.sample(scope)
        default: action.cancel()
        }
        harness.held?.resume(); harness.held = nil
        let result = await action.value
        #expect(result == nil)
        #expect(incompleteCount == 0)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["identity", "incomplete", "full", "unexpectedPartial"])
    func aPartialReplyCannotChangeTheRequestedScopeOrEnterThePublisher(_ change: String) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: .witness)
        defer { harness.finish(scope) }
        try await harness.start(scope, selection: true)
        let full = try await harness.sample(scope)
        harness.replyScopeChange = change
        if change == "unexpectedPartial" {
            let result = await harness.feed.readAfterAction(within: scope)
            #expect(result == nil && harness.feed.managementSnapshot == nil)
        } else {
            var incompleteCount = 0
            let result = await harness.feed.readBoundWindows([.init(pid: 614, birth: 3400, number: 8)],
                within: scope, incomplete: { incompleteCount += 1 }, current: { true })
            #expect(result == nil && harness.feed.managementSnapshot == full)
            #expect(incompleteCount == (change == "incomplete" ? 1 : 0))
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [StageMetadataReadScope.Purpose.hide, .focusConfirmation, .placementConfirmation])
    func oneCompletedClosingDirectoryCanBoundTheNextFreshPhysicalPass(_ purpose: StageMetadataReadScope.Purpose) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: purpose)
        defer { harness.finish(scope) }
        try await harness.start(scope)
        let opening = try await harness.sample(scope)
        let closing = try await harness.sample(scope)
        #expect(closing.revision > opening.revision && harness.reads == 2)
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: scope))
        #expect(harness.feed.consumeClosingDirectory(token, within: scope) == closing)
        #expect(harness.feed.consumeClosingDirectory(token, within: scope) == nil)
        let nextClosing = try await harness.sample(scope)
        #expect(harness.reads == 3 && nextClosing.revision > closing.revision)
        #expect(harness.feed.managementSnapshot == nextClosing)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["age", "future", "producer", "pending", "failed-producer", "scope", "epoch", "session", "observation", "cancel", "writer"],
          [StageMetadataReadScope.Purpose.show, .placementConfirmation])
    func aBoundaryCannotOutliveItsFreshProducerAndOriginalReservation(_ change: String, _ purpose: StageMetadataReadScope.Purpose) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: purpose)
        defer { harness.finish(scope) }
        try await harness.start(scope)
        let sample = try await harness.sample(scope)
        var now = try #require(sample.native?.endedUptime) + 0.01
        harness.feed.directoryBoundaryClock = { now }
        let token = try #require(harness.feed.retainClosingDirectory(sample, within: scope))
        var pending: Task<DesktopSnapshot?, Never>?
        switch change {
        case "age": now += 0.101
        case "future": now -= 1
        case "producer": _ = try await harness.sample(scope)
        case "pending":
            harness.holdNext = true
            pending = Task { await harness.feed.readAfterAction(within: scope) }
            while harness.held == nil { await Task.yield() }
        case "failed-producer":
            harness.failNext = true
            #expect(await harness.feed.readAfterAction(within: scope) == nil)
        case "scope": harness.feed.endMetadataReadScope(scope)
        case "epoch": harness.feed.invalidate()
        case "session": harness.available = false
        case "observation": harness.feed.observeManagement(false)
        case "writer": harness.feed.discardClosingDirectory()
        default: break
        }
        if change == "cancel" {
            let action = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return harness.feed.consumeClosingDirectory(token, within: scope)
            }
            #expect(await action.value == nil)
        } else { #expect(harness.feed.consumeClosingDirectory(token, within: scope) == nil) }
        // Failure consumes the token even if conditions are subsequently restored.
        now = try #require(sample.native?.endedUptime) + 0.01
        #expect(harness.feed.consumeClosingDirectory(token, within: scope) == nil)
        if let pending {
            harness.held?.resume(); harness.held = nil
            _ = await pending.value
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [StageMetadataReadScope.Purpose.witness, .restoreShow, .focusPreparation])
    func idleWitnessRecoveryAndFocusPreparationCannotPublishReusableClosings(_ purpose: StageMetadataReadScope.Purpose) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: purpose)
        defer { harness.finish(scope) }
        try await harness.start(scope)
        let sample = try await harness.sample(scope)
        #expect(harness.feed.retainClosingDirectory(sample, within: scope) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [StageMetadataReadScope.Purpose.hide, .show, .focusPreparation,
        .focusConfirmation, .placementConfirmation, .restoreShow, .witness])
    func aForegroundInitialWitnessSuppliesOnlyTheFirstVisibilityOpening(_ purpose: StageMetadataReadScope.Purpose) async throws {
        let harness = DirectoryBoundaryFeed(), first = StageMetadataReadScope(purpose: .witness)
        let next = StageMetadataReadScope(purpose: purpose)
        defer { harness.feed.endMetadataReadScope(next); harness.finish(first) }
        try await harness.start(first, selection: true)
        let closing = try await harness.sample(first)
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: first))
        #expect(harness.feed.endMetadataReadScope(first, handingOff: token))
        try await harness.feed.acquireMetadataReadScope(next, current: { true })
        let before = harness.reads
        let opening = harness.feed.consumeClosingDirectory(token, within: next)
        #expect((opening == closing) == (purpose == .hide || purpose == .show))
        #expect(harness.reads == before)
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
        let freshClosing = try await harness.sample(next)
        #expect(harness.reads == before + 1 && freshClosing.revision > closing.revision)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["newChoice", "producer", "writer"])
    func anInitialWitnessOfferCannotSurviveAnotherChoiceProducerOrWrite(_ change: String) async throws {
        let harness = DirectoryBoundaryFeed(), first = StageMetadataReadScope(purpose: .witness)
        let next = StageMetadataReadScope(purpose: .show)
        defer { harness.feed.endMetadataReadScope(next); harness.finish(first) }
        try await harness.start(first, selection: true)
        let closing = try await harness.sample(first)
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: first))
        #expect(harness.feed.endMetadataReadScope(first, handingOff: token))
        try await harness.feed.acquireMetadataReadScope(next, current: { true })
        switch change {
        case "newChoice": _ = try harness.select()
        case "producer": _ = try await harness.sample(next)
        case "writer": harness.feed.discardClosingDirectory()
        default: Issue.record("Unexpected initial boundary mutation")
        }
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [StageMetadataReadScope.Purpose.hide, .show, .focusConfirmation],
          [StageMetadataReadScope.Purpose.hide, .show, .focusPreparation])
    func anAdjacentOrdinaryPrimitiveReceivesOnlyOneOpeningAndReadsANewClosing(
        _ firstPurpose: StageMetadataReadScope.Purpose, _ nextPurpose: StageMetadataReadScope.Purpose) async throws {
        let harness = DirectoryBoundaryFeed(), first = StageMetadataReadScope(purpose: firstPurpose)
        let next = StageMetadataReadScope(purpose: nextPurpose)
        defer { harness.feed.endMetadataReadScope(next); harness.finish(first) }
        try await harness.start(first, selection: true)
        let closing = try await harness.sample(first)
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: first))
        #expect(harness.feed.endMetadataReadScope(first, handingOff: token))
        #expect(!harness.feed.hasMetadataReadScope(first))
        try await harness.feed.acquireMetadataReadScope(next, current: { true })
        let before = harness.reads
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == closing)
        #expect(harness.reads == before)
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
        let freshClosing = try await harness.sample(next)
        #expect(harness.reads == before + 1 && freshClosing.revision > closing.revision)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [0.075, 0.15])
    func closingValidationDoesNotConsumeTheAdjacentHandoffInterval(_ validationSeconds: Double) async throws {
        let harness = DirectoryBoundaryFeed(), first = StageMetadataReadScope(purpose: .hide)
        let next = StageMetadataReadScope(purpose: .show)
        defer { harness.feed.endMetadataReadScope(next); harness.finish(first) }
        try await harness.start(first, selection: true)
        let closing = try await harness.sample(first)
        let nativeEnd = try #require(closing.native?.endedUptime)
        var now = nativeEnd + validationSeconds
        harness.feed.directoryBoundaryClock = { now }
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: first))
        #expect(harness.feed.endMetadataReadScope(first, handingOff: token))
        // The real 092 trace crossed nativeEnd + 100 ms after completing its
        // closing validation, while the interval since confirmation was short.
        now += 0.06
        try await harness.feed.acquireMetadataReadScope(next, current: { true })
        let before = harness.reads
        let opening = harness.feed.consumeClosingDirectory(token, within: next)
        #expect(opening == closing && harness.reads == before)
        #expect(opening?.native?.endedUptime == nativeEnd)
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
        let freshClosing = try await harness.sample(next)
        #expect(harness.reads == before + 1 && freshClosing.revision > closing.revision)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["end", "acquire", "consume", "futureConfirmation"])
    func scopeChangesCannotRestartTheSameHundredMillisecondInterval(_ expiry: String) async throws {
        let harness = DirectoryBoundaryFeed(), first = StageMetadataReadScope(purpose: .hide)
        let next = StageMetadataReadScope(purpose: .show)
        defer { harness.feed.endMetadataReadScope(next); harness.finish(first) }
        try await harness.start(first, selection: true)
        let closing = try await harness.sample(first)
        let confirmedAt = try #require(closing.native?.endedUptime) + 0.15
        var now = confirmedAt
        harness.feed.directoryBoundaryClock = { now }
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: first))
        if expiry == "end" { now = confirmedAt + 0.101 }
        #expect(harness.feed.endMetadataReadScope(first, handingOff: token) == (expiry != "end"))
        if expiry == "acquire" { now = confirmedAt + 0.101 }
        try await harness.feed.acquireMetadataReadScope(next, current: { true })
        if expiry == "consume" { now = confirmedAt + 0.101 }
        if expiry == "futureConfirmation" { now = confirmedAt - 0.001 }
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
        now = confirmedAt + 0.01
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aRecentConfirmationCannotRefreshExpiredNativeEvidence(expiredAtConfirmation: Bool) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: .hide)
        defer { harness.finish(scope) }
        try await harness.start(scope)
        let closing = try await harness.sample(scope)
        let nativeEnd = try #require(closing.native?.endedUptime)
        var now = nativeEnd + (expiredAtConfirmation ? 12.1 : 11.95)
        harness.feed.directoryBoundaryClock = { now }
        let token = harness.feed.retainClosingDirectory(closing, within: scope)
        if expiredAtConfirmation { #expect(token == nil); return }
        let retained = try #require(token)
        now += 0.08 // Under 100 ms since confirmation, but past the native lifetime.
        #expect(harness.feed.consumeClosingDirectory(retained, within: scope) == nil)
        #expect(closing.native?.endedUptime == nativeEnd)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["noChoice", "newClick", "noOffer"])
    func closingAReservationDoesNotNormallyPreserveItsDirectory(_ change: String) async throws {
        let harness = DirectoryBoundaryFeed(), first = StageMetadataReadScope(purpose: .hide)
        let next = StageMetadataReadScope(purpose: .show)
        defer { harness.feed.endMetadataReadScope(next); harness.finish(first) }
        try await harness.start(first, selection: change != "noChoice")
        let closing = try await harness.sample(first)
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: first))
        if change == "newClick" { _ = try harness.select() }
        #expect(!harness.feed.endMetadataReadScope(first, handingOff: change == "noOffer" ? nil : token))
        try await harness.feed.acquireMetadataReadScope(next, current: { true })
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["age", "future", "newClick", "jobEnded", "navigationEpoch", "producer",
        "failedProducer", "feedEpoch", "session", "observation", "writer", "witness", "restore", "focus", "placement", "interveningScope", "secondHandoff", "cancel"])
    func aHandoffCannotCrossAnotherActionObservationOrReservation(_ change: String) async throws {
        let harness = DirectoryBoundaryFeed(), first = StageMetadataReadScope(purpose: .hide)
        let purpose: StageMetadataReadScope.Purpose = change == "witness" ? .witness :
            (change == "restore" ? .restoreShow : (change == "focus" ? .focusConfirmation :
                (change == "placement" ? .placementConfirmation : .show)))
        let next = StageMetadataReadScope(purpose: purpose)
        defer { harness.feed.endMetadataReadScope(next); harness.finish(first) }
        try await harness.start(first, selection: true)
        let closing = try await harness.sample(first)
        let token = try #require(harness.feed.retainClosingDirectory(closing, within: first))
        #expect(harness.feed.endMetadataReadScope(first, handingOff: token))
        try await harness.feed.acquireMetadataReadScope(next, current: { true })
        switch change {
        case "age", "future":
            let end = try #require(closing.native?.endedUptime)
            // sample() pins confirmation at nativeEnd + 10 ms.
            harness.feed.directoryBoundaryClock = { end + (change == "age" ? 0.111 : -0.01) }
        case "newClick": _ = try harness.select()
        case "jobEnded":
            harness.endSelection()
            while harness.navigation.activeR4DisplayStamp != nil { await Task.yield() }
        case "navigationEpoch":
            harness.navigation.setDispatchAvailable(false); harness.navigation.setDispatchAvailable(true)
        case "producer": _ = try await harness.sample(next)
        case "failedProducer":
            harness.failNext = true
            #expect(await harness.feed.readAfterAction(within: next) == nil)
        case "feedEpoch": harness.feed.invalidate()
        case "session": harness.available = false
        case "observation": harness.feed.observeManagement(false)
        case "writer": harness.feed.discardClosingDirectory()
        case "interveningScope":
            harness.feed.endMetadataReadScope(next)
            try await harness.feed.acquireMetadataReadScope(next, current: { true })
        case "secondHandoff":
            #expect(!harness.feed.endMetadataReadScope(next, handingOff: token))
            try await harness.feed.acquireMetadataReadScope(next, current: { true })
        default: break
        }
        if change == "cancel" {
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return harness.feed.consumeClosingDirectory(token, within: next)
            }
            #expect(await cancelled.value == nil)
        } else { #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil) }
        #expect(harness.feed.consumeClosingDirectory(token, within: next) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["same", "input", "lifetime", "receiver", "readOnly", "claim", "lease", "sequence", "scope", "owner", "topology", "snapshot", "state", "home", "metadata", "arrivalEpoch", "arrivalWatch", "pendingArrival", "writeRevision"], ["sameScope", "sameWitness", "nextVisibility", "nextFocus", "initialVisibility"])
    func onlyTheUnchangedWholeWitnessMayConsumeTheBoundary(_ change: String, _ handoff: String) async throws {
        let betweenPrimitives = handoff != "sameScope" && handoff != "sameWitness"
        final class Identity {}
        let receiver = Identity(), lease = Identity(), replacement = Identity()
        let harness = DirectoryBoundaryFeed(), metadata = StageMetadataReadScope(purpose:
            handoff == "initialVisibility" || handoff == "sameWitness" ? .witness : .hide)
        var successor: StageMetadataReadScope?
        defer { if let successor { harness.feed.endMetadataReadScope(successor) }; harness.finish(metadata) }
        try await harness.start(metadata, selection: betweenPrimitives || handoff == "sameWitness")
        let sample = try await harness.sample(metadata)
        let token = try #require(harness.feed.retainClosingDirectory(sample, within: metadata))
        let generation = UUID(), window = NativeSpaceWindow(pid: 614, birth: 3400, number: 53), lifetime = UUID()
        let scope = StageGroupScope(display: UUID(uuidString: harness.fixture.display)!, nativeSpace: harness.fixture.space)
        let owner = StageEngineOwner(spacesCandidate: .init(osBuild: "fixture", engineRevision: String(repeating: "1", count: 40),
            hostCDHash: String(repeating: "2", count: 40), hardware: "fixture", topology: "fixture",
            windowClass: "ordinary-standard", sipEnabled: true), generation: generation, evidence: UUID())
        let frame = SurfaceRect(x: 20, y: 30, width: 320, height: 200)
        let state = StageWindowEngineWitness.DirectoryReadState(owner: owner, metadata: metadata, scope: scope,
            sequence: 12, topology: "fixture", snapshot: sample,
            windows: [window: .init(window: window, lifetime: lifetime, frame: frame, visibility: .stageSpace, hiddenSpaceID: 60)],
            bindings: [window: .init(lifetime: lifetime, receiver: ObjectIdentifier(receiver), readOnly: false)],
            claims: [window: .init(backend: .spaces, frame: frame, member: 60)],
            leases: [window: ObjectIdentifier(lease)],
            home: .init(display: harness.fixture.display, record: "4", uuid: harness.fixture.space), input: [1, 2, 3, 4, 5])
        let boundary = StageWindowEngineWitness.ClosingDirectory(token: token, state: state)
        let baseline = StageWindowSample(scope: scope, generation: generation, sequence: state.sequence,
            workArea: frame, windows: state.windows, focus: nil, nativeID: 4)
        #expect(!boundary.canOpenCoordinatedRead(baseline, within: metadata, current: true))
        var current = state
        if betweenPrimitives {
            #expect(boundary.prepareHandoff(matching: state))
            #expect(harness.feed.endMetadataReadScope(metadata, handingOff: token))
            let next = StageMetadataReadScope(purpose: handoff == "nextFocus" ? .focusPreparation : .show)
            successor = next; current.metadata = next
            try await harness.feed.acquireMetadataReadScope(next, current: { true })
            #expect(boundary.receiveHandoff(within: next, matching: current))
            // Visibility and the following FOCUS carry coordinatedOpening.
            // The same baseline may use this handoff; a stale choice or a new
            // physical sample must read its own opening directory instead.
            #expect(boundary.canOpenCoordinatedRead(baseline, within: next, current: true))
            #expect(!boundary.canOpenCoordinatedRead(baseline, within: next, current: false))
            #expect(!boundary.canOpenCoordinatedRead(baseline, within: metadata, current: true))
            let newer = StageWindowSample(scope: scope, generation: generation, sequence: state.sequence + 1,
                workArea: frame, windows: state.windows, focus: nil, nativeID: 4)
            #expect(!boundary.canOpenCoordinatedRead(newer, within: next, current: true))
        }
        switch change {
        case "input": current.input[0] += 1
        case "lifetime": current.bindings[window]?.lifetime = UUID()
        case "receiver": current.bindings[window]?.receiver = ObjectIdentifier(replacement)
        case "readOnly": current.bindings[window]?.readOnly = true
        case "claim": current.claims.removeAll()
        case "lease": current.leases[window] = ObjectIdentifier(replacement)
        case "sequence": current.sequence += 1
        case "scope": current.scope = .init(display: scope.display, nativeSpace: UUID())
        case "owner": current.owner = .init(spacesCandidate: owner.environment, generation: generation, evidence: UUID())
        case "topology": current.topology = "changed"
        case "snapshot": current.snapshot.revision += 1
        case "state": current.windows[window]?.frame.x += 1
        case "home": current.home = .init(display: harness.fixture.display, record: "5", uuid: UUID())
        case "metadata": current.metadata = .init(purpose: .hide)
        case "arrivalEpoch": current.arrivalEpoch += 1
        case "arrivalWatch": current.arrivalWatch = UUID()
        case "pendingArrival": current.pendingArrival = true
        case "writeRevision": current.writeRevision += 1
        default: break
        }
        if betweenPrimitives, change != "same", let successor {
            let rejected = StageWindowEngineWitness.ClosingDirectory(token: token, state: state)
            #expect(rejected.prepareHandoff(matching: state))
            #expect(!rejected.receiveHandoff(within: successor, matching: current))
            var unchanged = state; unchanged.metadata = successor
            #expect(!rejected.receiveHandoff(within: successor, matching: unchanged))
        }
        // A completed read can open the next physical pass in its unchanged
        // reservation. It does not turn into an inherited write/preflight
        // boundary, and every original-state mutation still requires a fresh D1.
        #expect(StageWindowEngineWitness.permitsSameScopeOpening(boundary, state: current) ==
            (!betweenPrimitives && change == "same"))
        #expect((boundary.take(matching: current, from: harness.feed) == sample) == (change == "same"))
        #expect(!boundary.canOpenCoordinatedRead(baseline, within: successor ?? metadata, current: true))
        #expect(boundary.take(matching: state, from: harness.feed) == nil)
    }
    @Test(arguments: ["same", "otherFrame", "otherBirth", "otherNumber", "focus", "hiddenMembership",
                      "hiddenOnscreen", "minimized", "missing", "extra"])
    func anAdjacentVisibilityDirectoryStillRechecksEveryPhysicalOriginal(_ change: String) {
        let focus = NativeSpaceWindow(pid: 610, birth: 3000, number: 11)
        let hidden = NativeSpaceWindow(pid: 611, birth: 3001, number: 12)
        let other = NativeSpaceWindow(pid: 610, birth: 3000, number: 13)
        let frame = SurfaceRect(x: 20, y: 30, width: 320, height: 200)
        let states: [NativeSpaceWindow: StageWindowState] = [
            focus: .init(window: focus, lifetime: UUID(), frame: frame, visibility: .visible),
            hidden: .init(window: hidden, lifetime: UUID(), frame: frame, visibility: .stageSpace, hiddenSpaceID: 60),
            other: .init(window: other, lifetime: UUID(), frame: frame, visibility: .visible)]
        let baseline = StageWindowSample(scope: .init(display: UUID(), nativeSpace: UUID()), generation: UUID(),
            sequence: 17, workArea: .init(width: 1200, height: 900), windows: states, focus: focus, nativeID: 4)
        var observations = [NativeSpaceWindow: StageWindowPhysicalObservation]()
        for (key, state) in states {
            var actualFrame = frame
            if change == "otherFrame", key == other { actualFrame.x += 1 }
            observations[key] = .init(
                id: .init(pid: key.pid, launch: key.birth + (change == "otherBirth" && key == other ? 1 : 0),
                          number: key.number + (change == "otherNumber" && key == other ? 1 : 0), element: state.lifetime),
                frame: actualFrame,
                membership: key == hidden ? (change == "hiddenMembership" ? 61 : 60) : 4,
                onscreen: state.visibility == .visible || (change == "hiddenOnscreen" && key == hidden),
                minimized: change == "minimized" && key == other, focus: change == "focus" ? other : focus)
        }
        if change == "missing" { observations.removeValue(forKey: other) }
        if change == "extra" {
            observations[.init(pid: 612, birth: 3002, number: 14)] = observations[other]
        }
        let confirmed = StageWindowEngineWitness.revalidatedVisibilityMatches(baseline, observations: observations)
        #expect(confirmed == (change == "same"))
        #expect(baseline.sequence == 17)
    }

    @Test(arguments: ["same", "unrelated", "reordered", "missing", "duplicate", "zero", "unavailable", "heldAppeared"])
    func anAdjacentVisibilityDirectoryReadsCurrentOriginalStacking(_ change: String) {
        let focus = NativeSpaceWindow(pid: 610, birth: 3000, number: 11)
        let other = NativeSpaceWindow(pid: 610, birth: 3000, number: 13)
        let hidden = NativeSpaceWindow(pid: 611, birth: 3001, number: 12)
        let frame = SurfaceRect(x: 20, y: 30, width: 320, height: 200)
        let states: [NativeSpaceWindow: StageWindowState] = [
            focus: .init(window: focus, lifetime: UUID(), frame: frame, visibility: .visible),
            other: .init(window: other, lifetime: UUID(), frame: frame, visibility: .visible),
            hidden: .init(window: hidden, lifetime: UUID(), frame: frame, visibility: .stageSpace, hiddenSpaceID: 60)]
        let baseline = StageWindowSample(scope: .init(display: UUID(), nativeSpace: UUID()), generation: UUID(),
            sequence: 17, workArea: .init(width: 1200, height: 900), windows: states, focus: focus,
            nativeID: 4, frontToBack: [other, focus])
        var order: [UInt32]? = [13, 11]
        switch change {
        case "unrelated": order = [90, 13, 95, 11, 100]
        case "reordered": order = [11, 13] // Frame and focused-window identity did not change.
        case "missing": order = [13]
        case "duplicate": order = [13, 11, 13]
        case "zero": order = [13, 0, 11]
        case "unavailable": order = nil
        case "heldAppeared": order = [12, 13, 11]
        default: break
        }
        let confirmed = StageWindowEngineWitness.revalidatedVisibilityOrderMatches(baseline, observedOrder: order)
        #expect(confirmed == (change == "same" || change == "unrelated"))
        #expect(baseline.focus == focus && baseline.frontToBack == [other, focus] && baseline.sequence == 17)
    }

}
