import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct StageHostInitialRosterReadTests {
    private let fixture = StageHostGroupProjectionTests()
    private let session = UUID()
    private let date = Date(timeIntervalSince1970: 1_700_000_000)
    private var scope: StageGroupScope { .init(display: UUID(uuidString: fixture.display)!, nativeSpace: fixture.space) }
    private var authorized: Set<NativeSpaceWindow> {
        Set([53, 55, 56].map { .init(pid: 614, birth: 3400, number: $0) })
    }

    private func window(_ number: UInt32, rank: Int, pid: Int32 = 614, birth: UInt64 = 3400,
                        frame: SurfaceRect? = nil, membership: WindowMembership = .known(recordIDs: ["4"])) -> WindowObservation {
        let rect = frame ?? fixture.rect
        return .init(id: "\(pid)/\(birth)/\(number)", displayID: fixture.display, bounds: rect,
            membership: membership, confidence: .unknown,
            metadata: .init(number: number, pid: pid, launchMicroseconds: birth, element: nil,
                globalFrame: rect, frontToBack: rank, minimized: false, fullScreen: false,
                isOnscreen: true, onActiveDesktop: true, overviewSpaceID: "4", overviewOrdinaryRole: true))
    }

    private func snapshot(complete: Bool, revision: UInt64 = 5, windows: [WindowObservation]? = nil,
                          issues: [String]? = nil, began: Double = 10, ended: Double = 11) -> DesktopSnapshot {
        let rows = windows ?? [window(53, rank: 0), window(55, rank: 1), window(56, rank: 2)]
        var sample = fixture.snapshot(rows, request: .init(session: session, revision: revision,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false), accessibility: .partial)
        sample.sampledFrom = date.addingTimeInterval(began)
        sample.sampledTo = date.addingTimeInterval(ended)
        sample.native = .init(population: .workWindows, accessibility: .partial, spaces: .observed, rows: [],
            windowLimitReached: false, beganUptime: began, endedUptime: ended,
            stageManagerEnabled: false, catalogComplete: complete)
        sample.native?.catalogIssues = issues ?? (complete ? nil : ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=86"])
        return sample
    }

    private func fresh() -> DesktopSnapshot { snapshot(complete: true, revision: 6, began: 13, ended: 14) }

    @Test(arguments: ["same", "sequence", "bindings", "claims", "enrolled", "specialized", "home", "session", "topology", "incomplete"])
    func aPreparedDirectoryRequiresTheSameOrdinaryHomeAndAnUnenrolledWitness(_ change: String) {
        var state = StageWindowEngineWitness.InitialReadState()
        let value = fixture.snapshot([fixture.window(53)], complete: change != "incomplete", accessibility: .partial)
        switch change {
        case "sequence": state.sequence = 1
        case "bindings": state.bindings = 1
        case "claims": state.claims = 1
        case "enrolled": state.enrolled = true
        case "specialized": state.specialized = true
        default: break
        }
        let accepted = StageWindowEngineWitness.acceptsPreparedInitialDirectory(value, display: fixture.display,
            scope: change == "home" ? .init(display: scope.display, nativeSpace: UUID()) : scope,
            session: change == "session" ? UUID() : value.sessionID,
            topology: change == "topology" ? "changed" : value.topologyFingerprint, state: state)
        #expect(accepted == (change == "same"))
    }

    @Test(arguments: ["same", "sequence", "generation", "scope", "home", "workArea", "lifetime",
        "missingBinding", "extraBinding", "reusedPID", "session", "topology", "incomplete"])
    func anOwnedPreparedDirectoryKeepsEveryOriginalBindingAndTheSameHome(_ change: String) throws {
        let value = fixture.snapshot([fixture.window(53)], complete: change != "incomplete", accessibility: .partial)
        let generation = UUID(), visible = NativeSpaceWindow(pid: 614, birth: 3400, number: 53)
        let hidden = NativeSpaceWindow(pid: 614, birth: 3400, number: 55), firstLife = UUID(), secondLife = UUID()
        var lifetimes = [visible: firstLife, hidden: secondLife]
        var area = try #require(value.displays.first?.usable)
        switch change {
        case "workArea": area.width -= 1
        case "lifetime": lifetimes[visible] = UUID()
        case "missingBinding": lifetimes[hidden] = nil
        case "extraBinding": lifetimes[.init(pid: 614, birth: 3400, number: 56)] = UUID()
        case "reusedPID":
            lifetimes[visible] = nil
            lifetimes[.init(pid: visible.pid, birth: visible.birth + 1, number: visible.number)] = firstLife
        default: break
        }
        let baseline = StageWindowSample(
            scope: change == "scope" ? .init(display: scope.display, nativeSpace: UUID()) : scope,
            generation: change == "generation" ? UUID() : generation, sequence: change == "sequence" ? 0 : 7,
            workArea: area, windows: [
                visible: .init(window: visible, lifetime: firstLife, frame: fixture.rect, visibility: .visible),
                hidden: .init(window: hidden, lifetime: secondLife, frame: fixture.rect, visibility: .stageSpace, hiddenSpaceID: 80)
            ], focus: visible, nativeID: change == "home" ? 5 : 4)
        // A held original need not be an ordinary directory row. Its new AX/CG
        // and forward/reverse membership reads still belong to the Witness.
        let accepted = StageWindowEngineWitness.acceptsPreparedOwnedDirectory(value, display: fixture.display,
            scope: scope, session: change == "session" ? UUID() : value.sessionID,
            topology: change == "topology" ? "changed" : value.topologyFingerprint,
            generation: generation, baseline: baseline, lifetimes: lifetimes)
        #expect(accepted == (change == "same"))
    }

    private func opening(_ first: DesktopSnapshot,
                         state: @MainActor () -> StageWindowEngineWitness.InitialReadState = { .init() },
                         current: @MainActor () -> Bool = { true },
                         read: @MainActor () async -> DesktopSnapshot?) async throws -> DesktopSnapshot {
        var tick = 0
        let instants = [11.5, 12.0, 15.0]
        return try await StageWindowEngineWitness.initialOpeningDirectory(first, display: fixture.display, scope: scope,
            session: session, topology: "fixture", authorized: authorized, state: state, current: current, read: read,
            clock: {
                let now = instants[min(tick, instants.count - 1)]
                tick += 1
                return (date.addingTimeInterval(now), now)
            })
    }

    @Test func oneRosterChangeUsesOnlyTheLaterCompleteDirectoryWithoutRepairingTheFailedOne() async throws {
        let first = snapshot(complete: false)
        let later = snapshot(complete: true, revision: 6,
            windows: [window(53, rank: 0), window(55, rank: 1), window(56, rank: 2), window(86, rank: 3)], began: 13, ended: 14)
        var reads = 0
        let result = try await opening(first) { reads += 1; return later }
        #expect(reads == 1 && result == later)
        #expect(first.native?.catalogComplete == false && first.windows.count == 3)
        #expect(result.windows.count == 4 && result.revision > first.revision)
        #expect(result.sampledFrom > date.addingTimeInterval(12) && result.native!.beganUptime > 12)
    }

    @Test func aSecondIncompleteDirectoryFailsAfterExactlyOneFreshRead() async {
        var reads = 0
        await #expect(throws: StageSwitchError.incomplete) {
            try await opening(snapshot(complete: false)) {
                reads += 1
                return snapshot(complete: false, revision: 6, began: 13, ended: 14)
            }
        }
        #expect(reads == 1)
    }

    @Test(arguments: ["sequence", "bindings", "claims", "enrolled", "specialized"])
    func anExistingOrSpecializedWitnessNeverRetries(_ change: String) async throws {
        var state = StageWindowEngineWitness.InitialReadState()
        switch change {
        case "sequence": state.sequence = 1
        case "bindings": state.bindings = 1
        case "claims": state.claims = 1
        case "enrolled": state.enrolled = true
        default: state.specialized = true
        }
        let first = snapshot(complete: false)
        var reads = 0
        let result = try await opening(first, state: { state }) { reads += 1; return fresh() }
        #expect(result == first && reads == 0)
    }

    @Test(arguments: [[], ["windowIdentityOrBounds:pid=614,window=86"],
        ["windowRosterChanged", "backgroundRosterIncomplete"], ["windowRosterChanged", "nativeInventoryUnavailable"],
        ["windowRosterChanged", "membershipDisplayMismatch:pid=614,window=86"],
        ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=53"],
        ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=86,extra=1"],
        ["windowRosterChanged", "windowIdentityOrBounds:pid=0,window=86"],
        ["windowRosterChanged", "windowRosterChanged"],
        ["windowRosterChanged"] + Array(repeating: "windowIdentityOrBounds:pid=614,window=86", count: 31)])
    func otherOrPotentiallyTruncatedIssuesCannotAuthorizeARetry(_ issues: [String]) async throws {
        let first = snapshot(complete: false, issues: issues)
        var reads = 0
        let result = try await opening(first) { reads += 1; return fresh() }
        #expect(result == first && reads == 0)
    }

    @Test(arguments: ["session", "topology", "space", "stale", "permission", "complete"])
    func aLostInitialContextCannotRequestAnotherDirectory(_ change: String) async throws {
        var first = snapshot(complete: change == "complete")
        switch change {
        case "session": first.sessionID = UUID()
        case "topology": first.topologyFingerprint = "changed"
        case "space": first.scopes = [.init(id: "scope", displayID: fixture.display,
            records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
        case "stale": first.freshness = .stale
        default: break
        }
        var reads = 0
        if change == "permission" {
            await #expect(throws: StageSwitchError.interrupted) {
                try await opening(first, current: { false }) { reads += 1; return fresh() }
            }
        } else {
            let result = try await opening(first) { reads += 1; return fresh() }
            #expect(result == first)
        }
        #expect(reads == 0)
    }

    @Test(arguments: ["session", "topology", "scope", "display", "identity", "targetFrame", "membership",
                      "missingAuthorized", "sameRevision", "wallBefore", "wallEqual", "nativeBefore", "nativeEqual"])
    func aFreshResponseCannotChangeIdentityScopeTargetOrTheSamplingBoundary(_ change: String) async {
        var later = fresh()
        switch change {
        case "session": later.sessionID = UUID()
        case "topology": later.topologyFingerprint = "changed"
        case "scope": later.scopes = [.init(id: "scope", displayID: fixture.display,
            records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
        case "display": later.displays[0].usable = .init(width: 800, height: 700)
        case "identity": later.windows[0] = window(53, rank: 0, birth: 3401)
        case "targetFrame": later.windows[0] = window(53, rank: 0, frame: .init(x: 25, y: 32, width: 320, height: 200))
        case "membership": later.windows[0] = window(53, rank: 0, membership: .unknown)
        case "missingAuthorized": later.windows.removeFirst()
        case "sameRevision": later.revision = 5
        case "wallBefore": later.sampledFrom = date.addingTimeInterval(11.9)
        case "wallEqual": later.sampledFrom = date.addingTimeInterval(12)
        default:
            later.native = .init(population: .workWindows, accessibility: .partial, spaces: .observed, rows: [],
                windowLimitReached: false, beganUptime: change == "nativeBefore" ? 11.9 : 12, endedUptime: 14,
                stageManagerEnabled: false, catalogComplete: true)
        }
        var reads = 0
        await #expect(throws: StageSwitchError.self) {
            try await opening(snapshot(complete: false)) { reads += 1; return later }
        }
        #expect(reads == 1)
    }

    @Test(arguments: ["intent", "sequence", "bindings", "claims", "enrolled", "specialized", "cancelled"])
    func theOriginalSelectionAndUnenrolledStateMustSurviveTheAwait(_ change: String) async {
        var state = StageWindowEngineWitness.InitialReadState(), current = true, reads = 0
        let job = Task {
            try await opening(snapshot(complete: false), state: { state }, current: { current }) {
                reads += 1
                switch change {
                case "sequence": state.sequence = 1
                case "bindings": state.bindings = 1
                case "claims": state.claims = 1
                case "enrolled": state.enrolled = true
                case "specialized": state.specialized = true
                case "cancelled": withUnsafeCurrentTask { $0?.cancel() }
                default: current = false
                }
                return fresh()
            }
        }
        await #expect(throws: StageSwitchError.interrupted) { try await job.value }
        #expect(reads == 1)
    }
}

/// Each suspension is released by an observed request/publication, never a sleep.
@MainActor private final class InitialDirectoryLatch {
    private let signal = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var opened = false
    func wait() async {
        guard !opened else { return }
        var values = signal.stream.makeAsyncIterator()
        _ = await values.next()
    }
    func open() { opened = true; signal.continuation.yield(()); signal.continuation.finish() }
}

@MainActor private final class InitialDirectoryRace {
    let fixture = StageHostGroupProjectionTests()
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var replies = [UInt64: AsyncStream<DesktopSnapshot>.Continuation]()
    private var requests = [UInt64: DesktopReadRequest]()
    private var actions = [Task<DesktopSnapshot?, Never>]()
    private var latches = [InitialDirectoryLatch]()
    private var closed = false
    var baseline: DesktopSnapshot?
    private var authorizedLifetimes = [DesktopWindowKey: UUID]()
    var current = true
    var state = StageWindowEngineWitness.InitialReadState()
    var eligibilityChecks = 0
    var duringEligibility: (() -> Void)?
    var joined = Set<UInt64>(), publishing = Set<UInt64>(), finishedPublishing = Set<UInt64>()
    var published = [UInt64]()
    var publicationHolds = [UInt64: InitialDirectoryLatch]()
    var metadataWaits = [String]()
    var requestCount: Int { requests.count }
    var hasUnansweredRequest: Bool { !replies.isEmpty }
    var first: DesktopSnapshot?, firstReturned = false, actionFinished = false
    var retries = 0
    var boundaries = [(revision: UInt64, date: Date)]()
    var failure: Error?
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { true }, fingerprint: { nil })

    var scope: StageGroupScope { .init(display: UUID(uuidString: fixture.display)!, nativeSpace: fixture.space) }
    var authorized: Set<NativeSpaceWindow> {
        Set([UInt32(53), 55, 56].map { .init(pid: 614, birth: 3400, number: $0) })
    }
    func key(_ number: UInt32) -> DesktopWindowKey { .init(pid: 614, birth: 3400, number: number) }
    func signal() { changes.continuation.yield(()) }
    func latch() -> InitialDirectoryLatch {
        let result = InitialDirectoryLatch(); latches.append(result); return result
    }
    func until(_ predicate: () -> Bool) async throws {
        var events = changes.stream.makeAsyncIterator()
        while !predicate() {
            guard await events.next() != nil else { throw ReaderFailure.unavailable }
        }
    }
    private func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        guard !closed else { throw ReaderFailure.unavailable }
        let response = AsyncStream<DesktopSnapshot>.makeStream()
        requests[request.revision] = request; replies[request.revision] = response.continuation
        signal()
        var values = response.stream.makeAsyncIterator()
        guard let value = await values.next() else { throw ReaderFailure.unavailable }
        return value
    }
    func nextRequest(after revision: UInt64) async throws -> DesktopReadRequest {
        try await until { replies.keys.contains { $0 > revision } }
        return try #require(replies.keys.filter { $0 > revision }.min().flatMap { requests[$0] })
    }
    func freshRequest(boundary index: Int) async throws -> DesktopReadRequest {
        try await until { boundaries.count > index }
        let boundary = boundaries[index]
        while true {
            let request = try await nextRequest(after: 0)
            if request.revision > boundary.revision { return request }
            // A periodic observation may already be queued on a loaded runner.
            // Explicitly drain it at the wall-clock boundary, which cannot
            // satisfy the action's strictly-later reuse rule, preserving its rows.
            var prior = sample(request, complete: true)
            prior.sampledFrom = boundary.date
            deliver(prior)
        }
    }
    func pump(until done: () -> Bool) async throws {
        while !done() {
            try await until { done() || !replies.isEmpty }
            if !done(), let revision = replies.keys.min(), let request = requests[revision] {
                answer(request, complete: true)
            }
        }
    }
    func acquire(_ metadata: StageMetadataReadScope) async throws {
        var done = false
        let task = Task {
            defer { done = true; signal() }
            try await feed.acquireMetadataReadScope(metadata, current: { true })
        }
        defer { task.cancel() }
        try await pump { done }
        try await task.value
    }
    func sample(_ request: DesktopReadRequest, complete: Bool, numbers: [UInt32]? = nil,
                issues: [String]? = nil) -> DesktopSnapshot {
        // 90 is an existing bystander; 88 appears only in the failed inventory.
        // An accidental producer-side mutation is visible even before publication.
        let numbers = numbers ?? (complete ? [53, 55, 56, 90] : [53, 55, 56, 88])
        let windows = numbers.enumerated().map { rank, number in
            var window = fixture.window(number, rank: rank)
            window.metadata?.minimized = false; window.metadata?.fullScreen = false
            window.metadata?.overviewOrdinaryRole = true
            return window
        }
        var sample = fixture.snapshot(windows, complete: complete, request: request, accessibility: .partial)
        sample.native?.catalogIssues = issues ?? (complete ? nil : ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=86"])
        return sample
    }
    func deliver(_ sample: DesktopSnapshot) {
        let reply = replies.removeValue(forKey: sample.revision)
        reply?.yield(sample); reply?.finish()
    }
    @discardableResult
    func answer(_ request: DesktopReadRequest, complete: Bool, numbers: [UInt32]? = nil,
                issues: [String]? = nil) -> DesktopSnapshot {
        let sample = self.sample(request, complete: complete, numbers: numbers, issues: issues)
        deliver(sample)
        return sample
    }
    func start() async throws {
        feed.didSample = { [weak self] in
            guard let self else { return }
            if let revision = feed.snapshot?.revision { published.append(revision) }
            signal()
        }
        feed.didBeginAfterActionRead = { [weak self] date, _ in
            guard let self else { return }
            boundaries.append((feed.revision, date)); signal()
        }
        feed.didJoinPendingRead = { [weak self] revision in self?.joined.insert(revision); self?.signal() }
        feed.didWaitForMetadataRead = { [weak self] reason in self?.metadataWaits.append(reason); self?.signal() }
        feed.beforePublishingRead = { [weak self] revision in
            guard let self, let revision else { return }
            publishing.insert(revision); signal()
            if let hold = publicationHolds[revision] { await hold.wait() }
        }
        feed.didFinishPublishingRead = { [weak self] revision in
            if let revision { self?.finishedPublishing.insert(revision) }
            self?.signal()
        }
        feed.observe(true)
        let seed = try await nextRequest(after: 0)
        answer(seed, complete: true)
        try await until { published.contains(seed.revision) }
        baseline = try #require(feed.snapshot)
        for window in authorized {
            let key = self.key(window.number)
            authorizedLifetimes[key] = try #require(feed.groupLifetime(of: key))
        }
    }
    private var selectionCurrent: Bool {
        current && authorizedLifetimes.allSatisfy { feed.groupLifetime(of: $0.key) == $0.value }
    }
    func staging() -> CurrentDesktopWindows.InitialDirectoryStaging {
        .init { [weak self] sample in
            guard let self, let baseline, selectionCurrent,
                  StageWindowEngineWitness.initialOpeningCandidate(sample, display: fixture.display, scope: scope,
                    session: baseline.sessionID, topology: baseline.topologyFingerprint, authorized: authorized,
                    state: state, clock: { (.now, ProcessInfo.processInfo.systemUptime) }) != nil else { return false }
            eligibilityChecks += 1
            duringEligibility?()
            return true
        }
    }
    func action(_ token: CurrentDesktopWindows.InitialDirectoryStaging, retry: Bool = false,
                afterFirst: InitialDirectoryLatch? = nil) -> Task<DesktopSnapshot?, Never> {
        first = nil; firstReturned = false; actionFinished = false; failure = nil
        let action = Task {
            let cancellation = token.cancellation
            let read = await withTaskCancellationHandler {
                await feed.readAfterAction(staging: token)
            } onCancel: { cancellation.cancel() }
            first = read; firstReturned = true; signal()
            if let afterFirst { await afterFirst.wait() }
            var result = read
            if retry, let read, let baseline {
                do {
                    result = try await StageWindowEngineWitness.initialOpeningDirectory(read, display: fixture.display,
                        scope: scope, session: baseline.sessionID, topology: baseline.topologyFingerprint,
                        authorized: authorized, state: { self.state }, current: { self.selectionCurrent },
                        read: { await self.feed.readAfterAction() }, retrying: { self.retries += 1 })
                } catch { failure = error; result = nil }
            }
            actionFinished = true; signal()
            return result
        }
        actions.append(action)
        return action
    }
    func close() {
        closed = true; duringEligibility = nil
        feed.beforeFreshAfterActionRead = nil
        feed.didWaitForMetadataRead = nil
        for action in actions { action.cancel() }
        for latch in latches { latch.open() }
        for reply in replies.values { reply.finish() }
        feed.observe(false)
        changes.continuation.finish()
    }
}

@MainActor struct StageHostHeldDirectoryStagingTests {
    private func staging(_ race: InitialDirectoryRace, within metadata: StageMetadataReadScope) throws -> CurrentDesktopWindows.InitialDirectoryStaging {
        let baseline = try #require(race.baseline)
        let states = try Dictionary(uniqueKeysWithValues: baseline.windows.map { row in
            let meta = try #require(row.metadata), birth = try #require(meta.launchMicroseconds)
            let key = NativeSpaceWindow(pid: meta.pid, birth: birth, number: meta.number)
            let lifetime = try #require(race.feed.lifetime(of: race.key(meta.number)))
            return (key, StageWindowState(window: key, lifetime: lifetime, frame: meta.globalFrame, visibility: .visible))
        })
        return .heldPreparation { sample in
            race.current && race.feed.hasMetadataReadScope(metadata) &&
                StageWindowEngineWitness.heldOpeningCandidate(sample, display: race.fixture.display, scope: race.scope,
                    session: baseline.sessionID, topology: baseline.topologyFingerprint, nativeID: 4,
                    retained: Set(states.keys), authorized: race.authorized, expected: states,
                    clock: { (.now, ProcessInfo.processInfo.systemUptime) }) != nil
        }
    }
    private func sample(_ race: InitialDirectoryRace, request: DesktopReadRequest, complete: Bool,
                        extra: UInt32) -> DesktopSnapshot {
        var result = race.sample(request, complete: complete, numbers: [53, 55, 56, 90, extra],
                                 issues: complete ? [] : ["windowRosterChanged"])
        let extraIndex = result.windows.count - 1
        result.windows[extraIndex].metadata?.overviewOrdinaryRole = false
        return result
    }

    @Test(.timeLimit(.minutes(1)))
    func aHeldFailureStaysUnpublishedWhileItsExactScopeReadsFreshAndTheObserverWaits() async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start(); try await race.acquire(metadata)
        let token = try staging(race, within: metadata)
        let baseline = try #require(race.feed.snapshot), directory = race.feed.groups.directory
        let bystander = try #require(race.feed.lifetime(of: race.key(90)))
        let firstRead = Task { await race.feed.readAfterAction(staging: token, within: metadata) }
        defer { firstRead.cancel() }
        let first = try await race.freshRequest(boundary: 0)
        race.feed.changed()
        try await race.until { race.metadataWaits.contains("observer") }
        let failed = sample(race, request: first, complete: false, extra: 88)
        race.deliver(failed)
        #expect(await firstRead.value == failed && token.stagedRevision == first.revision)
        #expect(race.feed.snapshot == baseline && race.feed.groups.directory == directory)
        #expect(race.feed.lifetime(of: race.key(90)) == bystander && race.feed.lifetime(of: race.key(88)) == nil)

        let nextRead = Task { await race.feed.readAfterAction(within: metadata) }
        defer { nextRead.cancel() }
        let next = try await race.freshRequest(boundary: 1)
        let fresh = sample(race, request: next, complete: true, extra: 99)
        race.deliver(fresh)
        #expect(await nextRead.value == fresh)
        let freshAppearance = try #require(race.feed.lifetime(of: race.key(99)))
        #expect(race.feed.lifetime(of: race.key(88)) == nil && !race.published.contains(first.revision))
        race.feed.endMetadataReadScope(metadata)
        let observer = try await race.nextRequest(after: next.revision)
        race.deliver(sample(race, request: observer, complete: true, extra: 99))
        try await race.until { race.published.contains(observer.revision) }
        #expect(!race.published.contains(first.revision) && race.feed.snapshot?.revision == observer.revision)
        #expect(race.feed.lifetime(of: race.key(99)) == freshAppearance)
        #expect(race.feed.lifetime(of: race.key(90)) == bystander)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["current", "metadata", "epoch", "cancel"])
    func aLostHeldPreparationCannotStageItsLaterFailure(_ invalidation: String) async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start(); try await race.acquire(metadata)
        let token = try staging(race, within: metadata), cancellation = token.cancellation
        let action = Task {
            await withTaskCancellationHandler {
                await race.feed.readAfterAction(staging: token, within: metadata)
            } onCancel: { cancellation.cancel() }
        }
        defer { action.cancel() }
        let request = try await race.freshRequest(boundary: 0)
        switch invalidation {
        case "current": race.current = false
        case "metadata": race.feed.endMetadataReadScope(metadata)
        case "epoch": race.feed.observe(false)
        default: action.cancel()
        }
        race.deliver(sample(race, request: request, complete: false, extra: 88))
        _ = await action.value
        #expect(token.stagedRevision == nil)
    }
}

