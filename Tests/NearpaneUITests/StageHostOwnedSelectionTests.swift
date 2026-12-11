import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor private final class OwnedSelectionFixture {
    final class Original {}
    let engine = Original(), monitor = Original(), replacement = Original()
    let generation = UUID(), session = UUID(), scope = StageGroupScope(display: UUID(), nativeSpace: UUID())
    let group = UUID(), member = UUID(), sibling = UUID(), lifetime = UUID(), siblingLifetime = UUID()
    let window = NativeSpaceWindow(pid: 614, birth: 3400, number: 53)
    let other = NativeSpaceWindow(pid: 614, birth: 3400, number: 55)
    let frame = SurfaceRect(x: 20, y: 30, width: 320, height: 200)
    var owner: StageEngineOwner {
        .init(spacesCandidate: .init(osBuild: "fixture", engineRevision: String(repeating: "1", count: 40),
            hostCDHash: String(repeating: "2", count: 40), hardware: "fixture", topology: "fixture",
            windowClass: "ordinary-standard", sipEnabled: true), generation: generation, evidence: group)
    }
    func stamp(_ change: String? = nil) -> StageWindowEngineHost.OwnedMemberSelection {
        let identity = StageWindowEngineWitness.RetainedMemberIdentity(
            generation: change == "generation" ? UUID() : generation,
            scope: change == "scope" ? .init(display: scope.display, nativeSpace: UUID()) : scope,
            session: change == "feedSession" ? UUID() : session, topology: change == "topology" ? "changed" : "fixture",
            home: change == "home" ? 5 : 4,
            window: change == "window" ? .init(pid: window.pid, birth: window.birth + 1, number: window.number) : window,
            lifetime: change == "lifetime" ? UUID() : lifetime,
            original: ObjectIdentifier(change == "originalAX" ? replacement : monitor))
        let changedOwner = StageEngineOwner(spacesCandidate: owner.environment, generation: generation, evidence: UUID())
        return .init(owner: change == "owner" ? changedOwner : owner,
            session: ObjectIdentifier(change == "engineSession" ? replacement : engine), revision: change == "hostRevision" ? 1 : 0,
            group: change == "group" ? UUID() : group, member: change == "member" ? sibling : member,
            members: change == "memberSet" ? [member: window] : [member: window, sibling: other], identity: identity)
    }
    func state(_ key: NativeSpaceWindow, visibility: StageWindowState.Visibility = .stageSpace,
               lifetime: UUID? = nil, hidden: UInt64? = 60) -> StageWindowState {
        .init(window: key, lifetime: lifetime ?? (key == window ? self.lifetime : siblingLifetime), frame: frame,
              visibility: visibility, hiddenSpaceID: hidden)
    }
    var states: [StageWindowState] { [state(window), state(other)] }
    func sample(_ states: [StageWindowState]? = nil) -> StageWindowSample {
        let rows = states ?? self.states
        return .init(scope: scope, generation: generation, sequence: 4,
            workArea: .init(width: 900, height: 700), windows: Dictionary(uniqueKeysWithValues: rows.map { ($0.window, $0) }),
            focus: nil, nativeID: 4)
    }
    var held: StageWindowEngineHost.HeldGroup {
        // The default focus member deliberately differs from the clicked one,
        // and no historical picture/departure exists.
        .init(id: group, member: sibling, scope: scope, state: state(other), owner: owner, count: 2, departure: nil)
    }
}

