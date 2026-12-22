import Foundation
import Testing
@testable import NearpaneCore

private let layoutWork = SurfaceRect(x: 0, y: 24, width: 1200, height: 800)
private let layoutArea = SurfaceRect(x: 80, y: 24, width: 1120, height: 800)

private func layoutMembers(_ count: Int) -> [StageGroupDirectory.Member] {
    (1...count).map { number in
        .init(id: UUID(), windowHint: .init(pid: Int32(100 + number), birth: 1000, number: UInt32(number)),
              layout: .init(x: 0.1, y: 0.1, width: 0.5, height: 0.5))
    }
}

struct StageGroupAutomaticLayoutTests {
    @Test func oneTwoThreeAndFourFollowTheExistingProgressiveDesignOutsideTheSidebar() throws {
        let members = layoutMembers(4)
        let rules = Dictionary(uniqueKeysWithValues: members.map { ($0.windowHint, StageWindowLayoutConstraint(canResize: true)) })
        let context = StageGroupLayoutContext(area: layoutArea, windows: rules)
        func relative(_ frame: SurfaceRect) -> SurfaceRect? { StageGroupWindow.relativeFrame(frame, in: layoutWork) }
        let one = try #require(StageGroupAutomaticLayout.frames(for: Array(members.prefix(1)), in: layoutWork, context: context))
        #expect(one == [members[0].id: relative(layoutArea)!])
        let two = try #require(StageGroupAutomaticLayout.frames(for: Array(members.prefix(2)), in: layoutWork, context: context))
        #expect(two[members[0].id] == relative(.init(x: 80, y: 24, width: 560, height: 800)))
        #expect(two[members[1].id] == relative(.init(x: 640, y: 24, width: 560, height: 800)))
        let three = try #require(StageGroupAutomaticLayout.frames(for: Array(members.prefix(3)), in: layoutWork, context: context))
        #expect(three[members[2].id] == relative(.init(x: 80, y: 24, width: 560, height: 800)))
        #expect(three[members[0].id] == relative(.init(x: 640, y: 24, width: 560, height: 400)))
        #expect(three[members[1].id] == relative(.init(x: 640, y: 424, width: 560, height: 400)))
        let four = try #require(StageGroupAutomaticLayout.frames(for: members, in: layoutWork, context: context))
        #expect(four[members[2].id] == relative(.init(x: 80, y: 24, width: 560, height: 400)))
        #expect(four[members[3].id] == relative(.init(x: 80, y: 424, width: 560, height: 400)))
        #expect(four[members[0].id] == three[members[0].id] && four[members[1].id] == three[members[1].id])
    }

    @Test func naturalAndFixedWindowsKeepTheirFramesAndDoNotConsumeTilingSlots() throws {
        let members = layoutMembers(3)
        let context = StageGroupLayoutContext(area: layoutArea, windows: [
            members[0].windowHint: .init(canResize: true, preservesNaturalSize: true),
            members[1].windowHint: .init(canResize: false),
            members[2].windowHint: .init(canResize: true)
        ])
        let plan = try #require(StageGroupAutomaticLayout.frames(for: members, in: layoutWork, context: context))
        #expect(plan == [members[2].id: StageGroupWindow.relativeFrame(layoutArea, in: layoutWork)!])
    }

    @Test func centeredSizeHonorsTheActualMinimumWithoutBlockingOtherWindows() throws {
        let members = layoutMembers(2)
        let context = StageGroupLayoutContext(area: layoutArea, windows: [
            members[0].windowHint: .init(canResize: true, minimumWidth: 900, minimumHeight: 500,
                preferredSize: .init(width: 840, height: 600)),
            members[1].windowHint: .init(canResize: true)
        ])
        let plan = try #require(StageGroupAutomaticLayout.frames(for: members, in: layoutWork, context: context))
        #expect(plan[members[0].id] == StageGroupWindow.relativeFrame(.init(x: 190, y: 124, width: 900, height: 600), in: layoutWork))
        #expect(plan[members[1].id] == StageGroupWindow.relativeFrame(layoutArea, in: layoutWork))
    }