@MainActor struct StageHostMetadataReadSchedulingTests {
    @Test(.timeLimit(.minutes(1)))
    func ordinaryReadersWaitOutsidePendingWhileTheExactScopeReadsTwice() async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start()
        try await race.acquire(metadata)
        let before = race.requestCount
        var plainDone = false, actionDone = false
        let plain = Task { let result = await race.feed.readNow(); plainDone = true; race.signal(); return result }
        defer { plain.cancel() }
        try await race.until { race.metadataWaits.contains("reader") }
        let action = Task { let result = await race.feed.readAfterAction(); actionDone = true; race.signal(); return result }
        defer { action.cancel() }
        try await race.until { race.metadataWaits.contains("after-action") }
        race.feed.changed()
        try await race.until { race.metadataWaits.contains("observer") }
        #expect(race.requestCount == before && !race.hasUnansweredRequest && !plainDone && !actionDone)
        #expect(await race.feed.readAfterAction(within: StageMetadataReadScope()) == nil)

        for boundary in 0..<2 {
            let owner = Task { await race.feed.readAfterAction(within: metadata) }
            defer { owner.cancel() }
            let request = try await race.freshRequest(boundary: boundary)
            let sample = race.answer(request, complete: true)
            #expect(await owner.value == sample)
            #expect(race.feed.hasMetadataReadScope(metadata) && !plainDone && !actionDone)
        }
        #expect(race.requestCount == before + 2)
        race.feed.endMetadataReadScope(metadata)
        try await race.pump { plainDone && actionDone }
        let plainResult = await plain.value, actionResult = await action.value
        #expect(plainResult != nil && actionResult != nil)
        #expect(!race.feed.hasMetadataReadScope(metadata))
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func anAdmittedProducerAndItsLatePublisherDrainWithoutDroppingTheOutcome(incomplete: Bool) async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope(), hold = InitialDirectoryLatch()
        defer { hold.open(); race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start()
        let seed = try #require(race.baseline)
        race.feed.changed()
        let request = try await race.nextRequest(after: seed.revision)
        race.publicationHolds[request.revision] = hold
        var acquired = false
        let acquire = Task {
            try await race.feed.acquireMetadataReadScope(metadata, current: { race.feed.snapshot?.native?.catalogComplete == true })
            acquired = true; race.signal()
        }
        defer { acquire.cancel() }
        try await race.until { race.metadataWaits.contains("drain") }
        let sample = race.answer(request, complete: !incomplete,
            numbers: incomplete ? [53, 55, 56, 88] : [53, 55, 56, 90, 99])
        try await race.until { race.publishing.contains(request.revision) }
        // The producer has really updated lifetime/group state, but the old
        // event-loop result must also be published before acquisition finishes.
        #expect(race.feed.lifetime(of: race.key(incomplete ? 88 : 99)) != nil)
        #expect(!acquired && !race.feed.hasMetadataReadScope(metadata))
        hold.open()
        if incomplete {
            await #expect(throws: StageSwitchError.interrupted) { try await acquire.value }
        } else { try await acquire.value }
        #expect(acquired == !incomplete)
        #expect(race.finishedPublishing.contains(request.revision) && race.feed.snapshot == sample)
        #expect(race.published.contains(request.revision))
        #expect(race.feed.snapshot?.native?.catalogComplete == !incomplete)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["cancel", "epoch", "current"])
    func interruptedDrainReopensAdmissionAndCannotGrantTheOldScope(_ change: String) async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope(), hold = InitialDirectoryLatch()
        defer { hold.open(); race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start()
        let seed = try #require(race.baseline)
        race.feed.changed()
        let request = try await race.nextRequest(after: seed.revision)
        race.publicationHolds[request.revision] = hold
        var current = true
        let acquire = Task { try await race.feed.acquireMetadataReadScope(metadata, current: { current }) }
        defer { acquire.cancel() }
        try await race.until { race.metadataWaits.contains("drain") }
        race.answer(request, complete: true)
        try await race.until { race.publishing.contains(request.revision) }
        switch change {
        case "cancel": acquire.cancel()
        case "epoch": race.feed.invalidate(reason: "test-metadata-epoch")
        default: current = false; race.feed.endMetadataReadScope(metadata)
        }
        hold.open()
        await #expect(throws: StageSwitchError.interrupted) { try await acquire.value }
        #expect(!race.feed.hasMetadataReadScope(metadata))
        #expect(await race.feed.readAfterAction(within: metadata) == nil)
        // A new independent scope proves the previous gate/waiter was released.
        let next = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(next) }
        try await race.acquire(next)
        #expect(race.feed.hasMetadataReadScope(next))
    }