@MainActor struct StageHostOwnedSelectionTests {
    @Test func aRealVisibleFocusNeverChangesTheWholeSampleSequenceOrSurvivesItsReplacement() {
        let f = OwnedSelectionFixture()
        let windows = [f.window: f.state(f.window, visibility: .visible, hidden: nil),
                       f.other: f.state(f.other, visibility: .visible, hidden: nil)]
        let first = StageWindowSample(scope: f.scope, generation: f.generation, sequence: 4,
            workArea: .init(width: 900, height: 700), windows: windows, focus: f.other, nativeID: 4)
        let focused = StageWindowEngineWitness.visibleMemberFocus(in: first, confirmed: (4, f.window))
        #expect(focused == f.window && first.focus == f.other && first.sequence == 4)
        let next = StageWindowSample(scope: f.scope, generation: f.generation, sequence: 5,
            workArea: first.workArea, windows: windows, focus: f.other, nativeID: 4)
        let afterRead = StageWindowEngineWitness.visibleMemberFocus(in: next, confirmed: (4, f.window))
        #expect(afterRead == f.other && next.sequence == 5)
        let outside = StageWindowEngineWitness.visibleMemberFocus(in: first,
            confirmed: (4, .init(pid: f.window.pid, birth: f.window.birth + 1, number: f.window.number)))
        #expect(outside == f.other)
    }

    @Test(arguments: ["same", "recentPhysicalFocus", "inactive", "layoutPending", "members", "hidden", "minimized", "claimed", "foreignFocus", "unrelatedFocus"])
    func earlyVisibleFocusStaysInsideTheAlreadyActiveOriginalGroup(_ change: String) throws {
        let f = OwnedSelectionFixture(), store = StageGroupStore(profile: nil)
        let originals = [StageGroupWindow(display: f.scope.display, identity: f.window, lifetime: f.lifetime, nativeSpace: f.scope.nativeSpace),
                         StageGroupWindow(display: f.scope.display, identity: f.other, lifetime: f.siblingLifetime, nativeSpace: f.scope.nativeSpace)]
        try store.observe(originals); try store.join(originals[1], to: originals[0])
        var group = try #require(store.groups(in: f.scope).first)
        group.verifiedActive = true; group.needsAutomaticLayout = nil
        let member = try #require(group.members.first { $0.windowHint == f.window })
        let stamp = StageWindowEngineHost.OwnedMemberSelection(owner: f.owner, session: ObjectIdentifier(f.engine), revision: 0,
            group: group.id, member: member.id, members: Dictionary(uniqueKeysWithValues: group.members.map { ($0.id, $0.windowHint) }),
            identity: f.stamp().identity)
        if change == "inactive" { group.verifiedActive = nil }
        if change == "layoutPending" { group.needsAutomaticLayout = true }
        if change == "members" { group.members.removeLast() }
        let selected = f.state(f.window, visibility: change == "hidden" ? .stageSpace : (change == "minimized" ? .minimized : .visible),
                               hidden: change == "hidden" ? 60 : nil)
        let sample = StageWindowSample(scope: f.scope, generation: f.generation, sequence: 4,
            workArea: .init(width: 900, height: 700), windows: [f.window: selected, f.other: f.state(f.other, visibility: .visible, hidden: nil)],
            focus: change == "recentPhysicalFocus" ? f.window : f.other, nativeID: 4,
            foreignFocusScope: change == "foreignFocus" ? .init(display: UUID(), nativeSpace: UUID()) : nil)
        let focused = change == "unrelatedFocus" ? NativeSpaceWindow(pid: 700, birth: 600, number: 88) : f.other
        let result = stamp.visibleFocusState(in: sample, focused: focused, group: group,
                                             claimed: change == "claimed" ? [f.window] : [])
        #expect((result != nil) == (change == "same" || change == "recentPhysicalFocus"))
        #expect(sample.sequence == 4) // A later target focus is not a new whole-group observation.
    }

