import AppKit
import Foundation
import Observation
import NearpaneCore
import NearpaneWindowEngine
import NearpaneOrdinaryWindowRuntime

/// Coalesce callers before the first suspension. A failed attempt can be retried;
/// a successful drain keeps new actions closed while AppKit finishes termination.
@MainActor @Observable final class StageWindowShutdownPreparation {
    private var task: Task<Bool, Never>?
    var ownsLane: Bool { task != nil }

    func prepare(_ drain: @escaping @MainActor () async -> Bool) -> Task<Bool, Never> {
        if let task { return task }
        let pending = Task { [weak self] in
            let completed = await drain()
            if !completed { self?.task = nil }
            return completed
        }
        task = pending
        return pending
    }
}

/// Operations are enabled by reviewed physical qualification in the signed build. Neither package preferences,
/// old group/visibility ledgers nor an available Rust symbol can enroll an operating environment.
@MainActor @Observable final class StageWindowEngineHost {
    struct Consent: Equatable {
        let scope: StageGroupScope, evidence: UUID
        let groups: [UUID:[UUID]], lifetimes: [NativeSpaceWindow:UUID]
    }
    // The Host seal binds the independent key and evidence ID before the final CDHash exists.
    // The detached signed measurement is read from the active profile after final signing.
    static let shipped = StageWindowEngineAttestation.releasePins
    private let engine: StageWindowEngineController?, profile: URL?
    private var admissions: [StageEngineQualification]
    var productCohort: SignedStageProductCohort?
    private var pressureProjection = Set<NativeSpaceWindow>()
    func observePressureDocuments(count: Int) throws -> Set<NativeSpaceWindow> {
        guard terminationOwnsLane, !holdsDispatch, !releasing, let cohort = productCohort else { throw StageSwitchError.ownership }
        let observed = try cohort.pressureDocuments(count: count)
        pressureProjection = observed
        return observed
    }
    func cohortPermits(_ key: NativeSpaceWindow) -> Bool {
        guard permitsApplicationRule(key) else { return false }
        guard let cohort = productCohort else { return true }
        return cohort.grant.permits(window: key, in: cohort.grant.request.scope) ||
            (terminationOwnsLane && !holdsDispatch && pressureProjection.contains(key))
    }
    func permitsApplicationRule(_ key: NativeSpaceWindow) -> Bool {
        guard let preferences = layoutPreferences else { return true }
        guard !preferences.windows.contains(where: { id, rule in
            rule == .exclude && id.pid == key.pid && id.launch == key.birth && id.number == key.number
        }) else { return false }
        guard !preferences.excludedApps.isEmpty else { return true }
        guard let bundle = NSRunningApplication(processIdentifier: key.pid)?.bundleIdentifier else { return false }
        return !preferences.excludedApps.contains(bundle)
    }
    func permitsApplicationRules(in group: StageGroupDirectory.Group) -> Bool {
        group.members.allSatisfy { permitsApplicationRule($0.windowHint) }
    }
    static func applicationRuleExcludes(_ key: NativeSpaceWindow, preferences: WorkspacePreferences,
                                       application: (birth: UInt64, bundle: String)?) -> Bool {
        if preferences.windows.contains(where: { id, rule in
            rule == .exclude && id.pid == key.pid && id.launch == key.birth && id.number == key.number
        }) { return true }
        guard let application, application.birth == key.birth else { return false }
        return preferences.excludedApps.contains(application.bundle)
    }
    private func excludedGroupMembers(in store: StageGroupStore) -> Set<NativeSpaceWindow> {
        guard let preferences = layoutPreferences,
              !preferences.excludedApps.isEmpty || preferences.windows.values.contains(.exclude) else { return [] }
        let windows = Set(store.directory.displays.flatMap { $0.groups.flatMap { $0.members.map(\.windowHint) } })
        var applications = [Int32: (birth: UInt64, bundle: String)]()
        if !preferences.excludedApps.isEmpty {
            for pid in Set(windows.map(\.pid)) {
                guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                      preferences.excludedApps.contains(bundle), let birth = AdmissionBirth.read(pid)?.start else { continue }
                applications[pid] = (birth, bundle)
            }
        }
        return Set(windows.filter { Self.applicationRuleExcludes($0, preferences: preferences, application: applications[$0.pid]) })
    }
    private func cohortAvailable(_ environment: StageEngineEnvironment?) -> Bool {
        guard let cohort = productCohort, let environment, let profile else { return false }
        let r = cohort.grant.request
        return r.hostCDHash == environment.hostCDHash && r.sourceRevision == environment.engineRevision &&
            environment.osBuild == "26A428" && environment.hardware == "Mac17,3" && environment.sipEnabled &&
            environment.permissions?.isSuperset(of: [.accessibility, .screenCapture]) == true &&
            cohort.grant.matchesLiveProfile(profile)
    }
    private let candidateMode = IndependentStagePolicy.candidateHasScope
    private let candidateEvidence = UUID()
    @ObservationIgnored private var groupProjection: DesktopSnapshot?
    private(set) var observedCapability: StageWindowBackend?
    private var needsReassessment = true
    private var lastEnvironmentalRead: TimeInterval = 0
    private weak var feed: CurrentDesktopWindows?
    struct HeldGroup: Equatable, Identifiable {
        let id, member: UUID, scope: StageGroupScope, state: StageWindowState, owner: StageEngineOwner, count: Int
        let departure: StageGroupDeparture?

        func memberIdentity(_ stamp: StageGroupDeparture.Stamp?) -> (member: UUID, window: NativeSpaceWindow, lifetime: UUID)? {
            guard let stamp else { return (member, state.window, state.lifetime) }
            guard let departure, departure.group == id, departure.scope == scope, departure.generation == owner.generation,
                  let selected = departure.members.first(where: { $0.id == stamp.member }), departure.stamp(for: selected) == stamp
            else { return nil }
            return (selected.id, selected.before.window, selected.before.lifetime)
        }
    }
    /// This records which original member the user clicked. Only the later
    /// chooseHeld read and coordinator can authorize its restoration.
    struct OwnedMemberSelection: Equatable {
        let owner: StageEngineOwner, session: ObjectIdentifier, revision: UInt64
        let group: UUID, member: UUID, members: [UUID: NativeSpaceWindow]
        let identity: StageWindowEngineWitness.RetainedMemberIdentity

        func capturesWholeGroup(_ states: [StageWindowState], claimed: Set<NativeSpaceWindow>) -> Bool {
            guard states.count == members.count, Set(states.map(\.window)) == Set(members.values),
                  states.contains(where: { $0.window == identity.window && $0.lifetime == identity.lifetime && $0.visibility == .stageSpace })
            else { return false }
            return states.allSatisfy { state in
                if state.visibility == .stageSpace {
                    return claimed.contains(state.window) && (state.hiddenSpaceID ?? 0) > 0 && state.hiddenSpaceID != identity.home
                }
                return state.visibility == .minimized && state.hiddenSpaceID == nil && !claimed.contains(state.window)
            }
        }

        func visibleFocusState(in observed: StageWindowSample, focused: NativeSpaceWindow, group: StageGroupDirectory.Group,
                               claimed: Set<NativeSpaceWindow>) -> StageWindowState? {
            guard owner.backend == .spaces, group.id == self.group, group.nativeSpace == identity.scope.nativeSpace,
                  group.verifiedActive == true, group.needsReorganization != true,
                  group.needsAutomaticLayout != true, group.members.count > 1,
                  group.members.count == members.count,
                  group.members.allSatisfy({ members[$0.id] == $0.windowHint }),
                  observed.scope == identity.scope, observed.generation == identity.generation,
                  owner.generation == identity.generation, observed.nativeID == identity.home,
                  observed.foreignFocusScope == nil, focused != identity.window,
                  members.values.contains(focused), observed.windows[focused]?.visibility == .visible,
                  observed.windows[focused]?.hiddenSpaceID == nil,
                  members[member] == identity.window, let state = observed.windows[identity.window],
                  state.window == identity.window, state.lifetime == identity.lifetime,
                  state.visibility == .visible, state.hiddenSpaceID == nil,
                  Set(members.values).isDisjoint(with: claimed) else { return nil }
            return state
        }

        func parkedState(in observed: StageWindowSample, held: HeldGroup, current: OwnedMemberSelection?) -> StageWindowState? {
            guard current == self, held.id == group, held.owner == owner, held.scope == identity.scope,
                  members[member] == identity.window, owner.generation == identity.generation,
                  observed.scope == identity.scope, observed.generation == identity.generation,
                  observed.nativeID == identity.home, let state = observed.windows[identity.window],
                  state.window == identity.window, state.lifetime == identity.lifetime,
                  state.visibility == .stageSpace, let hidden = state.hiddenSpaceID,
                  hidden > 0, hidden != identity.home else { return nil }
            return state
        }

        func returnedStates(in observed: StageWindowSample) -> [NativeSpaceWindow: StageWindowState]? {
            guard owner.backend == .spaces, owner.generation == identity.generation,
                  observed.scope == identity.scope, observed.generation == identity.generation,
                  observed.nativeID == identity.home, members[member] == identity.window,
                  Set(members.values).count == members.count,
                  observed.windows[identity.window]?.lifetime == identity.lifetime else { return nil }
            var states = [NativeSpaceWindow: StageWindowState]()
            for window in members.values {
                guard let state = observed.windows[window], state.window == window,
                      state.visibility == .visible, state.hiddenSpaceID == nil else { return nil }
                states[window] = state
            }
            return states
        }
    }
    private(set) var heldGroups = [HeldGroup]()
    private var heldSuccessor: (token: UUID, card: HeldGroup)?
    struct RetiredFocusSuccessor {
        let token: UUID, revision: UInt64, session: ObjectIdentifier
        let owner: StageEngineOwner, scope: StageGroupScope, previous: StageGroupDirectory.Group

        func matches(request: UUID, original: StageGroupDirectory.Group, now: StageGroupDirectory.Group,
                     scope: StageGroupScope, window: NativeSpaceWindow) -> Bool {
            guard token == request, self.scope == scope, previous == original, previous.nativeSpace == scope.nativeSpace,
                  original.verifiedActive == true, original.needsReorganization != true,
                  original.members.contains(where: { $0.windowHint == window }) else { return false }
            var expected = original
            expected.verifiedActive = nil
            return now == expected
        }
    }
    @ObservationIgnored private var retiredFocusSuccessor: RetiredFocusSuccessor?
    @ObservationIgnored private var heldRefresh: Task<Void,Never>?
    // Only the current read-only idle verification may retain its owner across
    // an incomplete directory after the original worker's HEALTH has succeeded.
    @ObservationIgnored private var idleVerificationCurrent: (@MainActor () -> Bool)?
    private var lastVerifiedAt: TimeInterval = 0
    @ObservationIgnored private var watchers = [(NotificationCenter,NSObjectProtocol)]()
    private(set) var consentRequest: Consent?
    private var granted: Consent?
    private weak var witness: StageWindowEngineWitness?
    @ObservationIgnored private var returnedWitnesses = [StageGroupScope: StageWindowEngineWitness]()
    private var releaseInput: [UInt32]?
    private let unreadableLedger: Bool
    weak var boundary: PublicBoundaryAvoidance?
    private(set) var officialModuleActive = false
    weak var installation: OfficialModuleStore?
    weak var management: CandidateWorkRect?
    var layoutPreferences: WorkspacePreferences? { management?.stageWindowPreferences }
    func automaticLayoutArea(in scope: StageGroupScope, currentWorkArea: SurfaceRect) -> SurfaceRect? {
        management?.stageLayoutArea(on: scope.display.uuidString, currentWorkArea: currentWorkArea)
    }
    @ObservationIgnored private let shutdown = StageWindowShutdownPreparation()
    private var terminationOwnsLane: Bool { shutdown.ownsLane }
    private var releaseTask: Task<Void,Never>?
    private var releasing: Bool { releaseTask != nil }
    private var recoveryRequested = false
    private struct RetainedIdleCatalog {
        let snapshot: DesktopSnapshot, revision: UInt64, owner: StageEngineOwner
        let session, witness: ObjectIdentifier
        let granted: Consent, navigationEpoch: UUID
    }
    private var retainedIdleCatalog: RetainedIdleCatalog?
    // The native Space notification can arrive after the in-flight selection has
    // already withdrawn the last confirmed group. This permits a fresh focus read
    // after the original worker returns. It never selects the remembered group.
    struct WithdrawnActivity {
        let witness: ObjectIdentifier
        let owner: StageEngineOwner
        let scope: StageGroupScope
        let group, request: UUID
        let input: [UInt32]
        var sawNativeSpaceChange = false

        func matchesNativeChange(witness: ObjectIdentifier, owner: StageEngineOwner?, scope: StageGroupScope,
                                 request: UUID?, input: [UInt32]) -> Bool {
            self.witness == witness && self.owner == owner && self.scope == scope && self.request == request && self.input == input
        }
    }
    private var withdrawnActivity: WithdrawnActivity?
    private var resumeScopes = Set<StageGroupScope>()
    @ObservationIgnored private var nativeSplitMenus = [StageGroupScope: (menu: NativeSplitMenuHandoff, home: UInt64)]()
    private var resumeEnqueued = false
    private var lastResumeAttempt: TimeInterval = 0
    private enum WallpaperState: Equatable { case ordinary, showing, returning }
    private var wallpaperState = WallpaperState.ordinary
    var wallpaperPaused: Bool { wallpaperState != .ordinary }
    private var wallpaperReturnedWithoutFocus = false
    private var revision: UInt64 = 0
    private var coldOpeningRevision = UUID()
    @ObservationIgnored private let minimizeObserver = IndependentStageMinimizeObserver()
    @ObservationIgnored private var minimizeTask: Task<Void, Never>?
    private var pendingMinimized = [DesktopWindowKey]()
    /// A late original-object AX notice can supply the missing read-only cue.
    /// It never confirms retirement and never extends the first probe's budget.
    @MainActor final class MinimizationNoticeCue {
        let deadline: TimeInterval
        private let clock: @MainActor () -> TimeInterval
        private(set) var event: UUID?
        private(set) var result: Bool?
        private(set) var cancelled = false
        private var waiter: CheckedContinuation<Void, Never>?
        var isWaiting: Bool { waiter != nil }

        init(deadline: TimeInterval, clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
            self.deadline = deadline; self.clock = clock
        }
        func join(_ event: UUID) -> Bool {
            guard !cancelled, clock() < deadline, self.event == nil else { return false }
            self.event = event
            return true
        }
        func complete(_ event: UUID, positive: Bool) -> Bool {
            guard !cancelled, clock() < deadline, self.event == event, result == nil else { return false }
            result = positive; wake()
            return true
        }
        private func wake() {
            let waiting = waiter; waiter = nil; waiting?.resume()
        }
        func cancel() { cancelled = true; wake() }

