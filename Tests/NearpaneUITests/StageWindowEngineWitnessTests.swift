import CryptoKit
import Foundation
@testable import NearpaneCore
@testable import NearpaneUI
import Testing

@MainActor struct StageWindowEngineWitnessTests {
    @Test func aCommittedDepartureReleasesOnlyTheReturnedWitnessesExactAuthorization() async throws {
        @MainActor final class Roster {
            let fixture = StageHostGroupProjectionTests()
            var numbers: [UInt32] = [8, 9]
            lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
                guard let self else { throw StageSwitchError.unavailable }
                return await self.read(request)
            }, sessionAvailable: { true }, fingerprint: { nil })
            func read(_ request: DesktopReadRequest) -> DesktopSnapshot {
                let windows = numbers.enumerated().map { fixture.window($0.element, rank: $0.offset) }
                return fixture.snapshot(windows, request: request, accessibility: .available)
            }
        }
        let roster = Roster(), feed = roster.feed
        feed.observeManagement(true)
        defer { feed.observeManagement(false) }
        let initial = try #require(await feed.readNow())
        let scope = StageGroupScope(display: try #require(UUID(uuidString: roster.fixture.display)),
                                    nativeSpace: roster.fixture.space)
        let survivor = NativeSpaceWindow(pid: 614, birth: 3400, number: 8)
        let departed = NativeSpaceWindow(pid: 614, birth: 3400, number: 9)
        let keys = [survivor, departed]
        let authorized = try Dictionary(uniqueKeysWithValues: keys.map { window in
            let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
            return (window, try #require(feed.groupLifetime(of: key)))
        })
        try feed.groups.observe(keys.map {
            .init(display: scope.display, identity: $0, lifetime: authorized[$0]!, nativeSpace: scope.nativeSpace)
        })
        let candidate = StageWindowEngineWitness(feed: feed, scope: scope, snapshot: initial,
            authorized: authorized, initialSelectionCurrent: { true }, available: { true }, restoreAvailable: { true })
        let returned = try #require(candidate)
        let environment = StageEngineEnvironment(osBuild: "fixture", engineRevision: String(repeating: "a", count: 40),
            hostCDHash: String(repeating: "b", count: 40), hardware: "fixture", topology: initial.topologyFingerprint,
            windowClass: "ordinary-standard", sipEnabled: true)
        let owner = StageEngineOwner(spacesCandidate: environment, generation: returned.generation, evidence: UUID())
        let session = NSObject()
        // A selection can lose its observer preparation before any visibility
        // write. Returning the original owner must still finish and preserve
        // the same exact-lifetime departure protections below.
        returned.prepareSelectionOriginals = { _ in
            Issue.record("An owner return must not wait for selection notification registration")
            return false
        }
        returned.beginRelease()
        #expect(returned.prepareSelectionOriginals == nil)
        returned.endedOwnership(owner: owner, session: ObjectIdentifier(session))
        #expect(returned.returnedMembersAreBound(in: feed))

        // A directory disappearance alone must still block rebinding. Only the
        // same positive departure that committed retirement may revoke its old
        // authorization; no live AX owner is needed again after process exit.
        roster.numbers = [8]
        _ = try #require(await feed.readNow())
        #expect(!returned.returnedMembersAreBound(in: feed))
        let now = ProcessInfo.processInfo.systemUptime
        let wrongLifetime = StageWindowDeparture(window: departed, lifetime: UUID(), reason: .processExit,
            firstAbsent: now - 0.1, secondAbsent: now)
        returned.discard(wrongLifetime)
        #expect(!returned.returnedMembersAreBound(in: feed))
        let proof = StageWindowDeparture(window: departed, lifetime: try #require(authorized[departed]), reason: .processExit,
            firstAbsent: now - 0.1, secondAbsent: now)
        #expect(try feed.groups.retire([proof], unowned: { _ in false }).isEmpty)
        #expect(!returned.returnedMembersAreBound(in: feed))
        let retired = try feed.groups.retire([proof], unowned: { _ in true })
        #expect(retired == [departed])
        for item in [proof] where retired.contains(item.window) { returned.discard(item) }
        #expect(returned.returnedMembersAreBound(in: feed))

        // Retiring one member must not make an unrelated survivor's loss or
        // recycled appearance acceptable to the next owner.
        roster.numbers = []
        _ = try #require(await feed.readNow())
        #expect(!returned.returnedMembersAreBound(in: feed))
        returned.discard(proof)
        roster.numbers = [8]
        _ = try #require(await feed.readNow())
        #expect(!returned.returnedMembersAreBound(in: feed))
    }

    @Test func windowOwnerKeepsMetadataReaderAliveAfterSidebarHides() async {
        actor Counter {
            private(set) var reads = 0
            func increment() { reads += 1 }
        }
        let counter = Counter()
        let feed = CurrentDesktopWindows(read: { _ in await counter.increment(); throw StageSwitchError.unavailable },
                                         sessionAvailable: { true }, fingerprint: { 0 })
        feed.observe(true)
        feed.observeStageOwnership(true)
        feed.observe(false)
        _ = await feed.readNow()
        #expect(await counter.reads > 0)
        // Snapshot the last issued reader request on the same actor as release. A reader already
        // submitted to the concurrent executor may enter its counter after ownership changes.
        let lastAuthorizedRequest = feed.revision
        feed.observeStageOwnership(false)
        _ = await feed.readNow()
        #expect(feed.revision == lastAuthorizedRequest)
    }
    let id = ManagedWindowID(pid:15,launch:23,number:3,element:UUID())
    let display = DisplayObservation(id:"A",frame:.init(width:1200,height:900),rotationDegrees:0,backingScale:1)
    let other = DisplayObservation(id:"B",frame:.init(x:1200,width:900,height:900),rotationDegrees:0,backingScale:1)
    func sample(_ frame: SurfaceRect, _ member: UInt64, visible: Bool, minimized: Bool = false) -> StageWindowPhysicalObservation {
        .init(id:id,frame:frame,membership:member,onscreen:visible,minimized:minimized,focus:nil)
    }
    @Test func hiddenRequiresSpecificConfirmedWorkerAndIndependentGeometryOrMembership() throws {
        let normal = SurfaceRect(x:20,y:20,width:500,height:350)
        let parked = SurfaceRect(x:-490,y:-345,width:495,height:350)
        let hidden = sample(parked,4,visible:true), inSlot = sample(normal,99,visible:false)
        let corner = StageWindowEngineWitness.VisibilityClaim(backend:.corner,frame:parked,member:4)
        let slot = StageWindowEngineWitness.VisibilityClaim(backend:.spaces,frame:normal,member:99)
        func read(_ o: StageWindowPhysicalObservation,_ claim:StageWindowEngineWitness.VisibilityClaim? = nil) throws -> StageWindowState.Visibility {
            try StageWindowEngineWitness.classify(o,claim:claim,home:4,display:display,displays:[display,other])
        }
        #expect(try read(sample(normal,4,visible:true)) == .visible)
        #expect(try read(sample(normal,4,visible:false,minimized:true)) == .minimized)
        #expect(try read(hidden,corner) == .parked)
        #expect(try read(inSlot,slot) == .stageSpace)
        #expect(throws:StageSwitchError.self) { try read(hidden) }
        #expect(throws:StageSwitchError.self) { try read(inSlot) }
        #expect(throws:StageSwitchError.self) { try read(sample(normal,99,visible:true),slot) }
        #expect(throws:StageSwitchError.self) { try read(sample(normal,99,visible:false,minimized:true),slot) }
        #expect(throws:StageSwitchError.self) { try read(sample(normal,4,visible:true),.init(backend:.corner,frame:normal,member:4)) }
        let across = SurfaceRect(x:1198,y:-345,width:495,height:350)
        #expect(throws:StageSwitchError.self) { try read(sample(across,4,visible:true),.init(backend:.corner,frame:across,member:4)) }
    }
    @Test func anUnlistedRetainedOriginalRequiresPositiveMinimizedHomeEvidence() throws {
        let frame = SurfaceRect(x: 20, y: 20, width: 500, height: 350)
        func unlisted(_ observation: StageWindowPhysicalObservation) throws -> StageWindowState.Visibility {
            try StageWindowEngineWitness.classify(observation, claim: nil, home: 4,
                display: display, displays: [display, other], listedAtHome: false)
        }
        #expect(try unlisted(sample(frame, 4, visible: false, minimized: true)) == .minimized)
        #expect(throws: StageSwitchError.self) { try unlisted(sample(frame, 4, visible: true)) }
        #expect(throws: StageSwitchError.self) { try unlisted(sample(frame, 4, visible: false)) }
        #expect(throws: StageSwitchError.self) { try unlisted(sample(frame, 99, visible: false, minimized: true)) }
        #expect(throws: StageSwitchError.self) { try unlisted(sample(frame, 4, visible: true, minimized: true)) }
    }

    @Test func nativeFullScreenReturnRequiresTheOriginalSessionOwnerHomeAndSameApplicationReceivers() {
        typealias Identity = StageWindowEngineWitness.RetainedMemberIdentity
        let generation = UUID(), session = UUID(), scope = StageGroupScope(display: UUID(), nativeSpace: UUID())
        let source = NativeSpaceWindow(pid: 77, birth: 1234, number: 101)
        let sibling = NativeSpaceWindow(pid: 77, birth: 1234, number: 102)
        let foreign = NativeSpaceWindow(pid: 78, birth: 1234, number: 103)
        let sourceLife = UUID(), siblingLife = UUID()
        let receiver = NSObject(), peerReceiver = NSObject(), replacement = NSObject()
        func identity(_ window: NativeSpaceWindow, lifetime: UUID, receiver: NSObject,
                      gen: UUID? = nil, context: UUID? = nil, location: StageGroupScope? = nil,
                      topology: String = "display", home: UInt64 = 41) -> Identity {
            .init(generation: gen ?? generation, scope: location ?? scope, session: context ?? session,
                  topology: topology, home: home, window: window, lifetime: lifetime, original: ObjectIdentifier(receiver))
        }
        let original = identity(source, lifetime: sourceLife, receiver: receiver)
        let member = identity(sibling, lifetime: siblingLife, receiver: peerReceiver)
        let other = identity(foreign, lifetime: siblingLife, receiver: peerReceiver)
        let environment = StageEngineEnvironment(osBuild: "fixture", engineRevision: String(repeating: "a", count: 40),
            hostCDHash: String(repeating: "b", count: 40), hardware: "fixture", topology: "display",
            windowClass: "ordinary-standard", sipEnabled: true)
        let owner = StageEngineOwner(spacesCandidate: environment, generation: generation, evidence: UUID())
        var context = StageWindowEngineWitness.NativeFullScreenReturn(owner: owner, source: original,
            members: [sibling: member, foreign: other])
        let before = StageWindowState(window: sibling, lifetime: siblingLife,
            frame: .init(x: 0, y: 31, width: 778, height: 678), visibility: .visible)
        let returned = StageWindowReturn(original: before, scope: scope, nativeID: 41)
        #expect(context.permits(returned, current: true, source: original, member: member))
        #expect(!context.permits(returned, current: false, source: original, member: member))
        #expect(!context.permits(returned, current: true, source: nil, member: member))
        #expect(!context.permits(returned, current: true, source: original, member: nil))
        let changed = [
            identity(sibling, lifetime: UUID(), receiver: peerReceiver),
            identity(sibling, lifetime: siblingLife, receiver: replacement),
            identity(sibling, lifetime: siblingLife, receiver: peerReceiver, gen: UUID()),
            identity(sibling, lifetime: siblingLife, receiver: peerReceiver, context: UUID()),
            identity(sibling, lifetime: siblingLife, receiver: peerReceiver,
                     location: .init(display: UUID(), nativeSpace: scope.nativeSpace)),
            identity(sibling, lifetime: siblingLife, receiver: peerReceiver, topology: "changed"),
            identity(sibling, lifetime: siblingLife, receiver: peerReceiver, home: 42)
        ]
        for changed in changed {
            #expect(!context.permits(returned, current: true, source: original, member: changed))
        }
        let newSource = identity(source, lifetime: sourceLife, receiver: replacement)
        #expect(!context.permits(returned, current: true, source: newSource, member: member))
        let wrongHome = StageWindowReturn(original: before, scope: scope, nativeID: 42)
        #expect(!context.permits(wrongHome, current: true, source: original, member: member))
        let unrelated = StageWindowReturn(original: .init(window: foreign, lifetime: siblingLife,
            frame: before.frame, visibility: .visible), scope: scope, nativeID: 41)
        #expect(!context.permits(unrelated, current: true, source: original, member: other))
        let minimized = StageWindowReturn(original: .init(window: sibling, lifetime: siblingLife,
            frame: before.frame, visibility: .minimized), scope: scope, nativeID: 41)
        #expect(!context.permits(minimized, current: true, source: original, member: member))

        // Each non-nil frame here came from two exact original AX/CG/home reads.
        // Core's second call must still see that same current layout.
        let first = SurfaceRect(x: 400, y: 386, width: 250, height: 202)
        let later = SurfaceRect(x: 401, y: 386, width: 250, height: 202)
        let initial = [context.record(first, for: sibling), context.record(first, for: sibling),
                       context.record(later, for: sibling)]
        #expect(initial == [true, true, false])
        #expect(context.frames[sibling] == nil)
        // A failed attempt owns no geometry. A later recovery needs a new pair.
        let failedRead = [context.record(later, for: sibling), context.record(nil, for: sibling)]
        #expect(failedRead == [true, false])
        #expect(context.frames[sibling] == nil)
        let retry = [context.record(later, for: sibling), context.record(later, for: sibling)]
        #expect(retry == [true, true])
        #expect(context.frames[sibling] == later)
    }

    @Test func shutdownReturnsFalseForUnresolvedJournalAndTrueForNewIsolatedProfile() async throws {
        let p = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:p,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:p) }
        let store = StageGroupStore(profile:p), new = StageWindowEngineHost(profile:p,store:StageGroupStore(profile:p))
        #expect(await new.prepareForShutdown())
        #expect(!new.holdsDispatch && new.blocksWindowDispatch)
        #expect(new.coldOpeningCurrent() == nil)
        #expect(await new.prepareForShutdown())
        let journal = p.appendingPathComponent("stage-visibility-v1.json"), bytes = Data("unreadable-stage-ledger".utf8)
        try bytes.write(to:journal)
        let unknown = StageWindowEngineHost(profile:p,store:store)
        #expect(!(await unknown.prepareForShutdown()))
        #expect(unknown.holdsDispatch && unknown.blocksWindowDispatch)
        #expect(try Data(contentsOf:journal) == bytes)
    }
    @Test func concurrentShutdownWaitersShareTheDrainAndAFailedQuitCanRetry() async {
        let shutdown = StageWindowShutdownPreparation()
        let started = AsyncStream<Void>.makeStream()
        var finish: CheckedContinuation<Bool, Never>?
        var drains = 0
        let first = shutdown.prepare {
            drains += 1
            return await withCheckedContinuation { continuation in
                finish = continuation
                started.continuation.yield(())
            }
        }
        let concurrent = shutdown.prepare {
            drains += 1
            Issue.record("A concurrent quit must share the in-flight drain")
            return true
        }
        // The lane is claimed synchronously, before either caller can suspend.
        #expect(shutdown.ownsLane)
        var iterator = started.stream.makeAsyncIterator()
        _ = await iterator.next()
        finish?.resume(returning: false)
        #expect(!(await first.value))
        #expect(!(await concurrent.value))
        #expect(drains == 1 && !shutdown.ownsLane)

        let retry = shutdown.prepare { drains += 1; return true }
        let repeated = shutdown.prepare { Issue.record("The retry is already running"); return false }
        #expect(await retry.value)
        #expect(await repeated.value)
        #expect(drains == 2 && shutdown.ownsLane)
        let committed = shutdown.prepare { Issue.record("A confirmed quit must stay closed"); return false }
        #expect(await committed.value)
        #expect(drains == 2 && shutdown.ownsLane)
        started.continuation.finish()
    }
    @Test func failedShutdownRetainsTheOriginalColdOwnerAndBlocksNewWindowWrites() async throws {
        let profile = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: profile) }
        let environment = StageEngineEnvironment(osBuild: "fixture", engineRevision: String(repeating: "a", count: 40),
            hostCDHash: String(repeating: "b", count: 40), hardware: "fixture", topology: "display",
            windowClass: "ordinary-standard", sipEnabled: true)
        let owner = StageEngineOwner(spacesCandidate: environment, generation: UUID(), evidence: UUID())
        var ledger = StageGroupCoordinator.Ledger()
        ledger.owner = owner
        let journal = profile.appendingPathComponent("stage-visibility-v1.json")
        let bytes = try JSONEncoder().encode(ledger)
        try bytes.write(to: journal)
        let store = StageGroupStore(profile: profile), host = StageWindowEngineHost(profile: profile, store: store)

        #expect(!(await host.prepareForShutdown()))
        #expect(!(await host.prepareForShutdown()))

        #expect(host.holdsDispatch && host.blocksWindowDispatch)
        #expect(host.coldOpeningCurrent() == nil)
        #expect(try Data(contentsOf: journal) == bytes)
        #expect(try StageGroupCoordinator(store: store, profile: profile).retainedOwner == owner)
    }

    private func watchedArrival() throws -> (store: StageGroupStore, baseline: StageGroupStore.ArrivalBaseline,
                                             created: StageWindowState) {
        let scope = StageGroupScope(display: UUID(), nativeSpace: UUID()), generation = UUID()
        let source = NativeSpaceWindow(pid: 401, birth: 3_000, number: 1)
        let sibling = NativeSpaceWindow(pid: 402, birth: 4_000, number: 2)
        let created = NativeSpaceWindow(pid: source.pid, birth: source.birth, number: 3)
        let frame = SurfaceRect(x: 40, y: 50, width: 600, height: 400)
        let visible = StageWindowState(window: source, lifetime: UUID(), frame: frame, visibility: .visible)
        let hidden = StageWindowState(window: sibling, lifetime: UUID(), frame: frame,
                                      visibility: .stageSpace, hiddenSpaceID: 99)
        let store = StageGroupStore(profile: nil)
        try store.observe([visible, hidden].map {
            .init(display: scope.display, identity: $0.window, lifetime: $0.lifetime, nativeSpace: scope.nativeSpace)
        })
        let group = try #require(store.groups(in: scope).first { $0.members.first?.windowHint == source })
        let member = try #require(group.members.first)
        try store.commitActivity(group.id, preferred: member.id, in: scope, expected: store.directory)
        let sample = StageWindowSample(scope: scope, generation: generation, sequence: 1,
            workArea: .init(x: 0, y: 23, width: 1200, height: 720),
            windows: [source: visible, sibling: hidden], focus: source, nativeID: 5)
        return (store, try #require(store.arrivalBaseline(sample)),
                .init(window: created, lifetime: UUID(), frame: frame, visibility: .visible))
    }

    @Test(arguments: ["absent", "ownership", "incomplete"])
    func anUnqualifiedCreationCannotAdmitOrReleaseTheOriginalGroup(_ failure: String) async throws {
        let context = try watchedArrival(), original = context.store.directory
        var candidateReads = 0, arrivalProofs = 0
        let admitted = try await StageWindowEngineWitness.consumeCandidateArrival(receiver: { () throws -> StageWindowState? in
            candidateReads += 1
            switch failure {
            case "ownership": throw StageSwitchError.ownership
            case "incomplete": throw StageSwitchError.incomplete
            default: return nil
            }
        }, record: { candidate in
            arrivalProofs += 1
            Issue.record("An unqualified AX creation cannot reach group admission")
            return candidate.window == context.created.window
        })
        #expect(!admitted && candidateReads == 1 && arrivalProofs == 0)
        #expect(context.store.directory == original)
        #expect(context.store.activeGroup(in: context.baseline.sample.scope) == context.baseline.group)
        // Returning false supplies no original-window evidence. The idle caller
        // must still execute its full physical read; even the same ownership
        // error there remains a real failure, not another ignored creation.
        var originalReads = 0, caught: StageSwitchError?
        do {
            _ = try await StageWindowEngineHost.readIdleGroup(scope: context.baseline.sample.scope,
                current: { true }, retains: { _ in false }, readDirectory: { nil }, read: {
                    originalReads += 1
                    throw StageSwitchError.ownership
                })
        } catch { caught = error as? StageSwitchError }
        #expect(originalReads == 1 && caught == .ownership)
        #expect(context.store.directory == original)
    }

    @Test(arguments: ["source-newWorkspace", "created-newWorkspace", "source-joinExisting", "created-joinExisting"])
    func originalArrivalBaselineSurvivesACompleteReadWithTheNewWindowsFocus(_ choice: String) async throws {
        let context = try watchedArrival(), store = context.store, baseline = context.baseline
        let original = baseline.sample, target = context.created, scope = original.scope
        let focus = choice.hasPrefix("created") ? target.window : baseline.source
        func sample(_ sequence: UInt64, _ windows: [NativeSpaceWindow: StageWindowState]) -> StageWindowSample {
            .init(scope: scope, generation: original.generation, sequence: sequence,
                  workArea: original.workArea, windows: windows, focus: focus, nativeID: original.nativeID)
        }
        let idle = sample(2, original.windows)
        // The new surface is deliberately outside the old control roster. Its
        // complete directory alone neither creates a member nor grants control.
        let unchanged = store.directory
        try store.observe([.init(display: scope.display, identity: target.window, lifetime: target.lifetime,
                                nativeSpace: scope.nativeSpace)], preserving: scope.display)
        #expect(store.directory == unchanged)
        #expect(StageWindowEngineWitness.retainsArrivalBaseline(baseline, latest: idle,
                                                               in: store, generation: original.generation))
        if focus == target.window { #expect(store.arrivalBaseline(idle) == nil) }
        #expect(store.directory == unchanged)

        var observed = original.windows
        observed[target.window] = target
        let placement: NewWindowPlacement = choice.hasSuffix("joinExisting") ? .joinExisting : .newWorkspace
        let admitted = try await StageWindowEngineWitness.consumeCandidateArrival(receiver: { target }, record: { candidate in
            try store.recordCreatedWindow(candidate.window, since: baseline,
                first: sample(3, observed), second: sample(4, observed), placement: placement)
            return true
        })
        #expect(admitted)
        let groups = store.groups(in: scope)
        let destination = try #require(groups.first { $0.members.contains { $0.windowHint == target.window } })
        #expect(destination.needsAutomaticLayout == true)
        if placement == .joinExisting {
            #expect(destination.id == baseline.group && groups.count == 2)
            #expect(destination.members.map(\.windowHint) == [baseline.source, target.window])
            if focus == target.window { #expect(destination.selectedMember == destination.members.last?.id) }
        } else {
            #expect(destination.id != baseline.group && groups.count == 3)
            #expect(destination.members.map(\.windowHint) == [target.window])
        }
        #expect(!StageWindowEngineWitness.retainsArrivalBaseline(baseline, latest: idle,
                                                                in: store, generation: original.generation))
    }

    @Test(arguments: ["missing", "owner", "sampleOwner", "scope", "home", "workArea", "older",
                      "frame", "lifetime", "visibility", "hiddenMembership", "removed", "added", "directory", "activity"])
    func anArrivalCannotReuseAChangedOriginalRosterOrOwner(_ change: String) throws {
        let context = try watchedArrival(), store = context.store, baseline = context.baseline
        let original = baseline.sample
        var scope = original.scope, generation = original.generation, owner = original.generation
        var sequence = original.sequence + 1, home = original.nativeID, work = original.workArea
        var windows = original.windows
        switch change {
        case "missing": break
        case "owner": owner = UUID()
        case "sampleOwner": generation = UUID()
        case "scope": scope = .init(display: scope.display, nativeSpace: UUID())
        case "home": home = 6
        case "workArea": work = .init(x: 0, y: 23, width: 1201, height: 720)
        case "older": sequence = 0
        case "frame": windows[baseline.source]?.frame = .init(x: 41, y: 50, width: 600, height: 400)
        case "lifetime":
            let previous = try #require(windows[baseline.source])
            windows[baseline.source] = .init(window: baseline.source, lifetime: UUID(), frame: previous.frame, visibility: .visible)
        case "visibility": windows[baseline.source]?.visibility = .minimized
        case "hiddenMembership":
            let hidden = try #require(windows.values.first { $0.visibility == .stageSpace })
            windows[hidden.window]?.hiddenSpaceID = 100
        case "removed": windows.removeValue(forKey: baseline.source)
        case "added": windows[context.created.window] = context.created
        case "directory":
            try store.observe([.init(display: scope.display, identity: context.created.window,
                lifetime: context.created.lifetime, nativeSpace: scope.nativeSpace)])
        case "activity": try store.withdrawActivity(in: [scope])
        default: Issue.record("Unknown arrival mutation")
        }
        let latest = StageWindowSample(scope: scope, generation: generation, sequence: sequence, workArea: work,
            windows: windows, focus: context.created.window, nativeID: home)
        #expect(!StageWindowEngineWitness.retainsArrivalBaseline(baseline, latest: change == "missing" ? nil : latest,
                                                                in: store, generation: owner))
    }

    private func directlyFocusedCreation(sameApplication: Bool = false) throws ->
        (store: StageGroupStore, baseline: StageGroupStore.ArrivalBaseline, created: StageWindowState) {
        let context = try watchedArrival(), store = context.store, old = context.baseline.sample
        let source = context.baseline.source, sourceState = try #require(old.windows[source])
        let other = NativeSpaceWindow(pid: sameApplication ? source.pid : 403,
            birth: sameApplication ? source.birth : 5_000, number: 4)
        let otherState = StageWindowState(window: other, lifetime: UUID(), frame: sourceState.frame, visibility: .visible)
        let otherWindow = StageGroupWindow(display: old.scope.display, identity: other, lifetime: otherState.lifetime,
            nativeSpace: old.scope.nativeSpace)
        try store.observe([otherWindow])
        try store.join(otherWindow, to: .init(display: old.scope.display, identity: source, lifetime: sourceState.lifetime,
            nativeSpace: old.scope.nativeSpace))
        let group = try #require(store.groups(in: old.scope).first { $0.id == context.baseline.group })
        let member = try #require(group.members.first { $0.windowHint == other })
        try store.commitActivity(group.id, preferred: member.id, in: old.scope, expected: store.directory)
        var originals = old.windows; originals[other] = otherState
        let before = StageWindowSample(scope: old.scope, generation: old.generation, sequence: 2,
            workArea: old.workArea, windows: originals, focus: other, nativeID: old.nativeID)
        let baseline = try #require(store.observedCreationBaseline(before, source: source))
        #expect(baseline.sample.focus == other && baseline.source == source && baseline.requiresCreatedFocus)
        return (store, baseline, context.created)
    }

    @Test(arguments: [false, true])
    func aRealCreationNoticeSurvivesDirectFocusChangesWithoutInventingTheOldFocus(_ sameApplication: Bool) throws {
        let context = try directlyFocusedCreation(sameApplication: sameApplication), baseline = context.baseline
        let before = baseline.sample, created = context.created
        // A0/B0 or same-app A0/A1/A0 can occur before the next idle read. The
        // actual preceding sample stays unchanged; the event's two new reads
        // prove the real newly focused receiver instead.
        #expect(StageWindowEngineWitness.retainsArrivalBaseline(baseline, latest: before,
            in: context.store, generation: before.generation))
        var windows = before.windows; windows[created.window] = created
        func sample(_ sequence: UInt64) -> StageWindowSample {
            .init(scope: before.scope, generation: before.generation, sequence: sequence,
                workArea: before.workArea, windows: windows, focus: created.window, nativeID: before.nativeID)
        }
        try context.store.recordCreatedWindow(created.window, since: baseline, first: sample(3), second: sample(4),
                                             placement: .joinExisting)
        let group = try #require(context.store.groups(in: before.scope).first { $0.id == baseline.group })
        #expect(group.members.count == 3)
        #expect(group.members.first { $0.id == group.selectedMember }?.windowHint == created.window)
        #expect(baseline.sample.focus != baseline.source)
    }

    @Test(arguments: ["background", "focusChanged", "homeChanged", "originalChanged"])
    func anObservedCreationCannotStealFocusOrSkipTheOriginalRosterProof(_ change: String) async throws {
        let context = try directlyFocusedCreation(), baseline = context.baseline, before = baseline.sample
        var windows = before.windows; windows[context.created.window] = context.created
        if change == "originalChanged" { windows[baseline.source]?.frame.x += 1 }
        let focus = change == "background" ? before.focus : context.created.window
        let first = StageWindowSample(scope: before.scope, generation: before.generation, sequence: 3,
            workArea: before.workArea, windows: windows, focus: focus, nativeID: before.nativeID)
        let second = StageWindowSample(scope: before.scope, generation: before.generation, sequence: 4,
            workArea: before.workArea, windows: windows, focus: change == "focusChanged" ? before.focus : focus,
            nativeID: change == "homeChanged" ? 6 : before.nativeID)
        let directory = context.store.directory
        var rejected = false
        do {
            _ = try await StageWindowEngineWitness.consumeCandidateArrival(receiver: { context.created }, record: { candidate in
                try context.store.recordCreatedWindow(candidate.window, since: baseline, first: first, second: second,
                                                     placement: .joinExisting)
                return true
            })
        } catch StageGroupError.staleBinding { rejected = true }
        #expect(rejected)
        #expect(context.store.directory == directory)
    }

    @Test func aSameAppFocusRoundTripCannotReuseAnInterruptedCreationSubscription() throws {
        let context = try watchedArrival(), baseline = context.baseline
        #expect(StageWindowEngineWitness.retainsArrivalBaseline(baseline, latest: baseline.sample,
            in: context.store, generation: baseline.sample.generation, subscriptionCurrent: true))
        #expect(!StageWindowEngineWitness.retainsArrivalBaseline(baseline, latest: baseline.sample,
            in: context.store, generation: baseline.sample.generation, subscriptionCurrent: false))
    }

    @Test func noPreferenceOrForgedSidecarCanReplacePinnedPhysicalSignerAndEvidenceID() throws {
        let key = P256.Signing.PrivateKey()
        let e = StageEngineEnvironment(osBuild:"26A428",engineRevision:String(repeating:"a",count:40),hostCDHash:String(repeating:"b",count:40),
            hardware:"fixture",topology:"display",windowClass:"ordinary-standard",sipEnabled:true)
        let q = StageEngineQualification(backend:.corner,environment:e,evidence:UUID(),checks:[.independentlyObserved:.pass])
        let data = try JSONEncoder().encode(q)
        let sig = try key.signature(for:data).derRepresentation
        let pin = StageWindowEngineAttestation.Pin(evidence:q.evidence,publicKeyDER:key.publicKey.derRepresentation)
        let good = try JSONEncoder().encode(StageWindowEngineAttestation.Envelope(version:1,payload:data,signature:sig))
        #expect(StageWindowEngineAttestation.verify(good,pin:pin) == q)
        #expect(!q.admits(e))
        #expect(StageWindowEngineAttestation.verify(data,pin:pin) == nil)
        #expect(StageWindowEngineAttestation.verify(good,pin:.init(evidence:UUID(),publicKeyDER:pin.publicKeyDER)) == nil)
        #expect(StageWindowEngineAttestation.verify(good,pin:.init(evidence:q.evidence,publicKeyDER:P256.Signing.PrivateKey().publicKey.derRepresentation)) == nil)
        let changed = try JSONEncoder().encode(StageWindowEngineAttestation.Envelope(version:1,payload:data+Data([32]),signature:sig))
        #expect(StageWindowEngineAttestation.verify(changed,pin:pin) == nil)
        #expect(StageWindowEngineHost.shipped.isEmpty)
    }
    @Test func geometryPermitIsBoundToItsExactCommandAndNeverGrantsReadbackOrOrdinaryWrite() {
        let request = OrdinaryWindowRequest(.stagePlace,pid:id.pid,launch:id.launch,bundle:"fixture",id:id,focusDeadline:5)
        let yes = NativeSpaceStepPermission(id:request.nonce,submittedSteps:1,proceed:true)
        #expect(yes.permitsFocus(request,after:1,now:3))
        #expect(!yes.permitsFocus(request,after:2,now:3))
        #expect(!yes.permitsFocus(request,after:1,now:6))
        for action in [OrdinaryWindowRequest.Action.stageRead,.write] {
            let other = OrdinaryWindowRequest(action,pid:id.pid,launch:id.launch,bundle:"fixture",id:id,focusDeadline:5)
            #expect(!NativeSpaceStepPermission(id:other.nonce,submittedSteps:0,proceed:true).permitsFocus(other,after:0,now:3))
        }
    }
}