    @Test(arguments: ["same", "typingAfterFocus", "inputDuringReadback", "newSelectionAfterFocus", "unavailable", "newInputBefore", "writerFailure"])
    func aConfirmedVisibleFocusEndsBeforeLaterInputAndNeverStartsAGroupRollback(_ change: String) throws {
        let f = OwnedSelectionFixture(), originalRequest = UUID()
        var request = originalRequest, input = change == "newInputBefore" ? 2 : 1
        var focus: NativeSpaceWindow? = f.other, writes = 0, saves = 0, changes = 0, fallbacks = 0
        let held = f.states
        func run() throws {
            let completed = try StageWindowEngineHost.performVisibleMemberFocus(current: {
                input == 1 && request == originalRequest
            }, focus: {
                if change == "unavailable" { return false }
                writes += 1; focus = f.window
                if change == "typingAfterFocus" { input += 1 }
                if change == "inputDuringReadback" { input += 1; throw StageSwitchError.interrupted }
                if change == "newSelectionAfterFocus" { request = UUID() }
                if change == "writerFailure" { throw StageSwitchError.incomplete }
                return true
            }, remember: { saves += 1 }, changed: { changes += 1 })
            if !completed { fallbacks += 1 }
        }
        if change == "writerFailure" || change == "inputDuringReadback" || change == "newInputBefore" {
            #expect(throws: StageSwitchError.self) { try run() }
        } else { try run() }
        let attempted = change != "unavailable" && change != "newInputBefore"
        #expect(writes == (attempted ? 1 : 0) && focus == (attempted ? f.window : f.other))
        #expect(saves == (change == "same" ? 1 : 0))
        #expect(fallbacks == (change == "unavailable" ? 1 : 0) && changes == (change == "newInputBefore" ? 0 : 1))
        #expect(f.states == held)
    }

    @Test func withdrawnActivityFollowsOnlyTheOriginalAcceptedInputAcrossSystemTakeover() throws {
        let f = OwnedSelectionFixture()
        let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
        let request = try #require(navigation.submit(stage: true) { _ in })
        let input: [UInt32] = [1, 2, 3, 4, 5]
        let original = ObjectIdentifier(f.monitor)
        let proof = StageWindowEngineHost.WithdrawnActivity(witness: original, owner: f.owner, scope: f.scope,
            group: f.group, request: request, input: input)
        func matches(_ witness: ObjectIdentifier, _ owner: StageEngineOwner?, _ scope: StageGroupScope, _ counters: [UInt32]) -> Bool {
            proof.matchesNativeChange(witness: witness, owner: owner, scope: scope, request: navigation.lastAcceptedUserRequest, input: counters)
        }
        navigation.setDispatchAvailable(false)
        #expect(matches(original, f.owner, f.scope, input))
        #expect(!matches(ObjectIdentifier(f.replacement), f.owner, f.scope, input))
        let other = StageEngineOwner(spacesCandidate: f.owner.environment, generation: UUID(), evidence: f.owner.evidence)
        #expect(!matches(original, other, f.scope, input))
        #expect(!matches(original, nil, f.scope, input))
        #expect(!matches(original, f.owner, .init(display: f.scope.display, nativeSpace: UUID()), input))
        #expect(!matches(original, f.owner, f.scope, [2, 2, 3, 4, 5]))
        navigation.setDispatchAvailable(true)
        _ = navigation.submit(stage: true, userActivity: false) { _ in }
        #expect(matches(original, f.owner, f.scope, input))
        _ = navigation.submit(stage: true) { _ in }
        #expect(!matches(original, f.owner, f.scope, input))
    }

