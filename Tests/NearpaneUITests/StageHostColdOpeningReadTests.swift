import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private struct ColdOpeningFixture {
    let projection = StageHostGroupProjectionTests()
    let session = UUID()
    var scope: StageGroupScope { .init(display: UUID(uuidString: projection.display)!, nativeSpace: projection.space) }
    var protected: Set<NativeSpaceWindow> { Set([UInt32(17), 18].map { .init(pid: 614, birth: 3400, number: $0) }) }
    func key(_ number: UInt32) -> DesktopWindowKey { .init(pid: 614, birth: 3400, number: number) }
    func window(_ number: UInt32, birth: UInt64 = 3400, frame: SurfaceRect? = nil) -> WindowObservation {
        let rect = frame ?? projection.rect
        return .init(id: "\(number)", displayID: projection.display, bounds: rect,
            membership: .known(recordIDs: ["4"]), confidence: .unknown,
            metadata: .init(number: number, pid: 614, launchMicroseconds: birth, element: nil, globalFrame: rect,
                frontToBack: Int(number), minimized: false, fullScreen: false, isOnscreen: true,
                onActiveDesktop: true, overviewSpaceID: "4", overviewOrdinaryRole: number < 90))
    }
    func detail(number: UInt32 = 99, hadFirst: Bool = false, birth: UInt64? = 3400,
                roleRead: Bool = false, membership: WindowMembership? = nil,
                frame: SurfaceRect? = nil) -> CatalogIssueWindowFacts {
        let row = CatalogIssueWindowFacts.Sample(pid: 614, birth: birth, frame: frame ?? projection.rect,
            reportedOnscreen: true, observedOnscreen: true, active: true, ordered: true, ownerUnhidden: true)
        return .init(issueIndex: 1, number: number, first: hadFirst ? row : nil, second: row, left: nil, right: membership,
            role: .init(firstPID: hadFirst ? 614 : nil, source: roleRead ? .current : .notRequested,
                ownerRead: roleRead, windowRead: roleRead, everyNumberKnown: roleRead ? true : nil,
                allRolesRead: roleRead ? true : nil, ordinary: roleRead ? false : nil,
                minimized: roleRead ? false : nil, fullscreen: roleRead ? false : nil))
    }
    func census(delta: Int = 1) -> CatalogCensusFacts {
        var first = CatalogCensusFacts.Sample()
        first.publicRows = 10; first.expandedRows = 10; first.eligibleSurfaceRows = 10; first.acceptedWindows = 3
        var second = first; second.acceptedWindows += delta
        return .init(first: first, second: second)
    }
    func sample(_ request: DesktopReadRequest? = nil, failed: Bool = false,
                numbers: [UInt32]? = nil) -> DesktopSnapshot {
        let request = request ?? .init(session: session, revision: failed ? 4 : 5, parentPID: 1,
            fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        let numbers = numbers ?? (failed ? [17, 18, 98] : [17, 18, 90])
        var result = projection.snapshot(numbers.map { window($0) }, complete: !failed, request: request, accessibility: .partial)
        if failed {
            result.native?.catalogIssues = ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=99"]
            result.native?.catalogIssueWindows = [detail()]
            result.native?.catalogCensus = census()
        }
        return result
    }
    func candidate(_ failed: DesktopSnapshot) -> StageWindowEngineWitness.InitialOpeningCandidate? {
        StageWindowEngineWitness.coldOpeningCandidate(failed, display: projection.display, scope: scope,
            session: failed.sessionID, topology: "fixture", authorized: protected,
            clock: { (.now, ProcessInfo.processInfo.systemUptime) })
    }
}

@MainActor struct StageHostColdOpeningReadTests {
    @Test(arguments: ["none", "missingDetail", "bareRoster", "duplicateDetail", "hadFirst", "missingBirth",
        "roleAlreadyRead", "membershipKnown", "smallFrame", "protectedNumber", "rowAlreadyPresent",
        "missingCensus", "concurrentRemoval", "unaccountedAddition", "anotherIssue", "changedProtectedBirth"])
    func onlyFullyDescribedUnprotectedAdditionsCanOfferAColdRead(_ change: String) throws {
        let fixture = ColdOpeningFixture()
        var failed = fixture.sample(failed: true)
        try #require(failed.isStructurallyValid)
        _ = try #require(fixture.candidate(failed))
        switch change {
        case "missingDetail": failed.native?.catalogIssueWindows = nil
        case "bareRoster": failed.native?.catalogIssues = ["windowRosterChanged"]; failed.native?.catalogIssueWindows = nil
        case "duplicateDetail": failed.native?.catalogIssueWindows = [fixture.detail(), fixture.detail()]
        case "hadFirst": failed.native?.catalogIssueWindows = [fixture.detail(hadFirst: true)]
        case "missingBirth": failed.native?.catalogIssueWindows = [fixture.detail(birth: nil)]
        case "roleAlreadyRead": failed.native?.catalogIssueWindows = [fixture.detail(roleRead: true)]
        case "membershipKnown": failed.native?.catalogIssueWindows = [fixture.detail(membership: .known(recordIDs: ["4"]))]
        case "smallFrame": failed.native?.catalogIssueWindows = [fixture.detail(frame: .init(width: 1, height: 20))]
        case "protectedNumber":
            failed.native?.catalogIssues = ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=17"]
            failed.native?.catalogIssueWindows = [fixture.detail(number: 17)]
        case "rowAlreadyPresent": failed.windows.append(fixture.window(99))
        case "missingCensus": failed.native?.catalogCensus = nil
        case "concurrentRemoval": failed.native?.catalogCensus = fixture.census(delta: 0)
        case "unaccountedAddition": failed.native?.catalogCensus = fixture.census(delta: 2)
        case "anotherIssue": failed.native?.catalogIssues?.append("backgroundRosterIncomplete")
        case "changedProtectedBirth": failed.windows[0] = fixture.window(17, birth: 3401)
        default: break
        }
        #expect((fixture.candidate(failed) != nil) == (change == "none"))
    }

    @Test(arguments: ["gone", "same", "changedBirth", "changedFrame"])
    func theReplacementNeverReusesAnExtraNumberForAnotherIdentity(_ change: String) async throws {
        let fixture = ColdOpeningFixture(), first = fixture.sample(failed: true)
        let candidate = try #require(fixture.candidate(first))
        var reads = 0
        do {
            let result = try await StageWindowEngineWitness.readInitialDirectoryReplacement(first, candidate: candidate,
                display: fixture.projection.display, session: fixture.session, topology: "fixture", authorized: fixture.protected,
                current: { true }, read: {
                    reads += 1
                    var fresh = fixture.sample(numbers: [17, 18, 90])
                    if change != "gone" {
                        fresh.windows.append(fixture.window(99, birth: change == "changedBirth" ? 3401 : 3400,
                            frame: change == "changedFrame" ? .init(x: 25, y: 32, width: 320, height: 200) : nil))
                    }
                    return fresh
                })
            #expect(change == "gone" || change == "same")
            #expect(result.native?.catalogComplete == true && first.native?.catalogComplete == false)
        } catch {
            #expect((change == "changedBirth" || change == "changedFrame") && error as? StageSwitchError == .ownership)
        }
        #expect(reads == 1)
    }
}

@MainActor private final class ColdOpeningHold {
    private var opened = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    func wait() async {
        if !opened { await withCheckedContinuation { waiters.append($0) } }
    }
    func open() {
        opened = true
        let pending = waiters; waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

/// Real Host, controller, group store and feed; only the native reader/physical
/// observations are supplied. The navigation job keeps background admission out
/// of the foreground preparation, as the production initial-observation lane does.
@MainActor private final class ColdOpeningRace {
    struct Pending {
        let request: DesktopReadRequest
        let reply: CheckedContinuation<DesktopSnapshot, any Error>
    }
    struct Boundary { let revision: UInt64, date: Date, uptime: Double }
    let fixture = ColdOpeningFixture()
    let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
    let profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let profiled: Bool
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var pending = [UInt64: Pending]()
    private var closed = false
    private let finishHold = ColdOpeningHold(), replacementHold = ColdOpeningHold()
    var holdReplacement = false, beforeReplacement = false, current = true
    var requests = [UInt64: DesktopReadRequest](), boundaries = [Boundary]()
    var published = [UInt64](), finishedPublishing = Set<UInt64>()
    var baseline: DesktopSnapshot?, member: NativeSidebarMember?, group: StageGroupDirectory.Group?, appearance: UUID?
    var finished = false, result: DesktopSnapshot?, failure: Error?, physicalReads = [UInt32]()
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { true }, fingerprint: { nil }, stageGroupProfile: profiled ? profile : nil, navigation: navigation)
    init(profiled: Bool = true) { self.profiled = profiled }
    func signal() { changes.continuation.yield(()) }
    func until(_ condition: () -> Bool) async throws {
        var events = changes.stream.makeAsyncIterator()
        while !condition() {
            guard await events.next() != nil else { throw ReaderFailure.unavailable }
        }
    }
    private func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        guard !closed else { throw ReaderFailure.unavailable }
        return try await withCheckedThrowingContinuation { reply in
            requests[request.revision] = request
            pending[request.revision] = .init(request: request, reply: reply)
            signal()
        }
    }
    func nextRequest(after revision: UInt64) async throws -> DesktopReadRequest {
        try await until { finished || pending.keys.contains { $0 > revision } }
        let next = try #require(pending.keys.filter { $0 > revision }.min())
        return try #require(pending[next]?.request)
    }
    func deliver(_ request: DesktopReadRequest, _ value: DesktopSnapshot?) {
        guard let next = pending.removeValue(forKey: request.revision) else {
            Issue.record("A native response must be consumed once."); return
        }
        if let value { next.reply.resume(returning: value) }
        else { next.reply.resume(throwing: ReaderFailure.unavailable) }
        signal()
    }
    func start(rebinding: Bool = false) async throws {
        if rebinding {
            let store = StageGroupStore(profile: profile)
            try store.observe(fixture.protected.map { .init(display: fixture.scope.display, identity: $0,
                lifetime: UUID(), nativeSpace: fixture.scope.nativeSpace) })
        }
        feed.didSample = { [weak self] in
            guard let self else { return }
            if let revision = feed.snapshot?.revision { published.append(revision) }
            signal()
        }
        feed.didFinishPublishingRead = { [weak self] revision in
            if let revision { self?.finishedPublishing.insert(revision) }
            self?.signal()
        }
        feed.didBeginAfterActionRead = { [weak self] date, uptime in
            guard let self else { return }
            boundaries.append(.init(revision: feed.revision, date: date, uptime: uptime)); signal()
        }
        feed.beforeFreshAfterActionRead = { [weak self] in
            guard let self, holdReplacement, boundaries.count == 2 else { return }
            beforeReplacement = true; signal()
            await replacementHold.wait()
        }
        feed.observe(true)
        let seed = try await nextRequest(after: 0)
        let sample = fixture.sample(seed)
        try #require(sample.isStructurallyValid)
        deliver(seed, sample)
        try await until { finishedPublishing.contains(seed.revision) }
        baseline = try #require(feed.snapshot)
        let source = NativeSidebarDestination(session: sample.sessionID, topology: sample.topologyFingerprint,
            display: fixture.projection.display, space: "4", uuid: fixture.projection.space)
        let selected = try #require(NativeSidebarMember(fixture.window(17), source: source))
        member = selected; appearance = try #require(feed.lifetime(of: selected.key))
        group = try #require(feed.selectionGroup(selected, in: sample))
        #expect((feed.stageEngine.coldOpeningCurrent() != nil) == profiled)
    }
    func begin() throws {
        let member = try #require(member), group = try #require(group), appearance = try #require(appearance)
        let token = navigation.submit(stage: true, needsInitialObservation: true) { [self] token in
            do {
                result = try await feed.prepareGroupSelection(member, group: group, appearance: appearance,
                    current: { self.current && self.navigation.isCurrent(token) },
                    measure: { key, _ in
                        self.physicalReads.append(key.number)
                        return self.fixture.projection.seen(key.number)
                    })
            } catch { failure = error }
            finished = true; signal()
            await finishHold.wait()
        }
        _ = try #require(token)
    }
    func firstRequest() async throws -> DesktopReadRequest {
        try await until { finished || !boundaries.isEmpty }
        let boundary = try #require(boundaries.first)
        while true {
            let next = try await nextRequest(after: 0)
            if next.revision > boundary.revision { return next }
            // A slow runner may already have an observer in flight. Drain its
            // original request without turning it into this action's fresh read.
            var prior = fixture.sample(next)
            prior.sampledFrom = boundary.date
            deliver(next, prior)
        }
    }
    func releaseReplacement() { replacementHold.open() }
    func close() {
        closed = true
        finishHold.open(); replacementHold.open()
        navigation.setDispatchAvailable(false)
        feed.beforeFreshAfterActionRead = nil
        feed.observe(false)
        for value in pending.values { value.reply.resume(throwing: ReaderFailure.unavailable) }
        pending.removeAll(); changes.continuation.finish()
        try? FileManager.default.removeItem(at: profile)
    }
}

@MainActor struct StageHostColdOpeningRaceTests {
    @Test(.timeLimit(.minutes(1))) func aColdSelectionStagesBeforeEveryConsumerAndKeepsTheBoundFastPath() async throws {
        let race = ColdOpeningRace()
        defer { race.close() }
        try await race.start()
        let baseline = try #require(race.baseline), directory = race.feed.groups.directory
        let oldBystander = try #require(race.feed.lifetime(of: race.fixture.key(90)))
        race.holdReplacement = true
        try race.begin()
        let first = try await race.firstRequest(), bad = race.fixture.sample(first, failed: true)
        try #require(bad.isStructurallyValid)
        _ = try #require(race.fixture.candidate(bad))
        race.deliver(first, bad)
        try await race.until { race.beforeReplacement || race.finished }
        try #require(race.beforeReplacement && !race.finished)
        #expect(race.feed.snapshot == baseline && race.feed.managementSnapshot == baseline)
        #expect(race.feed.lifetime(of: race.fixture.key(90)) == oldBystander)
        #expect(race.feed.lifetime(of: race.fixture.key(98)) == nil)
        #expect(race.feed.groups.directory == directory && !race.published.contains(first.revision))
        race.releaseReplacement()
        let second = try await race.nextRequest(after: first.revision)
        let fresh = race.fixture.sample(second, numbers: [17, 18, 90, 99])
        race.deliver(second, fresh)
        try await race.until { race.finished }
        #expect(race.failure == nil && race.result == fresh && race.boundaries.count == 2)
        #expect(race.physicalReads.isEmpty && race.feed.groups.directory == directory)
        #expect(race.feed.managementSnapshot == fresh && race.feed.snapshot == baseline)
        #expect(!race.feed.stageEngine.holdsDispatch && race.feed.stageEngine.coldOpeningCurrent()?() == true)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["incomplete", "missing", "oldWallSample", "oldNativeSample",
        "changedIdentity", "newOrdinaryGroup", "regrouped", "intentLost", "hostInvalidated", "epochChanged"])
    func oneNewReadCannotHideASecondFailureOrLostOriginalContext(_ change: String) async throws {
        let race = ColdOpeningRace()
        defer { race.close() }
        try await race.start()
        try race.begin()
        let first = try await race.firstRequest(), bad = race.fixture.sample(first, failed: true)
        race.deliver(first, bad)
        let second = try await race.nextRequest(after: first.revision)
        var fresh = race.fixture.sample(second, failed: change == "incomplete")
        switch change {
        case "oldWallSample": fresh.sampledFrom = bad.sampledFrom
        case "oldNativeSample":
            let native = try #require(fresh.native)
            fresh.native = .init(population: native.population, accessibility: native.accessibility, spaces: native.spaces,
                rows: native.rows, windowLimitReached: native.windowLimitReached,
                beganUptime: try #require(bad.native).beganUptime, endedUptime: native.endedUptime,
                stageManagerEnabled: native.stageManagerEnabled, catalogComplete: native.catalogComplete)
        case "changedIdentity": fresh.windows[0] = race.fixture.window(17, birth: 3401)
        case "newOrdinaryGroup": fresh.windows.append(race.fixture.window(19))
        case "regrouped":
            let member = try #require(race.member)
            let other = try #require(NativeSidebarMember(race.fixture.window(18), source: member.source))
            try race.feed.join(other, member, in: try #require(race.baseline))
        case "intentLost": race.current = false
        case "hostInvalidated":
            let seal = try #require(race.feed.stageEngine.coldOpeningCurrent())
            #expect(seal() && !race.feed.stageEngine.holdsDispatch)
            race.feed.stageEngine.freeze()
            #expect(!seal() && !race.feed.stageEngine.holdsDispatch)
        case "epochChanged": race.feed.invalidate(reason: "cold-opening-test")
        default: break
        }
        race.deliver(second, change == "missing" ? nil : fresh)
        try await race.until { race.finished }
        #expect(race.result == nil && race.failure is StageSwitchError && race.boundaries.count == 2)
        #expect(race.physicalReads.isEmpty && !race.feed.stageEngine.holdsDispatch)
        if change == "newOrdinaryGroup" {
            #expect(race.feed.groups.groups(in: race.fixture.scope).contains {
                $0.members.contains { $0.windowHint.number == 19 }
            })
        }
        if change == "incomplete" { #expect(race.feed.managementSnapshot?.native?.catalogComplete == false) }
        if change == "missing" || change == "epochChanged" { #expect(race.feed.managementSnapshot == nil) }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["noController", "unprovenFailure", "lostBeforeStage"])
    func absenceOfARealColdSealOrTypedFailureNeverStages(_ change: String) async throws {
        let race = ColdOpeningRace(profiled: change != "noController")
        defer { race.close() }
        try await race.start()
        let bystander = try #require(race.feed.lifetime(of: race.fixture.key(90)))
        try race.begin()
        let first = try await race.firstRequest()
        var bad = race.fixture.sample(first, failed: true)
        if change == "unprovenFailure" { bad.native?.catalogIssueWindows = nil }
        if change == "lostBeforeStage" {
            let seal = try #require(race.feed.stageEngine.coldOpeningCurrent())
            #expect(seal() && !race.feed.stageEngine.holdsDispatch)
            race.feed.stageEngine.freeze()
            #expect(!seal() && !race.feed.stageEngine.holdsDispatch)
        }
        race.deliver(first, bad)
        try await race.until { race.finished }
        #expect(race.boundaries.count == 1 && race.physicalReads.isEmpty)
        #expect(race.feed.managementSnapshot?.revision == first.revision &&
            race.feed.managementSnapshot?.native?.catalogComplete == false)
        #expect(race.feed.lifetime(of: race.fixture.key(90)) != bystander)
        #expect(race.feed.lifetime(of: race.fixture.key(98)) != nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["complete", "closingIncomplete"])
    func rebindingStillNeedsItsTwoOriginalPhysicalPassesAndCannotReuseColdStaging(_ change: String) async throws {
        let race = ColdOpeningRace()
        defer { race.close() }
        try await race.start(rebinding: true)
        let member = try #require(race.member), seed = try #require(race.baseline)
        let prior = try #require(race.feed.groupWindow(member, in: seed))
        try #require(race.feed.groups.needsRebinding(prior))
        try race.begin()
        let first = try await race.firstRequest()
        race.deliver(first, race.fixture.sample(first, failed: true))
        let replacement = try await race.nextRequest(after: first.revision)
        race.deliver(replacement, race.fixture.sample(replacement))
        let closing = try await race.nextRequest(after: replacement.revision)
        race.deliver(closing, race.fixture.sample(closing, failed: change == "closingIncomplete"))
        try await race.until { race.finished }
        #expect(race.boundaries.count == 3)
        if change == "complete" {
            #expect(race.failure == nil && race.result?.revision == closing.revision)
            // Each complete batch reads both originals; concurrent receivers
            // need not start in window-number order within that batch.
            #expect(race.physicalReads.count == 4)
            #expect(race.physicalReads.prefix(2).sorted() == [17, 18])
            #expect(race.physicalReads.suffix(2).sorted() == [17, 18])
            #expect(!race.feed.groups.needsRebinding(prior))
        } else {
            #expect(race.result == nil && race.failure is StageSwitchError)
            #expect(race.physicalReads.sorted() == [17, 18])
            #expect(race.feed.groups.needsRebinding(prior))
            #expect(race.feed.managementSnapshot?.native?.catalogComplete == false)
        }
        #expect(!race.feed.stageEngine.holdsDispatch)
    }
}
