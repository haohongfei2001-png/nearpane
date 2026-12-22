import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct StageHostIdleRefreshSchedulingTests {
    @Test(arguments: [false, true], ["selection", "expiredDockObservation", "nativeMinimization"])
    func anIdleBoundaryChangeStopsBeforeArrivalButNeverHidesHealthFailure(_ healthFails: Bool, _ interruption: String) async throws {
        let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
        let idle = try #require(navigation.idleGeneration), epoch = navigation.ownershipEpoch
        var finishHealth: CheckedContinuation<Void, Never>?
        var idleReads = 0, foregroundReads = 0, caught: StageSwitchError?, nativeOwnsRead = false
        let refresh = Task {
            do {
                guard try await StageWindowEngineHost.checkIdleHealth(in: navigation, generation: idle, epoch: epoch,
                    current: { !nativeOwnsRead }, check: {
                    await withCheckedContinuation { finishHealth = $0 }
                    if healthFails { throw StageSwitchError.unavailable }
                }) else { return }
                // Arrival admission and the ordinary physical read both belong
                // after HEALTH's independently checked idle boundary.
                idleReads += 1
            } catch { caught = error as? StageSwitchError }
        }
        while finishHealth == nil { await Task.yield() }
        if interruption == "selection" {
            navigation.submit(stage: true, userActivity: false) { token in
                try await StageWindowEngineHost.waitForIdleRefresh(refresh) { navigation.isCurrent(token) }
                if let caught { throw caught }
                foregroundReads += 1
            }
            #expect(navigation.generation != idle && navigation.ownershipEpoch == epoch)
        } else if interruption == "expiredDockObservation" {
            navigation.setDispatchAvailable(false)
            #expect(navigation.ownershipEpoch != epoch && navigation.idleGeneration == nil)
        } else {
            // The original native transition owns the next read without a new
            // sidebar choice or lost session. An already issued HEALTH still
            // finishes and must report its actual failure.
            nativeOwnsRead = true
            #expect(navigation.idleGeneration == idle && navigation.ownershipEpoch == epoch)
        }
        finishHealth?.resume()
        await refresh.value
        while navigation.isDispatching { await Task.yield() }
        #expect(idleReads == 0)
        #expect(foregroundReads == (!healthFails && interruption == "selection" ? 1 : 0))
        #expect(caught == (healthFails ? .unavailable : nil))
    }

    @Test func anOriginalMinimizationCanReplaceAnUnstartedIdleHealthRead() async throws {
        let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
        let idle = try #require(navigation.idleGeneration)
        var issued = false
        let continued = try await StageWindowEngineHost.checkIdleHealth(in: navigation, generation: idle,
            epoch: navigation.ownershipEpoch, current: { false }, check: { issued = true })
        #expect(!continued && !issued)
    }

    @Test(arguments: [false, true], ["current", "input", "owner", "environment"])
    func visibleSelectionWaitsForTheOriginalIdleTaskBeforeReadingItsDirectory(idleThrows: Bool, change: String) async throws {
        let originalInput = UUID(), originalOwner = UUID(), originalEnvironment = UUID()
        var input = originalInput, owner = originalOwner, environment = originalEnvironment
        var finishRead: CheckedContinuation<Void, Never>?
        var events = [String](), handledInterruption = false, reads = 0
        let idle = Task {
            do {
                await withCheckedContinuation { finishRead = $0 }
                if idleThrows { throw StageSwitchError.interrupted }
            } catch { handledInterruption = true }
            if change == "input" { input = UUID() }
            if change == "owner" { owner = UUID() }
            if change == "environment" { environment = UUID() }
            events.append("idle ended")
        }
        while finishRead == nil { await Task.yield() }
        let selection = Task {
            events.append("selection waiting")
            try await StageWindowEngineHost.waitForIdleRefresh(idle) {
                input == originalInput && owner == originalOwner && environment == originalEnvironment
            }
            // This is the existing foreground directory request. No cached
            // result from the completed idle task is used by the new input.
            reads += 1
            events.append("fresh directory")
        }
        while events.isEmpty { await Task.yield() }
        #expect(events == ["selection waiting"] && reads == 0)
        finishRead?.resume()
        var caught: StageSwitchError?
        do { try await selection.value } catch { caught = error as? StageSwitchError }
        #expect(handledInterruption == idleThrows)
        if change == "current" {
            #expect(caught == nil && reads == 1)
            #expect(events == ["selection waiting", "idle ended", "fresh directory"])
        } else {
            #expect(caught == .interrupted && reads == 0)
            #expect(events == ["selection waiting", "idle ended"])
        }
    }

    @Test(arguments: ["success", "interrupted", "incomplete", "ownership", "unavailable", "missingDirectory"], [false, true])
    func aNewSelectionOrOriginalMinimizationDuringTheIdleAwaitNeverHidesReadFailures(_ outcome: String,
        nativeMinimization: Bool) async throws {
        let fixture = StageHostGroupProjectionTests()
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let sample = StageWindowSample(scope: scope, generation: UUID(), sequence: 70,
            workArea: fixture.rect, windows: [:], focus: nil, nativeID: 4)
        let navigation = NativeSidebarNavigation()
        let idle = try #require(navigation.idleGeneration)
        var finishRead: CheckedContinuation<Void, Never>?
        var superseded = false, currentCalls = 0, reads = 0, directories = 0, nativeOwnsRead = false
        var caught: StageSwitchError?, events = [String]()
        let originalRead = Task {
            do {
                let result = try await StageWindowEngineHost.readIdleGroup(scope: scope, current: {
                    currentCalls += 1
                    if navigation.idleGeneration != idle || nativeOwnsRead { superseded = true }
                    return navigation.idleGeneration == idle && !nativeOwnsRead
                }, retains: { _ in true }, readDirectory: {
                    directories += 1
                    await withCheckedContinuation { finishRead = $0 }
                    return nil
                }, read: {
                    reads += 1
                    if outcome == "missingDirectory" {
                        throw StageWindowEngineWitness.IdleCatalogUnavailable(snapshot: fixture.snapshot([], complete: false))
                    }
                    await withCheckedContinuation { finishRead = $0 }
                    switch outcome {
                    case "interrupted": throw StageSwitchError.interrupted
                    case "incomplete": throw StageSwitchError.incomplete
                    case "ownership": throw StageSwitchError.ownership
                    case "unavailable": throw StageSwitchError.unavailable
                    default: return sample
                    }
                })
                #expect(result == nil)
            } catch { caught = error as? StageSwitchError }
            events.append("idle read completed")
        }
        while finishRead == nil { await Task.yield() }
        if nativeMinimization {
            nativeOwnsRead = true
            #expect(navigation.idleGeneration == idle)
        } else {
            navigation.submit(stage: true) { token in
                try await StageWindowEngineHost.waitForIdleRefresh(originalRead) { navigation.isCurrent(token) }
                events.append("new selection requires fresh proof")
            }
        }
        finishRead?.resume()
        await originalRead.value
        while navigation.isDispatching { await Task.yield() }
        let expected: StageSwitchError = switch outcome {
        case "incomplete": .incomplete
        case "ownership": .ownership
        case "unavailable": .unavailable
        default: .interrupted
        }
        #expect(caught == expected && superseded && currentCalls >= 2)
        #expect(reads == 1 && directories == (outcome == "missingDirectory" ? 1 : 0))
        #expect(events == (nativeMinimization ? ["idle read completed"] :
            ["idle read completed", "new selection requires fresh proof"]))
    }

    @Test(arguments: ["bystander", "closed", "replaced", "space", "input", "ownership"])
    func wallpaperReturnWaitsForTheNextObservationOnlyWithoutOriginalContradictions(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let previous = fixture.snapshot([fixture.window(8)], accessibility: .available)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        let key = NativeSpaceWindow(pid: 614, birth: 3400, number: 8)
        let state = StageWindowState(window: key, lifetime: UUID(), frame: fixture.rect, visibility: .visible)
        let expected = StageWindowSample(scope: scope, generation: UUID(), sequence: 70,
            workArea: fixture.rect, windows: [key: state], focus: key, nativeID: 4)
        var pending = fixture.snapshot([fixture.window(8)], complete: false,
            request: .init(session: previous.sessionID, revision: previous.revision + 1, parentPID: 1,
                fixtureWindows: nil, anchors: [], experimentalSpaces: false), accessibility: .partial)
        pending.native?.catalogIssues = ["windowRosterChanged", "windowIdentityOrBounds:pid=614,window=152"]
        switch change {
        case "closed": pending.windows = []
        case "replaced": pending.windows[0].metadata = .init(number: key.number, pid: key.pid,
            launchMicroseconds: key.birth + 1, element: nil, globalFrame: fixture.rect, frontToBack: 0,
            minimized: false, fullScreen: false, isOnscreen: true, onActiveDesktop: true, overviewSpaceID: "4")
        case "space": pending.scopes = [.init(id: "scope", displayID: fixture.display,
            records: [.init(id: "5", isCurrent: true, ordinaryUUID: UUID())])]
        default: break
        }
        var current = true, reads = 0, returned = false, completed: StageWindowSample?
        do {
            completed = try await StageWindowEngineHost.readIdleGroup(scope: scope, current: { current }, retains: {
                StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog($0, after: previous,
                    scope: scope, permissionsAvailable: true, retained: [key], preserving: expected.windows)
            }, read: {
                reads += 1
                if change == "input" { current = false }
                if change == "ownership" { throw StageSwitchError.ownership }
                throw StageWindowEngineWitness.IdleCatalogUnavailable(snapshot: pending)
            })
        } catch { returned = true }
        // The return-confirmation caller keeps the old group only for this
        // typed directory miss. It neither repeats the read nor confirms it.
        #expect(reads == 1 && completed == nil)
        #expect(returned == (change != "bystander"))
        if change == "bystander" {
            let nextObservation = try await StageWindowEngineHost.readIdleGroup(scope: scope,
                current: { current }, retains: { _ in false }, read: {
                    reads += 1
                    return expected
                })
            #expect(reads == 2 && nextObservation?.sequence == expected.sequence)
            #expect(nextObservation?.windows == expected.windows)
        }
    }

    @Test(arguments: ["complete", "recovered", "directoryStillMissing", "witnessStillMissing"])
    func aHealthyIdleReadKeepsItsOwnerAcrossOnlyOneDirectoryRetry(_ outcome: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let previous = fixture.snapshot([fixture.window(8)], accessibility: .available)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        @MainActor func directory(_ revision: UInt64, complete: Bool) -> DesktopSnapshot {
            fixture.snapshot(complete ? [fixture.window(8)] : [], complete: complete,
                request: .init(session: previous.sessionID, revision: revision, parentPID: 1,
                    fixtureWindows: nil, anchors: [], experimentalSpaces: false), accessibility: .partial)
        }
        let pending = directory(previous.revision + 1, complete: false)
        let key = NativeSpaceWindow(pid: 614, birth: 3400, number: 8)
        let expected = StageWindowSample(scope: scope, generation: UUID(), sequence: 70,
            workArea: fixture.rect, windows: [key: .init(window: key, lifetime: UUID(), frame: fixture.rect,
                visibility: .visible)], focus: key, nativeID: 4)
        var events = [String](), reads = 0
        let result = try await StageWindowEngineHost.readIdleGroup(scope: scope, current: { true }, retains: {
            StageWindowEngineWitness.retainsEnvironmentDuringIncompleteCatalog($0, after: previous,
                scope: scope, permissionsAvailable: true)
        }, readDirectory: {
            events.append("fresh directory")
            // A real directory request suspends before its new sample begins.
            // The empty synchronous fixture can otherwise share Date's clock
            // tick with the request boundary and correctly fail strict freshness.
            do { try await Task.sleep(for: .milliseconds(1)) } catch { return nil }
            return directory(previous.revision + 2, complete: outcome != "directoryStillMissing")
        }, read: {
            reads += 1; events.append("full witness")
            if reads == 1, outcome != "complete" {
                throw StageWindowEngineWitness.IdleCatalogUnavailable(snapshot: pending)
            }
            if outcome == "witnessStillMissing" {
                throw StageWindowEngineWitness.IdleCatalogUnavailable(
                    snapshot: directory(previous.revision + 3, complete: false))
            }
            return expected
        })
        switch outcome {
        case "complete": #expect(events == ["full witness"])
        case "directoryStillMissing": #expect(events == ["full witness", "fresh directory"])
        default: #expect(events == ["full witness", "fresh directory", "full witness"])
        }
        if outcome == "complete" || outcome == "recovered" {
            // Only the independently completed witness, never the refreshed
            // directory or previous sample, can verify the current group.
            #expect(result?.sequence == expected.sequence && result?.windows == expected.windows)
            #expect(result?.focus == key)
        } else { #expect(result == nil) }
        #expect(pending.native?.catalogComplete == false && pending.windows.isEmpty)
    }

    @Test(arguments: [false, true], [StageSwitchError.incomplete, .ownership, .interrupted, .unavailable])
    func aPhysicalOrSessionFailureIsNeverConvertedIntoIdleRetention(afterDirectoryRetry: Bool,
        failure: StageSwitchError) async throws {
        let fixture = StageHostGroupProjectionTests()
        let pending = fixture.snapshot([], complete: false)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        var reads = 0, directories = 0, caught: StageSwitchError?
        do {
            _ = try await StageWindowEngineHost.readIdleGroup(scope: scope, current: { true }, retains: { _ in true },
                readDirectory: {
                    directories += 1
                    // Match the asynchronous directory above. A same-tick
                    // fixture is stale and never exercises the physical retry.
                    do { try await Task.sleep(for: .milliseconds(1)) } catch { return nil }
                    return fixture.snapshot([fixture.window(8)], request: .init(session: pending.sessionID,
                        revision: pending.revision + 1, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false))
                }, read: {
                    reads += 1
                    if afterDirectoryRetry, reads == 1 {
                        throw StageWindowEngineWitness.IdleCatalogUnavailable(snapshot: pending)
                    }
                    throw failure
                })
        } catch { caught = error as? StageSwitchError }
        #expect(caught == failure)
        #expect(reads == (afterDirectoryRetry ? 2 : 1) && directories == (afterDirectoryRetry ? 1 : 0))
    }

    @Test(arguments: ["missing", "sameRevision", "session", "home", "topology", "display", "stageManager",
                      "stale", "superseded", "unknownCompleteness"])
    func theIdleDirectoryRetryCannotAuthorizeAChangedOrUnprovenEnvironment(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let pending = fixture.snapshot([], complete: false)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        var current = true, reads = 0, directories = 0, caught: StageSwitchError?
        do {
            _ = try await StageWindowEngineHost.readIdleGroup(scope: scope, current: { current }, retains: { _ in true },
                readDirectory: {
                    directories += 1
                    if change == "missing" { return nil }
                    // Each negative case must fail for the specified change.
                    do { try await Task.sleep(for: .milliseconds(1)) } catch { return nil }
                    var next = fixture.snapshot([fixture.window(8)], stage: change == "stageManager", request: .init(session: pending.sessionID,
                        revision: pending.revision + 1, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false))
                    switch change {
                    case "sameRevision": next.revision = pending.revision
                    case "session": next.sessionID = UUID()
                    case "home": next.scopes = [.init(id: "scope", displayID: fixture.display,
                        records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
                    case "topology": next.topologyFingerprint = "changed"
                    case "display": next.displays = [.init(id: fixture.display, frame: .init(width: 1000, height: 700),
                        rotationDegrees: 0, backingScale: 1, usable: .init(width: 1000, height: 700))]
                    case "stageManager": break
                    case "stale": next.sampledFrom = pending.sampledFrom
                    case "superseded": current = false
                    case "unknownCompleteness":
                        guard let native = next.native else { Issue.record("Missing fixture evidence"); return nil }
                        next.native = .init(population: native.population, accessibility: native.accessibility,
                            spaces: native.spaces, rows: native.rows, windowLimitReached: false,
                            beganUptime: native.beganUptime, endedUptime: native.endedUptime,
                            stageManagerEnabled: false, catalogComplete: nil)
                    default: Issue.record("Unknown idle-directory mutation")
                    }
                    return next
                }, read: {
                    reads += 1
                    throw StageWindowEngineWitness.IdleCatalogUnavailable(snapshot: pending)
                })
        } catch { caught = error as? StageSwitchError }
        #expect(caught == .interrupted && reads == 1 && directories == 1)
    }

    @Test(arguments: ["beforeRead", "afterRead", "noHealthyOwner"])
    func anIdleMissCannotRefreshWithoutItsOriginalHealthyOwnerAndIntent(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let pending = fixture.snapshot([], complete: false)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        var current = change != "beforeRead", reads = 0, directories = 0, rejected = false
        do {
            _ = try await StageWindowEngineHost.readIdleGroup(scope: scope, current: { current },
                retains: { _ in change != "noHealthyOwner" }, readDirectory: { directories += 1; return nil }, read: {
                    reads += 1
                    if change == "afterRead" { current = false }
                    throw StageWindowEngineWitness.IdleCatalogUnavailable(snapshot: pending)
                })
        } catch { rejected = true }
        #expect(rejected && directories == 0 && reads == (change == "beforeRead" ? 0 : 1))
    }

    @Test func anOrdinaryWarmSelectionWithoutIdleRetentionDoesNotReadAnotherDirectory() async throws {
        var reads = 0, intentChecks = 0
        let result = try await StageWindowEngineHost.readRetainedHeldCatalog(nil,
            scope: .init(display: UUID(), nativeSpace: UUID()), current: { intentChecks += 1; return true }, read: {
                reads += 1; return nil
            })
        #expect(result == nil && reads == 0 && intentChecks == 0)
    }

    @Test func aRetainedIdleMissGetsOneNewCompleteDirectoryWithinTheOriginalIntent() async throws {
        let fixture = StageHostGroupProjectionTests()
        let retained = fixture.snapshot([fixture.window(8)], complete: false)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        var reads = 0
        let fresh = try await StageWindowEngineHost.readRetainedHeldCatalog(retained, scope: scope, current: { true }, read: {
            reads += 1
            let request = DesktopReadRequest(session: retained.sessionID, revision: retained.revision + 1, parentPID: 1,
                fixtureWindows: nil, anchors: [], experimentalSpaces: false)
            return fixture.snapshot([fixture.window(8)], request: request)
        })
        #expect(reads == 1 && fresh?.native?.catalogComplete == true)
        #expect(fresh?.revision == retained.revision + 1 && fresh?.sessionID == retained.sessionID)
        #expect(retained.native?.catalogComplete == false)
    }

    @Test(arguments: ["missing", "incomplete", "sameRevision", "session", "home", "topology", "display", "stageManager", "stale", "superseded"])
    func theOneHeldRefreshCannotUseAnUnprovenDirectoryOrRetryIt(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let retained = fixture.snapshot([fixture.window(8)], complete: false)
        let scope = StageGroupScope(display: try #require(UUID(uuidString: fixture.display)), nativeSpace: fixture.space)
        var current = true, reads = 0
        await #expect(throws: StageSwitchError.interrupted) {
            _ = try await StageWindowEngineHost.readRetainedHeldCatalog(retained, scope: scope, current: { current }, read: {
                reads += 1
                if change == "missing" { return nil }
                let request = DesktopReadRequest(session: retained.sessionID, revision: retained.revision + 1, parentPID: 1,
                    fixtureWindows: nil, anchors: [], experimentalSpaces: false)
                var fresh = fixture.snapshot([fixture.window(8)], stage: change == "stageManager",
                    complete: change != "incomplete", request: request)
                switch change {
                case "incomplete", "stageManager": break
                case "sameRevision": fresh.revision = retained.revision
                case "session": fresh.sessionID = UUID()
                case "home":
                    fresh.scopes = [.init(id: "scope", displayID: fixture.display,
                        records: [.init(id: "4", isCurrent: true, ordinaryUUID: UUID())])]
                case "topology": fresh.topologyFingerprint = "changed"
                case "display":
                    fresh.displays = [.init(id: fixture.display, frame: .init(width: 1000, height: 700),
                        rotationDegrees: 0, backingScale: 1, usable: .init(width: 1000, height: 700))]
                case "stale": fresh.sampledFrom = retained.sampledFrom
                case "superseded": current = false
                default: Issue.record("Unknown held-directory mutation")
                }
                return fresh
            })
        }
        #expect(reads == 1)
        #expect(retained.native?.catalogComplete == false)
    }

    @Test func aSupersededHeldIntentCannotBeginItsOneDirectoryRead() async {
        let fixture = StageHostGroupProjectionTests()
        let retained = fixture.snapshot([fixture.window(8)], complete: false)
        var reads = 0
        await #expect(throws: StageSwitchError.interrupted) {
            _ = try await StageWindowEngineHost.readRetainedHeldCatalog(retained,
                scope: .init(display: UUID(), nativeSpace: fixture.space), current: { false }, read: {
                    reads += 1; return retained
                })
        }
        #expect(reads == 0)
    }

    @Test func idleVerificationCannotEnterSelectionPreparationOrCommitOrItsQueuedSuccessor() async {
        let lane = NativeSidebarNavigation()
        var preparation: CheckedContinuation<Void, Never>?
        var commit: CheckedContinuation<Void, Never>?
        var successor: CheckedContinuation<Void, Never>?
        var reads = [String]()
        lane.submit(stage: true) { _ in
            await withCheckedContinuation { preparation = $0 }
            await withCheckedContinuation { commit = $0 }
            // The engine can be idle again while the enclosing selection is
            // finishing. Queued input must still own the complete action lane.
            lane.whenIdle { reads.append("between choices") }
        }
        // submit owns the lane before the selection task gets its first turn.
        lane.whenIdle { reads.append("before preparation") }
        while preparation == nil { await Task.yield() }
        lane.whenIdle { reads.append("during fresh preflight") }
        #expect(reads.isEmpty)
        preparation?.resume()
        while commit == nil { await Task.yield() }
        lane.whenIdle { reads.append("during final commit") }
        lane.submit(stage: true) { _ in
            await withCheckedContinuation { successor = $0 }
        }
        commit?.resume()
        while successor == nil { await Task.yield() }
        lane.whenIdle { reads.append("during successor") }
        #expect(reads.isEmpty && lane.isDispatching)
        successor?.resume()
        while lane.isDispatching { await Task.yield() }
        lane.whenIdle { reads.append("settled idle verification") }
        #expect(reads == ["settled idle verification"])
    }

    @Test func aReadStartedWhileIdleStillFinishesBeforeSelectionFreshProof() async throws {
        let lane = NativeSidebarNavigation()
        var finishRead: CheckedContinuation<Void, Never>?
        var finishSelection: CheckedContinuation<Void, Never>?
        var existingRead: Task<Void, Never>?
        var events = [String]()
        lane.whenIdle {
            existingRead = Task {
                await withCheckedContinuation { finishRead = $0 }
                events.append("prior read completed")
            }
        }
        let read = try #require(existingRead)
        while finishRead == nil { await Task.yield() }
        lane.submit(stage: true) { _ in
            // chooseHeld and groupChoice drain the previously started task;
            // the admission gate does not cancel or bypass this observation.
            await read.value
            events.append("selection fresh proof")
            await withCheckedContinuation { finishSelection = $0 }
        }
        lane.whenIdle { events.append("racing second idle read") }
        #expect(events.isEmpty && !read.isCancelled)
        finishRead?.resume()
        while finishSelection == nil { await Task.yield() }
        lane.whenIdle { events.append("racing third idle read") }
        #expect(events == ["prior read completed", "selection fresh proof"])
        finishSelection?.resume()
        while lane.isDispatching { await Task.yield() }
        lane.whenIdle { events.append("next idle read") }
        #expect(events == ["prior read completed", "selection fresh proof", "next idle read"])
    }
}
