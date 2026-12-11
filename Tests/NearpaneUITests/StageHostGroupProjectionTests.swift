import Foundation
import Dispatch
import Testing
import NearpaneCore
@testable import NearpaneUI

private final class ProjectionReadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var windows = [UInt32]()
    private var progressed = false
    private var readOnMain = false
    func record(_ window: UInt32) { lock.withLock { windows.append(window) } }
    var requested: [UInt32] { lock.withLock { windows } }
    func finishRead(mainActorProgress: Bool, onMainThread: Bool) {
        lock.withLock { progressed = mainActorProgress; readOnMain = onMainThread }
    }
    var mainActorProgress: Bool { lock.withLock { progressed } }
    var readOnMainThread: Bool { lock.withLock { readOnMain } }
}

@MainActor private final class ProjectionReadIntent {
    var current = true
}

@MainActor struct StageHostGroupProjectionTests {
    @Test func anUnavailableGroupClickKeepsTheWorkSetAndOnlyAnExplicitMemberMayFocus() throws {
        var focusCount = 0
        #expect(throws: StageSwitchError.unavailable) {
            try StageSidebarSelection.group.withoutEngine { focusCount += 1 }
        }
        #expect(focusCount == 0)
        try StageSidebarSelection.member.withoutEngine { focusCount += 1 }
        #expect(focusCount == 1)
    }
    let display = UUID().uuidString, space = UUID(), rect = SurfaceRect(x: 24, y: 32, width: 320, height: 200)
    func window(_ n: UInt32, member: String = "4", membership: WindowMembership? = nil, rank: Int = 0) -> WindowObservation {
        .init(id: String(n), displayID: display, bounds: rect, membership: membership ?? .known(recordIDs: [member]), confidence: .unknown,
              metadata: .init(number: n, pid: 614, launchMicroseconds: 3400, element: nil, globalFrame: rect, frontToBack: rank,
                              minimized: nil, fullScreen: nil, isOnscreen: true, onActiveDesktop: true, overviewSpaceID: member))
    }
    func snapshot(_ windows: [WindowObservation], stage: Bool? = false, complete: Bool = true,
                  request: DesktopReadRequest? = nil, accessibility: AXReadStatus = .denied) -> DesktopSnapshot {
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime, screen = SurfaceRect(width: 900, height: 700)
        return .observed(request ?? .init(session: UUID(), revision: 5, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
            from: now, to: now, build: "fixture", topology: "fixture", consistent: true, separateSpaces: true,
            displays: [.init(id: display, frame: screen, rotationDegrees: 0, backingScale: 1, usable: screen)],
            scopes: [.init(id: "scope", displayID: display, records: [.init(id: "4", isCurrent: true, ordinaryUUID: space)])],
            windows: windows, evidence: .init(population: .workWindows, accessibility: accessibility, spaces: .observed, rows: [],
                   windowLimitReached: false, beganUptime: uptime, endedUptime: uptime, stageManagerEnabled: stage,
                   catalogComplete: complete))
    }
    func seen(_ n: UInt32, birth: UInt64 = 3400, bounds: SurfaceRect? = nil, member: UInt64 = 4) -> StageWindowPhysicalObservation {
        .init(id: .init(pid: 614, launch: birth, number: n, element: UUID()), frame: bounds ?? rect, membership: member,
              onscreen: true, minimized: false, focus: nil)
    }

    @Test func aMissingOrChangedDesktopCannotAuthorizeContinuationOrRecoveryOnAnotherDesktop() {
        let sample = snapshot([window(8)])
        func accepted(_ next: DesktopSnapshot?) -> Bool {
            StageWindowEngineWitness.homeCatalog(next, display: display, space: space,
                session: sample.sessionID, topology: sample.topologyFingerprint) != nil
        }
        #expect(accepted(sample))
        #expect(!accepted(nil))
        let next = DesktopReadRequest(session: sample.sessionID, revision: 6, parentPID: 1,
            fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        #expect(!accepted(snapshot([window(8)], stage: nil, request: next)))
        #expect(!accepted(snapshot([window(8)], stage: true, request: next)))
        #expect(!accepted(snapshot([window(8)], complete: false, request: next)))
        var changed = sample
        changed.topologyFingerprint = "other-display-configuration"
        #expect(!accepted(changed))
        changed = sample
        changed.sessionID = UUID()
        #expect(!accepted(changed))
        changed = sample
        changed.scopes = [.init(id: "scope", displayID: display, records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
        #expect(!accepted(changed))
        changed.scopes = [.init(id: "scope", displayID: display, records: [.init(id: "4", isCurrent: true, fullscreenUUID: space)])]
        #expect(!accepted(changed))
        #expect(accepted(sample))
    }

    @Test(arguments: [false, true])
    func anIncompleteBystanderRosterCanKeepAnIdleOwnerButNeverBecomeWindowProof(twoDisplays: Bool) throws {
        var previous = snapshot([window(8), window(9)], accessibility: .available)
        if twoDisplays {
            let other = UUID().uuidString
            previous.displays.append(.init(id: other, frame: .init(x: 900, width: 900, height: 700),
                rotationDegrees: 0, backingScale: 2, usable: .init(width: 900, height: 700)))
            previous.scopes.append(.init(id: "other-scope", displayID: other,
                records: [.init(id: "8", isCurrent: true, ordinaryUUID: UUID())]))
        }
        let request = DesktopReadRequest(session: previous.sessionID, revision: previous.revision + 1,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        var incomplete = snapshot([window(8)], complete: false, request: request, accessibility: .partial)
        incomplete.displays = previous.displays; incomplete.scopes = previous.scopes
        incomplete.native?.catalogIssues = ["windowRosterChanged"]
        let scope = StageGroupScope(display: try #require(UUID(uuidString: display)), nativeSpace: space)
        #expect(StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog(incomplete, after: previous,
            scope: scope, permissionsAvailable: true))
        #expect(incomplete.native?.catalogComplete == false && incomplete.windows.count == 1)
        #expect(StageWindowEngineWitness.homeCatalog(incomplete, display: display, space: space,
            session: previous.sessionID, topology: previous.topologyFingerprint) == nil)
        // The retention decision alone never creates a new owner or a group.
        let feed = CurrentDesktopWindows(read: { _ in throw StageSwitchError.unavailable }, sessionAvailable: { true }, fingerprint: { nil })
        #expect(!feed.stageEngine.retainsIdleOwnerDuringIncompleteCatalog(incomplete))
        #expect(feed.stageEngine.heldGroups.isEmpty)
    }

    @Test(arguments: ["permissions", "session", "revision", "topology", "geometry", "scale", "separateSpaces",
                      "home", "fullscreen", "unknownHome", "stageManager", "unknownStageManager", "spacesUnavailable",
                      "missingNative", "complete", "unknownCompleteness", "capped", "stale", "inconsistent", "incompleteBaseline"])
    func incompleteCatalogueRetentionStillRequiresTheSameProvenNativeEnvironment(_ change: String) throws {
        var previous = snapshot([window(8)], accessibility: .available)
        let request = DesktopReadRequest(session: previous.sessionID, revision: previous.revision + 1,
            parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        var next = snapshot([window(8)], stage: change == "unknownStageManager" ? nil : change == "stageManager",
            complete: change == "complete", request: request, accessibility: .partial)
        switch change {
        case "session": next.sessionID = UUID()
        case "revision": next.revision = previous.revision
        case "topology": next.topologyFingerprint = "changed"
        case "geometry", "scale":
            next.displays = [.init(id: display, frame: .init(x: change == "geometry" ? 1 : 0, width: 900, height: 700),
                rotationDegrees: 0, backingScale: change == "scale" ? 2 : 1, usable: .init(width: 900, height: 700))]
        case "separateSpaces": next.separateSpaces = false
        case "home": next.scopes = [.init(id: "scope", displayID: display,
            records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
        case "fullscreen": next.scopes = [.init(id: "scope", displayID: display,
            records: [.init(id: "4", isCurrent: true, fullscreenUUID: space)])]
        case "unknownHome": next.scopes = [.init(id: "scope", displayID: display, records: [])]
        case "spacesUnavailable": next.native?.spaces = .unavailable
        case "missingNative": next.native = nil
        case "unknownCompleteness", "capped":
            let native = try #require(next.native)
            next.native = .init(population: native.population, accessibility: native.accessibility, spaces: native.spaces,
                rows: native.rows, windowLimitReached: change == "capped", beganUptime: native.beganUptime,
                endedUptime: native.endedUptime, stageManagerEnabled: false,
                catalogComplete: change == "unknownCompleteness" ? nil : false)
        case "stale": next.freshness = .stale
        case "inconsistent": next.topologyConsistent = false
        case "incompleteBaseline": previous = next
        default: break
        }
        let scope = StageGroupScope(display: try #require(UUID(uuidString: display)), nativeSpace: space)
        #expect(!StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog(next, after: previous,
            scope: scope, permissionsAvailable: change != "permissions"))
        if change != "complete" {
            #expect(StageWindowEngineWitness.homeCatalog(next, display: display, space: space,
                session: previous.sessionID, topology: previous.topologyFingerprint) == nil)
        }
    }

    @Test func overlappingMembersRemainSelectableByIdentityUntilRemovedFromTheirGroup() async throws {
        let windows = [window(8, rank: 1), window(9, rank: 0)].map { observed in
            var confirmed = observed
            confirmed.metadata?.overviewOrdinaryRole = true
            confirmed.metadata?.minimized = false
            return confirmed
        }
        let feed = CurrentDesktopWindows(read: { request in await self.snapshot(windows, request: request, accessibility: .partial) },
                                         sessionAvailable: { true }, fingerprint: { 0 })
        feed.observe(true)
        defer { feed.observe(false) }
        let sample = try #require(await feed.readNow())
        let source = NativeSidebarDestination(session: sample.sessionID, topology: sample.topologyFingerprint,
                                             display: display, space: "4", uuid: space)
        let choices = StageGroupMemberChoice.rows(windows, source: source, lifetime: feed.lifetime(of:), name: { _ in "编辑器" })
        try #require(choices.count == 2)
        let first = choices[0], second = choices[1]
        #expect(first.window.bounds == second.window.bounds)
        #expect(choices.map(\.label) == ["编辑器 · 1", "编辑器 · 2"])
        #expect(choices.map(\.id.number) == [8, 9])
        #expect(!feed.stageEngine.offersGroupSelection(on: source))
        try feed.join(first.member, second.member, in: sample)
        let group = try #require(feed.groups.groups(in: .init(display: UUID(uuidString: display)!, nativeSpace: space)).first)
        #expect(feed.stillGroups(first.member, in: group.id, appearance: first.lifetime))
        #expect(feed.stillGroups(second.member, in: group.id, appearance: second.lifetime))
        #expect(!feed.stillGroups(first.member, in: group.id, appearance: UUID()))
        try feed.groups.detach(try #require(feed.groupWindow(first.member, in: sample)), from: group.id)
        #expect(!feed.stillGroups(first.member, in: group.id, appearance: first.lifetime))
        feed.invalidate()
        #expect(!feed.stillGroups(second.member, in: group.id, appearance: second.lifetime))
    }

    @Test(arguments: ["none", "unselectedFrame", "newInputDuringRead", "physicalFailure"])
    func aCurrentClickRebindsEveryLiveGroupOnlyAfterTwoUnchangedPhysicalReads(change: String) async throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        let scope = StageGroupScope(display: try #require(UUID(uuidString: display)), nativeSpace: space)
        let old = [UInt32(8), 9, 10].map {
            StageGroupWindow(display: scope.display, identity: .init(pid: 614, birth: 3400, number: $0),
                             lifetime: UUID(), nativeSpace: space)
        }
        let persisted = StageGroupStore(profile: profile)
        try persisted.observe(old)
        try persisted.join(old[1], to: old[0])
        let windows = old.enumerated().map { rank, saved in
            var w = window(saved.identity.number, rank: rank)
            w.metadata?.overviewOrdinaryRole = true
            w.metadata?.minimized = false
            w.metadata?.fullScreen = false
            return w
        }
        try #require(snapshot(windows, accessibility: .partial).isStructurallyValid)
        let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
        let feed = CurrentDesktopWindows(read: { request in await self.snapshot(windows, request: request, accessibility: .partial) },
                                         sessionAvailable: { true }, fingerprint: { 0 }, stageGroupProfile: profile,
                                         navigation: navigation)
        feed.observe(true)
        defer { feed.observe(false); navigation.setDispatchAvailable(false) }
        let sample = try #require(await feed.readNow())
        let source = NativeSidebarDestination(session: sample.sessionID, topology: sample.topologyFingerprint,
                                             display: display, space: "4", uuid: space)
        let member = try #require(NativeSidebarMember(windows[0], source: source))
        let appearance = try #require(feed.lifetime(of: member.key))
        let requested = try #require(feed.selectionGroup(member, in: sample))
        let directory = feed.groups.directory
        let current = try windows.map { w in
            let member = try #require(NativeSidebarMember(w, source: source))
            return try #require(feed.groupWindow(member, in: sample))
        }
        #expect(!feed.stageEngine.holdsDispatch && feed.visibleGroups(in: sample, on: sample.displays[0]).isEmpty)
        #expect(current.allSatisfy(feed.groups.needsRebinding))
        #expect(zip(old, current).allSatisfy { pair in pair.0.lifetime != pair.1.lifetime })
        var reads = [UInt32]()
        var visits = [UInt32: Int](), activeReads = 0
        var finishedFirstRound = Set<UInt32>()
        var roundWaiters = [CheckedContinuation<Void, Never>]()
        var inputIsCurrent = true
        // The opening belongs to one current click. Its observer must yield to
        // that actual navigation job until preparation and reuse both finish.
        let outcome: Result<Void, Error> = await withCheckedContinuation { continuation in
            navigation.submit(stage: true, needsInitialObservation: true, holdsObserverAdmissionUntilCompletion: true,
                              outcome: { continuation.resume(returning: $0) }) { token in
                do {
                    let fresh = try await feed.prepareGroupSelection(member, group: requested, appearance: appearance,
                        current: { inputIsCurrent && navigation.isCurrent(token) }) { key, home in
                        #expect(home.uuid == space && home.record == "4")
                        visits[key.number, default: 0] += 1
                        let round = visits[key.number]!
                        if round == 2 { #expect(finishedFirstRound == Set([8, 9, 10])) }
                        reads.append(key.number)
                        activeReads += 1
                        defer {
                            activeReads -= 1
                            if round == 1 { finishedFirstRound.insert(key.number) }
                        }
                        // All three real-reader stand-ins must enter the same round;
                        // no second directory/round may begin while any is pending.
                        await withCheckedContinuation { continuation in
                            roundWaiters.append(continuation)
                            if roundWaiters.count == 3 {
                                #expect(activeReads == 3)
                                let waiting = roundWaiters
                                roundWaiters.removeAll()
                                for pending in waiting { pending.resume() }
                            }
                        }
                        let unselectedSecondRead = key.number == 10 && round == 2
                        if change == "newInputDuringRead", unselectedSecondRead { inputIsCurrent = false }
                        if change == "physicalFailure", unselectedSecondRead { throw StageSwitchError.incomplete }
                        let changed = change == "unselectedFrame" && unselectedSecondRead
                        return seen(key.number, bounds: changed ? .init(x: 25, y: 32, width: 320, height: 200) : rect)
                    }
                    #expect(change == "none")
                    #expect(fresh.revision > sample.revision)
                    #expect(current.allSatisfy { !feed.groups.needsRebinding($0) })
                    #expect(feed.visibleGroups(in: fresh, on: fresh.displays[0]).count == 3)
                    // The returned-selection path carries its just-verified directory
                    // through preparation without another native or binding read.
                    let preparedRevision = feed.revision
                    var preparationReads = 0
                    feed.didBeginAfterActionRead = { _, _ in preparationReads += 1 }
                    defer { feed.didBeginAfterActionRead = nil }
                    let prepared = try await feed.prepareGroupSelection(member, group: requested, appearance: appearance,
                        opening: fresh, current: { navigation.isCurrent(token) }) { _, _ in
                        Issue.record("Already bound selection unexpectedly repeated cold binding")
                        return nil
                    }
                    #expect(prepared == fresh && feed.revision == preparedRevision)
                    await #expect(throws: StageSwitchError.interrupted) {
                        try await feed.prepareGroupSelection(member, group: requested, appearance: appearance,
                            opening: sample, current: { true })
                    }
                    await #expect(throws: StageSwitchError.interrupted) {
                        try await feed.prepareGroupSelection(member, group: requested, appearance: appearance,
                            opening: fresh, current: { false })
                    }
                    await #expect(throws: StageSwitchError.interrupted) {
                        try await feed.prepareGroupSelection(member, group: requested, appearance: UUID(),
                            opening: fresh, current: { navigation.isCurrent(token) })
                    }
                    // Reuse and rejected old intents must not start another
                    // foreground preparation read inside this same click.
                    #expect(preparationReads == 0)
                } catch {
                    #expect(change != "none" && error is StageSwitchError, "Group preparation failed: \(error)")
                    #expect(current.allSatisfy(feed.groups.needsRebinding))
                }
            }
        }
        try outcome.get()
        #expect(reads.count == 6 && reads.prefix(3).sorted() == [8, 9, 10] && reads.suffix(3).sorted() == [8, 9, 10])
        #expect(activeReads == 0 && roundWaiters.isEmpty)
        #expect(feed.groups.directory == directory && !feed.stageEngine.holdsDispatch)
    }

    @Test func actualHostEvidenceSuppliesAGroupProjectionWithoutChangingTheReaderReceipt() async throws {
        let raw = snapshot([window(8), window(9), window(10), window(11, member: "5")])
        let probe = ProjectionReadProbe(), observation = seen(8), expectedDisplay = display, expectedSpace = space
        let copy = try #require(await StageWindowEngineHost.projectGroups(raw) { key, home in
            probe.record(key.number)
            #expect(home.display == expectedDisplay && home.uuid == expectedSpace && home.record == "4")
            switch key.number { case 8: return observation; case 9: return nil; default: throw StageSwitchError.incomplete }
        })
        #expect(probe.requested == [8, 9, 10])
        #expect(raw.native?.accessibility == .denied && raw.windows[0].metadata?.overviewOrdinaryRole == nil)
        #expect(copy.native?.accessibility == .partial && copy.isCurrentDesktopWindow(copy.windows[0]))
        #expect(copy.windows[1].metadata?.overviewOrdinaryRole == false && !copy.isCurrentDesktopWindow(copy.windows[1]))
        #expect(copy.windows[2].metadata?.overviewOrdinaryRole == nil && !copy.isCurrentDesktopWindow(copy.windows[2]))
        #expect(copy.windows[3] == raw.windows[3])
    }

    @Test func directoryReadsWithoutAParkedWindowOrWriterAndPreservesAlreadyVerifiedRows() async throws {
        var raw = snapshot([window(8), window(9)])
        raw.native?.accessibility = .partial
        raw.windows[0].metadata?.overviewOrdinaryRole = true
        raw.windows[0].metadata?.minimized = false
        let observation = seen(9)
        let projection = try #require(await StageWindowEngineHost.projectGroups(raw) { key, _ in
            #expect(key.number == 9)
            return observation
        })
        #expect(projection.windows[0] == raw.windows[0])
        #expect(projection.windows.allSatisfy(projection.isCurrentDesktopWindow))
        #expect(!StageWindowEngineHost.needsDirectoryRead(projection))
        #expect(raw.windows[1].metadata?.overviewOrdinaryRole == nil)
    }

    @Test func interruptedDirectoryReadCannotPublishPartialHistoryOrQueryAnotherWindow() async {
        let raw = snapshot([window(8), window(9)])
        let probe = ProjectionReadProbe(), observation = seen(8)
        let result = await StageWindowEngineHost.projectGroups(raw, current: { probe.requested.isEmpty }) { key, _ in
            probe.record(key.number)
            return observation
        }
        #expect(result == nil && probe.requested == [8])
    }

    @Test(.timeLimit(.minutes(1))) func aPhysicalDirectoryReadAllowsMainActorProgressBeforeReturning() async throws {
        let raw = snapshot([window(8)]), observation = seen(8), probe = ProjectionReadProbe()
        let delivered = DispatchSemaphore(value: 0)
        let result = await StageWindowEngineHost.projectGroups(raw) { _, _ in
            // An on-main regression fails without blocking input delivery.
            guard !Thread.isMainThread else {
                probe.finishRead(mainActorProgress: false, onMainThread: true)
                return observation
            }
            Task { @MainActor in delivered.signal() }
            delivered.wait()
            probe.finishRead(mainActorProgress: true, onMainThread: false)
            return observation
        }
        #expect(probe.mainActorProgress && !probe.readOnMainThread)
        let projection = try #require(result)
        #expect(projection.isCurrentDesktopWindow(projection.windows[0]))
    }

    @Test(.timeLimit(.minutes(1))) func inputChangedDuringTheFinalPhysicalReadCannotPublishItsResult() async throws {
        let raw = snapshot([window(8)]), observation = seen(8), intent = ProjectionReadIntent()
        let (reads, entered) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let release = DispatchSemaphore(value: 0)
        defer { release.signal(); entered.finish() }
        let task = Task {
            await StageWindowEngineHost.projectGroups(raw, current: { intent.current }) { _, _ in
                let onMain = Thread.isMainThread
                entered.yield(onMain)
                // Never block the actor that must deliver the changed input.
                guard !onMain else { return observation }
                release.wait()
                return observation
            }
        }
        var begin = reads.makeAsyncIterator()
        let onMain = try #require(await begin.next())
        #expect(!onMain)
        // The final synchronous read has entered and cannot return until this
        // actor turn changes the input. Parallel suites impose no latency limit.
        intent.current = false
        release.signal()
        let result = await task.value
        #expect(!intent.current && result == nil)
    }

    @Test func foreignMembershipRebuiltWindowDisagreementAndNativeTakeoverWithholdTheCard() async throws {
        let raw = snapshot([window(8)])
        for mismatch in [seen(9), seen(8, birth: 3500), seen(8, member: 5), seen(8, bounds: .init(width: 30, height: 30))] {
            let copy = try #require(await StageWindowEngineHost.projectGroups(raw) { _, _ in mismatch })
            #expect(copy.native?.accessibility == .denied && !copy.isCurrentDesktopWindow(copy.windows[0]))
        }
        for stopped in [snapshot([window(8)], stage: true), snapshot([window(8)], stage: nil),
                        snapshot([window(8)], complete: false)] {
            #expect(await StageWindowEngineHost.projectGroups(stopped) { _, _ in Issue.record("Unexpected AX read"); return nil } == nil)
        }
    }

    @Test func theIndependentRawRosterRequiresUniqueCurrentKeysAndAKnownRole() throws {
        let a = window(8), b = window(9), remote = window(10, member: "5")
        let roster = try StageWindowEngineWitness.ordinaryRoster([a, b, remote], on: display, current: "4") { $0.number == 8 }
        #expect(roster.map(\.number) == [8])
        let unknown = window(9, membership: .unknown), sticky = window(9, membership: .known(recordIDs: ["4", "5"]))
        for invalid in [[a, a], [a, unknown], [a, sticky]] {
            #expect(throws: StageSwitchError.incomplete) {
                _ = try StageWindowEngineWitness.ordinaryRoster(invalid, on: display, current: "4") { _ in true }
            }
        }
        #expect(throws: StageSwitchError.incomplete) {
            _ = try StageWindowEngineWitness.ordinaryRoster([a], on: display, current: "4") { _ in throw StageSwitchError.incomplete }
        }
    }

    @Test func focusOnAnotherDisplayNeedsTwoInventoriesAndIndependentVisibleFocus() throws {
        let home = StageGroupScope(display: try #require(UUID(uuidString: display)), nativeSpace: space)
        let other = StageGroupScope(display: UUID(), nativeSpace: UUID())
        let key = NativeSpaceWindow(pid: 614, birth: 3400, number: 9)
        let remote = other.display.uuidString, frame = SurfaceRect(x: 924, y: 32, width: 320, height: 200)
        var first = snapshot([window(8)])
        first.displays.append(.init(id: remote, frame: .init(x: 900, width: 900, height: 700), rotationDegrees: 0, backingScale: 1,
                                    usable: .init(width: 900, height: 700)))
        first.scopes.append(.init(id: "right", displayID: remote, records: [.init(id: "16", isCurrent: true, ordinaryUUID: other.nativeSpace)]))
        first.windows.append(.init(id: "9", displayID: remote, bounds: rect, membership: .known(recordIDs: ["16"]), confidence: .unknown,
            metadata: .init(number: 9, pid: 614, launchMicroseconds: 3400, element: nil, globalFrame: frame, frontToBack: 1,
                            minimized: nil, fullScreen: nil, isOnscreen: true, onActiveDesktop: true, overviewSpaceID: "16")))
        var last = first
        last.revision += 1
        try #require(first.isStructurallyValid && last.isStructurallyValid)
        func read(_ snapshot: DesktopSnapshot, focus: NativeSpaceWindow?, visible: Bool = true) throws -> StageGroupScope {
            try StageWindowEngineWitness.foreignFocus(key, outside: home, first: first, last: snapshot) { id, place in
                #expect(id == key && place.display == remote && place.uuid == other.nativeSpace)
                return .init(id: .init(pid: 614, launch: 3400, number: 9, element: UUID()), frame: frame, membership: 16,
                             onscreen: visible, minimized: false, focus: focus)
            }
        }
        #expect(try read(last, focus: key) == other)
        #expect(throws: StageSwitchError.incomplete) { try read(last, focus: nil) }
        #expect(throws: StageSwitchError.incomplete) { try read(last, focus: key, visible: false) }
        #expect(throws: StageSwitchError.interrupted) { try read(first, focus: key) }
        last.windows.removeLast()
        #expect(throws: StageSwitchError.incomplete) { try read(last, focus: key) }
    }
}