    @Test func currentMemberAfterSealedFocusRequiresTheExactOriginalDirectoryDelta() throws {
        let f = OwnedSelectionFixture(), store = StageGroupStore(profile: nil)
        let pair = [f.window, f.other].map { StageGroupWindow(display: f.scope.display, identity: $0, lifetime: UUID(), nativeSpace: f.scope.nativeSpace) }
        try store.observe(pair)
        try store.join(pair[1], to: pair[0])
        var clicked = try #require(store.groups(in: f.scope).first)
        clicked.verifiedActive = true
        clicked.selectedMember = clicked.members[0].id
        let request = UUID()
        let receipt = StageWindowEngineHost.RetiredFocusSuccessor(token: request, revision: 9,
            session: ObjectIdentifier(f.engine), owner: f.owner, scope: f.scope, previous: clicked)
        var cleared = clicked
        cleared.verifiedActive = nil
        for target in [f.window, f.other] {
            #expect(receipt.matches(request: request, original: clicked, now: cleared, scope: f.scope, window: target))
        }
        func rejects(_ change: (inout StageGroupDirectory.Group) -> Void) -> Bool {
            var altered = cleared
            change(&altered)
            return !receipt.matches(request: request, original: clicked, now: altered, scope: f.scope, window: f.window)
        }
        #expect(rejects { $0.selectedMember = clicked.members[1].id })
        #expect(rejects { $0.members.reverse() })
        #expect(rejects { $0.members.removeLast() })
        #expect(rejects { $0.needsReorganization = true })
        #expect(rejects { $0.members[0].layout = f.frame })
        #expect(rejects { $0.name = "Changed" })
        #expect(!receipt.matches(request: UUID(), original: clicked, now: cleared, scope: f.scope, window: f.window))
        #expect(!receipt.matches(request: request, original: clicked, now: cleared, scope: .init(display: f.scope.display, nativeSpace: UUID()), window: f.window))
        #expect(!receipt.matches(request: request, original: cleared, now: cleared, scope: f.scope, window: f.window))
        #expect(!receipt.matches(request: request, original: clicked, now: cleared, scope: f.scope,
                                 window: .init(pid: f.window.pid, birth: f.window.birth + 1, number: f.window.number)))
    }

    @Test(arguments: ["allHidden", "minimizedSibling", "visibleSibling", "missingSibling", "unclaimedHidden", "claimedMinimized", "clickedMinimized"])
    func onlyAnEntireOriginallyBoundHiddenGroupCanCrossTheCardHandoff(_ change: String) {
        let f = OwnedSelectionFixture(), stamp = f.stamp()
        var states = f.states, claims: Set<NativeSpaceWindow> = [f.window, f.other]
        switch change {
        case "minimizedSibling": states[1] = f.state(f.other, visibility: .minimized, hidden: nil); claims.remove(f.other)
        case "visibleSibling": states[1] = f.state(f.other, visibility: .visible, hidden: nil); claims.remove(f.other)
        case "missingSibling": states.removeLast()
        case "unclaimedHidden": claims.remove(f.other)
        case "claimedMinimized": states[1] = f.state(f.other, visibility: .minimized, hidden: nil)
        case "clickedMinimized": states[0] = f.state(f.window, visibility: .minimized, hidden: nil); claims.remove(f.window)
        default: break
        }
        #expect(stamp.capturesWholeGroup(states, claimed: claims) == (change == "allHidden" || change == "minimizedSibling"))
    }

    @Test(arguments: ["none", "owner", "engineSession", "hostRevision", "generation", "scope", "feedSession", "topology",
                      "home", "window", "lifetime", "originalAX", "group", "member", "memberSet", "revoked"])
    func anExactMemberWithoutPicturesRequiresTheSameOriginalIdentityAtDequeue(_ change: String) {
        let f = OwnedSelectionFixture(), stamp = f.stamp(), held = f.held
        let current = change == "revoked" ? nil : f.stamp(change)
        let selected = stamp.parkedState(in: f.sample(), held: held, current: current)
        #expect((selected != nil) == (change == "none"))
        if let selected {
            #expect(held.departure == nil && held.member != stamp.member)
            #expect(selected.window == f.window && selected.lifetime == f.lifetime)
            #expect(selected.window != held.state.window)
        }
    }

    @Test(arguments: ["none", "scope", "generation", "home", "replacement", "lifetime", "missingSibling", "minimized", "hiddenClaim"])
    func aReturnedSelectionNeedsEveryOriginalMemberVisibleOnItsOrdinaryHome(_ change: String) {
        let f = OwnedSelectionFixture(), selected = f.stamp()
        var states = [f.state(f.window, visibility: .visible, hidden: nil), f.state(f.other, visibility: .visible, hidden: nil)]
        switch change {
        case "replacement": states[0] = f.state(.init(pid: f.window.pid, birth: f.window.birth + 1, number: f.window.number), visibility: .visible, hidden: nil)
        case "lifetime": states[0] = f.state(f.window, visibility: .visible, lifetime: UUID(), hidden: nil)
        case "missingSibling": states.removeLast()
        case "minimized": states[1] = f.state(f.other, visibility: .minimized, hidden: nil)
        case "hiddenClaim": states[1] = f.state(f.other, visibility: .visible, hidden: 60)
        default: break
        }
        let sample = StageWindowSample(scope: change == "scope" ? .init(display: f.scope.display, nativeSpace: UUID()) : f.scope,
            generation: change == "generation" ? UUID() : f.generation, sequence: 7, workArea: .init(width: 900, height: 700),
            windows: Dictionary(uniqueKeysWithValues: states.map { ($0.window, $0) }), focus: nil, nativeID: change == "home" ? 5 : 4)
        let returned = selected.returnedStates(in: sample)
        #expect((returned != nil) == (change == "none"))
        if let returned { #expect(returned.count == 2 && returned[f.window]?.lifetime == f.lifetime) }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["none", "revokedBinding", "newInput", "systemTakeover", "badFreshLifetime"])
    func aRealQueuedClickWaitsForThePreviousSelectionAndRevalidatesBeforeItsExactHeldRead(_ change: String) async throws {
        let f = OwnedSelectionFixture(), stamp = f.stamp(), lane = NativeSidebarNavigation()
        let entered = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream(), ended = AsyncStream<Void>.makeStream()
        defer { entered.continuation.finish(); release.continuation.finish(); ended.continuation.finish() }
        var current: StageWindowEngineHost.OwnedMemberSelection? = stamp
        var held: StageWindowEngineHost.HeldGroup?, input = 1, events = [String](), selected: NativeSpaceWindow?
        lane.submit(stage: true) { _ in
            entered.continuation.yield(())
            var signal = release.stream.makeAsyncIterator()
            _ = await signal.next()
            events.append("previous full verification and prefix settled")
            held = f.held
        }
        var entry = entered.stream.makeAsyncIterator()
        _ = try #require(await entry.next())
        #expect(held == nil && lane.isDispatching)
        let clickedInput = input
        lane.submit(stage: true) { token in
            defer { ended.continuation.yield(()) }
            guard lane.isCurrent(token), clickedInput == input, current == stamp, let held else { return }
            events.append("new complete held read")
            var states = f.states
            if change == "badFreshLifetime" { states[0] = f.state(f.window, lifetime: UUID()) }
            guard let state = stamp.parkedState(in: f.sample(states), held: held, current: current) else { return }
            selected = state.window; events.append("exact original member selected")
        }
        #expect(events.isEmpty && selected == nil)
        switch change {
        case "revokedBinding": current = nil
        case "newInput": input += 1
        case "systemTakeover": lane.setDispatchAvailable(false)
        default: break
        }
        release.continuation.yield(())
        if change == "systemTakeover" {
            // A revoked navigation epoch drops the queued work before its body.
            lane.setDispatchAvailable(true)
            lane.submit(stage: true) { _ in ended.continuation.yield(()) }
        }
        var finish = ended.stream.makeAsyncIterator()
        _ = try #require(await finish.next())
        #expect(events.first == "previous full verification and prefix settled")
        #expect((selected == f.window) == (change == "none"))
        if change == "none" {
            #expect(events == ["previous full verification and prefix settled", "new complete held read", "exact original member selected"])
        }
        if ["revokedBinding", "newInput", "systemTakeover"].contains(change) { #expect(!events.contains("new complete held read")) }
    }
}