        func resolve(_ probe: IndependentStageMinimizeObserver.TransitionProbe,
                     current: @escaping @MainActor () -> Bool) async -> Bool {
            guard probe != .rejected, !Task.isCancelled, !cancelled, result != false,
                  current(), clock() < deadline else { return false }
            if probe == .minimized { return true }
            if let result { return result }
            // Only unreadable physical state waits for an independent real
            // notice. This monitor checks context/time, never window state.
            let monitor = Task { @MainActor [weak self] in
                while let self, !Task.isCancelled {
                    let remaining = self.deadline - self.clock()
                    guard current(), remaining > 0 else { self.cancel(); return }
                    do { try await Task.sleep(for: .seconds(min(0.02, remaining))) }
                    catch { return }
                }
            }
            defer { monitor.cancel() }
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    guard !Task.isCancelled, !cancelled, current(), clock() < deadline, result == nil else {
                        continuation.resume(); return
                    }
                    waiter = continuation
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.cancel() }
            }
            return !Task.isCancelled && !cancelled && current() && clock() < deadline && result == true
        }
    }
    private struct PendingMinimization {
        let intent: StageWindowMinimization, owner: StageEngineOwner, revision: UInt64
        let navigation: UUID, input: [UInt32]
        let original: IndependentStageMinimizeObserver.Original, topology: DesktopDisplayTopology
        let baseline: StageWindowSample?
        var noticeCue: MinimizationNoticeCue?
        var idleTopology: DesktopDisplayTopology?
        var promotedTopology: DesktopDisplayTopology?
        var probePassed = false
        var confirmed = false
        var finalRead: UUID?
        var retirementCommand: StageWindowCommand?
        var retirementMetadata: StageMetadataReadScope?
        var retirementTopologyHeld: DesktopDisplayTopology?
        var retirementKeepsTopology = false
    }
    @MainActor private final class FinalMinimizationReadContext {
        let id = UUID()
        let owner: StageEngineOwner, metadata: StageMetadataReadScope, baseline: StageWindowSample
        let visible: StageWindowState, original: IndependentStageMinimizeObserver.Original
        let revision: UInt64, navigation: UUID, input: [UInt32], topology: DesktopDisplayTopology
        var observation: StageFinalMinimizationRead?
        var intent: StageWindowMinimization?, heldTopology: DesktopDisplayTopology?
        var failed = false

        init(owner: StageEngineOwner, metadata: StageMetadataReadScope, baseline: StageWindowSample,
             visible: StageWindowState, original: IndependentStageMinimizeObserver.Original,
             revision: UInt64, navigation: UUID, input: [UInt32], topology: DesktopDisplayTopology) {
            self.owner = owner; self.metadata = metadata; self.baseline = baseline
            self.visible = visible; self.original = original; self.revision = revision
            self.navigation = navigation; self.input = input; self.topology = topology
        }
    }
    private var finalMinimizationRead: FinalMinimizationReadContext?
    private var minimizations = [DesktopWindowKey: PendingMinimization]()
    private var minimizationWaiters = [UUID: CheckedContinuation<Void, Never>]()
    private var watchedTopology: DesktopDisplayTopology?
    @ObservationIgnored private var coldReturnTask: Task<Void, Never>?
    private var coldReturnPending = false
    private var lastColdReturnAttempt: TimeInterval = 0

    private static let lifecycleTracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
    private static func traceKey(_ key: DesktopWindowKey) -> [String: Any] {
        ["pid": key.pid, "birth": key.birth, "window": key.number]
    }
    private func traceLifecycle(_ phase: String, source: String = #function,
                                file: StaticString = #fileID, line: UInt = #line,
                                fields: @autoclosure () -> [String: Any] = [:]) {
        guard Self.lifecycleTracing || (phase == "host-freeze" && IndependentStageTrace.acceptanceNavigation != nil) else { return }
        var facts = fields()
        if let notice = facts.removeValue(forKey: "event") { facts["noticeID"] = notice }
        facts["source"] = ["function": source, "file": String(describing: file), "line": line]
        facts["hostRevision"] = revision
        facts["generation"] = (engine?.session).map { $0.owner.generation.uuidString as Any } ?? NSNull()
        facts["releasing"] = releasing
        facts["recoveryRequested"] = recoveryRequested
        facts["terminationOwnsLane"] = terminationOwnsLane
        facts["wallpaperState"] = String(describing: wallpaperState)
        facts["minimizeTaskActive"] = minimizeTask != nil
        facts["pendingMinimizedCount"] = pendingMinimized.count
        facts["pendingMinimized"] = pendingMinimized.prefix(16).map { Self.traceKey($0) }
        facts["pendingMinimizedTruncated"] = pendingMinimized.count > 16
        IndependentStageTrace.record(phase, facts)
    }

    init(profile: URL?, store: StageGroupStore) {
        self.profile = profile
        admissions = profile.map { folder in Self.shipped.compactMap { StageWindowEngineAttestation.read($0,profile:folder) } } ?? []
        if let profile {
            do {
                let journal = try StageGroupCoordinator(store:store,profile:profile)
                try journal.finishExitedGuardianReturn { CornerExitedReturnReceipt.confirmed($0, in: profile) }
                try journal.withdrawVerifiedActivity()
                engine = StageWindowEngineController(coordinator:journal)
                coldReturnPending = journal.retainedOwner?.backend == .spaces
                unreadableLedger = false
            } catch { engine = nil; unreadableLedger = true }
        } else { engine = nil; unreadableLedger = false }
        minimizeObserver.nativeSplitMenuOpened = { [weak self] handoff in _ = self?.nativeSplitHandoff(handoff) }
        minimizeObserver.nativeFullScreenEntered = { [weak self] handoff in _ = self?.nativeSplitHandoff(handoff) }
        minimizeObserver.windowCreated = { [weak self] notice in self?.createdWindowObserved(notice) }
        minimizeObserver.focusedOriginalChanged = { [weak self] key, original in
            self?.witness?.observeArrivalFocus(key, original: original)
        }
    }

    func attach(to feed: CurrentDesktopWindows) {
        self.feed = feed
        if productCohort != nil || candidateMode || !Self.shipped.isEmpty || holdsDispatch { watchSystem() }
        if coldReturnPending { feed.observeStageOwnership(true); reconcileColdSpacesOwner() }
    }

    /// A cold foreground selection may need one more directory before it has a
    /// Witness. Absence of a controller is not proof that the old owner is gone.
    func coldOpeningCurrent() -> (@MainActor () -> Bool)? {
        guard let engine, let engineCurrent = engine.coldOpeningCurrent() else { return nil }
        let token = revision, coldToken = coldOpeningRevision
        func current() -> Bool {
            !Task.isCancelled && self.revision == token && self.coldOpeningRevision == coldToken &&
                self.engine === engine && engineCurrent() &&
                self.witness == nil && self.returnedWitnesses.isEmpty && self.granted == nil && self.consentRequest == nil &&
                self.heldGroups.isEmpty && self.heldSuccessor == nil && self.heldRefresh == nil &&
                self.minimizeTask == nil && self.pendingMinimized.isEmpty && self.releaseInput == nil &&
                !self.releasing && !self.recoveryRequested && !self.terminationOwnsLane && !self.unreadableLedger &&
                !self.wallpaperPaused && !self.wallpaperReturnedWithoutFocus &&
                self.coldReturnTask == nil && !self.coldReturnPending && self.resumeScopes.isEmpty && !self.resumeEnqueued
        }
        guard current() else { return nil }
        return current
    }

    private func hasIdleOwner(_ engine: StageWindowEngineController, session: StageEngineSession,
                              granted: Consent, witness: StageWindowEngineWitness) -> Bool {
        engine.canObserve && hasRetainedIdleOwner(engine, session: session, granted: granted, witness: witness)
    }

    private func hasRetainedIdleOwner(_ engine: StageWindowEngineController, session: StageEngineSession,
                                      granted: Consent, witness: StageWindowEngineWitness,
                                      allowingRefresh: Bool = false, allowingWallpaperReturn: Bool = false) -> Bool {
        let owner = session.owner
        return !session.isFrozen && !engine.coordinator.requiresRecovery &&
            engine.coordinator.retainedOwner == owner && granted.scope == witness.scope && granted.evidence == owner.evidence &&
            (heldRefresh == nil || allowingRefresh) && minimizeTask == nil && pendingMinimized.isEmpty &&
            !releasing && !recoveryRequested && !terminationOwnsLane && !unreadableLedger &&
            (!wallpaperPaused || (allowingWallpaperReturn && wallpaperState == .returning)) &&
            releaseInput == nil && heldSuccessor == nil &&
            coldReturnTask == nil && !coldReturnPending && !resumeEnqueued
    }

    /// Classifying an already held original is read-only. Use the same live
    /// owner/channel boundary as native full screen, not a new dispatch permit.
    private func canClassifyIdleMinimization(_ engine: StageWindowEngineController, session: StageEngineSession,
        granted: Consent, witness: StageWindowEngineWitness) -> Bool {
        !Task.isCancelled && engine.canObserveNativeFullScreenHandoff &&
            hasRetainedIdleOwner(engine, session: session, granted: granted, witness: witness, allowingRefresh: true) &&
            witness.canYieldIdleReadToMinimization(owner: session.owner) &&
            !StageManagerPreference.ownsWindowDispatch && AXIsProcessTrusted() && WindowContentPreview.sessionAvailable()
    }

    private func minimizationOwnsIdleRead(_ session: StageEngineSession) -> Bool {
        guard engine?.session === session, session.hasActiveSpacesChannel, minimizations.count == 1,
              let pending = minimizations.values.first, pending.owner == session.owner,
              pending.intent.source == .axNotice || pending.confirmed || pending.probePassed else { return false }
        return minimizationIsCurrent(pending.intent, owner: session.owner, requireConfirmation: false)
    }

    var isVerifyingIdleGroup: Bool { idleVerificationCurrent?() == true }

    func retainsIdleOwnerDuringIncompleteCatalog(_ snapshot: DesktopSnapshot) -> Bool {
        let verifying = isVerifyingIdleGroup
        let returning = verifying && wallpaperState == .returning
        guard snapshot.native?.catalogComplete == false,
              NativeSidebarNavigation.shared.idleGeneration != nil,
              let engine, let session = engine.session, let witness, let granted,
              !session.backendFailed,
              hasRetainedIdleOwner(engine, session: session, granted: granted, witness: witness,
                  allowingRefresh: true, allowingWallpaperReturn: returning) else { return false }
        // canObserve includes the complete management catalogue. That remains
        // necessary for a new witness, not for retaining this unchanged owner
        // while an idle observer publishes an incomplete window list. The same
        // owner also remains held throughout its existing HEALTH/read refresh;
        // that refresh still reports its own health and original-window failures.
        guard witness.retainsEnvironmentDuringIncompleteCatalog(snapshot, owner: session.owner,
            verifying: verifying, preservingWindowRows: returning) else { return false }
        retainedIdleCatalog = .init(snapshot: snapshot, revision: revision, owner: session.owner,
            session: ObjectIdentifier(session), witness: ObjectIdentifier(witness), granted: granted,
            navigationEpoch: NativeSidebarNavigation.shared.ownershipEpoch)
        return true
    }

    func minimizationObserverReadContext(for failed: DesktopSnapshot,
        navigation: NativeSidebarNavigation) -> CurrentDesktopWindows.IdleObserverReadContext? {
        guard failed.native?.catalogComplete == false,
              let idle = navigation.idleGeneration,
              let engine, let session = engine.session, let witness, let granted, let feed,
              minimizations.count == 1, let pending = minimizations.values.first,
              pending.confirmed, pending.retirementCommand == nil, pending.finalRead == nil,
              witness.canAwaitMinimizationObserver(pending.intent, owner: session.owner)
        else { return nil }
        let metadata = witness.minimizationMetadataWaitingForObserver(pending.intent, owner: session.owner)
        let key = DesktopWindowKey(pid: pending.intent.window.pid, birth: pending.intent.window.birth,
            number: pending.intent.window.number)
        let token = revision, navigationEpoch = navigation.ownershipEpoch, owner = session.owner
        func sameOwner() -> Bool {
            self.revision == token && self.engine === engine && engine.session === session &&
                session.owner == owner && self.witness === witness && self.granted == granted && self.feed === feed
        }
        func superseded() -> Bool {
            guard let metadata else { return false }
            return sameOwner() && !session.isFrozen && !session.backendFailed && session.hasActiveSpacesChannel &&
                !engine.coordinator.requiresRecovery && engine.coordinator.retainedOwner == owner &&
                !feed.hasMetadataReadReservation(metadata)
        }
        func current() -> Bool {
            !Task.isCancelled && sameOwner() && navigation.idleGeneration == idle &&
                navigation.ownershipEpoch == navigationEpoch &&
                self.minimizeTask != nil && self.heldRefresh == nil && self.minimizations.count == 1 &&
                self.minimizations[key]?.retirementCommand == nil && self.minimizations[key]?.finalRead == nil &&
                !session.isFrozen && !session.backendFailed && session.hasActiveSpacesChannel &&
                !engine.coordinator.requiresRecovery && engine.coordinator.retainedOwner == owner &&
                granted.scope == witness.scope && granted.evidence == owner.evidence &&
                !self.releasing && !self.recoveryRequested && !self.terminationOwnsLane && !self.unreadableLedger &&
                !self.wallpaperPaused && self.releaseInput == nil && self.heldSuccessor == nil &&
                self.coldReturnTask == nil && !self.coldReturnPending && !self.resumeEnqueued &&
                self.minimizationIsCurrent(pending.intent, owner: owner) &&
                (metadata.map { witness.minimizationMetadataWaitingForObserver(pending.intent, owner: owner) == $0 } ??
                    witness.canAwaitMinimizationObserver(pending.intent, owner: owner))
        }
        func eligible(_ snapshot: DesktopSnapshot) -> Bool {
            current() && witness.retainsEnvironmentDuringIncompleteCatalog(snapshot,
                owner: owner, minimization: pending.intent)
        }
        guard eligible(failed) else { return nil }
        return .init(current: current, sameOwner: sameOwner, superseded: superseded, eligible: eligible, accepts: { first, fresh in
            eligible(first) && fresh.sessionID == first.sessionID && fresh.scopes == first.scopes &&
                witness.holdsMinimizationEnvironment(fresh, intent: pending.intent, owner: owner) && current()
        }, revoke: { [weak self] in
            guard let self, sameOwner() else { return false }
            self.systemTakesOver(source: "unconfirmed-minimization-directory")
            return true
        })
    }

    func idleObserverReadContext(navigation: NativeSidebarNavigation) -> CurrentDesktopWindows.IdleObserverReadContext? {
        guard let idle = navigation.idleGeneration, let engine, let session = engine.session,
              let witness, let granted, session.owner.backend == .spaces else { return nil }
        let token = revision, navigationEpoch = navigation.ownershipEpoch, owner = session.owner
        func sameOwner() -> Bool {
            self.revision == token && self.engine === engine && engine.session === session &&
                session.owner == owner && self.witness === witness
        }
        func healthyOwner() -> Bool {
            sameOwner() && self.granted == granted && !session.isFrozen && !session.backendFailed &&
                session.hasActiveSpacesChannel && !engine.coordinator.requiresRecovery && engine.coordinator.retainedOwner == owner
        }
        func current() -> Bool {
            !Task.isCancelled && navigation.idleGeneration == idle && navigation.ownershipEpoch == navigationEpoch &&
                sameOwner() && self.granted == granted &&
                engine.canObserve && self.hasRetainedIdleOwner(engine, session: session, granted: granted,
                    witness: witness, allowingRefresh: true)
        }
        // Capture alone grants nothing; the feed checks the full current closure
        // before its first native await, without repeating these live checks here.
        return witness.idleObserverReadContext(owner: owner, current: current, sameOwner: sameOwner,
            successor: { self.minimizationOwnsIdleRead(session) }, healthyOwner: healthyOwner, settled: { sample in
            engine.coordinator.observesActiveGroup(sample, owner: owner, mayManage: session.mayManage)
        }, revoke: { [weak self, weak session] in
            guard let self, session != nil, sameOwner() else { return false }
            self.systemTakesOver()
            return true
        })
    }

    /// The original pipe worker has already restored its retained objects. A new
    /// Host only observes the terminal and current physical state; it never sends
    /// the old WAL to a replacement worker or restores from saved numeric hints.
    private func reconcileColdSpacesOwner() {
        let now = ProcessInfo.processInfo.systemUptime
        // This only verifies the departed worker and real returned windows. Let
        // an existing cold recovery finish while a quit waits for that proof.
        guard coldReturnPending, coldReturnTask == nil, !releasing,
              now - lastColdReturnAttempt >= 1, let profile, let engine, engine.session == nil else { return }
        lastColdReturnAttempt = now
        coldReturnTask = Task { [weak self] in
            defer { self?.coldReturnTask = nil }
            do {
                guard let plan = try engine.coordinator.coldSpacesReturn() else {
                    self?.coldReturnPending = false; self?.updateReleasedObservation(); return
                }
                guard let completion = SpacesWorkerLifecycle.completed(owner: plan.owner, profile: profile) else {
                    SpacesWorkerLifecycle.trace("cold-return-awaits-original-worker"); return
                }
                let returned: Bool
                if completion.previousBoot { returned = true }
                else { returned = await StageHostAccess.confirmsColdSpacesReturn(plan.windows, hiddenSpaces: plan.hiddenSpaces) }
                guard returned, !Task.isCancelled, let self, !self.releasing,
                      engine.session == nil,
                      SpacesWorkerLifecycle.completed(owner: plan.owner, profile: profile) == completion else {
                    SpacesWorkerLifecycle.trace("cold-return-physical-read-unconfirmed"); return
                }
                try engine.coordinator.finishColdSpacesReturn(plan, workerFinished: true, physicalReturnConfirmed: true)
                self.coldReturnPending = false; self.recoveryRequested = false
                self.observedCapability = nil; self.needsReassessment = true
                self.updateReleasedObservation()
                self.feed?.changed()
                SpacesWorkerLifecycle.trace("cold-return-confirmed", ["previousBoot": completion.previousBoot,
                    "windows": plan.windows.count, "hiddenSpaces": plan.hiddenSpaces.count])
            } catch { SpacesWorkerLifecycle.trace("cold-return-rejected", ["error": String(describing: error)]) }
        }
    }

    /// Initial sample, wake/unlock and display notifications re-evaluate the installed environment.
    /// They never enroll a new writer or infer that a pre-restart AX reference survived.
    func observeEnvironment(_ snapshot: DesktopSnapshot?) {
        if snapshot?.native?.catalogComplete != false { retainedIdleCatalog = nil }
        reconcileColdSpacesOwner()
        guard productCohort != nil || candidateMode || !Self.shipped.isEmpty, let profile else { return }
        if wallpaperPaused {
            // Incomplete/animated geometry is not a native desktop handoff. A
            // positively different current Space or native Stage Manager is.
            if snapshot?.native?.stageManagerEnabled == true {
                systemTakesOver()
            } else if let witness, let current = snapshot?.scopes.first(where: {
                $0.displayID == witness.scope.display.uuidString
            })?.records.first(where: \.isCurrent),
                current.nativeUUID != nil, current.ordinaryUUID != witness.scope.nativeSpace {
                systemTakesOver()
            } else { verifyWallpaperReturn() }
            return
        }
        if let snapshot, minimizations.count == 1, let pending = minimizations.values.first,
           minimizationIsCurrent(pending.intent, owner: pending.owner, requireConfirmation: false),
           witness?.holdsMinimizationEnvironment(snapshot, intent: pending.intent, owner: pending.owner) == true {
            // Only the pending original transition may hold a complete changed
            // usable-area snapshot. New writes are blocked until Core's two
            // full observations and durable layout commit promote that basis.
            return
        }
        if let snapshot, retainsIdleOwnerDuringIncompleteCatalog(snapshot) {
            // The observer still publishes this incomplete management result:
            // no new action may borrow the last complete window proof. Keep the
            // original owner and AX observers until the next ordinary read;
            // a bystander appearing/disappearing is not a native handoff.
            needsReassessment = true
            return
        }
        // Nil/unproven environments and different ordinary desktops retain the
        // original takeover path, independently of cached build attestation.
        guard let snapshot, snapshot.native?.stageManagerEnabled == false, snapshot.native?.catalogComplete == true,
              witness.map({ $0.homeCatalog(snapshot) != nil }) != false else {
            if !needsReassessment || granted != nil || consentRequest != nil || engine?.session?.isFrozen == false {
                // The environment publisher can win the race with AXResized.
                // Read the retained active originals before freeze detaches that
                // observer; a Space change or a missing catalog is not evidence
                // that macOS changed their frames during native full screen.
                systemEnvironmentTakesOver()
            }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard needsReassessment || now-lastEnvironmentalRead >= 2 else { return }
        needsReassessment = false
        lastEnvironmentalRead = now
        let records = Self.shipped.compactMap { StageWindowEngineAttestation.read($0,profile:profile) }
        if admissions != records { witness?.cancelArrivals(); admissions = records; granted = nil; consentRequest = nil }
        let environment = StageWindowEngineAttestation.installedEnvironment(snapshot)
        let selected = environment.flatMap {
            engine?.preferredRecord(records, in: $0)
        }
        let candidateAvailable = candidateMode && environment?.permissions?.contains(.accessibility) == true
        if productCohort != nil {
            let available = cohortAvailable(environment)
            observedCapability = available ? .spaces : nil
            if let session = engine?.session, !session.isFrozen, !available || session.owner.evidence != productCohort?.grant.request.evidenceID {
                systemTakesOver()
            }
            return
        }
        observedCapability = candidateAvailable ? .spaces : selected?.backend
        guard let session = engine?.session, !session.isFrozen else { return }
        if session.qualifiedHiddenState == nil || (candidateMode ? !candidateAvailable : selected?.evidence != session.owner.evidence) { systemTakesOver() }
    }

    /// The directory can show positively identified ordinary windows even when every visibility provider is unsupported.
    func updateGroupProjection(_ raw: DesktopSnapshot, current: @MainActor () -> Bool) async {
        guard current(), !wallpaperPaused else { return }
        // A system takeover ends the writer, not the retained AX object's identity. Two
        // ordinary observations can reconnect its new sidebar appearance to its group.
        for returned in returnedWitnesses.values { returned.observeReturnedLifetimes(raw) }
        groupProjection = nil
        guard Self.needsDirectoryRead(raw), let measure = try? StageHostAccess.groupProjectionReader() else { return }
        let projection = await Self.projectGroups(raw, current: current, measure: measure)
        if current() { groupProjection = projection }
    }

    static func needsDirectoryRead(_ raw: DesktopSnapshot) -> Bool {
        guard raw.native?.population == .workWindows, raw.native?.catalogComplete == true,
              raw.native?.stageManagerEnabled == false, raw.native?.windowLimitReached == false else { return false }
        return raw.windows.contains { window in
            guard let m = window.metadata, m.isOnscreen == true, m.fullScreen != true, m.minimized != true,
                  let home = raw.scopes.first(where: { $0.displayID == window.displayID })?.records.first(where: \.isCurrent),
                  home.ordinaryUUID != nil, window.membership == .known(recordIDs: [home.id]),
                  DesktopWindowKey(window) != nil else { return false }
            return raw.native?.accessibility == .denied || (m.overviewOrdinaryRole != false && (m.overviewOrdinaryRole == nil || m.minimized == nil))
        }
    }

    static func projectGroups(_ raw: DesktopSnapshot, current: @MainActor () -> Bool = { true },
        measure: @escaping @Sendable (NativeSpaceWindow, OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation?) async -> DesktopSnapshot? {
        guard needsDirectoryRead(raw) else { return nil }
        // Charge time spent querying AX. Time yielded to the UI cannot exhaust the remaining rows.
        var remainingReadTime: TimeInterval = 1
        var copy = raw, confirmed = false
        for i in raw.windows.indices {
            let w = raw.windows[i]
            guard let record = raw.scopes.first(where: { $0.displayID == w.displayID })?.records.first(where: \.isCurrent),
                  let uuid = record.ordinaryUUID, w.membership == .known(recordIDs: [record.id]),
                  let key = DesktopWindowKey(w), var m = w.metadata else { continue }
            // Preserve observations made by an independently authorized reader.
            if raw.native?.accessibility != .denied && (m.overviewOrdinaryRole == false || (m.overviewOrdinaryRole == true && m.minimized != nil)) { continue }
            // With a denied reader, clear all its role fields before upgrading the projection to partial.
            let visibleCandidate = m.isOnscreen == true && m.fullScreen != true && m.minimized != true
            m.overviewOrdinaryRole = nil
            m.minimized = nil
            if visibleCandidate && remainingReadTime > 0 {
                guard !Task.isCancelled, current() else { return nil }
                let member = NativeSpaceWindow(pid: key.pid, birth: key.birth, number: key.number)
                let home = OrdinaryDesktopIdentity(display: w.displayID, record: record.id, uuid: uuid)
                // Yielding immediately before a synchronous AX read still runs that
                // read on MainActor. Keep the read sequential, but let the UI deliver
                // new input and fresh Dock observations while it is in flight.
                let (reading, elapsed) = await Task.detached(priority: .userInitiated) {
                    let started = ProcessInfo.processInfo.systemUptime
                    let result = Result { try measure(member, home) }
                    return (result, ProcessInfo.processInfo.systemUptime - started)
                }.value
                remainingReadTime -= elapsed
                guard !Task.isCancelled, current() else { return nil }
                do {
                    if let s = try reading.get() {
                        if s.id.pid == key.pid, s.id.launch == key.birth, s.id.number == key.number,
                           s.membership == UInt64(record.id), s.frame == m.globalFrame, s.onscreen == m.isOnscreen {
                            m.overviewOrdinaryRole = true; m.fullScreen = false; m.minimized = s.minimized
                            m.overviewIsPresented = s.onscreen && !s.minimized && m.overviewSpaceID == record.id
                            confirmed = true
                        }
                    } else { m.overviewOrdinaryRole = false }
                } catch { /* This surface stays unconfirmed. */ }
            }
            copy.windows[i].metadata = m
        }
        guard confirmed || raw.native?.accessibility == .denied else { return nil }
        copy.native?.accessibility = confirmed ? .partial : .denied
        return copy
    }

    func snapshotForGroups(_ raw: DesktopSnapshot) -> DesktopSnapshot {
        guard let groupProjection, groupProjection.sessionID == raw.sessionID,
              groupProjection.revision == raw.revision else { return raw }
        return groupProjection
    }

    private func watchSystem() {
        guard watchers.isEmpty else { return }
        watchedTopology = try? DesktopDisplayTopology()
        let workspace = NSWorkspace.shared.notificationCenter
        watchers.append((workspace, workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                object: nil, queue: .main) { [weak self] notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                self?.witness?.cancelArrivals(unlessFocusedPID: pid)
                self?.feed?.changed()
            }
        }))
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            watchers.append((workspace,workspace.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.systemTakesOver(nativeSpaceChanged: name == NSWorkspace.activeSpaceDidChangeNotification,
                                          source: name.rawValue)
                }
            }))
        }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.sessionDidBecomeActiveNotification] {
            watchers.append((workspace,workspace.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.needsReassessment = true
                    self?.feed?.changed()
                }
            }))
        }
        let app = NotificationCenter.default
        let observer = app.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let current = try? DesktopDisplayTopology()
                let unchanged = current != nil && current == self.watchedTopology
                self.traceLifecycle("screen-parameters-observed", fields: ["unchanged": unchanged,
                    "readable": current != nil, "previousReadable": self.watchedTopology != nil,
                    "previousTopology": Self.traceTopology(self.watchedTopology),
                    "currentTopology": Self.traceTopology(current)])
                if !unchanged && !self.holdsMinimizationTopology(current) && !self.holdsFinalMinimizationReadTopology(current)
                    && !self.observeIdleMinimization(at: current) {
                    self.systemTakesOver(source: NSApplication.didChangeScreenParametersNotification.rawValue)
                }
                self.needsReassessment = true; self.feed?.changed()
            }
        }
        watchers.append((app,observer))
    }

    /// Serialize only the two authoritative values already used by the screen
    /// guard. Diagnostics cannot reread NSScreen or turn a change into a pass.
    private static func traceTopology(_ topology: DesktopDisplayTopology?) -> Any {
        guard let topology else { return NSNull() }
        func rect(_ value: SurfaceRect?) -> Any {
            guard let value else { return NSNull() }
            let values = [value.x, value.y, value.width, value.height]
            return values.allSatisfy(\.isFinite) ? values as Any : NSNull()
        }
        return ["fingerprint": topology.fingerprint, "separateSpaces": topology.separateSpaces,
            "displays": topology.displays.map { display -> [String: Any] in
                ["id": display.id, "frame": rect(display.frame), "usable": rect(display.usable),
                 "scale": display.backingScale.isFinite ? display.backingScale as Any : NSNull(),
                 "rotation": display.rotationDegrees]
            }] as [String: Any]
    }

    private func stopWatching() {
        minimizeObserver.stop()
        watchedTopology = nil
        for (center,observer) in watchers { center.removeObserver(observer) }
        watchers.removeAll()
    }

    /// Physical ownership and unresolved recovery are separate from AppKit's
    /// final termination wait. Neither a failed quit nor an exited worker clears them.
    var holdsDispatch: Bool { unreadableLedger || coldReturnPending || releasing || engine?.holdsWindowDispatch == true }
    var blocksWindowDispatch: Bool { terminationOwnsLane || holdsDispatch }
    var routesGroupChoice: Bool { productCohort != nil || candidateMode || !admissions.isEmpty || blocksWindowDispatch }

    /// A global roster change does not make the native desktop unreadable. Only
    /// an already retained owner may proceed to its original window witnesses;
    /// this neither enrolls a new owner nor supplies a window-write receipt.
    func permitsOwnedWindowObservation(in snapshot: DesktopSnapshot, on display: String) -> Bool {
        guard !releasing, !terminationOwnsLane, !recoveryRequested, !unreadableLedger,
              !wallpaperPaused, !coldReturnPending, releaseInput == nil,
              let engine, let session = engine.session, let witness, let granted,
              !session.isFrozen, !session.backendFailed,
              session.owner.backend == .spaces, engine.coordinator.retainedOwner == session.owner,
              granted.scope == witness.scope, granted.evidence == session.owner.evidence,
              UUID(uuidString: display) == witness.scope.display else { return false }
        return witness.permitsBoundObservationEnvironment(snapshot, owner: session.owner)
    }

    private func canHandOffDisplay(to scope: StageGroupScope) -> Bool {
        guard productCohort == nil, let engine, let session = engine.session, let witness, let granted,
              session.owner.backend == .spaces, witness.scope.display != scope.display,
              engine.canAttemptOwnedRelease else { return false }
        // A completed predecessor may leave a queued successor hint. Returning
        // that owner does not reuse its idle proof or the predecessor's choice.
        return !session.isFrozen && !engine.coordinator.requiresRecovery &&
            engine.coordinator.retainedOwner == session.owner && granted.scope == witness.scope &&
            granted.evidence == session.owner.evidence && minimizeTask == nil && pendingMinimized.isEmpty &&
            !releasing && !recoveryRequested && !terminationOwnsLane && !unreadableLedger &&
            !wallpaperPaused && releaseInput == nil && coldReturnTask == nil && !coldReturnPending && !resumeEnqueued
    }

    func offersGroupSelection(on source: NativeSidebarDestination) -> Bool {
        guard source.kind == .ordinary, let display = UUID(uuidString: source.display) else { return false }
        let scope = StageGroupScope(display: display, nativeSpace: source.uuid)
        return !wallpaperPaused && observedCapability != nil && !needsReassessment && !recoveryRequested && !unreadableLedger &&
            !releasing && !terminationOwnsLane && engine?.coordinator.requiresRecovery == false &&
            engine?.session?.isFrozen != true && ((witness?.matches(scope) ?? true) || canHandOffDisplay(to: scope)) &&
            management?.permitsStageEngine(on: source.display) == true
    }

    /// A single owner follows an explicit selection onto another display only
    /// after returning every original window on the previous display. This does
    /// not retain simultaneous hidden workgroups on both displays.
    func prepareDisplaySelection(_ member: NativeSidebarMember, in feed: CurrentDesktopWindows,
                                 current: @escaping @MainActor () -> Bool) async throws -> DesktopSnapshot? {
        guard let location = member.location else { throw StageSwitchError.incomplete }
        // The ordinary visible-member route reads its new directory after this
        // call. Drain the original idle task on this display too: otherwise its
        // late publication or scope teardown can replace that fresh evidence
        // before groupChoice reaches its own (too late) idle wait.
        let originalRevision = revision, controller = engine, originalSession = engine?.session, originalWitness = witness
        if let controller, let originalSession, let originalWitness,
           originalWitness.scope.display != location.display,
           releasing || recoveryRequested || originalSession.isFrozen || controller.coordinator.requiresRecovery {
            return try await Self.readAfterDisplayReturn(member, current: current, returnWindows: {
                guard current(), self.engine === controller, controller.session === originalSession,
                      self.witness === originalWitness else { return false }
                self.ordinaryContextObserved()
                await self.releaseTask?.value
                return controller.session == nil && self.witness == nil && !self.blocksWindowDispatch &&
                    !self.recoveryRequested && !controller.coordinator.requiresRecovery && controller.coordinator.retainedOwner == nil &&
                    self.returnedWitnesses[originalWitness.scope] === originalWitness &&
                    originalWitness.returnedOwnership?.owner == originalSession.owner &&
                    originalWitness.returnedOwnership?.session == ObjectIdentifier(originalSession)
            }, read: { await feed.readAfterAction() })
        }
        try await Self.waitForIdleRefresh(heldRefresh) {
            current() && self.feed === feed && self.revision == originalRevision &&
                self.engine === controller && self.engine?.session === originalSession &&
                self.witness === originalWitness && !self.releasing && !self.terminationOwnsLane
        }
        guard let original = witness else { return nil }
        guard original.scope.display != location.display else { return nil }
        guard offersGroupSelection(on: member.source), let engine, let session = engine.session,
              canHandOffDisplay(to: .init(display: location.display, nativeSpace: location.spaceUUID)) else {
            throw StageSwitchError.busy
        }
        let previousOwner = session.owner
        return try await Self.readAfterDisplayReturn(member, current: current, returnWindows: {
            guard current(), self.witness === original, self.engine === engine, engine.session === session,
                  engine.coordinator.retainedOwner == previousOwner else { return false }
            // Keep the original grant/receivers until the existing physical
            // return and worker terminal checks have completed successfully.
            await self.release(source: "explicit-display-selection")
            return self.engine === engine && engine.session == nil && self.witness == nil &&
                !self.blocksWindowDispatch && !self.recoveryRequested && !engine.coordinator.requiresRecovery &&
                engine.coordinator.retainedOwner == nil
        }, read: { await feed.readAfterAction() })
    }

    /// Waiting grants no read or write authority. A safe idle interruption may
    /// yield to this click; a changed intent or owner must start no fresh read.
    static func waitForIdleRefresh(_ refresh: Task<Void, Never>?, current: @MainActor () -> Bool) async throws {
        await refresh?.value
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
    }

    /// This read proves the original click still names the same current home
    /// after return. It grants no new owner; ordinary cold selection supplies
    /// the retained AX bindings and complete physical proofs that follow.
    static func readAfterDisplayReturn(_ member: NativeSidebarMember, current: @MainActor () -> Bool,
        returnWindows: @MainActor () async -> Bool,
        read: @MainActor () async -> DesktopSnapshot?) async throws -> DesktopSnapshot {
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        guard await returnWindows() else { throw StageSwitchError.recoveryRequired }
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        let began = Date(), uptime = ProcessInfo.processInfo.systemUptime
        guard let fresh = await read(), !Task.isCancelled, current(),
              fresh.sampledFrom > began, fresh.native.map({ $0.beganUptime > uptime }) == true,
              let catalog = StageWindowEngineWitness.homeCatalog(fresh, display: member.source.display,
                  space: member.source.uuid, session: member.source.session, topology: member.source.topology),
              catalog.current.id == member.source.space,
              fresh.windows.filter({ $0.metadata?.number == member.key.number }).count == 1,
              let selected = member.resolve(fresh), selected.membership == .known(recordIDs: [member.source.space]),
              selected.metadata?.isOnscreen == true, selected.metadata?.minimized != true,
              selected.metadata?.fullScreen != true else { throw StageSwitchError.interrupted }
        return fresh
    }

    func observeDirectory(_ candidates: [StageGroupWindow], in store: StageGroupStore, completeCatalog: Bool = false) throws {
        guard !wallpaperPaused else { return }
        try reconcileApplicationExclusions(excludedGroupMembers(in: store), in: store)
        if !blocksWindowDispatch { try store.observe(candidates, completeCatalog: completeCatalog) }
        else if let scope = witness?.scope { try store.observe(candidates, preserving: scope.display, completeCatalog: completeCatalog) }
    }

    func reconcileApplicationExclusions(_ excluded: Set<NativeSpaceWindow>, in store: StageGroupStore) throws {
        guard !excluded.isEmpty else { return }
        let affected = Set(store.directory.displays.flatMap { display in
            display.groups.compactMap { group -> StageGroupScope? in
                guard let space = group.nativeSpace, group.members.contains(where: { excluded.contains($0.windowHint) }) else { return nil }
                return .init(display: display.id, nativeSpace: space)
            }
        })
        if blocksWindowDispatch {
            // The existing grant and retained originals remain the authority for
            // return. New application preferences never rewrite that authority.
            if !releasing, !terminationOwnsLane, engine?.session?.isFrozen == false {
                systemTakesOver(source: "application-rule-changed")
            }
            resumeScopes.subtract(affected)
            return
        }
        let returned = returnedWitnesses.values.filter { witness in
            excluded.contains { witness.lifetime(of: $0) != nil }
        }
        if !returned.isEmpty {
            guard let feed, returned.allSatisfy({ $0.returnedMembersAreBound(in: feed) }) else { return }
        }
        let removed = try store.exclude(excluded) { key in
            engine?.coordinator.permitsRetirement(of: key) != false && witness?.hasVisibilityClaim(key) != true
        }
        guard !removed.isEmpty else { return }
        granted = nil
        consentRequest = nil
        resumeScopes.subtract(affected)
        updateReleasedObservation()
    }

    private func retire(_ departures: [StageWindowDeparture], from store: StageGroupStore) throws -> Bool {
        guard !departures.isEmpty, !unreadableLedger, !releasing, !terminationOwnsLane else { return false }
        let retired = try store.retire(departures) { key in
            engine?.coordinator.permitsRetirement(of: key) != false && witness?.hasVisibilityClaim(key) != true
        }
        for item in departures where retired.contains(item.window) {
            witness?.discard(item)
            // System handoff moves the original witness out of `witness`
            // before process/closed-window retirement commits. Its read-only
            // return guard must consume that same positive departure too.
            for returned in returnedWitnesses.values { returned.discard(item) }
            productCohort?.retire(item.window)
        }
        return !retired.isEmpty
    }

    func processEnded(_ pid: Int32, in feed: CurrentDesktopWindows) async throws {
        let enrolled = witness?.contains(pid: pid) == true
        if wallpaperPaused { if enrolled { recoveryRequested = true }; return }
        if enrolled { systemTakesOver(); await releaseTask?.value }
        let departed = try await StageWindowDeparture.exited(pid: pid, bound: feed.groups.boundWindows(of: pid))
        if try retire(departed, from: feed.groups) { feed.changed() }
        if enrolled { ordinaryContextObserved() }
    }

    /// Membership edits and ordinary tiling share the sidebar's serialized intent lane.
    func prepareForGroupEdit(current: @MainActor () -> Bool) async throws {
        guard current(), !wallpaperPaused, !unreadableLedger, !terminationOwnsLane, !releasing else { throw StageSwitchError.interrupted }
        granted = nil
        consentRequest = nil
        if coldReturnPending {
            reconcileColdSpacesOwner()
            await coldReturnTask?.value
            guard !coldReturnPending, current() else { throw StageSwitchError.recoveryRequired }
        }
        if holdsDispatch { await release() }
        guard !blocksWindowDispatch else { throw StageSwitchError.recoveryRequired }
        guard current() else { throw StageSwitchError.interrupted }
        if let feed, !returnedWitnesses.isEmpty {
            guard await feed.readAfterAction() != nil, current(),
                  await feed.readAfterAction() != nil, current() else { throw StageSwitchError.interrupted }
            for returned in returnedWitnesses.values where returned.homeCatalog(feed.snapshot) != nil {
                guard returned.returnedMembersAreBound(in: feed) else { throw StageSwitchError.interrupted }
            }
        }
    }

    func prepareHeldGroupEdit(_ held: HeldGroup, in feed: CurrentDesktopWindows,
                              current: @escaping @MainActor () -> Bool) async throws -> DesktopSnapshot {
        guard current(), heldGroups.contains(held), engine?.session?.owner == held.owner,
              let witness, witness.matches(held.scope),
              engine?.coordinator.confirmsHidden(group: held.id, member: held.member, state: held.state,
                  scope: held.scope, owner: held.owner) == true else { throw StageSwitchError.ownership }
        try await prepareForGroupEdit(current: current)
        guard let fresh = await feed.readAfterAction(), current(), witness.homeCatalog(fresh) != nil else {
            throw StageSwitchError.interrupted
        }
        return snapshotForGroups(fresh)
    }

    func answerConsent(allow: Bool) {
        if allow { granted = consentRequest }
        consentRequest = nil
    }

    /// Show Desktop transforms the active windows but does not acquire our hidden
    /// groups. Keep their real leases while the native animation owns presentation.
    func setWallpaperHeld(_ held: Bool) {
        if held {
            guard wallpaperState != .showing else { return }
            wallpaperState = .showing
            wallpaperReturnedWithoutFocus = false
            if let witness, let feed, engine?.session?.owner.backend == .spaces,
               feed.groups.activeGroup(in: witness.scope) != nil { resumeScopes.insert(witness.scope) }
            minimizeObserver.stop()
            witness?.cancelArrivals()
            heldRefresh?.cancel()
        } else if wallpaperState == .showing {
            wallpaperState = .returning
            needsReassessment = true
            feed?.changed()
        }
    }

    private func verifyWallpaperReturn() {
        guard wallpaperState == .returning, !releasing, !terminationOwnsLane,
              heldRefresh == nil, minimizeTask == nil, let feed else { return }
        guard let engine, let session = engine.session, let witness else {
            wallpaperState = .ordinary
            feed.changed()
            return
        }
        guard management?.permitsStageEngine(on: witness.scope.display.uuidString) == true else { return }
        if recoveryRequested || session.isFrozen || engine.coordinator.requiresRecovery {
            systemTakesOver()
            return
        }
        guard engine.canObserve else { return }
        let navigation = NativeSidebarNavigation.shared
        guard let idle = navigation.idleGeneration else { return }
        let token = revision, scope = witness.scope
        let navigationEpoch = navigation.ownershipEpoch, input = NativeSelectionPermit.inputCounters()
        let originalGrant = granted
        heldRefresh = Task { [weak self, weak feed] in
            guard let self, let feed else { return }
            defer { idleVerificationCurrent = nil; heldRefresh = nil }
            idleVerificationCurrent = { [weak self, weak feed] in
                guard let self, let feed, let originalGrant else { return false }
                return !Task.isCancelled && self.wallpaperState == .returning && self.revision == token &&
                    navigation.idleGeneration == idle && navigation.ownershipEpoch == navigationEpoch &&
                    NativeSelectionPermit.inputCounters() == input && self.feed === feed &&
                    self.engine === engine && engine.session === session && self.witness === witness &&
                    self.granted == originalGrant && !session.backendFailed && self.heldRefresh != nil &&
                    self.hasRetainedIdleOwner(engine, session: session, granted: originalGrant,
                        witness: witness, allowingRefresh: true, allowingWallpaperReturn: true)
            }
            do {
                var previous: StageWindowSample?
                for _ in 0..<2 {
                    // A bystander can appear during the native return animation.
                    // Wait for the next ordinary publication when its directory
                    // is incomplete; every original still needs the full read.
                    guard let sample = try await Self.readIdleGroup(scope: scope,
                        current: { self.isVerifyingIdleGroup },
                        retains: { self.retainsIdleOwnerDuringIncompleteCatalog($0) },
                        read: { try await session.read(scope, current: { self.isVerifyingIdleGroup }) }) else { return }
                    guard !Task.isCancelled, wallpaperState == .returning, token == revision,
                          engine.coordinator.observesActiveGroup(sample, owner: session.owner,
                              mayManage: session.mayManage, requiringActiveFocus: false),
                          previous.map({ $0.windows == sample.windows && $0.workArea == sample.workArea &&
                              $0.nativeID == sample.nativeID && $0.sequence < sample.sequence }) != false else {
                        throw StageSwitchError.incomplete
                    }
                    previous = sample
                }
                try await session.checkHealth()
                guard isVerifyingIdleGroup else { throw StageSwitchError.interrupted }
                wallpaperState = .ordinary
                needsReassessment = true
                observedCapability = nil
                wallpaperReturnedWithoutFocus = previous?.focus == nil
                resumeScopes.remove(scope)
                projectHeld(feed.groups, in: scope)
                await armArrivals(in: feed, revision: token)
                // A new published catalogue re-evaluates capability before any R4
                // selection is offered; keep the metadata loop even with panels hidden.
                feed.observeStageOwnership(true)
                feed.changed()
            } catch {
                guard !Task.isCancelled, wallpaperState == .returning, token == revision else { return }
                // An interrupted transaction or changed member requires the existing
                // real return/recovery path, after the native desktop has returned.
                systemTakesOver()
                feed.changed()
            }
        }
    }

    func freeze(source: String = #function, file: StaticString = #fileID, line: UInt = #line) {
        retainedIdleCatalog = nil
        coldOpeningRevision = UUID()
        traceLifecycle("host-freeze", source: source, file: file, line: line)
        retiredFocusSuccessor = nil
        if wallpaperPaused {
            groupProjection = nil
            minimizeObserver.stop()
            clearMinimizations()
            witness?.cancelArrivals()
            heldRefresh?.cancel()
            return
        }
        heldSuccessor = nil
        needsReassessment = true
        observedCapability = nil
        groupProjection = nil
        feed?.stageGallery?.clearHeldPictures()
        minimizeObserver.stop()
        traceLifecycle("minimize-pending-cleared", source: source, file: file, line: line,
                       fields: ["reason": "freeze"])
        clearMinimizations()
        witness?.cancelArrivals()
        consentRequest = nil
        granted = nil
        heldGroups = []
        heldRefresh?.cancel()
        guard let engine, engine.holdsWindowDispatch else { return }
        revision &+= 1
        recoveryRequested = true
        engine.invalidate(source: source, file: file, line: line)
    }

    private func handoffObservedFullScreenBeforeEnvironmentTakeover() -> Bool {
        guard !releasing, !terminationOwnsLane, !wallpaperPaused,
              let engine, engine.canObserveNativeFullScreenHandoff, let session = engine.session,
              session.owner.backend == .spaces, !session.isFrozen,
              let feed, let witness, let granted, granted.scope == witness.scope,
              granted.evidence == session.owner.evidence,
              let active = feed.groups.activeGroup(in: witness.scope),
              let group = feed.groups.groups(in: witness.scope).first(where: { $0.id == active }),
              group.verifiedActive == true, group.needsReorganization != true else { return false }
        for member in group.members {
            let window = member.windowHint
            guard let lifetime = granted.lifetimes[window],
                  feed.groups.isBound(member, to: lifetime) else { continue }
            let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
            guard let handoff = minimizeObserver.fullScreenTransition(for: key) else { continue }
            // This rechecks the original group, owner and exact retained receiver,
            // then uses the same marker and release as the AX notification path.
            if nativeSplitHandoff(handoff) { return true }
        }
        return false
    }

    @discardableResult
    private func nativeSplitHandoff(_ menu: NativeSplitMenuHandoff) -> Bool {
        guard !releasing, !terminationOwnsLane, !wallpaperPaused, let engine,
              // A menu is still ordinary; positive AXFullScreen may arrive only
              // after the ordinary environment has already become unavailable.
              (menu.selection != nil ? engine.canObserve : engine.canObserveNativeFullScreenHandoff),
              let session = engine.session, session.owner.backend == .spaces, !session.isFrozen,
              let feed, let witness, let granted, granted.scope == witness.scope,
              granted.evidence == session.owner.evidence,
              heldGroups.contains(where: { $0.owner == session.owner && $0.scope == witness.scope }),
              let active = feed.groups.activeGroup(in: witness.scope),
              let group = feed.groups.groups(in: witness.scope).first(where: { $0.id == active }),
              group.verifiedActive == true, group.needsReorganization != true else { return false }
        let original = NativeSpaceWindow(pid: menu.key.pid, birth: menu.key.birth, number: menu.key.number)
        guard let lifetime = granted.lifetimes[original],
              let member = group.members.first(where: { $0.windowHint == original }),
              feed.groups.isBound(member, to: lifetime), witness.matchesRetainedReceiver(original, menu.source) else { return false }
        let home: UInt64
        if menu.selection != nil {
            guard let observedHome = menu.originalHome(in: witness.scope), menu.stillFocusedInMenu() else { return false }
            home = observedHome
        } else {
            // The original AX receiver has already positively reported native
            // full screen. Its ordinary membership may be gone before the
            // WindowServer publishes a complete new Space, so keep the home
            // retained by this same worker/lifetime for the eventual resume.
            guard let retained = witness.retainedMemberIdentity(original, owner: session.owner),
                  retained.lifetime == lifetime else { return false }
            home = retained.home
            witness.prepareNativeFullScreenReturn(retained, owner: session.owner) { [weak self, weak session, weak witness] in
                guard let self, let session, let witness else { return false }
                return self.engine?.session === session && self.witness === witness
            }
        }
        nativeSplitMenus[witness.scope] = (menu, home)
        traceLifecycle("native-split-menu-handoff", fields: ["original": Self.traceKey(menu.key), "home": home,
            "scope": witness.scope.display.uuidString, "owner": session.owner.generation.uuidString,
            "menuOpened": menu.selection != nil])
        systemTakesOver(source: menu.selection != nil ? "original-native-window-menu" : "original-native-fullscreen-transition")
        Task { [weak feed] in feed?.splitPresentationChanged?() }
        return true
    }

    private func splitMenuAllowsResume(_ scope: StageGroupScope) -> Bool {
        guard let held = nativeSplitMenus[scope] else { return true }
        guard let observation = feed?.snapshot?.revision else { return false }
        return held.menu.permitsResume(home: held.home, scope: scope, observation: observation)
    }

    /// The Dock publisher can precede the directory and the original resize
    /// notification. Preserve a positively observed native transition before
    /// generic takeover removes that original's AX observer.
    func systemEnvironmentTakesOver(source: String = #function, file: StaticString = #fileID, line: UInt = #line,
                                    confirmOverviewReturn: (@MainActor () async -> Bool)? = nil) {
        if !handoffObservedFullScreenBeforeEnvironmentTakeover() {
            systemTakesOver(source: source, file: file, line: line, confirmOverviewReturn: confirmOverviewReturn)
        }
    }

    /// The original menu/source holds presentation as well as automatic resume.
    /// A temporarily ordinary Dock sample cannot reopen R4 over its chooser.
    func nativeSplitPresentationDisplays() -> Set<String> {
        Set(nativeSplitMenus.keys.filter { !splitMenuAllowsResume($0) }.map { $0.display.uuidString })
    }

    func systemTakesOver(nativeSpaceChanged: Bool = false, source: String = #function, file: StaticString = #fileID, line: UInt = #line,
                         confirmOverviewReturn: (@MainActor () async -> Bool)? = nil) {
        traceLifecycle("host-system-takeover", source: source, file: file, line: line)
        wallpaperState = .ordinary
        wallpaperReturnedWithoutFocus = false
        if let witness, let feed, let session = engine?.session, session.owner.backend == .spaces {
            if feed.groups.activeGroup(in: witness.scope) != nil {
                resumeScopes.insert(witness.scope)
            } else if nativeSpaceChanged, !terminationOwnsLane, let record = withdrawnActivity,
                      engine?.coordinator.retainedOwner == session.owner,
                      record.matchesNativeChange(witness: ObjectIdentifier(witness), owner: session.owner, scope: witness.scope,
                          request: NativeSidebarNavigation.shared.lastAcceptedUserRequest, input: NativeSelectionPermit.inputCounters()) {
                withdrawnActivity?.sawNativeSpaceChange = true
                resumeScopes.insert(witness.scope)
                traceLifecycle("native-resume-after-activity-withdrawal", fields: ["previousGroup": record.group.uuidString,
                    "request": record.request.uuidString, "owner": session.owner.generation.uuidString])
            }
        }
        freeze(source: source, file: file, line: line)
        if engine?.session?.owner.backend == .spaces {
            _ = beginRelease(source: source, file: file, line: line, confirmOverviewReturn: confirmOverviewReturn)
        }
    }

    /// Expiring a Dock observation withdraws new dispatch, not ownership of the
    /// already held windows. Only the read phase after a successful HEALTH can
    /// be cancelled here; an in-flight HEALTH must still report its own failure.
    func pauseIdleReadForSystemObservation() {
        guard isVerifyingIdleGroup else { return }
        heldRefresh?.cancel()
    }

    /// A takeover revokes new actions immediately. Restore under the old worker only after its independent
    /// witness positively observes a safe context again. An uncertain issued restore remains in the WAL.
    func ordinaryContextObserved() {
        if wallpaperPaused { verifyWallpaperReturn(); return }
        if !holdsDispatch { resumeFocusedGroupIfNeeded(); return }
        guard recoveryRequested, !releasing, engine?.canAttemptOwnedRelease == true,
              witness?.homeCatalog(feed?.snapshot) != nil else { return }
        recoveryRequested = false
        _ = beginRelease()
    }

    /// Native overview and desktop navigation temporarily own the real windows. Once
    /// they finish, resume the group of the actually focused window through R4's same
    /// serialized action lane; a newer pointer/keyboard choice supersedes this work.
    private func resumeFocusedGroupIfNeeded() {
        let navigation = NativeSidebarNavigation.shared
        if let record = withdrawnActivity, record.sawNativeSpaceChange,
           navigation.lastAcceptedUserRequest != record.request || returnedWitnesses[record.scope].map(ObjectIdentifier.init) != record.witness {
            resumeScopes.remove(record.scope)
            withdrawnActivity = nil
            updateReleasedObservation()
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard !resumeEnqueued, !terminationOwnsLane, !resumeScopes.isEmpty,
              navigation.idleGeneration != nil, now - lastResumeAttempt >= 1,
              let feed, let snapshot = feed.snapshot else { return }
        let scopes = resumeScopes.filter { scope in
            management?.permitsStageEngine(on: scope.display.uuidString) == true &&
            returnedWitnesses[scope]?.homeCatalog(snapshot) != nil &&
            returnedWitnesses[scope]?.returnedMembersAreBound(in: feed) == true && splitMenuAllowsResume(scope)
        }
        guard !scopes.isEmpty else { return }
        lastResumeAttempt = now
        let input = NativeSelectionPermit.inputCounters(), version = revision, epoch = navigation.ownershipEpoch
        navigation.submit(stage: true, userActivity: false, needsInitialObservation: true,
            holdsObserverAdmissionUntilCompletion: true) { [weak self, weak feed] token in
            guard let self, let feed else { return }
            self.resumeEnqueued = true
            defer { self.resumeEnqueued = false }
            let sameInput: @MainActor () -> Bool = { [weak self] in
                self?.revision == version && navigation.isCurrent(token) &&
                input == NativeSelectionPermit.inputCounters()
            }
            let measure = try StageHostAccess.directoryReader()
            // Several returned ordinary desktops can be visible on different displays.
            // Only the one with the independently confirmed focused window may resume.
            for scope in scopes {
                guard sameInput(), !self.holdsDispatch else { return }
                let current: @MainActor () -> Bool = { [weak self] in
                    sameInput() && self?.resumeScopes.contains(scope) == true && self?.splitMenuAllowsResume(scope) == true &&
                    self?.management?.permitsStageEngine(on: scope.display.uuidString) == true
                }
                guard current(), let first = await feed.readAfterAction(), current(),
                      let catalog = NativeSpaceCatalog(self.snapshotForGroups(first), displayID: scope.display.uuidString,
                          now: .now, uptime: ProcessInfo.processInfo.systemUptime),
                      catalog.current.ordinaryUUID == scope.nativeSpace,
                      let row = catalog.rows.first(where: { $0.record.isCurrent }),
                      let source = NativeSidebarDestination(row, in: catalog) else { continue }
                if first.native?.catalogComplete == true {
                    navigation.completeInitialObservation(for: token, in: epoch)
                }
                let home = OrdinaryDesktopIdentity(display: source.display, record: source.space, uuid: source.uuid)
                let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                for window in row.windows where window.metadata?.pid == frontPID {
                    guard let member = NativeSidebarMember(window, source: source),
                          let grouped = feed.groupWindow(member, in: first),
                          let physical = try measure(grouped.identity, home), physical.focus == grouped.identity,
                          physical.onscreen, !physical.minimized,
                          let group = feed.groups.groups(in: scope).first(where: { $0.members.contains { $0.windowHint == grouped.identity } }),
                          let second = await feed.readAfterAction(), current(),
                          let stable = feed.groupWindow(member, in: second), stable.lifetime == grouped.lifetime,
                          let confirmed = try measure(grouped.identity, home), confirmed.focus == grouped.identity,
                          confirmed.onscreen, !confirmed.minimized, confirmed.frame == physical.frame else { continue }
                    guard current() else { return }
                    // The original split has positively ended before this
                    // ordinary selection. Consume its home-only admission now:
                    // resuming another focused group can legitimately HIDE the
                    // old menu source. A new native handoff creates a new hold
                    // and still revokes this task through the current checks.
                    if let ended = self.nativeSplitMenus.removeValue(forKey: scope) {
                        self.traceLifecycle("native-split-resume-admitted", fields: [
                            "original": Self.traceKey(ended.menu.key), "focused": Self.traceKey(member.key),
                            "scope": scope.display.uuidString])
                    }
                    do {
                        _ = try await self.groupChoice(group.id, member: member, selection: .member, in: feed,
                            snapshot: second, current: current,
                            successor: { navigation.queuedGroupChoice(after: token, in: navigation.ownershipEpoch) })
                    } catch {
                        // Cancellation can happen after configuring the worker but before
                        // its first journal entry. Return that idle owner as well, so a
                        // later settled input can retry. A queued R4 choice keeps its lane.
                        let inputChanged = input != NativeSelectionPermit.inputCounters() || !navigation.isCurrent(token)
                        if (error as? StageSwitchError) != .superseded,
                           self.engine?.session != nil, !self.releasing, !self.terminationOwnsLane {
                            self.systemTakesOver()
                        }
                        if inputChanged { return }
                        throw error
                    }
                    return
                }
            }
        }
    }

    private func updateReleasedObservation() {
        if engine?.holdsWindowDispatch == false && !coldReturnPending && !unreadableLedger {
            boundary?.resumeAfterStage()
        }
        let waitingForResume = !resumeScopes.isEmpty
        if !waitingForResume && Self.shipped.isEmpty { stopWatching() }
        feed?.observeStageOwnership(waitingForResume)
    }

    private func beginRelease(source: String = #function, file: StaticString = #fileID, line: UInt = #line,
                              confirmOverviewReturn: (@MainActor () async -> Bool)? = nil) -> Task<Void,Never>? {
        retainedIdleCatalog = nil
        traceLifecycle("host-release-requested", source: source, file: file, line: line)
        if let releaseTask { return releaseTask }
        guard let engine, engine.holdsWindowDispatch else { return nil }
        feed?.stageGallery?.clearHeldPictures()
        minimizeObserver.stop()
        traceLifecycle("minimize-pending-cleared", source: source, file: file, line: line,
                       fields: ["reason": "release"])
        clearMinimizations()
        witness?.cancelArrivals()
        releaseInput = NativeSelectionPermit.inputCounters()
        let returning = witness, previousSession = engine.session
        let completeUserActivity = NativeSidebarNavigation.shared.retainRunningUserActivity()
        // Native takeovers, process exit and shutdown can return windows outside
        // a navigation job. Own capture teardown here for the entire real return;
        // a background directory/idle read must not revoke a first-frame attempt.
        let captures = feed?.suspendCapturesForManagement()
        let pending = Task { [weak self] in
            defer {
                captures?.resume()
                self?.releaseTask = nil; self?.releaseInput = nil
                if engine.session == nil {
                    self?.heldGroups = []
                    self?.updateReleasedObservation()
                }
                completeUserActivity?()
            }
            do {
                guard await captures?.drain() ?? true else { throw StageSwitchError.unavailable }
                if engine.session?.owner.backend == .spaces {
                    try await engine.handoffToSystem(confirmOverviewReturn: { [weak self] in
                        guard let self, let previousSession, let returning, let confirmOverviewReturn,
                              !self.terminationOwnsLane, self.engine === engine, engine.session === previousSession,
                              self.witness === returning else { return false }
                        let exposed = await confirmOverviewReturn()
                        return exposed && !self.terminationOwnsLane && self.engine === engine &&
                            engine.session === previousSession && self.witness === returning
                    })
                }
                else { try await engine.release() }
                if engine.session == nil, let returning {
                    returning.endedOwnership(owner: previousSession?.owner,
                        session: previousSession.map(ObjectIdentifier.init))
                    if let record = self?.withdrawnActivity, record.witness == ObjectIdentifier(returning), !record.sawNativeSpaceChange {
                        self?.withdrawnActivity = nil
                    }
                    self?.returnedWitnesses[returning.scope] = returning
                    self?.witness = nil
                    self?.recoveryRequested = false
                }
            } catch { self?.recoveryRequested = true /* Retain ownership until independent return is proved. */ }
        }
        releaseTask = pending
        return pending
    }

    func release(source: String = #function, file: StaticString = #fileID, line: UInt = #line) async {
        wallpaperState = .ordinary
        wallpaperReturnedWithoutFocus = false
        withdrawnActivity = nil
        resumeScopes.removeAll()
        nativeSplitMenus.removeAll()
        await beginRelease(source: source, file: file, line: line)?.value
        if !holdsDispatch { updateReleasedObservation() }
    }

    private func waitForQueuedSelectionReturn() async {
        let navigation = NativeSidebarNavigation.shared
        guard let active = navigation.activeR4DisplayStamp,
              navigation.queuedGroupChoice(after: active.job, in: active.epoch) != nil else { return }
        // Keep the newest click in the existing queue while its predecessor's
        // real return finishes. Another click still replaces the queued one.
        await releaseTask?.value
    }

    private func guardianExited(releasing intent: UUID, owner: StageEngineOwner) {
        Task { [weak self] in
            await self?.releaseTask?.value
            guard let self, let engine, engine.session?.owner == owner,
                  engine.coordinator.awaitsFinalRelease(intent, from: owner), engine.canAttemptOwnedRelease,
                  witness?.homeCatalog(feed?.snapshot) != nil else { return }
            await release()
        }
    }

    func prepareForShutdown() async -> Bool {
        let drain = shutdown.prepare { [weak self] in
            guard let self else { return false }
            if coldReturnPending { reconcileColdSpacesOwner(); await coldReturnTask?.value }
            wallpaperState = .ordinary
            wallpaperReturnedWithoutFocus = false
            withdrawnActivity = nil
            resumeScopes.removeAll()
            nativeSplitMenus.removeAll()
            guard !unreadableLedger, !coldReturnPending else { return false }
            guard engine?.holdsWindowDispatch == true || releasing else {
                updateReleasedObservation()
                return true
            }
            await self.release()
            return !holdsDispatch
        }
        return await drain.value
    }

    private func consent(for scope: StageGroupScope, evidence: UUID, feed: CurrentDesktopWindows) throws -> Consent {
        guard let excluded = management?.ordinary.stageWindowExclusions else { throw StageSwitchError.busy }
        func lifetime(_ key: NativeSpaceWindow) -> UUID? {
            guard !excluded.contains(key), permitsApplicationRule(key), productCohort?.grant.permits(window: key, in: scope) != false,
                  !candidateMode || IndependentStagePolicy.candidateIncludes(key.pid) else { return nil }
            return witness?.lifetime(of: key) ?? feed.groupLifetime(of: .init(pid: key.pid, birth: key.birth, number: key.number))
        }
        let participants = feed.groups.participatingGroups(in: scope, lifetime: lifetime)
        var lifetimes = [NativeSpaceWindow: UUID]()
        for member in participants.flatMap(\.members) { lifetimes[member.windowHint] = lifetime(member.windowHint) }
        return Consent(scope: scope, evidence: evidence, groups: Dictionary(uniqueKeysWithValues:
            participants.map { ($0.id, $0.members.map(\.id)) }), lifetimes: lifetimes)
    }

    /// Capture only the original receiver and group that this explicit click
    /// names. A frozen/returning owner supplies no permission to move it.
    private func selectionForReturn(group: UUID, window: NativeSpaceWindow, scope: StageGroupScope,
                                    in feed: CurrentDesktopWindows) -> OwnedMemberSelection? {
        guard self.feed === feed, !wallpaperPaused, !unreadableLedger, !terminationOwnsLane,
              let saved = feed.groups.groups(in: scope).first(where: { $0.id == group }),
              saved.needsReorganization != true, let selected = saved.members.first(where: { $0.windowHint == window })
        else { return nil }
        let original: StageWindowEngineWitness, owner: StageEngineOwner, originalSession: ObjectIdentifier
        if let session = engine?.session, let witness, witness.scope == scope {
            original = witness; owner = session.owner; originalSession = ObjectIdentifier(session)
        } else if engine?.session == nil, let returned = returnedWitnesses[scope], let completed = returned.returnedOwnership {
            original = returned; owner = completed.owner; originalSession = completed.session
        } else { return nil }
        guard let identity = original.retainedMemberIdentity(window, owner: owner) ?? original.returnedMemberIdentity(window, owner: owner),
              saved.members.allSatisfy({ member in
                  original.lifetime(of: member.windowHint).map { feed.groups.isBound(member, to: $0) } == true
              }) else { return nil }
        return .init(owner: owner, session: originalSession, revision: revision, group: group, member: selected.id,
            members: Dictionary(uniqueKeysWithValues: saved.members.map { ($0.id, $0.windowHint) }), identity: identity)
    }

    func selectionForReturn(_ member: NativeSidebarMember, group: UUID, in feed: CurrentDesktopWindows) -> OwnedMemberSelection? {
        guard let location = member.location,
              let selected = selectionForReturn(group: group, window: location.window,
                  scope: .init(display: location.display, nativeSpace: location.spaceUUID), in: feed),
              selected.identity.session == member.source.session, selected.identity.topology == member.source.topology,
              selected.identity.home == UInt64(member.source.space) else { return nil }
        return selected
    }

    func selectionForReturn(_ held: HeldGroup, member: StageGroupDeparture.Stamp?,
                            in feed: CurrentDesktopWindows) -> OwnedMemberSelection? {
        guard let selected = held.memberIdentity(member),
              let captured = selectionForReturn(group: held.id, window: selected.window, scope: held.scope, in: feed),
              captured.owner == held.owner, captured.member == selected.member,
              captured.identity.lifetime == selected.lifetime else { return nil }
        return captured
    }

    var isReturningSelection: Bool {
        releasing || recoveryRequested || engine?.session?.isFrozen == true ||
            (engine?.session == nil && !returnedWitnesses.isEmpty)
    }

    /// Two new directory publications already read the retained original AX
    /// receivers through observeReturnedLifetimes. Reuse those physical samples;
    /// a stopped worker or an empty ledger cannot substitute for either read.
    static func readReturnedSelection(_ selected: OwnedMemberSelection,
        afterSelection boundary: NativeSidebarNavigation.R4InitialReadBoundary? = nil,
        current: @MainActor () -> Bool,
        read: @MainActor (NativeSidebarNavigation.R4InitialReadBoundary?) async -> DesktopSnapshot?,
        sample: @MainActor (DesktopSnapshot) -> StageWindowSample?) async throws -> DesktopSnapshot {
        typealias ReturnedRead = (snapshot: DesktopSnapshot, sample: StageWindowSample, states: [NativeSpaceWindow: StageWindowState])
        @MainActor func observed(_ fresh: DesktopSnapshot?, after date: Date, uptime: TimeInterval) -> ReturnedRead? {
            guard let fresh, fresh.sampledFrom > date,
                  fresh.native.map({ $0.beganUptime > uptime }) == true,
                  let catalog = StageWindowEngineWitness.homeCatalog(fresh, display: selected.identity.scope.display.uuidString,
                      space: selected.identity.scope.nativeSpace, session: selected.identity.session, topology: selected.identity.topology),
                  UInt64(catalog.current.id) == selected.identity.home,
                  let measured = sample(fresh), let states = selected.returnedStates(in: measured) else { return nil }
            return (fresh, measured, states)
        }
        func directoryIncludesReturnedOriginals(_ read: ReturnedRead) -> Bool {
            read.sample.windows.keys.allSatisfy { original in
                let key = DesktopWindowKey(pid: original.pid, birth: original.birth, number: original.number)
                let rows = read.snapshot.windows.filter { DesktopWindowKey($0) == key }
                return rows.count == 1 && rows[0].displayID == selected.identity.scope.display.uuidString &&
                    rows[0].membership == .known(recordIDs: [String(selected.identity.home)]) &&
                    rows[0].metadata?.isOnscreen != false && rows[0].metadata?.minimized != true
            }
        }
        var previous: ReturnedRead?
        for _ in 0..<2 {
            guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
            let began = Date(), uptime = ProcessInfo.processInfo.systemUptime
            let initial = previous == nil ? boundary : nil
            let fresh = await read(initial)
            guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
            var reading = observed(fresh, after: initial?.afterDate ?? began, uptime: initial?.afterUptime ?? uptime)
            let joined = initial != nil && fresh.map {
                $0.sampledFrom <= began || ($0.native?.beganUptime ?? 0) <= uptime
            } == true
            // A click may arrive while the old owner is still returning. A
            // borrowed directory must itself put the now-proven originals at
            // home without contrary visibility; later AX reads cannot repair
            // its older Space membership or a still-hidden return transition.
            // Rejecting only this offer takes the existing fresh path once.
            if joined && (reading.map(directoryIncludesReturnedOriginals) != true) {
                let freshDate = Date(), freshUptime = ProcessInfo.processInfo.systemUptime
                let replacement = await read(nil)
                guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
                reading = observed(replacement, after: freshDate, uptime: freshUptime)
            }
            guard let reading else { throw StageSwitchError.interrupted }
            if let previous {
                guard reading.snapshot.revision > previous.snapshot.revision, reading.sample.sequence > previous.sample.sequence,
                      reading.sample.workArea == previous.sample.workArea, reading.states == previous.states
                else { throw StageSwitchError.interrupted }
                return reading.snapshot
            }
            previous = reading
        }
        throw StageSwitchError.incomplete
    }

    /// A latest real user job may prepare its original target again after the
    /// preceding owner has positively returned. Never replay that owner's command.
    func chooseReturnedSelection(_ selected: OwnedMemberSelection, selection: StageSidebarSelection,
        in feed: CurrentDesktopWindows, selectionToken: UUID, current: @escaping @MainActor () -> Bool,
        successor: @escaping @MainActor () -> UUID? = { nil },
        initialObservationCompleted: @escaping @MainActor () -> Void = {}) async throws -> Bool {
        let scope = selected.identity.scope
        let returning: StageWindowEngineWitness
        if let completed = returnedWitnesses[scope], completed.returnedOwnership?.owner == selected.owner,
           completed.returnedOwnership?.session == selected.session { returning = completed }
        else if let session = engine?.session, session.owner == selected.owner, ObjectIdentifier(session) == selected.session,
                let original = witness, original.retainedMemberIdentity(selected.identity.window, owner: session.owner) == selected.identity,
                releasing || recoveryRequested || session.isFrozen || engine?.coordinator.requiresRecovery == true {
            returning = original
        } else { return false }
        let navigation = NativeSidebarNavigation.shared
        let epoch = navigation.ownershipEpoch
        func userChoiceIsCurrent() -> Bool {
            current() && !Task.isCancelled && navigation.isCurrent(selectionToken) && navigation.ownershipEpoch == epoch &&
                navigation.lastAcceptedUserRequest == selectionToken && navigation.activeR4DisplayStamp?.job == selectionToken
        }
        guard userChoiceIsCurrent(), self.feed === feed, !wallpaperPaused, !terminationOwnsLane,
              !PublicReleasePreset.isR4 || officialModuleActive else { throw StageSwitchError.interrupted }
        if returnedWitnesses[scope] !== returning {
            ordinaryContextObserved()
            await releaseTask?.value
        }
        guard userChoiceIsCurrent(), let engine, engine.session == nil, witness == nil,
              !holdsDispatch, !recoveryRequested, !engine.coordinator.requiresRecovery, engine.coordinator.retainedOwner == nil,
              returnedWitnesses[scope] === returning, returning.returnedOwnership?.owner == selected.owner,
              returning.returnedOwnership?.session == selected.session,
              returning.returnedMemberIdentity(selected.identity.window, owner: selected.owner) == selected.identity
        else { throw StageSwitchError.recoveryRequired }
        let version = revision
        func originalGroup() -> StageGroupDirectory.Group? {
            guard let group = feed.groups.groups(in: scope).first(where: { $0.id == selected.group }),
                  group.needsReorganization != true, group.members.count == selected.members.count,
                  group.members.allSatisfy({ selected.members[$0.id] == $0.windowHint }) else { return nil }
            return group
        }
        func returnIsCurrent() -> Bool {
            userChoiceIsCurrent() && self.feed === feed && revision == version && self.engine === engine && engine.session == nil &&
                witness == nil && !blocksWindowDispatch && !recoveryRequested && !wallpaperPaused &&
                returnedWitnesses[scope] === returning && originalGroup() != nil
        }
        let fresh = try await Self.readReturnedSelection(selected,
            afterSelection: navigation.initialR4ReadBoundary(for: selectionToken), current: returnIsCurrent,
            read: { await feed.readAfterAction(afterSelection: $0) },
            sample: { returning.returnedSelectionSample(selected.identity, in: $0) })
        let key = DesktopWindowKey(pid: selected.identity.window.pid, birth: selected.identity.window.birth,
                                   number: selected.identity.window.number)
        guard returnIsCurrent(), let group = originalGroup(), returning.returnedMembersAreBound(in: feed),
              group.members.allSatisfy({ member in
                  guard let lifetime = returning.lifetime(of: member.windowHint) else { return false }
                  let key = DesktopWindowKey(pid: member.windowHint.pid, birth: member.windowHint.birth, number: member.windowHint.number)
                  return feed.groups.isBound(member, to: lifetime) && feed.groupLifetime(of: key) == lifetime
              }), fresh.windows.filter({ DesktopWindowKey($0) == key }).count == 1,
              let window = fresh.windows.first(where: { DesktopWindowKey($0) == key }),
              let member = NativeSidebarMember(window, source: .init(session: selected.identity.session,
                  topology: selected.identity.topology, display: scope.display.uuidString,
                  space: String(selected.identity.home), uuid: scope.nativeSpace)), let appearance = feed.lifetime(of: member.key)
        else { throw StageSwitchError.interrupted }
        var prepared = false
        let targetIsCurrent: @MainActor () -> Bool = {
            userChoiceIsCurrent() && self.revision == version && !self.wallpaperPaused && originalGroup() != nil &&
                (prepared ? feed.stillGroups(member, in: selected.group, appearance: appearance)
                    : feed.stillIntendsGroup(member, group: group, appearance: appearance))
        }
        let opening = try await feed.prepareGroupSelection(member, group: group, appearance: appearance,
            opening: fresh, current: targetIsCurrent)
        guard targetIsCurrent() else { throw StageSwitchError.interrupted }
        prepared = true
        initialObservationCompleted()
        return try await groupChoice(selected.group, member: member, selection: selection, in: feed, snapshot: opening,
            current: targetIsCurrent, successor: successor)
    }

    private func ownedMemberSelection(group: UUID, member: UUID, window: NativeSpaceWindow,
                                      in feed: CurrentDesktopWindows) -> OwnedMemberSelection? {
        guard self.feed === feed, !wallpaperPaused, !unreadableLedger, !releasing, !terminationOwnsLane,
              let engine, let session = engine.session, session.owner.backend == .spaces, !session.isFrozen, let witness,
              let identity = witness.retainedMemberIdentity(window, owner: session.owner),
              let granted, granted.scope == identity.scope, granted.evidence == session.owner.evidence,
              granted.groups[group]?.contains(member) == true, granted.lifetimes[window] == identity.lifetime,
              let saved = feed.groups.groups(in: identity.scope).first(where: { $0.id == group }),
              saved.needsReorganization != true,
              let selected = saved.members.first(where: { $0.id == member }), selected.windowHint == window,
              feed.groups.isBound(selected, to: identity.lifetime) else { return nil }
        return .init(owner: session.owner, session: ObjectIdentifier(session), revision: revision,
                     group: group, member: member,
                     members: Dictionary(uniqueKeysWithValues: saved.members.map { ($0.id, $0.windowHint) }), identity: identity)
    }

    func ownedMemberSelection(_ member: NativeSidebarMember, group: UUID, in snapshot: DesktopSnapshot,
                              feed: CurrentDesktopWindows) -> OwnedMemberSelection? {
        guard let location = member.location,
              let saved = feed.selectionGroup(member, in: snapshot), saved.id == group,
              let selected = saved.members.first(where: { $0.windowHint == location.window }),
              let stamp = ownedMemberSelection(group: group, member: selected.id, window: location.window, in: feed),
              member.source.session == stamp.identity.session, member.source.topology == stamp.identity.topology,
              location.display == stamp.identity.scope.display, location.spaceUUID == stamp.identity.scope.nativeSpace,
              UInt64(location.space) == stamp.identity.home,
              snapshot.windows.contains(where: { DesktopWindowKey($0) == member.key &&
                  (member.originalWindow == nil || $0.sidebarOriginalWindow == member.originalWindow) }), let witness else { return nil }
        let states = saved.members.compactMap { saved -> StageWindowState? in
            guard let state = witness.state(of: saved.windowHint), witness.mayManage(state),
                  feed.groups.isBound(saved, to: state.lifetime) else { return nil }
            return state
        }
        let claimed = Set(saved.members.map(\.windowHint).filter(witness.hasVisibilityClaim))
        guard stamp.capturesWholeGroup(states, claimed: claimed) else { return nil }
        return stamp
    }

    func ownedMemberSelectionIsCurrent(_ stamp: OwnedMemberSelection, in feed: CurrentDesktopWindows) -> Bool {
        ownedMemberSelection(group: stamp.group, member: stamp.member, window: stamp.identity.window, in: feed) == stamp
    }

    /// A click between visible members is the same ordinary focus the user can
    /// give the original window directly. It does not start a Space transaction
    /// or keep the input lane occupied for a later whole-directory observation.
    func focusVisibleMember(_ member: NativeSidebarMember, group: StageGroupDirectory.Group, appearance: UUID,
                            in feed: CurrentDesktopWindows, current: @escaping @MainActor () -> Bool) throws -> Bool {
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        guard let location = member.location, let selected = group.members.first(where: { $0.windowHint == location.window }),
              let stamp = ownedMemberSelection(group: group.id, member: selected.id, window: location.window, in: feed),
              let engine, let session = engine.session, let witness,
              let original = witness.visibleMemberFocusBaseline(stamp.identity, owner: stamp.owner),
              stamp.visibleFocusState(in: original.sample, focused: original.focus, group: group,
                  claimed: Set(group.members.map(\.windowHint).filter(witness.hasVisibilityClaim))) != nil,
              member.source.session == stamp.identity.session, member.source.topology == stamp.identity.topology,
              location.display == stamp.identity.scope.display, location.spaceUUID == stamp.identity.scope.nativeSpace,
              UInt64(location.space) == stamp.identity.home else { return false }
        func permitted() -> Bool {
            !Task.isCancelled && current() && self.feed === feed && self.engine === engine && engine.session === session &&
                self.witness === witness && engine.canObserve && session.hasActiveSpacesChannel &&
                !self.releasing && !self.recoveryRequested && !self.terminationOwnsLane && !self.wallpaperPaused &&
                self.heldRefresh == nil && self.minimizeTask == nil && self.pendingMinimized.isEmpty &&
                self.finalMinimizationRead == nil &&
                self.ownedMemberSelectionIsCurrent(stamp, in: feed) &&
                feed.stillIntendsGroup(member, group: group, appearance: appearance) &&
                witness.visibleMemberFocusBaseline(stamp.identity, owner: stamp.owner)?.sample.sequence == original.sample.sequence &&
                engine.coordinator.observesActiveGroup(original.sample, owner: stamp.owner, mayManage: session.mayManage)
        }
        guard permitted() else { return false }
        return try Self.performVisibleMemberFocus(current: permitted, focus: {
            try witness.focusVisibleMember(stamp.identity, group: stamp.group, member: stamp.member,
                owner: stamp.owner, baseline: original.sample, focused: original.focus, current: permitted)
        }, remember: {
            try feed.groups.rememberFocusedMember(stamp.member, lifetime: stamp.identity.lifetime,
                                                  in: group, scope: stamp.identity.scope)
        }, changed: { feed.changed() })
    }

    static func performVisibleMemberFocus(current: @MainActor () -> Bool,
        focus: @MainActor () throws -> Bool, remember: @MainActor () throws -> Void,
        changed: @MainActor () -> Void) throws -> Bool {
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        defer { changed() }
        guard try focus() else { return false }
        // No fallback or compensating writer follows an attempted focus. A new
        // key press after success belongs to the now-focused original window.
        if !Task.isCancelled, current() { try remember() }
        return true
    }

    func chooseOwnedMember(_ stamp: OwnedMemberSelection, in feed: CurrentDesktopWindows, selectionToken: UUID,
                           current: @escaping @MainActor () -> Bool,
                           inputChanged: @escaping @MainActor () -> Bool = { false },
                           renewInput: @escaping @MainActor () -> Bool = { false },
                           successor: @escaping @MainActor () -> UUID? = { nil },
                           initialObservationCompleted: @escaping @MainActor () -> Void = {}) async throws {
        var completed = false
        IndependentStageTrace.record("owned-member-selection-enter", ["window": stamp.identity.window.number,
            "group": stamp.group.uuidString, "member": stamp.member.uuidString, "hostRevision": stamp.revision])
        defer { IndependentStageTrace.record("owned-member-selection-exit", ["window": stamp.identity.window.number,
            "member": stamp.member.uuidString, "completed": completed]) }
        guard current(), ownedMemberSelectionIsCurrent(stamp, in: feed),
              let held = heldGroups.first(where: { $0.id == stamp.group && $0.scope == stamp.identity.scope && $0.owner == stamp.owner })
        else { throw StageSwitchError.interrupted }
        try await chooseHeld(held, member: nil, ownedSelection: stamp, in: feed, selectionToken: selectionToken,
            current: { current() && self.ownedMemberSelectionIsCurrent(stamp, in: feed) },
            inputChanged: { inputChanged() && self.ownedMemberSelectionIsCurrent(stamp, in: feed) },
            renewInput: { self.ownedMemberSelectionIsCurrent(stamp, in: feed) && renewInput() },
            successor: { self.ownedMemberSelectionIsCurrent(stamp, in: feed) ? successor() : nil },
            initialObservationCompleted: initialObservationCompleted)
        completed = true
    }

    /// Refresh only the active flag cleared by this token's predecessor. All
    /// original appearance, member binding, input and fresh selection checks remain.
    func takeRetiredFocusGroup(for token: UUID, original: StageGroupDirectory.Group, member: NativeSidebarMember,
                               appearance: UUID, in feed: CurrentDesktopWindows) -> StageGroupDirectory.Group? {
        guard let proof = retiredFocusSuccessor, proof.token == token else { return nil }
        retiredFocusSuccessor = nil
        guard !releasing, !terminationOwnsLane, !wallpaperPaused, !unreadableLedger,
              proof.revision == revision, let engine, !engine.coordinator.requiresRecovery, let session = engine.session,
              session.qualifiedHiddenState == .stageSpace, session.owner == proof.owner, ObjectIdentifier(session) == proof.session,
              let location = member.location, let current = feed.groups.groups(in: proof.scope).first(where: { $0.id == original.id }),
              proof.matches(request: token, original: original, now: current,
                            scope: .init(display: location.display, nativeSpace: location.spaceUUID), window: location.window),
              feed.stillGroups(member, in: original.id, appearance: appearance) else { return nil }
        IndependentStageTrace.record("group-retired-focus-successor-admitted", ["job": token.uuidString, "window": member.key.number,
            "group": current.id.uuidString, "hostRevision": revision])
        return current
    }

    func groupChoice(_ group: UUID, member: NativeSidebarMember, selection: StageSidebarSelection, in feed: CurrentDesktopWindows,
                     snapshot raw: DesktopSnapshot, current: @escaping @MainActor () -> Bool,
                     inputChanged: @escaping @MainActor () -> Bool = { false },
                     renewInput: @escaping @MainActor () -> Bool = { false },
                     successor: @escaping @MainActor () -> UUID? = { nil }) async throws -> Bool {
        if let old = withdrawnActivity, old.request != NativeSidebarNavigation.shared.lastAcceptedUserRequest {
            if old.sawNativeSpaceChange { resumeScopes.remove(old.scope) }
            withdrawnActivity = nil
        }
        var phase = "entry", completed = false
        var permittedRejection: [String: Any]?
        func recordPreparationFailure(_ error: Error, reason: String? = nil) {
            // Reuse the bounded acceptance sink. These are this failed attempt's
            // already-read facts, not another availability or window read.
            var facts: [String: Any] = ["step": phase, "reason": error.localizedDescription,
                "errorType": String(reflecting: type(of: error))]
            if let permittedRejection {
                var guardFacts = permittedRejection
                guardFacts["availability"] = guardFacts.removeValue(forKey: "environmentRejection")
                facts["guardRejection"] = guardFacts
            } else if let reason { facts["guardRejection"] = ["reason": reason] }
            IndependentStageTrace.record("group-choice-activation-error", facts)
        }
        func preparationBusy(_ reason: String) -> StageSwitchError {
            recordPreparationFailure(StageSwitchError.busy, reason: reason)
            return .busy
        }
        SpacesWorkerLifecycle.trace("group-choice-entry", ["candidate": candidateMode, "routes": routesGroupChoice,
            "wallpaperPaused": wallpaperPaused, "unreadableLedger": unreadableLedger, "releasing": releasing,
            "terminating": terminationOwnsLane, "hasController": engine != nil])
        defer {
            var facts: [String: Any] = ["lastPhase": phase, "completed": completed]
            if !completed, let permittedRejection { facts["permittedRejection"] = permittedRejection }
            SpacesWorkerLifecycle.trace("group-choice-exit", facts)
        }
        heldSuccessor = nil
        retiredFocusSuccessor = nil
        guard !PublicReleasePreset.isR4 || officialModuleActive else { throw StageSwitchError.unavailable }
        guard !wallpaperPaused else { throw preparationBusy("wallpaper-state") }
        guard routesGroupChoice else { return false }
        let snapshot = snapshotForGroups(raw)
        await heldRefresh?.value
        phase = "binding"
        func bindingRejected(_ reason: String, hasLiveWindow: Bool = false,
                             details: [String: Any] = [:]) -> StageSwitchError {
            var facts: [String: Any] = ["reason": reason, "hasLiveWindow": hasLiveWindow,
                                      "snapshotRevision": snapshot.revision]
            facts.merge(details, uniquingKeysWith: { _, observed in observed })
            SpacesWorkerLifecycle.trace("group-choice-binding-rejected", facts)
            return .recoveryRequired
        }
        guard !unreadableLedger else { throw bindingRejected("host/unreadable-ledger") }
        guard !releasing else { throw bindingRejected("host/releasing") }
        guard !terminationOwnsLane else { throw bindingRejected("host/terminating") }
        guard let engine else { throw bindingRejected("host/controller") }
        var windowRejection = [String: Any]()
        let publishedWindow = feed.groupWindow(member, in: snapshot, rejected: { windowRejection = $0 })
        let exactOriginal = publishedWindow == nil && coldOpeningCurrent()?() == true
            ? feed.initialGroupSelectionWindow(member, group: group, in: snapshot) : nil
        guard let window = publishedWindow ?? exactOriginal else {
            // Use this exact failed read. Repeating groupWindow here would use a
            // later clock/projection and could contradict the rejected guard.
            throw bindingRejected("member/window", details: windowRejection)
        }
        guard let space = window.nativeSpace else { throw bindingRejected("member/ordinary-space", hasLiveWindow: true) }
        guard let saved = feed.groups.groups(in:.init(display:window.display,nativeSpace:space))
            .first(where: { $0.id == group })?.members.first(where: { $0.windowHint == window.identity }) else {
            throw bindingRejected("group/member", hasLiveWindow: true)
        }
        let scope = StageGroupScope(display:window.display,nativeSpace:space)
        // Cross-display selection must finish prepareDisplaySelection's physical
        // return first. A single owner never controls both display homes at once.
        if let witness, witness.scope.display != scope.display { throw preparationBusy("owned-display") }
        phase = "environment"
        guard let env = StageWindowEngineAttestation.installedEnvironment(snapshot) else {
            if engine.holdsWindowDispatch { await release(); throw StageSwitchError.unavailable }
            if productCohort != nil { throw StageSwitchError.unavailable }
            return false
        }
        let selected = engine.preferredRecord(admissions, in: env)
        if let cohort = productCohort {
            guard cohort.grant.permits(window: window.identity, in: scope), cohortAvailable(env) else { throw StageSwitchError.ownership }
        } else if !candidateMode && selected == nil { return false }
        // Cold ownership is reconciled from its own worker before any new
        // boundary or Spaces writer can touch this profile's windows.
        if let boundary {
            guard current() else { throw preparationBusy("boundary-current-intent") }
            guard !coldReturnPending else { throw preparationBusy("boundary-cold-return") }
            guard !engine.coordinator.requiresRecovery else { throw preparationBusy("boundary-recovery") }
            guard await boundary.reserveForStage() else { throw preparationBusy("boundary-reservation") }
        }
        defer {
            if !holdsDispatch && !coldReturnPending { boundary?.resumeAfterStage() }
        }
        let evidence = productCohort?.grant.request.evidenceID ?? (candidateMode ? candidateEvidence : selected!.evidence)
        if let witness, !witness.matches(scope) { await release(); throw StageSwitchError.interrupted }
        let token = revision
        var environmentRejection: [String: Any]?
        let environmentCurrent: @MainActor () -> Bool = { [weak self] in
            environmentRejection = nil
            let observedRevision = self?.revision
            guard observedRevision == token else {
                environmentRejection = ["reason": "host-revision", "expectedRevision": token]
                if let observedRevision { environmentRejection?["observedRevision"] = observedRevision }
                return false
            }
            if let cohort = self?.productCohort, !cohort.grant.permits(window: window.identity, in: scope) {
                environmentRejection = ["reason": "signed-cohort-scope"]; return false
            }
            guard let management = self?.management else {
                environmentRejection = ["reason": "management-missing"]; return false
            }
            return management.permitsStageEngine(on: member.source.display) { reason, facts in
                environmentRejection = facts
                environmentRejection?["reason"] = "management/" + reason
            }
        }
        let permitted: @MainActor () -> Bool = { [weak self,weak feed] in
            permittedRejection = nil
            @MainActor func rejected(_ reason: String, _ facts: [String: Any] = [:]) -> Bool {
                var recorded = facts
                recorded["reason"] = reason
                recorded["phase"] = phase
                recorded["snapshotSession"] = snapshot.sessionID.uuidString
                recorded["snapshotRevision"] = snapshot.revision
                recorded["expectedHostRevision"] = token
                recorded["window"] = member.key.number
                permittedRejection = recorded
                return false
            }
            // Preserve the original short circuit. Record only the values this
            // permission attempt actually read, including its own environment
            // rejection before another availability check can replace it.
            let paused = self?.wallpaperPaused
            guard paused == false else {
                var facts: [String: Any] = ["hostPresent": paused != nil]
                if let paused { facts["wallpaperPaused"] = paused }
                return rejected("wallpaper-state", facts)
            }
            let lifetime = feed?.groupLifetime(of: member.key)
            guard lifetime == window.lifetime else {
                var facts: [String: Any] = ["expectedLifetime": window.lifetime.uuidString]
                if let lifetime { facts["observedLifetime"] = lifetime.uuidString }
                return rejected("member-lifetime", facts)
            }
            guard current() else { return rejected("current") }
            guard environmentCurrent() else {
                var facts: [String: Any] = [:]
                if let environmentRejection { facts["environmentRejection"] = environmentRejection }
                return rejected("environment", facts)
            }
            return true
        }
        phase = "current-intent"
        guard permitted() else { throw preparationBusy("current-intent") }
        phase = "consent"
        let approval: Consent
        do { approval = try consent(for: scope, evidence: evidence, feed: feed) }
        catch { recordPreparationFailure(error, reason: "ordinary-window-exclusions"); throw error }
        phase = "participants"
        SpacesWorkerLifecycle.trace("group-choice-participants", ["groups": approval.groups.count,
            "lifetimes": approval.lifetimes.count, "selectedMemberIncluded": approval.groups[group]?.contains(saved.id) == true])
        guard approval.groups[group]?.contains(saved.id) == true else { throw StageSwitchError.ownership }
        // Only the empty-owner cold route can offer its just-completed directory
        // to this configuration. A held/recovery/projection path reads afresh.
        // The offer is consumed by this make closure, never by a later owner.
        var initialDirectory = coldOpeningCurrent()?() == true && snapshot == raw
            ? feed.prepareInitialDirectory(raw, current: permitted) : nil
        // Choosing a group is the explicit request to schedule its real windows.
        // The same already-qualified Spaces route must not ask for a second click
        // when the candidate is installed with a production attestation.
        if productCohort != nil || candidateMode || selected?.backend == .spaces { granted = approval }
        if granted != approval {
            guard !engine.holdsWindowDispatch else { await release(); throw StageSwitchError.recoveryRequired }
            consentRequest = approval
            return true
        }
        let make: (StageEngineEnvironment, StageEngineQualification?) -> StageEngineSession? = { [self] environment, qualification in
            let preparedDirectory = initialDirectory
            initialDirectory = nil
            SpacesWorkerLifecycle.trace("group-choice-make-enter")
            // The controller reaches make only after the previous owner returned
            // every obligation. This explicit choice already rebound the current
            // windows; its new witness must not depend on the old read-only
            // witness's appearance or usable-area topology. chooseReturned keeps
            // those original-identity checks when resuming that old selection.
            var restoreRejection: [String: Any]?
            let restore: @MainActor () -> Bool = { [weak self] in
                restoreRejection = nil
                guard let self else { restoreRejection = ["reason": "host-missing"]; return false }
                guard let management = self.management else {
                    restoreRejection = ["reason": "management-missing"]; return false
                }
                guard management.permitsStageEngine(on: member.source.display, onRejection: { reason, facts in
                    restoreRejection = facts
                    restoreRejection?["reason"] = "management/" + reason
                }) else { return false }
                let unchangedInput = self.releaseInput.map { $0 == NativeSelectionPermit.inputCounters() } != false
                if !unchangedInput { restoreRejection = ["reason": "release-input"] }
                return unchangedInput
            }
            guard let witness = StageWindowEngineWitness(feed:feed,scope:scope,snapshot:snapshot,authorized:approval.lifetimes,
                initialSelectionCurrent: permitted, initialDirectory: preparedDirectory,
                available:environmentCurrent,restoreAvailable:restore,
                availabilityRejection: { restoring in restoring ? restoreRejection : environmentRejection }) else {
                SpacesWorkerLifecycle.trace("group-choice-witness-rejected", ["lifetimes": approval.lifetimes.count]); return nil
            }
            self.witness = witness
            returnedWitnesses.removeValue(forKey: scope)
            // A newly admitted owner uses its own current topology baseline;
            // listeners may have survived the preceding owner's release.
            watchedTopology = try? DesktopDisplayTopology()
            watchSystem()
            guard let profile else { SpacesWorkerLifecycle.trace("group-choice-profile-missing"); return nil }
            let owner = qualification.map { StageEngineOwner(qualification: $0, generation: witness.generation, environment: environment) }
                ?? StageEngineOwner(spacesCandidate: environment, generation: witness.generation, evidence: evidence)
            let created: StageEngineSession?
            if let cohort = productCohort {
                created = StageEngineSession(cohort: cohort.grant, owner: owner, witness: witness, profile: profile,
                                             installation: cohort.installation) { key in
                    guard let original = cohort.original(key) else { return false }
                    return witness.matchesRetainedReceiver(key, original)
                }
            } else {
                created = StageEngineSession(owner: owner, witness: witness, profile: profile, installation: installation) { [weak self] terminal in
                    self?.guardianExited(releasing: terminal, owner: owner)
                }
            }
            created?.minimizationPending = { [weak self] in
                self?.minimizations.values.contains(where: {
                    self?.minimizationIsCurrent($0.intent, owner: owner, requireConfirmation: false) == true
                }) == true
            }
            created?.confirmedMinimization = { [weak self] in await self?.confirmedMinimization(owner: owner) }
            created?.minimizationIsCurrent = { [weak self] intent in self?.minimizationIsCurrent(intent, owner: owner) == true }
            created?.minimizationInputCounters = { [weak self] intent in
                guard let self, self.minimizationIsCurrent(intent, owner: owner) else { return nil }
                let target = intent.window
                return self.minimizations[.init(pid: target.pid, birth: target.birth, number: target.number)]?.input
            }
            created?.observeMinimizationTransition = { [weak self] state in
                await self?.observeMinimizationTransition(state, owner: owner)
            }
            created?.armFinalMinimizationRead = { [weak self] baseline, metadata in
                self?.armFinalMinimizationRead(baseline, within: metadata, owner: owner)
            }
            created?.beginMinimizationRetirement = { [weak self] command, metadata in
                self?.beginMinimizationRetirement(command, within: metadata, owner: owner)
            }
            created?.endMinimizationRetirement = { [weak self] command in
                self?.endMinimizationRetirement(command, owner: owner)
            }
            created?.minimizationCandidateIsCurrent = { [weak self] intent in
                self?.minimizationCandidateIsCurrent(intent, owner: owner) == true
            }
            created?.confirmMinimizationTransition = { [weak self] intent in
                self?.confirmMinimizationTransition(intent, owner: owner) == true
            }
            witness.minimizationContextCurrent = { [weak self] intent, expected in
                expected == owner && self?.minimizationIsCurrent(intent, owner: owner, requireConfirmation: false) == true
            }
            witness.minimizationTopology = { [weak self] intent, expected in
                expected == owner ? self?.topologyForMinimization(intent, owner: owner) : nil
            }
            witness.minimizationReturnTopology = { [weak self] intent, expected in
                guard expected == owner, let self,
                      self.minimizationIsCurrent(intent, owner: owner) else { return nil }
                let key = DesktopWindowKey(pid: intent.window.pid, birth: intent.window.birth, number: intent.window.number)
                guard let pending = self.minimizations[key], pending.retirementCommand != nil else { return nil }
                return pending.topology
            }
            witness.promoteMinimizationTopology = { [weak self] intent, expected, topology in
                expected == owner && self?.promoteMinimizationTopology(intent, owner: owner, topology: topology) == true
            }
            SpacesWorkerLifecycle.trace("group-choice-session-created", ["created": created != nil])
            return created
        }
        let available: Bool
        phase = "configure"
        do {
            if let cohort = productCohort {
                available = try await engine.configureSignedCohort(for: env, admission: cohort.grant, exclusive: permitted) { make($0, nil) }
            } else if candidateMode {
                available = try await engine.configureSpacesCandidate(for: env, exclusive: permitted) { make($0, nil) }
            } else {
                available = try await engine.configure(for:env,records:admissions,exclusive:permitted) { q in
                    q == selected ? make(env, q) : nil
                }
            }
        } catch { recordPreparationFailure(error, reason: "controller-configure"); throw error }
        if engine.session != nil { feed.observeStageOwnership(true) }
        let currentAfterConfiguration = permitted()
        SpacesWorkerLifecycle.trace("group-choice-configured", ["available": available, "hasSession": engine.session != nil,
            "permitted": currentAfterConfiguration])
        guard available, currentAfterConfiguration else { throw StageSwitchError.unavailable }
        do {
            guard let preparedWitness = witness,
                  prepareMinimizeObserver(in: feed, witness: preparedWitness, current: permitted), permitted()
            else { throw StageSwitchError.interrupted }
            defer { preparedWitness.prepareSelectionOriginals = nil }
            phase = "activate"
            witness?.preparePictures(leavingFor:group)
            defer { witness?.endPicturePreparation() }
            let activatedSession = engine.session, activatedWitness = witness
            func inputContextIsCurrent() -> Bool {
                self.engine === engine && engine.session === activatedSession && self.witness === activatedWitness &&
                    !releasing && !terminationOwnsLane && !wallpaperPaused &&
                    feed.groupLifetime(of: member.key) == window.lifetime && environmentCurrent()
            }
            if let activatedSession {
                witness?.prepareOwnedSelectionDirectory(raw, owner: activatedSession.owner, current: permitted)
            }
            let navigation = NativeSidebarNavigation.shared
            let request = navigation.generation
            try await engine.activate(group, member: selection == .member ? saved.id : nil, in: scope, consent: true,
                preparation: nil, onRetiredMemberFocus: { previous in
                    guard let next = successor(), self.revision == token, self.engine === engine, let session = activatedSession,
                          engine.session === session, session.qualifiedHiddenState == .stageSpace else { return }
                    self.retiredFocusSuccessor = .init(token: next, revision: token, session: ObjectIdentifier(session),
                        owner: session.owner, scope: scope, previous: previous)
                }, onActivityWithdrawal: { previous in
                    guard navigation.isCurrent(request), navigation.lastAcceptedUserRequest == request,
                          let activatedSession, engine.session === activatedSession,
                          let witness = self.witness, witness.scope == scope else { return }
                    self.withdrawnActivity = .init(witness: ObjectIdentifier(witness), owner: activatedSession.owner,
                        scope: scope, group: previous, request: request, input: NativeSelectionPermit.inputCounters())
                    self.traceLifecycle("original-selection-activity-withdrawn", fields: ["previousGroup": previous.uuidString,
                        "request": request.uuidString, "owner": activatedSession.owner.generation.uuidString])
                }, current: permitted,
                inputChanged: { inputContextIsCurrent() && inputChanged() },
                renewInput: { inputContextIsCurrent() && renewInput() && permitted() },
                newerChoice: { environmentCurrent() && successor() != nil })
            projectHeld(feed.groups,in:scope)
            await armArrivals(in: feed, revision: token)
            resumeScopes.remove(scope)
            nativeSplitMenus.removeValue(forKey: scope)
            if withdrawnActivity?.scope == scope { withdrawnActivity = nil }
            completed = true
            return true
        } catch is StageSelectionYieldedToMinimization {
            projectHeld(feed.groups, in: scope)
            drainMinimized()
            throw StageSwitchError.interrupted
        } catch StageSwitchError.superseded {
            if let token = successor(), let card = heldGroups.first(where: { $0.id == group && $0.scope == scope }) {
                heldSuccessor = (token, card)
            }
            projectHeld(feed.groups, in: scope)
            throw StageSwitchError.superseded
        } catch {
            SpacesWorkerLifecycle.trace("group-choice-activation-error", ["error": String(describing: error)])
            if IndependentStageTrace.acceptanceNavigation != nil {
                IndependentStageTrace.record("group-choice-activation-error", ["step": phase, "reason": error.localizedDescription,
                    "errorType": String(reflecting: type(of: error))])
            }
            if engine.coordinator.requiresRecovery || engine.session?.qualifiedHiddenState == nil {
                recoveryRequested = true
                ordinaryContextObserved()
                await waitForQueuedSelectionReturn()
            }
            throw error
        }
    }
    private func projectHeld(_ store: StageGroupStore, in scope: StageGroupScope) {
        guard let engine, let session = engine.session, session.qualifiedHiddenState != nil, let witness,
              witness.matches(scope) else { heldGroups = []; return }
        let next = store.groups(in:scope).compactMap { g -> HeldGroup? in
            guard g.verifiedActive != true, g.needsReorganization != true else { return nil }
            let parked = g.members.filter { m in
                guard let s = witness.state(of:m.windowHint) else { return false }
                return engine.coordinator.confirmsHidden(group:g.id,member:m.id,state:s,scope:scope,owner:session.owner)
            }
            let parkedIDs = Set(parked.map(\.id))
            guard g.members.allSatisfy({ m in
                      if parkedIDs.contains(m.id) { return true }
                      guard let s = witness.state(of:m.windowHint), s.visibility == .minimized, s.hiddenSpaceID == nil,
                            witness.mayManage(s), !witness.hasVisibilityClaim(m.windowHint) else { return false }
                      return store.isBound(m, to:s.lifetime)
                  }), let target = g.focusMember(including: { parkedIDs.contains($0.id) }),
                  let state = witness.state(of:target.windowHint) else { return nil }
            let departure = witness.departures[g.id].flatMap { captured -> StageGroupDeparture? in
                guard captured.generation == session.owner.generation, captured.scope == scope,
                      captured.matchesHeldMembers(in: g, parked: parkedIDs, state: witness.state(of:)) else { return nil }
                return captured
            }
            return .init(id:g.id,member:target.id,scope:scope,state:state,owner:session.owner,count:parked.count,departure:departure)
        }
        lastVerifiedAt = ProcessInfo.processInfo.systemUptime
        if heldGroups != next { heldGroups = next }
    }

    func verifiedHeldState(for window: NativeSpaceWindow, member: UUID, group: HeldGroup) -> StageWindowState? {
        guard heldGroups.contains(group), !releasing, !terminationOwnsLane,
              let engine, engine.canObserve, engine.session?.owner == group.owner, granted?.scope == group.scope,
              let witness, let state = witness.state(of:window),
              engine.coordinator.confirmsHidden(group:group.id,member:member,state:state,scope:group.scope,owner:group.owner)
        else { return nil }
        return state
    }

    func confirmsPicture(_ member: StageGroupDeparture.Member, group: HeldGroup) -> Bool {
        guard let departure = group.departure, verifiedHeldState(for: member.before.window, member: member.id, group: group) != nil,
              let witness else { return false }
        return witness.confirmsHistoricalMember(member, of:departure)
    }

    /// Presentation only: a returned original may have a new sidebar appearance
    /// before its live capture starts. Its retained held image grants no action.
    func returnedHistoryImage(for key: DesktopWindowKey, group id: UUID, snapshot: DesktopSnapshot,
                              gallery: DesktopWindowGallery?, permitted: Bool) -> CGImage? {
        guard permitted, !releasing, !terminationOwnsLane,
              let session = engine?.session, session.hasActiveSpacesChannel,
              let witness, let feed, let gallery,
              let departure = witness.departures[id],
              let member = departure.members.first(where: { $0.key == key }),
              let group = feed.groups.groups(in: departure.scope).first(where: { $0.id == id }),
              let current = group.members.first(where: { $0.id == member.id && $0.windowHint == member.before.window }),
              feed.groups.isBound(current, to: member.before.lifetime),
              feed.groupLifetime(of: key) == member.before.lifetime else { return nil }
        return gallery.returnedImage(member, departure: departure, snapshot: snapshot, permitted: permitted) {
            witness.confirmsReturnedPicture(member, of: departure, group: group, owner: session.owner)
        }
    }

    func refreshHeld(feed: CurrentDesktopWindows) {
        if wallpaperPaused { verifyWallpaperReturn(); return }
        drainMinimized()
        // A selection reads its retained roster before controller.activate marks
        // the engine busy. Do not let a publisher start an idle verification in
        // that gap, or it can mistake the ensuing transaction for lost ownership.
        NativeSidebarNavigation.shared.whenIdle { beginHeldRefresh(feed: feed) }
    }

    /// Finish the already submitted health request before yielding an old idle
    /// lane. The next foreground choice still needs its own complete witness.
    static func checkIdleHealth(in navigation: NativeSidebarNavigation, generation: UUID, epoch: UUID,
        current: @MainActor () -> Bool = { true },
        check: @MainActor () async throws -> Void) async throws -> Bool {
        // HEALTH failure still invalidates the original backend in its caller.
        // A successful reply cannot keep an old idle lane across a new choice.
        guard current() else { return false }
        try await check()
        return !Task.isCancelled && navigation.idleGeneration == generation && navigation.ownershipEpoch == epoch && current()
    }

    /// A directory miss during a healthy idle read is not an original-window
    /// failure. When requested, refresh that directory once before repeating the
    /// full witness. Otherwise, or after repeated misses, wait for the existing
    /// observer; physical errors are never converted into a retry.
    static func readIdleGroup(scope: StageGroupScope, current: @MainActor () -> Bool,
        retains: @MainActor (DesktopSnapshot) -> Bool,
        readDirectory: (@MainActor () async -> DesktopSnapshot?)? = nil,
        read: @MainActor () async throws -> StageWindowSample) async throws -> StageWindowSample? {
        for attempt in 0..<2 {
            guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
            do {
                let sample = try await read()
                guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
                return sample
            }
            catch is CurrentDesktopWindows.ObserverDirectoryUnavailable {
                // A superseded observer cleared its old directory while this
                // new read was draining it. No physical witness has started.
                // Keep only the unchanged idle owner, never the old sample or
                // a write permit; the existing observer will publish afresh.
                guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
                return nil
            }
            catch let pending as StageWindowEngineWitness.IdleCatalogUnavailable {
                guard !Task.isCancelled, current(), retains(pending.snapshot) else { throw pending }
                guard attempt == 0, let readDirectory else { return nil }
                let original = pending.snapshot
                let began = Date(), uptime = ProcessInfo.processInfo.systemUptime
                let next = await readDirectory()
                guard !Task.isCancelled, current(), let next,
                      next.sessionID == original.sessionID, next.revision > original.revision,
                      next.sampledFrom > began, next.native.map({ $0.beganUptime > uptime }) == true,
                      next.isStructurallyValid, next.topologyConsistent,
                      next.displays == original.displays, next.scopes == original.scopes,
                      next.separateSpaces == original.separateSpaces,
                      next.topologyFingerprint == original.topologyFingerprint else { throw StageSwitchError.interrupted }
                if next.native?.catalogComplete == false {
                    guard retains(next) else { throw StageSwitchError.interrupted }
                    return nil
                }
                let displays = next.displays.filter { UUID(uuidString: $0.id) == scope.display }
                guard displays.count == 1, let display = displays.first,
                      StageWindowEngineWitness.homeCatalog(next, display: display.id, space: scope.nativeSpace,
                          session: original.sessionID, topology: original.topologyFingerprint) != nil
                else { throw StageSwitchError.interrupted }
            } catch {
                // A new selection can invalidate the idle witness during its
                // await. Observe that transition even when the read throws;
                // preserve the actual error for the owner's decision below.
                _ = current()
                throw error
            }
        }
        return nil
    }

    private func beginHeldRefresh(feed: CurrentDesktopWindows) {
        // Do not turn the same incomplete window list into an immediate idle
        // recovery attempt. Yellow/created/closed AX callbacks remain armed;
        // refreshHeld already drains pending minimizations before reaching here.
        let hasCreation = witness?.hasObservedArrival == true
        if !hasCreation, let snapshot = feed.managementSnapshot, retainsIdleOwnerDuringIncompleteCatalog(snapshot) { return }
        guard minimizeTask == nil, pendingMinimized.isEmpty, let witness, heldRefresh == nil, let engine, engine.canObserve, let session = engine.session,
              engine.coordinator.retainedOwner == session.owner,
              hasCreation || ProcessInfo.processInfo.systemUptime - lastVerifiedAt > 0.75 else { return }
        let navigation = NativeSidebarNavigation.shared
        guard let idle = navigation.idleGeneration else { return }
        let navigationEpoch = navigation.ownershipEpoch
        let token = revision, scope = witness.scope
        heldRefresh = Task { [weak self,weak feed] in
            guard let self, let feed else { return }
            defer { idleVerificationCurrent = nil; heldRefresh = nil }
            let originalGrant = self.granted
            var healthConfirmed = false, idleReadSuperseded = false
            @MainActor func nativeTransitionOwnsRead() -> Bool {
                !Task.isCancelled && token == self.revision && navigation.ownershipEpoch == navigationEpoch &&
                    navigation.generation == idle && self.feed === feed && self.engine === engine && engine.session === session &&
                    self.witness === witness && originalGrant != nil && self.granted == originalGrant &&
                    self.minimizationOwnsIdleRead(session)
            }
            @MainActor func consumeArrival() async throws -> Bool {
                let recorded = try await witness.consumeArrival(in: feed.groups, owner: session.owner) { [weak self] in
                    self?.canObserveArrivals(session, revision: token) == true
                }
                guard recorded else { return false }
                // A new receiver has no part in the old grant. Return its prior
                // hides before enrolling the changed roster, then follow the
                // actual focus. Save resume intent before activity is withdrawn.
                self.resumeScopes.insert(scope)
                self.systemTakesOver()
                self.ordinaryContextObserved()
                return true
            }
            do {
                guard !Task.isCancelled, token == revision, self.engine?.session === session else {
                    throw StageSwitchError.interrupted
                }
                guard navigation.idleGeneration == idle, navigation.ownershipEpoch == navigationEpoch else { return }
                var beganOrdinaryRead = false
                do {
                    guard try await Self.checkIdleHealth(in: navigation, generation: idle, epoch: navigationEpoch,
                        current: { !nativeTransitionOwnsRead() }, check: {
                        try await session.checkHealth()
                        healthConfirmed = true
                    }) else { return }
                    // A scoped read deliberately excludes unowned bystanders.
                    // It can succeed while a genuine new window is waiting, so
                    // consume the original AX event before that ordinary read.
                    if try await consumeArrival() { return }
                    guard let granted = self.granted else { throw StageSwitchError.ownership }
                    let owner = session.owner
                    idleVerificationCurrent = { [weak self, weak feed] in
                        guard let self, let feed else { return false }
                        return !Task.isCancelled && self.feed === feed && self.revision == token &&
                            navigation.idleGeneration == idle && navigation.ownershipEpoch == navigationEpoch &&
                            self.engine === engine && engine.session === session && session.owner == owner &&
                            self.witness === witness && self.granted == granted && !session.backendFailed &&
                            self.heldRefresh != nil &&
                            self.hasRetainedIdleOwner(engine, session: session, granted: granted,
                                witness: witness, allowingRefresh: true)
                    }
                    beganOrdinaryRead = true
                    @MainActor func idleReadCurrent() -> Bool {
                        if navigation.idleGeneration != idle || navigation.ownershipEpoch != navigationEpoch {
                            idleReadSuperseded = true
                        }
                        return self.isVerifyingIdleGroup
                    }
                    guard let sample = try await Self.readIdleGroup(scope: scope, current: idleReadCurrent,
                        retains: { self.retainsIdleOwnerDuringIncompleteCatalog($0) },
                        readDirectory: { await feed.readAfterAction() },
                        read: { try await session.read(scope, current: idleReadCurrent) }) else { return }
                    guard engine.coordinator.observesActiveGroup(sample, owner: session.owner, mayManage: session.mayManage,
                        requiringActiveFocus: !(wallpaperReturnedWithoutFocus && sample.focus == nil)) else {
                        throw StageSwitchError.ownership
                    }
                    if sample.focus != nil { wallpaperReturnedWithoutFocus = false }
                } catch {
                    let failure = error
                    idleVerificationCurrent = nil
                    if healthConfirmed, (failure as? StageSwitchError) == .interrupted, nativeTransitionOwnsRead() {
                        // The real original's transition revoked this read's
                        // publication. Its own two full proofs still precede retirement.
                        return
                    }
                    let interruptedRead = (failure as? StageSwitchError) == .interrupted ||
                        failure is StageWindowEngineWitness.IdleCatalogUnavailable
                    if healthConfirmed, idleReadSuperseded, interruptedRead, !Task.isCancelled,
                       navigation.ownershipEpoch == navigationEpoch, navigation.generation != idle,
                       token == revision, self.feed === feed, self.engine === engine, engine.session === session,
                       self.witness === witness, let originalGrant, self.granted == originalGrant,
                       !session.backendFailed,
                       hasRetainedIdleOwner(engine, session: session, granted: originalGrant, witness: witness, allowingRefresh: true) {
                        // The next foreground choice still performs its complete
                        // warm witness. No idle sample or write authority survives.
                        return
                    }
                    if let closed = try? await witness.closedWindows(), !closed.isEmpty, token == revision, !Task.isCancelled {
                        systemTakesOver()
                        await releaseTask?.value
                        _ = try retire(closed, from: feed.groups)
                        feed.changed()
                        return
                    }
                    guard beganOrdinaryRead, let source = failure as? StageSwitchError,
                          source == .interrupted || source == .incomplete || source == .ownership else {
                        throw failure
                    }
                    // The event can arrive during the physical read, including
                    // a complete sample whose actual focus is the new receiver.
                    // No event or any changed original still rejects the handoff.
                    guard try await consumeArrival() else { throw failure }
                    return
                }
                guard !Task.isCancelled, token == revision, self.engine?.session === session else { return }
                projectHeld(feed.groups,in:scope)
                await armArrivals(in: feed, revision: token)
            } catch {
                guard !Task.isCancelled, token == revision else { return }
                if healthConfirmed, (error as? StageSwitchError) == .interrupted, nativeTransitionOwnsRead() {
                    feed.changed(); return
                }
                freeze()
                ordinaryContextObserved()
            }
        }
    }

    private func canObserveArrivals(_ session: StageEngineSession, revision token: UInt64) -> Bool {
        !wallpaperPaused && !Task.isCancelled && !releasing && !terminationOwnsLane && revision == token &&
            engine?.session === session && engine?.canObserve == true &&
            granted?.scope == witness?.scope && granted?.evidence == session.owner.evidence
    }

    private func createdWindowObserved(_ notice: IndependentStageMinimizeObserver.CreatedWindow) {
        guard let witness, let session = engine?.session, let feed else { return }
        let token = revision, owner = session.owner
        let witnessID = ObjectIdentifier(witness), sessionID = ObjectIdentifier(session)
        // Retaining a notification is not admission. In particular, an in-flight
        // directory read must not make us drop a genuine AXCreated object.
        let current: @MainActor () -> Bool = { [weak self] in
            guard let self, let engine = self.engine, let session = engine.session,
                  let witness = self.witness, let granted = self.granted else { return false }
            return self.revision == token && ObjectIdentifier(session) == sessionID &&
                ObjectIdentifier(witness) == witnessID && session.owner == owner && owner.backend == .spaces &&
                !session.isFrozen && !session.backendFailed && engine.coordinator.retainedOwner == owner &&
                !engine.coordinator.requiresRecovery && granted.scope == witness.scope && granted.evidence == owner.evidence &&
                !self.releasing && !self.terminationOwnsLane && !self.recoveryRequested && !self.wallpaperPaused &&
                self.minimizeObserver.retains(notice)
        }
        let retained = witness.observeCreatedWindow(notice, in: feed.groups, owner: owner, current: current)
        traceLifecycle("created-window-notice", fields: ["key": Self.traceKey(notice.key), "retained": retained])
    }

    private func armArrivals(in feed: CurrentDesktopWindows, revision token: UInt64) async {
        guard !wallpaperPaused, let session = engine?.session, let granted, let witness else { return }
        if session.owner.backend == .spaces,
           let targets = witness.minimizeObservationTargets(authorized: granted.lifetimes) {
            traceLifecycle("minimize-observer-arm-requested", fields: ["targetCount": targets.count,
                "targets": targets.prefix(16).map { Self.traceKey($0.key) }, "targetsTruncated": targets.count > 16])
            minimizeObserver.update(targets: targets,
                minimized: { [weak self] key in self?.retireMinimized(key) }, changed: { [weak feed] in feed?.changed() },
                noticeRead: { [weak self] key, event, confirmed in self?.minimizationNotice(key, event: event, confirmed: confirmed) })
        }
        await witness.armArrivals(in: feed.groups, authorized: granted.lifetimes) { [weak self] in
            self?.canObserveArrivals(session, revision: token) == true
        }
    }

    private func prepareMinimizeObserver(in feed: CurrentDesktopWindows, witness: StageWindowEngineWitness,
                                        current: @escaping @MainActor () -> Bool) -> Bool {
        guard let session = engine?.session else { return false }
        guard session.owner.backend == .spaces else { return true }
        guard let granted, self.witness === witness else { return false }
        witness.prepareSelectionOriginals = { [weak self, weak feed, weak witness, weak session] targets in
            guard let self, let feed, let witness, let session else { return false }
            let contextCurrent: @MainActor () -> Bool = {
                self.engine?.session === session && self.witness === witness && self.granted == granted &&
                    !self.releasing && !self.terminationOwnsLane && current()
            }
            guard contextCurrent() else { return false }
            return await self.minimizeObserver.prepare(targets: targets,
                minimized: { [weak self] key in self?.retireMinimized(key) }, changed: { [weak feed] in feed?.changed() },
                noticeRead: { [weak self] key, event, confirmed in self?.minimizationNotice(key, event: event, confirmed: confirmed) },
                current: contextCurrent)
        }
        return true
    }

    private func minimizationsChanged() {
        let waiting = minimizationWaiters; minimizationWaiters.removeAll()
        for waiter in waiting.values { waiter.resume() }
    }

    private func clearMinimizations() {
        let finalRead = finalMinimizationRead
        finalMinimizationRead = nil
        finalRead?.observation?.finish()
        for pending in minimizations.values { pending.noticeCue?.cancel() }
        pendingMinimized.removeAll(); minimizations.removeAll(); minimizationsChanged()
    }

    private func finalMinimizationReadIsCurrent(_ context: FinalMinimizationReadContext) -> Bool {
        guard finalMinimizationRead === context, !context.failed, !Task.isCancelled,
              revision == context.revision, engine?.session?.owner == context.owner,
              engine?.session?.isFrozen == false, engine?.session?.hasMetadataReadScope(context.metadata) == true,
              !releasing, !recoveryRequested, !terminationOwnsLane, !wallpaperPaused,
              NativeSidebarNavigation.shared.generation == context.navigation,
              NativeSelectionPermit.inputCounters() == context.input,
              granted?.lifetimes[context.visible.window] == context.visible.lifetime,
              witness?.lifetime(of: context.visible.window) == context.visible.lifetime,
              minimizeObserver.retains(context.original) else { return false }
        let key = DesktopWindowKey(pid: context.visible.window.pid, birth: context.visible.window.birth,
                                   number: context.visible.window.number)
        return watchedTopology == (minimizations[key]?.promotedTopology ?? context.topology)
    }

    private func armFinalMinimizationRead(_ baseline: StageWindowSample, within metadata: StageMetadataReadScope,
                                         owner: StageEngineOwner) -> StageFinalMinimizationRead? {
        guard finalMinimizationRead == nil, minimizations.isEmpty, owner.backend == .spaces, metadata.purpose == .hide,
              engine?.session?.owner == owner, engine?.session?.isFrozen == false,
              engine?.session?.qualifiedHiddenState == .stageSpace,
              engine?.session?.hasMetadataReadScope(metadata) == true,
              !releasing, !recoveryRequested, !terminationOwnsLane, !wallpaperPaused, !Task.isCancelled,
              let witness, baseline.generation == owner.generation, baseline.scope == witness.scope,
              baseline.sequence > 0, baseline.foreignFocusScope == nil, let focus = baseline.focus,
              let visible = baseline.windows[focus], visible.visibility == .visible, visible.hiddenSpaceID == nil,
              granted?.lifetimes[focus] == visible.lifetime, witness.mayManage(visible),
              !witness.hasVisibilityClaim(focus), witness.lifetime(of: focus) == visible.lifetime,
              baseline.windows.allSatisfy({ witness.state(of: $0.key) == $0.value }),
              let topology = watchedTopology else { return nil }
        let key = DesktopWindowKey(pid: focus.pid, birth: focus.birth, number: focus.number)
        guard let original = minimizeObserver.original(key) else { return nil }
        // This complete visible witness, not a screen notification, arms the
        // retained receiver. No AX query or pending minimization is invented.
        minimizeObserver.rememberVisibleOriginal(key)
        let context = FinalMinimizationReadContext(owner: owner, metadata: metadata, baseline: baseline,
            visible: visible, original: original, revision: revision,
            navigation: NativeSidebarNavigation.shared.generation, input: NativeSelectionPermit.inputCounters(), topology: topology)
        finalMinimizationRead = context
        let observation = StageFinalMinimizationRead(current: { [weak self, weak context] in
            guard let context else { return false }
            return self?.finalMinimizationReadIsCurrent(context) == true
        }, begin: { [weak self, weak context] in
            guard let self, let context else { return nil }
            return self.beginFinalMinimizationObservation(context)
        }, end: { [weak self, weak context] in
            guard let context else { return }
            self?.endFinalMinimizationRead(context)
        })
        context.observation = observation
        traceLifecycle("minimize-final-read-armed", fields: ["scope": metadata.id.uuidString,
            "sequence": baseline.sequence, "window": focus.number, "read": context.id.uuidString])
        return observation
    }

    private func holdsFinalMinimizationReadTopology(_ current: DesktopDisplayTopology?) -> Bool {
        guard let current, let context = finalMinimizationRead, finalMinimizationReadIsCurrent(context),
              engine?.session?.qualifiedHiddenState == .stageSpace,
              context.heldTopology.map({ $0 == current }) != false,
              StageWindowEngineWitness.permitsMinimizationTopology(from: context.topology.displays,
                  separateSpaces: context.topology.separateSpaces, to: current.displays,
                  currentSeparateSpaces: current.separateSpaces) else { return false }
        context.heldTopology = current
        // beginObservation installs the unconfirmed pending record synchronously
        // on this notification turn; only its native probe is scheduled.
        guard context.observation?.beginObservation() == true else { return false }
        traceLifecycle("minimize-final-read-topology-held", fields: ["read": context.id.uuidString,
            "scope": context.metadata.id.uuidString, "sequence": context.baseline.sequence,
            "accepted": context.topology.fingerprint, "candidate": current.fingerprint])
        return true
    }

    private func beginFinalMinimizationObservation(_ context: FinalMinimizationReadContext) -> Task<StageWindowMinimization?, Never>? {
        let visible = context.visible, window = visible.window
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        guard finalMinimizationReadIsCurrent(context), engine?.session?.qualifiedHiddenState == .stageSpace,
              minimizations.isEmpty,
              let witness, witness.mayManage(visible), !witness.hasVisibilityClaim(window),
              Self.minimizationCueMatches(original: visible, latest: witness.state(of: window)) else { return nil }
        let intent = StageWindowMinimization(event: UUID(), window: window, lifetime: visible.lifetime, source: .physicalTransition)
        let cue = MinimizationNoticeCue(deadline: ProcessInfo.processInfo.systemUptime + 0.5)
        context.intent = intent
        minimizations[key] = .init(intent: intent, owner: context.owner, revision: context.revision,
            navigation: context.navigation, input: context.input, original: context.original,
            topology: context.topology, baseline: nil, noticeCue: cue, finalRead: context.id)
        minimizationsChanged()
        return Task { [weak self, context] in
            guard let self else { return nil }
            let result = await self.performMinimizationTransitionProbe(intent, owner: context.owner,
                original: context.original, cue: cue)
            if result == nil {
                context.failed = true
                if context.heldTopology != nil, self.engine?.session?.owner == context.owner,
                   self.revision == context.revision, !self.releasing, self.engine?.session?.isFrozen == false {
                    self.systemTakesOver(source: "unconfirmed-final-read-topology")
                }
            }
            return result
        }
    }

    private func endFinalMinimizationRead(_ context: FinalMinimizationReadContext) {
        guard finalMinimizationRead === context else { return }
        finalMinimizationRead = nil
        let window = context.visible.window
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        let pending = minimizations[key]
        let promoted = context.intent.map {
            pending?.intent == $0 && pending?.confirmed == true && pending?.promotedTopology != nil
        } ?? false
        if !promoted, let intent = context.intent, pending?.intent == intent {
            pending?.noticeCue?.cancel()
            minimizations.removeValue(forKey: key); pendingMinimized.removeAll { $0 == key }; minimizationsChanged()
        }
        traceLifecycle("minimize-final-read-ended", fields: ["read": context.id.uuidString,
            "heldTopology": context.heldTopology != nil, "promoted": promoted])
        // A deferred screen change is never silently forgotten when its scope
        // ends. Only the existing durable whole-state proof can accept it.
        if context.heldTopology != nil, !promoted, engine?.session?.owner == context.owner,
           revision == context.revision, !releasing, engine?.session?.isFrozen == false {
            systemTakesOver(source: "unpromoted-final-read-topology")
        }
    }

    /// Dock may publish its usable-area change before the registered miniaturization callback.
    /// A selected pair may prove its natural handoff. A sole visible window needs
    /// its original registered AX notification before retirement can begin.
    private func observeIdleMinimization(at current: DesktopDisplayTopology?) -> Bool {
        var step = "idle-owner", queued = false
        defer {
            traceLifecycle("minimize-idle-sibling-observation", fields: ["step": step, "queued": queued])
        }
        let navigation = NativeSidebarNavigation.shared
        guard let current, let previous = watchedTopology, current != previous,
              let idle = navigation.idleGeneration, !Task.isCancelled, minimizations.isEmpty,
              finalMinimizationRead == nil, let engine, let session = engine.session, let witness, let granted,
              canClassifyIdleMinimization(engine, session: session, granted: granted, witness: witness) else { return false }
        let token = revision, epoch = navigation.ownershipEpoch
        step = "original-topology"
        guard StageWindowEngineWitness.permitsMinimizationTopology(from: previous.displays,
                separateSpaces: previous.separateSpaces, to: current.displays,
                currentSeparateSpaces: current.separateSpaces) else { return false }
        step = "original-group"
        guard let store = feed?.groups, let groupID = store.activeGroup(in: witness.scope),
              let group = store.groups(in: witness.scope).first(where: { $0.id == groupID }),
              group.verifiedActive == true, group.needsReorganization != true,
              let selected = group.members.first(where: { $0.id == group.selectedMember }) else { return false }
        let window = selected.windowHint
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        guard let lifetime = granted.lifetimes[window], store.isBound(selected, to: lifetime),
              let original = minimizeObserver.original(key) else { return false }
        step = "visible-baseline"
        // Only the pure idle lane checked above can lend its last completed
        // visible sample. This is not permission to retire or write a window.
        guard let baseline = witness.visibleMinimizationBaseline(window: window, lifetime: lifetime,
            owner: session.owner, requiresIdle: false) else { return false }
        minimizeObserver.rememberVisibleOriginal(key)
        let input = NativeSelectionPermit.inputCounters()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        let sibling: NativeSpaceWindow?
        if group.members.count == 1 {
            guard baseline.windows.values.filter({ $0.visibility == .visible }).map(\.window) == [window] else { return false }
            step = "singleton-minimized-owner-focusless"
            guard minimizeObserver.readsFocuslessMinimization(original, deadline: deadline) else { return false }
            sibling = nil
        } else {
            guard group.members.count == 2, let other = group.members.first(where: { $0.id != selected.id }) else { return false }
            let otherWindow = other.windowHint
            let otherKey = DesktopWindowKey(pid: otherWindow.pid, birth: otherWindow.birth, number: otherWindow.number)
            guard otherWindow.pid == window.pid, otherWindow.birth == window.birth, otherWindow != window,
                  let otherLifetime = granted.lifetimes[otherWindow], store.isBound(other, to: otherLifetime),
                  let receiver = minimizeObserver.original(otherKey),
                  baseline.windows[otherWindow]?.visibility == .visible,
                  baseline.windows[otherWindow]?.lifetime == otherLifetime else { return false }
            step = "physical-handoff"
            guard minimizeObserver.readsNaturalHandoff(from: original, to: receiver, deadline: deadline) else { return false }
            sibling = otherWindow
        }
        step = "closing-context"
        guard revision == token, navigation.ownershipEpoch == epoch, navigation.idleGeneration == idle,
              self.engine === engine, engine.session === session, self.witness === witness, self.granted == granted,
              watchedTopology == previous, NativeSelectionPermit.inputCounters() == input,
              let closing = try? DesktopDisplayTopology(), closing == current,
              ProcessInfo.processInfo.systemUptime < deadline,
              canClassifyIdleMinimization(engine, session: session, granted: granted, witness: witness),
              witness.visibleMinimizationBaseline(window: window, lifetime: lifetime,
                owner: session.owner, requiresIdle: false)?.sequence == baseline.sequence else { return false }
        // Both forms have two actual reads of their retained receivers. A later
        // AX notice supplies no additional authority and cannot reset this input.
        let intent = StageWindowMinimization(event: UUID(), window: window, lifetime: lifetime, idleSibling: sibling)
        minimizations[key] = .init(intent: intent, owner: session.owner, revision: revision,
            navigation: navigation.generation, input: input, original: original, topology: previous,
            baseline: baseline, idleTopology: current, confirmed: true)
        pendingMinimized.append(key)
        queued = true
        minimizationsChanged(); drainMinimized()
        return true
    }

    private func holdsMinimizationTopology(_ current: DesktopDisplayTopology?) -> Bool {
        guard let current, minimizations.count == 1, let pending = minimizations.values.first,
              minimizationIsCurrent(pending.intent, owner: pending.owner, requireConfirmation: false) else { return false }
        if let captured = pending.idleTopology, pending.promotedTopology == nil, current != captured { return false }
        let previous = pending.promotedTopology ?? pending.topology
        let allowed: Bool
        if pending.retirementCommand != nil && pending.retirementKeepsTopology {
            allowed = Self.permitsUnpromotedMinimizationRetirement(pending.intent, confirmed: pending.confirmed,
                baseline: pending.baseline, from: pending.topology.displays, separateSpaces: pending.topology.separateSpaces,
                to: current.displays, currentSeparateSpaces: current.separateSpaces)
        } else if pending.retirementCommand != nil {
            allowed = current == previous || StageWindowEngineWitness.permitsMinimizationRetirementTopology(
                from: previous.displays, separateSpaces: previous.separateSpaces,
                original: pending.topology.displays, originalSeparateSpaces: pending.topology.separateSpaces,
                to: current.displays, currentSeparateSpaces: current.separateSpaces)
        } else {
            allowed = StageWindowEngineWitness.permitsMinimizationTopology(from: previous.displays,
                separateSpaces: previous.separateSpaces, to: current.displays, currentSeparateSpaces: current.separateSpaces)
        }
        if allowed {
            if pending.retirementCommand != nil {
                let key = DesktopWindowKey(pid: pending.intent.window.pid, birth: pending.intent.window.birth,
                    number: pending.intent.window.number)
                minimizations[key]?.retirementTopologyHeld = current
            }
            if let read = pending.finalRead {
                guard let context = finalMinimizationRead, context.id == read,
                      engine?.session?.qualifiedHiddenState == .stageSpace,
                      context.heldTopology.map({ $0 == current }) != false else { return false }
                // The first screen notification may arrive after the failed
                // final read has already started this same physical probe.
                context.heldTopology = current
            }
            traceLifecycle("minimize-topology-awaiting-proof", fields: ["event": pending.intent.event.uuidString,
                "source": pending.intent.source.rawValue, "accepted": previous.fingerprint, "candidate": current.fingerprint])
        }
        return allowed
    }

    /// An AX notice may lack a visible focus baseline, for example when another
    /// member was focused. The coordinator's fresh ordinary minimized sample can
    /// still retire that exact original; it cannot authorize any topology change.
    static func permitsUnpromotedMinimizationRetirement(_ intent: StageWindowMinimization, confirmed: Bool,
        baseline: StageWindowSample?, from accepted: [DisplayObservation], separateSpaces: Bool,
        to current: [DisplayObservation]?, currentSeparateSpaces: Bool?) -> Bool {
        guard confirmed, intent.source == .axNotice, baseline == nil, let current,
              current == accepted, currentSeparateSpaces == separateSpaces else { return false }
        return StageWindowEngineWitness.permitsMinimizationTopology(from: accepted, separateSpaces: separateSpaces,
            to: current, currentSeparateSpaces: separateSpaces)
    }

    private func beginMinimizationRetirement(_ command: StageWindowCommand, within metadata: StageMetadataReadScope,
        owner: StageEngineOwner) -> StageWindowMinimization? {
        let window = command.before.window
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        guard let pending = minimizations[key], pending.confirmed,
              pending.retirementCommand == nil, minimizationIsCurrent(pending.intent, owner: owner),
              command.action == .hide, !command.restoring, command.before.visibility == .minimized,
              command.before.hiddenSpaceID == nil, command.generation == owner.generation,
              command.before.lifetime == pending.intent.lifetime, witness?.state(of: window) == command.before,
              command.scope == witness?.scope, metadata.purpose == .hide,
              engine?.session?.hasMetadataReadScope(metadata) == true else { return nil }
        let unchangedNotice = pending.promotedTopology == nil && Self.permitsUnpromotedMinimizationRetirement(
            pending.intent, confirmed: pending.confirmed, baseline: pending.baseline,
            from: pending.topology.displays, separateSpaces: pending.topology.separateSpaces,
            to: watchedTopology?.displays, currentSeparateSpaces: watchedTopology?.separateSpaces)
        guard pending.promotedTopology != nil || unchangedNotice else { return nil }
        minimizations[key]?.retirementCommand = command
        minimizations[key]?.retirementMetadata = metadata
        minimizations[key]?.retirementKeepsTopology = unchangedNotice
        return pending.intent
    }

    private func endMinimizationRetirement(_ command: StageWindowCommand, owner: StageEngineOwner) {
        let window = command.before.window
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        guard let pending = minimizations[key], pending.owner == owner, pending.retirementCommand == command else { return }
        minimizations[key]?.retirementCommand = nil
        minimizations[key]?.retirementMetadata = nil
        minimizations[key]?.retirementTopologyHeld = nil
        minimizations[key]?.retirementKeepsTopology = false
        // A deferred reversal is accepted only by the two-sample proof and
        // durable layout commit. A failed command cannot silently absorb it.
        if let held = pending.retirementTopologyHeld, held != watchedTopology,
           engine?.session?.owner == owner, engine?.session?.isFrozen == false,
           revision == pending.revision, !releasing {
            systemTakesOver(source: "unpromoted-minimization-retirement-topology")
        }
    }

    private func topologyForMinimization(_ intent: StageWindowMinimization, owner: StageEngineOwner) -> DesktopDisplayTopology? {
        guard minimizationIsCurrent(intent, owner: owner, requireConfirmation: false),
              let current = try? DesktopDisplayTopology(), holdsMinimizationTopology(current) else { return nil }
        return current
    }

    private func promoteMinimizationTopology(_ intent: StageWindowMinimization, owner: StageEngineOwner,
                                             topology: DesktopDisplayTopology) -> Bool {
        let key = DesktopWindowKey(pid: intent.window.pid, birth: intent.window.birth, number: intent.window.number)
        guard minimizationIsCurrent(intent, owner: owner, requireConfirmation: false),
              var pending = minimizations[key], holdsMinimizationTopology(topology) else { return false }
        if pending.idleTopology != nil, pending.promotedTopology == nil,
           !minimizeObserver.confirmPhysicalTransition(pending.original) { return false }
        pending.promotedTopology = topology; minimizations[key] = pending; watchedTopology = topology
        // This follows the coordinator's durable equivalent-layout update.
        // Environment admission is still checked normally on its next sample.
        needsReassessment = true
        return true
    }

    /// A complete second post can precede Core's rejection of the old visible
    /// expectation. Only the exact visible first post or that same minimized
    /// state may cue two new full witnesses; the cue never permits a write.
    static func minimizationCueMatches(original visible: StageWindowState, latest: StageWindowState?) -> Bool {
        guard visible.visibility == .visible, visible.hiddenSpaceID == nil, let latest,
              latest.visibility == .visible || latest.visibility == .minimized,
              latest.hiddenSpaceID == nil else { return false }
        var expected = visible; expected.visibility = latest.visibility
        return latest == expected
    }

    private func observeMinimizationTransition(_ state: StageWindowState, owner: StageEngineOwner) async -> StageWindowMinimization? {
        let window = state.window
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        if let pending = minimizations[key], pending.confirmed,
           minimizationIsCurrent(pending.intent, owner: owner) { return pending.intent }
        guard minimizations.isEmpty, state.visibility == .visible, state.hiddenSpaceID == nil,
              engine?.session?.owner == owner, owner.backend == .spaces, engine?.session?.isFrozen == false,
              !releasing, !recoveryRequested, !terminationOwnsLane, !wallpaperPaused, !Task.isCancelled,
              granted?.lifetimes[window] == state.lifetime, let witness,
              witness.mayManage(state), !witness.hasVisibilityClaim(window), witness.lifetime(of: window) == state.lifetime,
              Self.minimizationCueMatches(original: state, latest: witness.state(of: window)), let topology = watchedTopology,
              let original = minimizeObserver.original(key) else { return nil }
        minimizeObserver.rememberVisibleOriginal(key)
        let intent = StageWindowMinimization(event: UUID(), window: window, lifetime: state.lifetime, source: .physicalTransition)
        let cue = MinimizationNoticeCue(deadline: ProcessInfo.processInfo.systemUptime + 0.5)
        // Capture the original context before the first suspended native read.
        // The pending record blocks a new primitive but cannot authorize retire.
        minimizations[key] = .init(intent: intent, owner: owner, revision: revision,
            navigation: NativeSidebarNavigation.shared.generation, input: NativeSelectionPermit.inputCounters(),
            original: original, topology: topology, baseline: nil, noticeCue: cue)
        minimizationsChanged()
        return await performMinimizationTransitionProbe(intent, owner: owner, original: original, cue: cue)
    }

    private func performMinimizationTransitionProbe(_ intent: StageWindowMinimization, owner: StageEngineOwner,
        original: IndependentStageMinimizeObserver.Original, cue: MinimizationNoticeCue) async -> StageWindowMinimization? {
        let key = DesktopWindowKey(pid: intent.window.pid, birth: intent.window.birth, number: intent.window.number)
        let current: @MainActor () -> Bool = { [weak self] in
            !cue.cancelled && cue.result != false &&
                self?.minimizationIsCurrent(intent, owner: owner, requireConfirmation: false) == true
        }
        let probe = await minimizeObserver.probeMinimized(original, deadline: cue.deadline, current: current)
        let observed = await cue.resolve(probe, current: current)
        guard observed, minimizationIsCurrent(intent, owner: owner, requireConfirmation: false),
              var pending = minimizations[key] else {
            cue.cancel()
            if minimizations[key]?.intent == intent {
                minimizations.removeValue(forKey: key); pendingMinimized.removeAll { $0 == key }; minimizationsChanged()
            }
            return nil
        }
        pending.probePassed = true; minimizations[key] = pending
        traceLifecycle("minimize-physical-transition-candidate", fields: ["key": Self.traceKey(key),
            "event": intent.event.uuidString, "source": intent.source.rawValue])
        return intent
    }

    private func minimizationCandidateIsCurrent(_ intent: StageWindowMinimization, owner: StageEngineOwner) -> Bool {
        let key = DesktopWindowKey(pid: intent.window.pid, birth: intent.window.birth, number: intent.window.number)
        return intent.source == .physicalTransition && minimizations[key]?.probePassed == true &&
            minimizationIsCurrent(intent, owner: owner, requireConfirmation: false)
    }

    private func confirmMinimizationTransition(_ intent: StageWindowMinimization, owner: StageEngineOwner) -> Bool {
        let key = DesktopWindowKey(pid: intent.window.pid, birth: intent.window.birth, number: intent.window.number)
        guard minimizationCandidateIsCurrent(intent, owner: owner), var pending = minimizations[key],
              pending.promotedTopology != nil, minimizeObserver.confirmPhysicalTransition(pending.original) else { return false }
        pending.confirmed = true; pending.finalRead = nil; minimizations[key] = pending
        if !pendingMinimized.contains(key) { pendingMinimized.append(key) }
        traceLifecycle("minimize-physical-transition-confirmed", fields: ["key": Self.traceKey(key),
            "event": intent.event.uuidString, "source": intent.source.rawValue])
        minimizationsChanged()
        // Core still owns its lane. Its durable yield catches and drains this
        // independently confirmed transition before a new selection can write.
        return true
    }

    private func minimizationNotice(_ key: DesktopWindowKey, event: UUID, confirmed: Bool?) {
        // The real AX notification can arrive after the exact originals were read.
        // Its callback must not replace the earlier input snapshot or saved baseline.
        if let pending = minimizations[key], pending.intent.source == .idleObservation, pending.idleTopology != nil { return }
        if let confirmed {
            if let pending = minimizations[key], pending.intent.source == .physicalTransition {
                guard !pending.confirmed, let cue = pending.noticeCue,
                      minimizationIsCurrent(pending.intent, owner: pending.owner, requireConfirmation: false) else { return }
                if cue.complete(event, positive: confirmed) {
                    traceLifecycle("minimize-joined-notice-read", fields: ["key": Self.traceKey(key),
                        "event": event.uuidString, "transition": pending.intent.event.uuidString,
                        "positive": confirmed, "deadline": cue.deadline])
                }
                // A positive read only supplies the cue to the still-suspended
                // Core call. Its two full witnesses and commit retain authority.
                return
            }
            guard var pending = minimizations[key], pending.intent.event == event else { return }
            if confirmed {
                pending.confirmed = true; minimizations[key] = pending
                traceLifecycle("minimize-notice-confirmed", fields: ["key": Self.traceKey(key), "event": event.uuidString])
            } else {
                minimizations.removeValue(forKey: key); pendingMinimized.removeAll { $0 == key }
                traceLifecycle("minimize-notice-rejected", fields: ["key": Self.traceKey(key), "event": event.uuidString])
            }
            minimizationsChanged(); feed?.changed()
            if confirmed { drainMinimized() }
            return
        }
        let window = NativeSpaceWindow(pid: key.pid, birth: key.birth, number: key.number)
        guard let session = engine?.session, session.owner.backend == .spaces, !session.isFrozen,
              !releasing, !terminationOwnsLane, let witness,
              let lifetime = granted?.lifetimes[window], witness.lifetime(of: window) == lifetime,
              let original = minimizeObserver.original(key), let topology = watchedTopology else { return }
        if let pending = minimizations[key], pending.intent.source == .physicalTransition {
            guard !pending.confirmed, let cue = pending.noticeCue,
                  minimizationIsCurrent(pending.intent, owner: session.owner, requireConfirmation: false) else { return }
            if cue.join(event) {
                traceLifecycle("minimize-notice-joined-physical-transition", fields: ["key": Self.traceKey(key),
                    "event": event.uuidString, "transition": pending.intent.event.uuidString, "deadline": cue.deadline])
            }
            return
        }
        if let state = witness.state(of: window), state.lifetime == lifetime,
           state.visibility == .visible, state.hiddenSpaceID == nil {
            minimizeObserver.rememberVisibleOriginal(key)
        }
        let intent = StageWindowMinimization(event: event, window: window, lifetime: lifetime)
        let baseline = witness.minimizationBaseline(for: intent, owner: session.owner)
        minimizations[key] = .init(intent: intent, owner: session.owner, revision: revision,
            navigation: NativeSidebarNavigation.shared.generation, input: NativeSelectionPermit.inputCounters(),
            original: original, topology: topology, baseline: baseline)
        if !pendingMinimized.contains(key) { pendingMinimized.append(key) }
        traceLifecycle("minimize-notice-pending", fields: ["key": Self.traceKey(key), "event": event.uuidString,
            "visibleBaselineSequence": baseline.map { $0.sequence as Any } ?? NSNull()])
        minimizationsChanged()
    }

    private func minimizationIsCurrent(_ intent: StageWindowMinimization, owner: StageEngineOwner,
                                       requireConfirmation: Bool = true) -> Bool {
        let key = DesktopWindowKey(pid: intent.window.pid, birth: intent.window.birth, number: intent.window.number)
        guard let pending = minimizations[key], pending.intent == intent, pending.owner == owner,
              !requireConfirmation || pending.confirmed,
              pending.noticeCue?.cancelled != true, pending.noticeCue?.result != false,
              pending.revision == revision, engine?.session?.owner == owner, engine?.session?.isFrozen == false,
              !releasing, !recoveryRequested, !terminationOwnsLane, !wallpaperPaused,
              pending.navigation == NativeSidebarNavigation.shared.generation,
              pending.input == NativeSelectionPermit.inputCounters(), granted?.lifetimes[intent.window] == intent.lifetime,
              witness?.lifetime(of: intent.window) == intent.lifetime,
              minimizeObserver.retains(pending.original), watchedTopology == (pending.promotedTopology ?? pending.topology)
              else { return false }
        if let read = pending.finalRead {
            guard let context = finalMinimizationRead, context.id == read,
                  finalMinimizationReadIsCurrent(context) else { return false }
        }
        if pending.retirementCommand != nil {
            guard let metadata = pending.retirementMetadata,
                  engine?.session?.hasMetadataReadScope(metadata) == true else { return false }
        }
        return true
    }

    private func confirmedMinimization(owner: StageEngineOwner) async -> StageWindowMinimization? {
        while !Task.isCancelled {
            guard minimizations.count == 1, let pending = minimizations.values.first,
                  minimizationIsCurrent(pending.intent, owner: owner, requireConfirmation: false) else { return nil }
            if pending.confirmed { return pending.intent }
            // A physical candidate needs Core's two full witnesses. Waiting here
            // for the same coordinator to confirm itself would deadlock.
            if pending.intent.source == .physicalTransition { return nil }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { minimizationWaiters[id] = $0 }
            } onCancel: {
                Task { @MainActor [weak self] in self?.minimizationWaiters.removeValue(forKey: id)?.resume() }
            }
        }
        return nil
    }

    private func retireMinimized(_ key: DesktopWindowKey) {
        if !pendingMinimized.contains(key) { pendingMinimized.append(key) }
        traceLifecycle("minimize-event-queued", fields: ["key": Self.traceKey(key)])
        drainMinimized()
    }

    private func drainMinimized() {
        guard !wallpaperPaused else { return }
        guard let key = pendingMinimized.first else { return }
        guard let pending = minimizations[key], pending.confirmed else { return }
        guard minimizationIsCurrent(pending.intent, owner: pending.owner) else {
            pendingMinimized.removeAll { $0 == key }; minimizations.removeValue(forKey: key); minimizationsChanged()
            if pending.idleTopology != nil, pending.promotedTopology == nil, engine?.session?.owner == pending.owner,
               !releasing { systemTakesOver(source: "interrupted-idle-sibling-topology") }
            feed?.changed(); return
        }
        let window = NativeSpaceWindow(pid:key.pid, birth:key.birth, number:key.number)
        var rejection: String?
        func checked(_ value: Bool, _ reason: String) -> Bool {
            if !value { rejection = reason }
            return value
        }
        guard checked(minimizeTask == nil, "minimize-task"), checked(!releasing, "release-task"),
              checked(!terminationOwnsLane, "termination"), let engine,
              checked(engine.canObserve, "engine-can-observe"), let session = engine.session,
              checked(session.owner.backend == .spaces, "backend"), let witness, let feed,
              checked(granted?.lifetimes[window] == witness.lifetime(of:window), "lifetime") else {
            traceLifecycle("minimize-drain-deferred", fields: ["key": Self.traceKey(key),
                "reason": rejection ?? "missing-owner-context",
                "controller": (self.engine?.observationSchedulingFacts).map { $0 as Any } ?? NSNull()])
            return
        }
        let token = revision, scope = witness.scope
        let captures = feed.suspendCapturesForManagement()
        traceLifecycle("minimize-drain-started", fields: ["key": Self.traceKey(key)])
        minimizeTask = Task { [weak self, weak feed] in
            defer { captures?.resume() }
            guard let self, let feed else { return }
            defer {
                traceLifecycle("minimize-drain-ended", fields: ["key": Self.traceKey(key)])
                minimizeTask = nil; feed.changed()
            }
            await heldRefresh?.value
            do {
                guard await captures?.drain() ?? true,
                      revision == token, !releasing, !session.isFrozen,
                      minimizationIsCurrent(pending.intent, owner: session.owner) else { throw StageSwitchError.interrupted }
                let revalidation: StageMinimizationRevalidation? = pending.intent.source.usesIdleBaseline && pending.promotedTopology == nil
                    ? pending.baseline.map { .init(intent: pending.intent, baseline: $0) } : nil
                try await engine.retireMinimized(window, in:scope, revalidation: revalidation, originalNotice: pending.intent) { [weak self] in
                    self?.revision == token && self?.minimizationIsCurrent(pending.intent, owner: session.owner) == true && !Task.isCancelled
                }
                pendingMinimized.removeAll { $0 == key }
                minimizations.removeValue(forKey: key); minimizationsChanged()
                traceLifecycle("minimize-event-retired", fields: ["key": Self.traceKey(key)])
                granted = try consent(for:scope, evidence:session.owner.evidence, feed:feed)
                projectHeld(feed.groups, in:scope)
                await armArrivals(in:feed, revision:token)
            } catch {
                traceLifecycle("minimize-drain-rejected", fields: ["key": Self.traceKey(key),
                    "error": (error as? StageSwitchError).map { String(describing: $0) } ?? "other"])
                recoveryRequested = engine.coordinator.requiresRecovery
                if pending.idleTopology != nil, self.engine?.session === session, revision == token,
                   minimizations[key]?.promotedTopology == nil, !releasing {
                    systemTakesOver(source: "unproven-idle-sibling-topology")
                } else if recoveryRequested && !wallpaperPaused { systemTakesOver() }
                else if (error as? StageSwitchError) != .busy {
                    pendingMinimized.removeAll { $0 == key }
                    minimizations.removeValue(forKey: key); minimizationsChanged()
                    traceLifecycle("minimize-event-discarded", fields: ["key": Self.traceKey(key)])
                }
            }
        }
    }

    /// One fresh directory for an already proved idle retention. This supplies
    /// no window or write authority; the unchanged warm proof follows it.
    static func readRetainedHeldCatalog(_ retained: DesktopSnapshot?, scope: StageGroupScope,
        after boundary: NativeSidebarNavigation.R4InitialReadBoundary? = nil,
        current: @MainActor () -> Bool, read: @MainActor () async -> DesktopSnapshot?) async throws -> DesktopSnapshot? {
        guard let retained else { return nil }
        guard !Task.isCancelled, current(), retained.native?.catalogComplete == false else { throw StageSwitchError.interrupted }
        let displays = retained.displays.filter { UUID(uuidString: $0.id) == scope.display }
        guard displays.count == 1, let display = displays.first else { throw StageSwitchError.interrupted }
        let began = boundary?.afterDate ?? Date(), uptime = boundary?.afterUptime ?? ProcessInfo.processInfo.systemUptime
        guard let fresh = await read(), !Task.isCancelled, current(),
              fresh.sessionID == retained.sessionID, fresh.revision > retained.revision,
              fresh.sampledFrom > began, fresh.native.map({ $0.beganUptime > uptime }) == true,
              fresh.isStructurallyValid, fresh.topologyConsistent, fresh.native?.windowLimitReached == false,
              fresh.displays == retained.displays, fresh.scopes == retained.scopes,
              fresh.separateSpaces == retained.separateSpaces,
              StageWindowEngineWitness.homeCatalog(fresh, display: display.id,
                  space: scope.nativeSpace, session: retained.sessionID, topology: retained.topologyFingerprint) != nil
        else { throw StageSwitchError.interrupted }
        return fresh
    }

    private func refreshRetainedHeldCatalog(in feed: CurrentDesktopWindows, engine: StageWindowEngineController,
        session: StageEngineSession, witness: StageWindowEngineWitness, granted: Consent,
        selectionToken: UUID, current: @escaping @MainActor () -> Bool) async throws {
        let retained = retainedIdleCatalog
        retainedIdleCatalog = nil // One opportunity, including cancellation or a failed native read.
        guard let retained, feed.managementSnapshot == retained.snapshot else { return }
        let navigation = NativeSidebarNavigation.shared
        let boundary = navigation.initialR4ReadBoundary(for: selectionToken)
        @MainActor func sameOwnerAndIntent() -> Bool {
            !Task.isCancelled && current() && navigation.isCurrent(selectionToken) &&
                boundary.map({ navigation.isCurrentInitialR4ReadBoundary($0) }) != false &&
                navigation.ownershipEpoch == retained.navigationEpoch && self.feed === feed &&
                self.revision == retained.revision && self.engine === engine && engine.session === session &&
                session.owner == retained.owner && ObjectIdentifier(session) == retained.session &&
                self.witness === witness && ObjectIdentifier(witness) == retained.witness &&
                self.granted == granted && granted == retained.granted && !session.backendFailed &&
                self.hasRetainedIdleOwner(engine, session: session, granted: granted, witness: witness)
        }
        guard sameOwnerAndIntent(), witness.retainsEnvironmentDuringIncompleteCatalog(retained.snapshot, owner: session.owner)
        else { throw StageSwitchError.interrupted }
        let fresh = try await Self.readRetainedHeldCatalog(retained.snapshot, scope: witness.scope, after: boundary,
            current: sameOwnerAndIntent, read: { await feed.readAfterAction(afterSelection: boundary) })
        guard let fresh, sameOwnerAndIntent(), feed.managementSnapshot == fresh, feed.revision == fresh.revision
        else { throw StageSwitchError.interrupted }
        // This same post-input full directory can open the ensuing warm
        // D–original-windows–D proof. Its physical pass and closing remain new.
        witness.prepareOwnedSelectionDirectory(fresh, owner: session.owner, afterSelection: boundary, current: current)
    }

    /// The row represents an explicitly owned, independently read group. Its pixel stream and drag source
    /// remain absent while hidden. Recheck the whole roster before the existing coordinator can dispatch.
    func chooseHeld(_ held: HeldGroup, member stamp: StageGroupDeparture.Stamp?, ownedSelection: OwnedMemberSelection? = nil,
                    in feed: CurrentDesktopWindows, selectionToken: UUID,
                    current: @escaping @MainActor () -> Bool,
                    inputChanged: @escaping @MainActor () -> Bool = { false },
                    renewInput: @escaping @MainActor () -> Bool = { false },
                    successor: @escaping @MainActor () -> UUID? = { nil },
                    initialObservationCompleted: @escaping @MainActor () -> Void = {}) async throws {
        guard !wallpaperPaused else { throw StageSwitchError.busy }
        let continuing = heldSuccessor?.token == selectionToken && heldSuccessor?.card == held
        heldSuccessor = nil
        await heldRefresh?.value
        guard !releasing, !terminationOwnsLane, let engine, let session = engine.session, session.owner == held.owner,
              heldGroups.contains(held) || continuing, let granted, granted.scope == held.scope, granted.evidence == held.owner.evidence,
              let witness, witness.matches(held.scope) else { throw StageSwitchError.interrupted }
        func checkSelection() throws {
            if current() { return }
            if let next = successor() {
                if continuing { heldSuccessor = (next, held) }
                throw StageSwitchError.superseded
            }
            throw StageSwitchError.interrupted
        }
        try checkSelection()
        guard try granted == consent(for: held.scope, evidence: held.owner.evidence, feed: feed) else {
            throw StageSwitchError.ownership
        }
        let token = revision
        func preparationCurrent() -> Bool {
            self.revision == token && self.engine === engine && engine.session === session &&
                self.witness === witness && self.granted == granted &&
                !self.releasing && !self.terminationOwnsLane && current()
        }
        guard prepareMinimizeObserver(in: feed, witness: witness, current: preparationCurrent)
        else { throw StageSwitchError.interrupted }
        defer { witness.prepareSelectionOriginals = nil }
        if !continuing {
            try await refreshRetainedHeldCatalog(in: feed, engine: engine, session: session, witness: witness,
                granted: granted, selectionToken: selectionToken, current: preparationCurrent)
        }
        // The same warm HEALTH + full witness can establish both this card's
        // original hidden member and the coordinator's initial state. A yielded
        // successor still needs the existing fresh read on each side of handoff.
        let preparation: PreparedStageActivation?
        if !continuing, heldGroups.contains(held) {
            preparation = try await session.prepareWarmSelection(held.scope, heldPreparationCurrent: preparationCurrent)
        } else { preparation = nil }
        let observed: StageWindowSample
        if let preparation { observed = preparation.sample }
        else { observed = try await session.readPreparingHeldSelection(held.scope, current: preparationCurrent) }
        guard revision == token, engine.session === session, !releasing, !terminationOwnsLane else {
            throw StageSwitchError.interrupted
        }
        try checkSelection()
        initialObservationCompleted()
        let choice: (member: UUID, window: NativeSpaceWindow, lifetime: UUID)
        if let ownedSelection {
            guard stamp == nil, ownedMemberSelectionIsCurrent(ownedSelection, in: feed),
                  ownedSelection.group == held.id, ownedSelection.owner == held.owner,
                  ownedSelection.identity.scope == held.scope else { throw StageSwitchError.interrupted }
            choice = (ownedSelection.member, ownedSelection.identity.window, ownedSelection.identity.lifetime)
        } else {
            guard let selected = held.memberIdentity(stamp) else { throw StageSwitchError.interrupted }
            choice = selected
        }
        let stillParked = heldGroups.contains(held)
        if stillParked {
            let parked: StageWindowState
            if let ownedSelection {
                let current = self.ownedMemberSelection(group: ownedSelection.group, member: ownedSelection.member,
                    window: ownedSelection.identity.window, in: feed)
                guard let state = ownedSelection.parkedState(in: observed, held: held, current: current) else { throw StageSwitchError.interrupted }
                parked = state
            } else if let stamp {
                guard let departure = held.departure, let (member, state) = departure.parkedMember(stamp, in: observed),
                      witness.confirmsHistoricalMember(member, of: departure, observed: observed) else { throw StageSwitchError.interrupted }
                parked = state
            } else { parked = held.state }
            guard observed.windows[parked.window] == parked,
                  engine.coordinator.confirmsHidden(group:held.id,member:choice.member,state:parked,scope:held.scope,owner:held.owner) else {
                freeze(); throw StageSwitchError.ownership
            }
        } else {
            guard continuing, engine.coordinator.confirmsYieldedHeldMember(group: held.id, member: choice.member, window: choice.window,
                lifetime: choice.lifetime, owner: held.owner, observed: observed) else { throw StageSwitchError.interrupted }
        }
        func inputContextIsCurrent() -> Bool {
            self.revision == token && self.engine === engine && engine.session === session &&
                self.witness === witness && self.granted == granted &&
                !self.releasing && !self.terminationOwnsLane && !self.wallpaperPaused
        }
        do {
            witness.preparePictures(leavingFor:held.id)
            defer { witness.endPicturePreparation() }
            try await engine.activate(held.id,member:choice.member,in:held.scope,consent:true,
                                      preparation: stillParked ? preparation : nil,
                                      resumingFrom: stillParked ? nil : observed, current:current,
                                      inputChanged: { inputContextIsCurrent() && inputChanged() },
                                      renewInput: { inputContextIsCurrent() && renewInput() && current() },
                                      newerChoice: { self.revision == token && successor() != nil })
            projectHeld(feed.groups,in:held.scope)
            await armArrivals(in: feed, revision: token)
        } catch is StageSelectionYieldedToMinimization {
            projectHeld(feed.groups, in: held.scope)
            drainMinimized()
            throw StageSwitchError.interrupted
        } catch StageSwitchError.superseded {
            if let next = successor() { heldSuccessor = (next, held) }
            projectHeld(feed.groups, in: held.scope)
            throw StageSwitchError.superseded
        } catch {
            freeze(); ordinaryContextObserved()
            await waitForQueuedSelectionReturn()
            throw error
        }
    }

}