    @Test func incompleteSizingDefersLayoutAndAnImpossibleTemplateKeepsWindowsUsable() throws {
        let members = layoutMembers(2)
        #expect(StageGroupAutomaticLayout.frames(for: members, in: layoutWork,
            context: .init(area: layoutArea, windows: [members[0].windowHint: .init(canResize: true)])) == nil)
        let constrained = Dictionary(uniqueKeysWithValues: members.map {
            ($0.windowHint, StageWindowLayoutConstraint(canResize: true, minimumWidth: 800, minimumHeight: 400))
        })
        #expect(StageGroupAutomaticLayout.frames(for: members, in: layoutWork,
            context: .init(area: layoutArea, windows: constrained)) == [:])
        #expect(StageGroupAutomaticLayout.frames(for: members, in: layoutWork,
            context: .init(area: .init(x: -1, y: 24, width: 1200, height: 800), windows: constrained)) == nil)
    }

    @Test func moreThanEightWindowsContinueTheExistingPartitionAndLegacyPreferencesDecode() throws {
        let members = layoutMembers(9)
        let constraints = Dictionary(uniqueKeysWithValues: members.map { ($0.windowHint, StageWindowLayoutConstraint(canResize: true)) })
        #expect(StageGroupAutomaticLayout.frames(for: members, in: layoutWork,
            context: .init(area: layoutArea, windows: constraints))?.count == 9)
        let old = Data(#"{"newWindow":"newWorkspace","overflow":"newAboveEight","excludedApps":[],"windows":[]}"#.utf8)
        let preferences = try JSONDecoder().decode(WorkspacePreferences.self, from: old)
        #expect(preferences.applicationLayouts == nil)
    }
}

@MainActor private final class AutomaticLayoutSession: StageWindowSession {
    let scope = StageGroupScope(display: UUID(), nativeSpace: UUID())
    let engineOwner: StageEngineOwner?
    var qualifiedHiddenState: StageWindowState.Visibility? { .stageSpace }
    var sequence: UInt64 = 0, layoutReads = 0
    var windows = [NativeSpaceWindow: StageWindowState](), focus: NativeSpaceWindow?
    var order = [NativeSpaceWindow](), writes = [(StageWindowAction, NativeSpaceWindow)]()
    var sizingAvailable = true
    var beforeRead: (() -> Void)?
    var placeReadback: ((SurfaceRect) -> SurfaceRect)?
    init() {
        engineOwner = .init(spacesCandidate: .init(osBuild: "26A428", engineRevision: String(repeating: "a", count: 40),
            hostCDHash: String(repeating: "b", count: 40), hardware: "fixture", topology: "fixture",
            windowClass: "ordinary-standard", sipEnabled: true), generation: UUID(), evidence: UUID())
    }
    func checkHealth() throws {}
    func read(_ scope: StageGroupScope) throws -> StageWindowSample {
        sequence += 1
        beforeRead?()
        return .init(scope: self.scope, generation: engineOwner!.generation, sequence: sequence, workArea: layoutWork,
                     windows: windows, focus: focus, nativeID: 5, frontToBack: order.filter { windows[$0]?.visibility == .visible })
    }
    func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                         currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext? {
        layoutReads += 1
        guard sizingAvailable else { return nil }
        return .init(area: layoutArea, windows: Dictionary(uniqueKeysWithValues: windows.map { ($0, .init(canResize: true)) }))
    }
    func apply(_ action: StageWindowAction, to before: StageWindowState, in scope: StageGroupScope, generation: UUID) throws {
        guard before == windows[before.window], scope == self.scope, generation == engineOwner?.generation else {
            throw StageSwitchError.interrupted
        }
        writes.append((action, before.window))
        switch action {
        case .hide:
            windows[before.window]?.visibility = .stageSpace
            windows[before.window]?.hiddenSpaceID = 60 + UInt64(before.window.number)
        case .show:
            windows[before.window]?.visibility = .visible
            windows[before.window]?.hiddenSpaceID = nil
        case .place(let frame): windows[before.window]?.frame = placeReadback?(frame) ?? frame
        case .focus:
            focus = before.window
            order.removeAll { $0 == before.window }; order.insert(before.window, at: 0)
        }
    }
}