    @Test(.timeLimit(.minutes(1)))
    func endingAScopeCannotReturnItsLateProducerThroughAnUnchangedEpoch() async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start()
        try await race.acquire(metadata)
        let original = try #require(race.feed.snapshot)
        let read = Task { await race.feed.readAfterAction(within: metadata) }
        defer { read.cancel() }
        let request = try await race.freshRequest(boundary: 0)
        race.feed.endMetadataReadScope(metadata)
        race.answer(request, complete: true, numbers: [53, 55, 56, 90, 99])
        #expect(await read.value == nil)
        #expect(race.feed.snapshot == original && race.feed.lifetime(of: race.key(99)) == nil)
        let next = StageMetadataReadScope()
        defer { race.feed.endMetadataReadScope(next) }
        try await race.acquire(next)
        #expect(race.feed.hasMetadataReadScope(next))
    }
}

@MainActor struct StageHostCoordinatedDirectoryStagingTests {
    private func staging(_ race: InitialDirectoryRace, within metadata: StageMetadataReadScope) throws -> CurrentDesktopWindows.InitialDirectoryStaging {
        let baseline = try #require(race.baseline)
        let states = try Dictionary(uniqueKeysWithValues: baseline.windows.map { row in
            let meta = try #require(row.metadata), birth = try #require(meta.launchMicroseconds)
            let key = NativeSpaceWindow(pid: meta.pid, birth: birth, number: meta.number)
            let lifetime = try #require(race.feed.lifetime(of: race.key(meta.number)))
            return (key, StageWindowState(window: key, lifetime: lifetime, frame: meta.globalFrame, visibility: .visible))
        })
        return .coordinatedOpening { sample in
            race.current && race.feed.hasMetadataReadScope(metadata) &&
                StageWindowEngineWitness.coordinatedOpeningCandidate(sample, display: race.fixture.display, scope: race.scope,
                    session: baseline.sessionID, topology: baseline.topologyFingerprint, nativeID: 4,
                    retained: Set(states.keys), authorized: race.authorized, expected: states,
                    clock: { (.now, ProcessInfo.processInfo.systemUptime) }) != nil
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aCoordinatedOpeningKeepsItsFailureOutOfEveryConsumerBeforeOneFreshDirectory() async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope(purpose: .hide)
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start(); try await race.acquire(metadata)
        let token = try staging(race, within: metadata)
        let displayed = race.feed.snapshot, management = race.feed.managementSnapshot, directory = race.feed.groups.directory
        let bystander = race.feed.lifetime(of: race.key(90)), beforeCount = race.requestCount
        let firstRead = Task { await race.feed.readAfterAction(staging: token, within: metadata) }
        defer { firstRead.cancel() }
        let first = try await race.freshRequest(boundary: 0)
        race.feed.changed()
        try await race.until { race.metadataWaits.contains("observer") }
        let failed = CoordinatedOpeningFixture.failure(race.sample(first, complete: true))
        race.deliver(failed)
        #expect(await firstRead.value == failed && token.stagedRevision == first.revision)
        #expect(race.feed.snapshot == displayed && race.feed.managementSnapshot == management)
        #expect(race.feed.groups.directory == directory && race.feed.lifetime(of: race.key(90)) == bystander)
        #expect(race.feed.lifetime(of: race.key(93)) == nil && !race.published.contains(first.revision))

        let nextRead = Task { await race.feed.readAfterAction(within: metadata) }
        defer { nextRead.cancel() }
        let next = try await race.freshRequest(boundary: 1)
        let complete = race.sample(next, complete: true)
        race.deliver(complete)
        #expect(await nextRead.value == complete && race.requestCount == beforeCount + 2)
        #expect(race.feed.managementSnapshot == complete && race.feed.snapshot == displayed)
        #expect(race.feed.lifetime(of: race.key(90)) == bystander)
        race.feed.endMetadataReadScope(metadata)
        let observer = try await race.nextRequest(after: next.revision)
        race.answer(observer, complete: true)
        try await race.until { race.published.contains(observer.revision) }
        #expect(!race.published.contains(first.revision) && race.feed.snapshot?.revision == observer.revision)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondFailedDirectoryReplacesManagementEvidenceAndCannotBeStagedAgain() async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope(purpose: .show)
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start(); try await race.acquire(metadata)
        let token = try staging(race, within: metadata), original = race.feed.managementSnapshot
        let firstRead = Task { await race.feed.readAfterAction(staging: token, within: metadata) }
        defer { firstRead.cancel() }
        let first = try await race.freshRequest(boundary: 0)
        let bad = CoordinatedOpeningFixture.failure(race.sample(first, complete: true))
        race.deliver(bad)
        #expect(await firstRead.value == bad && race.feed.managementSnapshot == original)
        let nextRead = Task { await race.feed.readAfterAction(staging: token, within: metadata) }
        defer { nextRead.cancel() }
        let next = try await race.freshRequest(boundary: 1)
        let secondBad = CoordinatedOpeningFixture.failure(race.sample(next, complete: true))
        race.deliver(secondBad)
        #expect(await nextRead.value == secondBad && token.stagedRevision == first.revision)
        #expect(race.feed.managementSnapshot?.revision == next.revision)
        #expect(race.feed.managementSnapshot?.native?.catalogComplete == false)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["current", "tokenCancellation", "noToken"])
    func anUnavailablePreflightPermitLeavesTheOriginalBadReadVisibleToManagement(_ change: String) async throws {
        let race = InitialDirectoryRace(), metadata = StageMetadataReadScope(purpose: .hide)
        defer { race.feed.endMetadataReadScope(metadata); race.close() }
        try await race.start(); try await race.acquire(metadata)
        let token = try staging(race, within: metadata)
        let read = Task { await race.feed.readAfterAction(staging: change == "noToken" ? nil : token, within: metadata) }
        defer { read.cancel() }
        let request = try await race.freshRequest(boundary: 0)
        if change == "current" { race.current = false }
        if change == "tokenCancellation" { token.cancellation.cancel() }
        let bad = CoordinatedOpeningFixture.failure(race.sample(request, complete: true))
        race.deliver(bad)
        #expect(await read.value == bad && token.stagedRevision == nil)
        #expect(race.feed.managementSnapshot?.revision == request.revision)
        #expect(race.feed.managementSnapshot?.native?.catalogComplete == false)
    }
}

@MainActor struct StageHostInitialDirectoryStagingTests {
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func sharedPendingFailureCannotMutateOrReplayOverTheFreshDirectory(latePublisher: Bool) async throws {
        let race = InitialDirectoryRace()
        defer { race.close() }
        try await race.start()
        let originalDirectory = race.feed.groups.directory
        let bystander = try #require(race.feed.lifetime(of: race.key(90)))
        let foreground = race.latch(), publisher = race.latch()
        let action = race.action(race.staging(), retry: true, afterFirst: foreground)
        let first = try await race.freshRequest(boundary: 0)
        if latePublisher { race.publicationHolds[first.revision] = publisher }
        race.feed.changed()
        try await race.until { race.joined.contains(first.revision) }
        let beforeFailure = try #require(race.feed.snapshot)
        let failed = race.answer(first, complete: false)
        try await race.until { race.firstReturned && race.publishing.contains(first.revision) }
        if !latePublisher { try await race.until { race.finishedPublishing.contains(first.revision) } }
        #expect(race.first == failed && failed.native?.catalogComplete == false)
        #expect(race.feed.snapshot == beforeFailure && race.feed.lifetime(of: race.key(90)) == bystander)
        #expect(race.feed.lifetime(of: race.key(88)) == nil && race.feed.groups.directory == originalDirectory)
        #expect(!race.published.contains(first.revision) && race.eligibilityChecks == 1)

        foreground.open()
        let second = try await race.freshRequest(boundary: 1)
        let fresh = race.answer(second, complete: true, numbers: [53, 55, 56, 90, 99])
        let result = try #require(await action.value)
        #expect(result == fresh && result.revision > failed.revision && race.retries == 1 && race.failure == nil)
        let newestLifetime = try #require(race.feed.lifetime(of: race.key(99)))
        let newestDirectory = race.feed.groups.directory
        #expect(newestDirectory != originalDirectory)
        // This late consumer holds the immutable failed outcome after the
        // action token ended and a newer producer has updated groups/lifetimes.
        publisher.open()
        try await race.until { race.finishedPublishing.contains(first.revision) }
        #expect(!race.published.contains(first.revision) && race.feed.snapshot?.revision != first.revision)
        #expect(race.feed.lifetime(of: race.key(99)) == newestLifetime && race.feed.groups.directory == newestDirectory)
        #expect(race.feed.lifetime(of: race.key(90)) == bystander && race.feed.lifetime(of: race.key(88)) == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aTokenCannotProtectAnotherFailureAfterItsFirstCompleteOrStagedRead(firstComplete: Bool) async throws {
        let race = InitialDirectoryRace()
        defer { race.close() }
        try await race.start()
        let token = race.staging()
        let firstAction = race.action(token)
        let first = try await race.freshRequest(boundary: 0)
        race.feed.changed()
        try await race.until { race.joined.contains(first.revision) }
        let beforeFirst = try #require(race.feed.snapshot)
        race.answer(first, complete: firstComplete)
        _ = await firstAction.value
        try await race.until { race.finishedPublishing.contains(first.revision) }
        #expect(race.feed.snapshot?.revision == (firstComplete ? first.revision : beforeFirst.revision))
        #expect(race.feed.lifetime(of: race.key(90)) != nil && race.feed.lifetime(of: race.key(88)) == nil)

        let secondAction = race.action(token)
        let second = try await race.freshRequest(boundary: 1)
        race.feed.changed()
        try await race.until { race.joined.contains(second.revision) }
        let bad = race.answer(second, complete: false)
        #expect(await secondAction.value == bad)
        try await race.until { race.finishedPublishing.contains(second.revision) }
        #expect(race.feed.snapshot == bad && race.feed.lifetime(of: race.key(90)) == nil)
        #expect(race.feed.lifetime(of: race.key(88)) != nil)
        #expect(race.feed.groups.directory.displays.flatMap(\.groups).flatMap(\.members).contains { $0.windowHint.number == 88 })
        #expect(race.eligibilityChecks == (firstComplete ? 0 : 1))
    }

    @Test(.timeLimit(.minutes(1)))
    func aBackgroundRequestWhileTheActionDrainsItsPriorReadCannotClaimTheActionToken() async throws {
        let race = InitialDirectoryRace()
        defer { race.close() }
        try await race.start()
        let baseline = try #require(race.baseline)
        race.feed.changed()
        let prior = try await race.nextRequest(after: baseline.revision)
        // This genuine sample precedes the input, so the action must drain the
        // prior task and enter its own fresh-read path instead of reusing it.
        let beforeInput = race.sample(prior, complete: true)
        let freshEntry = race.latch()
        var reachedFreshEntry = false
        race.feed.beforeFreshAfterActionRead = {
            reachedFreshEntry = true; race.signal(); await freshEntry.wait()
        }
        let action = race.action(race.staging())
        try await race.until { race.boundaries.count == 1 }
        race.deliver(beforeInput)
        try await race.until { reachedFreshEntry && race.finishedPublishing.contains(prior.revision) }

        // The observation loop completes a different request while the action
        // has an active registration but has not bound its actual fresh task.
        race.feed.changed()
        let unrelated = try await race.nextRequest(after: prior.revision)
        let bad = race.answer(unrelated, complete: false)
        try await race.until { race.finishedPublishing.contains(unrelated.revision) }
        #expect(race.feed.snapshot == bad && race.eligibilityChecks == 0)
        #expect(race.feed.lifetime(of: race.key(90)) == nil && race.feed.lifetime(of: race.key(88)) != nil)

        freshEntry.open()
        let own = try await race.freshRequest(boundary: 0)
        let complete = race.answer(own, complete: true)
        #expect(await action.value == complete && own.revision > unrelated.revision)
        #expect(race.first?.revision == own.revision && race.eligibilityChecks == 0)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["cancelledBeforeReply", "cancelledDuringEligibility", "intent", "bindings"])
    func cancellationOrLostInitialAuthorityPublishesTheFailureNormally(_ change: String) async throws {
        let race = InitialDirectoryRace()
        defer { race.close() }
        try await race.start()
        let token = race.staging()
        let action = race.action(token)
        let request = try await race.freshRequest(boundary: 0)
        race.feed.changed()
        try await race.until { race.joined.contains(request.revision) }
        switch change {
        case "cancelledBeforeReply": action.cancel()
        case "cancelledDuringEligibility": race.duringEligibility = { action.cancel() }
        case "intent": race.current = false
        default: race.state.bindings = 1
        }
        let bad = race.answer(request, complete: false)
        _ = await action.value
        try await race.until { race.finishedPublishing.contains(request.revision) }
        // Cancellation does not rewrite the existing API's raw return value;
        // the original action's later current/permit guards remain mandatory.
        #expect(race.feed.snapshot == bad && race.feed.lifetime(of: race.key(90)) == nil)
        #expect(race.feed.lifetime(of: race.key(88)) != nil)
        #expect(race.eligibilityChecks == (change == "cancelledDuringEligibility" ? 1 : 0))
        if change.hasPrefix("cancelled") { #expect(token.cancellation.isCancelled) }
    }

    @Test(.timeLimit(.minutes(1)))
    func theActualSingleRetryPublishesAndRejectsASecondIncompleteDirectory() async throws {
        let race = InitialDirectoryRace()
        defer { race.close() }
        try await race.start()
        let foreground = race.latch()
        let action = race.action(race.staging(), retry: true, afterFirst: foreground)
        let first = try await race.freshRequest(boundary: 0)
        race.feed.changed()
        try await race.until { race.joined.contains(first.revision) }
        let beforeFailure = try #require(race.feed.snapshot)
        race.answer(first, complete: false)
        try await race.until { race.firstReturned && race.finishedPublishing.contains(first.revision) }
        #expect(race.feed.snapshot == beforeFailure)
        foreground.open()
        let retry = try await race.freshRequest(boundary: 1)
        race.feed.changed()
        try await race.until { race.joined.contains(retry.revision) }
        let stillBad = race.answer(retry, complete: false)
        #expect(await action.value == nil)
        try await race.until { race.finishedPublishing.contains(retry.revision) }
        #expect(race.retries == 1 && race.failure as? StageSwitchError == .incomplete)
        #expect(race.feed.snapshot == stillBad && race.feed.lifetime(of: race.key(90)) == nil)
        #expect(!race.published.contains(first.revision) && race.published.contains(retry.revision))
    }
}