/// The public module and its sidebar share one engine and one profile. Registry
/// activation does not grant access to a window or launch a worker.
extension StageWindowEngineHost: HostModule {
    var moduleStatus: String {
        if unreadableLedger || coldReturnPending || recoveryRequested { return "窗口恢复尚未完成，暂时无法切换窗口组。" }
        if releasing { return "正在恢复窗口。" }
        if PublicReleasePreset.isR4 && !officialModuleActive { return "空间调度已停用。" }
        if StageManagerPreference.read() == true { return "请先关闭系统台前调度，再使用 Nearpane 窗口组。" }
        if feed?.managementSnapshot?.native?.accessibility == .denied { return "请允许辅助功能访问，以切换和排列窗口。" }
        if engine?.session != nil { return "正在管理当前桌面的窗口组。" }
        if observedCapability == .spaces && !needsReassessment { return "可在侧栏选择窗口组。" }
        return "暂时无法读取当前桌面，请稍后重试。"
    }

    func start() throws {
        if let cohort = productCohort {
            _ = try cohort.installation.enrolledCohortWorker(cohort.grant)
        } else {
            guard installation?.isInstalled(BuiltinCatalog.desktop) == true else { throw OfficialModuleError.notInstalled }
        }
        officialModuleActive = true
    }

    func stop() {
        officialModuleActive = false
        if engine?.session != nil && !terminationOwnsLane { systemTakesOver() }
    }

    func suspend() { stop() }
    func resume() throws { try start() }
    func perform(_ action: ModuleAction) throws { throw RegistryError.unsupportedAction }
    func snapshot() throws -> ModuleProjection { .init(message: moduleStatus) }
}