@Suite @MainActor struct StageGroupAutomaticLayoutIntegrationTests {
    private func fixture(_ count: Int = 2) throws -> (URL, StageGroupStore, StageGroupCoordinator, AutomaticLayoutSession) {
        let profile = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let store = StageGroupStore(profile: profile), runtime = AutomaticLayoutSession()
        for member in layoutMembers(count) {
            let frame = SurfaceRect(x: Double(member.windowHint.number) * 50, y: 60, width: 500, height: 400)
            let state = StageWindowState(window: member.windowHint, lifetime: UUID(), frame: frame, visibility: .visible)
            runtime.windows[state.window] = state
            runtime.order.append(state.window)
            try store.observe([.init(display: runtime.scope.display, identity: state.window, lifetime: state.lifetime,
                layout: StageGroupWindow.relativeFrame(frame, in: layoutWork), nativeSpace: runtime.scope.nativeSpace)])
        }
        runtime.focus = runtime.order.first
        return (profile, store, try StageGroupCoordinator(store: store, profile: profile), runtime)
    }

    private func pairedFixture() throws -> (URL, StageGroupStore, StageGroupCoordinator, AutomaticLayoutSession) {
        let result = try fixture(3), store = result.1, runtime = result.3
        let groups = store.groups(in: runtime.scope)
        func live(_ member: StageGroupDirectory.Member) throws -> StageGroupWindow {
            let state = try #require(runtime.windows[member.windowHint])
            return .init(display: runtime.scope.display, identity: state.window, lifetime: state.lifetime,
                layout: StageGroupWindow.relativeFrame(state.frame, in: layoutWork), nativeSpace: runtime.scope.nativeSpace)
        }
        try store.join(live(groups[1].members[0]), to: live(groups[0].members[0]))
        return result
    }

    @Test(arguments: [false, true])
    func returningToAGroupKeepsItsLastRealFocusUnlessTheUserSelectsAnotherMember(_ explicitlySelectsFirst: Bool) async throws {
        let (profile, store, coordinator, runtime) = try pairedFixture()
        defer { try? FileManager.default.removeItem(at: profile) }
        let groups = store.groups(in: runtime.scope), group = groups[0], other = groups[1]
        let a = group.members[0], b = group.members[1]
        try await coordinator.activate(group.id, member: a.id, in: runtime.scope, consent: true, session: runtime)
        #expect(store.groups(in: runtime.scope)[0].selectedMember == a.id)

        // The user moves the real windows and clicks B directly, without a
        // sidebar action. Its frame and front position are both genuine input.
        let aFrame = SurfaceRect(x: 120, y: 90, width: 600, height: 410)
        let bFrame = SurfaceRect(x: 240, y: 170, width: 650, height: 480)
        runtime.windows[a.windowHint]?.frame = aFrame
        runtime.windows[b.windowHint]?.frame = bFrame
        runtime.focus = b.windowHint
        runtime.order.removeAll { $0 == b.windowHint }; runtime.order.insert(b.windowHint, at: 0)
        runtime.writes.removeAll()
        try await coordinator.activate(other.id, member: nil, in: runtime.scope, consent: true, session: runtime)
        #expect(store.groups(in: runtime.scope)[0].selectedMember == b.id)
        #expect(StageGroupStore(profile: profile).groups(in: runtime.scope)[0].selectedMember == b.id)
        #expect(runtime.writes.filter { $0.0 == .focus }.map { $0.1 } == [other.members[0].windowHint])

        let layoutReads = runtime.layoutReads
        runtime.writes.removeAll()
        try await coordinator.activate(group.id, member: explicitlySelectsFirst ? a.id : nil,
            in: runtime.scope, consent: true, session: runtime)
        let preferred = explicitlySelectsFirst ? a : b, back = explicitlySelectsFirst ? b : a
        #expect(runtime.focus == preferred.windowHint)
        #expect(runtime.order.filter { runtime.windows[$0]?.visibility == .visible } == [preferred.windowHint, back.windowHint])
        #expect(store.groups(in: runtime.scope)[0].selectedMember == preferred.id)
        #expect(runtime.windows[a.windowHint]?.frame == aFrame && runtime.windows[b.windowHint]?.frame == bFrame)
        #expect(runtime.layoutReads == layoutReads)
        #expect(!runtime.writes.contains { if case .place = $0.0 { return true }; return false })
    }

