import Foundation
import NearpaneCore
import NearpaneOrdinaryWindowRuntime
import Testing
@testable import NearpaneUI

@MainActor private final class DirectoryBoundaryFeed {
    let fixture = StageHostGroupProjectionTests()
    let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
    var reads = 0, available = true, failNext = false
    var holdNext = false, held: CheckedContinuation<Void, Never>?
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { [weak self] in self?.available == true }, fingerprint: { nil }, navigation: navigation)
    func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        reads += 1
        if holdNext { holdNext = false; await withCheckedContinuation { held = $0 } }
        if failNext { failNext = false; throw ReaderFailure.unavailable }
        return fixture.snapshot([], request: request, accessibility: .available)
    }
    func start(_ scope: StageMetadataReadScope) async throws {
        feed.observeManagement(true)
        try await feed.acquireMetadataReadScope(scope, current: { true })
    }
    func finish(_ scope: StageMetadataReadScope) {
        feed.endMetadataReadScope(scope); feed.observeManagement(false)
        held?.resume(); held = nil
    }
    func sample(_ scope: StageMetadataReadScope) async throws -> DesktopSnapshot {
        let sample = try #require(await feed.readAfterAction(within: scope))
        // The fixture tests identity/reservation changes, not the concurrent
        // suite's MainActor scheduling delay. Pin this sample's boundary age;
        // the age/future cases explicitly replace this clock and still exercise
        // the production 100 ms limit.
        let boundaryNow = try #require(sample.native?.endedUptime) + 0.01
        feed.directoryBoundaryClock = { boundaryNow }
        return sample
    }
}

@MainActor struct StageHostDirectoryBoundaryTests {
    @Test(.timeLimit(.minutes(1)), arguments: [StageMetadataReadScope.Purpose.hide, .focusConfirmation])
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

    @Test(.timeLimit(.minutes(1)), arguments: ["age", "future", "producer", "pending", "failed-producer", "scope", "epoch", "session", "observation", "cancel", "writer"])
    func aBoundaryCannotOutliveItsFreshProducerAndOriginalReservation(_ change: String) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: .show)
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

    @Test(.timeLimit(.minutes(1)), arguments: [StageMetadataReadScope.Purpose.witness, .restoreShow])
    func witnessAndRecoveryScopesAlwaysReadTheirOwnOpening(_ purpose: StageMetadataReadScope.Purpose) async throws {
        let harness = DirectoryBoundaryFeed(), scope = StageMetadataReadScope(purpose: purpose)
        defer { harness.finish(scope) }
        try await harness.start(scope)
        let sample = try await harness.sample(scope)
        #expect(harness.feed.retainClosingDirectory(sample, within: scope) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["same", "input", "lifetime", "receiver", "readOnly", "claim", "lease", "sequence", "scope", "owner", "topology", "snapshot", "state", "home", "metadata"])
    func onlyTheUnchangedWholeWitnessMayConsumeTheBoundary(_ change: String) async throws {
        final class Identity {}
        let receiver = Identity(), lease = Identity(), replacement = Identity()
        let harness = DirectoryBoundaryFeed(), metadata = StageMetadataReadScope(purpose: .hide)
        defer { harness.finish(metadata) }
        try await harness.start(metadata)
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
        var current = state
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
        default: break
        }
        #expect((boundary.take(matching: current, from: harness.feed) == sample) == (change == "same"))
        #expect(boundary.take(matching: state, from: harness.feed) == nil)
    }
}
