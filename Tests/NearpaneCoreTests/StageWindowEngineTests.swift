import Foundation
import Testing
@testable import NearpaneCore

@MainActor private struct CoordinatedOpeningProbe {
    let owner: StageEngineOwner
    let baseline: StageWindowSample
    let metadata: StageMetadataReadScope
    let current: @MainActor () -> Bool
}

@MainActor private final class InterruptedMinimizeProbe {
    let intent: StageWindowMinimization
    var candidate = false, confirmed = false, current = true, allowCandidate = true
    var triggered = false, postReads = 0, probes = 0, baselineSequence: UInt64 = 0
    var scope: StageMetadataReadScope?
    var onProbe: (() -> Void)?
    init(_ state: StageWindowState) {
        intent = .init(event: UUID(), window: state.window, lifetime: state.lifetime, source: .physicalTransition)
    }
}

@MainActor private final class EngineFixture: StageEngineWindowWitness, StageEngineTransport {
    func checkRetirementSurface(_ scope: StageGroupScope, nativeID: UInt64, bottomOnly: Bool, owner: StageEngineOwner) throws {
        guard scope == self.scope && nativeID == 22 else { throw StageSwitchError.unavailable }
    }
    var observedOwnerPeers: [StageWindowCommand.HeldOwnerPeer?] = []
    var measuredHeldOwnerPeer: StageWindowState?
    func observesEnrolledMinimizedOwner(_ source: StageWindowState, home: UInt64, held: StageWindowCommand.HeldOwnerPeer?) -> Bool {
        observedOwnerPeers.append(held)
        if let held { return held.state == measuredHeldOwnerPeer && observesSingleMinimizedOwner(source.window, home: home) }
        return observesSingleMinimizedOwner(source.window, home: home)
    }
    var canManage = true
    func mayManage(_ state: StageWindowState) -> Bool { canManage }
    let scope = StageGroupScope(display:UUID(),nativeSpace:UUID()), epoch = UUID()
    var displayArea = SurfaceRect(width:1200,height:950)
    var automaticLayoutArea: SurfaceRect?
    func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                         currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext? {
        guard scope == self.scope, currentWorkArea == displayArea, let area = automaticLayoutArea else { return nil }
        return .init(area: area, windows: Dictionary(uniqueKeysWithValues: windows.map {
            ($0, StageWindowLayoutConstraint(canResize: true))
        }))
    }
    var sequence: UInt64 = 0, windows = [NativeSpaceWindow:StageWindowState](), focus: NativeSpaceWindow?
    var focuslessApplication: StageFocuslessApplication?
    var nativeFocusEndpoint: StageNativeFocusEndpoint?
    var stacking = [NativeSpaceWindow](), reorderOnShow = false
    var visible = [NativeSpaceWindow:StageWindowState](), writeIntents = Set<UUID>()
    var health = true, recovery = true, zeroLeases = true, canStart = true, unknownHide: UInt32?, badReadback: UInt32?
    var measuredHide: UInt32?, beforeMeasuredReturn: (() throws -> Void)?
    var secondBystanderRead: (() -> Void)?, bystanderReads = 0
    var measuredWrites = [UUID](), failReturnConfirmation = false
    var workerHealthy = true
    var activeChannel = false, channelEnded = false
    var continuationEnabled = false
    var continuationToken: UUID?, continuationSequence: UInt64?
    var consumedContinuationReads = [(sequence: UInt64, windows: [NativeSpaceWindow: StageWindowState])]()
    var primitiveObservations = [(StageWindowAction, Bool, UInt64)]()
    var focusPreflightObservations = [StageWindowPhysicalObservation]()
    var focusTerminalObservations = [StageWindowPhysicalObservation]()
    var placementTerminalObservations = [StageWindowPhysicalObservation]()
    var onPrimitiveObservation: ((StageWindowCommand, Bool) -> Void)?
    func beginSelectionContinuation(_ token: UUID, baseline: StageWindowSample, owner: StageEngineOwner) -> Bool {
        guard continuationEnabled, continuationToken == nil, metadataActive.isEmpty, baseline.sequence == sequence,
              baseline.windows == windows, baseline.focus == focus else { return false }
        continuationToken = token; continuationSequence = sequence
        return true
    }
    func endSelectionContinuation(_ token: UUID) {
        if continuationToken == token { continuationToken = nil; continuationSequence = nil }
    }
    func observeSelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expected: StageWindowState, focus: NativeSpaceWindow?, settling: Bool) async throws -> StageWindowPhysicalObservation {
        primitiveObservations.append((command.action, settling, sequence))
        onPrimitiveObservation?(command, settling)
        return try primitiveObservation(command, token: token, owner: owner, expected: expected, focus: focus)
    }
    private func primitiveObservation(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expected: StageWindowState, focus: NativeSpaceWindow?) throws -> StageWindowPhysicalObservation {
        guard continuationToken == token, continuationSequence == sequence, scope == command.scope,
              epoch == owner.generation, self.focus == focus, let actual = windows[expected.window], actual == expected,
              health, canManage, let native = actual.hiddenSpaceID ?? command.nativeID else { throw StageSwitchError.interrupted }
        return .init(id: .init(pid: actual.window.pid, launch: actual.window.birth, number: actual.window.number,
                element: actual.lifetime), frame: actual.frame, membership: native,
            onscreen: actual.visibility == .visible, minimized: actual.visibility == .minimized, focus: self.focus)
    }
    func ordinarySelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expectedFocus: NativeSpaceWindow?, valid: @escaping @MainActor () -> Bool) throws -> StageWindowPhysicalObservation {
        guard continuationToken == token, continuationSequence == sequence else { throw StageSwitchError.interrupted }
        let placing: Bool
        switch command.action {
        case .place: placing = true
        case .focus: placing = false
        default: throw StageSwitchError.ownership
        }
        if !placing {
            // The real ordinary writer reads this original after willWrite and
            // before entering any setter; continuation preparation does not.
            let first = try primitiveObservation(command, token: token, owner: owner,
                expected: command.before, focus: expectedFocus)
            focusPreflightObservations.append(first)
        }
        // This fixture's writer is synchronous. An async overload lookup here
        // would select the protocol's unsupported expected-focus fallback.
        try ordinary(command, coordinatedReadback: placing, expectedFocus: expectedFocus, valid: valid)
        // Model the writer's actual terminal observation, which the transaction
        // consumes without calling observeSelectionPrimitive again.
        onPrimitiveObservation?(command, true)
        var after = command.before
        if placing, let actual = windows[command.before.window] { after.frame = actual.frame }
        let actual = try primitiveObservation(command, token: token, owner: owner,
            expected: after, focus: placing ? expectedFocus : command.before.window)
        if placing { placementTerminalObservations.append(actual) }
        else { focusTerminalObservations.append(actual) }
        return actual
    }
    func ownsActiveChannel(_ owner: StageEngineOwner) -> Bool { activeChannel && !channelEnded }
    var systemClose = false, systemReturnConfirmed = true
    var systemOverviewReturns = [Bool](), systemReturnReads = 0
    var obstructWhenRetired = false
    var beforeRead: (() -> Void)?
    var duringRead: (@MainActor () async throws -> Void)?
    var beforeCloseRead: (() -> Void)?
    var prepared = Set<UUID>(), confirmed = Set<UUID>(), confirmationFailure: UInt32?
    var delayedRelease: UUID?, holdReleaseReceipt = false, lateReleaseReads = [UUID]()
    enum Withdrawal: Sendable { case confirmed, denied, lostReply }
    var withdrawal: Withdrawal = .denied
    var loseHideTransportAfterAdmission: Bool?
    var afterPrepare: ((StageWindowCommand) -> Void)?
    var beforeWrite: ((StageWindowCommand) -> Void)?
    var beforeOrdinaryWrite: ((StageWindowCommand) throws -> Void)?
    var afterOrdinaryWrite: ((StageWindowCommand) throws -> Void)?
    var onPrimitiveHealth: ((StageWindowCommand) -> Void)?
    var beforeHealth: (() -> Void)?
    var duringHealth: (@MainActor () async throws -> Void)?
    var healthCalls = 0
    var afterVisibilityWrite: (() -> Void)?
    var visibilityTerminalReply: ((UInt32, StageWindowCommand, StageEngineReply) -> StageEngineReply)?
    var singleMinimizedOwner: NativeSpaceWindow?
    var originalHandoffEndpoint: StageNativeFocusEndpoint?
    func observesSingleMinimizedOwner(_ window: NativeSpaceWindow, home: UInt64) -> Bool {
        singleMinimizedOwner == window && home == 22
    }
    var minimizationObservationDeadline: TimeInterval?
    var prepareReplyLost = false, nextReadFails = false
    var withdrawalAttempts = [StageWindowCommand](), withdrawn = Set<UUID>()
    var visibleAfterMutation = [Int]()
    var observationsBeforeFirstWrite = [NativeSpaceWindow]()
    var writtenReadbackIntents = [UUID]()
    var readbackCommands = [StageWindowCommand]()
    var effects: [(UInt32,NativeSpaceWindow)] = [], ordinaryEffects: [StageWindowAction] = [], revokes = 0, closes = 0
    var ordinaryCommands = [StageWindowCommand]()
    var coordinatedReadbacks = [UUID: Bool]()
    var expectedFocuses = [UUID: NativeSpaceWindow]()
    var metadataEnabled = false
    var metadataActive = Set<StageMetadataReadScope>()
    var metadataOwners = [StageMetadataReadScope: StageEngineOwner]()
    var attestsMetadataScope = true
    var metadataEvents = [(phase: String, scope: StageMetadataReadScope?)]()
    var afterMetadataBegin: (() -> Void)?, beforeMetadataEnd: ((StageMetadataReadScope) -> Void)?
    var ordinaryBoundary: (@MainActor (StageWindowCommand, StageMetadataReadScope, @escaping @MainActor () -> Bool) -> Void)?
    func armOrdinaryDirectoryBoundary(after command: StageWindowCommand, owner: StageEngineOwner,
                                      within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool) {
        ordinaryBoundary?(command, metadata, current)
    }
    var coordinatedOpenings = 0
    var onCoordinatedOpening: (@MainActor (CoordinatedOpeningProbe) async throws -> Void)?
    var focusObservationSequence: UInt64?, focusObservationInput: [UInt32]?
    var focusObservations = [StageWindowSample]()
    var onFocusObservation: ((StageMetadataReadScope) -> Void)?
    func consumeFocusObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
                                 within metadata: StageMetadataReadScope, current: @MainActor () -> Bool) -> [UInt32]? {
        guard metadata.purpose == .focusPreparation, hasMetadataReadScope(metadata, owner: owner),
              focusObservationSequence == baseline.sequence, current() else { return nil }
        focusObservationSequence = nil
        focusObservations.append(baseline)
        onFocusObservation?(metadata)
        guard hasMetadataReadScope(metadata, owner: owner), current() else { return nil }
        return focusObservationInput ?? WindowSelectionInput.counters()
    }
    var visibilityDirectoryEnabled = false
    var visibilityObservationSequence: UInt64?, visibilityObservationInput: [UInt32]?
    var visibilityRevalidations = [StageWindowSample]()
    var onVisibilityRevalidation: (@MainActor (StageMetadataReadScope) async -> Void)?
    func revalidateVisibilityObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
        within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool) async throws -> [UInt32]? {
        guard visibilityObservationSequence == baseline.sequence, hasMetadataReadScope(metadata, owner: owner),
              metadata.purpose == .hide || metadata.purpose == .show, current() else { return nil }
        visibilityObservationSequence = nil
        await onVisibilityRevalidation?(metadata)
        guard hasMetadataReadScope(metadata, owner: owner), current(),
              windows == baseline.windows, focus == baseline.focus else { throw StageSwitchError.interrupted }
        visibilityRevalidations.append(baseline)
        return visibilityObservationInput ?? WindowSelectionInput.counters()
    }
    var minimizationArea: SurfaceRect?
    var minimizationReads = [StageWindowSample]()
    var minimizationCommits = 0
    var beforeMinimizationRead: (() throws -> Void)?
    var beforeMinimizationCommit: (() throws -> Void)?
    func beginMetadataReadScope(owner: StageEngineOwner, purpose: StageMetadataReadScope.Purpose) async throws -> StageMetadataReadScope? {
        guard metadataEnabled else { return nil }
        let scope = StageMetadataReadScope(purpose: purpose)
        metadataActive.insert(scope); metadataOwners[scope] = owner
        metadataEvents.append(("begin", scope)); afterMetadataBegin?()
        return scope
    }
    func hasMetadataReadScope(_ scope: StageMetadataReadScope, owner: StageEngineOwner) -> Bool {
        attestsMetadataScope && metadataActive.contains(scope) && metadataOwners[scope] == owner
    }
    func endMetadataReadScope(_ scope: StageMetadataReadScope) {
        guard metadataActive.remove(scope) != nil else { return }
        metadataOwners.removeValue(forKey: scope)
        beforeMetadataEnd?(scope); metadataEvents.append(("end", scope))
    }
    func cancelMetadataReadScopes() { for scope in Array(metadataActive) { endMetadataReadScope(scope) } }
    func read(_ scope: StageGroupScope, owner: StageEngineOwner, within metadata: StageMetadataReadScope?) async throws -> StageWindowSample {
        // The production Witness opens its own .witness scope for a standalone
        // read. Model that boundary only for this explicitly enabled reuse test.
        if visibilityDirectoryEnabled, metadataEnabled, metadata == nil,
           let standalone = try await beginMetadataReadScope(owner: owner, purpose: .witness) {
            defer { endMetadataReadScope(standalone) }
            return try await read(scope, owner: owner, within: standalone)
        }
        if let metadata, !metadataActive.contains(metadata) { throw StageSwitchError.interrupted }
        if metadataEnabled { metadataEvents.append(("read", metadata)) }
        let sample = try await read(scope, owner: owner)
        if visibilityDirectoryEnabled, metadata?.purpose == .witness || metadata?.purpose == .focusConfirmation {
            visibilityObservationSequence = sample.sequence
        }
        return sample
    }
    var heldPreparationReads = 0
    func readPreparingHeldSelection(_ scope: StageGroupScope, owner: StageEngineOwner,
                                   current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        heldPreparationReads += 1
        return try await read(scope, owner: owner, within: nil)
    }
    func readPreparingCoordinatedDispatch(_ scope: StageGroupScope, owner: StageEngineOwner,
                                         baseline: StageWindowSample, within metadata: StageMetadataReadScope,
                                         current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        coordinatedOpenings += 1
        guard metadataActive.contains(metadata), current() else { throw StageSwitchError.interrupted }
        let probe = CoordinatedOpeningProbe(owner: owner, baseline: baseline, metadata: metadata, current: current)
        try await onCoordinatedOpening?(probe)
        guard current() else { throw StageSwitchError.interrupted }
        return try await read(scope, owner: owner, within: metadata)
    }
    func readMinimizationTransition(_ scope: StageGroupScope, owner: StageEngineOwner,
                                    intent: StageWindowMinimization, baseline: StageWindowSample,
                                    within metadata: StageMetadataReadScope?) async throws -> StageWindowSample {
        try beforeMinimizationRead?()
        let read = try await read(scope, owner: owner, within: metadata)
        let sample = StageWindowSample(scope: read.scope, generation: read.generation, sequence: read.sequence,
            workArea: minimizationArea ?? read.workArea, windows: read.windows, focus: read.focus,
            nativeID: read.nativeID, foreignFocusScope: read.foreignFocusScope, frontToBack: read.frontToBack,
            focuslessApplication: read.focuslessApplication, nativeFocusEndpoint: read.nativeFocusEndpoint)
        minimizationReads.append(sample)
        return sample
    }
    func commitMinimizationTransition(_ intent: StageWindowMinimization, owner: StageEngineOwner,
                                      observed: StageWindowSample) throws {
        try beforeMinimizationCommit?()
        minimizationCommits += 1
        displayArea = observed.workArea
    }
    func permits(_ owner: StageEngineOwner, restoring: Bool) -> Bool { restoring ? recovery : health }
    func read(_ scope: StageGroupScope, owner: StageEngineOwner) async throws -> StageWindowSample {
        if continuationToken != nil { consumedContinuationReads.append((sequence + 1, windows)) }
        // The production witness takes the completed originals locally, then
        // revokes the primitive continuation before any full read can suspend.
        continuationToken = nil; continuationSequence = nil
        beforeRead?()
        try await duringRead?()
        if nextReadFails { nextReadFails = false; throw StageSwitchError.incomplete }
        sequence += 1
        return .init(scope:self.scope,generation:epoch,sequence:sequence,workArea:displayArea,windows:windows,focus:focus,nativeID:22,
                     frontToBack: stacking.filter { windows[$0]?.visibility == .visible },
                     focuslessApplication: focus == nil ? focuslessApplication : nil, nativeFocusEndpoint: nativeFocusEndpoint)
    }
    func willWrite(_ c: StageWindowCommand) { beforeWrite?(c) }
    func ordinary(_ c: StageWindowCommand, coordinatedReadback: Bool, valid: @escaping @MainActor () -> Bool) throws {
        coordinatedReadbacks[c.intent] = coordinatedReadback
        try ordinary(c, valid: valid)
    }
    func ordinary(_ c: StageWindowCommand, coordinatedReadback: Bool, expectedFocus: NativeSpaceWindow?,
                  valid: @escaping @MainActor () -> Bool) throws {
        if let expectedFocus {
            expectedFocuses[c.intent] = expectedFocus
            guard focus == expectedFocus else { throw StageSwitchError.interrupted }
        }
        try ordinary(c, coordinatedReadback: coordinatedReadback, valid: valid)
    }
    func ordinary(_ c: StageWindowCommand, valid: @escaping @MainActor () -> Bool) throws {
        guard valid() else { throw StageSwitchError.interrupted }
        try beforeOrdinaryWrite?(c)
        ordinaryEffects.append(c.action)
        ordinaryCommands.append(c)
        switch c.action {
        case .place(let f): windows[c.before.window]?.frame = f
        case .focus:
            focus = c.before.window
            if !stacking.isEmpty { stacking.removeAll { $0 == c.before.window }; stacking.insert(c.before.window, at: 0) }
        default: throw StageSwitchError.ownership
        }
        try afterOrdinaryWrite?(c)
    }
    func readBystanders(of c: StageWindowCommand, measured: SurfaceRect, owner: StageEngineOwner) async throws -> StageWindowSample {
        guard windows[c.before.window]?.frame == measured else { throw StageSwitchError.ownership }
        bystanderReads += 1
        if bystanderReads == 2 { secondBystanderRead?() }
        sequence += 1
        return .init(scope:scope, generation:epoch, sequence:sequence, workArea:displayArea,
                     windows:windows.filter { $0.key != c.before.window }, focus:focus, nativeID:22)
    }
    func returnMeasured(_ proof: MeasuredCornerHide, intent: UUID, valid: @escaping @MainActor () -> Bool) throws -> StageEngineReply {
        let key = proof.command.before.window
        try beforeMeasuredReturn?()
        guard valid(), windows[key]?.frame == proof.landing, writeIntents.insert(intent).inserted,
              let original = visible.removeValue(forKey:key) else { throw StageSwitchError.interrupted }
        measuredWrites.append(intent)
        effects.append((5, key))
        windows[key] = original
        return .init(status:0, flags:45, intent:intent, nativeID:22, frame:original.frame)
    }
    func confirmMeasuredReturn(_ proof: MeasuredCornerHide, intent: UUID) throws {
        guard !failReturnConfirmation, measuredWrites.last == intent,
              windows[proof.command.before.window] == proof.command.before else { throw StageSwitchError.incomplete }
    }
    func submit(_ op: UInt32, owner: StageEngineOwner, _ c: StageWindowCommand) throws -> StageEngineReply {
        guard !channelEnded else { throw StageSwitchError.unavailable }
        if metadataEnabled { metadataEvents.append(("op\(op)", metadataActive.count == 1 ? metadataActive.first : nil)) }
        let id = c.before.window
        if op == 3, loseHideTransportAfterAdmission == false { throw CornerHideAdmissionRefused(StageSwitchError.incomplete) }
        if [3,4,5].contains(op), withdrawn.contains(c.intent) || !writeIntents.insert(c.intent).inserted { throw StageSwitchError.ownership }
        if op == 3, loseHideTransportAfterAdmission == true { throw StageSwitchError.incomplete }
        switch op {
        case 6:
            onPrimitiveHealth?(c)
            return .init(status:health ? 0 : 2,flags:health ? 64 | 16 | 32 : 0,intent:c.intent,nativeID:22)
        case 3:
            effects.append((op,id)); visible[id] = c.before
            if owner.backend == .spaces, c.before.visibility == .minimized { visible[id]?.visibility = .visible }
            windows[id]?.visibility = owner.backend == .corner ? .parked : .stageSpace
            windows[id]?.hiddenSpaceID = owner.backend == .spaces ? 60 : nil
            if id.number == measuredHide {
                let landing = SurfaceRect(x:displayArea.width-4, y:displayArea.height-4,
                                          width:c.before.frame.width, height:c.before.frame.height)
                windows[id]?.frame = landing
                throw MeasuredCornerHide(owner:owner, command:c, landing:landing)
            }
            if c.before.window.number == unknownHide { throw StageSwitchError.incomplete }
        case 4,5:
            effects.append((op,id))
            guard let saved = visible.removeValue(forKey:id) else { throw StageSwitchError.ownership }
            windows[id] = saved
            if reorderOnShow { stacking.removeAll { $0 == id }; stacking.append(id) }
        case 2:
            readbackCommands.append(c)
            if effects.isEmpty { observationsBeforeFirstWrite.append(id) }
            if writeIntents.contains(c.intent) { writtenReadbackIntents.append(c.intent) }
            let hidden = windows[id]?.visibility == .parked || windows[id]?.visibility == .stageSpace
            let flags: UInt32 = id.number == badReadback ? 0 : 4 | 8 | 16 | 32 | (hidden ? 2 | 128 : 1)
            return .init(status:0,flags:flags,intent:c.intent,nativeID:hidden && owner.backend == .spaces ? 60 : 22,frame:windows[id]?.frame)
        default: throw StageSwitchError.unavailable
        }
        visibleAfterMutation.append(windows.values.filter { $0.visibility == .visible }.count)
        afterVisibilityWrite?()
        let terminal = StageEngineReply(status:0,flags:0,intent:c.intent,nativeID:22,
            minimizationObservationDeadline: op == 3 && c.before.visibility == .minimized ? minimizationObservationDeadline : nil,
            minimizationHandoffEndpoint: c.minimizationOrigin != nil ? originalHandoffEndpoint : nil)
        return visibilityTerminalReply?(op, c, terminal) ?? terminal
    }
    func start(_ owner: StageEngineOwner,nativeID: UInt64) async throws { guard canStart && nativeID == 22 else { throw StageSwitchError.incomplete } }
    func prepareHide(_ c: StageWindowCommand, owner: StageEngineOwner) async throws {
        guard !writeIntents.contains(c.intent), prepared.insert(c.intent).inserted else { throw StageSwitchError.ownership }
        if prepareReplyLost { throw StageSwitchError.incomplete }
        afterPrepare?(c)
    }
    func withdrawUnsubmittedHide(_ c: StageWindowCommand, owner: StageEngineOwner) async throws -> Bool {
        withdrawalAttempts.append(c)
        guard c.action == .hide, owner.backend == .corner, owner.generation == c.generation,
              prepared.contains(c.intent), !writeIntents.contains(c.intent) else { return false }
        switch withdrawal {
        case .confirmed: return withdrawn.insert(c.intent).inserted
        case .denied: return false
        case .lostReply: throw StageSwitchError.incomplete
        }
    }
    func verified(_ c: StageWindowCommand, after: StageWindowState, owner: StageEngineOwner) async throws {
        if c.restoring && c.action == .show && holdReleaseReceipt {
            delayedRelease = c.intent
            throw StageSwitchError.recoveryRequired
        }
        guard writeIntents.contains(c.intent), (c.action != .hide || prepared.contains(c.intent)),
              confirmed.insert(c.intent).inserted, after.window.number != confirmationFailure else { throw StageSwitchError.recoveryRequired }
    }
    func readsFinalRelease(_ c: StageWindowCommand, owner: StageEngineOwner) async -> Bool {
        lateReleaseReads.append(c.intent)
        return !holdReleaseReceipt && c.intent == delayedRelease && writeIntents.contains(c.intent)
    }
    func health(_ owner: StageEngineOwner, intent: UUID) async throws -> StageEngineReply {
        healthCalls += 1
        beforeHealth?()
        try await duringHealth?()
        guard !channelEnded else { throw StageSwitchError.unavailable }
        if obstructWhenRetired && !visible.isEmpty {
            return .init(status: 2, flags: 0, intent: intent, nativeID: 0, workAreaObstructed: true)
        }
        return .init(status:workerHealthy ? 0 : 2,flags:workerHealthy ? 64 | 16 : 0,intent:intent,nativeID:0)
    }
    func revoke() { revokes += 1 }
    func confirmsSystemReturn(_ returned: StageWindowReturn) async -> Bool {
        systemReturnReads += 1
        return systemReturnConfirmed && returned.scope == scope && returned.nativeID == 22 && windows[returned.original.window] == returned.original
    }
    func close(systemOverviewReturn: Bool) async -> Bool {
        systemOverviewReturns.append(systemOverviewReturn)
        return await close()
    }
    func close() async -> Bool {
        if systemClose {
            for (key, state) in visible { windows[key] = state }
            visible.removeAll()
        }
        beforeCloseRead?()
        guard zeroLeases && visible.isEmpty else { return false }
        closes += 1
        return true
    }
}

@Suite @MainActor struct StageWindowEngineTests {
    let environment = StageEngineEnvironment(osBuild:"26A428",engineRevision:String(repeating:"a",count:40),
        hostCDHash:String(repeating:"1",count:40),hardware:"fixture",topology:"physical-fixture",windowClass:"ordinary-standard",sipEnabled:true,permissions:Set(StageVisibilityPermission.allCases))

    private func warmFixture() async throws -> (EngineFixture, StageEngineSession) {
        let fixture = EngineFixture()
        let session = StageEngineSession(owner: .init(spacesCandidate: environment, generation: fixture.epoch, evidence: UUID()),
            witness: fixture, transport: fixture)
        session.intentIsCurrent = { true }
        let initial = try await session.read(fixture.scope)
        try await session.prepareBackend(initial)
        return (fixture, session)
    }

    @Test func warmSelectionReadsHealthBeforeOneFreshCompleteWitness() async throws {
        let (fixture, session) = try await warmFixture()
        let sequence = fixture.sequence, health = fixture.healthCalls
        var order = [String]()
        fixture.beforeHealth = { order.append("health"); fixture.displayArea.width = 900 }
        fixture.beforeRead = { order.append("witness") }
        let receipt = try #require(try await session.prepareWarmSelection(fixture.scope))
        #expect(order == ["health", "witness"])
        #expect(fixture.healthCalls == health + 1)
        #expect(fixture.sequence == sequence + 1)
        #expect(receipt.sample.workArea.width == 900)
        try session.consumeWarmSelection(receipt, sample: receipt.sample)
        #expect(throws: StageSwitchError.interrupted) { try session.consumeWarmSelection(receipt, sample: receipt.sample) }
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test func warmSelectionReceiptCannotSurviveAnotherReadOrReceiver() async throws {
        let (fixture, session) = try await warmFixture()
        let receipt = try #require(try await session.prepareWarmSelection(fixture.scope))
        _ = try await session.read(fixture.scope)
        #expect(throws: StageSwitchError.interrupted) { try session.consumeWarmSelection(receipt, sample: receipt.sample) }
        let next = try #require(try await session.prepareWarmSelection(fixture.scope))
        let other = StageEngineSession(owner: session.owner, witness: fixture, transport: fixture)
        other.intentIsCurrent = { true }
        #expect(throws: StageSwitchError.interrupted) { try other.consumeWarmSelection(next, sample: next.sample) }
        try session.consumeWarmSelection(next, sample: next.sample)
    }

    @Test func readAlreadyInFlightCannotCompleteOverWarmReceipt() async throws {
        let (fixture, session) = try await warmFixture()
        var blocked: CheckedContinuation<Void, Never>?
        var admitted: CheckedContinuation<Void, Never>?
        fixture.duringRead = {
            await withCheckedContinuation { continuation in
                blocked = continuation
                admitted?.resume()
            }
        }
        let older = Task { try await session.read(fixture.scope) }
        await withCheckedContinuation { admitted = $0 }
        fixture.duringRead = nil
        let receipt = try #require(try await session.prepareWarmSelection(fixture.scope))
        blocked?.resume()
        _ = try await older.value
        #expect(throws: StageSwitchError.interrupted) { try session.consumeWarmSelection(receipt, sample: receipt.sample) }
    }

    @Test func warmSelectionHealthFailureNeverStartsWitnessOrWrite() async throws {
        let (fixture, session) = try await warmFixture()
        let sequence = fixture.sequence
        fixture.workerHealthy = false
        await #expect(throws: StageSwitchError.unavailable) { try await session.prepareWarmSelection(fixture.scope) }
        #expect(fixture.sequence == sequence)
        #expect(session.isFrozen && fixture.effects.isEmpty)
    }

    @Test(arguments: ["beforeScope", "afterDrain", "duringRead", "unchanged"])
    func supersededIdleReadDrainsBeforeYieldingToAFreshForegroundProof(_ boundary: String) async throws {
        let (fixture, session) = try await warmFixture()
        let originalOwner = session.owner, sequence = fixture.sequence, health = fixture.healthCalls
        fixture.metadataEnabled = true
        var current = boundary != "beforeScope", caught: StageSwitchError?
        if boundary == "afterDrain" { fixture.afterMetadataBegin = { current = false } }
        if boundary == "duringRead" { fixture.duringRead = { await Task.yield(); current = false } }
        do { _ = try await session.read(fixture.scope, current: { current }) }
        catch { caught = error as? StageSwitchError }
        // The protocol's opaque adapter finishes an already-started read before
        // rejecting its result; that real sequence is not rolled back.
        let reads: UInt64 = boundary == "duringRead" || boundary == "unchanged" ? 1 : 0
        #expect(caught == (boundary == "unchanged" ? nil : .interrupted))
        #expect(fixture.sequence == sequence + reads && fixture.healthCalls == health)
        #expect(fixture.metadataActive.isEmpty && !session.isFrozen && !session.backendFailed)
        #expect(session.owner == originalOwner && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
        #expect(fixture.metadataEvents.map(\.phase) == (boundary == "beforeScope" ? [] :
            (reads == 0 ? ["begin", "end"] : ["begin", "read", "end"])))

        fixture.afterMetadataBegin = nil; fixture.duringRead = nil
        let next = try #require(try await session.prepareWarmSelection(fixture.scope))
        #expect(next.sample.sequence == sequence + reads + 1 && fixture.healthCalls == health + 1)
        #expect(fixture.metadataActive.isEmpty && session.owner == originalOwner)
    }

    @Test func aSupersededIdleReadStillReportsItsActualPhysicalFailure() async throws {
        let (fixture, session) = try await warmFixture()
        fixture.metadataEnabled = true
        var current = true
        fixture.duringRead = { current = false; throw StageSwitchError.ownership }
        await #expect(throws: StageSwitchError.ownership) {
            try await session.read(fixture.scope, current: { current })
        }
        #expect(fixture.metadataActive.isEmpty && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test func warmSelectionRechecksInputAndPermissionAfterHealthAndRead() async throws {
        for duringHealth in [true, false] {
            let (fixture, session) = try await warmFixture()
            let sequence = fixture.sequence
            var current = true
            session.intentIsCurrent = { current }
            if duringHealth { fixture.beforeHealth = { current = false } }
            else { fixture.beforeRead = { fixture.health = false } }
            await #expect(throws: StageSwitchError.interrupted) { try await session.prepareWarmSelection(fixture.scope) }
            #expect(fixture.sequence == sequence + (duringHealth ? 0 : 1))
            #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
        }
    }

    @Test func coldOrDifferentHomeDoesNotReuseWarmPreparation() async throws {
        let (fixture, session) = try await warmFixture()
        let calls = fixture.healthCalls, sequence = fixture.sequence
        let otherScope = StageGroupScope(display: fixture.scope.display, nativeSpace: UUID())
        #expect(try await session.prepareWarmSelection(otherScope) == nil)
        let cold = StageEngineSession(owner: session.owner, witness: fixture, transport: fixture)
        cold.intentIsCurrent = { true }
        #expect(try await cold.prepareWarmSelection(fixture.scope) == nil)
        #expect(fixture.healthCalls == calls && fixture.sequence == sequence)
        session.minimizationPending = { true }
        await #expect(throws: StageSwitchError.interrupted) { try await session.prepareWarmSelection(fixture.scope) }
    }

    @Test func heldPreparationUsesItsOriginalHostChoiceBeforeTheCoordinatorOwnsTheLane() async throws {
        let (fixture, session) = try await warmFixture()
        session.intentIsCurrent = { false }
        let reads = fixture.sequence, health = fixture.healthCalls
        var originalChoice = true, order = [String]()
        fixture.beforeHealth = { order.append("health") }
        fixture.beforeRead = { order.append("held-witness") }
        let preparation = try #require(try await session.prepareWarmSelection(fixture.scope,
            heldPreparationCurrent: { originalChoice }))
        #expect(order == ["health", "held-witness"] && fixture.heldPreparationReads == 1)
        #expect(fixture.sequence == reads + 1 && fixture.healthCalls == health + 1)
        session.intentIsCurrent = { true }
        try session.validateWarmSelection(preparation, sample: preparation.sample)
        originalChoice = false
        // A newer true controller predicate cannot lend a previous click its intent.
        #expect(throws: StageSwitchError.interrupted) { try session.consumeWarmSelection(preparation, sample: preparation.sample) }
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test(arguments: [true, false])
    func heldPreparationRechecksItsHostChoiceAfterBothAwaits(_ duringHealth: Bool) async throws {
        let (fixture, session) = try await warmFixture()
        session.intentIsCurrent = { false }
        let reads = fixture.sequence
        var current = true
        if duringHealth { fixture.beforeHealth = { current = false } }
        else { fixture.beforeRead = { current = false } }
        await #expect(throws: StageSwitchError.interrupted) {
            try await session.prepareWarmSelection(fixture.scope, heldPreparationCurrent: { current })
        }
        #expect(fixture.sequence == reads + (duringHealth ? 0 : 1))
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test func heldPreparationLeavesColdDifferentHomeAndRecoveryOnTheirOriginalPath() async throws {
        let (fixture, session) = try await warmFixture()
        session.intentIsCurrent = { false }
        let cold = StageEngineSession(owner: session.owner, witness: fixture, transport: fixture)
        let reads = fixture.sequence, health = fixture.healthCalls
        #expect(try await cold.prepareWarmSelection(fixture.scope, heldPreparationCurrent: { true }) == nil)
        let other = StageGroupScope(display: fixture.scope.display, nativeSpace: UUID())
        #expect(try await session.prepareWarmSelection(other, heldPreparationCurrent: { true }) == nil)
        session.beginRelease()
        #expect(try await session.prepareWarmSelection(fixture.scope, heldPreparationCurrent: { true }) == nil)
        #expect(fixture.sequence == reads && fixture.healthCalls == health && fixture.heldPreparationReads == 0)
    }

    @Test func heldSelectionSharesOnlyItsInitialWitnessAndKeepsEveryWriteConfirmation() async throws {
        var counts = [(reads: UInt64, health: Int, writes: [UInt32], readbacks: Int, afterWrites: [String: Int])]()
        for share in [false, true] {
            let (profile, store, _, fixture, groups) = try setup(2)
            defer { try? FileManager.default.removeItem(at: profile) }
            let controller = try await spacesController(profile, store, fixture)
            fixture.metadataEnabled = true
            let originals = fixture.windows
            try await activate(groups[0], controller, fixture)
            let session = try #require(controller.session)
            let reads = fixture.sequence, health = fixture.healthCalls
            let writes = fixture.effects.count, ordinary = fixture.ordinaryCommands.count
            let readbacks = fixture.writtenReadbackIntents.count
            var afterWrites = [String: Int]()
            fixture.beforeRead = {
                let visible = fixture.effects.count - writes, focused = fixture.ordinaryCommands.count - ordinary
                if visible > 0 || focused > 0 { afterWrites["\(visible):\(focused)", default: 0] += 1 }
            }
            let preparation: PreparedStageActivation?
            if share {
                preparation = try #require(try await session.prepareWarmSelection(fixture.scope, heldPreparationCurrent: { true }))
            } else {
                preparation = nil
                _ = try await session.readPreparingHeldSelection(fixture.scope, current: { true })
            }
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, preparation: preparation, current: { true })
            counts.append((fixture.sequence - reads, fixture.healthCalls - health,
                fixture.effects.dropFirst(writes).map(\.0), fixture.writtenReadbackIntents.count - readbacks, afterWrites))
            #expect(store.activeGroup(in: fixture.scope) == groups[1].id && fixture.focus == groups[1].members[0].windowHint)
            #expect(fixture.metadataActive.isEmpty)
            fixture.beforeRead = nil
            try await controller.release()
            #expect(fixture.windows == originals)
        }
        #expect(counts[0].reads == counts[1].reads + 1)
        #expect(counts[0].health == counts[1].health)
        #expect(counts[0].writes == counts[1].writes && counts[1].writes == [4, 3])
        #expect(counts[0].readbacks == counts[1].readbacks && counts[1].readbacks == 2)
        #expect(counts[0].afterWrites == counts[1].afterWrites)
    }

    @Test(arguments: ["ordinaryEnvironment", "workerTerminal", "frozen"])
    func nativeFullScreenHandoffCanReadOriginalsAfterOrdinaryEnvironmentIsLost(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        fixture.activeChannel = true
        let ordinaryBefore = controller.canObserve
        fixture.health = false // The just-published directory cannot authorize ordinary operations.
        if change == "workerTerminal" { fixture.channelEnded = true }
        if change == "frozen" { session.freeze() }
        let reads = fixture.sequence, health = fixture.healthCalls, windows = fixture.windows
        let ordinaryAfter = controller.canObserve, handoff = controller.canObserveNativeFullScreenHandoff
        #expect(ordinaryBefore && !ordinaryAfter)
        #expect(handoff == (change == "ordinaryEnvironment"))
        #expect(fixture.sequence == reads && fixture.healthCalls == health && fixture.windows == windows)
        fixture.health = true
        fixture.channelEnded = false
        try await controller.release()
    }

    @Test(arguments: ["legacyNil", "legacyZero", "confirmed"])
    func ordinaryHideReusesOnlyItsCompleteTerminalTargetProof(_ payload: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        let originals = fixture.windows
        try await activate(groups[0], controller, fixture)
        let writes = fixture.effects.count, reads = fixture.writtenReadbackIntents.count, health = fixture.healthCalls
        var finalPosts = [UInt64]()
        fixture.beforeRead = {
            if fixture.effects.count > writes, fixture.effects.last?.0 == 3 { finalPosts.append(fixture.sequence + 1) }
        }
        fixture.visibilityTerminalReply = { op, command, legacy in
            guard op == 3, payload != "legacyNil" else { return legacy }
            return .init(status: 0, flags: op == 3 ? 2 | 4 | 8 | 32 | 128 : 1 | 4 | 8 | 32,
                intent: command.intent, nativeID: op == 3 ? 60 : 22,
                frame: payload == "legacyZero" ? SurfaceRect(width: 0, height: 0) : command.before.frame)
        }
        try await activate(groups[1], controller, fixture)
        let nativeWrites = fixture.effects.dropFirst(writes).map(\.0)
        let readbacks = fixture.writtenReadbackIntents.count - reads
        let journal = try readJournal(profile), distinctPosts = Set(finalPosts).count
        #expect(nativeWrites == [4, 3] && readbacks == (payload == "confirmed" ? 1 : 2))
        // The fixture has no final-minimization receiver: keep both independent
        // post-HIDE observations and the existing third fresh fallback read.
        let finalPostCount = finalPosts.count, healthDelta = fixture.healthCalls - health
        #expect(finalPostCount == 3)
        #expect(distinctPosts == 3)
        #expect(healthDelta == 2)
        #expect(journal.pending == nil && fixture.metadataActive.isEmpty)
        #expect(store.activeGroup(in: fixture.scope) == groups[1].id && fixture.focus == groups[1].members[0].windowHint)
        fixture.beforeRead = nil
        let beforeReturn = fixture.readbackCommands.count
        try await controller.release()
        let returnReads = fixture.readbackCommands.dropFirst(beforeReturn).filter(\.restoring).count
        #expect(returnReads == 1 && fixture.windows == originals)
    }

    @Test(arguments: ["legacyNil", "legacyZero", "confirmed", "readbackRounding"])
    func ordinaryShowReusesOnlyItsCompleteTerminalTargetProof(_ payload: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        let originals = fixture.windows
        try await activate(groups[0], controller, fixture)
        let writes = fixture.effects.count, reads = fixture.writtenReadbackIntents.count, health = fixture.healthCalls
        var finalPosts = [UInt64]()
        fixture.beforeRead = {
            if fixture.effects.count > writes, fixture.effects.last?.0 == 3 { finalPosts.append(fixture.sequence + 1) }
        }
        fixture.visibilityTerminalReply = { op, command, legacy in
            guard op == 4, payload != "legacyNil" else { return legacy }
            var frame = payload == "legacyZero" ? SurfaceRect(width: 0, height: 0) : command.before.frame
            if payload == "readbackRounding" { frame.x += 0.5 }
            return .init(status: 0, flags: 1 | 4 | 8 | 32, intent: command.intent, nativeID: 22, frame: frame)
        }
        try await activate(groups[1], controller, fixture)
        let nativeWrites = fixture.effects.dropFirst(writes).map(\.0)
        let readbacks = fixture.writtenReadbackIntents.count - reads
        let finalPostCount = finalPosts.count, distinctPosts = Set(finalPosts).count
        let healthDelta = fixture.healthCalls - health, journal = try readJournal(profile)
        let reuses = payload == "confirmed" || payload == "readbackRounding"
        #expect(nativeWrites == [4, 3] && readbacks == (reuses ? 1 : 2))
        #expect(finalPostCount == 3 && distinctPosts == 3 && healthDelta == 2)
        #expect(journal.pending == nil && fixture.metadataActive.isEmpty)
        #expect(store.activeGroup(in: fixture.scope) == groups[1].id && fixture.focus == groups[1].members[0].windowHint)
        fixture.beforeRead = nil
        try await controller.release()
        #expect(fixture.windows == originals)
    }

    private func shownTerminalPreflight() async throws -> (StageEngineSession, EngineFixture, StageWindowSample, StageWindowCommand) {
        let (session, fixture, baseline, original) = try await focusPreflight()
        fixture.metadataEnabled = true
        let hidden = StageWindowCommand(intent: UUID(), group: original.group, member: original.member,
            generation: original.generation, scope: original.scope, nativeID: original.nativeID,
            action: .hide, before: original.before, restoring: false, restoreFrame: nil)
        try await session.dispatch(hidden, coordinatedPreflight: baseline)
        let before = try await session.read(fixture.scope)
        let state = try #require(before.windows[original.before.window])
        let shown = StageWindowCommand(intent: UUID(), group: original.group, member: original.member,
            generation: original.generation, scope: original.scope, nativeID: original.nativeID,
            action: .show, before: state, restoring: false, restoreFrame: original.before.frame)
        return (session, fixture, before, shown)
    }

    @Test(arguments: ["frame", "nonfinite", "zeroSize", "flags", "hidden", "home", "intent", "postFrame", "postMembership", "postIdentity"])
    func aPositiveShownTerminalProofNeverHidesAContradictionBehindReadback(_ change: String) async throws {
        let (session, fixture, baseline, command) = try await shownTerminalPreflight()
        let writes = fixture.effects.count, reads = fixture.writtenReadbackIntents.count
        fixture.visibilityTerminalReply = { op, c, legacy in
            guard op == 4 else { return legacy }
            var frame = c.before.frame
            if change == "frame" { frame.x += 2 }
            if change == "nonfinite" { frame.x = Double.nan }
            if change == "zeroSize" { frame.width = 0 }
            if change == "postFrame" { fixture.windows[c.before.window]?.frame.x += 2 }
            if change == "postMembership" {
                fixture.windows[c.before.window]?.visibility = .stageSpace
                fixture.windows[c.before.window]?.hiddenSpaceID = 60
            }
            if change == "postIdentity", let actual = fixture.windows[c.before.window] {
                fixture.windows[c.before.window] = .init(window: actual.window, lifetime: UUID(), frame: actual.frame,
                    visibility: actual.visibility, hiddenSpaceID: actual.hiddenSpaceID)
            }
            let flags: UInt32 = 1 | 8 | 32 | (change == "flags" ? 0 : 4) | (change == "hidden" ? 2 : 0)
            return .init(status: 0, flags: flags, intent: change == "intent" ? UUID() : c.intent,
                nativeID: change == "home" ? 60 : 22, frame: frame)
        }
        await #expect(throws: StageSwitchError.incomplete) {
            try await session.dispatch(command, coordinatedPreflight: baseline)
        }
        let nativeWrites = fixture.effects.dropFirst(writes).map(\.0)
        let readbacks = fixture.writtenReadbackIntents.count - reads
        let afterRead = fixture.sequence > baseline.sequence + 1
        #expect(nativeWrites == [4] && readbacks == 0)
        #expect(fixture.revokes > 0 && fixture.metadataActive.isEmpty)
        #expect(afterRead == (change == "frame" || change.hasPrefix("post")))
    }

    @Test(arguments: ["uncoordinated", "noMetadata", "wrongPurpose", "staleIntent", "restoring"])
    func shownTerminalProofRequiresALiveNormalCoordinatedContext(_ boundary: String) async throws {
        let (session, fixture, baseline, original) = try await shownTerminalPreflight()
        fixture.metadataEnabled = boundary != "noMetadata"
        let command = StageWindowCommand(intent: original.intent, group: original.group, member: original.member,
            generation: original.generation, scope: original.scope, nativeID: original.nativeID,
            action: .show, before: original.before, restoring: boundary == "restoring", restoreFrame: original.restoreFrame)
        let reads = fixture.writtenReadbackIntents.count, writes = fixture.effects.count
        var current = true
        session.intentIsCurrent = { current }
        fixture.visibilityTerminalReply = { op, c, legacy in
            guard op == 4 || op == 5 else { return legacy }
            if boundary == "staleIntent" { current = false }
            return .init(status: 0, flags: 1 | 4 | 8 | 32, intent: c.intent, nativeID: 22, frame: c.before.frame)
        }
        if boundary == "staleIntent" {
            await #expect(throws: StageSwitchError.incomplete) {
                try await session.dispatch(command, coordinatedPreflight: baseline)
            }
        } else if boundary == "uncoordinated" || boundary == "restoring" {
            try await session.dispatch(command)
        } else if boundary == "wrongPurpose" {
            try await session.withMetadataReadScope(purpose: .witness) { metadata in
                let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline, within: metadata)
                try await session.dispatch(command, prepared: prepared)
            }
        } else {
            try await session.dispatch(command, coordinatedPreflight: baseline)
        }
        let newReadbacks = fixture.writtenReadbackIntents.dropFirst(reads)
        let expectedReadbacks: [UUID] = boundary == "staleIntent" ? [] : [command.intent]
        let nativeWrites = fixture.effects.dropFirst(writes).map(\.0)
        #expect(Array(newReadbacks) == expectedReadbacks && nativeWrites == [boundary == "restoring" ? 5 : 4])
        #expect(fixture.windows[command.before.window]?.visibility == .visible && fixture.metadataActive.isEmpty)
    }

    @Test(arguments: ["frame", "nonfinite", "zeroSize", "flags", "visible", "home", "intent", "postFrame", "postMembership", "postIdentity"])
    func aPositiveHiddenTerminalProofNeverHidesAContradictionBehindReadback(_ change: String) async throws {
        let (session, fixture, baseline, source) = try await focusPreflight()
        fixture.metadataEnabled = true
        let command = StageWindowCommand(intent: UUID(), group: source.group, member: source.member,
            generation: source.generation, scope: source.scope, nativeID: source.nativeID,
            action: .hide, before: source.before, restoring: false, restoreFrame: nil)
        fixture.visibilityTerminalReply = { op, c, legacy in
            guard op == 3 else { return legacy }
            var frame = c.before.frame
            if change == "frame" { frame.x += 2 }
            if change == "nonfinite" { frame.x = Double.nan }
            if change == "zeroSize" { frame.width = 0 }
            if change == "postFrame" { fixture.windows[c.before.window]?.frame.x += 2 }
            if change == "postMembership" { fixture.windows[c.before.window]?.hiddenSpaceID = 61 }
            if change == "postIdentity", let actual = fixture.windows[c.before.window] {
                fixture.windows[c.before.window] = .init(window: actual.window, lifetime: UUID(), frame: actual.frame,
                    visibility: actual.visibility, hiddenSpaceID: actual.hiddenSpaceID)
            }
            let flags: UInt32 = 2 | 4 | 8 | 32 | (change == "flags" ? 0 : 128) | (change == "visible" ? 1 : 0)
            return .init(status: 0, flags: flags, intent: change == "intent" ? UUID() : c.intent,
                nativeID: change == "home" ? 22 : 60, frame: frame)
        }
        await #expect(throws: StageSwitchError.incomplete) {
            try await session.dispatch(command, coordinatedPreflight: baseline)
        }
        let writes = fixture.effects.map(\.0), afterRead = fixture.sequence > baseline.sequence + 1
        #expect(writes == [3] && fixture.writtenReadbackIntents.isEmpty && fixture.confirmed.isEmpty)
        #expect(fixture.revokes > 0 && fixture.metadataActive.isEmpty)
        #expect(afterRead == change.hasPrefix("post"))
    }

    @Test(arguments: ["uncoordinated", "noMetadata", "wrongPurpose", "staleIntent"])
    func hiddenTerminalProofRequiresALiveCoordinatedContext(_ boundary: String) async throws {
        let (session, fixture, baseline, source) = try await focusPreflight()
        fixture.metadataEnabled = boundary != "noMetadata"
        let command = StageWindowCommand(intent: UUID(), group: source.group, member: source.member,
            generation: source.generation, scope: source.scope, nativeID: source.nativeID,
            action: .hide, before: source.before, restoring: false, restoreFrame: nil)
        var current = true
        session.intentIsCurrent = { current }
        fixture.visibilityTerminalReply = { op, c, legacy in
            guard op == 3 else { return legacy }
            if boundary == "staleIntent" { current = false }
            return .init(status: 0, flags: 2 | 4 | 8 | 32 | 128, intent: c.intent, nativeID: 60, frame: c.before.frame)
        }
        if boundary == "staleIntent" {
            await #expect(throws: StageSwitchError.incomplete) {
                try await session.dispatch(command, coordinatedPreflight: baseline)
            }
        } else if boundary == "uncoordinated" {
            try await session.dispatch(command)
        } else if boundary == "wrongPurpose" {
            try await session.withMetadataReadScope(purpose: .witness) { metadata in
                let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline, within: metadata)
                try await session.dispatch(command, prepared: prepared)
            }
        } else {
            try await session.dispatch(command, coordinatedPreflight: baseline)
        }
        let expectedReadbacks = boundary == "staleIntent" ? [] : [command.intent]
        #expect(fixture.writtenReadbackIntents == expectedReadbacks && fixture.effects.count == 1)
        #expect(fixture.windows[command.before.window]?.visibility == .stageSpace && fixture.metadataActive.isEmpty)
    }

    @Test func anInterveningReadRevokesTheHeldPreparationBeforeAnyWindowWrite() async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let preparation = try #require(try await session.prepareWarmSelection(fixture.scope, heldPreparationCurrent: { true }))
        _ = try await session.read(fixture.scope)
        let writes = fixture.effects.count, ordinary = fixture.ordinaryCommands.count
        let reads = fixture.sequence, health = fixture.healthCalls
        await #expect(throws: StageSwitchError.interrupted) {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, preparation: preparation, current: { true })
        }
        #expect(fixture.sequence == reads && fixture.healthCalls == health)
        #expect(fixture.effects.count == writes && fixture.ordinaryCommands.count == ordinary)
        try await controller.release()
    }
    private func qualification(_ backend: StageWindowBackend, _ comparison: StageEngineComparison? = nil) -> StageEngineQualification {
        .init(backend:backend,environment:environment,evidence:UUID(),
              checks:Dictionary(uniqueKeysWithValues:StageEngineCheck.required(for:backend).map { ($0,.pass) }),comparison:comparison ?? metrics(6))
    }
    private func metrics(_ n: Double, memory: Double = 2, sample: Int = 100, inputTail: Double? = nil) -> StageEngineComparison {
        .init(protocolDigest:"same-workload",samplesPerDirection:sample,
              firstFrame:.init(p50:n,p95:n+1,p99:n+2),interactive:.init(p50:n+1,p95:n+2,p99:inputTail ?? n+3),
              settled:.init(p50:n+2,p95:n+3,p99:n+4),longestSettling:n+5,frameGapP99:n+1,droppedFramePercent:0,
              idleCPU:1,burstCPU:2,windowServerCPU:2,replaydCPU:1,memoryMB:memory,
              reference:.init(appleFirstFrameP95:55,appleInteractiveP95:75,nominalInterval:16.7,frameGapP95:5,longestGap:18,recoverySeconds:1))
    }
    @Test func productSelectsOnlySpacesAndNeverFallsBackToCorner() {
        let corner = qualification(.corner), spaces = qualification(.spaces, metrics(1))
        #expect(StageEngineQualification.choose([spaces], in: environment) == spaces)
        #expect(StageEngineQualification.choose([spaces, corner], in: environment) == spaces)
        #expect(StageEngineQualification.choose([corner, spaces], in: environment, excluding: [spaces.evidence]) == nil)
        #expect(StageEngineQualification.choose([corner, qualification(.corner)], in: environment) == nil)
        #expect(!qualification(.corner, metrics(275)).admits(environment))
        #expect(WindowVisibilityProvider.admission(for: spaces, in: environment, stage: .isolatedGroupTrial) == .unsupported)
    }

    @Test func isolatedSingleWindowProofNeverEnablesShippingAndMissingEvidenceNeverAdmitsAGroup() throws {
        let approved = qualification(.corner)
        var checks = Dictionary(uniqueKeysWithValues: WindowVisibilityProvider.corner.singleWindowChecks.map { ($0, StageEngineFinding.pass) })
        func record(_ e: StageEngineEnvironment) -> StageEngineQualification {
            .init(backend: .corner, environment: e, evidence: approved.evidence, checks: checks)
        }
        #expect(WindowVisibilityProvider.admission(for: record(environment), in: environment, stage: .isolatedGroupTrial) == .supported)
        #expect(!record(environment).admits(environment))
        for key in WindowVisibilityProvider.corner.singleWindowChecks {
            for outcome in [StageEngineFinding.unknown, .notRun, .blocked, .fail] {
                checks[key] = outcome
                #expect(WindowVisibilityProvider.admission(for: record(environment), in: environment, stage: .isolatedGroupTrial) == .unsupported)
            }
            checks[key] = .pass
        }
        for permission in StageVisibilityPermission.allCases {
            let e = StageEngineEnvironment(osBuild:environment.osBuild, engineRevision:environment.engineRevision,
                hostCDHash:environment.hostCDHash, hardware:environment.hardware, topology:environment.topology,
                windowClass:environment.windowClass, sipEnabled:true, permissions:WindowVisibilityProvider.corner.requiredPermissions.subtracting([permission]))
            #expect(WindowVisibilityProvider.admission(for: record(e), in:e, stage:.isolatedGroupTrial) == .unsupported)
        }
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(environment)) as? [String:Any])
        json.removeValue(forKey: "permissions")
        let legacy = try JSONDecoder().decode(StageEngineEnvironment.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(legacy.permissions == nil)
        #expect(WindowVisibilityProvider.admission(for: record(legacy), in:legacy, stage:.isolatedGroupTrial) == .unsupported)
    }

    private func setup(_ count: Int = 3) throws -> (URL, StageGroupStore, StageWindowEngineController, EngineFixture, [StageGroupDirectory.Group]) {
        let path = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let w=EngineFixture(), store=StageGroupStore(profile:path)
        for n in 1...count+1 {
            let id=NativeSpaceWindow(pid:n<=2 ? 10 : Int32(10+n),birth:200,number:UInt32(n)), life=UUID()
            let frame=SurfaceRect(x:Double(n)*10,y:30,width:120,height:80)
            w.windows[id] = .init(window:id,lifetime:life,frame:frame,visibility:.visible)
            if n<=count {
                try store.observe([.init(display:w.scope.display,identity:id,lifetime:life,
                    nativeSpace:w.scope.nativeSpace)])
            }
            if n==1 {w.focus=id}
        }
        // Retain the old Corner interruption/recovery cases as historical algorithm tests;
        // the default product initializer is tested separately and only selects Spaces.
        let engine=StageWindowEngineController(coordinator:try StageGroupCoordinator(store:store,profile:path), selection: { records, live, excluded in
            let legacy = records.filter { $0.backend == .corner && $0.environment == live }
            guard legacy.count == 1, let q = legacy.first, !excluded.contains(q.evidence),
                  WindowVisibilityProvider.admission(for:q, in:live, stage:.production) == .supported else { return nil }
            return q
        })
        return (path,store,engine,w,store.groups(in:w.scope))
    }
    private func bind(_ e: StageWindowEngineController, _ f: EngineFixture, _ q: StageEngineQualification) async throws {
        let ok=try await e.configure(for:environment,records:[q],exclusive:{true}) {
            StageEngineSession(owner:.init(qualification:$0,generation:f.epoch),witness:f,transport:f)
        }
        #expect(ok)
    }
    private func activate(_ group: StageGroupDirectory.Group, _ engine: StageWindowEngineController, _ f: EngineFixture) async throws {
        try await engine.activate(group.id,member:group.members[0].id,in:f.scope,consent:true,current:{true})
    }

    /// Reproduce the observed native order: HIDE/READBACK succeeds, its first
    /// whole witness succeeds, and the next read either fails during minimization
    /// or returns the changed physical state before any AXMini callback arrives.
    /// This never supplies a fake AX event.
    private func interruptSecondHidePost(_ target: NativeSpaceWindow, profile: URL,
                                        fixture: EngineFixture, session: StageEngineSession,
                                        transitionReadFails: Bool = true, afterSealing: Bool = false) throws -> InterruptedMinimizeProbe {
        let before = try #require(fixture.windows[target])
        let probe = InterruptedMinimizeProbe(before)
        session.minimizationPending = { probe.candidate }
        session.confirmedMinimization = { probe.confirmed ? probe.intent : nil }
        session.minimizationIsCurrent = { probe.confirmed && probe.current && $0 == probe.intent }
        session.minimizationCandidateIsCurrent = { probe.candidate && probe.current && $0 == probe.intent }
        session.observeMinimizationTransition = { state in
            probe.probes += 1
            #expect(probe.triggered && state.window == target && state.lifetime == before.lifetime)
            #expect(state.visibility == .visible && state.hiddenSpaceID == nil)
            #expect(fixture.sequence == probe.baselineSequence + (transitionReadFails ? 0 : 1))
            #expect(fixture.metadataActive.count == 1)
            let sealedBeforeProbe = (try? readJournal(profile).pending?.entries.last?.after) != nil
            #expect(sealedBeforeProbe == (afterSealing || fixture.continuationEnabled))
            probe.scope = fixture.metadataActive.first
            guard probe.allowCandidate else { return nil }
            probe.candidate = true; probe.onProbe?()
            return probe.intent
        }
        session.confirmMinimizationTransition = { intent in
            guard probe.current, probe.candidate, intent == probe.intent else { return false }
            #expect(fixture.minimizationReads.count == 2)
            let sealed = try? readJournal(profile).pending?.entries.allSatisfy { $0.after != nil }
            #expect(sealed == true)
            probe.confirmed = true
            return true
        }
        fixture.beforeRead = { [unowned fixture] in
            guard !probe.triggered, let pending = try? readJournal(profile).pending,
                  pending.preferred == target, let entry = pending.entries.last, entry.action == .hide,
                  entry.before.window != target, let intent = entry.intent,
                  fixture.writeIntents.contains(intent), fixture.windows[entry.before.window]?.visibility == .stageSpace else { return }
            probe.postReads += 1
            guard probe.postReads == (afterSealing && !fixture.continuationEnabled ? 3 : 2),
                  (entry.after != nil) == (afterSealing || fixture.continuationEnabled) else { return }
            probe.triggered = true; probe.baselineSequence = fixture.sequence
            fixture.windows[target]?.visibility = .minimized; fixture.focus = nil
            fixture.nextReadFails = transitionReadFails
        }
        return probe
    }

    private func idleMinimizationRevalidation(_ group: StageGroupDirectory.Group, store: StageGroupStore,
        fixture: EngineFixture, session: StageEngineSession,
        observedSingleton: Bool = false) async throws -> StageMinimizationRevalidation {
        var layouts = [UUID: SurfaceRect]()
        for member in store.groups(in: fixture.scope).flatMap(\.members) {
            let state = try #require(fixture.windows[member.windowHint])
            layouts[member.id] = try #require(StageGroupWindow.relativeFrame(state.frame, in: fixture.displayArea))
        }
        let member = try #require(group.members.first)
        try store.saveObservedActivity((group.id, member.id), in: fixture.scope,
            expected: store.directory, verifiedLayouts: layouts)
        let baseline = try await session.read(fixture.scope)
        let state = try #require(baseline.windows[member.windowHint])
        #expect(state.visibility == .visible && baseline.focus == state.window)
        let intent = observedSingleton ?
            StageWindowMinimization(event: UUID(), window: state.window, lifetime: state.lifetime, idleSibling: nil) :
            StageWindowMinimization(event: UUID(), window: state.window, lifetime: state.lifetime)
        session.minimizationPending = { true }
        session.minimizationIsCurrent = { $0 == intent }
        session.confirmedMinimization = { intent }
        fixture.windows[state.window]?.visibility = .minimized; fixture.focus = nil
        if observedSingleton {
            let originalOwner = StageFocuslessApplication(pid: state.window.pid, birth: state.window.birth)
            fixture.focuslessApplication = originalOwner; fixture.nativeFocusEndpoint = .noFocusedWindow(originalOwner)
        }
        return .init(intent: intent, baseline: baseline)
    }

    private func focusPreflight() async throws -> (StageEngineSession, EngineFixture, StageWindowSample, StageWindowCommand) {
        let fixture = EngineFixture()
        let keys = (1...2).map { NativeSpaceWindow(pid: 10, birth: 200, number: UInt32($0)) }
        for key in keys {
            fixture.windows[key] = .init(window: key, lifetime: UUID(),
                frame: .init(x: Double(key.number) * 10, y: 30, width: 120, height: 80), visibility: .visible)
        }
        fixture.focus = keys[0]
        let session = StageEngineSession(owner: .init(spacesCandidate: environment, generation: fixture.epoch, evidence: UUID()),
                                         witness: fixture, transport: fixture)
        session.intentIsCurrent = { true }
        let pre = try await session.read(fixture.scope)
        let command = StageWindowCommand(intent: UUID(), group: UUID(), member: UUID(), generation: fixture.epoch,
            scope: fixture.scope, nativeID: pre.nativeID, action: .focus, before: try #require(pre.windows[keys[1]]),
            restoring: false, restoreFrame: nil)
        return (session, fixture, pre, command)
    }

    @Test func unchangedVisibleRegistrationDoesNotRepeatWorkerReadsOnEachSelection() async throws {
        let (session, fixture, _, original) = try await focusPreflight()
        try await session.rememberVisible(original)
        #expect(fixture.readbackCommands.count == 1)
        // The caller still obtains a new complete physical sample for the next
        // click. Its different intent does not change the retained worker binding.
        let fresh = try await session.read(fixture.scope)
        let next = StageWindowCommand(intent: UUID(), group: original.group, member: original.member,
            generation: original.generation, scope: original.scope, nativeID: original.nativeID,
            action: .show, before: try #require(fresh.windows[original.before.window]), restoring: false, restoreFrame: nil)
        try await session.rememberVisible(next)
        #expect(fixture.readbackCommands.count == 1)
        #expect(fixture.sequence == fresh.sequence && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test(arguments: ["geometry", "group", "member", "newSession"])
    func changedVisibleRegistrationIsReadAgain(_ change: String) async throws {
        let (session, fixture, _, original) = try await focusPreflight()
        try await session.rememberVisible(original)
        if change == "geometry" { fixture.windows[original.before.window]?.frame.x += 12 }
        var receiver = session
        if change == "newSession" {
            receiver = StageEngineSession(owner: session.owner, witness: fixture, transport: fixture)
            receiver.intentIsCurrent = { true }
        }
        let fresh = try await receiver.read(fixture.scope)
        let next = StageWindowCommand(intent: UUID(), group: change == "group" ? UUID() : original.group,
            member: change == "member" ? UUID() : original.member,
            generation: original.generation, scope: original.scope, nativeID: original.nativeID,
            action: .show, before: try #require(fresh.windows[original.before.window]), restoring: false, restoreFrame: nil)
        try await receiver.rememberVisible(next)
        #expect(fixture.readbackCommands.count == 2)
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test(arguments: ["permission", "input", "freeze", "release", "lifetime"])
    func cachedVisibleRegistrationNeverBypassesRevocation(_ change: String) async throws {
        let (session, fixture, _, original) = try await focusPreflight()
        try await session.rememberVisible(original)
        var before = original.before
        switch change {
        case "permission": fixture.health = false
        case "input": session.intentIsCurrent = { false }
        case "freeze": session.freeze()
        case "release": session.beginRelease()
        default:
            before = .init(window: before.window, lifetime: UUID(), frame: before.frame, visibility: .visible)
            fixture.windows[before.window] = before
            _ = try await session.read(fixture.scope)
        }
        let next = StageWindowCommand(intent: UUID(), group: original.group, member: original.member,
            generation: original.generation, scope: original.scope, nativeID: original.nativeID,
            action: .show, before: before, restoring: false, restoreFrame: nil)
        await #expect(throws: StageSwitchError.ownership) { try await session.rememberVisible(next) }
        #expect(fixture.readbackCommands.count == 1 && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test func failedVisibleRegistrationCannotBeReused() async throws {
        let (session, fixture, _, command) = try await focusPreflight()
        fixture.badReadback = command.before.window.number
        await #expect(throws: StageSwitchError.incomplete) { try await session.rememberVisible(command) }
        #expect(fixture.readbackCommands.count == 1)
        fixture.badReadback = nil
        try await session.rememberVisible(command)
        #expect(fixture.readbackCommands.count == 2)
    }

    @Test func warmSwitchReusesShowRegistrationButKeepsEveryVisibilityReadback() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        try await activate(groups[0], controller, fixture)
        let initialRegistrations = fixture.readbackCommands.filter { !fixture.writeIntents.contains($0.intent) }.count
        #expect(initialRegistrations == groups.flatMap(\.members).count)
        for group in [groups[1], groups[0], groups[1]] { try await activate(group, controller, fixture) }
        let laterRegistrations = fixture.readbackCommands.filter { !fixture.writeIntents.contains($0.intent) }.count
        #expect(laterRegistrations == initialRegistrations)
        #expect(Set(fixture.writtenReadbackIntents) == fixture.writeIntents)
        try await controller.release()
    }

    @Test(arguments: ["hide", "show", "place", "focus"])
    func everyWriterRevokesSharedDirectoryBeforeNativeAdmission(_ operation: String) async throws {
        let (session, fixture, _, focus) = try await focusPreflight()
        let action: StageWindowAction
        var before = focus.before
        switch operation {
        case "hide": action = .hide
        case "show":
            action = .show
            fixture.visible[before.window] = before
            before.visibility = .stageSpace; before.hiddenSpaceID = 60
            fixture.windows[before.window] = before
        case "place": action = .place(.init(x: 100, y: 100, width: 120, height: 80))
        default: action = .focus
        }
        let command = StageWindowCommand(intent: UUID(), group: focus.group, member: focus.member,
            generation: focus.generation, scope: focus.scope, nativeID: focus.nativeID, action: action,
            before: before, restoring: false, restoreFrame: action == .show ? before.frame : nil)
        var revoked = [StageWindowCommand]()
        fixture.beforeWrite = { [unowned fixture] c in
            #expect(fixture.prepared.isEmpty && fixture.writeIntents.isEmpty && fixture.ordinaryCommands.isEmpty)
            revoked.append(c)
        }
        fixture.afterPrepare = { _ in #expect(revoked == [command]) }
        fixture.afterVisibilityWrite = { #expect(revoked == [command]) }
        try await session.dispatch(command)
        #expect(revoked == [command])
        if operation == "place" || operation == "focus" { #expect(fixture.ordinaryCommands == [command]) }
        else { #expect(fixture.writeIntents.contains(command.intent)) }
    }

    @Test(arguments: [false, true])
    func coordinatedPreflightRemovesOnlyTheDuplicateReadBeforeWorkerHealth(_ coordinated: Bool) async throws {
        let (session, fixture, pre, command) = try await focusPreflight()
        var readsAtHealth: UInt64?
        fixture.onPrimitiveHealth = { [unowned fixture] _ in readsAtHealth = fixture.sequence - pre.sequence }
        if coordinated {
            let post = try await session.dispatch(command, coordinatedPreflight: pre)
            #expect(post == nil) // Ordinary focus still needs two new coordinator reads.
        }
        else { try await session.dispatch(command) }
        #expect(readsAtHealth == (coordinated ? 0 : 1))
        #expect(fixture.sequence - pre.sequence == (coordinated ? 1 : 2))
        #expect(fixture.ordinaryEffects == [.focus] && fixture.focus == command.before.window)
        #expect(fixture.effects.isEmpty && fixture.prepared.isEmpty)
    }

    @Test(arguments: ["bystanderDuringHealth", "focusDuringHealth", "scope", "generation", "nativeID", "targetState"])
    func coordinatedPreflightCannotWriteAfterItsBaselineChanges(_ change: String) async throws {
        let (session, fixture, pre, command) = try await focusPreflight()
        let other = try #require(pre.windows.keys.first { $0 != command.before.window })
        var windows = pre.windows, healthChecks = 0
        if change == "targetState" { windows[command.before.window]?.frame.x += 10 }
        let supplied = StageWindowSample(
            scope: change == "scope" ? .init(display: pre.scope.display, nativeSpace: UUID()) : pre.scope,
            generation: change == "generation" ? UUID() : pre.generation, sequence: pre.sequence,
            workArea: pre.workArea, windows: windows, focus: pre.focus,
            nativeID: change == "nativeID" ? 23 : pre.nativeID, foreignFocusScope: pre.foreignFocusScope,
            frontToBack: pre.frontToBack)
        fixture.onPrimitiveHealth = { [unowned fixture] _ in
            healthChecks += 1
            if change == "bystanderDuringHealth" { fixture.windows[other]?.frame.x += 10 }
            if change == "focusDuringHealth" { fixture.focus = command.before.window }
        }
        await #expect(throws: StageSwitchError.interrupted) {
            try await session.dispatch(command, coordinatedPreflight: supplied)
        }
        let changedDuringHealth = change.hasSuffix("DuringHealth")
        #expect(healthChecks == (changedDuringHealth ? 1 : 0))
        #expect(fixture.sequence - pre.sequence == (changedDuringHealth ? 1 : 0))
        #expect(fixture.ordinaryEffects.isEmpty && fixture.effects.isEmpty && fixture.prepared.isEmpty)
    }

    @Test func newInputDuringCoordinatedHealthStopsBeforeAnyWindowWrite() async throws {
        let (session, fixture, pre, command) = try await focusPreflight()
        var current = true, healthChecks = 0
        session.intentIsCurrent = { current }
        fixture.onPrimitiveHealth = { _ in current = false; healthChecks += 1 }
        await #expect(throws: StageSwitchError.interrupted) {
            try await session.dispatch(command, coordinatedPreflight: pre)
        }
        #expect(healthChecks == 1 && !current && fixture.sequence == pre.sequence)
        #expect(fixture.ordinaryEffects.isEmpty && fixture.effects.isEmpty && fixture.prepared.isEmpty)
    }

    @Test func preparedSpacesDispatchReadsAfterHealthAndConsumesItsPermissionOnce() async throws {
        let (session, fixture, baseline, command) = try await focusPreflight()
        var healthSequences = [UInt64]()
        fixture.onPrimitiveHealth = { [unowned fixture] _ in healthSequences.append(fixture.sequence) }
        let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline)
        #expect(!prepared.requiresSelectionHealth)
        #expect(healthSequences == [baseline.sequence])
        #expect(prepared.sample.sequence == baseline.sequence + 1)
        #expect(fixture.ordinaryEffects.isEmpty && fixture.effects.isEmpty)
        let post = try await session.dispatch(command, prepared: prepared)
        #expect(post == nil && fixture.sequence == prepared.sample.sequence)
        #expect(healthSequences == [baseline.sequence])
        #expect(fixture.ordinaryEffects == [.focus])
        await #expect(throws: StageSwitchError.ownership) {
            try await session.dispatch(command, prepared: prepared)
        }
        #expect(fixture.ordinaryEffects == [.focus])
    }

    @Test(arguments: ["active", "unsupported", "ended"])
    func visibleFocusChecksKnownChannelTerminationWithoutAnotherHealthRead(_ change: String) async throws {
        let (session, fixture, _, _) = try await focusPreflight()
        fixture.activeChannel = change != "unsupported"
        fixture.channelEnded = change == "ended"
        let reads = fixture.sequence, health = fixture.healthCalls
        let permitted = session.hasActiveSpacesChannel
        #expect(permitted == (change == "active"))
        #expect(fixture.sequence == reads && fixture.healthCalls == health)
        #expect(fixture.ordinaryEffects.isEmpty && fixture.effects.isEmpty)
    }

    @Test func aSealedFocusKeepsItsOriginalSequenceAndConsumesOnlyOneWritePermission() async throws {
        let (session, fixture, baseline, command) = try await focusPreflight()
        try await session.prepareBackend(baseline)
        fixture.metadataEnabled = true; fixture.activeChannel = true
        fixture.focusObservationSequence = baseline.sequence
        var primitiveHealth = 0
        fixture.onPrimitiveHealth = { _ in primitiveHealth += 1 }
        let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline, openingCurrent: { true })
        #expect(prepared.reusesFocusObservation && prepared.requiresSelectionHealth)
        #expect(prepared.sample.sequence == baseline.sequence && fixture.sequence == baseline.sequence)
        #expect(fixture.focusObservations.count == 1 && primitiveHealth == 0 && fixture.metadataActive.isEmpty)
        let post = try await session.dispatch(command, prepared: prepared)
        #expect(post == nil && fixture.sequence == baseline.sequence)
        #expect(fixture.expectedFocuses[command.intent] == baseline.focus && fixture.ordinaryEffects == [.focus])
        await #expect(throws: StageSwitchError.ownership) { try await session.dispatch(command, prepared: prepared) }
        #expect(fixture.ordinaryEffects == [.focus])
    }

    @Test(arguments: ["unoffered", "consumed", "scope", "unsupported"])
    func anUnavailableFocusObservationFallsBackToFreshHealthAndPhysicalRead(_ change: String) async throws {
        let (session, fixture, baseline, command) = try await focusPreflight()
        try await session.prepareBackend(baseline)
        fixture.metadataEnabled = true; fixture.activeChannel = change != "unsupported"
        if change == "scope" || change == "consumed" { fixture.focusObservationSequence = baseline.sequence }
        if change == "scope" {
            fixture.onFocusObservation = { [unowned fixture] in fixture.endMetadataReadScope($0) }
        }
        if change == "consumed" {
            _ = try await session.prepareCoordinatedDispatch(command, after: baseline, openingCurrent: { true })
        }
        var primitiveHealth = 0
        fixture.onPrimitiveHealth = { _ in primitiveHealth += 1 }
        let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline, openingCurrent: { true })
        #expect(!prepared.reusesFocusObservation && !prepared.requiresSelectionHealth)
        #expect(prepared.sample.sequence == baseline.sequence + 1 && primitiveHealth == 1)
        #expect(fixture.ordinaryEffects.isEmpty && fixture.metadataActive.isEmpty)
    }

    @Test(arguments: ["sameAppWindow", "reusedPID", "noFocus", "newIntent", "laterRead", "workerBefore", "workerAfter", "oldInput"])
    func aSealedFocusCannotWriteAfterItsOriginalFocusInputOrChannelChanges(_ change: String) async throws {
        let (session, fixture, baseline, command) = try await focusPreflight()
        try await session.prepareBackend(baseline)
        fixture.metadataEnabled = true; fixture.activeChannel = true
        fixture.focusObservationSequence = baseline.sequence
        if change == "workerBefore" { fixture.channelEnded = true }
        if change == "oldInput" {
            var input = WindowSelectionInput.counters(); input[0] &+= 1
            fixture.focusObservationInput = input
        }
        if change == "workerBefore" || change == "oldInput" {
            await #expect(throws: StageSwitchError.self) {
                try await session.prepareCoordinatedDispatch(command, after: baseline, openingCurrent: { true })
            }
        } else {
            let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline, openingCurrent: { true })
            #expect(prepared.reusesFocusObservation)
            switch change {
            case "sameAppWindow": fixture.focus = command.before.window
            case "reusedPID":
                let original = try #require(baseline.focus)
                fixture.focus = .init(pid: original.pid, birth: original.birth + 1, number: original.number)
            case "noFocus": fixture.focus = nil
            case "newIntent": session.intentIsCurrent = { false }
            case "laterRead": _ = try await session.read(fixture.scope)
            default: fixture.channelEnded = true
            }
            await #expect(throws: StageSwitchError.self) { try await session.dispatch(command, prepared: prepared) }
        }
        #expect(fixture.ordinaryEffects.isEmpty && fixture.effects.isEmpty && fixture.metadataActive.isEmpty)
    }

    private func visibilityPreflight(show: Bool) async throws
        -> (StageEngineSession, EngineFixture, StageWindowSample, StageWindowCommand) {
        let (session, fixture, _, original) = try await focusPreflight()
        var before = original.before
        if show {
            fixture.visible[before.window] = before
            before.visibility = .stageSpace; before.hiddenSpaceID = 60
            fixture.windows[before.window] = before
        }
        let baseline = try await session.read(fixture.scope)
        try await session.prepareBackend(baseline)
        fixture.metadataEnabled = true; fixture.activeChannel = true
        let command = StageWindowCommand(intent: UUID(), group: original.group, member: original.member,
            generation: original.generation, scope: original.scope, nativeID: baseline.nativeID,
            action: show ? .show : .hide, before: before, restoring: false, restoreFrame: show ? before.frame : nil)
        return (session, fixture, baseline, command)
    }

    @Test(arguments: [false, true])
    func anAdjacentVisibilityDirectoryKeepsTheOriginalSequenceAndFreshNativePost(_ show: Bool) async throws {
        let (session, fixture, baseline, command) = try await visibilityPreflight(show: show)
        try await session.withMetadataReadScope(purpose: show ? .show : .hide) { metadata in
            let metadata = try #require(metadata)
            fixture.visibilityObservationSequence = baseline.sequence
            let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline,
                within: metadata, openingCurrent: { true })
            #expect(prepared.reusesVisibilityDirectory && prepared.requiresSelectionHealth)
            #expect(prepared.sample.sequence == baseline.sequence && fixture.sequence == baseline.sequence)
            let post = try await session.dispatch(command, prepared: prepared)
            let actual = try #require(post)
            #expect(actual.sequence > baseline.sequence && fixture.visibilityRevalidations.count == 1)
            #expect(actual.windows[command.before.window]?.visibility == (show ? .visible : .stageSpace))
            await #expect(throws: StageSwitchError.ownership) { try await session.dispatch(command, prepared: prepared) }
        }
        let writes = fixture.effects.map { $0.0 }
        #expect(writes == [show ? 4 : 3] && fixture.metadataActive.isEmpty)
    }

    @Test(arguments: ["unoffered", "consumed", "unsupported"], [false, true])
    func anUnavailableVisibilityDirectoryUsesTheOriginalFullPreflight(_ change: String, _ show: Bool) async throws {
        let (session, fixture, baseline, command) = try await visibilityPreflight(show: show)
        fixture.activeChannel = change != "unsupported"
        try await session.withMetadataReadScope(purpose: show ? .show : .hide) { metadata in
            let metadata = try #require(metadata)
            if change == "consumed" {
                fixture.visibilityObservationSequence = baseline.sequence
                _ = try await session.prepareCoordinatedDispatch(command, after: baseline,
                    within: metadata, openingCurrent: { true })
            }
            let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline,
                within: metadata, openingCurrent: { true })
            #expect(!prepared.reusesVisibilityDirectory && prepared.sample.sequence > baseline.sequence)
            #expect(fixture.effects.isEmpty)
        }
    }

    @Test(arguments: ["otherFrame", "focus", "newInput", "scope", "worker", "oldInput"], [false, true])
    func revalidatingAVisibilityDirectoryCannotHideChangedOriginalEvidence(_ change: String, _ show: Bool) async throws {
        let (session, fixture, baseline, command) = try await visibilityPreflight(show: show)
        let other = try #require(baseline.windows.keys.first { $0 != command.before.window })
        try await session.withMetadataReadScope(purpose: show ? .show : .hide) { metadata in
            let metadata = try #require(metadata)
            fixture.visibilityObservationSequence = baseline.sequence
            fixture.onVisibilityRevalidation = { scope in
                await Task.yield()
                switch change {
                case "otherFrame": fixture.windows[other]?.frame.x += 10
                case "focus": fixture.focus = command.before.window
                case "newInput": session.intentIsCurrent = { false }
                case "scope": fixture.endMetadataReadScope(scope)
                case "worker": fixture.channelEnded = true
                default:
                    var input = WindowSelectionInput.counters(); input[0] &+= 1
                    fixture.visibilityObservationInput = input
                }
            }
            await #expect(throws: StageSwitchError.interrupted) {
                try await session.prepareCoordinatedDispatch(command, after: baseline,
                    within: metadata, openingCurrent: { true })
            }
            #expect(fixture.sequence == baseline.sequence && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
        }
    }

    @Test(arguments: ["warm", "cold", "coldFallback", "coldDesktop", "coldUnknownFocus", "coldEmptyApplication"])
    func aSelectionContinuationKeepsTargetReceiptsSeparateFromItsFinalWholeWindowRead(_ opening: String) async throws {
        let cold = opening != "warm"
        let continuing = opening == "warm" || opening == "cold" || opening == "coldDesktop"
        let (profile, store, _, fixture, groups) = try setup(cold ? 3 : 2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        let original = fixture.windows
        if !cold { try await activate(groups[0], controller, fixture) }
        let session = try #require(controller.session)
        fixture.activeChannel = true; fixture.continuationEnabled = opening != "coldFallback"
        if opening == "coldDesktop" || opening == "coldUnknownFocus" || opening == "coldEmptyApplication" {
            fixture.focus = nil
            if opening == "coldDesktop" { fixture.nativeFocusEndpoint = .finderDesktop(pid: 77, birth: 770) }
            if opening == "coldEmptyApplication" { fixture.nativeFocusEndpoint = .noFocusedWindow(.init(pid: 77, birth: 770)) }
            fixture.afterOrdinaryWrite = { command in
                if command.action == .focus { fixture.nativeFocusEndpoint = .window(command.before.window) }
            }
        }
        session.armFinalMinimizationRead = { _, metadata in
            .init(current: { fixture.metadataActive.contains(metadata) }, begin: { nil }, end: {})
        }
        let startingSequence = fixture.sequence, startingWrites = fixture.effects.count
        let startingOrdinaryWrites = fixture.ordinaryCommands.count, startingHealth = fixture.healthCalls
        let preparedSequence = startingSequence + (cold ? 2 : 1)
        var durableBeforeWrites = 0, wholeReadsAfterWrites = [UInt64](), finalHealthReads = 0
        func hasWritten() -> Bool {
            fixture.effects.count > startingWrites || fixture.ordinaryCommands.count > startingOrdinaryWrites
        }
        fixture.beforeWrite = { command in
            let pending = try? readJournal(profile).pending?.entries.last
            #expect(pending?.intent == command.intent && pending?.after == nil)
            if durableBeforeWrites == 0, cold {
                // Every original is registered before even the first focus write.
                for member in groups.flatMap(\.members) {
                    #expect(fixture.observationsBeforeFirstWrite.filter { $0 == member.windowHint }.count == 1)
                }
            }
            if continuing { #expect(fixture.sequence == preparedSequence) }
            durableBeforeWrites += 1
        }
        fixture.beforeRead = {
            if hasWritten() { wholeReadsAfterWrites.append(fixture.sequence + 1) }
        }
        fixture.beforeHealth = { if hasWritten() { finalHealthReads = wholeReadsAfterWrites.count } }
        try await activate(groups[1], controller, fixture)
        let reads = fixture.primitiveObservations
        if continuing {
            #expect(reads.map(\.0) == (cold ? [.hide, .hide, .hide, .hide] : [.show, .show, .hide, .hide]))
            #expect(reads.map(\.1) == [false, true, false, true])
            #expect(fixture.focusPreflightObservations.count == 1)
            #expect(fixture.focusPreflightObservations.first?.id.number == groups[1].members[0].windowHint.number)
            #expect(fixture.focusTerminalObservations.count == 1)
            #expect(fixture.focusTerminalObservations.first?.focus == groups[1].members[0].windowHint)
            #expect(Set(reads.map(\.2)) == [preparedSequence])
            #expect(wholeReadsAfterWrites == [preparedSequence + 1])
            #expect(fixture.consumedContinuationReads.map(\.sequence) == [preparedSequence + 1])
            #expect(fixture.consumedContinuationReads.last?.windows == fixture.windows)
            #expect(fixture.sequence == preparedSequence + 1 && finalHealthReads == 1)
            #expect(fixture.healthCalls == startingHealth + 2)
        } else {
            // Refusing a continuation still uses complete reads and completes
            // the same selection through the existing ordinary path.
            #expect(reads.isEmpty && wholeReadsAfterWrites.count > 2)
            #expect(finalHealthReads == wholeReadsAfterWrites.count)
        }
        #expect(durableBeforeWrites == 3)
        #expect(Array(fixture.effects.dropFirst(startingWrites)).map(\.0) == (cold ? [3, 3] : [4, 3]))
        #expect(try readJournal(profile).pending == nil && store.activeGroup(in: fixture.scope) == groups[1].id)
        #expect(fixture.focus == groups[1].members[0].windowHint && fixture.continuationToken == nil)
        fixture.beforeWrite = nil; fixture.beforeRead = nil; fixture.beforeHealth = nil; fixture.afterOrdinaryWrite = nil
        try await controller.release()
        #expect(fixture.windows == original)
    }

    @Test(arguments: [("targetBeforeHide", false), ("targetAfterShow", false), ("targetAfterFocus", false),
                      ("targetBeforeFocus", false), ("focusBeforeFocus", false), ("inputBeforeFocus", false),
                      ("finalBystander", false), ("finalFocus", false), ("unknownHide", false),
                      ("targetBeforeHide", true), ("finalFocus", true), ("inputBeforeHide", true)])
    func aContinuationCannotCommitOrWriteThroughChangedPhysicalEvidence(_ scenario: (String, Bool)) async throws {
        let (change, cold) = scenario
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        if !cold { try await activate(groups[0], controller, fixture) }
        fixture.activeChannel = true; fixture.continuationEnabled = true
        let startingWrites = fixture.effects.count, startingOrdinaryWrites = fixture.ordinaryCommands.count
        var changed = false, current = true, finalReads = 0
        fixture.beforeWrite = { command in
            guard !changed, command.action == .focus else { return }
            switch change {
            case "targetBeforeFocus": fixture.windows[command.before.window]?.frame.x += 9
            case "focusBeforeFocus": fixture.focus = nil
            case "inputBeforeFocus": current = false
            default: return
            }
            changed = true
        }
        fixture.onPrimitiveObservation = { command, settling in
            if !changed, change == "unknownHide", command.action == .hide, !settling {
                fixture.unknownHide = command.before.window.number; changed = true
            } else if !changed, change == "inputBeforeHide", command.action == .hide, !settling {
                current = false; changed = true
            } else if !changed, (change == "targetBeforeHide" && command.action == .hide && !settling) ||
                (change == "targetAfterShow" && command.action == .show && settling) ||
                (change == "targetAfterFocus" && command.action == .focus && settling) {
                fixture.windows[command.before.window]?.frame.x += 9; changed = true
            }
        }
        fixture.beforeRead = {
            guard fixture.effects.count > startingWrites, fixture.continuationToken == nil else { return }
            finalReads += 1
            if !changed, change == "finalBystander", finalReads == 1 {
                fixture.windows[groups[0].members[0].windowHint]?.frame.x += 9; changed = true
            }
            if !changed, change == "finalFocus", finalReads == 1 { fixture.focus = nil; changed = true }
        }
        await #expect(throws: StageSwitchError.self) {
            try await controller.activate(groups[1].id, member: nil, in: fixture.scope, consent: true,
                preparation: nil, current: { current }, inputChanged: { !current })
        }
        #expect(changed && store.activeGroup(in: fixture.scope) != groups[1].id)
        #expect(try readJournal(profile).pending != nil && controller.holdsWindowDispatch)
        if change == "unknownHide" {
            let pending = try #require(readJournal(profile).pending)
            #expect(pending.entries.last?.action == .hide && pending.entries.last?.after == nil)
            #expect(!pending.verifiedDirectoryCommit && controller.coordinator.requiresRecovery)
            #expect(fixture.windows[groups[0].members[0].windowHint]?.visibility == .stageSpace)
        }
        if change == "targetBeforeHide" || change == "targetAfterShow" || change == "targetAfterFocus" || change == "inputBeforeHide" {
            #expect(Array(fixture.effects.dropFirst(startingWrites)).map(\.0) == (cold ? [] : [4]))
        }
        if ["targetBeforeFocus", "focusBeforeFocus", "inputBeforeFocus"].contains(change) {
            let pending = try #require(readJournal(profile).pending)
            #expect(pending.entries.last?.action == .focus && pending.entries.last?.after == nil)
            #expect(fixture.ordinaryCommands.count == startingOrdinaryWrites && fixture.focusTerminalObservations.isEmpty)
            #expect(Array(fixture.effects.dropFirst(startingWrites)).map(\.0) == [4])
            #expect(!fixture.primitiveObservations.contains { $0.0 == .focus })
        }
        #expect(fixture.continuationToken == nil)
        fixture.onPrimitiveObservation = nil; fixture.beforeRead = nil; fixture.beforeWrite = nil
        if cold {
            // An interrupted first transaction still returns through the real
            // retained owner. It neither retries selection nor replays focus.
            let focus = fixture.focus, ordinaryWrites = fixture.ordinaryCommands.count
            let observedFrames = fixture.windows.mapValues(\.frame)
            fixture.systemClose = true
            try await controller.handoffToSystem()
            #expect(fixture.windows.values.allSatisfy { $0.visibility == .visible && $0.hiddenSpaceID == nil })
            #expect(fixture.windows.mapValues(\.frame) == observedFrames && fixture.focus == focus)
            #expect(fixture.ordinaryCommands.count == ordinaryWrites && !controller.holdsWindowDispatch)
            #expect(try readJournal(profile).pending == nil)
        }
    }

    @Test(arguments: ["showPost", "focusPost", "finalHealth"])
    func aNewChoiceSettlesTheRealContinuationPrefixBeforeRetiringIt(_ boundary: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        fixture.activeChannel = true; fixture.continuationEnabled = true
        let session = try #require(controller.session)
        session.armFinalMinimizationRead = { _, metadata in
            .init(current: { fixture.metadataActive.contains(metadata) }, begin: { nil }, end: {})
        }
        let startingWrites = fixture.effects.count, startingFocuses = fixture.ordinaryCommands.count
        var queued = false, settled = [UInt64](), wholePosts = 0, postsAtNewChoice: Int?
        fixture.onPrimitiveObservation = { command, settling in
            if boundary != "finalHealth", settling,
               command.action == (boundary == "showPost" ? .show : .focus) { queued = true }
        }
        fixture.beforeRead = {
            if fixture.effects.count > startingWrites, fixture.continuationToken == nil { wholePosts += 1 }
            if queued { settled.append(fixture.sequence + 1) }
        }
        fixture.beforeHealth = {
            guard boundary == "finalHealth", !queued, wholePosts > 0 else { return }
            postsAtNewChoice = wholePosts; queued = true
            #expect(wholePosts == 1 && fixture.metadataActive.count == 1)
            let pending = try? readJournal(profile).pending
            #expect(pending?.entries.allSatisfy { $0.after != nil } == true)
            #expect(pending?.verifiedDirectoryCommit == false && store.activeGroup(in: fixture.scope) != groups[1].id)
        }
        await #expect(throws: StageSwitchError.superseded) {
            try await controller.activate(groups[1].id, member: nil, in: fixture.scope, consent: true,
                current: { !queued }, newerChoice: { queued })
        }
        #expect(queued && settled.count >= 2 && Set(settled).count == settled.count)
        #expect(Array(fixture.effects.dropFirst(startingWrites)).map(\.0) == (boundary == "finalHealth" ? [4, 3] : [4]))
        #expect(fixture.ordinaryCommands.count - startingFocuses == (boundary == "showPost" ? 0 : 1))
        if boundary == "finalHealth" {
            // One ordinary completion read cannot borrow the old pair's early
            // supersede path. The interrupted prefix is independently reread.
            #expect(postsAtNewChoice == 1 && settled.count == 2 && wholePosts == 3)
        }
        #expect(try readJournal(profile).pending == nil && store.activeGroup(in: fixture.scope) == nil)
        #expect(fixture.continuationToken == nil && !controller.coordinator.requiresRecovery)
        fixture.onPrimitiveObservation = nil; fixture.beforeRead = nil; fixture.beforeHealth = nil
        try await activate(groups[2], controller, fixture)
        try await controller.release()
    }

    @Test(arguments: [false, true], [false, true])
    func aWarmSwitchSealsIntermediateStepsOnceAndKeepsItsFinalPhysicalPairAndHealth(
        _ outgoingPair: Bool, _ revalidateDirectory: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(outgoingPair ? 3 : 2)
        defer { try? FileManager.default.removeItem(at: profile) }
        if outgoingPair {
            let first = try #require(fixture.windows[groups[0].members[0].windowHint])
            let second = try #require(fixture.windows[groups[1].members[0].windowHint])
            try store.join(.init(display: fixture.scope.display, identity: second.window, lifetime: second.lifetime,
                                 nativeSpace: fixture.scope.nativeSpace),
                           to: .init(display: fixture.scope.display, identity: first.window, lifetime: first.lifetime,
                                     nativeSpace: fixture.scope.nativeSpace))
        }
        let currentGroups = store.groups(in: fixture.scope)
        let outgoing = try #require(currentGroups.first { $0.members.contains { $0.windowHint == groups[0].members[0].windowHint } })
        let incoming = try #require(groups.last)
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(outgoing, controller, fixture)
        fixture.activeChannel = true
        let target = incoming.members[0].windowHint, priorFocus = fixture.focus
        let initialHealth = fixture.healthCalls
        fixture.visibilityDirectoryEnabled = revalidateDirectory
        var primitiveHealth = 0, sealedShow = false, wroteFocus = false, postReadSequences = [UInt64]()
        var warmPosts = [(action: StageWindowAction, window: NativeSpaceWindow, sequence: UInt64)]()
        fixture.onPrimitiveHealth = { _ in primitiveHealth += 1 }
        fixture.beforeMetadataEnd = { [unowned fixture] metadata in
            guard metadata.purpose == .show else { return }
            let entry = try? readJournal(profile).pending?.entries.last
            sealedShow = entry?.action == .show && entry?.after != nil
            fixture.focusObservationSequence = fixture.sequence
            fixture.focusObservationInput = WindowSelectionInput.counters()
        }
        fixture.beforeOrdinaryWrite = { [unowned fixture] command in
            guard command.action == .focus, command.before.window == target else { return }
            wroteFocus = true
            let entry = try readJournal(profile).pending?.entries.last
            let originalObservation = fixture.focusObservations.last
            let originalSequence = originalObservation?.sequence == fixture.sequence
            let originalFocus = fixture.expectedFocuses[command.intent] == priorFocus
            let pendingWrite = entry?.intent == command.intent && entry?.after == nil
            #expect(sealedShow && originalSequence && originalFocus && pendingWrite && fixture.metadataActive.isEmpty)
        }
        fixture.beforeRead = { [unowned fixture] in
            guard let entry = try? readJournal(profile).pending?.entries.last,
                  entry.after == nil, let intent = entry.intent,
                  fixture.writtenReadbackIntents.contains(intent) ||
                    fixture.ordinaryCommands.contains(where: { $0.intent == intent }) else { return }
            warmPosts.append((entry.action, entry.before.window, fixture.sequence))
            if wroteFocus, entry.action == .focus { postReadSequences.append(fixture.sequence) }
        }
        try await activate(incoming, controller, fixture)
        let originalSequence = try #require(fixture.focusObservations.first?.sequence)
        let selected = store.activeGroup(in: fixture.scope) == incoming.id
        let committed = try readJournal(profile).pending == nil
        #expect(wroteFocus && selected && committed && fixture.focusObservations.count == 1)
        let directoryRevalidations = fixture.visibilityRevalidations.count
        let revalidatedFocuses = fixture.visibilityRevalidations.map(\.focus)
        let expectedFocuses: [NativeSpaceWindow?] = revalidateDirectory ? [priorFocus, target] : []
        let revalidatedTargetStates = fixture.visibilityRevalidations.compactMap { $0.windows[target]?.visibility }
        let expectedTargetStates: [StageWindowState.Visibility] = revalidateDirectory ? [.stageSpace, .visible] : []
        #expect(directoryRevalidations == (revalidateDirectory ? 2 : 0))
        #expect(revalidatedFocuses == expectedFocuses && revalidatedTargetStates == expectedTargetStates)
        let actions = warmPosts.map { $0.action }, hides = warmPosts.filter { $0.action == .hide }
        let expectedActions: [StageWindowAction] = outgoingPair ? [.show, .focus, .hide, .hide, .hide] : [.show, .focus, .hide, .hide]
        let finalHide = Array(hides.suffix(2))
        let distinctFinalPair = finalHide.count == 2 && finalHide[1].sequence > finalHide[0].sequence &&
            finalHide[0].window == finalHide[1].window
        #expect(postReadSequences == [originalSequence])
        #expect(actions == expectedActions && distinctFinalPair)
        let allNativeWritesReadBack = Set(fixture.writtenReadbackIntents) == fixture.writeIntents
        #expect(allNativeWritesReadBack && fixture.ordinaryEffects == [.focus]) // No unnecessary tail FOCUS.
        #expect(primitiveHealth == 0 && fixture.healthCalls == initialHealth + 2 && fixture.metadataActive.isEmpty)
        fixture.beforeMetadataEnd = nil; fixture.beforeOrdinaryWrite = nil; fixture.beforeRead = nil
        fixture.onPrimitiveHealth = nil
        try await controller.release()
    }

    @Test(arguments: ["firstPost", "sealedPrefix"])
    func aNewChoiceAroundTheFirstIntermediatePostStillNeedsFreshPrefixSettlement(_ moment: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        fixture.activeChannel = true
        let session = try #require(controller.session), nativeWrites = fixture.effects.count
        var queued = false, signaled = false, showReads = [UInt64](), afterSignal = [UInt64]()
        func isShownPost() -> Bool {
            guard let entry = try? readJournal(profile).pending?.entries.last,
                  entry.action == .show, entry.after == nil, let intent = entry.intent else { return false }
            return fixture.writtenReadbackIntents.contains(intent)
        }
        fixture.beforeRead = { [unowned fixture] in
            if isShownPost() { showReads.append(fixture.sequence + 1) }
            if queued { afterSignal.append(fixture.sequence + 1) }
        }
        fixture.duringRead = {
            guard moment == "firstPost", !signaled, isShownPost() else { return }
            // The actual first observation completes, but its old selection
            // is already superseded before deciding whether it may continue.
            signaled = true; queued = true
        }
        fixture.beforeMetadataEnd = { metadata in
            guard moment == "sealedPrefix", !signaled, metadata.purpose == .show else { return }
            let entry = try? readJournal(profile).pending?.entries.last
            guard entry?.action == .show, entry?.after != nil else { return }
            signaled = true; queued = true
        }
        await #expect(throws: StageSwitchError.superseded) {
            try await controller.activate(groups[1].id, member: nil, in: fixture.scope, consent: true,
                                          current: { !queued }, newerChoice: { queued })
        }
        let journal = try readJournal(profile), expectedPosts = moment == "firstPost" ? 2 : 1
        let finalReads = Array(afterSignal.suffix(2)), distinct = Set(finalReads).count
        let writes = Array(fixture.effects.dropFirst(nativeWrites)).map { $0.0 }
        #expect(signaled && showReads.count == expectedPosts && writes == [4])
        #expect(finalReads.count == 2 && distinct == 2 && (finalReads.first ?? 0) > (showReads.last ?? .max))
        #expect(journal.pending == nil && journal.owned.count == 1 && !controller.coordinator.requiresRecovery)
        #expect(controller.session === session && fixture.revokes == 0 && fixture.ordinaryEffects.isEmpty)
        #expect(store.activeGroup(in: fixture.scope) == nil && fixture.metadataActive.isEmpty)
        fixture.beforeRead = nil; fixture.duringRead = nil; fixture.beforeMetadataEnd = nil
        queued = false
        try await activate(groups[2], controller, fixture)
        let selected = store.activeGroup(in: fixture.scope) == groups[2].id
        #expect(selected && fixture.focus == groups[2].members[0].windowHint)
        try await controller.release()
    }

    @Test(arguments: [false, true])
    func normalVisibilityUsesWholeWorkerHealthAtBothSelectionBoundaries(_ scoped: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = scoped
        let original = fixture.windows
        var healthAfterWrites = [Int](), primitiveHealth = [StageWindowAction]()
        fixture.beforeHealth = { healthAfterWrites.append(fixture.effects.count) }
        fixture.onPrimitiveHealth = { primitiveHealth.append($0.action) }
        try await activate(groups[0], controller, fixture)
        #expect(healthAfterWrites == [0, 2])
        #expect(primitiveHealth == (scoped ? [] : [.hide, .hide]))
        primitiveHealth.removeAll()
        try await activate(groups[1], controller, fixture)
        #expect(healthAfterWrites == [0, 2, 2, 4])
        #expect(primitiveHealth == (scoped ? [.focus] : [.show, .focus, .hide]))
        #expect(fixture.effects.map(\.0) == [3, 3, 4, 3])
        #expect(Set(fixture.writtenReadbackIntents) == fixture.writeIntents)
        #expect(store.activeGroup(in: fixture.scope) == groups[1].id && fixture.metadataActive.isEmpty)
        fixture.beforeHealth = nil; fixture.onPrimitiveHealth = nil
        try await controller.release()
        #expect(fixture.windows == original)
    }

    @Test(arguments: ["noBackend", "noMetadata", "noProof", "falseProof", "wrongPurpose", "focus", "place", "minimized", "minimizationPending"])
    func unscopedAndSpecializedPrimitivesKeepTheirOwnFullHealth(_ boundary: String) async throws {
        let (session, fixture, initial, focus) = try await focusPreflight()
        if boundary != "noBackend" { try await session.prepareBackend(initial) }
        fixture.metadataEnabled = boundary != "noMetadata"
        if boundary == "minimized" { fixture.windows[focus.before.window]?.visibility = .minimized }
        if boundary == "minimizationPending" { session.minimizationPending = { true } }
        let baseline = try await session.read(fixture.scope)
        let action: StageWindowAction = boundary == "focus" ? .focus :
            (boundary == "place" ? .place(focus.before.frame) : .hide)
        let command = StageWindowCommand(intent: UUID(), group: focus.group, member: focus.member,
            generation: focus.generation, scope: focus.scope, nativeID: focus.nativeID, action: action,
            before: try #require(baseline.windows[focus.before.window]), restoring: false, restoreFrame: nil)
        var checks = 0
        fixture.onPrimitiveHealth = { _ in checks += 1 }
        let current: (@MainActor () -> Bool)? = boundary == "noProof" ? nil : { @MainActor in boundary != "falseProof" }
        try await session.withMetadataReadScope(purpose: boundary == "wrongPurpose" ? .witness : .hide) { metadata in
            let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline,
                within: metadata, openingCurrent: current)
            #expect(!prepared.requiresSelectionHealth && prepared.sample.sequence > baseline.sequence)
        }
        #expect(checks == 1 && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty && fixture.metadataActive.isEmpty)
    }

    @Test(arguments: [false, true])
    func showingTheLastHiddenOriginalStillRequiresFinalWorkerHealth(_ failed: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(1)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        let target = groups[0].members[0].windowHint
        fixture.windows[target]?.visibility = .minimized
        fixture.focus = try #require(fixture.windows.keys.first { $0 != target })
        try await controller.retireMinimized(target, in: fixture.scope, current: { true })
        #expect(try readJournal(profile).owned.count == 1)
        let healthBefore = fixture.healthCalls
        fixture.afterVisibilityWrite = {
            if fixture.effects.last?.0 == 4 && failed { fixture.workerHealthy = false }
        }
        if failed {
            await #expect(throws: StageSwitchError.self) { try await activate(groups[0], controller, fixture) }
            #expect(store.activeGroup(in: fixture.scope) == nil)
            #expect(try readJournal(profile).pending != nil)
        } else {
            try await activate(groups[0], controller, fixture)
            #expect(store.activeGroup(in: fixture.scope) == groups[0].id)
            #expect(try readJournal(profile).pending == nil)
        }
        #expect(fixture.healthCalls == healthBefore + 2)
        #expect(try readJournal(profile).owned.isEmpty)
        #expect(fixture.windows[target]?.visibility == .visible && fixture.metadataActive.isEmpty)
        fixture.afterVisibilityWrite = nil
        if !failed { try await controller.release() }
    }

    @Test(arguments: ["bystander", "focus", "lifetime", "roster", "input"])
    func preparedSpacesDispatchRejectsChangesDuringWorkerHealth(_ change: String) async throws {
        let (session, fixture, baseline, command) = try await focusPreflight()
        let other = try #require(baseline.windows.keys.first { $0 != command.before.window })
        var current = true
        session.intentIsCurrent = { current }
        fixture.onPrimitiveHealth = { [unowned fixture] _ in
            switch change {
            case "bystander": fixture.windows[other]?.frame.x += 10
            case "focus": fixture.focus = command.before.window
            case "lifetime":
                if let previous = fixture.windows[other] {
                    fixture.windows[other] = .init(window: other, lifetime: UUID(), frame: previous.frame, visibility: .visible)
                }
            case "roster": fixture.windows.removeValue(forKey: other)
            default: current = false
            }
        }
        await #expect(throws: StageSwitchError.interrupted) {
            try await session.prepareCoordinatedDispatch(command, after: baseline)
        }
        #expect(fixture.ordinaryEffects.isEmpty && fixture.effects.isEmpty && fixture.prepared.isEmpty)
        #expect(fixture.sequence == baseline.sequence + (change == "input" ? 0 : 1))
    }

    @Test(arguments: ["other-command", "other-session", "later-read", "freeze", "release", "input"])
    func preparedSpacesDispatchCannotOutliveItsCommandAndSession(_ change: String) async throws {
        let (session, fixture, baseline, command) = try await focusPreflight()
        let prepared = try await session.prepareCoordinatedDispatch(command, after: baseline)
        var receiver = session, submitted = command
        switch change {
        case "other-command":
            submitted = .init(intent: UUID(), group: command.group, member: command.member, generation: command.generation,
                scope: command.scope, nativeID: command.nativeID, action: command.action, before: command.before,
                restoring: command.restoring, restoreFrame: command.restoreFrame)
        case "other-session":
            receiver = StageEngineSession(owner: session.owner, witness: fixture, transport: fixture)
            receiver.intentIsCurrent = { true }
        case "later-read": _ = try await session.read(fixture.scope)
        case "freeze": session.freeze()
        case "release": session.beginRelease()
        default: session.intentIsCurrent = { false }
        }
        await #expect(throws: StageSwitchError.self) {
            try await receiver.dispatch(submitted, prepared: prepared)
        }
        #expect(fixture.ordinaryEffects.isEmpty && fixture.effects.isEmpty && fixture.prepared.isEmpty)
    }

    @Test func spacesCoordinatorHandsItsCompletePreflightToTheSameSession() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        var firstPrimitiveReadCount: UInt64?
        fixture.onPrimitiveHealth = { [unowned fixture] command in
            if firstPrimitiveReadCount == nil {
                #expect(command.action == .focus)
                firstPrimitiveReadCount = fixture.sequence
            }
        }
        try await activate(groups[1], controller, fixture)
        // Initial enrollment and post-launch read. Health now precedes the one
        // complete coordinator preflight instead of separating two identical reads.
        #expect(firstPrimitiveReadCount == 2)
        #expect(store.activeGroup(in: fixture.scope) == groups[1].id)
        try await controller.release()
    }

    private func spacesController(_ profile: URL, _ store: StageGroupStore, _ fixture: EngineFixture) async throws -> StageWindowEngineController {
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        return controller
    }

    @Test func aColdOpeningSealOnlyObservesTheUnownedControllerAndJournal() async throws {
        let (profile, _, controller, fixture, _) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let coordinatorCurrent = try #require(controller.coordinator.coldOpeningCurrent())
        let current = try #require(controller.coldOpeningCurrent())
        #expect(current() && coordinatorCurrent() && !controller.holdsWindowDispatch)
        await Task.yield()
        #expect(current() && coordinatorCurrent() && controller.session == nil)
        #expect(!FileManager.default.fileExists(atPath: profile.appendingPathComponent("stage-visibility-v1.json").path))
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty && fixture.sequence == 0)
    }

    @Test(arguments: ["controller", "coordinator"])
    func invalidationCannotReviveAnEarlierColdOpeningSeal(_ boundary: String) throws {
        let (profile, _, controller, _, _) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let current = try #require(controller.coldOpeningCurrent())
        #expect(current())
        if boundary == "controller" { controller.invalidate() }
        else { controller.coordinator.invalidate() }
        #expect(!current() && !controller.holdsWindowDispatch)
        let replacement = try #require(controller.coldOpeningCurrent())
        #expect(replacement() && !current())
    }

    @Test func aConfiguredSessionBlocksColdReadsBeforeItOwnsAnyWindowAndAfterFreeze() async throws {
        let (profile, _, controller, fixture, _) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let current = try #require(controller.coldOpeningCurrent())
        let journalCurrent = try #require(controller.coordinator.coldOpeningCurrent())
        let configured = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        #expect(configured && journalCurrent() && !controller.coordinator.hasWindowAuthority)
        #expect(!current() && controller.coldOpeningCurrent() == nil && controller.holdsWindowDispatch)
        controller.session?.freeze()
        #expect(controller.coldOpeningCurrent() == nil)
        try await controller.release()
        #expect(controller.session == nil && !controller.holdsWindowDispatch && !current())
        let replacement = try #require(controller.coldOpeningCurrent())
        #expect(replacement() && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test(arguments: ["noCandidate", "invalidCandidate"])
    func aColdSealCannotSurviveAConfigurationAttemptThatReturnsToAnEmptySession(_ outcome: String) async throws {
        let (profile, _, controller, fixture, _) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let current = try #require(controller.coldOpeningCurrent())
        var entered = false
        let configured: Bool
        if outcome == "noCandidate" {
            configured = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { _ in
                entered = true
                #expect(!current() && controller.coldOpeningCurrent() == nil)
                return nil
            }
        } else {
            configured = try await controller.configure(for: environment, records: [qualification(.corner)], exclusive: { true }) { _ in
                entered = true
                #expect(!current() && controller.coldOpeningCurrent() == nil)
                // The configured Corner record cannot accept this Spaces owner.
                // Releasing that temporary session returns to the same empty
                // authority state without an ordinary controller invalidation.
                return StageEngineSession(owner: .init(spacesCandidate: environment, generation: fixture.epoch, evidence: UUID()),
                                          witness: fixture, transport: fixture)
            }
        }
        #expect(entered && !configured && controller.session == nil && !controller.holdsWindowDispatch)
        #expect(!current() && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
        let replacement = try #require(controller.coldOpeningCurrent())
        #expect(replacement() && !current())
        #expect(fixture.closes == (outcome == "invalidCandidate" ? 1 : 0))
    }

    @Test func anObservedOwnerLifecycleCannotTurnAnOldColdSealBackOn() async throws {
        let (profile, _, controller, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let current = try #require(controller.coldOpeningCurrent())
        let configured = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        #expect(configured)
        try await activate(groups[1], controller, fixture)
        #expect(controller.coordinator.retainedOwner != nil && controller.coldOpeningCurrent() == nil && !current())
        try await controller.release()
        #expect(!controller.holdsWindowDispatch && controller.coordinator.retainedOwner == nil && !current())
        let effects = fixture.effects.count
        let replacement = try #require(controller.coldOpeningCurrent())
        #expect(replacement() && fixture.effects.count == effects)
    }

    @Test(arguments: ["readRejected", "released"])
    func aDirectCoordinatorTransactionCannotLeaveAnOldColdSealReusable(_ outcome: String) async throws {
        let (profile, _, controller, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let coordinator = controller.coordinator
        let current = try #require(controller.coldOpeningCurrent())
        let journalCurrent = try #require(coordinator.coldOpeningCurrent())
        let owner = StageEngineOwner(spacesCandidate: environment, generation: fixture.epoch, evidence: UUID())
        let session = StageEngineSession(owner: owner, witness: fixture, transport: fixture)
        session.intentIsCurrent = { true }
        let target = groups[1]
        if outcome == "readRejected" {
            fixture.nextReadFails = true
            await #expect(throws: StageSwitchError.incomplete) {
                try await coordinator.activate(target.id, member: target.members[0].id, in: fixture.scope,
                    consent: true, session: session, current: { true })
            }
            // No journal was written and no controller revision changed. The
            // coordinator's own transaction boundary must still retire its seal.
            #expect(!FileManager.default.fileExists(atPath: profile.appendingPathComponent("stage-visibility-v1.json").path))
            #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
        } else {
            try await coordinator.activate(target.id, member: target.members[0].id, in: fixture.scope,
                consent: true, session: session, current: { true })
            #expect(coordinator.hasWindowAuthority && coordinator.coldOpeningCurrent() == nil)
            session.freeze(); session.beginRelease()
            try await coordinator.releaseOwned(session)
            try await session.close()
            try coordinator.confirmReleased(owner)
        }
        #expect(controller.session == nil && !controller.holdsWindowDispatch && !current() && !journalCurrent())
        let replacement = try #require(controller.coldOpeningCurrent())
        #expect(replacement() && !current() && !journalCurrent())
    }

    @Test(arguments: ["owner", "legacyOwned", "pending", "release", "activeScopes"])
    func aReloadedJournalWithAuthorityOrRecoveryMarkersIsNeverAColdOwner(_ state: String) throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let original = try #require(fixture.windows[groups[0].members[0].windowHint])
        let owner = StageEngineOwner(spacesCandidate: environment, generation: fixture.epoch, evidence: UUID())
        var ledger = StageGroupCoordinator.Ledger()
        switch state {
        case "owner": ledger.owner = owner
        case "legacyOwned":
            var hidden = original; hidden.visibility = .parked
            ledger.owned = [.init(scope: fixture.scope, original: original, hidden: hidden)]
        case "pending":
            ledger.pending = .init(scope: fixture.scope, generation: fixture.epoch, target: groups[0].id,
                preferred: original.window, originalFocus: original.window, before: [original], ownedBefore: [])
        case "release":
            var hidden = original; hidden.visibility = .stageSpace; hidden.hiddenSpaceID = 60
            let retained = StageGroupCoordinator.Ownership(scope: fixture.scope, original: original, hidden: hidden,
                owner: owner, group: groups[0].id, member: groups[0].members[0].id, nativeID: 22)
            ledger.owner = owner
            ledger.releases = [.init(intent: UUID(), owned: retained, restored: true)]
        default: ledger.activeScopes = [fixture.scope]
        }
        let file = profile.appendingPathComponent("stage-visibility-v1.json")
        try JSONEncoder().encode(ledger).write(to: file, options: .atomic)
        let coordinator = try StageGroupCoordinator(store: store, profile: profile)
        let controller = StageWindowEngineController(coordinator: coordinator)
        #expect(controller.session == nil && coordinator.coldOpeningCurrent() == nil && controller.coldOpeningCurrent() == nil)
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test func aColdReadSealDoesNotReplaceTheOriginalJournalCheckBeforeAnyWindowWrite() async throws {
        let (profile, _, controller, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let current = try #require(controller.coldOpeningCurrent()), before = fixture.windows, focus = fixture.focus
        let file = profile.appendingPathComponent("stage-visibility-v1.json")
        var external = try JSONEncoder().encode(StageGroupCoordinator.Ledger())
        external.append(0x20)
        try external.write(to: file, options: .atomic)
        // Read eligibility only compares already-held memory. The original
        // owner WAL update must still compare the actual durable file.
        #expect(current())
        let configured = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        #expect(configured)
        await #expect(throws: StageSwitchError.recoveryRequired) { try await activate(groups[1], controller, fixture) }
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty && fixture.writeIntents.isEmpty)
        #expect(fixture.windows == before && fixture.focus == focus && controller.coordinator.retainedOwner == nil)
        #expect(try Data(contentsOf: file) == external)
    }

    @Test func aCoordinatedOpeningHasASealedPrefixButNoWALForItsNextVisibilityWrite() async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        let original = fixture.windows
        var pendingOpening: (probe: CoordinatedOpeningProbe, intents: Set<UUID>)?
        var probes = [CoordinatedOpeningProbe]()
        var focusOpenings = [CoordinatedOpeningProbe]()
        var observedIntents = Set<UUID>(), sawFocusAndHide = false
        var focusBoundary: (command: StageWindowCommand, current: @MainActor () -> Bool)?
        var sealedFocusBoundaries = 0
        fixture.ordinaryBoundary = { command, metadata, current in
            guard command.action == .focus else { return }
            let live = current()
            #expect(metadata.purpose == .focusConfirmation && live)
            focusBoundary = (command, current)
        }
        fixture.beforeMetadataEnd = { [unowned fixture] metadata in
            guard metadata.purpose == .focusConfirmation else { return }
            let entry = (try? readJournal(profile))?.pending?.entries.last
            let live = focusBoundary?.current() == true
            let command = focusBoundary?.command
            let postReads = fixture.metadataEvents.filter { $0.scope == metadata && $0.phase == "read" }.count
            let matchesAfter = command.map { entry?.after == fixture.windows[$0.before.window] } == true
            #expect(live && postReads == 2 && matchesAfter)
            #expect(entry?.intent == command?.intent && entry?.action == .focus)
            sealedFocusBoundaries += 1
        }
        fixture.onCoordinatedOpening = { [unowned fixture] probe in
            let journal = try readJournal(profile), pending = try #require(journal.pending)
            #expect(probe.current() && fixture.metadataActive.contains(probe.metadata))
            if probe.metadata.purpose == .focusPreparation {
                let sealedShow = pending.entries.last?.action == .show && pending.entries.last?.after != nil
                #expect(sealedShow && pendingOpening == nil)
                focusOpenings.append(probe)
                return
            }
            #expect(probe.metadata.purpose == .hide || probe.metadata.purpose == .show)
            #expect(journal.owner == probe.owner && pending.owner == probe.owner)
            #expect(pending.scope == probe.baseline.scope && pending.generation == probe.baseline.generation)
            #expect(pending.nativeID == probe.baseline.nativeID && !pending.verifiedDirectoryCommit)
            #expect(pending.entries.allSatisfy { $0.after != nil })
            #expect(probe.baseline.windows == fixture.windows && probe.baseline.focus == fixture.focus)
            if pending.entries.contains(where: { $0.action == .focus }) &&
                pending.entries.contains(where: { $0.action == .hide }) { sawFocusAndHide = true }
            #expect(pendingOpening == nil)
            pendingOpening = (probe, Set(pending.entries.compactMap(\.intent)))
            probes.append(probe)
            await Task.yield()
            #expect(probe.current())
        }
        fixture.beforeWrite = { [unowned fixture] command in
            guard command.action == .hide || command.action == .show else { return }
            // The completed FOCUS may lend a directory only until this next
            // primitive appends its own durable intent, never past its write.
            let priorFocusInvalid = focusBoundary?.current() != true
            #expect(priorFocusInvalid)
            guard let opening = pendingOpening else { Issue.record("Visibility write lost its opening observation"); return }
            #expect(!opening.probe.current() && fixture.metadataActive.contains(opening.probe.metadata))
            #expect(opening.probe.metadata.purpose == (command.action == .hide ? .hide : .show))
            #expect(opening.probe.baseline.windows[command.before.window] == command.before)
            #expect(!opening.intents.contains(command.intent) && !fixture.writeIntents.contains(command.intent))
            #expect(observedIntents.insert(command.intent).inserted)
            pendingOpening = nil
        }
        fixture.afterVisibilityWrite = {
            // A retained callback from preparation cannot request another read
            // after the Session returns and the next WAL/write has begun.
            #expect(probes.allSatisfy { !$0.current() })
        }
        defer {
            fixture.onCoordinatedOpening = nil; fixture.beforeWrite = nil
            fixture.afterVisibilityWrite = nil
            fixture.ordinaryBoundary = nil; fixture.beforeMetadataEnd = nil
        }
        try await activate(groups[1], controller, fixture)
        #expect(sawFocusAndHide && fixture.coordinatedOpenings == 2)
        #expect(fixture.effects.map(\.0) == [3, 3] && fixture.ordinaryEffects == [.focus])
        #expect(fixture.writeIntents == observedIntents)
        try await activate(groups[0], controller, fixture)
        #expect(fixture.effects.map(\.0) == [3, 3, 4, 3] && fixture.coordinatedOpenings == 5)
        let completedFocusOpening = focusOpenings.count == 1 && focusOpenings.first?.current() == false
        #expect(completedFocusOpening)
        #expect(fixture.writeIntents == observedIntents && probes.allSatisfy { !$0.current() })
        #expect(try readJournal(profile).pending == nil)
        let finishedFocusInvalid = focusBoundary?.current() == false
        #expect(sealedFocusBoundaries == 2 && finishedFocusInvalid)
        fixture.beforeWrite = nil; fixture.onCoordinatedOpening = nil
        let count = fixture.coordinatedOpenings
        try await controller.release()
        #expect(fixture.coordinatedOpenings == count && fixture.windows == original)
    }

    @Test(arguments: ["current", "epoch", "freeze", "cancel"])
    func anOpeningAfterASealedHideStillNeedsTheSameLiveTransaction(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        var current = true, interrupted = false, writeCount = 0
        var saved: CoordinatedOpeningProbe?
        fixture.onCoordinatedOpening = { [unowned fixture, unowned controller] probe in
            let pending = try #require(try readJournal(profile).pending)
            guard pending.entries.contains(where: { $0.action == .hide && $0.after != nil }) else { return }
            #expect(!interrupted && pending.entries.contains { $0.action == .focus && $0.after != nil })
            #expect(probe.current())
            interrupted = true; saved = probe; writeCount = fixture.effects.count
            await Task.yield()
            switch change {
            case "current": current = false
            case "epoch": controller.coordinator.invalidate()
            case "freeze": controller.session?.freeze()
            default: withUnsafeCurrentTask { $0?.cancel() }
            }
            #expect(!probe.current())
        }
        defer { fixture.onCoordinatedOpening = nil }
        let action = Task {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id,
                in: fixture.scope, consent: true, current: { current })
        }
        await #expect(throws: StageSwitchError.self) { try await action.value }
        #expect(interrupted && writeCount == 1 && fixture.effects.count == writeCount)
        #expect(saved?.current() == false && fixture.metadataActive.isEmpty)
        let journal = try readJournal(profile), pending = try #require(journal.pending)
        #expect(pending.entries.count == 2 && pending.entries.allSatisfy { $0.after != nil })
        #expect(controller.coordinator.requiresRecovery && store.activeGroup(in: fixture.scope) == nil)
    }

    @Test(arguments: ["same", "current", "focus", "frame", "scope"])
    func aFocusPreflightAfterShowKeepsFreshPhysicalAndEndsBeforeItsWriter(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        let target = groups[1].members[0].windowHint, outgoing = groups[0].members[0].windowHint
        var current = true, preparation: CoordinatedOpeningProbe?, wroteFocus = false
        fixture.onCoordinatedOpening = { [unowned fixture] probe in
            guard probe.metadata.purpose == .focusPreparation else { return }
            preparation = probe
            let pending = try #require(try readJournal(profile).pending)
            let sealedShow = pending.entries.last?.action == .show && pending.entries.last?.after != nil
            #expect(sealedShow && probe.current() && probe.baseline.windows == fixture.windows)
            await Task.yield()
            switch change {
            case "current": current = false
            case "focus": fixture.focus = target
            case "frame": fixture.windows[outgoing]?.frame.x += 8
            case "scope": fixture.endMetadataReadScope(probe.metadata)
            default: break
            }
        }
        fixture.beforeOrdinaryWrite = { [unowned fixture] command in
            guard command.action == .focus, command.before.window == target else { return }
            wroteFocus = true
            let ended = preparation?.current() == false && fixture.metadataActive.isEmpty
            let entry = try readJournal(profile).pending?.entries.last
            #expect(ended && entry?.intent == command.intent && entry?.after == nil)
        }
        defer { fixture.onCoordinatedOpening = nil; fixture.beforeOrdinaryWrite = nil }
        if change == "same" {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id,
                in: fixture.scope, consent: true, current: { current })
            let selected = store.activeGroup(in: fixture.scope) == groups[1].id
            #expect(wroteFocus && selected)
        } else {
            await #expect(throws: (any Error).self) {
                try await controller.activate(groups[1].id, member: groups[1].members[0].id,
                    in: fixture.scope, consent: true, current: { current })
            }
            let selected = store.activeGroup(in: fixture.scope) == groups[1].id
            #expect(!wroteFocus && !selected)
        }
        let expired = preparation?.current() == false
        #expect(preparation != nil && expired && fixture.metadataActive.isEmpty)
    }

    @Test(arguments: ["recovering", "scope"])
    func aRecoveryTransitionOrRevokedMetadataScopeCannotFinishTheOpening(_ change: String) async throws {
        let (session, fixture, baseline, focus) = try await focusPreflight()
        fixture.metadataEnabled = true
        let command = StageWindowCommand(intent: UUID(), group: focus.group, member: focus.member,
            generation: focus.generation, scope: focus.scope, nativeID: focus.nativeID,
            action: .hide, before: focus.before, restoring: false, restoreFrame: nil)
        var saved: CoordinatedOpeningProbe?
        fixture.onCoordinatedOpening = { [unowned fixture, unowned session] probe in
            #expect(probe.current())
            saved = probe
            await Task.yield()
            if change == "recovering" {
                session.beginRelease()
                #expect(!probe.current())
            } else {
                // Exact scope readiness belongs to the witness, beyond the
                // Session's live-transaction callback.
                fixture.endMetadataReadScope(probe.metadata)
                #expect(!fixture.metadataActive.contains(probe.metadata))
            }
        }
        defer { fixture.onCoordinatedOpening = nil }
        await #expect(throws: StageSwitchError.interrupted) {
            try await session.withMetadataReadScope(purpose: .hide) { metadata in
                _ = try await session.prepareCoordinatedDispatch(command, after: baseline,
                    within: metadata, openingCurrent: { true })
            }
        }
        #expect(fixture.coordinatedOpenings == 1 && saved?.current() == false)
        #expect(fixture.metadataActive.isEmpty && fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test(arguments: ["focus", "bystander", "lifetime", "roster"])
    func theOpeningCapabilityCannotReplaceTheCompleteBaselineComparison(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        let bystander = try #require(fixture.windows.keys.first { $0.number == 4 })
        var changed = false, writes = 0
        fixture.onCoordinatedOpening = { [unowned fixture] probe in
            let pending = try #require(try readJournal(profile).pending)
            guard pending.entries.contains(where: { $0.action == .hide && $0.after != nil }) else { return }
            #expect(probe.current() && !changed)
            changed = true; writes = fixture.effects.count
            switch change {
            case "focus": fixture.focus = bystander
            case "bystander": fixture.windows[bystander]?.frame.x += 7
            case "lifetime":
                let before = try #require(fixture.windows[bystander])
                fixture.windows[bystander] = .init(window: bystander, lifetime: UUID(), frame: before.frame,
                    visibility: before.visibility, hiddenSpaceID: before.hiddenSpaceID)
            default: fixture.windows.removeValue(forKey: bystander)
            }
        }
        defer { fixture.onCoordinatedOpening = nil }
        await #expect(throws: StageSwitchError.interrupted) { try await activate(groups[1], controller, fixture) }
        #expect(changed && writes == 1 && fixture.effects.count == writes)
        #expect(controller.coordinator.requiresRecovery && fixture.metadataActive.isEmpty)
        #expect(try readJournal(profile).pending?.entries.count == 2)
    }

    @Test func aChangedJournalStillStopsAtTheOriginalAppendBeforeTheNextWindowWrite() async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        let file = profile.appendingPathComponent("stage-visibility-v1.json")
        var changed = false, writes = 0
        fixture.onCoordinatedOpening = { [unowned fixture] probe in
            let pending = try #require(try readJournal(profile).pending)
            guard pending.entries.contains(where: { $0.action == .hide && $0.after != nil }) else { return }
            #expect(!changed && probe.current())
            var bytes = try Data(contentsOf: file)
            bytes.append(0x20) // Valid JSON, different durable bytes owned by this transaction.
            try bytes.write(to: file, options: .atomic)
            changed = true; writes = fixture.effects.count
            // Eligibility grants only a read. The existing WAL append remains
            // responsible for comparing the actual file before any native write.
        }
        defer { fixture.onCoordinatedOpening = nil }
        await #expect(throws: StageSwitchError.recoveryRequired) { try await activate(groups[1], controller, fixture) }
        #expect(changed && writes == 1 && fixture.effects.count == writes)
        #expect(fixture.metadataActive.isEmpty && controller.coordinator.requiresRecovery)
        #expect(try readJournal(profile).pending?.entries.count == 2)
    }

    @Test(arguments: ["focus", "ordinary", "held", "noProof", "noMetadata", "falseProof", "recovering", "restoring"])
    func ordinaryAndRecoveryReadsDoNotReceiveTheNewOpeningCapability(_ kind: String) async throws {
        let (session, fixture, baseline, focus) = try await focusPreflight()
        fixture.metadataEnabled = true
        let command = StageWindowCommand(intent: UUID(), group: focus.group, member: focus.member,
            generation: focus.generation, scope: focus.scope, nativeID: focus.nativeID,
            action: kind == "focus" ? .focus : .hide, before: focus.before,
            restoring: kind == "restoring", restoreFrame: nil)
        if kind == "recovering" { session.beginRelease() }
        if kind == "ordinary" { _ = try await session.read(fixture.scope) }
        else if kind == "held" { _ = try await session.readPreparingHeldSelection(fixture.scope, current: { true }) }
        else if kind == "noMetadata" {
            _ = try await session.prepareCoordinatedDispatch(command, after: baseline, openingCurrent: { true })
        } else {
            let openingCurrent: (@MainActor () -> Bool)?
            if kind == "noProof" { openingCurrent = nil }
            else { openingCurrent = { @MainActor in kind != "falseProof" } }
            try await session.withMetadataReadScope(purpose: .hide) { metadata in
                if kind == "restoring" {
                    await #expect(throws: StageSwitchError.ownership) {
                        try await session.prepareCoordinatedDispatch(command, after: baseline,
                            within: metadata, openingCurrent: { true })
                    }
                } else {
                    _ = try await session.prepareCoordinatedDispatch(command, after: baseline, within: metadata,
                        openingCurrent: openingCurrent)
                }
            }
        }
        #expect(fixture.coordinatedOpenings == 0 && fixture.metadataActive.isEmpty)
        #expect(fixture.effects.isEmpty && fixture.ordinaryEffects.isEmpty)
    }

    @Test func spacesCoordinatorConfirmsEachVisibilityWriteWithTwoDistinctHostReadsAndRustReadback() async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        var confirmations = [UUID: [UInt64]]()
        fixture.beforeRead = { [unowned fixture] in
            guard let pending = try? readJournal(profile).pending, let entry = pending.entries.last,
                  entry.after == nil, entry.action == .hide || entry.action == .show,
                  let intent = entry.intent, fixture.writeIntents.contains(intent) else { return }
            confirmations[intent, default: []].append(fixture.sequence + 1)
        }
        try await activate(groups[0], controller, fixture)
        try await activate(groups[1], controller, fixture)
        #expect(fixture.effects.map(\.0) == [3, 4, 3])
        #expect(confirmations.count == 3)
        for (intent, sequences) in confirmations {
            #expect(sequences.count == 2)
            #expect(sequences == sequences.sorted() && Set(sequences).count == 2)
            #expect(fixture.writtenReadbackIntents.filter { $0 == intent }.count == 1)
        }
        #expect(store.activeGroup(in: fixture.scope) == groups[1].id)
        fixture.beforeRead = nil
        try await controller.release()
    }

    @Test(arguments: ["bystander", "focus", "target", "lifetime", "roster"], [1, 2])
    func coordinatedVisibilityChecksTheEntireFirstAndSecondSample(_ change: String, _ changeAt: Int) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        let target = groups[1].members[0].windowHint
        let bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        var observations = 0
        fixture.beforeRead = { [unowned fixture] in
            guard fixture.effects.count == 1, fixture.effects.last?.0 == 3 else { return }
            observations += 1
            guard observations == changeAt else { return }
            switch change {
            case "bystander": fixture.windows[bystander]?.frame.x += 10
            case "focus": fixture.focus = bystander
            case "target": fixture.windows[target]?.frame.y += 10
            case "lifetime":
                if let old = fixture.windows[target] {
                    fixture.windows[target] = .init(window: target, lifetime: UUID(), frame: old.frame,
                        visibility: old.visibility, hiddenSpaceID: old.hiddenSpaceID)
                }
            default:
                let arrived = NativeSpaceWindow(pid: 99, birth: 500, number: 99)
                fixture.windows[arrived] = .init(window: arrived, lifetime: UUID(),
                    frame: .init(x: 400, y: 30, width: 120, height: 80), visibility: .visible)
            }
        }
        await #expect(throws: StageSwitchError.self) { try await activate(groups[0], controller, fixture) }
        #expect(observations == changeAt && fixture.effects.count == 1)
        #expect(fixture.writtenReadbackIntents.count == 1)
        #expect(store.activeGroup(in: fixture.scope) == nil && controller.coordinator.requiresRecovery)
        #expect(try readJournal(profile).pending?.entries.last?.after == nil)
    }

    @Test(arguments: ["unchanged", "bystanderMoved", "focusChanged", "supersededDuringHealth",
                      "inputDuringHealth", "ownerDuringHealth", "scopeDuringHealth", "memberDuringHealth", "walDuringHealth"])
    func visibleMemberChoiceReusesItsTwoDistinctPostFocusReadsInTheOriginalScope(_ outcome: String) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        func live(_ index: Int) throws -> StageGroupWindow {
            let state = try #require(fixture.windows[groups[index].members[0].windowHint])
            return .init(display: fixture.scope.display, identity: state.window, lifetime: state.lifetime,
                         nativeSpace: fixture.scope.nativeSpace)
        }
        try store.join(live(2), to: live(0))
        let pair = try #require(store.groups(in: fixture.scope).first { $0.members.count == 2 })
        let first = pair.members[0], second = pair.members[1]
        try await controller.activate(pair.id, member: first.id, in: fixture.scope, consent: true, current: { true })
        fixture.activeChannel = true // A last FOCUS still needs both full post reads.
        let leases = try readJournal(profile).owned
        let held = try #require(leases.first?.hidden.window)
        fixture.ordinaryCommands.removeAll()
        var sequences = [UInt64](), scopes = Set<StageMetadataReadScope>()
        var queued = false, current = true, healthObserved = false, retirementReads = [UInt64](), external: Data?
        let journalURL = profile.appendingPathComponent("stage-visibility-v1.json")
        fixture.beforeRead = { [unowned fixture] in
            if queued { retirementReads.append(fixture.sequence + 1) }
            guard let scope = fixture.metadataActive.first, scope.purpose == .focusConfirmation else { return }
            scopes.insert(scope)
            sequences.append(fixture.sequence + 1)
            let entry = try? readJournal(profile).pending?.entries.last
            #expect(entry?.action == .focus && entry?.before.window == second.windowHint)
            #expect(entry?.after == nil)
            if sequences.count == 2 {
                if outcome == "focusChanged" { fixture.focus = first.windowHint }
                if outcome == "bystanderMoved" { fixture.windows[held]?.frame.x += 8 }
            }
        }
        fixture.beforeHealth = { [unowned fixture, unowned controller] in
            guard sequences.count == 2, !healthObserved else { return }
            healthObserved = true
            let sealed = (try? readJournal(profile))?.pending?.entries.last?.after != nil
            #expect(sealed)
            switch outcome {
            case "supersededDuringHealth": current = false; queued = true
            case "inputDuringHealth": current = false
            case "ownerDuringHealth": controller.invalidate()
            case "scopeDuringHealth": fixture.cancelMetadataReadScopes()
            case "memberDuringHealth": fixture.canManage = false
            case "walDuringHealth":
                if var bytes = try? Data(contentsOf: journalURL) {
                    bytes.append(0x20); external = bytes
                    try? bytes.write(to: journalURL, options: .atomic)
                }
            default: break
            }
        }
        func chooseSecond() async throws {
            try await controller.activate(pair.id, member: second.id, in: fixture.scope, consent: true,
                                          current: { current }, newerChoice: { queued })
        }
        if outcome == "unchanged" {
            try await chooseSecond()
            let selected = try #require(store.groups(in: fixture.scope).first { $0.id == pair.id })
            #expect(selected.verifiedActive == true && selected.selectedMember == second.id)
            let journal = try readJournal(profile)
            #expect(journal.owned == leases && journal.pending == nil)
        } else if outcome == "supersededDuringHealth" {
            await #expect(throws: StageSwitchError.superseded) { try await chooseSecond() }
            let journal = try readJournal(profile)
            #expect(queued && retirementReads.count == 2 && Set(retirementReads).count == 2)
            #expect((retirementReads.first ?? 0) > (sequences.last ?? .max) && journal.owned == leases && journal.pending == nil)
            #expect(store.activeGroup(in: fixture.scope) == nil && !controller.coordinator.requiresRecovery)
        } else {
            await #expect(throws: (any Error).self) { try await chooseSecond() }
            #expect(store.groups(in: fixture.scope).first { $0.id == pair.id }?.selectedMember != second.id)
        }
        #expect(sequences.count == 2 && sequences == sequences.sorted() && Set(sequences).count == 2)
        #expect(scopes.count == 1 && fixture.metadataActive.isEmpty)
        #expect(fixture.ordinaryCommands.filter { $0.action == .focus && $0.before.window == second.windowHint }.count == 1)
        if outcome.hasSuffix("DuringHealth") { #expect(healthObserved) }
        if let external { #expect(try Data(contentsOf: journalURL) == external) }
        fixture.beforeRead = nil
        fixture.beforeHealth = nil
        if outcome == "unchanged" || outcome == "supersededDuringHealth" { try await controller.release() }
    }

    @Test(arguments: ["focusTail", "focusPost", "repeatBeforeHide", "renewalRace", "duringHide", "finalHealth", "thirdChoice", "thirdChoiceDuringRenewal"], [false, true])
    func selectionInputAfterFocusKeepsOwnerAndFinishesOnlyRetirement(_ boundary: String, _ continuing: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.metadataEnabled = true; fixture.activeChannel = true
        let controller = try await spacesController(profile, store, fixture)
        for index in [0, 1, 0] { try await activate(groups[index], controller, fixture) }
        fixture.continuationEnabled = continuing
        let session = try #require(controller.session), owner = session.owner
        let selected = groups[1].members[0].windowHint, outgoing = groups[0].members[0].windowHint
        let writes = fixture.effects.count, ordinary = fixture.ordinaryCommands.count
        var input = 0, permit = 0, renewals = 0, injected = false, repeated = false, queued = false
        var inputReads = [UInt64](), sealedBeforeRetirement = false
        var sequenceAtRenewal: UInt64?, renewedWithoutRepeatingReads = false
        fixture.afterOrdinaryWrite = { command in
            guard command.action == .focus, command.before.window == selected, !injected,
                  boundary == "focusTail" || boundary == "repeatBeforeHide" || boundary == "renewalRace" ||
                    boundary == "thirdChoice" || boundary == "thirdChoiceDuringRenewal" else { return }
            injected = true; input += 1
            // The actual original has received focus; its final HID check refuses.
            throw StageSwitchError.interrupted
        }
        fixture.beforeRead = {
            if input != permit { inputReads.append(fixture.sequence + 1) }
            if boundary == "focusPost", !injected, fixture.focus == selected,
               fixture.ordinaryCommands.count > ordinary,
               fixture.metadataActive.first?.purpose == .focusConfirmation {
                injected = true; input += 1
            }
        }
        fixture.onPrimitiveObservation = { command, settling in
            if boundary == "focusPost", !injected, command.action == .focus, settling {
                injected = true; input += 1
            }
        }
        fixture.afterPrepare = { command in
            guard boundary == "repeatBeforeHide", command.action == .hide, command.before.window == outgoing,
                  renewals == 1, !repeated else { return }
            repeated = true; input += 1
        }
        fixture.afterVisibilityWrite = {
            guard boundary == "duringHide", !injected,
                  fixture.effects.count > writes, fixture.effects.last?.0 == 3 else { return }
            injected = true; input += 1
        }
        fixture.beforeHealth = {
            if boundary == "finalHealth", !injected,
               fixture.effects.count > writes + 1, fixture.effects.last?.0 == 3 {
                injected = true; input += 1
            }
            if boundary == "thirdChoice", injected, !queued, inputReads.count >= 2 { queued = true }
        }
        fixture.beforeWrite = { command in
            guard command.action == .hide, command.before.window == outgoing,
                  boundary != "duringHide", boundary != "finalHealth" else { return }
            let pending = (try? readJournal(profile))?.pending
            let focusSealed = pending?.entries.contains {
                $0.action == .focus && $0.before.window == selected && $0.after != nil
            } == true
            sealedBeforeRetirement = focusSealed && inputReads.count >= 2 && input == permit
            #expect(sealedBeforeRetirement)
            let targetNotCommitted = store.activeGroup(in: fixture.scope) != groups[1].id
            #expect(targetNotCommitted)
        }
        func choose() async throws {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, preparation: nil, current: { input == permit && !queued },
                inputChanged: { input != permit && !queued },
                renewInput: {
                    guard !queued else { return false }
                    renewals += 1; permit = input
                    if boundary == "renewalRace" {
                        if let sequenceAtRenewal { renewedWithoutRepeatingReads = fixture.sequence == sequenceAtRenewal }
                        else { sequenceAtRenewal = fixture.sequence; input += 1 }
                    }
                    if boundary == "thirdChoiceDuringRenewal" { queued = true; return false }
                    return true
                },
                newerChoice: { queued })
        }
        let superseded = boundary == "thirdChoice" || boundary == "thirdChoiceDuringRenewal"
        if superseded {
            await #expect(throws: StageSwitchError.superseded) { try await choose() }
        } else { try await choose() }
        let newVisibility = fixture.effects.dropFirst(writes).map(\.0)
        let newFocus = fixture.ordinaryCommands.dropFirst(ordinary).filter { $0.action == .focus && $0.before.window == selected }.count
        let otherOrdinaryWrites = fixture.ordinaryCommands.dropFirst(ordinary).filter { $0.action != .focus }.count
        let journal = try readJournal(profile)
        let retainedSameOwner = controller.session === session && session.owner == owner && !session.isFrozen && fixture.closes == 0
        let metadataEnded = fixture.metadataActive.isEmpty
        #expect(injected && retainedSameOwner && metadataEnded && journal.pending == nil)
        let distinctInputReads = Set(inputReads).count
        #expect(newFocus == 1 && otherOrdinaryWrites == 0)
        #expect(inputReads.count >= 2 && distinctInputReads == inputReads.count)
        #expect(fixture.focus == selected)
        if superseded {
            let expectedRenewals = boundary == "thirdChoice" ? 0 : 1
            #expect(newVisibility == [4] && renewals == expectedRenewals && store.activeGroup(in: fixture.scope) == nil)
            #expect(!controller.coordinator.requiresRecovery)
            queued = false; permit = input
            fixture.beforeRead = nil; fixture.beforeHealth = nil; fixture.beforeWrite = nil
            try await activate(groups[0], controller, fixture)
            #expect(store.activeGroup(in: fixture.scope) == groups[0].id && fixture.focus == outgoing)
        } else {
            #expect(newVisibility == [4, 3] && store.activeGroup(in: fixture.scope) == groups[1].id)
            #expect(fixture.windows[selected]?.visibility == .visible && fixture.windows[outgoing]?.visibility == .stageSpace)
            if boundary == "repeatBeforeHide" { #expect(repeated && renewals == 2 && sealedBeforeRetirement) }
            if boundary == "renewalRace" { #expect(renewedWithoutRepeatingReads && renewals == 2 && sealedBeforeRetirement) }
            if boundary == "focusTail" || boundary == "focusPost" { #expect(renewals == 1 && sealedBeforeRetirement) }
            if boundary == "duringHide" || boundary == "finalHealth" { #expect(renewals == 0) }
        }
        fixture.afterOrdinaryWrite = nil; fixture.beforeRead = nil; fixture.afterPrepare = nil
        fixture.afterVisibilityWrite = nil; fixture.beforeHealth = nil; fixture.beforeWrite = nil
        fixture.onPrimitiveObservation = nil
        try await controller.release()
        let originalsVisible = fixture.windows.values.allSatisfy { $0.visibility == .visible && $0.hiddenSpaceID == nil }
        #expect(originalsVisible && fixture.closes == 1)
    }

    @Test(arguments: ["focusChanged", "frameChanged", "identityChanged", "nativeRejected", "healthFailed", "workerTerminal", "originalIntentLost", "focusDuringFinalHealth"])
    func selectionInputCannotCertifyAChangedOriginalOrUnknownNativeWrite(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.metadataEnabled = true; fixture.activeChannel = true
        let controller = try await spacesController(profile, store, fixture)
        for index in [0, 1, 0] { try await activate(groups[index], controller, fixture) }
        let session = try #require(controller.session), owner = session.owner
        let selected = groups[1].members[0].windowHint, outgoing = groups[0].members[0].windowHint
        let writes = fixture.effects.count, ordinary = fixture.ordinaryCommands.count
        var input = false, injected = false, renewals = 0, inputHealthReads = 0
        let outsider = try #require(fixture.windows.keys.first { $0.number == 3 })
        fixture.afterOrdinaryWrite = { command in
            guard change != "nativeRejected", change != "focusDuringFinalHealth", !injected, command.action == .focus, command.before.window == selected else { return }
            injected = true; input = true
            switch change {
            case "focusChanged": fixture.focus = outgoing
            case "frameChanged": fixture.windows[outgoing]?.frame.x += 7
            case "identityChanged":
                let state = try #require(fixture.windows[outgoing])
                fixture.windows[outgoing] = .init(window: state.window, lifetime: UUID(), frame: state.frame, visibility: state.visibility)
            case "workerTerminal": fixture.channelEnded = true
            default: break
            }
            throw StageSwitchError.interrupted
        }
        fixture.beforeHealth = {
            if change == "healthFailed", input { fixture.workerHealthy = false }
            if change == "focusDuringFinalHealth", input {
                inputHealthReads += 1
                if inputHealthReads == 2 { fixture.focus = outsider }
            }
        }
        fixture.visibilityTerminalReply = { op, command, reply in
            guard change == "nativeRejected" || change == "focusDuringFinalHealth",
                  op == 3, command.before.window == outgoing else { return reply }
            injected = true; input = true
            if change == "focusDuringFinalHealth" { return reply }
            // The original really moved but the same ticket is not positively
            // complete. Typing cannot erase or replay this pending native write.
            return .init(status: 2, flags: 0, intent: command.intent, nativeID: 60)
        }
        await #expect(throws: (any Error).self) {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, preparation: nil, current: { !input },
                inputChanged: { input && change != "originalIntentLost" },
                renewInput: { renewals += 1; input = false; return true })
        }
        let journal = try readJournal(profile), newVisibility = fixture.effects.dropFirst(writes).map(\.0)
        let targetCommitted = store.activeGroup(in: fixture.scope) == groups[1].id
        let noRecoveryWrites = fixture.effects.dropFirst(writes).allSatisfy { $0.0 != 5 }
        let focusCommands = fixture.ordinaryCommands.dropFirst(ordinary).filter { $0.action == .focus }.count
        #expect(injected && renewals == 0 && !targetCommitted && noRecoveryWrites && focusCommands == 1)
        #expect(journal.owner == owner && journal.pending != nil && controller.coordinator.requiresRecovery)
        let completedHide = change == "nativeRejected" || change == "focusDuringFinalHealth"
        #expect(newVisibility == (completedHide ? [4, 3] : [4]))
        if change == "focusChanged" { #expect(journal.pending?.yieldedFocus == outgoing) }
        if change == "focusDuringFinalHealth" {
            #expect(inputHealthReads == 2 && fixture.focus == outsider && journal.pending?.yieldedFocus == outsider)
        }
        if change == "nativeRejected" {
            #expect(journal.pending?.entries.last?.after == nil && fixture.windows[outgoing]?.visibility == .stageSpace)
        }
    }

    @Test func offeringInputContinuationDoesNotAddReadsOrWritesToAnUninterruptedSelection() async throws {
        var measurements = [(reads: UInt64, health: Int, visibility: [UInt32], ordinary: [StageWindowAction])]()
        for offer in [false, true] {
            let (profile, store, _, fixture, groups) = try setup(2)
            defer { try? FileManager.default.removeItem(at: profile) }
            fixture.automaticLayoutArea = fixture.displayArea
            fixture.metadataEnabled = true; fixture.activeChannel = true
            let controller = try await spacesController(profile, store, fixture)
            for index in [0, 1, 0] { try await activate(groups[index], controller, fixture) }
            let reads = fixture.sequence, health = fixture.healthCalls, writes = fixture.effects.count, ordinary = fixture.ordinaryEffects.count
            var consultedInput = 0, renewedInput = 0
            if offer {
                try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                    consent: true, preparation: nil, current: { true },
                    inputChanged: { consultedInput += 1; return false },
                    renewInput: { renewedInput += 1; return true })
            } else { try await activate(groups[1], controller, fixture) }
            measurements.append((fixture.sequence - reads, fixture.healthCalls - health,
                fixture.effects.dropFirst(writes).map(\.0), Array(fixture.ordinaryEffects.dropFirst(ordinary))))
            #expect(consultedInput == 0 && renewedInput == 0 && store.activeGroup(in: fixture.scope) == groups[1].id)
            try await controller.release()
        }
        #expect(measurements[0].reads == measurements[1].reads)
        #expect(measurements[0].health == measurements[1].health)
        #expect(measurements[0].visibility == measurements[1].visibility)
        #expect(measurements[0].ordinary == measurements[1].ordinary)
    }

    @Test func supersededSpacesMemberFocusCanHandItsActiveFlagChangeToTheExactNextClick() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        func live(_ index: Int) throws -> StageGroupWindow {
            let state = try #require(fixture.windows[groups[index].members[0].windowHint])
            return .init(display: fixture.scope.display, identity: state.window, lifetime: state.lifetime, nativeSpace: fixture.scope.nativeSpace)
        }
        try store.join(live(2), to: live(0))
        let pair = try #require(store.groups(in: fixture.scope).first { $0.members.count == 2 })
        let first = pair.members[0], second = pair.members[1]
        try await controller.activate(pair.id, member: first.id, in: fixture.scope, consent: true, current: { true })
        let clicked = try #require(store.groups(in: fixture.scope).first { $0.id == pair.id })
        let held = try readJournal(profile).owned
        #expect(clicked.verifiedActive == true && clicked.selectedMember == first.id && held.count == 1)
        let windows = fixture.windows
        fixture.effects.removeAll()
        fixture.ordinaryCommands.removeAll()
        var queued = false, retired = [StageGroupDirectory.Group]()
        fixture.beforeHealth = {
            if let last = try? readJournal(profile).pending?.entries.last, last.action == .focus,
               last.after != nil, fixture.focus == second.windowHint { queued = true }
        }
        await #expect(throws: StageSwitchError.superseded) {
            try await controller.activate(pair.id, member: second.id, in: fixture.scope, consent: true,
                onRetiredMemberFocus: { retired.append($0) }, current: { !queued }, newerChoice: { queued })
        }
        let after = try #require(store.groups(in: fixture.scope).first { $0.id == pair.id })
        var expected = clicked
        expected.verifiedActive = nil
        #expect(queued && retired == [clicked] && after == expected && after != clicked)
        let journal = try readJournal(profile)
        #expect(journal.pending == nil && journal.owned == held && fixture.focus == second.windowHint)
        fixture.beforeHealth = nil
        try await controller.activate(pair.id, member: first.id, in: fixture.scope, consent: true, current: { true })
        #expect(fixture.effects.isEmpty && fixture.ordinaryCommands.map(\.action) == [.focus, .focus])
        #expect(fixture.ordinaryCommands.map(\.before.window) == [second.windowHint, first.windowHint])
        #expect(fixture.windows == windows && fixture.focus == first.windowHint && store.activeGroup(in: fixture.scope) == pair.id)
        try await controller.release()
        let returned = try readJournal(profile)
        #expect(!controller.coordinator.requiresRecovery && returned.owned.isEmpty && returned.pending == nil)
    }

    @Test func aNewerChoiceDuringAnUnwrittenPlacementKeepsTheOwnerAndReachesItsGroup() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.metadataEnabled = true
        fixture.focus = groups[0].members[0].windowHint
        let controller = try await spacesController(profile, store, fixture)
        let session = try #require(controller.session)
        let owner = session.owner
        var queued = false, settlementSequences = [UInt64](), observed: StageWindowCommand?
        var queuedHealth = 0, writesAtUnsubmitted = 0
        fixture.beforeHealth = {
            guard queued else { return }
            queuedHealth += 1
            let prefix = try? readJournal(profile).pending
            let sealedPrefix = prefix.map { !$0.entries.isEmpty && $0.entries.allSatisfy { $0.after != nil } } == true
            #expect(sealedPrefix)
        }
        fixture.beforeOrdinaryWrite = { command in
            guard case .place = command.action else { return }
            // A real next click can arrive while the original writer pumps its
            // read-only preflight. No primitive has entered in this case.
            observed = command; queued = true; writesAtUnsubmitted = fixture.effects.count
            throw UnsubmittedStageOrdinaryCommand(owner: owner, command: command)
        }
        fixture.beforeRead = { [unowned fixture] in
            if queued { settlementSequences.append(fixture.sequence + 1) }
        }
        await #expect(throws: StageSwitchError.superseded) {
            try await controller.activate(groups[0].id, member: nil, in: fixture.scope, consent: true,
                                          current: { !queued }, newerChoice: { queued })
        }
        let unwritten = try #require(observed)
        let journal = try readJournal(profile)
        #expect(unwritten.action == .place(fixture.displayArea) && fixture.ordinaryEffects.isEmpty)
        #expect(settlementSequences.count == 2 && Set(settlementSequences).count == 2)
        #expect(queuedHealth == 1 && fixture.effects.count == writesAtUnsubmitted)
        #expect(settlementSequences == settlementSequences.sorted())
        #expect(journal.pending == nil && journal.owned.count == 2 && !controller.coordinator.requiresRecovery)
        #expect(controller.session === session && session.qualifiedHiddenState != nil && fixture.revokes == 0)
        #expect(store.activeGroup(in: fixture.scope) == nil && fixture.metadataActive.isEmpty)
        fixture.beforeOrdinaryWrite = nil; fixture.beforeRead = nil; fixture.beforeHealth = nil
        try await activate(groups[2], controller, fixture)
        #expect(store.activeGroup(in: fixture.scope) == groups[2].id && fixture.focus == groups[2].members[0].windowHint)
        #expect(fixture.windows[groups[2].members[0].windowHint]?.frame == fixture.displayArea)
        try await controller.release()
        let returned = try readJournal(profile)
        #expect(returned.pending == nil && returned.owned.isEmpty && !controller.coordinator.requiresRecovery)
    }

    @Test(arguments: ["secondPhysicalWindowChange", "epochDuringFinalHealth"])
    func anUnsentTailCannotRetireItsPrefixAfterPhysicalOrEpochChange(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.metadataEnabled = true
        fixture.focus = groups[0].members[0].windowHint
        let controller = try await spacesController(profile, store, fixture)
        let session = try #require(controller.session)
        var queued = false, changed = false, reads = 0, queuedHealth = 0
        var unsent: StageWindowCommand?
        var writesAtUnsubmitted = 0
        fixture.beforeOrdinaryWrite = { command in
            guard case .place = command.action else { return }
            queued = true; unsent = command; writesAtUnsubmitted = fixture.effects.count
            throw UnsubmittedStageOrdinaryCommand(owner: session.owner, command: command)
        }
        fixture.beforeRead = { [unowned fixture] in
            guard queued, let unsent else { return }
            reads += 1
            if change == "secondPhysicalWindowChange", reads == 2 {
                fixture.windows[unsent.before.window]?.frame.x += 7
                changed = true
            }
        }
        fixture.beforeHealth = {
            guard queued else { return }
            queuedHealth += 1
            if change == "epochDuringFinalHealth" {
                controller.coordinator.invalidate()
                changed = true
            }
        }
        var failure: StageSwitchError?
        do {
            try await controller.activate(groups[0].id, member: nil, in: fixture.scope, consent: true,
                                          current: { !queued }, newerChoice: { queued })
        } catch { failure = error as? StageSwitchError }
        let pending = try #require(try readJournal(profile).pending)
        let last = try #require(pending.entries.last)
        let stillUnsent = last.intent == unsent?.intent && last.after == nil
        #expect(changed && reads >= 2 && failure != nil && failure != .superseded)
        if change == "secondPhysicalWindowChange" { #expect(reads == 2) }
        #expect(queuedHealth == (change == "epochDuringFinalHealth" ? 1 : 0))
        #expect(stillUnsent == (change == "secondPhysicalWindowChange"))
        #expect(fixture.effects.count == writesAtUnsubmitted && fixture.ordinaryEffects.isEmpty)
        #expect(controller.coordinator.requiresRecovery && session.isFrozen)
        #expect(store.activeGroup(in: fixture.scope) == nil && fixture.metadataActive.isEmpty)
        fixture.beforeOrdinaryWrite = nil; fixture.beforeRead = nil; fixture.beforeHealth = nil
    }

    @Test(arguments: ["primitive", "input", "authority", "owner", "command", "identity"])
    func anUnwrittenReceiptCannotHideAnActualWriteOrChangedAuthority(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.focus = groups[0].members[0].windowHint
        let controller = try await spacesController(profile, store, fixture)
        let owner = try #require(controller.session).owner
        var current = true, queued = false, attempted: StageWindowCommand?, settlementReads = 0
        fixture.beforeOrdinaryWrite = { [unowned fixture] command in
            guard case .place = command.action else { return }
            attempted = command; current = false; queued = change != "input"
            if change == "primitive" {
                // The first native step may have changed geometry even though
                // the full requested placement never finished. Its error stays
                // on the existing recovery path and supplies no zero-step proof.
                fixture.windows[command.before.window]?.frame.width -= 2
                fixture.ordinaryEffects.append(command.action)
                throw StageSwitchError.interrupted
            }
            if change == "authority" { fixture.health = false }
            let receiptOwner = change == "owner"
                ? StageEngineOwner(spacesCandidate: self.environment, generation: UUID(), evidence: UUID()) : owner
            let receiptCommand = change == "command"
                ? StageWindowCommand(intent: UUID(), group: command.group, member: command.member,
                    generation: command.generation, scope: command.scope, nativeID: command.nativeID,
                    action: command.action, before: command.before, restoring: command.restoring,
                    restoreFrame: command.restoreFrame) : command
            throw UnsubmittedStageOrdinaryCommand(owner: receiptOwner, command: receiptCommand)
        }
        fixture.beforeRead = { [unowned fixture] in
            guard change == "identity", let command = attempted else { return }
            settlementReads += 1
            guard settlementReads == 2, let original = fixture.windows[command.before.window] else { return }
            fixture.windows[original.window] = .init(window: original.window, lifetime: UUID(), frame: original.frame,
                                                     visibility: original.visibility, hiddenSpaceID: original.hiddenSpaceID)
        }
        var failure: StageSwitchError?
        do {
            try await controller.activate(groups[0].id, member: nil, in: fixture.scope, consent: true,
                                          current: { current }, newerChoice: { queued })
        } catch { failure = error as? StageSwitchError }
        let command = try #require(attempted)
        let pending = try #require(try readJournal(profile).pending)
        let last = try #require(pending.entries.last)
        #expect(failure != nil && failure != .superseded)
        #expect(last.intent == command.intent && last.after == nil && last.undoIntent == nil)
        #expect(controller.coordinator.requiresRecovery && controller.session?.isFrozen == true)
        #expect(store.activeGroup(in: fixture.scope) == nil)
        if change == "identity" { #expect(settlementReads == 2) }
        fixture.beforeOrdinaryWrite = nil; fixture.beforeRead = nil
    }

    @Test func aNewerSpacesChoiceStillSettlesBothPhysicalConfirmationsBeforeYielding() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        var queued = false, observations = 0
        fixture.afterVisibilityWrite = { queued = true }
        fixture.beforeRead = {
            guard queued, let entry = try? readJournal(profile).pending?.entries.last,
                  entry.action == .hide, entry.after == nil else { return }
            observations += 1
        }
        await #expect(throws: StageSwitchError.superseded) {
            try await controller.activate(groups[1].id, member: nil, in: fixture.scope, consent: true,
                                          current: { !queued }, newerChoice: { queued })
        }
        #expect(observations == 2 && fixture.effects.count == 1 && fixture.writtenReadbackIntents.count == 1)
        let journal = try readJournal(profile)
        #expect(journal.pending == nil && journal.owned.count == 1 && !controller.coordinator.requiresRecovery)
        #expect(store.activeGroup(in: fixture.scope) == nil)
        fixture.afterVisibilityWrite = nil; fixture.beforeRead = nil
        try await activate(groups[2], controller, fixture)
        try await controller.release()
    }

    @Test func aFailedSpacesRustReadbackCannotSupplyACoordinatedConfirmation() async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.afterVisibilityWrite = { [unowned fixture] in fixture.badReadback = groups[1].members[0].windowHint.number }
        var postReads = 0
        fixture.beforeRead = { [unowned fixture] in if !fixture.effects.isEmpty { postReads += 1 } }
        await #expect(throws: StageSwitchError.incomplete) { try await activate(groups[0], controller, fixture) }
        #expect(fixture.effects.count == 1 && fixture.writtenReadbackIntents.count == 1 && postReads == 0)
        #expect(controller.session?.isFrozen == true && controller.coordinator.requiresRecovery)
        let journal = try readJournal(profile)
        #expect(store.activeGroup(in: fixture.scope) == nil && journal.pending?.entries.last?.after == nil)
    }

    @Test(arguments: [StageWindowBackend.spaces, .corner])
    func publicAndRestoringDispatchKeepTheirOwnReadsAndReturnNoCoordinatedSample(_ backend: StageWindowBackend) async throws {
        let (_, fixture, _, focus) = try await focusPreflight()
        let owner = backend == .spaces
            ? StageEngineOwner(spacesCandidate: environment, generation: fixture.epoch, evidence: UUID())
            : StageEngineOwner(qualification: qualification(.corner), generation: fixture.epoch)
        let session = StageEngineSession(owner: owner, witness: fixture, transport: fixture)
        fixture.metadataEnabled = true
        session.intentIsCurrent = { true }
        let baseline = try await session.read(fixture.scope)
        let hide = StageWindowCommand(intent: UUID(), group: focus.group, member: focus.member, generation: owner.generation,
            scope: fixture.scope, nativeID: baseline.nativeID, action: .hide, before: focus.before, restoring: false, restoreFrame: nil)
        try await session.dispatch(hide)
        #expect(fixture.sequence - baseline.sequence == (backend == .spaces ? 3 : 4))
        let hidden = try #require(fixture.windows[hide.before.window]), boundary = fixture.sequence
        let restore = StageWindowCommand(intent: UUID(), group: hide.group, member: hide.member, generation: owner.generation,
            scope: fixture.scope, nativeID: baseline.nativeID, action: .show, before: hidden, restoring: true, restoreFrame: hide.before.frame)
        let result = try await session.dispatch(restore, coordinatedPreflight: nil)
        #expect(result == nil && fixture.sequence - boundary == 2)
        #expect(fixture.windows[hide.before.window] == hide.before && fixture.writtenReadbackIntents.count == 2)
        #expect(fixture.metadataActive.isEmpty)
        let purposes = fixture.metadataEvents.filter { $0.phase == "begin" }.compactMap { $0.scope?.purpose }
        #expect(purposes == (backend == .spaces ? [.hide, .restoreShow] : []))
    }

    @Test func oneMetadataScopeCoversThePrimitiveAndBothConfirmationsUntilItsWALAfterImage() async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        var sealed = 0, committedScopes = Set<StageMetadataReadScope>()
        fixture.beforeMetadataEnd = { scope in
            guard scope.purpose == .hide || scope.purpose == .show else { return }
            let journal = try? readJournal(profile)
            if journal?.pending == nil {
                #expect(store.activeGroup(in: fixture.scope) != nil)
                committedScopes.insert(scope)
            } else { #expect(journal?.pending?.entries.last?.after != nil) }
            sealed += 1
        }
        try await activate(groups[0], controller, fixture)
        try await activate(groups[1], controller, fixture)
        let scopes = fixture.metadataEvents.filter { $0.phase == "begin" }.compactMap(\.scope)
        let focus = try #require(scopes.first { $0.purpose == .focusConfirmation })
        #expect(scopes.filter { $0.purpose == .focusConfirmation }.count == 1)
        #expect(fixture.metadataEvents.filter { $0.scope == focus }.map(\.phase) == ["begin", "read", "read", "end"])
        let preparation = try #require(scopes.first { $0.purpose == .focusPreparation })
        let preparationPhases = fixture.metadataEvents.filter { $0.scope == preparation }.map(\.phase)
        #expect(preparationPhases == ["begin", "read", "end"])
        let visibility = scopes.filter { $0.purpose == .show || $0.purpose == .hide }
        #expect(visibility.count == 3 && Set(scopes).count == 5 && sealed == 3 && fixture.metadataActive.isEmpty)
        for scope in visibility {
            let phases = fixture.metadataEvents.filter { $0.scope == scope }.map(\.phase)
            #expect(phases.first == "begin" && phases.last == "end")
            // Normal visibility shares the activation's entry/final HEALTH;
            // the primitive still keeps its own read and Rust READBACK scope.
            #expect(!phases.contains("op6") && phases.filter { $0 == "op2" }.count == 1)
            #expect(phases.filter { $0 == "read" }.count == (committedScopes.contains(scope) ? 4 : 3))
            let write = try #require(phases.firstIndex { $0 == "op3" || $0 == "op4" })
            #expect(phases[..<write].contains("read"))
            #expect(phases[phases.index(after: write)...].filter { $0 == "read" }.count == (committedScopes.contains(scope) ? 3 : 2))
        }
        #expect(committedScopes.count == 2)
        #expect(fixture.metadataEvents.filter { ["op3", "op4"].contains($0.phase) }.allSatisfy { $0.scope != nil })
        fixture.beforeMetadataEnd = nil
        try await controller.release()
        #expect(fixture.metadataActive.isEmpty)
    }

    @Test(arguments: ["newSelection", "focus", "memberFrame", "generation"])
    func theSecondPostFocusReadsEveryMemberAndRequiresTheOriginalSelection(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        let target = groups[1].members[0].windowHint, bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        var current = true, reads = 0
        var permitsBoundary: (@MainActor () -> Bool)?
        fixture.ordinaryBoundary = { [unowned fixture] command, scope, matches in
            #expect(scope.purpose == .focusConfirmation && fixture.metadataActive == [scope])
            #expect(command.action == .focus && command.before.window == target && fixture.ordinaryCommands.last == command)
            #expect(matches())
            permitsBoundary = matches
        }
        fixture.beforeRead = { [unowned fixture, unowned controller] in
            guard fixture.metadataActive.first?.purpose == .focusConfirmation else { return }
            reads += 1
            guard reads == 2 else { return }
            switch change {
            case "newSelection": current = false
            case "focus": fixture.focus = bystander
            case "memberFrame": fixture.windows[bystander]?.frame.x += 8
            default: controller.invalidate()
            }
            if change == "newSelection" || change == "generation" { #expect(permitsBoundary?() == false) }
        }
        await #expect(throws: (any Error).self) {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                                          consent: true, current: { current }, newerChoice: { !current })
        }
        #expect(permitsBoundary != nil && reads == 2 && fixture.metadataActive.isEmpty)
        #expect(fixture.ordinaryCommands.filter { $0.action == .focus && $0.before.window == target }.count == 1)
        #expect(store.activeGroup(in: fixture.scope) != groups[1].id)
        fixture.beforeRead = nil; fixture.ordinaryBoundary = nil
    }

    @Test(arguments: ["unscoped", "scoped-fallback", "retained-minimize-context"])
    func finalVisibilityBatchUsesItsConfirmedPairOnlyWithTheOriginalMinimizeContext(_ boundary: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        let originals = fixture.windows
        let scoped = boundary != "unscoped", retainsMinimization = boundary == "retained-minimize-context"
        fixture.metadataEnabled = scoped
        var arms = 0, ends = 0
        if retainsMinimization {
            let session = try #require(controller.session)
            session.armFinalMinimizationRead = { baseline, metadata in
                arms += 1
                #expect(baseline.sequence == fixture.sequence && fixture.metadataActive == [metadata])
                #expect((try? readJournal(profile))?.pending?.entries.last?.after != nil)
                return StageFinalMinimizationRead(current: { fixture.metadataActive.contains(metadata) }, begin: {
                    Issue.record("An ordinary stable switch must not start a minimization probe")
                    return nil
                }, end: { ends += 1 })
            }
        }
        var sequences = [UInt64](), scopes = [StageMetadataReadScope?](), afterImages = [Bool]()
        var committedBeforeRelease = false
        fixture.beforeRead = { [unowned fixture] in
            guard fixture.effects.count == 1 else { return }
            sequences.append(fixture.sequence + 1)
            scopes.append(fixture.metadataActive.first)
            afterImages.append((try? readJournal(profile))?.pending?.entries.last?.after != nil)
        }
        fixture.beforeMetadataEnd = { scope in
            guard scope.purpose == .hide else { return }
            committedBeforeRelease = (try? readJournal(profile))?.pending == nil &&
                store.activeGroup(in: fixture.scope) == groups[0].id
        }
        try await activate(groups[0], controller, fixture)
        #expect(sequences.count == (retainsMinimization ? 2 : (scoped ? 3 : 5)))
        #expect(sequences == sequences.sorted() && Set(sequences).count == sequences.count)
        // The primitive still has two independent reads before its durable
        // after-image. Final reuse removes no primitive or native READBACK.
        #expect(Array(afterImages.prefix(2)) == [false, false])
        #expect(afterImages.dropFirst(2).allSatisfy { $0 })
        #expect(fixture.writtenReadbackIntents.count == 1)
        if scoped {
            let scope = try #require(scopes.first ?? nil)
            #expect(scopes.allSatisfy { $0 == scope } && committedBeforeRelease)
        } else { #expect(scopes.allSatisfy { $0 == nil } && !committedBeforeRelease) }
        #expect(fixture.effects.map(\.0) == [3] && fixture.ordinaryEffects.isEmpty)
        #expect(store.activeGroup(in: fixture.scope) == groups[0].id && fixture.metadataActive.isEmpty)
        #expect(try readJournal(profile).pending == nil)
        #expect(arms == (retainsMinimization ? 1 : 0) && ends == arms)
        fixture.beforeRead = nil; fixture.beforeMetadataEnd = nil
        try await controller.release()
        #expect(fixture.windows == originals && !controller.holdsWindowDispatch)
    }

    @Test(arguments: ["stale", "bystander", "focus", "lifetime", "permission", "owner", "wal"])
    func theFallbackThirdSelectionReadCannotReuseOrCommitChangedEvidence(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        let bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        let journalURL = profile.appendingPathComponent("stage-visibility-v1.json")
        var postReads = 0, injected = false, external: Data?
        fixture.beforeRead = { [unowned fixture, unowned controller] in
            guard fixture.effects.count == 1, !injected else { return }
            postReads += 1
            guard postReads == 3 else { return }
            injected = true
            #expect(fixture.metadataActive.count == 1)
            #expect((try? readJournal(profile))?.pending?.entries.last?.after != nil)
            #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit == false)
            switch change {
            case "stale": fixture.sequence -= 1
            case "bystander": fixture.windows[bystander]?.frame.x += 15
            case "focus": fixture.focus = bystander
            case "lifetime":
                if let old = fixture.windows[bystander] {
                    fixture.windows[bystander] = .init(window: old.window, lifetime: UUID(), frame: old.frame, visibility: old.visibility)
                }
            case "permission": fixture.health = false
            case "owner": controller.invalidate()
            default:
                if var bytes = try? Data(contentsOf: journalURL) {
                    bytes.append(0x20); external = bytes
                    try? bytes.write(to: journalURL, options: .atomic)
                }
            }
        }
        await #expect(throws: (any Error).self) { try await activate(groups[0], controller, fixture) }
        #expect(injected && postReads == 3 && fixture.metadataActive.isEmpty)
        #expect(store.activeGroup(in: fixture.scope) == nil)
        #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit != true)
        if let external { #expect(try Data(contentsOf: journalURL) == external) }
        fixture.beforeRead = nil
    }

    @Test(arguments: ["superseded", "owner", "wal", "scope", "member", "handoff"])
    func finalBatchRechecksAuthorityAndDurableWALAfterTheLastHealthAwait(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        var postReads = 0, injected = false, current = true, originalHandoff = true, external: Data?
        let session = try #require(controller.session)
        session.armFinalMinimizationRead = { _, metadata in
            StageFinalMinimizationRead(current: { originalHandoff && fixture.metadataActive.contains(metadata) },
                begin: { nil }, end: {})
        }
        let journalURL = profile.appendingPathComponent("stage-visibility-v1.json")
        fixture.beforeRead = { [unowned fixture] in if fixture.effects.count == 1 { postReads += 1 } }
        fixture.beforeHealth = { [unowned fixture, unowned controller] in
            guard postReads == 2, !injected else { return }
            injected = true
            #expect(fixture.metadataActive.count == 1)
            #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit == false)
            switch change {
            case "superseded": current = false
            case "owner": controller.invalidate()
            case "scope": fixture.cancelMetadataReadScopes()
            case "member": fixture.canManage = false
            case "handoff": originalHandoff = false
            default:
                if var bytes = try? Data(contentsOf: journalURL) {
                    bytes.append(0x20); external = bytes
                    try? bytes.write(to: journalURL, options: .atomic)
                }
            }
        }
        await #expect(throws: (any Error).self) {
            try await controller.activate(groups[0].id, member: groups[0].members[0].id, in: fixture.scope,
                consent: true, current: { current }, newerChoice: { !current })
        }
        #expect(injected && fixture.metadataActive.isEmpty && store.activeGroup(in: fixture.scope) == nil)
        #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit != true)
        if let external { #expect(try Data(contentsOf: journalURL) == external) }
        fixture.beforeRead = nil; fixture.beforeHealth = nil
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true], [false, true])
    func aNewChoiceDuringFinalHealthRetiresOnlyTheFullyVerifiedScopedPrefix(_ attested: Bool, _ retainsMinimization: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        let session = try #require(controller.session), originals = fixture.windows
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        fixture.attestsMetadataScope = attested
        if retainsMinimization {
            session.armFinalMinimizationRead = { _, metadata in
                StageFinalMinimizationRead(current: { fixture.metadataActive.contains(metadata) }, begin: { nil }, end: {})
            }
        }
        let finalReads = attested && retainsMinimization ? 2 : 3
        // This warm selection really SHOWs the formerly held member, focuses
        // it, and finally HIDEs the outgoing member before entering the gate.
        let finalWriteCount = fixture.effects.count + 2
        var current = true, sequences = [UInt64](), scopes = [StageMetadataReadScope?]()
        var afterImages = [Bool](), retiredBeforeScopeEnd = false
        let entered = AsyncStream<Void>.makeStream()
        var release: CheckedContinuation<Void, Never>?
        fixture.beforeRead = { [unowned fixture] in
            guard fixture.effects.count == finalWriteCount else { return }
            sequences.append(fixture.sequence + 1); scopes.append(fixture.metadataActive.first)
            afterImages.append((try? readJournal(profile))?.pending?.entries.last?.after != nil)
        }
        fixture.duringHealth = {
            guard sequences.count == finalReads else { return }
            await withCheckedContinuation { continuation in
                release = continuation; entered.continuation.yield(())
            }
        }
        fixture.beforeMetadataEnd = { scope in
            guard scope.purpose == .hide, fixture.effects.count == finalWriteCount else { return }
            retiredBeforeScopeEnd = (try? readJournal(profile))?.pending == nil &&
                store.activeGroup(in: fixture.scope) == nil
        }
        let action = Task {
            defer { entered.continuation.finish() }
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, current: { current }, newerChoice: { !current })
        }
        defer { release?.resume(); action.cancel(); entered.continuation.finish() }
        var starts = entered.stream.makeAsyncIterator()
        _ = try #require(await starts.next())
        let pending = try #require(readJournal(profile).pending), finalScope = try #require(fixture.metadataActive.first)
        #expect(sequences.count == finalReads && pending.entries.allSatisfy { $0.after != nil })
        #expect(!pending.verifiedDirectoryCommit && store.activeGroup(in: fixture.scope) == groups[0].id)
        let owned = try readJournal(profile).owned, healthAtGate = fixture.healthCalls
        let writesAtGate = fixture.effects.count, ordinaryAtGate = fixture.ordinaryEffects.count
        current = false
        let continuation = release; release = nil; continuation?.resume()
        await #expect(throws: StageSwitchError.superseded) { try await action.value }
        #expect(sequences.count == finalReads + (attested ? 0 : 2))
        #expect(Set(sequences).count == sequences.count && sequences == sequences.sorted())
        #expect(Array(afterImages.prefix(2)) == [false, false] && afterImages.dropFirst(2).allSatisfy { $0 })
        #expect(scopes.prefix(finalReads).allSatisfy { $0 == finalScope })
        #expect(fixture.healthCalls == healthAtGate + (attested ? 0 : 1))
        #expect(retiredBeforeScopeEnd == attested && fixture.metadataActive.isEmpty)
        #expect(fixture.effects.count == writesAtGate && fixture.ordinaryEffects.count == ordinaryAtGate)
        #expect(try readJournal(profile).owned == owned && readJournal(profile).pending == nil)
        #expect(store.activeGroup(in: fixture.scope) == nil && !controller.coordinator.requiresRecovery)
        #expect(controller.session === session && session.qualifiedHiddenState == .stageSpace)
        fixture.beforeRead = nil; fixture.duringHealth = nil; fixture.beforeMetadataEnd = nil
        // A saved SHOW prefix is never a new write permit. Even the same held
        // member needs a subsequent distinct sample matching the full roster.
        let fresh = try await session.read(fixture.scope)
        let member = groups[1].members[0], lifetime = try #require(fresh.windows[member.windowHint]?.lifetime)
        #expect(fresh.sequence > (sequences.last ?? 0))
        #expect(controller.coordinator.confirmsYieldedHeldMember(group: groups[1].id, member: member.id,
            window: member.windowHint, lifetime: lifetime, owner: session.owner, observed: fresh))
        var changed = fresh.windows
        let bystander = try #require(changed.keys.first { $0.number == 3 })
        changed[bystander]?.frame.x += 10
        let different = StageWindowSample(scope: fresh.scope, generation: fresh.generation, sequence: fresh.sequence + 1,
            workArea: fresh.workArea, windows: changed, focus: fresh.focus, nativeID: fresh.nativeID, frontToBack: fresh.frontToBack)
        #expect(!controller.coordinator.confirmsYieldedHeldMember(group: groups[1].id, member: member.id,
            window: member.windowHint, lifetime: lifetime, owner: session.owner, observed: different))
        try await controller.activate(groups[1].id, member: member.id, in: fixture.scope, consent: true,
            resumingFrom: fresh, current: { true })
        #expect(store.activeGroup(in: fixture.scope) == groups[1].id && fixture.effects.count == writesAtGate)
        try await controller.release()
        #expect(fixture.windows == originals && !controller.holdsWindowDispatch)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["scope", "owner", "permission", "member", "wal", "directory", "cancel", "minimized"])
    func changedAuthorityDuringFinalHealthCannotRetireUsingTheEarlierProof(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        var current = true, postReads = 0, retiredInOriginalScope = false
        let entered = AsyncStream<Void>.makeStream()
        var release: CheckedContinuation<Void, Never>?
        fixture.beforeRead = { [unowned fixture] in if fixture.effects.count == 1 { postReads += 1 } }
        fixture.duringHealth = {
            guard postReads == 3 else { return }
            await withCheckedContinuation { continuation in
                release = continuation; entered.continuation.yield(())
            }
        }
        fixture.beforeMetadataEnd = { _ in retiredInOriginalScope = (try? readJournal(profile))?.pending == nil }
        let action = Task {
            defer { entered.continuation.finish() }
            try await controller.activate(groups[0].id, member: groups[0].members[0].id, in: fixture.scope,
                consent: true, current: { current }, newerChoice: { !current })
        }
        defer { release?.resume(); action.cancel(); entered.continuation.finish() }
        var starts = entered.stream.makeAsyncIterator()
        _ = try #require(await starts.next())
        let owned = try readJournal(profile).owned, healthAtGate = fixture.healthCalls
        let journalURL = profile.appendingPathComponent("stage-visibility-v1.json")
        var external: Data?
        current = false
        switch change {
        case "scope": fixture.cancelMetadataReadScopes()
        case "owner": controller.invalidate()
        case "permission": fixture.health = false
        case "member": fixture.canManage = false
        case "wal":
            var data = try Data(contentsOf: journalURL); data.append(0x20); external = data
            try data.write(to: journalURL, options: .atomic)
        case "directory": try store.rename(groups[0], in: fixture.scope, to: "New name")
        case "cancel": action.cancel()
        default: controller.session?.minimizationPending = { true }
        }
        let continuation = release; release = nil; continuation?.resume()
        await #expect(throws: (any Error).self) { try await action.value }
        #expect(!retiredInOriginalScope && fixture.metadataActive.isEmpty)
        #expect(fixture.effects.map(\.0) == [3] && fixture.ordinaryEffects.isEmpty)
        #expect(store.activeGroup(in: fixture.scope) == nil)
        #expect(try readJournal(profile).owned == owned)
        if change == "scope" || change == "directory" {
            // Both may still retire through the original two fresh observations
            // and a second health query, outside the withdrawn/changed proof.
            #expect(postReads == 5 && fixture.healthCalls == healthAtGate + 1)
            #expect(try readJournal(profile).pending == nil)
        } else {
            #expect(try readJournal(profile).pending != nil && readJournal(profile).pending?.verifiedDirectoryCommit == false)
            #expect(fixture.healthCalls == healthAtGate)
        }
        if let external { #expect(try Data(contentsOf: journalURL) == external) }
        fixture.beforeRead = nil; fixture.duringHealth = nil; fixture.beforeMetadataEnd = nil
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func supersedingDuringTheThirdReadStillRequiresTheOriginalFreshHandoff(_ changed: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        var current = true, postReads = 0, retiredInOriginalScope = false
        let entered = AsyncStream<Void>.makeStream()
        var release: CheckedContinuation<Void, Never>?
        fixture.beforeRead = { [unowned fixture] in if fixture.effects.count == 1 { postReads += 1 } }
        fixture.duringRead = {
            guard postReads == 3 else { return }
            await withCheckedContinuation { continuation in
                release = continuation; entered.continuation.yield(())
            }
        }
        fixture.beforeMetadataEnd = { _ in retiredInOriginalScope = (try? readJournal(profile))?.pending == nil }
        let action = Task {
            defer { entered.continuation.finish() }
            try await controller.activate(groups[0].id, member: groups[0].members[0].id, in: fixture.scope,
                consent: true, current: { current }, newerChoice: { !current })
        }
        defer { release?.resume(); action.cancel(); entered.continuation.finish() }
        var starts = entered.stream.makeAsyncIterator()
        _ = try #require(await starts.next())
        let healthAtGate = fixture.healthCalls
        current = false
        if changed {
            let bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
            fixture.windows[bystander]?.frame.x += 10
        }
        let continuation = release; release = nil; continuation?.resume()
        await #expect(throws: (any Error).self) { try await action.value }
        #expect(!retiredInOriginalScope && fixture.metadataActive.isEmpty)
        #expect(postReads == (changed ? 3 : 5))
        #expect(fixture.healthCalls == healthAtGate + (changed ? 0 : 1))
        #expect(try (readJournal(profile).pending != nil) == changed)
        #expect(store.activeGroup(in: fixture.scope) == nil)
        #expect(fixture.effects.map(\.0) == [3] && fixture.ordinaryEffects.isEmpty)
        fixture.beforeRead = nil; fixture.duringRead = nil; fixture.beforeMetadataEnd = nil
    }

    @Test func aTransientFirstPostStackUsesFreshFinalReadsInsteadOfReusingTheUnsettledSample() async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let keys = groups.map { $0.members[0].windowHint }
        func live(_ key: NativeSpaceWindow) throws -> StageGroupWindow {
            let state = try #require(fixture.windows[key])
            return .init(display: fixture.scope.display, identity: key, lifetime: state.lifetime, nativeSpace: fixture.scope.nativeSpace)
        }
        try store.join(live(keys[1]), to: live(keys[0]))
        let mixed = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
        let expected = [keys[0], keys[1]], others = fixture.windows.keys.filter { !expected.contains($0) }
        fixture.stacking = expected + others
        fixture.metadataEnabled = true
        let controller = try await spacesController(profile, store, fixture)
        var postReads = 0
        fixture.beforeRead = { [unowned fixture] in
            guard fixture.effects.count == 1 else { return }
            postReads += 1
            fixture.stacking = (postReads == 1 ? Array(expected.reversed()) : expected) + others
            if postReads > 2 { #expect(fixture.metadataActive.isEmpty) }
        }
        try await controller.activate(mixed.id, member: groups[0].members[0].id, in: fixture.scope, consent: true, current: { true })
        #expect(postReads == 5 && fixture.ordinaryEffects.isEmpty && fixture.stacking == expected + others)
        #expect(store.activeGroup(in: fixture.scope) == mixed.id && fixture.metadataActive.isEmpty)
        fixture.beforeRead = nil
        try await controller.release()
    }

    @Test(arguments: ["unscoped", "scoped", "continuation", "coldContinuation", "desktopColdContinuation"], [false, true])
    func aRequiredLayoutWriteKeepsTheFinalChecksAfterTheActualPlacement(_ route: String, _ inset: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        // A pending first layout requires a real placement. A stale stored frame
        // must no longer override a window the user has already arranged onscreen.
        fixture.automaticLayoutArea = fixture.displayArea
        let scoped = route != "unscoped"
        fixture.metadataEnabled = scoped
        let controller = try await spacesController(profile, store, fixture)
        let target = groups[0].members[0].windowHint
        var actualFrame = fixture.displayArea
        if inset { actualFrame.height -= 1 }
        if route == "continuation" || route == "coldContinuation" || route == "desktopColdContinuation" {
            let cold = route != "continuation"
            fixture.activeChannel = true
            if !cold { try await activate(groups[1], controller, fixture) }
            if route == "desktopColdContinuation" {
                fixture.focus = nil; fixture.nativeFocusEndpoint = .finderDesktop(pid: 77, birth: 770)
            }
            fixture.continuationEnabled = true
            let original = try #require(fixture.windows[target])
            let startingSequence = fixture.sequence, startingCommands = fixture.ordinaryCommands.count
            var postSequences = [UInt64](), sealedBeforePlacement = false, finalHealthReads = 0
            func placements() -> [StageWindowCommand] {
                fixture.ordinaryCommands.dropFirst(startingCommands).filter {
                    guard $0.before.window == target else { return false }
                    if case .place = $0.action { return true }
                    return false
                }
            }
            fixture.beforeOrdinaryWrite = { command in
                guard case .place = command.action else { return }
                let entries = try readJournal(profile).pending?.entries ?? []
                sealedBeforePlacement = entries.last?.intent == command.intent && entries.last?.after == nil &&
                    entries.dropLast().allSatisfy { $0.after != nil } && command.before.frame == original.frame
                #expect(sealedBeforePlacement && command.before.window == target)
                #expect(fixture.expectedFocuses[command.intent] == target && fixture.coordinatedReadbacks[command.intent] == true)
            }
            fixture.afterOrdinaryWrite = { command in
                if command.action == .focus, route == "desktopColdContinuation" {
                    fixture.nativeFocusEndpoint = .window(command.before.window)
                }
                if case .place = command.action { fixture.windows[target]?.frame = actualFrame }
            }
            fixture.beforeRead = {
                guard placements().count == 1 else { return }
                postSequences.append(fixture.sequence + 1)
                #expect((try? readJournal(profile))?.pending?.entries.last?.after?.frame == actualFrame)
            }
            fixture.beforeHealth = {
                guard placements().count == 1 else { return }
                finalHealthReads = postSequences.count
                #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit == false)
            }
            try await activate(groups[0], controller, fixture)
            #expect(sealedBeforePlacement && placements().count == 1 && fixture.sequence == startingSequence + (cold ? 3 : 2))
            #expect(postSequences.count == 1 && finalHealthReads == 1)
            #expect(fixture.placementTerminalObservations.count == 1 && fixture.placementTerminalObservations[0].frame == actualFrame)
            #expect(fixture.metadataActive.isEmpty && fixture.continuationToken == nil)
            let committed = try readJournal(profile)
            #expect(store.activeGroup(in: fixture.scope) == groups[0].id && committed.pending == nil)
            let saved = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
            #expect(saved.needsAutomaticLayout != true && saved.members[0].layout == StageGroupWindow.relativeFrame(actualFrame, in: fixture.displayArea))
            fixture.beforeRead = nil; fixture.beforeHealth = nil
            fixture.beforeOrdinaryWrite = nil; fixture.afterOrdinaryWrite = nil
            var manuallyArranged = actualFrame; manuallyArranged.width -= 20
            fixture.windows[target]?.frame = manuallyArranged
            let completedPlacements = placements().count
            // In the cold route the other group still needs its own first layout.
            // Only this target must retain its manual frame without another PLACE.
            try await activate(groups[1], controller, fixture)
            try await activate(groups[0], controller, fixture)
            #expect(placements().count == completedPlacements)
            #expect(fixture.windows[target]?.frame == manuallyArranged)
            try await controller.release()
            return
        }
        var sealedBeforePlacement = false, committedInPostScope = false, finalHealthReads = 0
        var postSequences = [UInt64](), postScopes = [StageMetadataReadScope?](), afterImages = [Bool]()
        var permitsBoundary: (@MainActor () -> Bool)?
        fixture.ordinaryBoundary = { [unowned fixture] command, scope, matches in
            let matchesOriginalWrite = command.action == .place(fixture.displayArea) && command.before.window == target &&
                fixture.ordinaryCommands.last == command && scope.purpose == .placementConfirmation && matches()
            #expect(matchesOriginalWrite)
            permitsBoundary = matches
        }
        fixture.beforeRead = { [unowned fixture] in
            guard fixture.ordinaryEffects.count == 1 else { return }
            // Native PLACE may return an inward pixel adjustment. Both complete
            // post-write reads must independently observe the same actual frame.
            if postSequences.isEmpty { fixture.windows[target]?.frame = actualFrame }
            postSequences.append(fixture.sequence + 1); postScopes.append(fixture.metadataActive.first)
            afterImages.append((try? readJournal(profile))?.pending?.entries.last?.after != nil)
            if scoped {
                let originalBoundaryIsCurrent = permitsBoundary?() == true
                #expect(originalBoundaryIsCurrent)
            }
        }
        fixture.beforeHealth = { [unowned fixture] in
            guard fixture.ordinaryEffects.count == 1 else { return }
            finalHealthReads = postSequences.count
            #expect((try? readJournal(profile))?.pending?.entries.last?.after?.frame == actualFrame)
            #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit == false)
            // Sealing the actual after-image revokes the read-sharing offer;
            // final health cannot carry it into another primitive or job.
            if scoped {
                let originalBoundaryWasConsumed = permitsBoundary?() == false
                #expect(originalBoundaryWasConsumed)
            }
        }
        fixture.beforeMetadataEnd = { scope in
            if scope.purpose == .hide {
                sealedBeforePlacement = (try? readJournal(profile))?.pending?.entries.last?.after != nil &&
                    store.activeGroup(in: fixture.scope) == nil && fixture.ordinaryEffects.isEmpty
            } else if scope.purpose == .placementConfirmation, fixture.ordinaryEffects.count == 1 {
                committedInPostScope = (try? readJournal(profile))?.pending == nil &&
                    store.activeGroup(in: fixture.scope) == groups[0].id
            }
        }
        try await activate(groups[0], controller, fixture)
        #expect(sealedBeforePlacement == scoped && committedInPostScope == scoped && fixture.metadataActive.isEmpty)
        #expect(fixture.ordinaryEffects == [.place(fixture.displayArea)])
        #expect(postSequences.count == (scoped ? 2 : 5) && finalHealthReads == postSequences.count)
        #expect(zip(postSequences, postSequences.dropFirst()).allSatisfy { $0.0 < $0.1 })
        #expect(Array(afterImages.prefix(2)) == [false, false])
        #expect(afterImages.dropFirst(2).allSatisfy { $0 })
        if scoped {
            let postScope = try #require(postScopes.first ?? nil)
            #expect(postScope.purpose == .placementConfirmation && postScopes.allSatisfy { $0 == postScope })
        } else { #expect(postScopes.allSatisfy { $0 == nil }) }
        let journal = try readJournal(profile)
        #expect(store.activeGroup(in: fixture.scope) == groups[0].id && journal.pending == nil)
        let saved = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
        #expect(saved.members[0].layout == StageGroupWindow.relativeFrame(actualFrame, in: fixture.displayArea))
        fixture.beforeRead = nil; fixture.beforeHealth = nil; fixture.beforeMetadataEnd = nil; fixture.ordinaryBoundary = nil
        try await controller.release()
    }

    @Test(arguments: ["frame", "focus", "input", "unconfirmedInput", "partialWriter"], [false, true])
    func aPlacementPairCannotCommitAfterTheOriginalWindowOrInputChanges(_ change: String, _ continuing: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.metadataEnabled = true; fixture.activeChannel = continuing || change == "unconfirmedInput"
        let controller = try await spacesController(profile, store, fixture)
        if continuing {
            try await activate(groups[1], controller, fixture)
            fixture.continuationEnabled = true
        }
        let target = groups[0].members[0].windowHint
        let bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        let startingCommands = fixture.ordinaryCommands.count
        let originalFrame = try #require(fixture.windows[target]?.frame)
        func placements() -> [StageWindowCommand] {
            fixture.ordinaryCommands.dropFirst(startingCommands).filter { if case .place = $0.action { return true }; return false }
        }
        var postReads = 0, current = true
        fixture.beforeRead = { [unowned fixture] in
            guard placements().count == 1 else { return }
            postReads += 1
            // A throwing writer has no completed PLACE confirmation scope or
            // after-image. Its recovery read must not inject another failure.
            if change == "partialWriter" {
                #expect((try? readJournal(profile))?.pending?.entries.last?.after == nil)
                return
            }
            guard postReads == (continuing ? 1 : 2) else { return }
            #expect(fixture.metadataActive.first?.purpose == (continuing ? .witness : .placementConfirmation))
            #expect(((try? readJournal(profile))?.pending?.entries.last?.after != nil) == continuing)
            switch change {
            case "frame": fixture.windows[target]?.frame.height -= 2
            case "focus": fixture.focus = bystander
            default: current = false
            }
        }
        fixture.duringRead = {
            // Revoking input at the start of a read does not itself make that
            // read fail. An unavailable completion read must remain unavailable even
            // if a completed PLACE permits a fresh read-only completion attempt.
            if change == "unconfirmedInput", (continuing ? postReads >= 1 : postReads == 2) { throw StageSwitchError.interrupted }
        }
        fixture.afterOrdinaryWrite = { command in
            guard change == "partialWriter", case .place = command.action else { return }
            fixture.windows[target]?.frame.width -= 9
            throw StageSwitchError.incomplete
        }
        await #expect(throws: (any Error).self) {
            try await controller.activate(groups[0].id, member: groups[0].members[0].id, in: fixture.scope,
                consent: true, preparation: nil, current: { current },
                inputChanged: { change == "unconfirmedInput" && !current })
        }
        if change == "partialWriter" { #expect(postReads < 2) }
        else { #expect(continuing ? postReads >= 1 : postReads == 2) }
        #expect(fixture.metadataActive.isEmpty && store.activeGroup(in: fixture.scope) != groups[0].id)
        #expect(placements().map(\.action) == [.place(fixture.displayArea)])
        #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit != true)
        if change == "unconfirmedInput" || change == "partialWriter" {
            let journal = try readJournal(profile)
            let pending = try #require(journal.pending)
            let entry = try #require(pending.entries.last)
            #expect(entry.action == .place(fixture.displayArea) && entry.before.frame == originalFrame && !pending.verifiedDirectoryCommit)
            #expect((entry.after != nil) == (continuing && change != "partialWriter"))
            #expect(controller.coordinator.requiresRecovery)
        }
        fixture.beforeRead = nil; fixture.duringRead = nil; fixture.afterOrdinaryWrite = nil
    }

    @Test func aSuccessfulPlacementPairSealsBeforeCompletingInputInterruptionReadOnly() async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.metadataEnabled = true; fixture.activeChannel = true
        let controller = try await spacesController(profile, store, fixture)
        let target = groups[0].members[0].windowHint
        var current = true, sealedAtScopeEnd = false
        var postSequences = [UInt64](), writesAtInput: Int?, ordinaryAtInput: Int?
        var completionHealthReads = 0, renewals = 0
        fixture.beforeRead = { [unowned fixture] in
            guard fixture.ordinaryEffects.count == 1 else { return }
            postSequences.append(fixture.sequence + 1)
            let entry = (try? readJournal(profile))?.pending?.entries.last
            if postSequences.count == 2 {
                #expect(fixture.metadataActive.first?.purpose == .placementConfirmation)
                #expect(entry?.action == .place(fixture.displayArea) && entry?.after == nil)
                current = false
                writesAtInput = fixture.effects.count; ordinaryAtInput = fixture.ordinaryCommands.count
                // The read still returns its real unchanged sample. Its completed
                // pair may seal the after-image before only final commit is stopped.
            } else if postSequences.count > 2 {
                #expect(sealedAtScopeEnd && fixture.metadataActive.isEmpty)
                #expect(entry?.after == fixture.windows[target])
            }
        }
        fixture.beforeMetadataEnd = { [unowned fixture] scope in
            guard scope.purpose == .placementConfirmation else { return }
            sealedAtScopeEnd = (try? readJournal(profile))?.pending?.entries.last?.after == fixture.windows[target]
            #expect(postSequences.count == 2 && sealedAtScopeEnd && store.activeGroup(in: fixture.scope) == nil)
        }
        fixture.beforeHealth = { [unowned fixture] in
            guard !current else { return }
            completionHealthReads = postSequences.count
            #expect(sealedAtScopeEnd && fixture.metadataActive.isEmpty)
            #expect((try? readJournal(profile))?.pending?.entries.last?.after == fixture.windows[target])
        }
        try await controller.activate(groups[0].id, member: groups[0].members[0].id, in: fixture.scope,
            consent: true, preparation: nil, current: { current }, inputChanged: { !current },
            renewInput: { renewals += 1; return false })
        #expect(sealedAtScopeEnd && fixture.metadataActive.isEmpty && store.activeGroup(in: fixture.scope) == groups[0].id)
        #expect(renewals == 0 && fixture.effects.count == writesAtInput && fixture.ordinaryCommands.count == ordinaryAtInput)
        #expect(fixture.ordinaryEffects == [.place(fixture.displayArea)])
        #expect(completionHealthReads >= 4 && postSequences.count > completionHealthReads)
        #expect(zip(postSequences, postSequences.dropFirst()).allSatisfy { $0.0 < $0.1 })
        let journal = try readJournal(profile)
        #expect(journal.pending == nil && !controller.coordinator.requiresRecovery)
        fixture.beforeRead = nil; fixture.beforeHealth = nil; fixture.beforeMetadataEnd = nil
    }

    @Test(arguments: ["input", "superseded", "owner", "wal", "scope", "member", "completedInput",
                      "completedInputInset", "completedInputThenFocus", "completedInputThenChoice", "completedInputThenFrame",
                      "receiptInput", "receiptChoice", "receiptInputBeforeNextMember"])
    func aPlacementPairRechecksItsAuthorityAfterFinalHealth(_ change: String) async throws {
        let remainingMember = change == "receiptInputBeforeNextMember"
        let (profile, store, _, fixture, groups) = try setup(remainingMember ? 3 : 2)
        defer { try? FileManager.default.removeItem(at: profile) }
        fixture.automaticLayoutArea = fixture.displayArea
        if change.hasPrefix("receipt") {
            let target = groups[0].members[0].windowHint
            var selected = groups[0]
            var unplaced: StageWindowState?
            if remainingMember {
                let first = try #require(fixture.windows[target])
                let second = try #require(fixture.windows[groups[2].members[0].windowHint])
                try store.join(.init(display: fixture.scope.display, identity: second.window, lifetime: second.lifetime,
                                     nativeSpace: fixture.scope.nativeSpace),
                               to: .init(display: fixture.scope.display, identity: first.window, lifetime: first.lifetime,
                                         nativeSpace: fixture.scope.nativeSpace))
                selected = try #require(store.groups(in: fixture.scope).first { $0.members.contains { $0.windowHint == target } })
                unplaced = second
            }
            fixture.metadataEnabled = true; fixture.activeChannel = true
            let controller = try await spacesController(profile, store, fixture)
            try await activate(groups[1], controller, fixture)
            fixture.continuationEnabled = true
            let session = try #require(controller.session), owner = session.owner
            let startingCommands = fixture.ordinaryCommands.count
            var injected = false, current = true, queued = false, sealedBeforeRead = false, renewals = 0
            var readsAfterInput = [UInt64](), writesAtInput: Int?, ordinaryAtInput: Int?
            fixture.onPrimitiveObservation = { command, settling in
                guard !injected, settling, case .place = command.action else { return }
                let entry = (try? readJournal(profile))?.pending?.entries.last
                #expect(entry?.intent == command.intent && entry?.after == nil)
                injected = true; current = false; queued = change == "receiptChoice"
                writesAtInput = fixture.effects.count; ordinaryAtInput = fixture.ordinaryCommands.count
            }
            fixture.beforeRead = {
                guard injected else { return }
                readsAfterInput.append(fixture.sequence + 1)
                if readsAfterInput.count == 1 {
                    let entry = (try? readJournal(profile))?.pending?.entries.last
                    sealedBeforeRead = entry?.after == fixture.windows[target]
                }
            }
            func choose() async throws {
                try await controller.activate(selected.id, member: selected.members[0].id, in: fixture.scope,
                    consent: true, preparation: nil, current: { current && !queued },
                    inputChanged: { !current && !queued }, renewInput: { renewals += 1; return false },
                    newerChoice: { queued })
            }
            if change == "receiptChoice" {
                await #expect(throws: StageSwitchError.superseded) { try await choose() }
            } else if remainingMember {
                await #expect(throws: (any Error).self) { try await choose() }
            } else { try await choose() }
            let placements = fixture.ordinaryCommands.dropFirst(startingCommands).filter {
                if case .place = $0.action { return true }; return false
            }
            #expect(injected && sealedBeforeRead && renewals == 0 && placements.count == 1)
            #expect(fixture.effects.count == writesAtInput && fixture.ordinaryCommands.count == ordinaryAtInput)
            #expect(fixture.metadataActive.isEmpty && fixture.continuationToken == nil)
            #expect(Set(readsAfterInput).count == readsAfterInput.count && !readsAfterInput.isEmpty)
            let journal = try readJournal(profile)
            if let unplaced {
                #expect(fixture.windows[unplaced.window]?.frame == unplaced.frame)
                #expect(store.activeGroup(in: fixture.scope) != selected.id && journal.pending?.entries.last?.after != nil)
                #expect(controller.coordinator.requiresRecovery)
            } else {
                #expect(readsAfterInput.count >= 2 && journal.pending == nil && !controller.coordinator.requiresRecovery)
                #expect(controller.session === session && session.owner == owner && !session.isFrozen)
                #expect(store.activeGroup(in: fixture.scope) == (change == "receiptChoice" ? nil : selected.id))
            }
            fixture.onPrimitiveObservation = nil; fixture.beforeRead = nil
            if !remainingMember {
                current = true; queued = false
                try await controller.release()
            }
            return
        }
        let offersInputCompletion = change.hasPrefix("completedInput")
        let completes = change == "completedInput" || change == "completedInputInset"
        fixture.metadataEnabled = true; fixture.activeChannel = offersInputCompletion
        let controller = try await spacesController(profile, store, fixture)
        let originalWindows = fixture.windows, originalFocus = fixture.focus, placementFrame = fixture.displayArea
        let original = try #require(originalWindows[groups[0].members[0].windowHint])
        let journalURL = profile.appendingPathComponent("stage-visibility-v1.json")
        var postReads = 0, injected = false, current = true, external: Data?
        var revokedScope: StageMetadataReadScope?, freshRecoveryReads = 0, inverseWasJournaled = false
        var queued = false, renewals = 0, writesAtInput: Int?, completionHealthReads = 0
        let otherWindow = try #require(fixture.windows.keys.first { $0.number == 3 })
        fixture.beforeRead = { [unowned fixture] in
            if fixture.ordinaryEffects.count == 1 {
                if postReads == 0, change == "completedInputInset" { fixture.windows[original.window]?.frame.height -= 1 }
                postReads += 1
            }
            if offersInputCompletion, injected {
                #expect(fixture.metadataActive.isEmpty)
                if postReads == 3 {
                    if change == "completedInputThenFocus" { fixture.focus = otherWindow }
                    if change == "completedInputThenChoice" { queued = true }
                    if change == "completedInputThenFrame" { fixture.windows[original.window]?.frame.height -= 2 }
                }
            }
            if let revokedScope {
                let usesRevokedScope = fixture.metadataActive.contains(revokedScope)
                #expect(!usesRevokedScope)
                freshRecoveryReads += 1
            }
        }
        fixture.beforeWrite = { [unowned fixture] command in
            guard injected, case .place = command.action else { return }
            let entry = (try? readJournal(profile))?.pending?.entries.last
            let scopeStillActive = revokedScope.map { fixture.metadataActive.contains($0) } ?? true
            inverseWasJournaled = entry?.undoIntent == command.intent && entry?.undoBefore == command.before &&
                entry?.before == original && entry?.after == nil
            let validInverseWrite = change == "scope" && inverseWasJournaled && freshRecoveryReads >= 2 && !scopeStillActive
            #expect(validInverseWrite)
        }
        fixture.beforeHealth = { [unowned fixture, unowned controller] in
            if offersInputCompletion, injected { completionHealthReads = postReads }
            guard postReads == 2, !injected else { return }
            injected = true; writesAtInput = fixture.effects.count
            #expect(fixture.metadataActive.first?.purpose == .placementConfirmation)
            #expect((try? readJournal(profile))?.pending?.entries.last?.after != nil)
            #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit == false)
            switch change {
            case "input", "superseded", "completedInput", "completedInputInset",
                 "completedInputThenFocus", "completedInputThenChoice", "completedInputThenFrame": current = false
            case "owner": controller.invalidate()
            case "scope":
                revokedScope = fixture.metadataActive.first
                fixture.cancelMetadataReadScopes()
            case "member": fixture.canManage = false
            default:
                if var bytes = try? Data(contentsOf: journalURL) {
                    bytes.append(0x20); external = bytes
                    try? bytes.write(to: journalURL, options: .atomic)
                }
            }
        }
        func select() async throws {
            try await controller.activate(groups[0].id, member: groups[0].members[0].id, in: fixture.scope,
                consent: true, preparation: nil, current: { current }, inputChanged: { offersInputCompletion && !current },
                renewInput: { renewals += 1; return false },
                newerChoice: { queued || (change == "superseded" && !current) })
        }
        if completes { try await select() }
        else { await #expect(throws: (any Error).self) { try await select() } }
        let expectedActive: UUID? = completes ? groups[0].id : nil
        #expect(injected && fixture.metadataActive.isEmpty && store.activeGroup(in: fixture.scope) == expectedActive)
        if offersInputCompletion {
            #expect(renewals == 0 && fixture.effects.count == writesAtInput && fixture.ordinaryCommands.count == 1)
        }
        if completes {
            let pending = try readJournal(profile).pending
            #expect(pending == nil && !controller.coordinator.requiresRecovery)
            #expect(controller.session?.qualifiedHiddenState == .stageSpace)
            #expect(completionHealthReads >= 4 && postReads > completionHealthReads)
            let saved = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
            let actual = try #require(fixture.windows[original.window])
            #expect(saved.needsAutomaticLayout != true)
            #expect(saved.members[0].layout == StageGroupWindow.relativeFrame(actual.frame, in: fixture.displayArea))
            #expect(actual.frame.height == fixture.displayArea.height - (change == "completedInputInset" ? 1 : 0))
        }
        #expect(fixture.ordinaryEffects.first == .place(fixture.displayArea))
        let commands = fixture.ordinaryCommands
        let initialReadback = commands.first.flatMap { fixture.coordinatedReadbacks[$0.intent] }
        #expect(initialReadback == true)
        if change == "scope" {
            // `restoring` is reserved for SHOW of an owned hidden window. A
            // compensating PLACE uses ordinary write authority and a durable
            // undo intent; assert its exact original target and return frame.
            let actions = commands.map(\.action)
            #expect(actions == [.place(placementFrame), .place(original.frame)])
            let inverse = try #require(commands.last)
            #expect(inverseWasJournaled && inverse.before.window == original.window &&
                inverse.before.lifetime == original.lifetime && inverse.before.frame == placementFrame)
            #expect(!inverse.restoring && inverse.intent != commands.first?.intent)
            let inverseReadback = fixture.coordinatedReadbacks[inverse.intent]
            #expect(inverseReadback == false)
            let restoredWindows = fixture.windows, restoredFocus = fixture.focus
            let recovered = try readJournal(profile)
            #expect(restoredWindows == originalWindows && restoredFocus == originalFocus)
            #expect(recovered.pending == nil && recovered.owned.isEmpty)
        } else { #expect(commands.count == 1 && !inverseWasJournaled) }
        #expect((try? readJournal(profile))?.pending?.verifiedDirectoryCommit != true)
        if change == "input" {
            #expect(postReads == 2 && (try? readJournal(profile))?.pending != nil)
        } else if change == "superseded" {
            // The pair cannot take the visibility-only retirement shortcut.
            // The original successor path still requires two fresh reads.
            #expect(postReads == 4 && (try? readJournal(profile))?.pending == nil)
        }
        if let external { #expect(try Data(contentsOf: journalURL) == external) }
        fixture.beforeRead = nil; fixture.beforeHealth = nil; fixture.beforeWrite = nil
    }

    @Test(arguments: ["health", "preflight", "cancelDuringAcquire", "freeze"])
    func aFailedPrimitivePreparationCannotLeakItsMetadataScopeOrIssueAWrite(_ failure: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        switch failure {
        case "health": fixture.beforeHealth = { fixture.workerHealthy = false }
        case "preflight": fixture.onCoordinatedOpening = { _ in fixture.nextReadFails = true }
        case "cancelDuringAcquire": fixture.afterMetadataBegin = { withUnsafeCurrentTask { $0?.cancel() } }
        default: fixture.afterMetadataBegin = { controller.session?.freeze() }
        }
        let action = Task { try await activate(groups[0], controller, fixture) }
        await #expect(throws: StageSwitchError.self) { try await action.value }
        #expect(fixture.metadataActive.isEmpty && fixture.effects.isEmpty && store.activeGroup(in: fixture.scope) == nil)
        #expect(fixture.metadataEvents.filter { $0.phase == "begin" }.count == (failure == "health" ? 0 : 1))
        #expect(fixture.metadataEvents.filter { $0.phase == "end" }.count == (failure == "health" ? 0 : 1))
        if failure == "cancelDuringAcquire" || failure == "freeze" {
            #expect(!fixture.metadataEvents.contains { $0.phase == "op6" })
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellationReleasesTheExactMetadataScopeBeforeABlockedOperationReturns() async throws {
        let (session, fixture, _, _) = try await focusPreflight()
        fixture.metadataEnabled = true
        let entered = AsyncStream<Void>.makeStream(), ended = AsyncStream<Void>.makeStream()
        var release: CheckedContinuation<Void, Never>?
        var returned = false
        fixture.beforeMetadataEnd = { _ in ended.continuation.yield(()) }
        let action = Task {
            try await session.withMetadataReadScope(purpose: .hide) { scope in
                #expect(scope != nil)
                await withCheckedContinuation { continuation in
                    release = continuation; entered.continuation.yield(())
                }
                returned = true
            }
        }
        defer { release?.resume(); action.cancel(); entered.continuation.finish(); ended.continuation.finish() }
        var start = entered.stream.makeAsyncIterator(), finish = ended.stream.makeAsyncIterator()
        _ = try #require(await start.next())
        action.cancel()
        _ = try #require(await finish.next())
        #expect(!returned && fixture.metadataActive.isEmpty)
        let continuation = release; release = nil; continuation?.resume()
        try await action.value
        #expect(returned && fixture.metadataEvents.filter { $0.phase == "end" }.count == 1)
    }

    @Test func independentSpacesUsesRealMembershipAndRestoresEveryOriginalWindow() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let originals = fixture.windows
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        let configured = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        #expect(configured)
        for group in [groups[0], groups[1], groups[2], groups[0]] {
            try await activate(group, controller, fixture)
            let active = Set(group.members.map(\.windowHint))
            for member in groups.flatMap(\.members) {
                let state = try #require(fixture.windows[member.windowHint])
                #expect(state.visibility == (active.contains(member.windowHint) ? .visible : .stageSpace))
                #expect(state.hiddenSpaceID == (active.contains(member.windowHint) ? nil : 60))
                #expect(state.frame == originals[member.windowHint]?.frame)
            }
        }
        #expect(fixture.withdrawalAttempts.isEmpty)
        try await controller.release()
        #expect(fixture.windows == originals)
        #expect(!controller.holdsWindowDispatch)
    }

    @Test func spacesRegistersTheInitiallyVisibleCurrentGroupBeforeAnyRetirement() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()),
                               witness: fixture, transport: fixture)
        }
        try await activate(groups[0], controller, fixture)
        for member in groups.flatMap(\.members) {
            #expect(fixture.observationsBeforeFirstWrite.filter { $0 == member.windowHint }.count == 1)
        }
        let initiallyCurrent = Set(groups[0].members.map(\.windowHint))
        #expect(!fixture.effects.contains { $0.0 == 3 && initiallyCurrent.contains($0.1) })
        try await controller.release()
    }

    @Test func systemOverviewReturnsWindowsWithoutRequiringTheOldDesktopToRemainCurrent() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let originals = fixture.windows
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()), witness: fixture, transport: fixture)
        }
        try await activate(groups[0], controller, fixture)
        fixture.systemClose = true
        fixture.health = false; fixture.recovery = false; fixture.nextReadFails = true
        try await controller.handoffToSystem()
        #expect(fixture.windows == originals && fixture.nextReadFails)
        #expect(!controller.holdsWindowDispatch)
    }

    @Test(arguments: ["ordinary", "unconfirmed", "overview", "failed-return"])
    func systemOverviewContextOnlyChangesTheOriginalReleaseAndStillRequiresPhysicalReturn(_ boundary: String) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let originalSession = try #require(controller.session)
        let requirements = try controller.coordinator.systemReturnRequirements(for: originalSession.owner)
        fixture.systemClose = true
        fixture.systemReturnConfirmed = boundary != "failed-return"
        var confirmationReads = 0
        if boundary == "ordinary" { try await controller.handoffToSystem() }
        else {
            do {
                try await controller.handoffToSystem(confirmOverviewReturn: {
                    confirmationReads += 1
                    #expect(controller.session === originalSession && originalSession.isFrozen)
                    return boundary != "unconfirmed"
                })
                #expect(boundary != "failed-return")
            } catch { #expect(boundary == "failed-return") }
        }
        #expect(confirmationReads == (boundary == "ordinary" ? 0 : 1))
        #expect(fixture.systemOverviewReturns == [boundary == "overview" || boundary == "failed-return"])
        if boundary == "failed-return" {
            #expect(controller.session === originalSession && controller.holdsWindowDispatch)
            #expect(fixture.systemReturnReads == 1)
        } else {
            #expect(controller.session == nil && !controller.holdsWindowDispatch)
            #expect(fixture.systemReturnReads == 2 * requirements.count)
        }
    }

    @Test(arguments: ["unavailable", "newer-choice", "cancelled", "incomplete"]) func reportsActivityOnlyBeforeTheOriginalSelectionWithdrawsIt(_ scenario: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        let owner = try #require(controller.session?.owner)
        let group = groups[0]
        #expect(controller.coordinator.verifiedActivity(in: fixture.scope, ownedBy: owner) == nil)
        try await activate(group, controller, fixture)
        #expect(controller.coordinator.verifiedActivity(in: fixture.scope, ownedBy: owner) == group.id)
        let otherOwner = StageEngineOwner(spacesCandidate: owner.environment, generation: UUID(), evidence: owner.evidence)
        #expect(controller.coordinator.verifiedActivity(in: fixture.scope, ownedBy: otherOwner) == nil)
        #expect(controller.coordinator.verifiedActivity(in: .init(display: fixture.scope.display, nativeSpace: UUID()), ownedBy: owner) == nil)

        // The initial selection could not obtain sizing information. Let its
        // pending first layout become available now, so failure is injected
        // after a required native placement rather than relying on a missing
        // saved frame to force an otherwise observation-only reselection.
        fixture.automaticLayoutArea = fixture.displayArea
        fixture.ordinaryEffects.removeAll()
        var interrupted = false
        fixture.duringRead = {
            guard controller.coordinator.requiresRecovery,
                  fixture.ordinaryEffects.contains(where: { if case .place = $0 { return true }; return false }) else { return }
            interrupted = true
            // The native transition removes the ordinary catalogue from the
            // witness. The worker itself has not reported a backend failure.
            fixture.health = false
            if scenario == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
            throw scenario == "incomplete" ? StageSwitchError.incomplete : StageSwitchError.unavailable
        }
        var withdrawn = [UUID]()
        let failed = Task {
            try await controller.activate(group.id, member: group.members[0].id, in: fixture.scope, consent: true,
                onActivityWithdrawal: { id in
                    #expect(store.activeGroup(in: fixture.scope) == id)
                    withdrawn.append(id)
                }, current: { true }, newerChoice: { interrupted && scenario == "newer-choice" })
        }
        do { try await failed.value; Issue.record("An incomplete directory cannot commit the selection") } catch { }
        #expect(interrupted)
        #expect(fixture.ordinaryEffects == [.place(fixture.displayArea)])
        #expect(withdrawn == (scenario == "unavailable" ? [group.id] : []))
        #expect(store.activeGroup(in: fixture.scope) == nil)
        #expect(controller.session?.isFrozen == true)
    }

    @Test(arguments: [false, true])
    func reselectingAFocusedVisibleGroupRepairsOnlyDisplacedStacking(_ displaced: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let keys = groups.map { $0.members[0].windowHint }
        func live(_ id: NativeSpaceWindow) throws -> StageGroupWindow {
            let state = try #require(fixture.windows[id])
            return .init(display: fixture.scope.display, identity: id, lifetime: state.lifetime,
                         nativeSpace: fixture.scope.nativeSpace)
        }
        try store.join(live(keys[1]), to: live(keys[0]))
        let mixed = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
        let preferred = try #require(mixed.members.first { $0.windowHint == keys[0] })
        let expected = [keys[0], keys[1]], others = fixture.windows.keys.filter { !expected.contains($0) }
        fixture.stacking = expected + others
        fixture.focus = preferred.windowHint
        let originals = fixture.windows
        let controller = try await spacesController(profile, store, fixture)
        // The second intact activation commits the current incoming layouts.
        // Without that real commit, a nil stored layout would bypass the old
        // observation-only branch even when the stack was displaced.
        for _ in 0..<2 {
            try await controller.activate(mixed.id, member: preferred.id, in: fixture.scope, consent: true, current: { true })
        }
        let active = try #require(store.groups(in: fixture.scope).first { $0.id == mixed.id })
        #expect(active.verifiedActive == true && active.selectedMember == preferred.id)
        #expect(active.members.allSatisfy { member in
            fixture.windows[member.windowHint].map {
                member.layout == StageGroupWindow.relativeFrame($0.frame, in: fixture.displayArea)
            } == true
        })
        let before = try readJournal(profile)
        #expect(before.pending == nil && before.owner == controller.session?.owner)
        #expect(before.activeScopes?.contains(fixture.scope) == true && before.owned.count == 1)
        let journal = profile.appendingPathComponent("stage-visibility-v1.json")
        let journalBytes = try Data(contentsOf: journal)
        let windows = fixture.windows, ordinaryCount = fixture.ordinaryCommands.count, visibilityCount = fixture.effects.count
        fixture.stacking = (displaced ? [keys[1], keys[0]] : expected) + others
        #expect(fixture.focus == preferred.windowHint && expected.allSatisfy { fixture.windows[$0]?.visibility == .visible })

        try await controller.activate(mixed.id, member: preferred.id, in: fixture.scope, consent: true, current: { true })

        let commands = Array(fixture.ordinaryCommands.dropFirst(ordinaryCount))
        #expect(commands.map(\.action) == (displaced ? [.focus, .focus] : []))
        #expect(commands.map { $0.before.window } == (displaced ? [keys[1], keys[0]] : []))
        #expect(fixture.effects.count == visibilityCount && fixture.windows == windows)
        #expect(fixture.stacking == expected + others && fixture.focus == preferred.windowHint)
        #expect(store.activeGroup(in: fixture.scope) == mixed.id)
        let after = try readJournal(profile)
        #expect(after.pending == nil && after.owned == before.owned && !controller.coordinator.requiresRecovery)
        if !displaced { #expect(try Data(contentsOf: journal) == journalBytes) }
        try await controller.release()
        #expect(fixture.windows == originals && !controller.coordinator.hasWindowAuthority)
    }

    @Test(arguments: [false, true])
    func returningMixedGroupRepairsCompositorStackingBeforeConfirmingSelectedFocus(_ continuing: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(4)
        defer { try? FileManager.default.removeItem(at: profile) }
        let keys = groups.map { $0.members[0].windowHint }
        func live(_ id: NativeSpaceWindow) throws -> StageGroupWindow {
            let state = try #require(fixture.windows[id])
            return .init(display: fixture.scope.display, identity: id, lifetime: state.lifetime,
                         nativeSpace: fixture.scope.nativeSpace)
        }
        try store.join(live(keys[1]), to: live(keys[0]))
        try store.join(live(keys[2]), to: live(keys[0]))
        let mixed = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
        let expected = [keys[0], keys[2], keys[1]]
        fixture.stacking = expected + [keys[3]] + fixture.windows.keys.filter { !keys.contains($0) }
        fixture.reorderOnShow = true
        let originalFrames = fixture.windows.mapValues(\.frame)
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()), witness: fixture, transport: fixture)
        }
        fixture.metadataEnabled = continuing; fixture.activeChannel = continuing; fixture.continuationEnabled = continuing
        try await activate(mixed, controller, fixture)
        try await activate(groups[3], controller, fixture)
        try await activate(mixed, controller, fixture)
        #expect(fixture.stacking.filter { expected.contains($0) } == expected)
        #expect(fixture.focus == keys[0])
        #expect(fixture.windows.mapValues(\.frame) == originalFrames)
        try await controller.release()
    }

    @Test(arguments: ["current", "superseded", "cancelled"])
    func aHideCanReorderOnlyTheIncomingStackAndLateRepairStillRequiresTheOriginalIntent(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(4)
        defer { try? FileManager.default.removeItem(at: profile) }
        let keys = groups.map { $0.members[0].windowHint }
        func live(_ id: NativeSpaceWindow) throws -> StageGroupWindow {
            let value = try #require(fixture.windows[id])
            return .init(display: fixture.scope.display, identity: id, lifetime: value.lifetime,
                         nativeSpace: fixture.scope.nativeSpace)
        }
        try store.join(live(keys[1]), to: live(keys[0]))
        try store.join(live(keys[2]), to: live(keys[0]))
        let mixed = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
        let expected = [keys[0], keys[2], keys[1]], displaced = [keys[0], keys[1], keys[2]]
        fixture.stacking = expected + [keys[3]] + fixture.windows.keys.filter { !keys.contains($0) }
        let original = fixture.windows
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        var reorders = 0, sealedHides = 0, queued = false
        fixture.afterVisibilityWrite = { [unowned fixture] in
            guard fixture.effects.last?.0 == 3, fixture.effects.last?.1 == keys[3] else { return }
            #expect(fixture.focus == keys[0])
            // Model an independent compositor order change, without changing any
            // incoming identity, state, geometry or the already preferred focus.
            fixture.stacking = displaced + fixture.stacking.filter { !expected.contains($0) }
            reorders += 1
        }
        fixture.beforeMetadataEnd = { [unowned fixture] scope in
            guard scope.purpose == .hide else { return }
            #expect((try? readJournal(profile))?.pending?.entries.last?.after != nil)
            #expect(fixture.metadataEvents.filter { $0.scope == scope && $0.phase == "read" }.count == 3)
            sealedHides += 1
            if change == "superseded" { queued = true }
            if change == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
        }
        // Isolate cancellation from the test task; revoke only after the issued
        // HIDE has both confirmations and its durable after-image.
        let action = Task {
            try await controller.activate(mixed.id, member: groups[0].members[0].id, in: fixture.scope, consent: true,
                                          current: { !queued }, newerChoice: { queued })
        }
        if change == "current" { try await action.value }
        else {
            await #expect(throws: change == "superseded" ? StageSwitchError.superseded : .interrupted) {
                try await action.value
            }
        }
        #expect(reorders == 1 && sealedHides == 1 && fixture.metadataActive.isEmpty)
        #expect(fixture.effects.count == 1 && fixture.effects.first?.0 == 3 && fixture.effects.first?.1 == keys[3])
        #expect(fixture.focus == keys[0] && fixture.windows[keys[3]]?.visibility == .stageSpace)
        #expect(fixture.windows.filter { $0.key != keys[3] } == original.filter { $0.key != keys[3] })
        #expect(fixture.windows.mapValues(\.frame) == original.mapValues(\.frame))
        let journal = try readJournal(profile)
        if change == "current" {
            #expect(fixture.stacking.filter { expected.contains($0) } == expected)
            #expect(store.activeGroup(in: fixture.scope) == mixed.id && journal.pending == nil)
        } else {
            #expect(fixture.stacking.filter { expected.contains($0) } == displaced && fixture.ordinaryEffects.isEmpty)
            #expect(store.activeGroup(in: fixture.scope) == nil)
            if change == "superseded" {
                #expect(journal.pending == nil && journal.owned.count == 1 && !controller.coordinator.requiresRecovery)
            } else {
                #expect(journal.pending?.entries.last?.after != nil && controller.coordinator.requiresRecovery)
                #expect(journal.pending?.focusAtCancellation == keys[0])
            }
        }
        fixture.afterVisibilityWrite = nil; fixture.beforeMetadataEnd = nil
        try await controller.release()
        #expect(fixture.windows == original && !controller.coordinator.hasWindowAuthority)
    }

    @Test(arguments: ["unchanged", "focus", "bystander", "lifetime"])
    func cancelledSealedPrefixReleasesOnlyAfterCompleteUnchangedReadback(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let original = fixture.windows, preferred = groups[0].members[0].windowHint
        let bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.beforeRead = {
            guard let entry = (try? readJournal(profile))?.pending?.entries.last,
                  entry.action == .hide, entry.after != nil else { return }
            // Cancellation is injected after both post reads and the durable
            // after-image, before the final observation can authorize commit.
            withUnsafeCurrentTask { $0?.cancel() }
        }
        let action = Task { try await activate(groups[0], controller, fixture) }
        await #expect(throws: StageSwitchError.interrupted) { try await action.value }
        fixture.beforeRead = nil
        let pending = try #require(readJournal(profile).pending)
        #expect(pending.focusAtCancellation == preferred && pending.entries.count == 1)
        #expect(pending.entries.first?.action == .hide && pending.entries.first?.after != nil)
        #expect(controller.session?.isFrozen == true && fixture.effects.count == 1 && fixture.ordinaryEffects.isEmpty)
        #expect(store.activeGroup(in: fixture.scope) == nil)
        if change == "focus" { fixture.focus = bystander }
        if change == "bystander" { fixture.windows[bystander]?.frame.x += 15 }
        if change == "lifetime" {
            let old = try #require(fixture.windows[bystander])
            fixture.windows[bystander] = .init(window: old.window, lifetime: UUID(), frame: old.frame, visibility: old.visibility)
        }
        if change == "unchanged" {
            try await controller.release()
            let journal = try readJournal(profile), proof = try #require(journal.lastInterruptedRelease)
            #expect(proof.transaction == pending.intent && proof.focus == preferred && proof.firstSequence < proof.secondSequence)
            #expect(fixture.windows == original && fixture.closes == 1 && !controller.holdsWindowDispatch)
        } else {
            await #expect(throws: StageSwitchError.recoveryRequired) { try await controller.release() }
            let journal = try readJournal(profile)
            #expect(journal.pending?.intent == pending.intent && journal.lastInterruptedRelease == nil && fixture.closes == 0)
            #expect(controller.holdsWindowDispatch && controller.coordinator.requiresRecovery)
            #expect(fixture.focus == (change == "focus" ? bystander : preferred))
        }
        // Only the explicit release returns the one sealed hide; cancellation
        // never raises another member or commits the interrupted selection.
        #expect(fixture.effects.map(\.0) == [3, 5] && fixture.ordinaryEffects.isEmpty)
        #expect(fixture.visible.isEmpty && store.activeGroup(in: fixture.scope) == nil)
    }

    @Test(arguments: ["unknown-hide", "layout"])
    func cancellationCannotQualifyAnUnknownWriteOrChangedLayoutForRelease(_ boundary: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        if boundary == "layout" {
            fixture.automaticLayoutArea = fixture.displayArea
            fixture.beforeRead = {
                guard let entry = try? readJournal(profile).pending?.entries.last,
                      case .place = entry.action, entry.after != nil else { return }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        } else {
            fixture.afterVisibilityWrite = { [unowned fixture] in
                guard fixture.effects.last?.0 == 3 else { return }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        let action = Task { try await activate(groups[0], controller, fixture) }
        await #expect(throws: StageSwitchError.interrupted) { try await action.value }
        fixture.beforeRead = nil; fixture.afterVisibilityWrite = nil
        let pending = try #require(readJournal(profile).pending)
        #expect(pending.focusAtCancellation == nil && controller.coordinator.requiresRecovery)
        if boundary == "unknown-hide" {
            #expect(pending.entries.last?.action == .hide && pending.entries.last?.after == nil)
        } else {
            let last = try #require(pending.entries.last)
            guard case .place = last.action else { Issue.record("Expected a sealed layout write"); return }
            #expect(last.after != nil && pending.entries.allSatisfy { $0.after != nil })
        }
        await #expect(throws: StageSwitchError.recoveryRequired) { try await controller.release() }
        #expect(try readJournal(profile).pending?.intent == pending.intent)
        #expect(try readJournal(profile).lastInterruptedRelease == nil)
        #expect(fixture.closes == 0 && controller.holdsWindowDispatch && store.activeGroup(in: fixture.scope) == nil)
        #expect(fixture.effects.map(\.0) == (boundary == "unknown-hide" ? [3] : [3, 5]))
    }

    @Test(arguments: ["handoff", "lost-on-second-read", "different-owner", "revoked-input"])
    func anIdlePairRequiresTheOriginalSiblingOnBothPhysicalReads(_ outcome: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        let first = groups[0].members[0].windowHint, sibling = groups[1].members[0].windowHint
        func live(_ window: NativeSpaceWindow) throws -> StageGroupWindow {
            let state = try #require(fixture.windows[window])
            return .init(display: fixture.scope.display, identity: window, lifetime: state.lifetime,
                         nativeSpace: fixture.scope.nativeSpace)
        }
        try store.join(live(sibling), to: live(first))
        let pair = try #require(store.groups(in: fixture.scope).first { $0.id == groups[0].id })
        fixture.stacking = [first, sibling] + fixture.windows.keys.filter { $0 != first && $0 != sibling }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(pair, controller, fixture)
        let session = try #require(controller.session)
        let observed = try await idleMinimizationRevalidation(pair, store: store, fixture: fixture, session: session)
        let expected = outcome == "different-owner" ? groups[2].members[0].windowHint : sibling
        let intent = StageWindowMinimization(event: UUID(), window: first, lifetime: observed.intent.lifetime,
            idleSibling: expected)
        session.minimizationIsCurrent = { $0 == intent }
        session.confirmedMinimization = { intent }
        session.minimizationInputCounters = { event in
            event == intent && outcome != "revoked-input" ? [3, 7, 5, 1, 4] : nil
        }
        session.beginMinimizationRetirement = { command, metadata in
            #expect(metadata.purpose == .hide && fixture.metadataActive == [metadata])
            #expect(command.minimizationSibling?.group == pair.id && command.minimizationSibling?.group != command.group)
            #expect(command.minimizationSibling?.member == pair.members.first(where: { $0.windowHint == sibling })?.id)
            #expect(command.minimizationSibling?.state == observed.baseline.windows[sibling])
            #expect(command.minimizationSibling?.inputCounters == [3, 7, 5, 1, 4])
            #expect(command.before.window == first && command.before.visibility == .minimized)
            return intent
        }
        fixture.focus = sibling
        fixture.beforeMinimizationRead = {
            if outcome == "lost-on-second-read", fixture.minimizationReads.count == 1 { fixture.focus = nil }
        }
        let effects = fixture.effects.count
        let transition = StageMinimizationRevalidation(intent: intent, baseline: observed.baseline)
        if outcome == "handoff" {
            try await controller.retireMinimized(first, in: fixture.scope, revalidation: transition, current: { true })
            #expect(fixture.minimizationReads.count == 4 && fixture.minimizationCommits == 2)
            #expect(fixture.effects.count == effects + 1 && fixture.focus == sibling)
            #expect(try readJournal(profile).pending == nil)
        } else {
            await #expect(throws: outcome == "revoked-input" ? StageSwitchError.interrupted : .ownership) {
                try await controller.retireMinimized(first, in: fixture.scope, revalidation: transition, current: { true })
            }
            #expect(fixture.effects.count == effects && fixture.minimizationCommits == 0)
            #expect(try readJournal(profile).pending == nil)
        }
    }

    @Test(arguments: [false, true])
    func anIdleOriginalNoticeRevalidatesItsSavedVisibleStateBeforeRetirement(_ expandsUsableArea: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        let originals = fixture.windows, oldArea = fixture.displayArea
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let revalidation = try await idleMinimizationRevalidation(groups[0], store: store, fixture: fixture, session: session)
        #expect(try readJournal(profile).pending == nil)
        if expandsUsableArea { fixture.minimizationArea = .init(width: oldArea.width, height: oldArea.height + 1) }
        fixture.beforeMinimizationRead = {
            #expect(fixture.metadataActive.count == 1 && fixture.metadataActive.first?.purpose == .witness)
            #expect(fixture.effects.map(\.0) == [3])
        }
        fixture.beforeMinimizationCommit = {
            let pending = try #require(readJournal(profile).pending), entry = try #require(pending.entries.first)
            let intent = try #require(entry.intent)
            #expect(pending.entries.count == 1 && entry.action == .hide && entry.before.visibility == .minimized)
            #expect(entry.after == nil && !fixture.writeIntents.contains(intent))
            #expect(fixture.minimizationReads.count == 2 && fixture.effects.map(\.0) == [3])
        }
        try await controller.retireMinimized(revalidation.intent.window, in: fixture.scope,
            revalidation: revalidation, current: { true })
        #expect(fixture.minimizationReads.count == 2 && fixture.minimizationCommits == 1)
        let firstProof = try #require(fixture.minimizationReads.first), secondProof = try #require(fixture.minimizationReads.last)
        #expect(firstProof.sequence > revalidation.baseline.sequence && secondProof.sequence > firstProof.sequence)
        #expect(fixture.effects.map(\.0) == [3, 3] && fixture.metadataActive.isEmpty)
        let journal = try readJournal(profile)
        #expect(journal.pending == nil && journal.owned.count == 2)
        #expect(journal.owned.allSatisfy { originals[$0.original.window] == $0.original })
        for member in store.groups(in: fixture.scope).flatMap(\.members) {
            let relative = try #require(member.layout), original = try #require(originals[member.windowHint])
            let frame = SurfaceRect(x: fixture.displayArea.x + relative.x * fixture.displayArea.width,
                y: fixture.displayArea.y + relative.y * fixture.displayArea.height,
                width: relative.width * fixture.displayArea.width, height: relative.height * fixture.displayArea.height)
            #expect(abs(frame.x - original.frame.x) < 1e-10 && abs(frame.y - original.frame.y) < 1e-10)
            #expect(abs(frame.width - original.frame.width) < 1e-10 && abs(frame.height - original.frame.height) < 1e-10)
        }
        fixture.beforeMinimizationRead = nil; fixture.beforeMinimizationCommit = nil
        session.minimizationPending = { false }; session.minimizationIsCurrent = { _ in false }
        try await activate(groups[0], controller, fixture)
        #expect(fixture.windows[revalidation.intent.window] == originals[revalidation.intent.window])
        #expect(fixture.focus == revalidation.intent.window)
        try await controller.release()
        #expect(fixture.windows == originals && !controller.holdsWindowDispatch)
    }

    @Test(arguments: ["replacement", "other-focus", "unproven-focusless", "different-owner", "contracted-area", "health"])
    func anObservedIdleSingletonStillRequiresTheOriginalFocuslessOwnerAndCompletePhysicalProof(_ boundary: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let members = Set(groups.flatMap { $0.members.map(\.windowHint) })
        fixture.windows = fixture.windows.filter { members.contains($0.key) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let transition = try await idleMinimizationRevalidation(groups[0], store: store, fixture: fixture,
            session: session, observedSingleton: true)
        let target = transition.intent.window
        let other = try #require(fixture.windows.keys.first { $0 != target })
        let journalURL = profile.appendingPathComponent("stage-visibility-v1.json")
        let before = try Data(contentsOf: journalURL), effects = fixture.effects.count
        fixture.beforeMinimizationRead = {
            guard fixture.minimizationReads.count == 1 else { return }
            switch boundary {
            case "replacement":
                let original = try #require(fixture.windows[target])
                fixture.windows[target] = .init(window: target, lifetime: UUID(), frame: original.frame,
                    visibility: original.visibility, hiddenSpaceID: original.hiddenSpaceID)
            case "other-focus": fixture.focus = other
            case "unproven-focusless": fixture.focuslessApplication = nil
            case "different-owner": fixture.focuslessApplication = .init(pid: target.pid + 1, birth: target.birth)
            case "contracted-area": fixture.minimizationArea = .init(width: fixture.displayArea.width - 1, height: fixture.displayArea.height)
            default: break
            }
        }
        var healthRead = false
        fixture.beforeHealth = {
            if boundary == "health" {
                healthRead = true; fixture.workerHealthy = false
                #expect(fixture.minimizationReads.count == 2)
            }
        }
        await #expect(throws: StageSwitchError.self) {
            try await controller.retireMinimized(target, in: fixture.scope, revalidation: transition, current: { true })
        }
        #expect(fixture.effects.count == effects && fixture.minimizationCommits == 0)
        #expect(try Data(contentsOf: journalURL) == before)
        #expect(healthRead == (boundary == "health"))
    }

    @Test(arguments: ["complete", "context", "scope", "bystander", "area-flap", "health", "commit"])
    func originalMinimizeRetirementRevalidatesTheReversedUsableArea(_ boundary: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        let originals = fixture.windows, originalArea = fixture.displayArea
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let revalidation = try await idleMinimizationRevalidation(groups[0], store: store, fixture: fixture, session: session)
        let target = revalidation.intent.window
        let bystander = try #require(fixture.windows.keys.first { $0 != target })
        fixture.minimizationArea = .init(width: originalArea.width, height: originalArea.height + 1)
        var starts = 0, ends = 0, current = true
        session.minimizationIsCurrent = { $0 == revalidation.intent && current }
        session.beginMinimizationRetirement = { command, metadata in
            starts += 1
            #expect(command.before.visibility == .minimized && command.before.window == target)
            #expect(fixture.minimizationCommits == 1 && fixture.minimizationReads.count == 2)
            #expect(metadata.purpose == .hide && fixture.metadataActive == [metadata])
            return revalidation.intent
        }
        session.endMinimizationRetirement = { command in
            ends += 1
            #expect(command.before.window == target)
        }
        fixture.afterVisibilityWrite = {
            guard fixture.effects.last?.1 == target else { return }
            // This is the native clear-min animation's 680 -> 679 reversal,
            // after the original prepared HIDE has entered the writer.
            fixture.minimizationArea = originalArea
            if boundary == "context" { current = false }
        }
        fixture.beforeMinimizationRead = {
            guard fixture.minimizationReads.count == 3 else { return }
            switch boundary {
            case "scope": fixture.cancelMetadataReadScopes()
            case "bystander": fixture.windows[bystander]?.frame.x += 1
            case "area-flap": fixture.minimizationArea?.height += 1
            case "health": fixture.health = false
            default: break
            }
        }
        fixture.beforeMinimizationCommit = {
            guard fixture.minimizationCommits == 1 else { return }
            let pending = try #require(readJournal(profile).pending)
            #expect(pending.entries.count == 1 && pending.entries[0].after?.visibility == .stageSpace)
            #expect(fixture.minimizationReads.count == 4)
            if boundary == "commit" { throw StageSwitchError.interrupted }
        }
        do {
            try await controller.retireMinimized(target, in: fixture.scope, revalidation: revalidation,
                current: { current })
            #expect(boundary == "complete")
        } catch { #expect(boundary != "complete") }
        #expect(starts == 1 && ends == 1 && fixture.metadataActive.isEmpty)
        #expect(fixture.effects.map(\.0) == [3, 3])
        let journal = try readJournal(profile)
        if boundary == "complete" {
            #expect(fixture.minimizationCommits == 2 && fixture.minimizationReads.count == 4)
            #expect(fixture.displayArea == originalArea && journal.pending == nil && journal.owned.count == 2)
            for member in store.groups(in: fixture.scope).flatMap(\.members) {
                let layout = try #require(member.layout), original = try #require(originals[member.windowHint])
                let frame = SurfaceRect(x: originalArea.x + layout.x * originalArea.width,
                    y: originalArea.y + layout.y * originalArea.height,
                    width: layout.width * originalArea.width, height: layout.height * originalArea.height)
                #expect(abs(frame.x - original.frame.x) < 1e-10 && abs(frame.y - original.frame.y) < 1e-10)
                #expect(abs(frame.width - original.frame.width) < 1e-10 && abs(frame.height - original.frame.height) < 1e-10)
            }
            fixture.afterVisibilityWrite = nil; fixture.beforeMinimizationRead = nil; fixture.beforeMinimizationCommit = nil
            session.minimizationPending = { false }; session.minimizationIsCurrent = { _ in false }
            try await activate(groups[0], controller, fixture)
            #expect(fixture.windows[target] == originals[target] && fixture.focus == target)
            try await controller.release()
            #expect(fixture.windows == originals && !controller.holdsWindowDispatch)
        } else {
            #expect(fixture.minimizationCommits == 1 && journal.pending != nil)
            #expect(controller.coordinator.requiresRecovery)
            let requirements = try controller.coordinator.systemReturnRequirements(for: session.owner)
            #expect(requirements.contains { $0.original.window == target })
        }
    }

    @Test(arguments: ["cancel", "scope", "bystander", "before-promotion", "after-promotion"])
    func idleMinimizationCannotWriteAcrossAnInterruptedProofOrPreparedJournal(_ boundary: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let revalidation = try await idleMinimizationRevalidation(groups[0], store: store, fixture: fixture, session: session)
        let oldJournal = try readJournal(profile), bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        let expectedMinimized = try #require(fixture.windows[revalidation.intent.window])
        fixture.minimizationArea = .init(width: fixture.displayArea.width, height: fixture.displayArea.height + 1)
        var current = true
        fixture.beforeMinimizationRead = {
            if boundary == "cancel" { withUnsafeCurrentTask { $0?.cancel() } }
            if boundary == "scope", fixture.minimizationReads.count == 1 { fixture.cancelMetadataReadScopes() }
            if boundary == "bystander", fixture.minimizationReads.count == 1 { fixture.windows[bystander]?.frame.x += 1 }
        }
        if boundary == "before-promotion" {
            fixture.beforeMinimizationCommit = { throw StageSwitchError.interrupted }
        }
        if boundary == "after-promotion" {
            fixture.beforeMetadataEnd = { if $0.purpose == .witness && fixture.minimizationCommits == 1 { current = false } }
        }
        let action = Task {
            try await controller.retireMinimized(revalidation.intent.window, in: fixture.scope,
                revalidation: revalidation, current: { current })
        }
        do { try await action.value; Issue.record("An interrupted idle revalidation cannot issue a HIDE") }
        catch { }
        let journal = try readJournal(profile)
        #expect(fixture.effects.map(\.0) == [3] && fixture.metadataActive.isEmpty)
        #expect(journal.owned == oldJournal.owned && fixture.windows[revalidation.intent.window] == expectedMinimized)
        let durable = boundary == "before-promotion" || boundary == "after-promotion"
        if durable {
            let pending = try #require(journal.pending), entry = try #require(pending.entries.first)
            let intent = try #require(entry.intent)
            #expect(entry.before == expectedMinimized && entry.after == nil && !fixture.writeIntents.contains(intent))
            #expect(controller.coordinator.requiresRecovery && !pending.verifiedDirectoryCommit)
            let reopenedStore = StageGroupStore(profile: profile)
            let reopened = try StageGroupCoordinator(store: reopenedStore, profile: profile)
            let requirements = try reopened.systemReturnRequirements(for: session.owner)
            #expect(requirements.count == 2)
            #expect(requirements.contains { $0.original == expectedMinimized })
            #expect(oldJournal.owned.allSatisfy { old in requirements.contains { $0.original == old.original } })
            fixture.beforeMinimizationRead = nil; fixture.beforeMinimizationCommit = nil; fixture.beforeMetadataEnd = nil
            fixture.systemClose = true
            try await controller.handoffToSystem()
            let returned = try readJournal(profile)
            #expect(returned.pending == nil && returned.owned.isEmpty && !controller.holdsWindowDispatch)
            // The unissued retirement leaves the genuine user-minimized state.
            // It is never reported as the old visible original or a hidden write.
            #expect(fixture.windows[revalidation.intent.window] == expectedMinimized)
        } else {
            #expect(journal.pending == nil && !controller.coordinator.requiresRecovery && fixture.minimizationCommits == 0)
        }
    }

    @Test(arguments: ["read-failure", "expanded", "complete-minimized", "final-read-failure", "final-complete-minimized"], [false, true])
    func originalPhysicalMinimizeTransitionSealsOnlyTheConfirmedHideThenRetires(_ boundary: String, _ continuing: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        let originals = fixture.windows, oldArea = fixture.displayArea
        try await activate(groups[0], controller, fixture)
        fixture.activeChannel = continuing; fixture.continuationEnabled = continuing
        let session = try #require(controller.session), target = groups[1].members[0].windowHint
        let afterSealing = boundary.hasPrefix("final-")
        let probe = try interruptSecondHidePost(target, profile: profile, fixture: fixture, session: session,
            transitionReadFails: !boundary.hasSuffix("complete-minimized"), afterSealing: afterSealing)
        if boundary != "read-failure" { fixture.minimizationArea = .init(width: oldArea.width, height: oldArea.height + 1) }
        fixture.beforeMinimizationRead = {
            #expect(fixture.metadataActive.count == 1 && fixture.metadataActive.first == probe.scope)
            #expect(fixture.effects.map(\.0) == [3, 4, 3])
        }
        do {
            try await activate(groups[1], controller, fixture)
            Issue.record("An unnotified physical minimize must not commit the old selection")
        } catch let yielded as StageSelectionYieldedToMinimization {
            #expect(yielded.intent == probe.intent && yielded.intent.source == .physicalTransition)
        }
        #expect(probe.triggered && probe.postReads == (afterSealing && !continuing ? 3 : 2) && probe.probes == 1 && probe.confirmed)
        #expect(fixture.minimizationReads.count == 2 && fixture.minimizationCommits == 1)
        let proofSequences = fixture.minimizationReads.map(\.sequence)
        #expect(proofSequences.allSatisfy { $0 > probe.baselineSequence })
        #expect(proofSequences == proofSequences.sorted() && Set(proofSequences).count == 2)
        let journal = try readJournal(profile)
        #expect(journal.pending == nil && journal.owned.count == 1 && !controller.coordinator.requiresRecovery)
        #expect(store.activeGroup(in: fixture.scope) == nil && fixture.metadataActive.isEmpty)
        #expect(fixture.effects.map(\.0) == [3, 4, 3])
        for member in store.groups(in: fixture.scope).flatMap(\.members) {
            let relative = try #require(member.layout), original = try #require(originals[member.windowHint])
            let global = SurfaceRect(x: fixture.displayArea.x + relative.x * fixture.displayArea.width,
                y: fixture.displayArea.y + relative.y * fixture.displayArea.height,
                width: relative.width * fixture.displayArea.width, height: relative.height * fixture.displayArea.height)
            #expect(abs(global.x - original.frame.x) < 1e-10 && abs(global.y - original.frame.y) < 1e-10)
            #expect(abs(global.width - original.frame.width) < 1e-10 && abs(global.height - original.frame.height) < 1e-10)
        }
        fixture.beforeRead = nil; fixture.beforeMinimizationRead = nil
        let bystanders = fixture.windows.filter { $0.key != target }
        try await controller.retireMinimized(target, in: fixture.scope, current: { probe.confirmed })
        #expect(fixture.windows[target]?.visibility == .stageSpace && fixture.windows.filter { $0.key != target } == bystanders)
        probe.candidate = false; probe.confirmed = false
        try await activate(groups[1], controller, fixture)
        #expect(fixture.windows[target] == originals[target] && fixture.focus == target)
        try await controller.release()
        #expect(fixture.windows == originals && !controller.holdsWindowDispatch)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [("member-presentation", false), ("context", false),
                                             ("scope", false), ("permission", false), ("frozen", false),
                                             ("member-presentation", true)])
    func aScreenCueDuringFinalHealthJoinsOnlyItsPrearmedObservation(_ scenario: (String, Bool)) async throws {
        let (change, continuing) = scenario
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        try await activate(groups[0], controller, fixture)
        fixture.activeChannel = continuing; fixture.continuationEnabled = continuing
        let completionReads = continuing ? 1 : 2
        let session = try #require(controller.session), target = groups[1].members[0].windowHint
        let probe = try interruptSecondHidePost(target, profile: profile, fixture: fixture, session: session,
            afterSealing: true)
        fixture.minimizationArea = .init(width: fixture.displayArea.width, height: fixture.displayArea.height + 1)
        let originalProbe = session.observeMinimizationTransition
        var currentMember = true, originalContext = true
        var arm: StageFinalMinimizationRead?, arms = 0, starts = 0, ends = 0, triggered = false
        session.armFinalMinimizationRead = { baseline, metadata in
            arms += 1
            #expect(probe.postReads == completionReads && !probe.triggered)
            #expect(baseline.sequence == fixture.sequence && baseline.focus == target)
            #expect(fixture.metadataActive == [metadata])
            #expect((try? readJournal(profile).pending?.entries.allSatisfy { $0.after != nil }) == true)
            let observation = StageFinalMinimizationRead(current: {
                originalContext && !session.isFrozen && fixture.metadataActive.contains(metadata)
            }, begin: {
                starts += 1
                // Like the real screen callback, install the pending cue before
                // returning control to the suspended directory producer.
                probe.candidate = true
                return Task {
                    guard originalContext, !session.isFrozen, fixture.metadataActive.contains(metadata),
                          let visible = baseline.windows[target] else { return nil }
                    return await originalProbe(visible)
                }
            }, end: {
                ends += 1
                if change == "member-presentation" {
                    // Finish runs before the original metadata defer releases
                    // its scope, including a successful minimize handoff.
                    #expect(fixture.metadataActive == [metadata])
                }
            })
            arm = observation
            return observation
        }
        session.observeMinimizationTransition = { _ in
            Issue.record("A final-read cue cannot start a replacement probe or capture a newer context")
            return nil
        }
        fixture.beforeHealth = {
            guard !triggered, probe.postReads == completionReads,
                  (try? readJournal(profile))?.pending?.entries.last?.after != nil else { return }
            // The actual post-HIDE reads are complete. A real screen/AX notification
            // can arrive during the final worker health wait, without needing
            // a redundant ordinary whole-roster read to discover it.
            triggered = true; probe.triggered = true; probe.baselineSequence = fixture.sequence
            fixture.windows[target]?.visibility = .minimized; fixture.focus = nil
            #expect(arm?.beginObservation() == true && probe.candidate)
            #expect(arm?.beginObservation() == true && starts == 1)
            // A fresh directory can remove ordinary member presentation while
            // the exact captured owner, receiver and input remain unchanged.
            currentMember = false
            switch change {
            case "context": originalContext = false; probe.current = false
            case "scope": fixture.cancelMetadataReadScopes()
            case "permission": fixture.health = false
            case "frozen": session.freeze()
            default: break
            }
        }
        do {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, current: { currentMember })
            Issue.record("A screen/minimize cue cannot commit the old selection")
        } catch let yielded as StageSelectionYieldedToMinimization {
            #expect(change == "member-presentation" && yielded.intent == probe.intent)
        } catch {
            #expect(change != "member-presentation")
        }
        #expect(triggered && arms == 1 && starts == 1 && ends == 1)
        #expect(probe.postReads == completionReads && fixture.metadataActive.isEmpty)
        #expect(fixture.effects.map(\.0) == [3, 4, 3])
        if change == "member-presentation" {
            #expect(probe.probes == 1 && probe.confirmed && fixture.minimizationReads.count == 2)
            #expect(fixture.minimizationCommits == 1 && !controller.coordinator.requiresRecovery)
            #expect(try readJournal(profile).pending == nil)
        } else {
            #expect(!probe.confirmed && fixture.minimizationCommits == 0)
            let pending = try #require(readJournal(profile).pending)
            #expect(pending.entries.allSatisfy { $0.after != nil })
            #expect(!pending.verifiedDirectoryCommit && controller.coordinator.requiresRecovery)
        }
        #expect(arm?.beginObservation() == false && starts == 1)
        fixture.beforeRead = nil; fixture.beforeHealth = nil
    }

    @Test(arguments: ["candidate", "scope", "bystander", "lifetime", "health", "shrink", "area-flap"])
    func interruptedHideRequiresTheOriginalTransitionAndTwoUnchangedWholeProofs(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session), target = groups[1].members[0].windowHint
        let probe = try interruptSecondHidePost(target, profile: profile, fixture: fixture, session: session)
        if change == "candidate" { probe.allowCandidate = false }
        if change == "scope" { probe.onProbe = { fixture.cancelMetadataReadScopes() } }
        let bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        fixture.beforeMinimizationRead = {
            let ordinal = fixture.minimizationReads.count + 1
            if change == "bystander", ordinal == 2 { fixture.windows[bystander]?.frame.x += 10 }
            if change == "lifetime", ordinal == 2, let state = fixture.windows[target] {
                fixture.windows[target] = .init(window: state.window, lifetime: UUID(), frame: state.frame, visibility: .minimized)
            }
            if change == "shrink" { fixture.minimizationArea = .init(width: fixture.displayArea.width, height: fixture.displayArea.height - 1) }
            if change == "area-flap" { fixture.minimizationArea = .init(width: fixture.displayArea.width, height: fixture.displayArea.height + Double(ordinal)) }
        }
        fixture.beforeHealth = { if probe.candidate && change == "health" { fixture.workerHealthy = false } }
        do {
            try await activate(groups[1], controller, fixture)
            Issue.record("An incomplete transition must leave the issued HIDE in the journal")
        } catch { #expect(!(error is StageSelectionYieldedToMinimization)) }
        let pending = try #require(readJournal(profile).pending)
        #expect(probe.triggered && probe.probes == 1 && !probe.confirmed)
        #expect(pending.entries.last?.action == .hide && pending.entries.last?.after == nil)
        #expect(!pending.verifiedDirectoryCommit && controller.coordinator.requiresRecovery && fixture.minimizationCommits == 0)
        #expect(fixture.effects.map(\.0) == [3, 4, 3] && store.activeGroup(in: fixture.scope) != groups[1].id)
        #expect(fixture.metadataActive.isEmpty)
    }

    @Test func interruptedLayoutSaveKeepsEveryOriginalUntilStrictSystemReturnCompletes() async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        let originals = fixture.windows
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session), target = groups[1].members[0].windowHint
        let probe = try interruptSecondHidePost(target, profile: profile, fixture: fixture, session: session)
        fixture.minimizationArea = .init(width: fixture.displayArea.width, height: fixture.displayArea.height + 1)
        fixture.beforeMinimizationCommit = { throw StageSwitchError.interrupted }
        do { try await activate(groups[1], controller, fixture); Issue.record("The interrupted durable boundary cannot yield") }
        catch { #expect(!(error is StageSelectionYieldedToMinimization)) }
        let saved = try readJournal(profile), pending = try #require(saved.pending)
        #expect(probe.triggered && !probe.confirmed && pending.entries.allSatisfy { $0.after != nil })
        #expect(saved.owned.count == 1 && !pending.verifiedDirectoryCommit)
        // Both durable files reopen after interruption; the old absolute return
        // frames remain in the WAL even though the equivalent ratios were saved.
        let reopenedStore = StageGroupStore(profile: profile)
        let reopened = try StageGroupCoordinator(store: reopenedStore, profile: profile)
        let requirements = try reopened.systemReturnRequirements(for: session.owner)
        #expect(requirements.count == 2 && requirements.allSatisfy { originals[$0.original.window] == $0.original })
        fixture.beforeRead = nil; fixture.beforeMinimizationCommit = nil; fixture.systemClose = true
        do { try await controller.handoffToSystem(); Issue.record("A still-minimized original is not a visible return") }
        catch { #expect((error as? StageSwitchError) == .recoveryRequired) }
        #expect(try readJournal(profile).pending != nil && controller.holdsWindowDispatch)
        let returned = requirements.filter { $0.original.window != target }
        #expect(returned.allSatisfy { fixture.windows[$0.original.window] == $0.original })
        // Model the original receiver becoming independently visible again. The
        // second handoff must perform its original dual proof before clearing WAL.
        fixture.windows[target] = originals[target]
        try await controller.handoffToSystem()
        #expect(fixture.windows == originals && !controller.holdsWindowDispatch)
        let finalJournal = try readJournal(profile)
        #expect(finalJournal.pending == nil && finalJournal.owned.isEmpty)
    }

    @Test(arguments: [false, true])
    func originalMinimizeNoticeAtTheSealedSelectionTailYieldsWithoutCommittingAndThenRetires(_ scoped: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = scoped
        fixture.stacking = fixture.windows.keys.sorted { $0.number < $1.number }
        let original = fixture.windows
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let target = groups[1].members[0].windowHint
        let lifetime = try #require(fixture.windows[target]?.lifetime)
        let notice = StageWindowMinimization(event: UUID(), window: target, lifetime: lifetime)
        var pending = false, proofReads = [UInt64](), healthAfterProof = false
        session.minimizationPending = { pending }
        session.confirmedMinimization = { pending ? notice : nil }
        session.minimizationIsCurrent = { pending && $0 == notice }
        fixture.beforeRead = { [unowned fixture] in
            if pending { proofReads.append(fixture.sequence + 1); return }
            guard let transaction = try? readJournal(profile).pending,
                  transaction.preferred == target, transaction.entries.last?.action == .hide,
                  transaction.entries.allSatisfy({ $0.after != nil }) else { return }
            pending = true
            fixture.windows[target]?.visibility = .minimized
            fixture.focus = nil
        }
        fixture.beforeHealth = { if pending { healthAfterProof = proofReads.count == 2 } }
        do {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, current: { !pending })
            Issue.record("The old selection must yield to the original minimize event")
        } catch let yielded as StageSelectionYieldedToMinimization { #expect(yielded.intent == notice) }
        #expect(pending && healthAfterProof && proofReads.count == 2)
        #expect(proofReads == proofReads.sorted() && Set(proofReads).count == 2)
        #expect(fixture.metadataActive.isEmpty && !controller.coordinator.requiresRecovery)
        #expect(try readJournal(profile).pending == nil)
        #expect(store.activeGroup(in: fixture.scope) == nil)
        #expect(fixture.effects.map(\.0) == [3, 4, 3])
        fixture.beforeRead = nil; fixture.beforeHealth = nil
        let bystanders = fixture.windows.filter { $0.key != target }
        try await controller.retireMinimized(target, in: fixture.scope, current: { pending })
        #expect(fixture.windows[target]?.visibility == .stageSpace)
        #expect(fixture.windows.filter { $0.key != target } == bystanders)
        pending = false
        try await activate(groups[1], controller, fixture)
        #expect(fixture.windows[target]?.visibility == .visible && fixture.focus == target)
        try await controller.release()
        #expect(fixture.windows == original && !controller.holdsWindowDispatch)
    }

    @Test(arguments: ["unsealed", "bystander", "health", "event"])
    func minimizeTailCannotRetireUnconfirmedWritesOrChangedAuthority(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let target = groups[1].members[0].windowHint
        let bystander = try #require(fixture.windows.keys.first { $0.number == 3 })
        let notice = StageWindowMinimization(event: UUID(), window: target,
            lifetime: try #require(fixture.windows[target]?.lifetime))
        var pending = false, eventCurrent = true, proofReads = 0, healthReached = false
        session.minimizationPending = { pending }
        session.confirmedMinimization = { pending ? notice : nil }
        session.minimizationIsCurrent = { pending && eventCurrent && $0 == notice }
        fixture.beforeRead = { [unowned fixture] in
            if pending {
                proofReads += 1
                if change == "bystander", proofReads == 2 { fixture.windows[bystander]?.frame.x += 15 }
                return
            }
            guard let transaction = try? readJournal(profile).pending,
                  transaction.preferred == target, let last = transaction.entries.last, last.action == .hide,
                  let intent = last.intent, fixture.writeIntents.contains(intent),
                  change == "unsealed" || transaction.entries.allSatisfy({ $0.after != nil }) else { return }
            pending = true; fixture.windows[target]?.visibility = .minimized; fixture.focus = nil
        }
        fixture.beforeHealth = { [unowned fixture] in
            guard pending else { return }
            healthReached = true
            if change == "health" { fixture.workerHealthy = false }
            if change == "event" { eventCurrent = false }
        }
        do {
            try await controller.activate(groups[1].id, member: groups[1].members[0].id, in: fixture.scope,
                consent: true, current: { !pending })
            Issue.record("Changed or unconfirmed evidence cannot finish the old transaction")
        } catch { #expect(!(error is StageSelectionYieldedToMinimization)) }
        let transaction = try #require(readJournal(profile).pending)
        #expect(pending && !transaction.verifiedDirectoryCommit && controller.coordinator.requiresRecovery)
        #expect(store.activeGroup(in: fixture.scope) != groups[1].id)
        if change == "unsealed" {
            #expect(transaction.entries.last?.after == nil && !healthReached && proofReads == 0)
        } else if change == "bystander" { #expect(proofReads == 2 && !healthReached) }
        else { #expect(proofReads == 2 && healthReached) }
        #expect(fixture.metadataActive.isEmpty)
        fixture.beforeRead = nil; fixture.beforeHealth = nil
    }

    @Test(arguments: ["settled", "again", "expired", "no-deadline", "expires-during-read", "other-window", "lifetime",
                      "frame", "owner", "scope", "ownership", "generic-incomplete", "context", "cancelled", "revoked-scope"])
    func originalMinimizeClassificationGetsAtMostOneCompleteReadInsideItsOriginalDeadline(_ fault: String) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session), target = groups[0].members[0].windowHint
        let original = try #require(fixture.windows[target]), writes = fixture.effects.count
        let event = StageWindowMinimization(event: UUID(), window: target, lifetime: original.lifetime)
        fixture.windows[target]?.visibility = .minimized; fixture.focus = nil; fixture.metadataEnabled = true
        var current = true, now: TimeInterval = 100, attempts = 0, ends = 0, baseline: UInt64 = 0
        session.minimizationObservationUptime = { now }
        session.minimizationPending = { true }; session.minimizationIsCurrent = { $0 == event && current }
        fixture.minimizationObservationDeadline = fault == "no-deadline" ? nil : (fault == "expired" ? 99 : 101)
        session.beginMinimizationRetirement = { _, _ in baseline = fixture.sequence; return event }
        session.endMinimizationRetirement = { _ in ends += 1 }
        fixture.beforeMinimizationRead = {
            attempts += 1
            if attempts == 2 && fault == "expires-during-read" { now = 102; return }
            guard attempts == 1 || fault == "again" else { return }
            if fault == "ownership" { throw StageSwitchError.ownership }
            if fault == "generic-incomplete" { throw StageSwitchError.incomplete }
            let metadata = try #require(fixture.metadataActive.first)
            if fault == "context" { current = false }
            if fault == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
            if fault == "revoked-scope" { fixture.cancelMetadataReadScopes() }
            var frame = original.frame
            if fault == "frame" { frame.x += 1 }
            let owner = fault == "owner" ? StageEngineOwner(spacesCandidate: session.owner.environment,
                generation: session.owner.generation, evidence: UUID()) : session.owner
            throw StageMinimizationClassificationPending(owner: owner, intent: event,
                metadata: fault == "scope" ? .init(purpose: .hide) : metadata,
                baselineSequence: baseline,
                window: fault == "other-window" ? .init(pid: target.pid, birth: target.birth, number: target.number + 100) : target,
                lifetime: fault == "lifetime" ? UUID() : original.lifetime, membership: 60, frame: frame)
        }
        let action = Task { try await controller.retireMinimized(target, in: fixture.scope, current: { current }) }
        if fault == "settled" { try await action.value }
        else { await #expect(throws: (any Error).self) { try await action.value } }
        #expect(ends == 1 && fixture.metadataActive.isEmpty && fixture.effects.count == writes + 1)
        #expect(attempts == (fault == "settled" ? 3 : (["again", "expires-during-read"].contains(fault) ? 2 : 1)))
        if fault == "settled" {
            #expect(fixture.minimizationReads.count == 2 && fixture.minimizationCommits == 1)
            #expect(fixture.minimizationReads[1].sequence > fixture.minimizationReads[0].sequence)
            #expect(try readJournal(profile).pending == nil)
            fixture.beforeMinimizationRead = nil
            session.minimizationPending = { false }; session.minimizationIsCurrent = { _ in false }
            try await activate(groups[0], controller, fixture)
            #expect(fixture.windows[target] == original)
            try await controller.release()
        } else {
            #expect(fixture.minimizationReads.count == (fault == "expires-during-read" ? 1 : 0))
            #expect(fixture.minimizationCommits == 0 && controller.coordinator.requiresRecovery)
            #expect(try readJournal(profile).pending?.entries.first?.after == nil)
        }
    }

    @Test(arguments: ["returned", "heldPeer", "noReceipt", "differentReceiver", "scopeMissing"], [false, true])
    func soleOriginalOwnerRequiresItsOwnScopeAndTwoMatchingPostHideReads(_ caseName: String,
        observedSingleton: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(3)
        defer { try? FileManager.default.removeItem(at: profile) }
        if observedSingleton {
            let members = Set(groups.flatMap { $0.members.map(\.windowHint) })
            fixture.windows = fixture.windows.filter { members.contains($0.key) }
        }
        let controller = try await spacesController(profile, store, fixture)
        let selectedNumber: UInt32 = caseName == "heldPeer" ? 1 : 3
        let selected = try #require(groups.first { $0.members[0].windowHint.number == selectedNumber })
        try await activate(selected, controller, fixture)
        let session = try #require(controller.session)
        let target = selected.members[0].windowHint, before = try #require(fixture.windows[target])
        let transition = observedSingleton ? try await idleMinimizationRevalidation(selected, store: store,
            fixture: fixture, session: session, observedSingleton: true) : nil
        let notice = transition?.intent ?? StageWindowMinimization(event: UUID(), window: target, lifetime: before.lifetime)
        let source = StageFocuslessApplication(pid: target.pid, birth: target.birth)
        let finder = StageNativeFocusEndpoint.finderDesktop(pid: 77, birth: 770)
        fixture.metadataEnabled = true
        fixture.windows[target]?.visibility = .minimized
        fixture.focus = nil
        fixture.focuslessApplication = source
        fixture.nativeFocusEndpoint = .noFocusedWindow(source)
        if caseName == "heldPeer" {
            fixture.measuredHeldOwnerPeer = try #require(fixture.windows.values.first { $0.window.number == 2 && $0.visibility == .stageSpace })
        }
        fixture.singleMinimizedOwner = caseName == "scopeMissing" ? nil : target
        fixture.originalHandoffEndpoint = caseName == "noReceipt" ? nil : finder
        fixture.minimizationObservationDeadline = 102
        fixture.afterVisibilityWrite = {
            fixture.focuslessApplication = nil
            fixture.nativeFocusEndpoint = caseName == "differentReceiver" ? .finderDesktop(pid: 77, birth: 771) : finder
        }
        session.minimizationObservationUptime = { 100 }
        session.minimizationInputCounters = { $0 == notice ? [1, 2, 3, 4, 5] : nil }
        session.minimizationPending = { true }
        session.minimizationIsCurrent = { $0 == notice }
        session.beginMinimizationRetirement = { command, _ in
            command.minimizationOrigin?.notice == notice ? notice : nil
        }
        let count = fixture.writeIntents.count
        if caseName == "returned" || caseName == "heldPeer" {
            try await controller.retireMinimized(target, in: fixture.scope, revalidation: transition,
                originalNotice: notice, current: { true })
            #expect(fixture.minimizationReads.count == (observedSingleton ? 4 : 2))
            #expect(fixture.minimizationCommits == (observedSingleton ? 2 : 1))
            #expect(fixture.windows[target]?.visibility == .stageSpace && fixture.writeIntents.count == count + 1)
            #expect(try readJournal(profile).pending == nil)
        } else if caseName == "scopeMissing" {
            await #expect(throws: StageSwitchError.minimizationFocusHandoffRequired) {
                try await controller.retireMinimized(target, in: fixture.scope, revalidation: transition,
                    originalNotice: notice, current: { true })
            }
            #expect(try readJournal(profile).pending == nil)
            #expect(fixture.writeIntents.count == count)
        } else {
            await #expect(throws: StageSwitchError.incomplete) {
                try await controller.retireMinimized(target, in: fixture.scope, revalidation: transition,
                    originalNotice: notice, current: { true })
            }
            #expect(try readJournal(profile).pending != nil)
            #expect(fixture.minimizationCommits == (observedSingleton ? 1 : 0))
        }
    }

    @Test func confirmedMinimizeWithoutVisibleBaselineCompletesTheInstalledRetirementHook() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        fixture.metadataEnabled = true
        let target = groups[0].members[0].windowHint, original = try #require(fixture.windows[target])
        let event = StageWindowMinimization(event: UUID(), window: target, lifetime: original.lifetime)
        fixture.windows[target]?.visibility = .minimized
        fixture.focus = fixture.windows.keys.first { $0 != target && fixture.windows[$0]?.visibility == .visible }
        let bystanders = fixture.windows.filter { $0.key != target }, area = fixture.displayArea
        session.minimizationPending = { true }
        session.minimizationIsCurrent = { $0 == event }
        var starts = 0, ends = 0
        session.beginMinimizationRetirement = { command, metadata in
            starts += 1
            #expect(command.before.visibility == .minimized && command.before.window == target)
            #expect(metadata.purpose == .hide && fixture.metadataActive == [metadata])
            #expect(fixture.minimizationReads.isEmpty && fixture.minimizationCommits == 0)
            return event
        }
        session.endMinimizationRetirement = { _ in ends += 1 }
        try await controller.retireMinimized(target, in: fixture.scope, revalidation: nil, current: { true })
        #expect(starts == 1 && ends == 1 && fixture.metadataActive.isEmpty)
        #expect(fixture.minimizationReads.count == 2 && fixture.minimizationCommits == 1)
        #expect(fixture.minimizationReads.allSatisfy { $0.workArea == area })
        #expect(fixture.windows[target]?.visibility == .stageSpace && fixture.windows.filter { $0.key != target } == bystanders)
        #expect(try readJournal(profile).pending == nil)
        session.minimizationPending = { false }; session.minimizationIsCurrent = { _ in false }
        try await activate(groups[0], controller, fixture)
        #expect(fixture.windows[target] == original && fixture.focus == target)
        try await controller.release()
        #expect(!controller.holdsWindowDispatch)
    }

    @Test(arguments: ["same", "different-process-birth", "unknown", "empty-application"])
    func aSecondPostYellowDesktopReadCannotSubstituteAnotherUnnumberedEndpoint(_ change: String) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        fixture.metadataEnabled = true
        let window = groups[0].members[0].windowHint, original = try #require(fixture.windows[window])
        let event = StageWindowMinimization(event: UUID(), window: window, lifetime: original.lifetime)
        fixture.windows[window]?.visibility = .minimized
        fixture.focus = nil
        fixture.nativeFocusEndpoint = .finderDesktop(pid: 77, birth: 770)
        session.minimizationPending = { true }
        session.minimizationIsCurrent = { $0 == event }
        session.beginMinimizationRetirement = { _, _ in event }
        fixture.beforeMinimizationRead = {
            guard fixture.minimizationReads.count == 1 else { return }
            switch change {
            case "different-process-birth": fixture.nativeFocusEndpoint = .finderDesktop(pid: 77, birth: 771)
            case "unknown": fixture.nativeFocusEndpoint = nil
            case "empty-application": fixture.nativeFocusEndpoint = .noFocusedWindow(.init(pid: 77, birth: 770))
            default: break
            }
        }
        if change == "same" {
            try await controller.retireMinimized(window, in: fixture.scope, current: { true })
            let journal = try readJournal(profile)
            #expect(fixture.minimizationCommits == 1 && journal.pending == nil)
        } else {
            await #expect(throws: StageSwitchError.incomplete) {
                try await controller.retireMinimized(window, in: fixture.scope, current: { true })
            }
            let journal = try readJournal(profile)
            #expect(fixture.minimizationCommits == 0 && journal.pending != nil)
        }
        #expect(fixture.minimizationReads.count == 2)
        session.minimizationPending = { false }
        session.minimizationIsCurrent = { _ in false }
        if change == "same" { try await controller.release() }
        else {
            await #expect(throws: StageSwitchError.recoveryRequired) { try await controller.release() }
            #expect(try readJournal(profile).pending != nil)
        }
    }

    @Test(arguments: ["finder", "visible", "ordinary-empty", "missing-endpoint", "first-owner", "different-Finder-birth",
                      "foreign-window", "held-receiver", "receiver-replaced", "source-reacquired", "deadline"])
    func originalWorkerHandoffRequiresAnIndependentNaturalEndpoint(_ boundary: String) {
        let fixture = EngineFixture()
        let source = NativeSpaceWindow(pid: 22, birth: 220, number: 4)
        let other = NativeSpaceWindow(pid: 33, birth: 330, number: 8)
        let originalOwner = StageFocuslessApplication(pid: source.pid, birth: source.birth)
        let frame = SurfaceRect(width: 400, height: 300)
        let mini = StageWindowState(window: source, lifetime: UUID(), frame: frame, visibility: .minimized)
        let visible = StageWindowState(window: other, lifetime: UUID(), frame: frame,
                                      visibility: boundary == "held-receiver" ? .stageSpace : .visible)
        let desktop = StageNativeFocusEndpoint.finderDesktop(pid: 77, birth: 770)
        let usesWindow = ["visible", "foreign-window", "held-receiver", "receiver-replaced"].contains(boundary)
        let expected: StageNativeFocusEndpoint = usesWindow ? .window(other) : desktop
        let before = StageWindowSample(scope: fixture.scope, generation: fixture.epoch, sequence: 1, workArea: frame,
            windows: [source: mini, other: visible], focus: nil, nativeID: 22, focuslessApplication: originalOwner,
            nativeFocusEndpoint: boundary == "first-owner" ? desktop : .noFocusedWindow(originalOwner))
        var observed: StageNativeFocusEndpoint? = expected
        switch boundary {
        case "ordinary-empty": observed = .noFocusedWindow(.init(pid: 77, birth: 770))
        case "missing-endpoint": observed = nil
        case "different-Finder-birth": observed = .finderDesktop(pid: 77, birth: 771)
        case "source-reacquired": observed = .window(source)
        default: break
        }
        let receiver = boundary == "receiver-replaced"
            ? StageWindowState(window: other, lifetime: UUID(), frame: frame, visibility: .visible) : visible
        let hidden = StageWindowState(window: source, lifetime: mini.lifetime, frame: frame, visibility: .stageSpace, hiddenSpaceID: 41)
        let after = StageWindowSample(scope: fixture.scope, generation: fixture.epoch, sequence: 2, workArea: frame,
            windows: [source: hidden, other: receiver], focus: usesWindow ? other : nil, nativeID: 22,
            foreignFocusScope: boundary == "foreign-window" ? fixture.scope : nil, nativeFocusEndpoint: observed)
        let proof = StageMinimizationHandoff(endpoint: expected, deadline: 4)
        #expect(proof.confirms(source: source, before: before, after: after, now: boundary == "deadline" ? 4 : 3)
                == (boundary == "visible" || boundary == "finder"))
    }

    @Test(arguments: [false, true])
    func lastNativeMinimizationWithFocuslessOriginalOwnerRefusesBeforeJournal(_ withBaseline: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session), target = groups[0].members[0].windowHint
        let transition = withBaseline ? try await idleMinimizationRevalidation(groups[0], store: store,
            fixture: fixture, session: session) : nil
        fixture.windows[target]?.visibility = .minimized
        fixture.focus = nil
        fixture.focuslessApplication = .init(pid: target.pid, birth: target.birth)
        let windows = fixture.windows, directory = store.directory, writes = fixture.writeIntents, prepared = fixture.prepared
        let journal = profile.appendingPathComponent("stage-visibility-v1.json"), originalBytes = try Data(contentsOf: journal)
        #expect(windows.values.contains { $0.window.pid != target.pid && $0.visibility == .visible })
        await #expect(throws: StageSwitchError.minimizationFocusHandoffRequired) {
            try await controller.retireMinimized(target, in: fixture.scope, revalidation: transition, current: { true })
        }
        #expect(try Data(contentsOf: journal) == originalBytes)
        #expect(store.directory == directory && fixture.windows == windows && fixture.focus == nil)
        #expect(fixture.prepared == prepared && fixture.writeIntents == writes && fixture.minimizationCommits == 0)
        #expect(!controller.coordinator.requiresRecovery)
        fixture.systemClose = true
        try await controller.handoffToSystem()
        #expect(fixture.windows[target] == windows[target] && !controller.holdsWindowDispatch)
    }

    @Test(arguments: [false, true])
    func ownerScopeReadBeforeJournalRequiresTheExactPreviouslyHeldGroup(_ changed: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        fixture.metadataEnabled = true
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let source = groups[0].members[0].windowHint, peer = groups[1].members[0].windowHint
        let parked = try #require(fixture.windows[peer])
        #expect(parked.visibility == .stageSpace && parked.hiddenSpaceID != nil)
        let notice = StageWindowMinimization(event: UUID(), window: source, lifetime: try #require(fixture.windows[source]?.lifetime))
        session.minimizationIsCurrent = { $0 == notice }
        session.minimizationInputCounters = { $0 == notice ? [1,2,3,4,5] : nil }
        fixture.windows[source]?.visibility = .minimized
        fixture.focus = nil
        let owner = StageFocuslessApplication(pid:source.pid, birth:source.birth)
        fixture.focuslessApplication = owner; fixture.nativeFocusEndpoint = .noFocusedWindow(owner)
        if changed { fixture.windows[peer]?.frame.x += 2 }
        let path = profile.appendingPathComponent("stage-visibility-v1.json"), before = try Data(contentsOf:path)
        await #expect(throws: StageSwitchError.minimizationFocusHandoffRequired) {
            try await controller.retireMinimized(source,in:fixture.scope,originalNotice:notice,current:{true})
        }
        #expect(try Data(contentsOf:path) == before)
        if changed { #expect(fixture.observedOwnerPeers.isEmpty) }
        else {
            let saved = try #require(fixture.observedOwnerPeers.last ?? nil)
            #expect(saved.state == parked && saved.group == groups[1].id && saved.member == groups[1].members[0].id)
        }
    }

    @Test(arguments: ["visible-focus", "visible-sibling", "other-front-app"])
    func nativeMinimizationHandoffControls(_ handoff: String) async throws {
        let (profile, store, _, fixture, groups) = try setup(handoff == "visible-sibling" ? 1 : 2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let target = groups[0].members[0].windowHint, original = try #require(fixture.windows[target])
        fixture.windows[target]?.visibility = .minimized
        let other = try #require(fixture.windows.values.first { $0.visibility == .visible })
        fixture.focus = handoff == "visible-focus" ? other.window : nil
        fixture.focuslessApplication = fixture.focus == nil ? .init(pid: other.window.pid, birth: other.window.birth) : nil
        #expect((other.window.pid == target.pid) == (handoff == "visible-sibling"))
        try await controller.retireMinimized(target, in: fixture.scope, current: { true })
        #expect(fixture.windows[target]?.visibility == .stageSpace && fixture.windows[other.window] == other)
        #expect(try readJournal(profile).pending == nil)
        try await activate(groups[0], controller, fixture)
        #expect(fixture.windows[target] == original && fixture.focus == target)
        try await controller.release()
    }

    @Test func nativeMinimizationChangedFrontOwnerDuringHealthRefusesBeforeWorkerWrite() async throws {
        let (profile, store, _, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = try await spacesController(profile, store, fixture)
        try await activate(groups[0], controller, fixture)
        let target = groups[0].members[0].windowHint
        fixture.windows[target]?.visibility = .minimized
        fixture.focus = nil
        let other = try #require(fixture.windows.values.first { $0.visibility == .visible && $0.window.pid != target.pid })
        fixture.focuslessApplication = .init(pid: other.window.pid, birth: other.window.birth)
        fixture.onPrimitiveHealth = { command in
            if command.before.window == target && command.before.visibility == .minimized {
                fixture.focuslessApplication = .init(pid: target.pid, birth: target.birth)
            }
        }
        let windows = fixture.windows, prepared = fixture.prepared, writes = fixture.writeIntents
        await #expect(throws: StageSwitchError.minimizationFocusHandoffRequired) {
            try await controller.retireMinimized(target, in: fixture.scope, current: { true })
        }
        let entry = try #require(readJournal(profile).pending?.entries.first)
        #expect(entry.before == windows[target] && entry.after == nil && controller.coordinator.requiresRecovery)
        #expect(fixture.prepared == prepared && fixture.writeIntents == writes && fixture.windows == windows)
        fixture.systemClose = true
        try await controller.handoffToSystem()
        let closed = try readJournal(profile)
        #expect(closed.pending == nil && closed.owned.isEmpty && !controller.holdsWindowDispatch)
        #expect(fixture.windows[target] == windows[target])
    }

    @Test(arguments: [false, true])
    func yellowMinimizeRetiresOnlyTheObservedWindowAndReturnsThroughTheSameGroupEngine(_ terminalFrame: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()), witness: fixture, transport: fixture)
        }
        try await activate(groups[0], controller, fixture)
        let target = groups[0].members[0].windowHint
        fixture.windows[target]?.visibility = .minimized
        fixture.focus = fixture.windows.keys.first { $0 != target && fixture.windows[$0]?.visibility == .visible }
        let bystanders = fixture.windows.filter { $0.key != target }
        fixture.metadataEnabled = terminalFrame
        var minimizedWrite: UUID?
        fixture.visibilityTerminalReply = { op, command, legacy in
            guard op == 3, command.before.visibility == .minimized else { return legacy }
            minimizedWrite = command.intent
            guard terminalFrame else { return legacy }
            return .init(status: 0, flags: 2 | 4 | 8 | 32 | 128, intent: command.intent, nativeID: 60,
                frame: command.before.frame, minimizationObservationDeadline: legacy.minimizationObservationDeadline,
                minimizationHandoffEndpoint: legacy.minimizationHandoffEndpoint)
        }
        try await controller.retireMinimized(target, in:fixture.scope, current:{ true })
        let originalReadback = minimizedWrite.map { fixture.writtenReadbackIntents.contains($0) } == true
        #expect(originalReadback && fixture.windows[target]?.visibility == .stageSpace)
        #expect(fixture.windows.filter { $0.key != target } == bystanders)
        try await activate(groups[0], controller, fixture)
        #expect(fixture.windows[target]?.visibility == .visible && fixture.focus == target)
        try await controller.release()
    }

    @Test(arguments: [false, true]) func explicitSpacesSelectionCanStartFromDesktopOrAnUnmanagedWindow(_ unmanaged: Bool) async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let managed = Set(groups.flatMap(\.members).map(\.windowHint))
        fixture.focus = unmanaged ? fixture.windows.keys.first { !managed.contains($0) } : nil
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()), witness: fixture, transport: fixture)
        }
        try await activate(groups[1], controller, fixture)
        let selected = groups[1].members[0].windowHint
        #expect(fixture.focus == selected && fixture.windows[selected]?.visibility == .visible)
        #expect(fixture.windows.filter { !managed.contains($0.key) }.allSatisfy { $0.value.visibility == .visible })
        try await controller.release()
    }

    @Test func wallpaperReturnVerifiesOwnedVisibilityWithoutRequiringOrChangingKeyboardFocus() async throws {
        let (profile, store, _, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let controller = StageWindowEngineController(coordinator: try StageGroupCoordinator(store: store, profile: profile))
        _ = try await controller.configureSpacesCandidate(for: environment, exclusive: { true }) { env in
            StageEngineSession(owner: .init(spacesCandidate: env, generation: fixture.epoch, evidence: UUID()), witness: fixture, transport: fixture)
        }
        try await activate(groups[0], controller, fixture)
        let session = try #require(controller.session)
        let effects = fixture.effects.count, ordinaryEffects = fixture.ordinaryEffects.count
        fixture.focus = nil
        let returned = try await session.read(fixture.scope)
        #expect(!controller.coordinator.observesActiveGroup(returned, owner: session.owner))
        #expect(controller.coordinator.observesActiveGroup(returned, owner: session.owner, requiringActiveFocus: false))
        #expect(fixture.focus == nil && fixture.effects.count == effects && fixture.ordinaryEffects.count == ordinaryEffects)
        var changed = returned.windows
        let hidden = groups[1].members[0].windowHint
        changed[hidden]?.visibility = .visible
        changed[hidden]?.hiddenSpaceID = nil
        let escaped = StageWindowSample(scope: returned.scope, generation: returned.generation, sequence: returned.sequence + 1,
            workArea: returned.workArea, windows: changed, focus: nil, nativeID: returned.nativeID)
        #expect(!controller.coordinator.observesActiveGroup(escaped, owner: session.owner, requiringActiveFocus: false))
        fixture.focus = groups[0].members[0].windowHint
        try await controller.release()
    }

    @Test func ownWindowAndCandidateProvenanceDoNotCreateReleaseQualification() {
        let incomplete = StageEngineQualification(backend: .spaces, environment: environment, evidence: UUID(),
            checks: [.validatedRoute: .pass, .exactSIPBuild: .pass])
        #expect(!incomplete.admits(environment))
        #expect(StageEngineQualification.choose([incomplete, qualification(.corner)], in: environment) == nil)
        #expect(!IndependentStagePolicy.mirrorsAppleStrip && !IndependentStagePolicy.allowsCornerFallback)
    }

    @Test(arguments: [false, true]) func aNewerGroupCanReuseOnlyIndependentlySettledWork(_ afterHide: Bool) async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        let target = groups[1], latest = groups[2]
        let departing = groups[0].members[0]
        f.windows[departing.windowHint]?.frame.x += 27
        let original = try #require(f.windows[departing.windowHint])
        let bystanders = f.windows.filter { $0.key.number > 3 }
        var queued = false
        f.withdrawal = .confirmed
        if afterHide { f.afterVisibilityWrite = { queued = true } }
        else { f.afterPrepare = { _ in queued = true } }
        await #expect(throws: StageSwitchError.superseded) {
            try await engine.activate(target.id, member: target.members[0].id, in: f.scope, consent: true,
                                      current: { !queued }, newerChoice: { queued })
        }
        #expect(f.revokes == 0 && !engine.coordinator.requiresRecovery)
        #expect(store.activeGroup(in: f.scope) == nil && f.ordinaryEffects == [.focus])
        let pending = try readJournal(profile)
        #expect(pending.pending == nil && pending.owned.count == (afterHide ? 1 : 0))
        if afterHide {
            #expect(f.prepared == f.confirmed && f.effects.count == 1)
            #expect(StageGroupStore(profile: profile).groups(in: f.scope)[0].members[0].layout ==
                    StageGroupWindow.relativeFrame(original.frame, in: f.displayArea))
        } else {
            #expect(f.effects.isEmpty && f.withdrawn == f.prepared && f.withdrawn.count == 1)
        }
        f.afterVisibilityWrite = nil
        f.afterPrepare = nil
        try await activate(latest, engine, f)
        #expect(f.focus == latest.members[0].windowHint && store.activeGroup(in: f.scope) == latest.id)
        try await activate(groups[0], engine, f)
        #expect(f.windows[departing.windowHint] == original && f.windows.filter { $0.key.number > 3 } == bystanders)
    }

    @Test(arguments: [false, true])
    func newerCardDuringReadOnlyHealthYieldsOnlyAnUnchangedRoster(_ userMovedWindow: Bool) async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        var queued = false
        f.onPrimitiveHealth = { command in
            guard command.action == .hide && !queued else { return }
            queued = true
            if userMovedWindow { f.windows[command.before.window]?.frame.x += 12 }
        }
        let attempted = groups[1], latest = groups[2]
        await #expect(throws: userMovedWindow ? StageSwitchError.recoveryRequired : .superseded) {
            try await engine.activate(attempted.id, member: nil, in: f.scope, consent: true,
                                      current: { !queued }, newerChoice: { queued })
        }
        #expect(queued && f.ordinaryEffects == [.focus])
        #expect(f.prepared.isEmpty && f.writeIntents.isEmpty && f.effects.isEmpty)
        #expect(store.activeGroup(in: f.scope) != attempted.id)
        #expect(engine.coordinator.requiresRecovery == userMovedWindow)
        if !userMovedWindow {
            #expect(f.revokes == 0)
            f.onPrimitiveHealth = nil
            try await activate(latest, engine, f)
            #expect(store.activeGroup(in: f.scope) == latest.id && f.focus == latest.members[0].windowHint)
        }
    }

    @Test func aQueuedClickCannotDischargeAnUnknownHide() async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        var queued = false
        f.afterVisibilityWrite = { queued = true }
        f.badReadback = groups[0].members[0].windowHint.number
        await #expect(throws: StageSwitchError.incomplete) {
            try await engine.activate(groups[1].id, member: groups[1].members[0].id, in: f.scope, consent: true,
                                      current: { !queued }, newerChoice: { queued })
        }
        #expect(queued && engine.coordinator.requiresRecovery && engine.session?.isFrozen == true)
        #expect(f.effects.count == 1 && store.activeGroup(in: f.scope) == nil)
        let entry = try #require(readJournal(profile).pending?.entries.last)
        #expect(entry.action == .hide && entry.after == nil)
    }

    @Test func aBystanderChangeDuringHandoffRetainsTheSealedLease() async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        let bystander = try #require(f.windows.keys.first { $0.number == 4 })
        var queued = false, observations = 0
        f.afterVisibilityWrite = { queued = true }
        f.beforeRead = { [unowned f] in
            if queued && !f.confirmed.isEmpty {
                observations += 1
                if observations == 2 { f.windows[bystander]?.frame.x += 15 }
            }
        }
        await #expect(throws: StageSwitchError.interrupted) {
            try await engine.activate(groups[1].id, member: groups[1].members[0].id, in: f.scope, consent: true,
                                      current: { !queued }, newerChoice: { queued })
        }
        #expect(observations == 2 && engine.coordinator.requiresRecovery && f.effects.count == 1)
        let journal = try readJournal(profile)
        #expect(journal.pending != nil && journal.owned.count == 1 && store.activeGroup(in: f.scope) == nil)
    }

    @Test(arguments: [false, true]) func withdrawnHidePreservesEarlierIntentsAndTheUsersFocus(_ hasEarlierFocus: Bool) async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        let user = try #require(f.windows.keys.first { $0.number == 4 })
        let original = f.windows
        f.withdrawal = .confirmed
        f.afterPrepare = { [unowned f] _ in f.focus = user }
        await #expect(throws: StageSwitchError.interrupted) {
            try await activate(groups[hasEarlierFocus ? 1 : 0], engine, f)
        }
        let attempted = try #require(f.withdrawalAttempts.first)
        #expect(f.withdrawalAttempts.count == 1 && f.withdrawn == [attempted.intent] && f.effects.isEmpty)
        #expect(f.windows == original && f.focus == user && f.ordinaryEffects == (hasEarlierFocus ? [.focus] : []))
        let journal = try readJournal(profile)
        let proof = try #require(journal.lastWithdrawnHide)
        #expect(proof.owner == engine.session?.owner && proof.owner.generation == attempted.generation)
        #expect(proof.scope == attempted.scope && proof.nativeID == attempted.nativeID && proof.before == attempted.before)
        #expect(proof.intent == attempted.intent && proof.group == attempted.group && proof.member == attempted.member)
        #expect(journal.owned.isEmpty && journal.owner == proof.owner)
        let reopened = try StageGroupCoordinator(store: store, profile: profile)
        #expect(reopened.requiresRecovery == hasEarlierFocus && reopened.retainedOwner == journal.owner)
        if hasEarlierFocus {
            let earlier = try #require(journal.pending)
            #expect(earlier.intent == proof.transaction && earlier.yieldedFocus == user)
            #expect(earlier.entries.count == 1 && earlier.entries[0].action == .focus && earlier.entries[0].after != nil)
        }
        try await engine.release()
        #expect(f.closes == 1 && f.focus == user && f.windows == original && f.effects.isEmpty)
        #expect(f.ordinaryEffects == (hasEarlierFocus ? [.focus] : []))
        #expect(!engine.coordinator.hasWindowAuthority && store.activeGroup(in: f.scope) == nil)
        #expect(try readJournal(profile).lastInterruptedRelease?.focus == (hasEarlierFocus ? user : nil))
    }

    @Test(arguments: [EngineFixture.Withdrawal.denied, .lostReply])
    private func missingWorkerOrGuardianAcknowledgementRetainsTheMayHaveIssuedEntry(_ mode: EngineFixture.Withdrawal) async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        let user = try #require(f.windows.keys.first { $0.number == 4 })
        f.withdrawal = mode
        f.afterPrepare = { [unowned f] _ in f.focus = user }
        await #expect(throws: StageSwitchError.interrupted) { try await activate(groups[0], engine, f) }
        let journal = try readJournal(profile), entry = try #require(journal.pending?.entries.last)
        #expect(f.withdrawalAttempts.count == 1 && f.withdrawn.isEmpty && f.effects.isEmpty && f.ordinaryEffects.isEmpty)
        #expect(entry.intent == f.withdrawalAttempts.first?.intent && entry.after == nil && journal.lastWithdrawnHide == nil)
        #expect(try StageGroupCoordinator(store: store, profile: profile).requiresRecovery)
        await #expect(throws: StageSwitchError.recoveryRequired) { try await engine.release() }
        #expect(f.focus == user && f.effects.isEmpty && f.closes == 0)
    }

    @Test func lostPrepareReplyAndUnknownSubmittedHideCannotBeWithdrawn() async throws {
        for afterSubmit in [false, true] {
            let (profile, _, engine, f, groups) = try setup()
            defer { try? FileManager.default.removeItem(at: profile) }
            try await bind(engine, f, qualification(.corner))
            f.withdrawal = .confirmed
            if afterSubmit { f.unknownHide = 2 } else { f.prepareReplyLost = true }
            await #expect(throws: StageSwitchError.incomplete) { try await activate(groups[0], engine, f) }
            let journal = try readJournal(profile)
            #expect(f.prepared.count == 1 && f.withdrawalAttempts.isEmpty && journal.lastWithdrawnHide == nil)
            #expect(f.effects.count == (afterSubmit ? 1 : 0) && journal.pending?.entries.count == 1)
            #expect(journal.pending?.entries.first?.after == nil && engine.coordinator.requiresRecovery)
        }
    }

    @Test(arguments: [false, true]) func lostHideTransportMayWithdrawOnlyBeforeRustTakesTheTicket(_ admitted: Bool) async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        f.withdrawal = .confirmed
        f.loseHideTransportAfterAdmission = admitted
        await #expect(throws: admitted ? StageSwitchError.incomplete : .interrupted) {
            try await activate(groups[0], engine, f)
        }
        let journal = try readJournal(profile)
        #expect(f.withdrawalAttempts.count == (admitted ? 0 : 1) && f.prepared.count == 1 && f.effects.isEmpty)
        #expect(store.activeGroup(in: f.scope) == nil)
        if admitted {
            #expect(f.withdrawn.isEmpty && journal.lastWithdrawnHide == nil && engine.coordinator.requiresRecovery)
        } else {
            #expect(f.withdrawn == f.prepared && journal.lastWithdrawnHide != nil && journal.pending == nil)
        }
    }

    @Test func withdrawalRetainsExistingOwnershipAndTheEarlierConfirmedShow() async throws {
        let (profile, _, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        try await activate(groups[0], engine, f)
        let held = try #require(try readJournal(profile).owned.first { $0.group == groups[2].id })
        let user = try #require(f.windows.keys.first { $0.number == 4 })
        f.withdrawal = .confirmed
        f.afterPrepare = { [unowned f] _ in f.focus = user }
        await #expect(throws: StageSwitchError.interrupted) { try await activate(groups[1], engine, f) }
        let journal = try readJournal(profile), earlier = try #require(journal.pending)
        #expect(earlier.entries.map(\.action) == [.show, .focus] && earlier.entries.allSatisfy { $0.after != nil })
        #expect(earlier.yieldedFocus == user && journal.owned == [held] && f.windows[held.hidden.window] == held.hidden)
        #expect(journal.lastWithdrawnHide?.group == groups[0].id && f.effects.count == 3)
        try await engine.release()
        #expect(f.focus == user && f.effects.count == 4 && f.effects.last?.1 == held.hidden.window && f.closes == 1)
    }

    @Test func changedDurableTransactionCannotBeClearedByAnOtherwiseValidWithdrawal() async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        let replacement = UUID(), user = try #require(f.windows.keys.first { $0.number == 4 })
        f.withdrawal = .confirmed
        f.afterPrepare = { [unowned f] _ in
            f.focus = user
            do {
                var newer = try readJournal(profile)
                newer.pending?.intent = replacement
                try JSONEncoder().encode(newer).write(to: profile.appendingPathComponent("stage-visibility-v1.json"), options: .atomic)
            } catch { Issue.record(error) }
        }
        await #expect(throws: StageSwitchError.recoveryRequired) { try await activate(groups[0], engine, f) }
        let onDisk = try readJournal(profile)
        #expect(f.withdrawalAttempts.count == 1 && f.withdrawn.count == 1 && f.effects.isEmpty)
        #expect(onDisk.lastWithdrawnHide == nil && onDisk.pending?.intent == replacement && onDisk.pending?.entries.count == 1)
        #expect(try StageGroupCoordinator(store: store, profile: profile).requiresRecovery)
    }

    @Test func withdrawalAfterLostReadDoesNotInventAUserFocusForPreviousEffects() async throws {
        let (profile, _, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        f.withdrawal = .confirmed
        f.afterPrepare = { [unowned f] _ in f.nextReadFails = true }
        await #expect(throws: StageSwitchError.interrupted) { try await activate(groups[1], engine, f) }
        let journal = try readJournal(profile), earlier = try #require(journal.pending)
        #expect(journal.lastWithdrawnHide != nil && earlier.entries.map(\.action) == [.focus] && earlier.yieldedFocus == nil)
        await #expect(throws: StageSwitchError.recoveryRequired) { try await engine.release() }
        #expect(f.effects.isEmpty && f.ordinaryEffects == [.focus] && f.closes == 0)
    }

    private func readJournal(_ profile: URL) throws -> StageGroupCoordinator.Ledger {
        let file = profile.appendingPathComponent("stage-visibility-v1.json")
        return try JSONDecoder().decode(StageGroupCoordinator.Ledger.self, from: Data(contentsOf: file))
    }
    private enum ReturnInterruption: CaseIterable { case none, bystanderMoved, newSelection, finalReplyLost }

    @Test(arguments: ReturnInterruption.allCases)
    private func failedRetirementReturnsOnlyTheMeasuredWindow(_ interruption: ReturnInterruption) async throws {
        let (profile, store, engine, f, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        let target = try #require(f.windows.keys.first { $0.number == 2 })
        let bystander = try #require(f.windows.keys.first { $0.number == 3 })
        let current = try #require(groups.first { $0.members[0].windowHint == f.focus })
        let baseline = f.windows, originalFocus = f.focus
        var intentIsCurrent = true
        f.measuredHide = target.number
        f.failReturnConfirmation = interruption == .finalReplyLost
        if interruption == .bystanderMoved {
            f.secondBystanderRead = { [unowned f] in
                f.windows[bystander]?.frame = .init(x:470, y:40, width:380, height:260)
            }
        }
        f.beforeMeasuredReturn = {
            let journal = try readJournal(profile)
            let row = try #require(journal.pending?.entries.last)
            let undo = try #require(row.measuredReturnIntent)
            #expect(row.before.window == target && row.after == nil && undo != row.intent && undo != journal.pending?.intent)
            #expect(journal.lastLiveCornerReturn == nil)
            if interruption == .newSelection { intentIsCurrent = false }
        }
        await #expect(throws: (any Error).self) {
            try await engine.activate(current.id, member:current.members[0].id, in:f.scope,
                                      consent:true, current:{ intentIsCurrent })
        }
        let written = interruption == .none || interruption == .finalReplyLost
        #expect(f.bystanderReads == 2 && f.measuredWrites.count == (written ? 1 : 0))
        #expect(f.effects.map(\.0) == (written ? [3, 5] : [3]) && f.effects.allSatisfy { $0.1 == target })
        #expect(f.ordinaryEffects.isEmpty && f.focus == originalFocus && store.activeGroup(in:f.scope) == nil)
        let journal = try readJournal(profile)
        if interruption == .none {
            #expect(journal.lastLiveCornerReturn?.measuredReturnIntent == f.measuredWrites.first)
            #expect(journal.pending == nil && f.windows == baseline)
            try await engine.release()
            #expect(!engine.coordinator.hasWindowAuthority)
        } else {
            let row = try #require(journal.pending?.entries.last)
            #expect(row.measuredReturnIntent != nil && row.after == nil && journal.lastLiveCornerReturn == nil)
            #expect(journal.pending?.verifiedDirectoryCommit == false)
            if written { #expect(f.windows == baseline) }
            await #expect(throws: (any Error).self) { try await engine.release() }
            #expect(f.measuredWrites.count == (written ? 1 : 0))
        }
    }

    @Test func fullGroupCycleUsesOnlyOneBackendAndRestoresBystandersUnchanged() async throws {
        let (p,store,engine,f,groups)=try setup()
        defer {try? FileManager.default.removeItem(at:p)}
        let originals=f.windows
        let old=qualification(.corner), next=qualification(.corner)
        try await bind(engine,f,old)
        for i in [0,1,2,0] {try await activate(groups[i],engine,f)}
        #expect(f.focus == groups[0].members[0].windowHint)
        #expect(f.effects.allSatisfy { $0.1.number<=3 });#expect(!f.ordinaryEffects.isEmpty)
        #expect(f.windows.first { $0.key.number==4 }?.value == originals.first { $0.key.number==4 }?.value)
        #expect(f.writeIntents.count == f.effects.count)
        #expect(store.activeGroup(in:f.scope)==groups[0].id)
        let fresh=EngineFixture()
        var invoked=false
        let selected=try await engine.configure(for:environment,records:[next],exclusive:{true}) { q in
            invoked=true
            #expect(f.windows == originals && f.effects.filter { $0.0==5 }.count == 2 && f.closes == 1)
            return StageEngineSession(owner:.init(qualification:q,generation:fresh.epoch),witness:fresh,transport:fresh)
        }
        #expect(selected && invoked && store.activeGroup(in:f.scope)==nil)
    }

    @Test func unhealthyBackendYieldsOnlyAfterRecoveryAndPositiveClose() async throws {
        let (p, _, engine, original, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: p) }
        let fast = qualification(.corner, metrics(3)), spare = qualification(.spaces, metrics(7))
        let records = [fast, spare]
        let before = original.windows
        try await bind(engine, original, fast)
        try await activate(groups[0], engine, original)
        let session = try #require(engine.session)
        original.workerHealthy = false
        await #expect(throws: StageSwitchError.unavailable) { try await session.checkHealth() }
        #expect(session.backendFailed)
        #expect(engine.preferredRecord([fast], in: environment) == nil)
        #expect(engine.preferredRecord(records, in: environment) == nil)
        original.zeroLeases = false
        var allocations = 0
        await #expect(throws: StageSwitchError.recoveryRequired) {
            _ = try await engine.configure(for: environment, records: records, exclusive: { true }) { _ in allocations += 1; return nil }
        }
        #expect(allocations == 0 && engine.session === session && original.windows == before)
        original.zeroLeases = true
        let ok = try await engine.configure(for: environment, records: records, exclusive: { true }) { _ in
            allocations += 1
            return nil
        }
        #expect(!ok && allocations == 0 && original.closes == 1 && engine.session == nil)
        try await engine.release()
        #expect(engine.preferredRecord(records, in: environment) == nil)
    }

    @Test func externalFocusIsReadOnlyAndPermissionLossDoesNotDisqualifyTheBackend() async throws {
        let (p, _, engine, runtime, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: p) }
        let q = qualification(.corner)
        try await bind(engine, runtime, q)
        try await activate(groups[0], engine, runtime)
        let session = try #require(engine.session)
        let active = try await session.read(runtime.scope)
        #expect(engine.coordinator.observesActiveGroup(active, owner: session.owner))
        let other = StageGroupScope(display: UUID(), nativeSpace: UUID())
        let otherWindow = NativeSpaceWindow(pid: 900, birth: 4000, number: 80)
        func sample(_ key: NativeSpaceWindow, _ scope: StageGroupScope?, _ states: [NativeSpaceWindow: StageWindowState]) -> StageWindowSample {
            .init(scope: active.scope, generation: active.generation, sequence: active.sequence, workArea: active.workArea,
                  windows: states, focus: key, nativeID: active.nativeID, foreignFocusScope: scope)
        }
        #expect(engine.coordinator.observesActiveGroup(sample(otherWindow, other, active.windows), owner: session.owner))
        #expect(!engine.coordinator.observesActiveGroup(sample(otherWindow, nil, active.windows), owner: session.owner))
        #expect(!engine.coordinator.observesActiveGroup(sample(otherWindow, active.scope, active.windows), owner: session.owner))
        #expect(!engine.coordinator.observesActiveGroup(sample(otherWindow, other, [:]), owner: session.owner))
        let user = try #require(runtime.windows.keys.first { $0.number == 4 })
        #expect(!engine.coordinator.observesActiveGroup(sample(user, other, active.windows), owner: session.owner))
        runtime.focus = user
        let external = try await session.read(runtime.scope)
        #expect(!engine.coordinator.observesActiveGroup(external, owner: session.owner))
        runtime.health = false
        await #expect(throws: StageSwitchError.unavailable) { try await session.checkHealth() }
        #expect(!session.backendFailed && engine.preferredRecord([q], in: environment) == q)
        try await engine.release()
        #expect(runtime.focus == user && runtime.windows.values.allSatisfy { $0.visibility == .visible })
    }

    @Test(arguments: [false, true])
    func obstructionAfterLastHideCannotCommitActivityAndRecoveryKeepsTheReviewedBackend(focusChanged: Bool) async throws {
        let (profile, store, engine, fixture, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        let original = fixture.windows, reviewed = qualification(.corner)
        try await bind(engine, fixture, reviewed)
        fixture.obstructWhenRetired = true
        await #expect(throws: StageSwitchError.workAreaObstructed) { try await activate(groups[1], engine, fixture) }
        #expect(!fixture.visible.isEmpty && fixture.effects.contains { $0.0 == 3 })
        #expect(store.activeGroup(in: fixture.scope) == nil && engine.session?.isFrozen == true)
        #expect(try readJournal(profile).pending?.focusAtSurfaceInterruption == groups[1].members[0].windowHint)
        #expect(engine.session?.backendFailed == false && engine.holdsWindowDispatch)
        if focusChanged {
            let bystander = try #require(fixture.windows.keys.first { $0.number == 4 })
            fixture.focus = bystander
            await #expect(throws: StageSwitchError.recoveryRequired) { try await engine.release() }
            #expect(fixture.focus == bystander && engine.holdsWindowDispatch && fixture.closes == 0)
            #expect(try readJournal(profile).pending != nil)
        } else {
            try await engine.release()
            #expect(!engine.holdsWindowDispatch && fixture.closes == 1)
        }
        #expect(fixture.windows == original && fixture.visible.isEmpty)
        #expect(engine.preferredRecord([reviewed], in: environment) == reviewed)
    }

    @Test func oneUnknownRustWriteBlocksReplacementButOtherConfirmedWindowsCanReturn() async throws {
        let (p,store,engine,f,groups)=try setup(4)
        defer {try? FileManager.default.removeItem(at:p)}
        try await bind(engine,f,qualification(.corner))
        f.unknownHide=3
        await #expect(throws:StageSwitchError.self) { try await activate(groups[0],engine,f) }
        #expect(engine.coordinator.requiresRecovery)
        var replacement=false
        await #expect(throws:StageSwitchError.recoveryRequired) {
            _ = try await engine.configure(for:environment,records:[qualification(.spaces)],exclusive:{true}) { _ in replacement=true;return nil }
        }
        #expect(!replacement && f.effects.filter { $0.0==5 }.map { $0.1.number } == [2])
        let oldCount=f.effects.count
        await #expect(throws:StageSwitchError.recoveryRequired) {try await engine.release()}
        #expect(f.effects.count==oldCount)
        let fromDisk=try StageGroupCoordinator(store:store,profile:p)
        #expect(fromDisk.hasWindowAuthority && fromDisk.requiresRecovery && fromDisk.retainedOwner==engine.session?.owner)
    }

    @Test(arguments: [true, false]) func confirmedTakeoverReleasesOnlyAfterTheOriginalRosterReturns(_ stable: Bool) async throws {
        let (profile, store, engine, f, groups) = try setup()
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, f, qualification(.corner))
        let before = f.windows, user = try #require(f.windows.keys.first { $0.number == 4 })
        f.beforeRead = { [unowned f] in
            if f.confirmed.count == 2 {
                f.focus = user
                f.beforeRead = nil
            }
        }
        await #expect(throws: StageSwitchError.interrupted) { try await activate(groups[0], engine, f) }
        #expect(engine.coordinator.requiresRecovery && f.focus == user)
        if !stable { f.windows[user]?.frame.x += 10 }
        if stable { try await engine.release() }
        else { await #expect(throws: StageSwitchError.recoveryRequired) { try await engine.release() } }
        #expect(f.effects.filter { $0.0 == 5 }.count == 2 && f.focus == user && f.ordinaryEffects.isEmpty)
        #expect(store.activeGroup(in: f.scope) == nil)
        let reopened = try StageGroupCoordinator(store: store, profile: profile)
        #expect(reopened.requiresRecovery == !stable && reopened.hasWindowAuthority == !stable)
        let bytes = try Data(contentsOf: profile.appendingPathComponent("stage-visibility-v1.json"))
        let ledger = try JSONDecoder().decode(StageGroupCoordinator.Ledger.self, from: bytes)
        if stable {
            let proof = try #require(ledger.lastInterruptedRelease)
            #expect(proof.focus == user && proof.firstSequence < proof.secondSequence && f.windows == before)
        } else {
            #expect(ledger.lastInterruptedRelease == nil && ledger.pending?.yieldedFocus == user && f.closes == 0)
        }
    }

    @Test func changedLifetimeOrExternalGeometryNeverUsedForRestoration() async throws {
        let (p,_,engine,f,groups)=try setup()
        defer {try? FileManager.default.removeItem(at:p)}
        try await bind(engine,f,qualification(.corner))
        try await activate(groups[0],engine,f)
        let id=groups[1].members[0].windowHint,old=try #require(f.windows[id])
        f.windows[id] = .init(window:id,lifetime:UUID(),frame:old.frame,visibility:old.visibility)
        engine.invalidate()
        await #expect(throws:StageSwitchError.recoveryRequired) {try await engine.release()}
        #expect(f.effects.filter { $0.0==5 }.map { $0.1.number } == [3])
        let count=f.effects.count
        await #expect(throws:StageSwitchError.self) {try await activate(groups[0],engine,f)}
        #expect(count==f.effects.count)
    }
    @Test func incompleteWorkerReadAfterConfirmedRestoresKeepsDurableOwnerAcrossRestart() async throws {
        let (p,store,engine,f,groups) = try setup()
        defer { try? FileManager.default.removeItem(at:p) }
        try await bind(engine,f,qualification(.corner))
        try await activate(groups[0],engine,f)
        let owner = engine.session?.owner
        f.zeroLeases = false
        await #expect(throws:StageSwitchError.recoveryRequired) { try await engine.release() }
        #expect(f.visible.isEmpty && f.closes == 0)
        let reopened = try StageGroupCoordinator(store:store,profile:p)
        #expect(reopened.hasWindowAuthority && reopened.retainedOwner == owner)
        var otherWriter = false
        await #expect(throws:StageSwitchError.recoveryRequired) {
            _ = try await engine.configure(for:environment,records:[qualification(.spaces)],exclusive:{true}) { _ in
                otherWriter = true; return nil
            }
        }
        #expect(!otherWriter && f.effects.filter { $0.0 == 5 }.count == 2)
    }

    @Test func takeoverDuringOldWorkerShutdownVetoesAlreadyRequestedReplacement() async throws {
        let (p,_,engine,f,groups) = try setup()
        defer { try? FileManager.default.removeItem(at:p) }
        try await bind(engine,f,qualification(.corner))
        try await activate(groups[0],engine,f)
        f.beforeCloseRead = { [weak engine] in engine?.invalidate() }
        var replacement = false
        await #expect(throws:StageSwitchError.interrupted) {
            _ = try await engine.configure(for:environment,records:[qualification(.corner)],exclusive:{true}) { _ in
                replacement = true; return nil
            }
        }
        #expect(!replacement && engine.session == nil && !engine.holdsWindowDispatch)
        #expect(f.effects.filter { $0.0 == 5 }.count == 2 && f.closes == 1)
    }

    @Test func guardianConfirmationFailureBlocksReplacementAndNeverRepeatsTheRustHide() async throws {
        let (p,store,engine,f,groups) = try setup()
        defer { try? FileManager.default.removeItem(at:p) }
        try await bind(engine,f,qualification(.corner))
        f.confirmationFailure = 2
        await #expect(throws:StageSwitchError.recoveryRequired) { try await activate(groups[0],engine,f) }
        #expect(f.effects.filter { $0.0 == 3 }.count == 1 && f.prepared.count == 1)
        let retained = try StageGroupCoordinator(store:store,profile:p)
        #expect(retained.hasWindowAuthority && retained.requiresRecovery && store.activeGroup(in:f.scope) == nil)
        var other = false
        await #expect(throws:StageSwitchError.recoveryRequired) {
            _ = try await engine.configure(for:environment,records:[qualification(.spaces)],exclusive:{true}) { _ in other = true; return nil }
        }
        #expect(!other && f.effects.filter { $0.0 == 3 }.count == 1)
    }

    @Test(arguments: [false, true])
    func lateGuardianReleaseUsesTheSameIntentWithoutRestoringTheWindowAgain(userMoved: Bool) async throws {
        let (profile, _, engine, fixture, groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at: profile) }
        try await bind(engine, fixture, qualification(.corner))
        try await activate(groups[0], engine, fixture)
        fixture.holdReleaseReceipt = true
        await #expect(throws: StageSwitchError.recoveryRequired) { try await engine.release() }
        let release = try #require(try readJournal(profile).releases?.first)
        let target = release.owned.original.window
        let owner = try #require(engine.session?.owner)
        #expect(release.restored == true && release.intent == fixture.delayedRelease)
        #expect(engine.coordinator.awaitsFinalRelease(release.intent, from: owner))
        #expect(!engine.coordinator.awaitsFinalRelease(UUID(), from: owner))
        #expect(fixture.windows[target] == release.owned.original)
        let firstWrites = fixture.writeIntents, focus = fixture.focus

        if userMoved { fixture.windows[target]?.frame.x += 20 }
        fixture.holdReleaseReceipt = false
        if userMoved {
            await #expect(throws: StageSwitchError.recoveryRequired) { try await engine.release() }
            #expect(try readJournal(profile).releases?.first?.intent == release.intent)
            #expect(fixture.lateReleaseReads.isEmpty && fixture.closes == 0)
        } else {
            fixture.holdReleaseReceipt = true
            await #expect(throws: StageSwitchError.recoveryRequired) { try await engine.release() }
            #expect(try readJournal(profile).releases?.first?.intent == release.intent)
            fixture.holdReleaseReceipt = false
            try await engine.release()
            #expect(fixture.lateReleaseReads == [release.intent, release.intent] && fixture.closes == 1)
            let finished = try readJournal(profile)
            #expect(!engine.holdsWindowDispatch && finished.owner == nil)
            #expect(!engine.coordinator.awaitsFinalRelease(release.intent, from: owner))
        }
        #expect(fixture.writeIntents == firstWrites && fixture.focus == focus)
        #expect(fixture.effects.filter { $0.0 == 5 && $0.1 == target }.count == 1)
    }

    @Test func uncertainStartupRetainsOriginalWorkerUntilItCanClose() async throws {
        let (p,store,engine,f,groups) = try setup()
        defer { try? FileManager.default.removeItem(at:p) }
        f.canStart = false; f.zeroLeases = false
        try await bind(engine,f,qualification(.corner))
        await #expect(throws:StageSwitchError.incomplete) { try await activate(groups[0],engine,f) }
        let old = try StageGroupCoordinator(store:store,profile:p)
        #expect(old.retainedOwner == engine.session?.owner && old.hasWindowAuthority && !old.requiresRecovery)
        var attempted = false
        await #expect(throws:StageSwitchError.recoveryRequired) {
            _ = try await engine.configure(for:environment,records:[qualification(.corner)],exclusive:{true}) { _ in attempted = true; return nil }
        }
        #expect(!attempted && f.effects.isEmpty && f.prepared.isEmpty)
        f.zeroLeases = true
        try await engine.release()
        #expect(!engine.holdsWindowDispatch && f.closes == 1 && f.effects.isEmpty)
    }

    @Test func nextOwnedGroupIsActuallyRevealedBeforeRetiringLastVisibleGroup() async throws {
        let (p,_,engine,f,groups) = try setup(2)
        defer { try? FileManager.default.removeItem(at:p) }
        f.windows = f.windows.filter { $0.key.number <= 2 }
        try await bind(engine,f,qualification(.corner))
        for i in [0,1,0] { try await activate(groups[i],engine,f) }
        #expect(f.effects.map { $0.0 } == [3,4,3,4,3])
        #expect(f.visibleAfterMutation == [1,2,1,2,1])
    }

}