    @Test(arguments: ["changedBetweenReads", "externalFocus"])
    func anUnstableOrExternalFocusCannotReplaceTheGroupsRememberedMember(_ change: String) async throws {
        let (profile, store, coordinator, runtime) = try pairedFixture()
        defer { runtime.beforeRead = nil; try? FileManager.default.removeItem(at: profile) }
        let groups = store.groups(in: runtime.scope), group = groups[0], other = groups[1]
        let a = group.members[0], b = group.members[1]
        try await coordinator.activate(group.id, member: a.id, in: runtime.scope, consent: true, session: runtime)
        runtime.focus = b.windowHint
        runtime.order.removeAll { $0 == b.windowHint }; runtime.order.insert(b.windowHint, at: 0)
        if change == "changedBetweenReads" {
            var reads = 0
            runtime.beforeRead = {
                reads += 1
                if reads == 2 { runtime.focus = a.windowHint }
            }
            await #expect(throws: StageSwitchError.interrupted) {
                try await coordinator.activate(other.id, member: nil, in: runtime.scope, consent: true, session: runtime)
            }
            #expect(reads == 2)
        } else {
            runtime.focus = .init(pid: 999, birth: 9900, number: 99)
            try await coordinator.activate(other.id, member: nil, in: runtime.scope, consent: true, session: runtime)
        }
        #expect(store.groups(in: runtime.scope)[0].selectedMember == a.id)
        #expect(StageGroupStore(profile: profile).groups(in: runtime.scope)[0].selectedMember == a.id)
    }

    @Test func firstSelectionTilesOnceAndReturningRestoresTheLatestManualGeometry() async throws {
        let (profile, store, coordinator, runtime) = try fixture()
        defer { try? FileManager.default.removeItem(at: profile) }
        let groups = store.groups(in: runtime.scope), first = groups[0].members[0]
        try await coordinator.activate(groups[0].id, member: first.id, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.windows[first.windowHint]?.frame == layoutArea && runtime.layoutReads == 1)
        #expect(store.groups(in: runtime.scope)[0].needsAutomaticLayout == nil)
        let manual = SurfaceRect(x: 120, y: 70, width: 730, height: 510)
        runtime.windows[first.windowHint]?.frame = manual
        try await coordinator.activate(groups[1].id, member: nil, in: runtime.scope, consent: true, session: runtime)
        runtime.writes.removeAll()
        try await coordinator.activate(groups[0].id, member: first.id, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.layoutReads == 2 && runtime.windows[first.windowHint]?.frame == manual)
        #expect(!runtime.writes.contains { if case .place = $0.0 { return true }; return false })
        #expect(store.groups(in: runtime.scope)[0].members[0].layout == StageGroupWindow.relativeFrame(manual, in: layoutWork))
    }

    @Test func automaticLayoutStoresTheConfirmedNativeSizeAndReturnsWithoutRetiling() async throws {
        let (profile, store, coordinator, runtime) = try fixture()
        defer { try? FileManager.default.removeItem(at: profile) }
        let groups = store.groups(in: runtime.scope), member = groups[0].members[0]
        runtime.placeReadback = { .init(x: $0.x, y: $0.y, width: $0.width, height: $0.height - 1) }
        let actual = SurfaceRect(x: layoutArea.x, y: layoutArea.y,
                                 width: layoutArea.width, height: layoutArea.height - 1)
        try await coordinator.activate(groups[0].id, member: nil, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.windows[member.windowHint]?.frame == actual)
        #expect(store.groups(in: runtime.scope)[0].needsAutomaticLayout == nil)
        #expect(StageGroupStore(profile: profile).groups(in: runtime.scope)[0].members[0].layout ==
                StageGroupWindow.relativeFrame(actual, in: layoutWork))

        try await coordinator.activate(groups[1].id, member: nil, in: runtime.scope, consent: true, session: runtime)
        runtime.writes.removeAll()
        try await coordinator.activate(groups[0].id, member: nil, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.windows[member.windowHint]?.frame == actual)
        #expect(!runtime.writes.contains { if case .place = $0.0 { return true }; return false })
        #expect(runtime.layoutReads == 2)
    }

    @Test func manualPlacementBeforeFirstSelectionWinsWithoutReadingSizingAttributes() async throws {
        let (profile, store, coordinator, runtime) = try fixture()
        defer { try? FileManager.default.removeItem(at: profile) }
        let group = store.groups(in: runtime.scope)[0], member = group.members[0]
        let manual = SurfaceRect(x: 140, y: 80, width: 650, height: 420)
        runtime.windows[member.windowHint]?.frame = manual
        try await coordinator.activate(group.id, member: member.id, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.layoutReads == 0 && runtime.windows[member.windowHint]?.frame == manual)
        #expect(store.groups(in: runtime.scope)[0].needsAutomaticLayout == nil)
        #expect(store.groups(in: runtime.scope)[0].members[0].layout == StageGroupWindow.relativeFrame(manual, in: layoutWork))
    }

    @Test func nativeMinimizationPreservesTheManualFramesOfBothResultingGroups() async throws {
        let (profile, store, coordinator, runtime) = try fixture()
        defer { try? FileManager.default.removeItem(at: profile) }
        let groups = store.groups(in: runtime.scope), first = groups[0].members[0], second = groups[1].members[0]
        func live(_ member: StageGroupDirectory.Member) throws -> StageGroupWindow {
            let state = try #require(runtime.windows[member.windowHint])
            return .init(display: runtime.scope.display, identity: state.window, lifetime: state.lifetime,
                layout: StageGroupWindow.relativeFrame(state.frame, in: layoutWork), nativeSpace: runtime.scope.nativeSpace)
        }
        try store.join(live(second), to: live(first))
        try await coordinator.activate(groups[0].id, member: first.id, in: runtime.scope, consent: true, session: runtime)
        let firstManual = SurfaceRect(x: 110, y: 70, width: 530, height: 460)
        let secondManual = SurfaceRect(x: 670, y: 170, width: 450, height: 520)
        runtime.windows[first.windowHint]?.frame = firstManual
        runtime.windows[second.windowHint]?.frame = secondManual
        let layoutReads = runtime.layoutReads
        runtime.writes.removeAll()

        // AppKit has performed the yellow action and focused the remaining
        // original. Exercise the same retirement used by the native observer.
        runtime.windows[first.windowHint]?.visibility = .minimized
        runtime.focus = second.windowHint
        try await coordinator.retireMinimized(first.windowHint, in: runtime.scope, session: runtime, current: { true })
        let detached = try #require(store.groups(in: runtime.scope).first { $0.id != groups[0].id })
        #expect(detached.members.map(\.windowHint) == [first.windowHint])
        #expect(runtime.windows[first.windowHint]?.visibility == .stageSpace)
        #expect(runtime.windows[second.windowHint]?.frame == secondManual)

        try await coordinator.activate(detached.id, member: first.id, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.windows[first.windowHint]?.visibility == .visible)
        #expect(runtime.windows[first.windowHint]?.frame == firstManual && runtime.focus == first.windowHint)
        try await coordinator.activate(groups[0].id, member: second.id, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.windows[second.windowHint]?.visibility == .visible)
        #expect(runtime.windows[second.windowHint]?.frame == secondManual && runtime.focus == second.windowHint)
        #expect(runtime.layoutReads == layoutReads)
        #expect(!runtime.writes.contains { if case .place = $0.0 { return true }; return false })
    }

    @Test func transientSizingMissDoesNotRejectSelectionAndCanRetryLater() async throws {
        let (profile, store, coordinator, runtime) = try fixture()
        defer { try? FileManager.default.removeItem(at: profile) }
        let group = store.groups(in: runtime.scope)[0], member = group.members[0]
        runtime.sizingAvailable = false
        let original = runtime.windows[member.windowHint]?.frame
        try await coordinator.activate(group.id, member: member.id, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.windows[member.windowHint]?.frame == original)
        #expect(store.groups(in: runtime.scope)[0].needsAutomaticLayout == true)
        runtime.sizingAvailable = true
        try await coordinator.activate(group.id, member: member.id, in: runtime.scope, consent: true, session: runtime)
        #expect(runtime.windows[member.windowHint]?.frame == layoutArea && runtime.layoutReads == 2)
        #expect(store.groups(in: runtime.scope)[0].needsAutomaticLayout == nil)
    }
}
