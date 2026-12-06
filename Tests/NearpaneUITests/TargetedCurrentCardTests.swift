import Foundation
import NearpaneCore
@testable import NearpaneUI
import Testing

@MainActor struct TargetedCurrentCardTests {
    let session = UUID(), display = UUID().uuidString, current = UUID(), other = UUID()
    let topology = String(repeating: "b", count: 64), now = Date()
    let frame = SurfaceRect(x: 50, y: 60, width: 300, height: 210)

    func snapshot(stage: Bool? = false, visible: Bool = true, role: Bool = true, shared: Bool = false,
                  screens: Int = 1, desk: UUID? = nil, reordered: Bool = false, birth: UInt64 = 746) -> DesktopSnapshot {
        let window = WindowObservation(id: "test-window", displayID: display, bounds: frame,
            membership: .known(recordIDs: shared ? ["41","53"] : ["41"]), confidence: .unknown,
            metadata: .init(number: 75, pid: 17, launchMicroseconds: birth, element: nil, globalFrame: frame, frontToBack: 0,
                minimized: false, fullScreen: false, isOnscreen: visible, onActiveDesktop: visible, overviewSpaceID: "41",
                overviewIsPresented: true, overviewOrdinaryRole: role))
        let records = [SpaceRecord(id: "41", isCurrent: true, ordinaryUUID: desk ?? current),
                       SpaceRecord(id: "53", isCurrent: false, fullscreenUUID: other)]
        let screen = SurfaceRect(width: 1000, height: 700)
        return .observed(.init(session: session, revision: 1, parentPID: 1, fixtureWindows: nil, anchors: [], experimentalSpaces: false),
            from: now, to: now, build: "test", topology: topology, consistent: true, separateSpaces: true,
            displays: (0..<screens).map { .init(id: $0 == 0 ? display : UUID().uuidString, frame: screen,
                                                rotationDegrees: 0, backingScale: 2, usable: screen) },
            scopes: [.init(id: "scope", displayID: display, records: reordered ? records.reversed() : records)], windows: [window],
            evidence: .init(population: .workWindows, accessibility: .available, spaces: .observed, rows: [], windowLimitReached: false,
                            beganUptime: 99, endedUptime: 100, stageManagerEnabled: stage, catalogComplete: true))
    }

    private func card(_ snapshot: DesktopSnapshot) -> DesktopWindowTarget? { DesktopWindowTarget(snapshot.windows[0], in: snapshot) }

    @Test func onlyTheExactPublicCurrentOrdinaryCardUsesTheSignedTargetedRead() throws {
        let base = snapshot()
        let target = try #require(card(base))
        let scope = try #require(target.currentFocusScope)
        #expect(scope.desktop == OrdinaryDesktopIdentity(display: display, record: "41", uuid: current))
        #expect(scope.topology == topology)
        #expect(scope.order.map(\.id) == ["41", "53"])
        #expect(card(snapshot(screens: 2))?.currentFocusScope == nil)
        #expect(card(snapshot(stage: true))?.currentFocusScope == nil)
        #expect(card(snapshot(stage: nil))?.currentFocusScope == nil)
        #expect(card(snapshot(visible: false))?.currentFocusScope == nil)
        #expect(card(snapshot(role: false))?.currentFocusScope == nil)
        #expect(card(snapshot(shared: true))?.currentFocusScope == nil)
        #expect(target.remainsSelection(in: base, now: now, uptime: 101))
        #expect(!target.remainsSelection(in: snapshot(desk: UUID()), now: now, uptime: 101))
        #expect(!target.remainsSelection(in: snapshot(reordered: true), now: now, uptime: 101))
    }

