import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct StageHostIdleRefreshSchedulingTests {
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