    @Test func aFullReadIsNeverStartedForConfirmedOrContradictoryEvidence() async throws {
        let scope = try #require(card(snapshot())?.currentFocusScope)
        var fullReads = 0, readTargets = [OrdinaryFocusScope]()
        let actual = try await DesktopWindowSelection.resolveFocusScope(scope, current: { true }, inspect: {
            readTargets.append($0)
            return .confirmed
        }, fullRoster: { fullReads += 1 })
        #expect(actual == scope && readTargets == [scope] && fullReads == 0)
        await #expect(throws: OrdinaryWindowFailure.self) {
            _ = try await DesktopWindowSelection.resolveFocusScope(scope, current: { true }, inspect: { _ in .changed },
                                                                 fullRoster: { fullReads += 1 })
        }
        #expect(fullReads == 0)
        let fallback = try await DesktopWindowSelection.resolveFocusScope(scope, current: { true }, inspect: { _ in .fullRosterRequired },
                                                                         fullRoster: { fullReads += 1 })
        #expect(fallback == nil && fullReads == 1)
    }

    @Test func newerInputOrIncompleteFallbackCannotAuthorizeFocus() async throws {
        let scope = try #require(card(snapshot())?.currentFocusScope)
        var latest = true, fullReads = 0
        await #expect(throws: OrdinaryWindowFailure.self) {
            _ = try await DesktopWindowSelection.resolveFocusScope(scope, current: { latest }, inspect: { _ in
                latest = false
                return .confirmed
            }, fullRoster: { fullReads += 1 })
        }
        #expect(fullReads == 0)
        await #expect(throws: CancellationError.self) {
            _ = try await DesktopWindowSelection.resolveFocusScope(scope, current: { true }, inspect: { _ in .fullRosterRequired },
                                                                 fullRoster: { fullReads += 1; throw CancellationError() })
        }
        #expect(fullReads == 1)
    }

    private func member(in snapshot: DesktopSnapshot) throws -> NativeSidebarMember {
        try #require(NativeSidebarMember(snapshot.windows[0], source:
            .init(session: session, topology: topology, display: display, space: "41", uuid: current)))
    }

    @Test func coldFocusUsesTheSelectedDisplayAndKeepsTheWholeTopology() throws {
        var two = snapshot(screens: 2)
        let second = try #require(two.displays.last)
        two.scopes.append(.init(id: "second-scope", displayID: second.id,
            records: [.init(id: "65", isCurrent: true, ordinaryUUID: UUID())]))
        // The clicked display need not be the first screen or first inventory row.
        two.displays.reverse(); two.scopes.reverse()
        let selected = try member(in: two)
        let candidate = try #require(DesktopWindowSelection.coldFocusTarget(selected, in: two, now: now, uptime: 101))
        #expect(candidate.scope.desktop == .init(display: display, record: "41", uuid: current))
        #expect(candidate.scope.topology == two.topologyFingerprint)
        #expect(candidate.scope.physicalDisplay == two.displays.last)
        #expect(candidate.scope.separateSpaces == two.separateSpaces)
        #expect(candidate.scope.order.map(\.id) == ["41", "53"])
        #expect(two.displays.count == 2 && two.scopes.count == 2)

        var duplicateDisplay = two
        duplicateDisplay.displays.append(two.displays[1])
        #expect(DesktopWindowSelection.coldFocusTarget(selected, in: duplicateDisplay, now: now, uptime: 101) == nil)
        var duplicateScope = two
        duplicateScope.scopes.append(.init(id: "duplicate-target", displayID: display, records: two.scopes[1].records))
        #expect(DesktopWindowSelection.coldFocusTarget(selected, in: duplicateScope, now: now, uptime: 101) == nil)
        var changedTopology = two
        changedTopology.topologyFingerprint = String(repeating: "c", count: 64)
        #expect(DesktopWindowSelection.coldFocusTarget(selected, in: changedTopology, now: now, uptime: 101) == nil)
    }

    @Test func coldFocusRequiresTheVisibleOriginalOnItsCurrentOrdinaryHome() throws {
        var base = snapshot()
        base.windows[0].sidebarOriginalWindow = UUID()
        let selected = try member(in: base)
        #expect(DesktopWindowSelection.coldFocusTarget(selected, in: base, now: now, uptime: 101) != nil)
        var replaced = base
        replaced.windows[0].sidebarOriginalWindow = UUID()
        #expect(DesktopWindowSelection.coldFocusTarget(selected, in: replaced, now: now, uptime: 101) == nil)
        #expect(DesktopWindowSelection.coldFocusTarget(selected, in: base, now: now, uptime: 121) == nil)
        let ordinary = try member(in: snapshot())
        for unavailable in [snapshot(stage: true), snapshot(stage: nil), snapshot(visible: false), snapshot(role: false),
                            snapshot(shared: true), snapshot(desk: UUID()), snapshot(birth: 747)] {
            #expect(DesktopWindowSelection.coldFocusTarget(ordinary, in: unavailable, now: now, uptime: 101) == nil)
        }
    }

    @Test func unavailableEarlyFocusLeavesNormalGroupPreparationAvailable() async throws {
        var writes = 0
        let incomplete = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { true },
            inspect: { .fullRosterRequired }, focus: { writes += 1 })
        let unreadable = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { true },
            inspect: { throw OrdinaryWindowFailure("read unavailable") }, focus: { writes += 1 })
        #expect(!incomplete && !unreadable && writes == 0)
        var order = [String]()
        let focused = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { true },
            inspect: { order.append("read"); return .confirmed }, focus: { order.append("focus") })
        order.append("prepare-group")
        #expect(focused && order == ["read", "focus", "prepare-group"])
    }

    @Test func failedEarlyFocusLeavesFreshGroupPreparationAvailable() async throws {
        var writes = 0, order = [String]()
        let focused = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { true },
            inspect: { order.append("read"); return .confirmed }, focus: {
                writes += 1; order.append("focus")
                throw OrdinaryWindowFailure("focus acknowledgement unavailable")
            })
        order.append("prepare-group")
        #expect(!focused && writes == 1 && order == ["read", "focus", "prepare-group"])
    }

    @Test func changedScopeOrNewInputCannotStartOrCompleteEarlyFocus() async {
        var writes = 0, current = true
        await #expect(throws: StageSwitchError.self) {
            _ = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { true },
                inspect: { .changed }, focus: { writes += 1 })
        }
        await #expect(throws: StageSwitchError.self) {
            _ = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { current },
                inspect: { current = false; return .confirmed }, focus: { writes += 1 })
        }
        current = true
        await #expect(throws: StageSwitchError.self) {
            _ = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { current },
                inspect: { current = false; throw OrdinaryWindowFailure("read interrupted") }, focus: { writes += 1 })
        }
        await #expect(throws: CancellationError.self) {
            _ = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { true },
                inspect: { throw CancellationError() }, focus: { writes += 1 })
        }
        #expect(writes == 0)
        current = true
        await #expect(throws: StageSwitchError.self) {
            _ = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { current },
                inspect: { .confirmed }, focus: {
                    writes += 1; current = false
                    throw OrdinaryWindowFailure("focus interrupted")
                })
        }
        #expect(writes == 1)
        current = true
        await #expect(throws: StageSwitchError.self) {
            _ = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { current },
                inspect: { .confirmed }, focus: { writes += 1; current = false })
        }
        #expect(writes == 2)
        await #expect(throws: CancellationError.self) {
            _ = try await DesktopWindowSelection.focusIfCurrentScopeConfirmed(current: { true },
                inspect: { .confirmed }, focus: { throw CancellationError() })
        }
    }
}
