import AppKit
import CReadOnlySpaces
import NearpaneCore
import NearpaneOrdinaryWindowRuntime

/// The signed desktop reader supplies CG and Space metadata. The installed Host retains and checks
/// the original AX object for each member, and rechecks CG, global focus and both membership maps.
@MainActor final class StageWindowEngineWitness: StageEngineWindowWitness {
    struct Binding: Equatable {
        let lifetime: UUID
        let monitor: StageHostWindow
        let readOnly: Bool
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.lifetime == rhs.lifetime && lhs.monitor === rhs.monitor && lhs.readOnly == rhs.readOnly
        }
    }
    struct VisibilityClaim: Equatable {
        let backend: StageWindowBackend, frame: SurfaceRect, member: UInt64
    }
    private weak var feed: CurrentDesktopWindows?
    let scope: StageGroupScope
    let generation = UUID()
    private let available: @MainActor () -> Bool, restoreAvailable: @MainActor () -> Bool
    private var initialSelectionCurrent: (@MainActor () -> Bool)?
    private var initialDirectory: (@MainActor (StageMetadataReadScope) -> DesktopSnapshot?)?
    // Installed only by an explicit selection. The first normal read consumes
    // it after binding the originals, before its physical/closing observations.
    // Return and recovery never depend on notification registration.
    var prepareSelectionOriginals: (@MainActor ([IndependentStageMinimizeObserver.Target]) async -> Bool)?
    private let availabilityRejection: @MainActor (Bool) -> [String: Any]?
    // Retirement can only remove an exact, positively departed lifetime. It
    // never authorizes a replacement or adds a window to this owner.
    private var authorizedLifetimes: [NativeSpaceWindow: UUID]
    private var leases: [NativeSpaceWindow: OrdinaryFileLease]
    private var bindings = [NativeSpaceWindow:Binding](), claims = [NativeSpaceWindow:VisibilityClaim]()
    private let session: UUID, display: String
    private var topology: String
    private var acceptedDisplays: [DisplayObservation], acceptedSeparateSpaces: Bool
    private var releaseInput: [UInt32]?
    private var owner: StageWindowBackend?, home: OrdinaryDesktopIdentity?, sequence: UInt64 = 0
    private var enrolledTopology: [ManagedDisplayScope]?
    private var hostAccess: StageHostAccess?
    private var lastSnapshot: DesktopSnapshot?, lastStates = [NativeSpaceWindow:StageWindowState]()
    private var lastSample: StageWindowSample?
    // Presentation evidence from the latest complete D1-AX-D2 observation.
    // It carries no write authority and is discarded at the next read or write.
    private var departureObservation: (sequence: UInt64, opening: DesktopSnapshot,
        bindings: [NativeSpaceWindow: Binding], input: [UInt32], writeRevision: UInt64)?
    // A completed ordinary focus readback is not a new whole-group sample.
    // Keep it separate, and stop using it after any later group observation.
    private var visibleMemberFocus: (sequence: UInt64, window: NativeSpaceWindow)?
    private var lastAppearances = [DesktopWindowKey: UUID]()
    private var returnedSample: StageWindowSample?
    private var returnedSampleRevision: UInt64?
    private var returnedAppearances = [DesktopWindowKey: UUID]()
    private(set) var returnedOwnership: (owner: StageEngineOwner, session: ObjectIdentifier)?
    // Only the retained original's positive AXFullScreen handoff may replace an
    // old return frame. The same application can restore its ordinary siblings
    // to newer AppKit geometry while the Spaces worker is returning them.
    struct NativeFullScreenReturn {
        let owner: StageEngineOwner, source: RetainedMemberIdentity
        let members: [NativeSpaceWindow: RetainedMemberIdentity]
        private(set) var frames = [NativeSpaceWindow: SurfaceRect]()

        func permits(_ returned: StageWindowReturn, current: Bool,
                     source currentSource: RetainedMemberIdentity?, member currentMember: RetainedMemberIdentity?) -> Bool {
            guard current, currentSource == source, owner.backend == .spaces, owner.generation == source.generation,
                  let member = members[returned.original.window], currentMember == member,
                  member.window.pid == source.window.pid, member.window.birth == source.window.birth,
                  member.generation == source.generation, member.scope == source.scope,
                  member.session == source.session, member.topology == source.topology, member.home == source.home,
                  returned.scope == member.scope, returned.nativeID == member.home,
                  returned.original.lifetime == member.lifetime, returned.original.visibility != .minimized
            else { return false }
            return true
        }

        mutating func record(_ frame: SurfaceRect?, for window: NativeSpaceWindow) -> Bool {
            guard let frame, frames[window] == nil || frames[window] == frame else {
                // A later recovery attempt must obtain a new stable pair; a
                // failed or changing read never becomes the new layout.
                frames.removeValue(forKey: window)
                return false
            }
            frames[window] = frame
            return true
        }
    }
    private var nativeFullScreenReturn: NativeFullScreenReturn?
    private var nativeFullScreenReturnCurrent: (@MainActor () -> Bool)?
    private var pendingDeparture: (target: UUID, after: UInt64)?
    private var metadataScopes = [StageMetadataReadScope: StageEngineOwner]()
    private let sessionReader = StageHostSessionReader()
    private(set) var departures = [UUID:StageGroupDeparture]()
    var minimizationContextCurrent: @MainActor (StageWindowMinimization, StageEngineOwner) -> Bool = { _, _ in false }
    var minimizationTopology: @MainActor (StageWindowMinimization, StageEngineOwner) -> DesktopDisplayTopology? = { _, _ in nil }
    var minimizationReturnTopology: @MainActor (StageWindowMinimization, StageEngineOwner) -> DesktopDisplayTopology? = { _, _ in nil }
    var promoteMinimizationTopology: @MainActor (StageWindowMinimization, StageEngineOwner, DesktopDisplayTopology) -> Bool = { _, _, _ in false }
    private final class MinimizationReadProof {
        let intent: StageWindowMinimization, owner: StageEngineOwner, metadata: StageMetadataReadScope?
        let topology: DesktopDisplayTopology, acceptedFingerprint: String, baselineSequence: UInt64
        let bindings: [NativeSpaceWindow: Binding], claims: [NativeSpaceWindow: VisibilityClaim]
        let leases: Set<NativeSpaceWindow>, home: OrdinaryDesktopIdentity?, backend: StageWindowBackend?
        var results = [(sample: StageWindowSample, snapshot: DesktopSnapshot)]()
        init(intent: StageWindowMinimization, owner: StageEngineOwner, metadata: StageMetadataReadScope?,
             topology: DesktopDisplayTopology, acceptedFingerprint: String, baselineSequence: UInt64,
             bindings: [NativeSpaceWindow: Binding], claims: [NativeSpaceWindow: VisibilityClaim],
             leases: Set<NativeSpaceWindow>, home: OrdinaryDesktopIdentity?, backend: StageWindowBackend?) {
            self.intent = intent; self.owner = owner; self.metadata = metadata; self.topology = topology
            self.acceptedFingerprint = acceptedFingerprint; self.baselineSequence = baselineSequence
            self.bindings = bindings; self.claims = claims; self.leases = leases; self.home = home; self.backend = backend
        }
    }
    private var minimizationProof: MinimizationReadProof?
    struct DirectoryBindingIdentity: Equatable {
        var lifetime: UUID, receiver: ObjectIdentifier, readOnly: Bool
    }
    /// A private opening may repeatedly lack coverage for the same set of
    /// originals. After two such misses recovered by complete observations,
    /// start with the full reader, backing off repeated failed probes for the
    /// same live bindings only. No observation is cached.
    struct BoundOpeningPolicy {
        struct Key: Equatable {
            // Transient same-owner rows belong in every private request, but
            // they do not change which original receivers we have bound.
            let bindings: [NativeSpaceWindow: DirectoryBindingIdentity]
            let topology: String
            let home: OrdinaryDesktopIdentity
        }
        private var lastMiss: Key?
        private var interval = 0
        private(set) var fullReadsRemaining = 0

        init() {}

        mutating func reset() { self = Self() }

        mutating func recoveredMiss(for key: Key) {
            interval = lastMiss == key ? min(8, max(2, interval * 2)) : 0
            fullReadsRemaining = interval
            lastMiss = key
        }

        mutating func preferFull(for key: Key) -> Bool {
            guard lastMiss == key else { reset(); return false }
            guard fullReadsRemaining > 0 else { return false }
            fullReadsRemaining -= 1
            return true
        }
    }
    private var boundOpeningPolicy = BoundOpeningPolicy()
    struct DirectoryReadState: Equatable {
        var owner: StageEngineOwner, metadata: StageMetadataReadScope
        var scope: StageGroupScope, sequence: UInt64, topology: String
        var snapshot: DesktopSnapshot, windows: [NativeSpaceWindow: StageWindowState]
        var bindings: [NativeSpaceWindow: DirectoryBindingIdentity]
        var claims: [NativeSpaceWindow: VisibilityClaim], leases: [NativeSpaceWindow: ObjectIdentifier]
        var home: OrdinaryDesktopIdentity, input: [UInt32]
        var arrivalEpoch: UInt64 = 0, writeRevision: UInt64 = 0
        var arrivalWatch: UUID? = nil
        var pendingArrival = false
    }
    @MainActor final class ClosingDirectory {
        let token: CurrentDesktopWindows.DirectoryBoundary, state: DirectoryReadState
        private var consumed = false
        private(set) var awaitingNextScope = false
        private(set) var inheritedMetadata: StageMetadataReadScope?
        init(token: CurrentDesktopWindows.DirectoryBoundary, state: DirectoryReadState) {
            self.token = token; self.state = state
        }
        func prepareHandoff(matching current: DirectoryReadState?) -> Bool {
            guard !consumed, !awaitingNextScope, inheritedMetadata == nil else { return false }
            guard current == state else { consumed = true; return false }
            awaitingNextScope = true
            return true
        }
        func receiveHandoff(within metadata: StageMetadataReadScope, matching current: DirectoryReadState?) -> Bool {
            guard !consumed, awaitingNextScope else { return false }
            awaitingNextScope = false
            var expected = state
            expected.metadata = metadata
            guard metadata != state.metadata,
                  metadata.purpose == .hide || metadata.purpose == .show || metadata.purpose == .focusPreparation,
                  state.metadata.purpose != .witness || metadata.purpose == .hide || metadata.purpose == .show,
                  current == expected else { consumed = true; return false }
            inheritedMetadata = metadata
            return true
        }
        func canOpenCoordinatedRead(_ baseline: StageWindowSample, within metadata: StageMetadataReadScope,
                                    current: Bool) -> Bool {
            // The coordinator's normal preflight carries an opening predicate.
            // It must not discard the exact adjacent boundary solely because
            // that predicate is present. This only saves the opening directory;
            // take() still checks the entire original state and producer, and
            // the read still obtains new physical observations and a closing.
            !consumed && !awaitingNextScope && inheritedMetadata == metadata && current &&
                baseline.scope == state.scope && baseline.generation == state.owner.generation &&
                baseline.sequence == state.sequence && baseline.windows == state.windows &&
                baseline.nativeID == UInt64(state.home.record)
        }
        func take(matching current: DirectoryReadState?, from feed: CurrentDesktopWindows) -> DesktopSnapshot? {
            guard !consumed else { return nil }
            consumed = true
            var expected = state
            if let inheritedMetadata { expected.metadata = inheritedMetadata }
            guard !awaitingNextScope, current == expected else { feed.discardClosingDirectory(); return nil }
            return feed.consumeClosingDirectory(token, within: expected.metadata)
        }
    }
    private var closingDirectory: ClosingDirectory?
    private var postWriteScope: (metadata: StageMetadataReadScope, owner: StageEngineOwner)?
    private var postOrdinaryCurrent: (@MainActor () -> Bool)?
    private var activeDirectoryReads = 0
    private var directoryWriteRevision: UInt64 = 0
    private final class SelectionContinuation {
        let token: UUID, owner: StageEngineOwner, baseline: StageWindowSample, snapshot: DesktopSnapshot
        let bindings: [NativeSpaceWindow: Binding], leases: Set<NativeSpaceWindow>, input: [UInt32], inventory: NSArray
        var states: [NativeSpaceWindow: StageWindowState], focus: NativeSpaceWindow?, writeRevision: UInt64
        var focusEndpoint: StageNativeFocusEndpoint?
        var pending: StageWindowCommand?, written = false
        init(token: UUID, owner: StageEngineOwner, baseline: StageWindowSample, snapshot: DesktopSnapshot,
             bindings: [NativeSpaceWindow: Binding], leases: Set<NativeSpaceWindow>, inventory: NSArray,
             writeRevision: UInt64) {
            self.token = token; self.owner = owner; self.baseline = baseline; self.snapshot = snapshot
            self.bindings = bindings; self.leases = leases; self.inventory = inventory
            self.writeRevision = writeRevision; states = baseline.windows; focus = baseline.focus
            focusEndpoint = baseline.nativeFocusEndpoint
            input = NativeSelectionPermit.inputCounters()
        }
    }
    private var selectionContinuation: SelectionContinuation?

    private func discardDirectoryBoundary() {
        closingDirectory = nil; postWriteScope = nil; postOrdinaryCurrent = nil
        feed?.discardClosingDirectory()
    }

    func willWrite(_ command: StageWindowCommand) {
        departureObservation = nil
        if let continuation = selectionContinuation, command.action == .focus,
           continuation.pending == nil, !continuation.written,
           command.scope == scope, command.generation == generation,
           command.nativeID == continuation.baseline.nativeID, !command.restoring,
           command.before.visibility == .visible, command.before.hiddenSpaceID == nil,
           continuation.states[command.before.window] == command.before, mayManage(command.before),
           continuationIsCurrent(continuation, settling: false, readEnvironment: false) {
            // This is the same command's pending state, not an observation.
            // The ordinary writer freshly checks its original AX window, home,
            // frame and prior focus before its first setter. Only its real
            // terminal read below can produce an after-image.
            continuation.pending = command
        }
        directoryWriteRevision &+= 1
        if let continuation = selectionContinuation {
            if continuation.pending == command, !continuation.written {
                continuation.written = true; continuation.writeRevision = directoryWriteRevision
            } else { selectionContinuation = nil }
        }
        initialDirectory = nil; discardDirectoryBoundary()
    }

    func beginSelectionContinuation(_ token: UUID, baseline: StageWindowSample, owner: StageEngineOwner) -> Bool {
        guard selectionContinuation == nil, feed?.hasCurrentR4Selection == true, activeDirectoryReads == 0,
              metadataScopes.isEmpty, releaseInput == nil, minimizationProof == nil, nativeFullScreenReturn == nil,
              !hasPendingBoundArrival, owner.backend == .spaces, self.owner == .spaces, owner.generation == generation,
              let sample = lastSample, sample.sequence == baseline.sequence, sample.windows == baseline.windows,
              sample.focus == baseline.focus, sample.scope == baseline.scope, sample.generation == baseline.generation,
              sample.nativeFocusEndpoint == baseline.nativeFocusEndpoint,
              sample.nativeID == baseline.nativeID, sample.workArea == baseline.workArea,
              sample.frontToBack == baseline.frontToBack, baseline.foreignFocusScope == nil,
              sequence == sample.sequence, lastStates == sample.windows,
              Set(bindings.keys) == Set(sample.windows.keys), let snapshot = lastSnapshot,
              snapshot.scopes == enrolledTopology, snapshot.displays == acceptedDisplays,
              snapshot.separateSpaces == acceptedSeparateSpaces,
              snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime),
              let inventory = NPReadInventory() as? [[String: Any]],
              Self.continuationInventoryMatches(inventory, scopes: snapshot.scopes),
              let physical = try? DesktopDisplayTopology(), physical.displays == acceptedDisplays,
              physical.separateSpaces == acceptedSeparateSpaces, permits(owner, restoring: false),
              prepareContinuationPictures(baseline, closing: snapshot) else { return false }
        selectionContinuation = .init(token: token, owner: owner, baseline: baseline, snapshot: snapshot,
            bindings: bindings, leases: Set(leases.keys), inventory: inventory as NSArray,
            writeRevision: directoryWriteRevision)
        discardDirectoryBoundary()
        return true
    }

    func endSelectionContinuation(_ token: UUID) {
        if selectionContinuation?.token == token { selectionContinuation = nil }
    }

    static func continuationInventoryMatches(_ rows: [[String: Any]], scopes: [ManagedDisplayScope]) -> Bool {
        guard rows.count == scopes.count else { return false }
        var seen = Set<UUID>()
        for row in rows {
            guard let display = (row["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)),
                  seen.insert(display).inserted,
                  let expected = scopes.first(where: { UUID(uuidString: $0.displayID) == display }),
                  let current = row["Current Space"] as? [String: Any], let currentID = current["id64"] as? UInt64,
                  let spaces = row["Spaces"] as? [[String: Any]], spaces.count == expected.records.count else { return false }
            for (value, record) in zip(spaces, expected.records) {
                guard let id = value["id64"] as? UInt64, id > 0, String(id) == record.id,
                      let type = value["type"] as? Int64, (id == currentID) == record.isCurrent else { return false }
                let uuid = (value["uuid"] as? String).flatMap(UUID.init(uuidString:))
                if id == currentID {
                    if let declared = current["type"], (declared as? NSNumber)?.int64Value != type { return false }
                    if let declared = current["uuid"], (declared as? String).flatMap(UUID.init(uuidString:)) != uuid { return false }
                }
                guard (type == 0 ? uuid : nil) == record.ordinaryUUID,
                      (type == 4 ? uuid : nil) == record.fullscreenUUID,
                      record.observedNativeType.map({ $0 == type }) != false else { return false }
            }
        }
        return true
    }

    private func continuationIsCurrent(_ value: SelectionContinuation, settling: Bool, readEnvironment: Bool = true) -> Bool {
        guard selectionContinuation === value, !Task.isCancelled, activeDirectoryReads == 0,
              releaseInput == nil, minimizationProof == nil, nativeFullScreenReturn == nil, !hasPendingBoundArrival,
              value.owner.generation == generation, self.owner == .spaces,
              bindings == value.bindings, Set(leases.keys) == value.leases,
              sequence == value.baseline.sequence, lastStates == value.baseline.windows,
              lastSnapshot == value.snapshot, directoryWriteRevision == value.writeRevision,
              settling || (feed?.hasCurrentR4Selection == true && value.input == NativeSelectionPermit.inputCounters()) else { return false }
        guard readEnvironment else { return true }
        guard let physical = try? DesktopDisplayTopology(), physical.displays == acceptedDisplays,
              physical.separateSpaces == acceptedSeparateSpaces,
              let inventory = NPReadInventory() as? NSArray, inventory == value.inventory,
              permits(value.owner, restoring: false) else { return false }
        return true
    }

    func observeSelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expected: StageWindowState, focus: NativeSpaceWindow?, settling: Bool) async throws -> StageWindowPhysicalObservation {
        // This entry only reads the retained original. The closing check below
        // proves the native environment before the result can advance a command;
        // querying the same inventory here grants no additional write authority.
        guard let value = selectionContinuation, value.token == token, value.owner == owner,
              continuationIsCurrent(value, settling: settling, readEnvironment: false), command.scope == scope, command.generation == generation,
              command.nativeID == value.baseline.nativeID, !command.restoring,
              value.states[command.before.window] == command.before, mayManage(command.before),
              let binding = value.bindings[command.before.window], let home,
              expected.window == command.before.window, expected.lifetime == command.before.lifetime,
              settling ? (value.pending == command && value.written) : (value.pending == nil && expected == command.before),
              focus == (settling && command.action == .focus ? command.before.window : value.focus)
        else { throw StageSwitchError.interrupted }
        let actual = try await binding.monitor.observationAsync(home: home)
        return try finishSelectionPrimitive(actual, command: command, in: value,
            expected: expected, focus: focus, settling: settling)
    }

    /// Consumes a real original-window observation once. A focus writer already
    /// owns this final read; visibility commands obtain it after their terminal
    /// worker reply. Neither route constructs a whole-group sample.
    private func finishSelectionPrimitive(_ actual: StageWindowPhysicalObservation, command: StageWindowCommand,
        in value: SelectionContinuation, expected: StageWindowState, focus: NativeSpaceWindow?, settling: Bool) throws -> StageWindowPhysicalObservation {
        guard continuationIsCurrent(value, settling: settling), command.scope == scope, command.generation == generation,
              command.nativeID == value.baseline.nativeID, !command.restoring,
              value.states[command.before.window] == command.before, mayManage(command.before),
              expected.window == command.before.window, expected.lifetime == command.before.lifetime,
              settling ? (value.pending == command && value.written) : (value.pending == nil && expected == command.before),
              focus == (settling && command.action == .focus ? command.before.window : value.focus),
              actual.id.pid == expected.window.pid,
              actual.id.launch == expected.window.birth, actual.id.number == expected.window.number,
              Self.continuationFrameMatches(actual.frame, expected: expected.frame, command: command, settling: settling),
              actual.focus == focus, focus != nil || actual.nativeFocusEndpoint == value.focusEndpoint, !actual.minimized,
              actual.membership == (expected.hiddenSpaceID ?? command.nativeID),
              actual.onscreen == (expected.visibility == .visible),
              expected.visibility == .visible || expected.visibility == .stageSpace,
              expected.visibility != .stageSpace || (expected.hiddenSpaceID != nil && focus != expected.window)
        else { throw StageSwitchError.interrupted }
        if settling {
            value.states[expected.window] = .init(window: expected.window, lifetime: expected.lifetime, frame: actual.frame,
                visibility: expected.visibility, hiddenSpaceID: expected.hiddenSpaceID)
            value.focus = actual.focus
            value.focusEndpoint = actual.nativeFocusEndpoint
            value.pending = nil; value.written = false
        } else { value.pending = command }
        return actual
    }

    static func continuationFrameMatches(_ actual: SurfaceRect, expected: SurfaceRect,
        command: StageWindowCommand, settling: Bool) -> Bool {
        guard settling, command.action == .hide || command.action == .show else { return actual == expected }
        return abs(actual.x - expected.x) <= 1 && abs(actual.y - expected.y) <= 1 &&
            abs(actual.width - expected.width) <= 1 && abs(actual.height - expected.height) <= 1
    }

    func ordinarySelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expectedFocus: NativeSpaceWindow?, valid: @escaping @MainActor () -> Bool) async throws -> StageWindowPhysicalObservation {
        guard let value = selectionContinuation, value.token == token, value.owner == owner,
              value.pending == command, value.written, value.states[command.before.window] == command.before,
              continuationIsCurrent(value, settling: false), value.focus == expectedFocus else {
            throw StageSwitchError.interrupted
        }
        let placing: Bool
        switch command.action {
        case .place: placing = true
        case .focus: placing = false
        default: throw StageSwitchError.ownership
        }
        let (binding, focusScope) = try ordinaryReceiver(command, continuedState: command.before)
        let actual = try await binding.monitor.perform(command, scope: focusScope, coordinatedReadback: placing,
            expectedFocus: expectedFocus, expectedFocusEndpoint: expectedFocus == nil ? value.focusEndpoint : nil, current: {
                valid() && self.continuationIsCurrent(value, settling: false, readEnvironment: false)
            })
        var after = command.before
        if placing { after.frame = actual.frame }
        // Sealing this completed write grants no next write. A newer choice or
        // input is handled by the coordinator's existing prefix settlement.
        return try finishSelectionPrimitive(actual, command: command, in: value,
            expected: after, focus: placing ? expectedFocus : command.before.window, settling: true)
    }

    func armOrdinaryDirectoryBoundary(after command: StageWindowCommand, owner: StageEngineOwner,
                                      within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool) {
        discardDirectoryBoundary()
        let matchesPurpose: Bool
        switch command.action {
        case .focus: matchesPurpose = metadata.purpose == .focusConfirmation
        case .place: matchesPurpose = metadata.purpose == .placementConfirmation
        default: matchesPurpose = false
        }
        guard matchesPurpose, hasMetadataReadScope(metadata, owner: owner),
              owner.backend == .spaces, self.owner == .spaces, owner.generation == generation,
              command.scope == scope, command.generation == generation,
              !command.restoring, command.before.visibility == .visible, let home, command.nativeID == UInt64(home.record),
              bindings[command.before.window]?.lifetime == command.before.lifetime,
              lastStates[command.before.window] == command.before, current() else { return }
        postWriteScope = (metadata, owner)
        postOrdinaryCurrent = current
    }

    /// A successful creation watch keeps its attempted source until cancellation;
    /// that stable subscription is not an in-flight arrival. A new AXCreated
    /// notice or a source that has not finished establishing its watch is.
    static func pendingBoundArrival(observed: Bool, attempted: NativeSpaceWindow?, watched: NativeSpaceWindow?) -> Bool {
        observed || attempted != watched
    }
    private var hasPendingBoundArrival: Bool {
        Self.pendingBoundArrival(observed: observedArrival != nil, attempted: arrivalAttempt, watched: arrivalWatch?.source)
    }

    private func directoryReadState(owner: StageEngineOwner, within metadata: StageMetadataReadScope,
                                    activeReads: Int = 1, requiringPostWrite: Bool = true) -> DirectoryReadState? {
        guard !Task.isCancelled, activeDirectoryReads == activeReads, owner.backend == .spaces, self.owner == .spaces, releaseInput == nil,
              minimizationProof == nil, nativeFullScreenReturn == nil, !hasPendingBoundArrival,
              !requiringPostWrite || (postWriteScope?.metadata == metadata && postWriteScope?.owner == owner),
              hasMetadataReadScope(metadata, owner: owner),
              metadata.purpose == .hide || metadata.purpose == .show ||
                (metadata.purpose == .witness && !requiringPostWrite) ||
                (metadata.purpose == .focusPreparation && !requiringPostWrite) ||
                ((metadata.purpose == .focusConfirmation || metadata.purpose == .placementConfirmation) && postOrdinaryCurrent?() == true),
              let home, let snapshot = lastSnapshot, let sample = lastSample,
              sequence > 0, sample.sequence == sequence, sample.windows == lastStates,
              sample.scope == scope, sample.generation == generation, owner.generation == generation,
              snapshot.topologyFingerprint == topology, snapshot.sessionID == session else { return nil }
        return .init(owner: owner, metadata: metadata, scope: scope, sequence: sequence, topology: topology,
            snapshot: snapshot, windows: lastStates,
            bindings: bindings.mapValues { .init(lifetime: $0.lifetime, receiver: ObjectIdentifier($0.monitor), readOnly: $0.readOnly) },
            claims: claims, leases: leases.mapValues { ObjectIdentifier($0) }, home: home,
            input: NativeSelectionPermit.inputCounters(), arrivalEpoch: arrivalEpoch, writeRevision: directoryWriteRevision,
            arrivalWatch: arrivalWatch?.token, pendingArrival: hasPendingBoundArrival)
    }

    func consumeFocusObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
                                 within metadata: StageMetadataReadScope, current: @MainActor () -> Bool) -> [UInt32]? {
        guard metadata.purpose == .focusPreparation, activeDirectoryReads == 0,
              let boundary = closingDirectory, let feed,
              boundary.state.metadata.purpose == .hide || boundary.state.metadata.purpose == .show,
              boundary.canOpenCoordinatedRead(baseline, within: metadata, current: current()),
              let sample = lastSample, sample.sequence == baseline.sequence,
              sample.scope == baseline.scope, sample.generation == baseline.generation,
              sample.nativeID == baseline.nativeID, sample.workArea == baseline.workArea,
              sample.windows == baseline.windows, sample.focus == baseline.focus,
              sample.foreignFocusScope == nil, sample.frontToBack == baseline.frontToBack,
              let focus = sample.focus, sample.windows[focus]?.visibility == .visible,
              sample.windows[focus]?.hiddenSpaceID == nil else { return nil }
        // Consume the same producer/owner/receiver/input boundary used by the
        // directory-only fallback. It may authorize only this original FOCUS;
        // its physical sequence remains the already completed one.
        closingDirectory = nil
        guard boundary.take(matching: directoryReadState(owner: owner, within: metadata,
            activeReads: 0, requiringPostWrite: false), from: feed) != nil, current() else { return nil }
        return boundary.state.input
    }

    /// A foreground initial witness or a just-sealed FOCUS already established
    /// the complete directory. Recheck every retained original, including its
    /// real global focus, before consuming that exact directory once. No sample
    /// is published and no sequence is advanced; every post-write read stays fresh.
    func revalidateVisibilityObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
        within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool) async throws -> [UInt32]? {
        guard metadata.purpose == .hide || metadata.purpose == .show, activeDirectoryReads == 0,
              let boundary = closingDirectory, let feed,
              boundary.state.metadata.purpose == .witness || boundary.state.metadata.purpose == .focusConfirmation,
              boundary.canOpenCoordinatedRead(baseline, within: metadata, current: current()),
              let sample = lastSample, sample.sequence == baseline.sequence,
              sample.scope == baseline.scope, sample.generation == baseline.generation,
              sample.nativeID == baseline.nativeID, sample.workArea == baseline.workArea,
              sample.windows == baseline.windows, sample.focus == baseline.focus,
              sample.foreignFocusScope == nil, baseline.foreignFocusScope == nil,
              sample.frontToBack == baseline.frontToBack,
              let focus = sample.focus, sample.windows[focus]?.visibility == .visible,
              Set(bindings.keys) == Set(sample.windows.keys),
              sample.windows.values.allSatisfy({ $0.visibility == .visible || $0.visibility == .stageSpace }),
              let state = directoryReadState(owner: owner, within: metadata, activeReads: 0, requiringPostWrite: false),
              feed.hasClosingDirectory(boundary.token, within: metadata) else { return nil }
        closingDirectory = nil
        activeDirectoryReads += 1
        defer { activeDirectoryReads -= 1 }
        let originals = bindings
        func unchanged() -> Bool {
            current() && !Task.isCancelled &&
                self.directoryReadState(owner: owner, within: metadata, activeReads: 1, requiringPostWrite: false) == state
        }
        func permittedLocally() -> Bool {
            let check = PermitAttempt(phaseObserved: nil, availabilityRejection: { self.availabilityRejection(false) })
            return unchanged() && permitPrefix(owner, restoring: false, attempt: check) &&
                permitSuffix(owner, restoring: false, attempt: check)
        }
        let observations = try await StagePhysicalReadBatch.read(Array(originals.keys), boundary: { [self] in
            let check = PermitAttempt(phaseObserved: nil, availabilityRejection: { self.availabilityRejection(false) })
            guard unchanged(), permitPrefix(owner, restoring: false, attempt: check) else { throw StageSwitchError.interrupted }
            let available = await sessionReader.read()
            guard unchanged(), check.session(available, durationMS: nil),
                  permitAvailability(restoring: false, attempt: check, afterSession: true),
                  permitSuffix(owner, restoring: false, attempt: check) else { throw StageSwitchError.interrupted }
        }) { key in
            guard permittedLocally(), let original = originals[key] else { throw StageSwitchError.interrupted }
            let observed = try await original.monitor.observationAsync(home: state.home)
            guard permittedLocally(), self.bindings[key] == original else { throw StageSwitchError.interrupted }
            return observed
        }
        guard unchanged(), Self.revalidatedVisibilityMatches(baseline, observations: observations) else {
            throw StageSwitchError.interrupted
        }
        // Physical observations do not contain z-order. A non-focusing raise
        // can leave all frames and focus unchanged, so read the actual ordered
        // onscreen IDs once before lending this baseline to the next writer.
        let order = await Task.detached(priority: .userInitiated) { Self.visibilityNumberOrder() }.value
        guard unchanged() else { throw StageSwitchError.interrupted }
        guard Self.revalidatedVisibilityOrderMatches(baseline, observedOrder: order) else {
            feed.discardClosingDirectory()
            return nil
        }
        // Expiry, a new producer or a new observation invalidates only this
        // reuse offer. The caller then obtains the original full preflight.
        guard boundary.take(matching: directoryReadState(owner: owner, within: metadata,
            activeReads: 1, requiringPostWrite: false), from: feed) != nil, current() else { return nil }
        IndependentStageTrace.record("witness-visibility-directory-revalidated",
            ["sequence": baseline.sequence, "windows": observations.count, "purpose": metadata.purpose.rawValue])
        return state.input
    }

    private nonisolated static func visibilityNumberOrder() -> [UInt32]? {
        var numbers = [UInt32](repeating: 0, count: 16_384)
        let count = numbers.withUnsafeMutableBufferPointer {
            NPReadOnscreenWindowNumbers($0.baseAddress!, Int32($0.count))
        }
        guard count >= 0, Int(count) <= numbers.count else { return nil }
        return Array(numbers.prefix(Int(count)))
    }

    nonisolated static func revalidatedVisibilityOrderMatches(_ baseline: StageWindowSample,
        observedOrder: [UInt32]?) -> Bool {
        guard let observedOrder, observedOrder.count <= 16_384,
              !observedOrder.contains(0), Set(observedOrder).count == observedOrder.count else { return false }
        let originals = Set(baseline.windows.keys.map(\.number))
        let visible = Set(baseline.windows.values.filter { $0.visibility == .visible }.map(\.window))
        guard originals.count == baseline.windows.count,
              baseline.frontToBack.count == visible.count, Set(baseline.frontToBack) == visible else { return false }
        // Unrelated panels and windows may appear or move freely. The order of
        // our visible originals must match, and no held original may appear.
        return observedOrder.filter(originals.contains) == baseline.frontToBack.map(\.number)
    }

    static func revalidatedVisibilityMatches(_ baseline: StageWindowSample,
        observations: [NativeSpaceWindow: StageWindowPhysicalObservation]) -> Bool {
        guard let home = baseline.nativeID, home > 0, let focus = baseline.focus, baseline.foreignFocusScope == nil,
              baseline.windows[focus]?.visibility == .visible,
              Set(observations.keys) == Set(baseline.windows.keys) else { return false }
        return baseline.windows.allSatisfy { key, expected in
            guard let observed = observations[key], observed.id.pid == key.pid, observed.id.launch == key.birth,
                  observed.id.number == key.number, observed.frame == expected.frame, !observed.minimized,
                  observed.focus == focus else { return false }
            switch expected.visibility {
            case .visible: return expected.hiddenSpaceID == nil && observed.membership == home && observed.onscreen
            case .stageSpace:
                return expected.hiddenSpaceID.map { $0 > 0 && $0 != home && observed.membership == $0 } == true &&
                    !observed.onscreen && focus != key
            default: return false
            }
        }
    }

    func preparePictures(leavingFor target: UUID) { pendingDeparture = (target, sequence) }
    func endPicturePreparation() { pendingDeparture = nil }

    private func remember(_ captured: StageGroupDeparture, in snapshot: DesktopSnapshot, feed: CurrentDesktopWindows) {
        departures[captured.group] = captured
        _ = feed.stageGallery?.remember(captured, in: feed.stageEngine.snapshotForGroups(snapshot), current: { [weak self] member in
            self?.retainsPictureIdentity(member, of: captured) == true
        }, confirmsHidden: { [weak self] member in
            self?.state(of: member.before.window)?.visibility == .stageSpace &&
                self?.confirmsHistoricalMember(member, of: captured) == true
        })
    }

    /// Save the outgoing layout before any primitive. Failure only declines the
    /// continuation; the existing fully observed picture path remains available.
    private func prepareContinuationPictures(_ sample: StageWindowSample, closing: DesktopSnapshot) -> Bool {
        guard let plan = pendingDeparture, let feed, let gallery = feed.stageGallery else { return true }
        guard let proof = departureObservation, proof.sequence == sample.sequence,
              proof.bindings == bindings, proof.writeRevision == directoryWriteRevision,
              proof.input == NativeSelectionPermit.inputCounters(), feed.hasCurrentR4Selection else { return false }
        var pictures = [StageGroupDeparture]()
        for group in feed.groups.groups(in: scope) where group.id != plan.target &&
            group.members.contains(where: { sample.windows[$0.windowHint]?.visibility == .visible }) {
            guard let captured = StageGroupDeparture.read(group: group, observed: sample, opening: proof.opening,
                closing: closing, appearances: lastAppearances, authorized: authorizedLifetimes) else { return false }
            pictures.append(captured)
        }
        guard proof.input == NativeSelectionPermit.inputCounters(), feed.hasCurrentR4Selection else { return false }
        pendingDeparture = nil
        for captured in pictures { remember(captured, in: closing, feed: feed) }
        departures = departures.filter { gallery.retains($0.value) }
        return true
    }

    func retainsPictureIdentity(_ member: StageGroupDeparture.Member, of departure: StageGroupDeparture) -> Bool {
        generation == departure.generation && scope == departure.scope && departures[departure.group] == departure &&
            bindings[member.before.window]?.lifetime == member.before.lifetime && mayManage(member.before)
    }

    /// Drawing a retained image consumes the last complete witness. It must not
    /// issue AX/WindowServer IPC from SwiftUI body, or every displayed member can
    /// block delivery of a new click and the system-ownership reply. A card is
    /// never a write permit: chooseHeld obtains a new session.read and supplies
    /// that exact sample; the coordinator still performs its normal preflights.
    func confirmsHistoricalMember(_ member: StageGroupDeparture.Member, of departure: StageGroupDeparture,
                                  observed: StageWindowSample? = nil) -> Bool {
        let window = member.before.window
        guard generation == departure.generation, scope == departure.scope, departures[departure.group] == departure,
              let binding = bindings[window], mayManage(member.before), binding.lifetime == member.before.lifetime,
              let latest = lastSample, let sample = observed ?? lastSample, sample.sequence == latest.sequence,
              sample.sequence == sequence, sample.windows[window] == lastStates[window], let claim = claims[window],
              let home, UInt64(home.record) == sample.nativeID,
              lastSnapshot?.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) == true else { return false }
        return Self.confirmsHistoricalState(member, of: departure, in: sample, claim: claim)
    }

    /// Only already observed facts are compared here. A removed/changed claim,
    /// different original lifetime or newer appearance cannot retain old pixels.
    static func confirmsHistoricalState(_ member: StageGroupDeparture.Member, of departure: StageGroupDeparture,
                                        in sample: StageWindowSample, claim: VisibilityClaim) -> Bool {
        guard departure.members.contains(member), sample.generation == departure.generation,
              sample.scope == departure.scope, sample.nativeID == departure.nativeID,
              let state = sample.windows[member.before.window], state.window == member.before.window,
              state.lifetime == member.before.lifetime, state.frame == claim.frame else { return false }
        switch claim.backend {
        case .spaces:
            return state.visibility == .stageSpace && state.hiddenSpaceID == claim.member &&
                claim.member > 0 && claim.member != departure.nativeID
        case .corner:
            return state.visibility == .parked && state.hiddenSpaceID == nil && claim.member == departure.nativeID
        }
    }

    /// A returned card can use its own held pixels until the live stream delivers.
    /// The latest complete read already checked the retained AX receiver; drawing
    /// must not rebind it or issue another physical read.
    func confirmsReturnedPicture(_ member: StageGroupDeparture.Member, of departure: StageGroupDeparture,
                                 group: StageGroupDirectory.Group, owner: StageEngineOwner) -> Bool {
        guard releaseInput == nil, departures[departure.group] == departure,
              retainedMemberIdentity(member.before.window, owner: owner)?.lifetime == member.before.lifetime,
              let sample = lastSample, sample.sequence == sequence, sample.windows == lastStates,
              let snapshot = lastSnapshot, departure.matches(snapshot),
              snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else { return false }
        return Self.confirmsReturnedPictureState(member, of: departure, group: group, owner: owner,
            in: sample, claim: claims[member.before.window])
    }

    static func confirmsReturnedPictureState(_ member: StageGroupDeparture.Member, of departure: StageGroupDeparture,
                                            group: StageGroupDirectory.Group, owner: StageEngineOwner,
                                            in sample: StageWindowSample, claim: VisibilityClaim?) -> Bool {
        guard owner.backend == .spaces, owner.generation == departure.generation,
              group.id == departure.group, group.nativeSpace == departure.scope.nativeSpace,
              departure.members.contains(member),
              group.members.contains(where: { $0.id == member.id && $0.windowHint == member.before.window }),
              sample.generation == departure.generation, sample.scope == departure.scope,
              sample.nativeID == departure.nativeID, claim == nil,
              let state = sample.windows[member.before.window] else { return false }
        // Restoration can legitimately resize or move the same original. Its
        // old frame describes the saved pixels, not today's layout or a permit.
        return state.window == member.before.window && state.lifetime == member.before.lifetime &&
            state.visibility == .visible && state.hiddenSpaceID == nil
    }
    private struct ArrivalWatch {
        let token: UUID, monitor: StageHostWindow
        let baseline: StageGroupStore.ArrivalBaseline
        var source: NativeSpaceWindow { baseline.source }
    }
    private struct ObservedArrival {
        let notice: IndependentStageMinimizeObserver.CreatedWindow
        let baseline: StageGroupStore.ArrivalBaseline, source: StageHostWindow
        let owner: StageEngineOwner
        let current: @MainActor () -> Bool
    }
    private var arrivalWatch: ArrivalWatch?, arrivalAttempt: NativeSpaceWindow?, arrivalEpoch: UInt64 = 0
    private var observedArrival: ObservedArrival?, arrivalFocusedSource: NativeSpaceWindow?

    init?(feed: CurrentDesktopWindows, scope: StageGroupScope, snapshot: DesktopSnapshot, authorized: [NativeSpaceWindow: UUID],
          initialSelectionCurrent: @escaping @MainActor () -> Bool,
          initialDirectory: (@MainActor (StageMetadataReadScope) -> DesktopSnapshot?)? = nil,
          available: @escaping @MainActor () -> Bool, restoreAvailable: @escaping @MainActor () -> Bool,
          availabilityRejection: @escaping @MainActor (Bool) -> [String: Any]? = { _ in nil }) {
        guard let physical = snapshot.displays.first(where: { UUID(uuidString:$0.id) == scope.display }),
              let separateSpaces = snapshot.separateSpaces, !authorized.isEmpty, authorized.count <= 64 else { return nil }
        var acquired = [NativeSpaceWindow: OrdinaryFileLease]()
        do {
            for id in authorized.keys { acquired[id] = try OrdinaryFileLease.forWindow(id) }
        } catch { return nil }
        leases = acquired
        authorizedLifetimes = authorized
        self.feed = feed; self.scope = scope; self.session = snapshot.sessionID; display = physical.id
        topology = snapshot.topologyFingerprint
        acceptedDisplays = snapshot.displays; acceptedSeparateSpaces = separateSpaces
        self.available = available; self.restoreAvailable = restoreAvailable
        self.initialSelectionCurrent = initialSelectionCurrent
        self.initialDirectory = initialDirectory
        self.availabilityRejection = availabilityRejection
    }

    func matches(_ scope: StageGroupScope) -> Bool { self.scope == scope }
    func state(of id: NativeSpaceWindow) -> StageWindowState? { lastStates[id] }

    /// A visible group's selection has already obtained a complete current
    /// directory. An existing owner can consume it once as its next opening;
    /// no physical observation, binding or write authority is carried forward.
    func prepareOwnedSelectionDirectory(_ snapshot: DesktopSnapshot, owner: StageEngineOwner,
                                        afterSelection boundary: NativeSidebarNavigation.R4InitialReadBoundary? = nil,
                                        current: @escaping @MainActor () -> Bool) {
        // A newly configured Witness still owns its separate cold offer.
        guard self.owner == .spaces, sequence > 0 else { return }
        initialDirectory = nil
        guard let feed, owner.backend == .spaces, owner.generation == generation,
              activeDirectoryReads == 0, metadataScopes.isEmpty, releaseInput == nil, minimizationProof == nil,
              let previous = lastSnapshot, let baseline = lastSample, let originalHome = home,
              originalHome.record == String(baseline.nativeID ?? 0), originalHome.uuid == scope.nativeSpace,
              originalHome.display == display,
              baseline.sequence == sequence, baseline.windows == lastStates,
              enrolledTopology == snapshot.scopes, snapshot.displays == acceptedDisplays,
              snapshot.separateSpaces == acceptedSeparateSpaces,
              Self.acceptsPreparedOwnedDirectory(snapshot, display: display, scope: scope, session: session,
                  topology: topology, generation: generation, baseline: baseline,
                  lifetimes: bindings.mapValues(\.lifetime)) else { return }
        let originals = bindings, held = claims, leased = leases.mapValues { ObjectIdentifier($0) }
        let input = NativeSelectionPermit.inputCounters()
        initialDirectory = feed.prepareInitialDirectory(snapshot, afterSelection: boundary) { [weak self] in
            guard let self else { return false }
            return !Task.isCancelled && self.owner == .spaces && owner.generation == self.generation &&
                self.sequence == baseline.sequence && self.lastSample?.sequence == baseline.sequence &&
                self.lastSnapshot == previous && self.lastStates == baseline.windows &&
                self.bindings == originals && self.claims == held && self.leases.mapValues({ ObjectIdentifier($0) }) == leased &&
                self.home == originalHome && self.enrolledTopology == snapshot.scopes &&
                self.topology == snapshot.topologyFingerprint && self.acceptedDisplays == snapshot.displays &&
                self.acceptedSeparateSpaces == snapshot.separateSpaces &&
                self.releaseInput == nil && self.minimizationProof == nil &&
                NativeSelectionPermit.inputCounters() == input && current()
        }
    }

    static func minimizationBaselineHasVisibleTarget(_ sample: StageWindowSample, intent: StageWindowMinimization) -> Bool {
        intent.source.usesIdleBaseline && visibleMinimizationTarget(sample, window: intent.window, lifetime: intent.lifetime)
    }

    private static func visibleMinimizationTarget(_ sample: StageWindowSample, window: NativeSpaceWindow, lifetime: UUID) -> Bool {
        guard let state = sample.windows[window], state.window == window,
              state.lifetime == lifetime, state.visibility == .visible, state.hiddenSpaceID == nil,
              sample.focus == window, sample.foreignFocusScope == nil,
              sample.workArea.geometry.isValid, sample.workArea.width > 0, sample.workArea.height > 0 else { return false }
        return true
    }

    /// Capture only a previously completed whole visible sample in the same
    /// owner. This getter performs no system read and never turns a minimized
    /// snapshot into a visible baseline. The idle retirement must still obtain
    /// two fresh complete physical witnesses before using its layout basis.
    func minimizationBaseline(for intent: StageWindowMinimization, owner: StageEngineOwner) -> StageWindowSample? {
        guard intent.source.usesIdleBaseline else { return nil }
        return visibleMinimizationBaseline(window: intent.window, lifetime: intent.lifetime, owner: owner,
                                          requiresIdle: intent.source == .idleObservation)
    }

    /// This only permits classifying a retained original during an idle read.
    /// A writer, departure, other metadata purpose or native handoff cannot
    /// lend its old sample to that classification.
    func canYieldIdleReadToMinimization(owner: StageEngineOwner) -> Bool {
        owner.backend == .spaces && owner.generation == generation && self.owner == .spaces &&
            pendingDeparture == nil && selectionContinuation == nil && releaseInput == nil &&
            minimizationProof == nil && nativeFullScreenReturn == nil && activeDirectoryReads <= 1 &&
            metadataScopes.count <= 1 && metadataScopes.allSatisfy { metadata, heldOwner in
                heldOwner == owner && metadata.purpose == .witness && feed?.hasMetadataReadReservation(metadata) == true
            }
    }

    func visibleMinimizationBaseline(window: NativeSpaceWindow, lifetime: UUID, owner: StageEngineOwner,
                                     requiresIdle: Bool) -> StageWindowSample? {
        if requiresIdle, !metadataScopes.isEmpty || pendingDeparture != nil { return nil }
        guard owner.backend == .spaces, owner.generation == generation, self.owner == .spaces, releaseInput == nil,
              let sample = lastSample, sample.scope == scope, sample.generation == generation,
              sample.sequence == sequence, sample.windows == lastStates,
              Set(sample.windows.keys) == Set(bindings.keys), let native = sample.nativeID, native > 0,
              home?.display == display, home?.record == String(native), home?.uuid == scope.nativeSpace,
              let snapshot = lastSnapshot, snapshot.sessionID == session, snapshot.topologyFingerprint == topology,
              snapshot.displays == acceptedDisplays, snapshot.separateSpaces == acceptedSeparateSpaces,
              snapshot.scopes == enrolledTopology,
              snapshot.native?.catalogComplete == true || snapshot.native?.confirmsBoundWindows(Set(bindings.keys)) == true,
              snapshot.native?.stageManagerEnabled == false,
              let physical = acceptedDisplays.first(where: { $0.id == display }), let usable = physical.usable,
              sample.workArea == SurfaceRect(x: physical.frame.x + usable.x, y: physical.frame.y + usable.y,
                  width: usable.width, height: usable.height),
              Self.visibleMinimizationTarget(sample, window: window, lifetime: lifetime),
              claims[window] == nil, let target = sample.windows[window], mayManage(target),
              claims.keys.allSatisfy({ sample.windows[$0] != nil }),
              bindings.allSatisfy({ key, binding in
                  sample.windows[key]?.window == key && sample.windows[key]?.lifetime == binding.lifetime
              }),
              authorizedLifetimes.allSatisfy({ key, lifetime in
                  guard let state = sample.windows[key] else { return false }
                  return state.lifetime == lifetime && mayManage(state)
              }),
              sample.windows.allSatisfy({ key, state in
                  if let claim = claims[key] {
                      return claim.backend == .spaces && state.visibility == .stageSpace && state.frame == claim.frame &&
                          state.hiddenSpaceID == claim.member && claim.member > 0 && claim.member != native
                  }
                  return state.visibility != .stageSpace && state.visibility != .parked
              }) else { return nil }
        return sample
    }
    func contains(pid: pid_t) -> Bool { bindings.keys.contains(where:{ $0.pid == pid }) }
    func hasVisibilityClaim(_ window: NativeSpaceWindow) -> Bool { claims[window] != nil }
    func discard(_ departure: StageWindowDeparture) {
        discardDirectoryBoundary()
        guard claims[departure.window] == nil,
              (bindings[departure.window]?.lifetime ?? authorizedLifetimes[departure.window]) == departure.lifetime else { return }
        feed?.stageGallery?.cancelPendingPicture(departure.window, lifetime: departure.lifetime)
        bindings.removeValue(forKey: departure.window)
        leases.removeValue(forKey: departure.window)
        if authorizedLifetimes[departure.window] == departure.lifetime {
            authorizedLifetimes.removeValue(forKey: departure.window)
        }
        returnedSample = nil
        returnedSampleRevision = nil
        returnedAppearances.removeAll()
    }

    func closedWindows() async throws -> [StageWindowDeparture] {
        discardDirectoryBoundary()
        guard let feed, let snapshot = await feed.readAfterAction(), let access = hostAccess else { return [] }
        let (_, present) = try await roster(snapshot, access: access) {
            !Task.isCancelled && (self.available() || self.restoreAvailable())
        }
        let absent = bindings.filter {
            !present.contains($0.key)
        }
        return absent.compactMap { try? $0.value.monitor.departure() }
    }
    func lifetime(of window: NativeSpaceWindow) -> UUID? { bindings[window]?.lifetime }
    /// Read-only identity for a click crossing from a current row to an owned
    /// hidden row. It is not an appearance token or a physical write permit.
    struct RetainedMemberIdentity: Equatable {
        let generation: UUID, scope: StageGroupScope, session: UUID, topology: String, home: UInt64
        let window: NativeSpaceWindow, lifetime: UUID, original: ObjectIdentifier
    }
    func retainedMemberIdentity(_ window: NativeSpaceWindow, owner: StageEngineOwner) -> RetainedMemberIdentity? {
        guard owner.backend == .spaces, owner.generation == generation, self.owner == .spaces,
              let home, let native = UInt64(home.record), native > 0,
              let binding = bindings[window], let state = lastStates[window], mayManage(state),
              let sample = lastSample, sample.scope == scope, sample.generation == generation,
              sample.nativeID == native, sample.windows[window] == state,
              lastSnapshot?.sessionID == session, lastSnapshot?.topologyFingerprint == topology else { return nil }
        return .init(generation: generation, scope: scope, session: session, topology: topology, home: native,
                     window: window, lifetime: binding.lifetime, original: ObjectIdentifier(binding.monitor))
    }

    /// A retained baseline names the original receiver only. The ordinary
    /// writer still reads its real identity, frame, home and focus before AX.
    func visibleMemberFocusBaseline(_ identity: RetainedMemberIdentity, owner: StageEngineOwner)
        -> (sample: StageWindowSample, focus: NativeSpaceWindow)? {
        guard metadataScopes.isEmpty, activeDirectoryReads == 0, pendingDeparture == nil,
              releaseInput == nil, minimizationProof == nil,
              retainedMemberIdentity(identity.window, owner: owner) == identity,
              claims[identity.window] == nil, let sample = lastSample,
              sample.sequence == sequence, sample.windows == lastStates, sample.foreignFocusScope == nil,
              sample.windows[identity.window]?.visibility == .visible,
              sample.windows[identity.window]?.hiddenSpaceID == nil else { return nil }
        let focus = Self.visibleMemberFocus(in: sample, confirmed: visibleMemberFocus)
        guard let focus, sample.windows[focus]?.visibility == .visible,
              sample.windows[focus]?.hiddenSpaceID == nil else { return nil }
        return (sample, focus)
    }

    static func visibleMemberFocus(in sample: StageWindowSample,
                                   confirmed: (sequence: UInt64, window: NativeSpaceWindow)?) -> NativeSpaceWindow? {
        guard let confirmed, confirmed.sequence == sample.sequence,
              sample.windows[confirmed.window]?.visibility == .visible,
              sample.windows[confirmed.window]?.hiddenSpaceID == nil else { return sample.focus }
        return confirmed.window
    }
    /// A completed return retains read-only receiver identity, never its old
    /// leases. An explicit queued choice must still read the ordinary home anew.
    func returnedMemberIdentity(_ window: NativeSpaceWindow, owner: StageEngineOwner) -> RetainedMemberIdentity? {
        guard returnedOwnership?.owner == owner, owner.backend == .spaces, owner.generation == generation,
              leases.isEmpty, claims.isEmpty, let home, let native = UInt64(home.record), native > 0,
              let binding = bindings[window], !binding.readOnly, authorizedLifetimes[window] == binding.lifetime
        else { return nil }
        return .init(generation: generation, scope: scope, session: session, topology: topology, home: native,
                     window: window, lifetime: binding.lifetime, original: ObjectIdentifier(binding.monitor))
    }

    func returnedSelectionSample(_ identity: RetainedMemberIdentity, in snapshot: DesktopSnapshot) -> StageWindowSample? {
        guard let returnedOwnership, returnedMemberIdentity(identity.window, owner: returnedOwnership.owner) == identity,
              returnedSampleRevision == snapshot.revision, snapshot.sessionID == identity.session,
              snapshot.topologyFingerprint == identity.topology, let sample = returnedSample,
              sample.scope == identity.scope, sample.generation == identity.generation, sample.nativeID == identity.home
        else { return nil }
        return sample
    }
    func prepareNativeFullScreenReturn(_ source: RetainedMemberIdentity, owner: StageEngineOwner,
                                       current: @escaping @MainActor () -> Bool) {
        guard current(), retainedMemberIdentity(source.window, owner: owner) == source else { return }
        let members = bindings.keys.reduce(into: [NativeSpaceWindow: RetainedMemberIdentity]()) { result, window in
            guard window.pid == source.window.pid, window.birth == source.window.birth,
                  let identity = retainedMemberIdentity(window, owner: owner) else { return }
            result[window] = identity
        }
        nativeFullScreenReturn = .init(owner: owner, source: source, members: members)
        nativeFullScreenReturnCurrent = current
    }

    func matchesRetainedReceiver(_ key: NativeSpaceWindow, _ original: AXUIElement) -> Bool {
        bindings[key]?.monitor.matchesRetainedReceiver(original) == true
    }

    func minimizeObservationTargets(authorized: [NativeSpaceWindow: UUID]) -> [IndependentStageMinimizeObserver.Target]? {
        guard !authorized.isEmpty, authorized == authorizedLifetimes else { return nil }
        var targets = [IndependentStageMinimizeObserver.Target]()
        for (window, lifetime) in authorized {
            guard let binding = bindings[window], !binding.readOnly, binding.lifetime == lifetime else { return nil }
            targets.append(.init(key: .init(pid: window.pid, birth: window.birth, number: window.number),
                lifetime: lifetime, element: binding.monitor.notificationReceiver))
        }
        return targets
    }

    func mayManage(_ state: StageWindowState) -> Bool {
        guard let binding = bindings[state.window] else { return false }
        return !binding.readOnly && binding.lifetime == state.lifetime &&
            authorizedLifetimes[state.window] == state.lifetime && leases[state.window] != nil
    }

    func beginRelease() {
        selectionContinuation = nil; initialDirectory = nil; prepareSelectionOriginals = nil
        discardDirectoryBoundary(); releaseInput = NativeSelectionPermit.inputCounters()
    }

    func endedOwnership(owner returnedOwner: StageEngineOwner?, session returnedSession: ObjectIdentifier?) {
        cancelMetadataReadScopes()
        cancelArrivals()
        minimizationProof = nil
        nativeFullScreenReturn = nil
        nativeFullScreenReturnCurrent = nil
        leases.removeAll()
        claims.removeAll()
        returnedSample = nil
        returnedSampleRevision = nil
        returnedAppearances.removeAll()
        if let returnedOwner, let returnedSession, returnedOwner.generation == generation, returnedOwner.backend == owner {
            returnedOwnership = (returnedOwner, returnedSession)
        } else { returnedOwnership = nil }
    }

    func returnedMembersAreBound(in feed: CurrentDesktopWindows) -> Bool {
        authorizedLifetimes.allSatisfy { window, lifetime in
            let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
            if feed.groupLifetime(of: key) == lifetime { return true }
            guard let binding = bindings[window], let gone = try? binding.monitor.departure() else { return false }
            return gone.window == window && gone.lifetime == lifetime
        }
    }

    /// Retain read-only AX identities across a successful system handoff. This never
    /// writes a window and never treats a recycled CG number as a surviving member.
    func observeReturnedLifetimes(_ snapshot: DesktopSnapshot) {
        guard let feed, let home, let prior = lastSample,
              let catalog = homeCatalog(snapshot), UInt64(home.record) == prior.nativeID else {
            returnedSample = nil; returnedSampleRevision = nil; returnedAppearances.removeAll(); return
        }
        var states = [NativeSpaceWindow: StageWindowState]()
        for (window, lifetime) in authorizedLifetimes {
            guard let binding = bindings[window], binding.lifetime == lifetime,
                  let physical = try? binding.monitor.observation(home: home),
                  physical.id.pid == window.pid, physical.id.launch == window.birth, physical.id.number == window.number,
                  let visibility = try? Self.classify(physical, claim: nil, home: prior.nativeID ?? 0,
                      display: catalog.display, displays: snapshot.displays), visibility == .visible else { continue }
            states[window] = .init(window: window, lifetime: lifetime, frame: physical.frame, visibility: .visible)
        }
        sequence &+= 1
        let sample = StageWindowSample(scope: scope, generation: generation, sequence: sequence,
            workArea: prior.workArea, windows: states, focus: nil, nativeID: prior.nativeID)
        returnedAppearances = feed.confirmGroupLifetimes(previous: returnedSample, current: sample, inventory: snapshot,
            previousAppearances: returnedAppearances, enrolled: authorizedLifetimes)
        returnedSample = sample
        returnedSampleRevision = snapshot.revision
    }

    func permits(_ owner: StageEngineOwner, restoring: Bool) -> Bool {
        checkedPermit(owner, restoring: restoring).allowed
    }

    @MainActor private final class PermitAttempt {
        var rejection: [String: Any]?
        let phaseObserved: ((_ reason: String, _ durationMS: Double) -> Void)?
        let availabilityRejection: () -> [String: Any]?

        init(phaseObserved: ((_ reason: String, _ durationMS: Double) -> Void)?,
             availabilityRejection: @escaping () -> [String: Any]?) {
            self.phaseObserved = phaseObserved
            self.availabilityRejection = availabilityRejection
        }

        func checked(_ condition: @autoclosure () -> Bool, _ reason: String) -> Bool {
            let began = phaseObserved.map { _ in ProcessInfo.processInfo.systemUptime }
            let value = condition()
            if !value {
                rejection = ["reason": reason]
                if (reason == "availability" || reason == "availability-after-session"), let facts = availabilityRejection() {
                    rejection?["availability"] = facts
                }
            }
            if let began {
                phaseObserved?(reason, (ProcessInfo.processInfo.systemUptime - began) * 1000)
            }
            return value
        }

        func session(_ value: Bool, durationMS: Double?) -> Bool {
            if !value { rejection = ["reason": "session"] }
            if let durationMS { phaseObserved?("session", durationMS) }
            return value
        }
    }

    private func permitAvailability(restoring: Bool, attempt: PermitAttempt, afterSession: Bool = false) -> Bool {
        let availability = afterSession ? "availability-after-session" : "availability"
        if restoring {
            return attempt.checked(restoreAvailable(), availability) &&
                attempt.checked(releaseInput.map({ $0 == NativeSelectionPermit.inputCounters() }) != false,
                                afterSession ? "release-input-after-session" : "release-input")
        }
        return attempt.checked(available(), availability)
    }

    private func permitPrefix(_ owner: StageEngineOwner, restoring: Bool, attempt: PermitAttempt) -> Bool {
        guard attempt.checked(owner.generation == generation, "generation"),
              attempt.checked(self.owner.map { $0 == owner.backend } != false, "backend-owner") else { return false }
        return permitAvailability(restoring: restoring, attempt: attempt)
    }

    private func permitSuffix(_ owner: StageEngineOwner, restoring: Bool, attempt: PermitAttempt) -> Bool {
        attempt.checked(!StageManagerPreference.ownsWindowDispatch, "native-stage-manager") &&
            attempt.checked(AXIsProcessTrusted(), "accessibility") &&
            attempt.checked(restoring || owner.backend == .spaces || WindowVisibilityProvider.corner.requiredPermissions.isSubset(of: StageWindowEngineAttestation.currentPermissions()), "corner-permissions")
    }

    private func checkedPermit(_ owner: StageEngineOwner, restoring: Bool,
                               phaseObserved: ((_ reason: String, _ durationMS: Double) -> Void)? = nil) -> (allowed: Bool, rejection: [String: Any]?) {
        let attempt = PermitAttempt(phaseObserved: phaseObserved, availabilityRejection: { self.availabilityRejection(restoring) })
        // Preserve the original short-circuit order. The rejection describes
        // this invocation; none of these live checks are repeated for logging.
        // The availability phase includes its existing rejection-facts call.
        guard permitPrefix(owner, restoring: restoring, attempt: attempt) else { return (false, attempt.rejection) }
        let allowed = attempt.checked(WindowContentPreview.sessionAvailable(), "session") &&
            permitSuffix(owner, restoring: restoring, attempt: attempt)
        return (allowed, attempt.rejection)
    }

    static func homeCatalog(_ snapshot: DesktopSnapshot?, display: String, space: UUID, session: UUID,
                            topology: String, boundWindows: Set<NativeSpaceWindow>? = nil,
                            rejected: (([String: Any]) -> Void)? = nil) -> NativeSpaceCatalog? {
        var checkedAt: Date?, checkedUptime: TimeInterval?
        func checked(_ value: Bool, _ reason: String) -> Bool {
            if !value, let rejected {
                var facts: [String: Any] = ["stage": "home-catalog", "reason": reason]
                if let checkedAt { facts["catalogCheckDate"] = checkedAt.timeIntervalSince1970 }
                if let checkedUptime { facts["catalogCheckUptime"] = checkedUptime }
                rejected(facts)
            }
            return value
        }
        guard checked(snapshot != nil, "snapshot"), let snapshot,
              checked(snapshot.sessionID == session, "session"),
              checked(snapshot.topologyFingerprint == topology, "topology"),
              checked(snapshot.native?.stageManagerEnabled == false, "stage-manager"),
              checked(snapshot.native?.catalogComplete == true || boundWindows.map {
                  snapshot.native?.boundWindows.map(Set.init) == $0 && snapshot.native?.confirmsBoundWindows($0) == true
              } == true, "catalog-complete") else { return nil }
        // Capture each original clock once, only when the original catalogue
        // construction is reached. A rejection never reruns its live checks.
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        checkedAt = now; checkedUptime = uptime
        let result = NativeSpaceCatalog(snapshot, displayID: display, now: now, uptime: uptime)
        guard checked(result != nil, "native-catalog"), let catalog = result,
              checked(catalog.current.ordinaryUUID == space, "current-space") else { return nil }
        return catalog
    }

    func homeCatalog(_ snapshot: DesktopSnapshot?, rejected: (([String: Any]) -> Void)? = nil) -> NativeSpaceCatalog? {
        Self.homeCatalog(snapshot, display: display, space: scope.nativeSpace, session: session, topology: topology, rejected: rejected)
    }

    /// A changing bystander roster does not transfer ownership of already held
    /// windows. This retains only the current native environment, never a
    /// completed witness or permission to write. Returning from Show Desktop
    /// additionally rejects contradictions in already held window rows.
    static func retainsEnvironmentDuringIncompleteCatalog(_ snapshot: DesktopSnapshot, after previous: DesktopSnapshot,
        scope: StageGroupScope, permissionsAvailable: Bool, retained: Set<NativeSpaceWindow> = [],
        preserving expected: [NativeSpaceWindow: StageWindowState]? = nil, minimizing: Bool = false, now: Date = .now,
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard permissionsAvailable, snapshot.revision > previous.revision else { return false }
        guard matchesOwnedNativeEnvironment(snapshot, after: previous, scope: scope, retained: retained,
            minimizing: minimizing, now: now, uptime: uptime) else { return false }
        if let expected {
            let numbers = Set(retained.map(\.number))
            guard !retained.isEmpty, Set(expected.keys) == retained,
                  snapshot.native?.catalogIssueWindows?.contains(where: { numbers.contains($0.number) }) != true,
                  let originalScope = previous.scopes.first(where: { UUID(uuidString: $0.displayID) == scope.display }),
                  let home = originalScope.records.first(where: \.isCurrent)?.id,
                  heldRowsMatch(snapshot, display: originalScope.displayID, home: home, expected: expected) else { return false }
        }
        return true
    }

    private static func matchesOwnedNativeEnvironment(_ snapshot: DesktopSnapshot, after previous: DesktopSnapshot,
        scope: StageGroupScope, retained: Set<NativeSpaceWindow>, minimizing: Bool = false,
        now: Date, uptime: TimeInterval) -> Bool {
        guard previous.native?.catalogComplete == true ||
                previous.native?.confirmsBoundWindows(retained) == true,
              snapshot.native?.catalogComplete == false, snapshot.native?.stageManagerEnabled == false,
              snapshot.sessionID == previous.sessionID,
              snapshot.topologyConsistent, snapshot.separateSpaces == previous.separateSpaces,
              snapshot.scopes == previous.scopes else { return false }
        if snapshot.displays == previous.displays {
            guard snapshot.topologyFingerprint == previous.topologyFingerprint else { return false }
        } else {
            // Only the pending original minimization can retain an expanding
            // usable area. Its later complete directory and physical witnesses
            // still establish the new layout; this is no window-write proof.
            guard minimizing, let separateSpaces = previous.separateSpaces,
                  permitsMinimizationTopology(from: previous.displays, separateSpaces: separateSpaces,
                    to: snapshot.displays, currentSeparateSpaces: separateSpaces) else { return false }
        }
        let displays = previous.displays.filter { UUID(uuidString: $0.id) == scope.display }
        guard displays.count == 1, let display = displays.first,
              let catalog = NativeSpaceCatalog(snapshot, displayID: display.id, now: now, uptime: uptime),
              catalog.current.ordinaryUUID == scope.nativeSpace else { return false }
        let original = previous.scopes.filter { $0.displayID == display.id }
            .flatMap(\.records).filter(\.isCurrent)
        return original.count == 1 && original[0] == catalog.current
    }

    /// Availability of the same native home is separate from completeness of
    /// the global window roster. The incomplete publication cannot be consumed
    /// as a directory: the existing bound D-AX-D read must still prove every
    /// original, or take its normal complete-directory fallback before writing.
    static func permitsBoundObservationEnvironment(_ snapshot: DesktopSnapshot, after previous: DesktopSnapshot,
        scope: StageGroupScope, retained: Set<NativeSpaceWindow>, now: Date = .now,
        uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard !retained.isEmpty,
              snapshot.native?.boundWindows == nil, snapshot.native?.boundWindowReadComplete == nil,
              snapshot.native?.accessibility == .available || snapshot.native?.accessibility == .partial else { return false }
        // Window-list issue codes describe the unproven global roster, not
        // this original owner's native environment. Each next window action
        // still requires its own complete or exact bound observation.
        // A private directory advances the native request revision without
        // publishing a replacement global catalogue. Its fresh original-window
        // proof must not make this still-current native environment unusable.
        return matchesOwnedNativeEnvironment(snapshot, after: previous, scope: scope, retained: retained,
            now: now, uptime: uptime)
    }

    func permitsBoundObservationEnvironment(_ snapshot: DesktopSnapshot, owner: StageEngineOwner) -> Bool {
        guard owner.backend == .spaces, self.owner == .spaces, owner.generation == generation,
              releaseInput == nil, !bindings.isEmpty, let home, let previous = lastSnapshot, let sample = lastSample,
              sample.scope == scope, sample.generation == generation, sample.sequence == sequence,
              sample.windows == lastStates, Set(sample.windows.keys) == Set(bindings.keys),
              bindings.allSatisfy({ sample.windows[$0.key]?.lifetime == $0.value.lifetime }),
              sample.nativeID == UInt64(home.record), home.uuid == scope.nativeSpace, home.display == display,
              previous.sessionID == session, previous.topologyFingerprint == topology,
              previous.scopes == enrolledTopology, previous.displays == acceptedDisplays,
              previous.separateSpaces == acceptedSeparateSpaces else { return false }
        return Self.permitsBoundObservationEnvironment(snapshot, after: previous, scope: scope,
            retained: Set(bindings.keys))
    }

    /// This is not a failed physical observation. Only the healthy, unchanged
    /// idle owner can defer its read for a fresh directory; selection, recovery
    /// and every original-window failure keep their ordinary error paths.
    struct IdleCatalogUnavailable: Error {
        let snapshot: DesktopSnapshot
    }

    /// Only the original no-write minimization read can wait for its admitted
    /// observer. This is not a ready metadata scope or a window-write permit.
    func minimizationMetadataWaitingForObserver(_ intent: StageWindowMinimization,
        owner: StageEngineOwner) -> StageMetadataReadScope? {
        guard activeDirectoryReads == 0, metadataScopes.count == 1,
              let metadata = metadataScopes.first, metadata.key.purpose == .witness, metadata.value == owner,
              feed?.isMetadataReadScopeWaitingForObserver(metadata.key) == true,
              bindings[intent.window]?.lifetime == intent.lifetime,
              minimizationContextCurrent(intent, owner) else { return nil }
        return metadata.key
    }

    /// A confirmed notice can arrive while capture draining still precedes the
    /// witness reservation. Both no-write phases belong to the same original;
    /// an active physical read or a ready/write scope cannot borrow this path.
    func canAwaitMinimizationObserver(_ intent: StageWindowMinimization, owner: StageEngineOwner) -> Bool {
        if !metadataScopes.isEmpty {
            return minimizationMetadataWaitingForObserver(intent, owner: owner) != nil
        }
        return activeDirectoryReads == 0 && bindings[intent.window]?.lifetime == intent.lifetime &&
            minimizationContextCurrent(intent, owner)
    }

    func retainsEnvironmentDuringIncompleteCatalog(_ snapshot: DesktopSnapshot, owner: StageEngineOwner,
        verifying: Bool = false, minimization: StageWindowMinimization? = nil, preservingWindowRows: Bool = false) -> Bool {
        // Reserving a read-only witness and draining an earlier observer do not
        // release this owner. Read/write permits still require the ready scope;
        // this check only retains its unchanged native environment.
        let idleRead = verifying && activeDirectoryReads <= 1 && metadataScopes.count == 1 &&
            metadataScopes.allSatisfy { $0.key.purpose == .witness && $0.value == owner &&
                feed?.hasMetadataReadReservation($0.key) == true }
        let minimizationWait = minimization.map { canAwaitMinimizationObserver($0, owner: owner) } == true
        guard owner.backend == .spaces, self.owner == .spaces, owner.generation == generation,
              releaseInput == nil, (metadataScopes.isEmpty && activeDirectoryReads == 0) || idleRead || minimizationWait,
              pendingDeparture == nil,
              let previous = lastSnapshot, let sample = lastSample,
              sample.generation == generation, sample.scope == scope, sample.sequence == sequence,
              sample.windows == lastStates, !bindings.isEmpty, let home,
              sample.nativeID == UInt64(home.record), home.uuid == scope.nativeSpace,
              previous.sessionID == session, previous.topologyFingerprint == topology,
              previous.displays == acceptedDisplays, previous.separateSpaces == acceptedSeparateSpaces else { return false }
        if minimization != nil {
            let originals = Set(bindings.keys).union(authorizedLifetimes.keys).union(claims.keys)
            let numbers = Set(originals.map(\.number))
            guard minimizationWait,
                  snapshot.native?.catalogIssueWindows?.contains(where: { numbers.contains($0.number) }) != true,
                  (try? Self.scopedRoster(snapshot.windows, on: display, current: home.record,
                    authorized: Set(authorizedLifetimes.keys), retained: Set(bindings.keys),
                    claimed: Set(claims.keys), role: { _ in true })) != nil else { return false }
        }
        return Self.retainsEnvironmentDuringIncompleteCatalog(snapshot, after: previous, scope: scope,
            permissionsAvailable: AXIsProcessTrusted() && WindowContentPreview.sessionAvailable() &&
                !StageManagerPreference.ownsWindowDispatch, retained: Set(bindings.keys),
            preserving: preservingWindowRows ? lastStates : nil, minimizing: minimization != nil)
    }

    /// A usable-area expansion may change ratios, but cannot move a physical
    /// display, change scale/rotation/Space mode, or remove any previously usable
    /// point. It is only eligible for the pending transition's full revalidation.
    static func permitsMinimizationTopology(from previous: [DisplayObservation], separateSpaces: Bool,
                                           to current: [DisplayObservation], currentSeparateSpaces: Bool) -> Bool {
        func contains(_ outer: SurfaceRect, _ inner: SurfaceRect) -> Bool {
            outer.geometry.isValid && inner.geometry.isValid && outer.width > 0 && outer.height > 0 &&
                inner.width > 0 && inner.height > 0 && outer.x <= inner.x && outer.y <= inner.y &&
                outer.x + outer.width >= inner.x + inner.width && outer.y + outer.height >= inner.y + inner.height
        }
        guard separateSpaces == currentSeparateSpaces, !previous.isEmpty, previous.count == current.count,
              Set(previous.map(\.id)).count == previous.count, Set(current.map(\.id)).count == current.count else { return false }
        return zip(previous, current).allSatisfy { old, new in
            guard old.id == new.id, old.frame == new.frame, old.rotationDegrees == new.rotationDegrees,
                  old.backingScale == new.backingScale, old.backingScale.isFinite, old.backingScale > 0,
                  let a = old.usable, let b = new.usable else { return false }
            let local = SurfaceRect(width: old.frame.width, height: old.frame.height)
            return old.frame.geometry.isValid && contains(local, b) && contains(b, a)
        }
    }

    /// Clearing AXMinimized can reverse the Dock's usable-area expansion. Only
    /// the complete, exact topology captured before this original minimization
    /// can return; no tolerance admits another display, scale or workspace.
    static func permitsMinimizationRetirementTopology(from accepted: [DisplayObservation], separateSpaces: Bool,
        original: [DisplayObservation], originalSeparateSpaces: Bool,
        to current: [DisplayObservation], currentSeparateSpaces: Bool) -> Bool {
        current == original && currentSeparateSpaces == originalSeparateSpaces &&
            permitsMinimizationTopology(from: original, separateSpaces: originalSeparateSpaces,
                to: accepted, currentSeparateSpaces: separateSpaces)
    }

    private func permitsMinimizationTopology(_ current: [DisplayObservation], separateSpaces: Bool,
        intent: StageWindowMinimization, owner: StageEngineOwner) -> Bool {
        if let original = minimizationReturnTopology(intent, owner) {
            return (current == acceptedDisplays && separateSpaces == acceptedSeparateSpaces) ||
                Self.permitsMinimizationRetirementTopology(from: acceptedDisplays, separateSpaces: acceptedSeparateSpaces,
                    original: original.displays, originalSeparateSpaces: original.separateSpaces,
                    to: current, currentSeparateSpaces: separateSpaces)
        }
        return Self.permitsMinimizationTopology(from: acceptedDisplays, separateSpaces: acceptedSeparateSpaces,
            to: current, currentSeparateSpaces: separateSpaces)
    }

    func holdsMinimizationEnvironment(_ snapshot: DesktopSnapshot, intent: StageWindowMinimization,
                                      owner: StageEngineOwner) -> Bool {
        guard let separateSpaces = snapshot.separateSpaces else { return false }
        return minimizationContextCurrent(intent, owner) && snapshot.scopes == enrolledTopology &&
            permitsMinimizationTopology(snapshot.displays, separateSpaces: separateSpaces, intent: intent, owner: owner) &&
            Self.homeCatalog(snapshot, display: display, space: scope.nativeSpace, session: session,
                topology: snapshot.topologyFingerprint) != nil
    }

    struct InitialReadState {
        var sequence: UInt64 = 0
        var bindings = 0, claims = 0
        var enrolled = false, specialized = false
        var allowsRetry: Bool { sequence == 0 && bindings == 0 && claims == 0 && !enrolled && !specialized }
    }

    static func acceptsPreparedInitialDirectory(_ snapshot: DesktopSnapshot, display: String, scope: StageGroupScope,
                                                session: UUID, topology: String, state: InitialReadState) -> Bool {
        state.allowsRetry && homeCatalog(snapshot, display: display, space: scope.nativeSpace,
                                        session: session, topology: topology) != nil
    }

    static func acceptsPreparedOwnedDirectory(_ snapshot: DesktopSnapshot, display: String, scope: StageGroupScope,
                                              session: UUID, topology: String, generation: UUID,
                                              baseline: StageWindowSample, lifetimes: [NativeSpaceWindow: UUID]) -> Bool {
        guard baseline.sequence > 0, baseline.generation == generation, baseline.scope == scope,
              !lifetimes.isEmpty, Set(lifetimes.keys) == Set(baseline.windows.keys),
              baseline.windows.allSatisfy({ lifetimes[$0.key] == $0.value.lifetime && $0.key == $0.value.window }),
              let catalog = homeCatalog(snapshot, display: display, space: scope.nativeSpace,
                  session: session, topology: topology), UInt64(catalog.current.id) == baseline.nativeID,
              catalog.display.usable == baseline.workArea else { return false }
        return true
    }

    struct InitialOpeningCandidate {
        let catalog: NativeSpaceCatalog
        let identities: [UInt32: NativeSpaceWindow]
        let rows: [UInt32: WindowObservation]
        let newcomers: [UInt32: CatalogIssueWindowFacts.Sample]
    }

    private static func directoryIdentities(_ snapshot: DesktopSnapshot) -> [UInt32: NativeSpaceWindow] {
        Dictionary(uniqueKeysWithValues: snapshot.windows.compactMap { window in
            DesktopWindowKey(window).map { ($0.number, NativeSpaceWindow(pid: $0.pid, birth: $0.birth, number: $0.number)) }
        })
    }

    /// Shared read-only eligibility; staging is not evidence that this remains
    /// eligible when the original action resumes. The helper checks it again.
    static func initialOpeningCandidate(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                        session: UUID, topology: String, authorized: Set<NativeSpaceWindow>, state: InitialReadState,
                                        clock: @MainActor () -> (date: Date, uptime: Double)) -> InitialOpeningCandidate? {
        guard state.allowsRetry else { return nil }
        return initialDirectoryCandidate(first, display: display, scope: scope, session: session,
            topology: topology, authorized: authorized, clock: clock)
    }

    /// Metadata comparison only. The caller must separately supply either its
    /// actual unenrolled Witness state or the real Host's cold-owner seal.
    static func initialDirectoryCandidate(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                          session: UUID, topology: String, authorized: Set<NativeSpaceWindow>,
                                          clock: @MainActor () -> (date: Date, uptime: Double)) -> InitialOpeningCandidate? {
        guard first.native?.catalogComplete == false,
              let issues = first.native?.catalogIssues, issues.count < 32,
              issues.filter({ $0 == "windowRosterChanged" }).count == 1 else { return nil }
        let authorizedNumbers = Set(authorized.map(\.number))
        for issue in issues where issue != "windowRosterChanged" {
            let prefix = "windowIdentityOrBounds:pid="
            guard issue.hasPrefix(prefix) else { return nil }
            let parts = String(issue.dropFirst(prefix.count)).components(separatedBy: ",window=")
            guard parts.count == 2, let pid = Int32(parts[0]), pid > 1, let number = UInt32(parts[1]), number > 0,
                  issue == "\(prefix)\(pid),window=\(number)", !authorizedNumbers.contains(number) else { return nil }
        }
        let checked = clock()
        guard !authorized.isEmpty, authorized.count <= 64, UUID(uuidString: display) == scope.display,
              first.sessionID == session, first.topologyFingerprint == topology, first.native?.stageManagerEnabled == false,
              let opening = NativeSpaceCatalog(first, displayID: display, now: checked.date, uptime: checked.uptime),
              opening.current.ordinaryUUID == scope.nativeSpace else { return nil }
        let before = directoryIdentities(first)
        let oldRows = Dictionary(uniqueKeysWithValues: first.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        guard before.count == first.windows.count, authorized.allSatisfy({ key in
            before[key.number] == key && oldRows[key.number]?.displayID == display &&
                oldRows[key.number]?.membership == .known(recordIDs: [opening.current.id])
        }) else { return nil }
        return .init(catalog: opening, identities: before, rows: oldRows, newcomers: [:])
    }

    /// The cold foreground path admits only positively described additions in
    /// the second census. Their role is unknown, not inferred to be nonordinary.
    static func coldOpeningCandidate(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                     session: UUID, topology: String, authorized: Set<NativeSpaceWindow>,
                                     clock: @MainActor () -> (date: Date, uptime: Double)) -> InitialOpeningCandidate? {
        guard let candidate = initialDirectoryCandidate(first, display: display, scope: scope, session: session,
            topology: topology, authorized: authorized, clock: clock),
              let issues = first.native?.catalogIssues, let census = first.native?.catalogCensus else { return nil }
        let details = first.native?.catalogIssueWindows ?? []
        let extraIssues = issues.enumerated().filter { $0.element != "windowRosterChanged" }
        guard !extraIssues.isEmpty, details.count == extraIssues.count, details.count <= CatalogIssueWindowFacts.limit,
              Set(details.map(\.issueIndex)).count == details.count else { return nil }
        let protected = Set(authorized.map(\.number))
        var newcomers = [UInt32: CatalogIssueWindowFacts.Sample]()
        for (index, issue) in extraIssues {
            guard let facts = details.first(where: { $0.issueIndex == index }), facts.first == nil,
                  !protected.contains(facts.number), candidate.rows[facts.number] == nil,
                  let birth = facts.second.birth, birth > 0, facts.second.pid > 1,
                  facts.second.frameValid, let frame = facts.second.frame, min(frame.width, frame.height) > 1,
                  issue == "windowIdentityOrBounds:pid=\(facts.second.pid),window=\(facts.number)",
                  facts.left.state == .unavailable, facts.right.state == .unavailable,
                  !facts.left.truncated, !facts.right.truncated,
                  facts.role.firstPID == nil, facts.role.source == .notRequested,
                  !facts.role.ownerRead, !facts.role.windowRead,
                  facts.role.everyNumberKnown == nil, facts.role.allRolesRead == nil,
                  facts.role.ordinary == nil, facts.role.minimized == nil, facts.role.fullscreen == nil,
                  newcomers.updateValue(facts.second, forKey: facts.number) == nil else { return nil }
        }
        guard census.second.acceptedWindows - census.first.acceptedWindows == newcomers.count else { return nil }
        return .init(catalog: candidate.catalog, identities: candidate.identities, rows: candidate.rows, newcomers: newcomers)
    }

    /// One new directory before the first enrollment only. The failed directory
    /// supplies negative/context evidence; none of its rows is repaired or bound.
    static func initialOpeningDirectory(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                        session: UUID, topology: String, authorized: Set<NativeSpaceWindow>,
                                        state: @MainActor () -> InitialReadState, current: @MainActor () -> Bool,
                                        read: @MainActor () async -> DesktopSnapshot?,
                                        clock: @MainActor () -> (date: Date, uptime: Double) = { (.now, ProcessInfo.processInfo.systemUptime) },
                                        retrying: @MainActor () -> Void = {}) async throws -> DesktopSnapshot {
        guard let candidate = initialOpeningCandidate(first, display: display, scope: scope, session: session,
            topology: topology, authorized: authorized, state: state(), clock: clock) else { return first }
        return try await readInitialDirectoryReplacement(first, candidate: candidate, display: display,
            session: session, topology: topology, authorized: authorized,
            current: { state().allowsRetry && current() }, read: read, clock: clock, retrying: retrying)
    }

    /// Shared stateless comparison after a caller has established its own read
    /// opportunity. It neither creates a Witness nor authorizes a window write.
    static func readInitialDirectoryReplacement(_ first: DesktopSnapshot, candidate: InitialOpeningCandidate,
                                               display: String, session: UUID, topology: String,
                                               authorized: Set<NativeSpaceWindow>, current: @MainActor () -> Bool,
                                               read: @MainActor () async -> DesktopSnapshot?,
                                               clock: @MainActor () -> (date: Date, uptime: Double) = { (.now, ProcessInfo.processInfo.systemUptime) },
                                               retrying: @MainActor () -> Void = {}) async throws -> DesktopSnapshot {
        let opening = candidate.catalog, before = candidate.identities, oldRows = candidate.rows
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        retrying()
        let boundary = clock()
        guard let fresh = await read(), !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        let finished = clock()
        guard fresh.sessionID == session, fresh.revision > first.revision,
              fresh.topologyFingerprint == topology, fresh.displays == first.displays, fresh.scopes == first.scopes,
              fresh.separateSpaces == first.separateSpaces, fresh.native?.stageManagerEnabled == false,
              let native = fresh.native, native.catalogComplete == true, native.catalogIssues?.isEmpty != false,
              fresh.sampledFrom > boundary.date, native.beganUptime > boundary.uptime,
              let closing = NativeSpaceCatalog(fresh, displayID: display, now: finished.date, uptime: finished.uptime),
              closing.current == opening.current else { throw StageSwitchError.incomplete }
        let after = directoryIdentities(fresh)
        let newRows = Dictionary(uniqueKeysWithValues: fresh.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        guard after.count == fresh.windows.count,
              before.allSatisfy({ number, key in after[number].map { $0 == key } != false }),
              authorized.allSatisfy({ key in
                  after[key.number] == key && newRows[key.number]?.displayID == oldRows[key.number]?.displayID &&
                      newRows[key.number]?.membership == oldRows[key.number]?.membership &&
                      newRows[key.number]?.metadata?.globalFrame == oldRows[key.number]?.metadata?.globalFrame
              }), candidate.newcomers.allSatisfy({ number, facts in
                  guard let row = newRows[number] else { return true }
                  guard let birth = facts.birth else { return false }
                  return after[number] == NativeSpaceWindow(pid: facts.pid, birth: birth, number: number) &&
                      row.metadata?.globalFrame == facts.frame
              }) else { throw StageSwitchError.ownership }
        return fresh
    }

    struct HeldOpeningCandidate {
        let catalog: NativeSpaceCatalog
        let identities: [UInt32: NativeSpaceWindow]
        let rows: [UInt32: WindowObservation]
        let newcomers: [UInt32: CatalogIssueWindowFacts.Sample]
    }

    private static func heldRowsMatch(_ snapshot: DesktopSnapshot, display: String, home: String,
                                     expected: [NativeSpaceWindow: StageWindowState]) -> Bool {
        let rows = Dictionary(uniqueKeysWithValues: snapshot.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        for (key, state) in expected {
            guard state.window == key, state.frame.geometry.isValid,
                  state.visibility == .visible || state.visibility == .minimized || state.visibility == .stageSpace else { return false }
            guard let row = rows[key.number] else {
                if state.visibility == .visible { return false }
                continue // A retained hidden/minimized original is checked physically below.
            }
            guard let identity = DesktopWindowKey(row), identity.pid == key.pid, identity.birth == key.birth,
                  let meta = row.metadata, row.displayID == display, meta.globalFrame == state.frame,
                  meta.overviewOrdinaryRole != false, meta.fullScreen != true else { return false }
            let record = state.visibility == .stageSpace ? state.hiddenSpaceID.map { String($0) } : home
            guard let record, row.membership == .known(recordIDs: [record]) else { return false }
            if state.visibility == .visible && (meta.minimized == true || meta.isOnscreen == false || meta.onActiveDesktop == false) { return false }
            if state.visibility == .minimized && meta.minimized == false { return false }
            if state.visibility == .stageSpace && (meta.isOnscreen == true || meta.onActiveDesktop == true) { return false }
        }
        return true
    }

    /// Only an already retained owner's no-write held-card preparation can use
    /// this candidate. These failure facts allow one fresh read, never a row,
    /// lifetime, membership or write authority from the incomplete directory.
    static func heldOpeningCandidate(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                     session: UUID, topology: String, nativeID: UInt64, retained: Set<NativeSpaceWindow>,
                                     authorized: Set<NativeSpaceWindow>, expected: [NativeSpaceWindow: StageWindowState],
                                     clock: @MainActor () -> (date: Date, uptime: Double)) -> HeldOpeningCandidate? {
        let checked = clock()
        guard !retained.isEmpty, retained.count <= 64, Set(expected.keys) == retained,
              !authorized.isEmpty, authorized.isSubset(of: retained),
              Set(retained.map(\.number)).count == retained.count,
              first.sessionID == session, first.topologyFingerprint == topology,
              UUID(uuidString: display) == scope.display, first.native?.stageManagerEnabled == false,
              first.native?.catalogComplete == false,
              let catalog = NativeSpaceCatalog(first, displayID: display, now: checked.date, uptime: checked.uptime),
              nativeID > 0, catalog.current.id == String(nativeID), catalog.current.ordinaryUUID == scope.nativeSpace,
              let issues = first.native?.catalogIssues, issues.count < 32,
              issues.filter({ $0 == "windowRosterChanged" }).count == 1,
              heldRowsMatch(first, display: display, home: catalog.current.id, expected: expected) else { return nil }
        // Preserve the original roster's explicit membership/identity refusals
        // even if an unbound row later disappears. This callback performs no AX read.
        guard (try? ordinaryRoster(first.windows, on: display, current: catalog.current.id, role: { _ in false })) != nil else { return nil }
        let details = first.native?.catalogIssueWindows ?? []
        let extraIssues = issues.enumerated().filter { $0.element != "windowRosterChanged" }
        guard details.count == extraIssues.count, details.count <= CatalogIssueWindowFacts.limit,
              Set(details.map(\.issueIndex)).count == details.count else { return nil }
        let retainedNumbers = Set(retained.union(authorized).map(\.number))
        var newcomers = [UInt32: CatalogIssueWindowFacts.Sample]()
        for (index, issue) in extraIssues {
            guard let facts = details.first(where: { $0.issueIndex == index }), facts.first == nil,
                  !retainedNumbers.contains(facts.number), let birth = facts.second.birth, birth > 0,
                  facts.second.pid > 1, facts.second.frameValid, let frame = facts.second.frame,
                  min(frame.width, frame.height) > 1,
                  issue == "windowIdentityOrBounds:pid=\(facts.second.pid),window=\(facts.number)",
                  facts.left.state == .unavailable, facts.right.state == .unavailable,
                  !facts.left.truncated, !facts.right.truncated,
                  facts.role.firstPID == nil, facts.role.source == .notRequested,
                  !facts.role.ownerRead, !facts.role.windowRead,
                  facts.role.everyNumberKnown == nil, facts.role.allRolesRead == nil,
                  facts.role.ordinary == nil, facts.role.minimized == nil, facts.role.fullscreen == nil,
                  newcomers.updateValue(facts.second, forKey: facts.number) == nil else { return nil }
        }
        let identities = directoryIdentities(first)
        guard identities.count == first.windows.count else { return nil }
        let rows = Dictionary(uniqueKeysWithValues: first.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        guard Set(rows.keys).isDisjoint(with: newcomers.keys), first.windows.allSatisfy({ row in
            guard row.displayID == display, row.metadata?.overviewOrdinaryRole == true,
                  case .known(let records) = row.membership, records.contains(catalog.current.id),
                  let number = row.metadata?.number else { return true }
            return identities[number].map(retained.contains) == true
        }) else { return nil }
        return .init(catalog: catalog, identities: identities, rows: rows, newcomers: newcomers)
    }

    /// At most one additional whole directory request. Its existing IPC bound
    /// and native freshness checks are not an overall deadline for preparation.
    static func heldOpeningDirectory(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                     session: UUID, topology: String, nativeID: UInt64, retained: Set<NativeSpaceWindow>,
                                     authorized: Set<NativeSpaceWindow>, expected: [NativeSpaceWindow: StageWindowState],
                                     current: @MainActor () -> Bool, read: @MainActor () async -> DesktopSnapshot?,
                                     clock: @MainActor () -> (date: Date, uptime: Double) = { (.now, ProcessInfo.processInfo.systemUptime) },
                                     retrying: @MainActor () -> Void = {}) async throws -> DesktopSnapshot {
        guard let candidate = heldOpeningCandidate(first, display: display, scope: scope, session: session,
            topology: topology, nativeID: nativeID, retained: retained, authorized: authorized, expected: expected, clock: clock) else { return first }
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        retrying()
        let boundary = clock()
        guard let fresh = await read(), !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        let finished = clock()
        guard fresh.sessionID == session, fresh.revision > first.revision,
              fresh.topologyFingerprint == topology, fresh.displays == first.displays, fresh.scopes == first.scopes,
              fresh.separateSpaces == first.separateSpaces, fresh.native?.stageManagerEnabled == false,
              let native = fresh.native, native.catalogComplete == true, native.catalogIssues?.isEmpty != false,
              fresh.sampledFrom > boundary.date, native.beganUptime > boundary.uptime,
              let closing = NativeSpaceCatalog(fresh, displayID: display, now: finished.date, uptime: finished.uptime),
              closing.current == candidate.catalog.current,
              heldRowsMatch(fresh, display: display, home: closing.current.id, expected: expected) else { throw StageSwitchError.incomplete }
        let after = directoryIdentities(fresh)
        let rows = Dictionary(uniqueKeysWithValues: fresh.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        guard after.count == fresh.windows.count,
              candidate.identities.allSatisfy({ number, key in
                  guard let row = rows[number] else { return true }
                  return after[number] == key && row.displayID == candidate.rows[number]?.displayID &&
                      row.membership == candidate.rows[number]?.membership &&
                      row.metadata?.globalFrame == candidate.rows[number]?.metadata?.globalFrame
              }), candidate.newcomers.allSatisfy({ number, facts in
                  guard let row = rows[number] else { return true }
                  guard let birth = facts.birth else { return false }
                  return after[number] == NativeSpaceWindow(pid: facts.pid, birth: birth, number: number) &&
                      row.metadata?.globalFrame == facts.frame
              }) else { throw StageSwitchError.ownership }
        return fresh // The original role, retained AX, closing roster and coordinator checks still follow.
    }

    /// The second CG census must contain only additions. Every addition has a
    /// complete only-second detail; the count delta excludes a concurrent removal.
    static func idleOpeningCandidate(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                     session: UUID, topology: String, nativeID: UInt64, retained: Set<NativeSpaceWindow>,
                                     authorized: Set<NativeSpaceWindow>, expected: [NativeSpaceWindow: StageWindowState],
                                     clock: @MainActor () -> (date: Date, uptime: Double)) -> HeldOpeningCandidate? {
        guard let candidate = heldOpeningCandidate(first, display: display, scope: scope, session: session,
            topology: topology, nativeID: nativeID, retained: retained, authorized: authorized, expected: expected, clock: clock),
              !candidate.newcomers.isEmpty, let census = first.native?.catalogCensus,
              census.second.acceptedWindows - census.first.acceptedWindows == candidate.newcomers.count else { return nil }
        return candidate
    }

    static func idleOpeningDirectoryMatches(_ first: DesktopSnapshot, _ fresh: DesktopSnapshot,
                                           display: String, scope: StageGroupScope, session: UUID, topology: String,
                                           nativeID: UInt64, retained: Set<NativeSpaceWindow>, authorized: Set<NativeSpaceWindow>,
                                           expected: [NativeSpaceWindow: StageWindowState],
                                           clock: @MainActor () -> (date: Date, uptime: Double)) -> Bool {
        guard let candidate = idleOpeningCandidate(first, display: display, scope: scope, session: session,
            topology: topology, nativeID: nativeID, retained: retained, authorized: authorized, expected: expected, clock: clock)
        else { return false }
        let checked = clock()
        guard fresh.sessionID == session, fresh.revision > first.revision,
              fresh.topologyFingerprint == topology, fresh.displays == first.displays, fresh.scopes == first.scopes,
              fresh.separateSpaces == first.separateSpaces, fresh.native?.stageManagerEnabled == false,
              fresh.native?.catalogComplete == true, fresh.native?.catalogIssues?.isEmpty != false,
              let catalog = NativeSpaceCatalog(fresh, displayID: display, now: checked.date, uptime: checked.uptime),
              catalog.current == candidate.catalog.current,
              heldRowsMatch(fresh, display: display, home: catalog.current.id, expected: expected) else { return false }
        let after = directoryIdentities(fresh)
        guard after.count == fresh.windows.count else { return false }
        let rows = Dictionary(uniqueKeysWithValues: fresh.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        return candidate.identities.allSatisfy({ number, key in
            guard let row = rows[number] else { return true }
            return after[number] == key && row.displayID == candidate.rows[number]?.displayID &&
                row.membership == candidate.rows[number]?.membership && row.metadata?.globalFrame == candidate.rows[number]?.metadata?.globalFrame
        }) && candidate.newcomers.allSatisfy({ number, facts in
            guard let row = rows[number] else { return true }
            guard let birth = facts.birth else { return false }
            return after[number] == NativeSpaceWindow(pid: facts.pid, birth: birth, number: number) &&
                row.metadata?.globalFrame == facts.frame
        })
    }

    func idleObserverReadContext(owner: StageEngineOwner, current: @escaping @MainActor () -> Bool,
                                 sameOwner: @escaping @MainActor () -> Bool,
                                 successor: @escaping @MainActor () -> Bool,
                                 healthyOwner: @escaping @MainActor () -> Bool,
                                 settled: @escaping @MainActor (StageWindowSample) -> Bool,
                                 revoke: @escaping @MainActor () -> Bool) -> CurrentDesktopWindows.IdleObserverReadContext? {
        guard self.owner == .spaces, owner.backend == .spaces, let sample = lastSample, let original = lastSnapshot,
              let home, let native = sample.nativeID, home.record == String(native), home.uuid == scope.nativeSpace,
              sample.scope == scope, sample.generation == owner.generation, sample.sequence == sequence,
              sample.windows == lastStates, !bindings.isEmpty, Set(sample.windows.keys) == Set(bindings.keys),
              bindings.allSatisfy({ sample.windows[$0.key]?.lifetime == $0.value.lifetime }) else { return nil }
        let originalBindings = bindings, originalClaims = claims, originalLeases = Set(leases.keys)
        let originalAppearances = lastAppearances
        func sameContext() -> Bool {
            !Task.isCancelled && self.owner == .spaces && self.home == home && self.sequence == sample.sequence &&
                self.lastSample?.sequence == sample.sequence && self.lastSnapshot?.revision == original.revision &&
                self.lastStates == sample.windows && self.bindings == originalBindings && self.claims == originalClaims &&
                Set(self.leases.keys) == originalLeases && self.lastAppearances == originalAppearances &&
                self.metadataScopes.isEmpty && self.releaseInput == nil && self.pendingDeparture == nil &&
                current() && settled(sample) && self.permits(owner, restoring: false)
        }
        func candidate(_ failed: DesktopSnapshot) -> Bool {
            sameContext() && failed.displays == original.displays && failed.scopes == original.scopes &&
                failed.separateSpaces == original.separateSpaces &&
                Self.idleOpeningCandidate(failed, display: self.display, scope: self.scope, session: self.session,
                    topology: self.topology, nativeID: native, retained: Set(originalBindings.keys),
                    authorized: Set(self.authorizedLifetimes.keys), expected: sample.windows,
                    clock: { (.now, ProcessInfo.processInfo.systemUptime) }) != nil
        }
        func superseded() -> Bool {
            guard healthyOwner(), self.owner == .spaces, owner.generation == self.generation else { return false }
            // A completed newer whole proof or a genuinely reserved new read
            // consumes the old observer's slot without relinquishing windows.
            return successor() || self.sequence > sample.sequence || self.metadataScopes.contains { metadata, heldOwner in
                heldOwner == owner && self.feed?.hasMetadataReadReservation(metadata) == true
            }
        }
        return .init(current: sameContext, sameOwner: sameOwner, superseded: superseded, eligible: candidate, accepts: { failed, fresh in
            candidate(failed) && Self.idleOpeningDirectoryMatches(failed, fresh, display: self.display, scope: self.scope,
                session: self.session, topology: self.topology, nativeID: native, retained: Set(originalBindings.keys),
                authorized: Set(self.authorizedLifetimes.keys), expected: sample.windows,
                clock: { (.now, ProcessInfo.processInfo.systemUptime) }) && sameContext()
        }, revoke: revoke)
    }

    struct CoordinatedOpeningCandidate {
        let catalog: NativeSpaceCatalog
        let identities: [UInt32: NativeSpaceWindow]
        let rows: [UInt32: WindowObservation]
        let extra: NativeSpaceWindow, frame: SurfaceRect
    }

    /// The exact failed read positively classified one unowned surface, but did
    /// not prove its membership. These facts permit only a new whole directory.
    static func coordinatedOpeningCandidate(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                            session: UUID, topology: String, nativeID: UInt64,
                                            retained: Set<NativeSpaceWindow>, authorized: Set<NativeSpaceWindow>,
                                            expected: [NativeSpaceWindow: StageWindowState],
                                            clock: @MainActor () -> (date: Date, uptime: Double)) -> CoordinatedOpeningCandidate? {
        let checked = clock()
        guard !retained.isEmpty, Set(expected.keys) == retained, !authorized.isEmpty,
              authorized.isSubset(of: retained), Set(retained.map(\.number)).count == retained.count,
              first.sessionID == session, first.topologyFingerprint == topology,
              UUID(uuidString: display) == scope.display, first.native?.stageManagerEnabled == false,
              first.native?.catalogComplete == false,
              let catalog = NativeSpaceCatalog(first, displayID: display, now: checked.date, uptime: checked.uptime),
              nativeID > 0, catalog.current.id == String(nativeID), catalog.current.ordinaryUUID == scope.nativeSpace,
              let issues = first.native?.catalogIssues, issues.count == 1,
              let details = first.native?.catalogIssueWindows, details.count == 1, let facts = details.first,
              facts.issueIndex == 0, facts.number > 0,
              !retained.union(authorized).contains(where: { $0.number == facts.number }),
              let before = facts.first, before.pid > 1, let birth = before.birth, birth > 0,
              facts.second.pid == before.pid, facts.second.birth == birth,
              before.frameValid, facts.second.frameValid, let frame = before.frame,
              min(frame.width, frame.height) > 1, facts.second.frame == frame,
              issues[0] == "membershipChanged:pid=\(before.pid),window=\(facts.number)",
              facts.left.state == .known, !facts.left.truncated, facts.left.recordCount == 1,
              facts.left.recordIDs == [catalog.current.id], facts.right.state == .unknown,
              !facts.right.truncated, facts.right.recordCount == 0, facts.right.recordIDs.isEmpty,
              facts.role.firstPID == before.pid, facts.role.source == .current,
              facts.role.ownerRead, facts.role.windowRead, facts.role.everyNumberKnown == true,
              facts.role.allRolesRead == true, facts.role.ordinary == false,
              facts.role.minimized == false, facts.role.fullscreen == false,
              let census = first.native?.catalogCensus,
              census.first.acceptedWindows == census.second.acceptedWindows,
              census.second.acceptedWindows > first.windows.count else { return nil }
        guard Set(first.windows.compactMap { $0.metadata?.number }).count == first.windows.count else { return nil }
        let identities = directoryIdentities(first)
        guard identities.count == first.windows.count, identities[facts.number] == nil,
              heldRowsMatch(first, display: display, home: catalog.current.id, expected: expected),
              (try? ordinaryRoster(first.windows, on: display, current: catalog.current.id, role: { _ in false })) != nil
        else { return nil }
        let rows = Dictionary(uniqueKeysWithValues: first.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        guard first.windows.allSatisfy({ row in
            guard row.displayID == display, row.metadata?.overviewOrdinaryRole == true,
                  case .known(let records) = row.membership, records.contains(catalog.current.id),
                  let number = row.metadata?.number else { return true }
            return identities[number].map(retained.contains) == true
        }) else { return nil }
        return .init(catalog: catalog, identities: identities, rows: rows,
                     extra: .init(pid: before.pid, birth: birth, number: facts.number), frame: frame)
    }

    /// Only the coordinator's still-unappended primitive can request this one
    /// replacement opening. Closing and post-command confirmations never use it.
    static func coordinatedOpeningDirectory(_ first: DesktopSnapshot, display: String, scope: StageGroupScope,
                                            session: UUID, topology: String, nativeID: UInt64,
                                            retained: Set<NativeSpaceWindow>, authorized: Set<NativeSpaceWindow>,
                                            expected: [NativeSpaceWindow: StageWindowState],
                                            current: @MainActor () -> Bool, read: @MainActor () async -> DesktopSnapshot?,
                                            clock: @MainActor () -> (date: Date, uptime: Double) = { (.now, ProcessInfo.processInfo.systemUptime) },
                                            retrying: @MainActor () -> Void = {}) async throws -> DesktopSnapshot {
        guard let candidate = coordinatedOpeningCandidate(first, display: display, scope: scope, session: session,
            topology: topology, nativeID: nativeID, retained: retained, authorized: authorized, expected: expected, clock: clock)
        else { return first }
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        retrying()
        let boundary = clock()
        guard let fresh = await read(), !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        let finished = clock()
        guard fresh.sessionID == session, fresh.revision > first.revision,
              fresh.topologyFingerprint == topology, fresh.displays == first.displays, fresh.scopes == first.scopes,
              fresh.separateSpaces == first.separateSpaces, fresh.native?.stageManagerEnabled == false,
              let native = fresh.native, native.catalogComplete == true, native.catalogIssues?.isEmpty != false,
              fresh.sampledFrom > boundary.date, native.beganUptime > boundary.uptime,
              let closing = NativeSpaceCatalog(fresh, displayID: display, now: finished.date, uptime: finished.uptime),
              closing.current == candidate.catalog.current else { throw StageSwitchError.incomplete }
        guard Set(fresh.windows.compactMap { $0.metadata?.number }).count == fresh.windows.count else { throw StageSwitchError.ownership }
        let after = directoryIdentities(fresh)
        guard after.count == fresh.windows.count,
              heldRowsMatch(fresh, display: display, home: closing.current.id, expected: expected) else { throw StageSwitchError.ownership }
        let rows = Dictionary(uniqueKeysWithValues: fresh.windows.compactMap { w in w.metadata.map { ($0.number, w) } })
        guard candidate.identities.allSatisfy({ number, key in
            guard let row = rows[number] else { return true }
            return after[number] == key && row.displayID == candidate.rows[number]?.displayID &&
                row.membership == candidate.rows[number]?.membership && row.metadata?.globalFrame == candidate.rows[number]?.metadata?.globalFrame
        }) else { throw StageSwitchError.ownership }
        if let row = rows[candidate.extra.number] {
            guard after[candidate.extra.number] == candidate.extra, row.displayID == display,
                  row.metadata?.globalFrame == candidate.frame, row.membership == .known(recordIDs: [closing.current.id]),
                  row.metadata?.overviewOrdinaryRole == false, row.metadata?.minimized == false, row.metadata?.fullScreen == false
            else { throw StageSwitchError.ownership }
        }
        return fresh // Every ordinary roster, physical/focus and closing check still follows.
    }

    private func roster(_ snapshot: DesktopSnapshot, access: StageHostAccess,
                        rejected: (([String: Any]) -> Void)? = nil,
                        metrics: (([String: Any]) -> Void)? = nil,
                        transitionTopology: String? = nil,
                        candidate: NativeSpaceWindow? = nil, boundWindows: Set<NativeSpaceWindow>? = nil,
                        classifyingAtInitialBinding: Bool = false,
                        current: @MainActor () -> Bool) async throws -> (NativeSpaceCatalog,Set<NativeSpaceWindow>) {
        var candidateCount = 0, retainedCount = 0, roleReadCount = 0, candidateEnumerationCompleted = false
        var roleReadTotalMS: Double = 0, roleReadMaxMS: Double = 0
        defer {
            metrics?(["candidateCount": candidateCount, "candidateEnumerationCompleted": candidateEnumerationCompleted,
                      "retainedCount": retainedCount, "roleReadCount": roleReadCount,
                      "roleReadTotalMS": roleReadTotalMS, "roleReadMaxMS": roleReadMaxMS,
                      "roleTimingIncludesTaskQueueAndActorResume": true, "nestedInPhaseDurations": true])
        }
        guard let catalog = Self.homeCatalog(snapshot, display: display, space: scope.nativeSpace, session: session,
            topology: transitionTopology ?? topology, boundWindows: boundWindows, rejected: rejected)
        else { throw StageSwitchError.incomplete }
        let originalBindings = bindings, originalClaims = claims, originalHome = home, originalOwner = owner
        let candidates = try Self.scopedRoster(snapshot.windows, on: display, current: catalog.current.id,
            authorized: Set(authorizedLifetimes.keys), retained: Set(originalBindings.keys),
            claimed: Set(originalClaims.keys), candidate: candidate, rejected: rejected) { _ in true }
        candidateCount = candidates.count; candidateEnumerationCompleted = true
        var keys = Set<NativeSpaceWindow>()
        for key in candidates {
            guard !Task.isCancelled, current(), bindings == originalBindings, claims == originalClaims,
                  home == originalHome, owner == originalOwner else { throw StageSwitchError.interrupted }
            // An already retained standard window can be unlisted after our same-desktop action.
            // Its original AX object and current physical state are still verified in the binding loop.
            if bindings[key] != nil { retainedCount += 1; keys.insert(key); continue }
            // The empty-owner opening binds these exact authorized originals
            // immediately below. That binding performs the same fresh role and
            // identity checks once; this is not yet a published ordinary roster.
            if classifyingAtInitialBinding, originalOwner == nil, originalBindings.isEmpty,
               authorizedLifetimes[key] != nil { keys.insert(key); continue }
            let ordinary: Bool
            do {
                let began = metrics == nil ? 0 : ProcessInfo.processInfo.systemUptime
                roleReadCount += 1
                defer {
                    if metrics != nil {
                        let elapsed = (ProcessInfo.processInfo.systemUptime - began) * 1000
                        roleReadTotalMS += elapsed; roleReadMaxMS = max(roleReadMaxMS, elapsed)
                    }
                }
                ordinary = try await Task.detached(priority: .userInitiated) { try access.role(of: key) }.value
            } catch {
                if let rejected {
                    rejected(Self.rosterRoleRejection(error, key: key, snapshot: snapshot,
                        display: display, current: catalog.current.id,
                        retained: originalBindings[key] != nil, authorized: authorizedLifetimes[key] != nil))
                }
                throw error
            }
            guard !Task.isCancelled, current(), bindings == originalBindings, claims == originalClaims,
                  home == originalHome, owner == originalOwner else { throw StageSwitchError.interrupted }
            if ordinary { keys.insert(key) }
        }
        return (catalog,keys)
    }

    /// The complete Space catalogue remains unchanged. Only original authority
    /// and an explicitly observed arrival enter the AX roster or gain bindings;
    /// an unrelated application's unreadable role/signature grants no authority
    /// and must not prevent a user from switching other verified windows.
    static func scopedRoster(_ windows: [WindowObservation], on display: String, current: String,
                             authorized: Set<NativeSpaceWindow>, retained: Set<NativeSpaceWindow>,
                             claimed: Set<NativeSpaceWindow>, candidate: NativeSpaceWindow? = nil,
                             rejected: (([String: Any]) -> Void)? = nil,
                             role: (NativeSpaceWindow) throws -> Bool) throws -> Set<NativeSpaceWindow> {
        var required = authorized.union(retained).union(claimed)
        if let candidate { required.insert(candidate) }
        guard Set(required.map(\.number)).count == required.count else { throw StageSwitchError.ownership }
        let byNumber = Dictionary(uniqueKeysWithValues: required.map { ($0.number, $0) })
        var relevant = [WindowObservation](), seen = Set<UInt32>()
        for row in windows {
            guard let number = row.metadata?.number, let original = byNumber[number] else { continue }
            // A reused or duplicated original number is a failed identity read,
            // never an opaque bystander that can be silently omitted.
            guard seen.insert(number).inserted, let key = DesktopWindowKey(row),
                  original == NativeSpaceWindow(pid: key.pid, birth: key.birth, number: key.number)
            else { throw StageSwitchError.ownership }
            relevant.append(row)
        }
        return try ordinaryRoster(relevant, on: display, current: current, rejected: rejected, role: role)
    }

    /// The caller validates the complete home catalogue first. Only an extra, unowned
    /// surface may reuse its exact role row; retained and authorized windows still need
    /// their existing Host checks. Missing or duplicate AX numbers produce false with
    /// no attributes, so bare false cannot exclude a candidate.
    static func excludesExplicitNonordinaryCandidate(_ key: NativeSpaceWindow, in snapshot: DesktopSnapshot,
                                                     display: String, current: String, retained: Bool, authorized: Bool) -> Bool {
        guard !retained, !authorized, snapshot.native?.catalogComplete == true else { return false }
        let numbered = snapshot.windows.filter { $0.metadata?.number == key.number }
        guard numbered.count == 1, let row = numbered.first, let identity = DesktopWindowKey(row),
              identity.pid == key.pid, identity.birth == key.birth, identity.number == key.number,
              row.displayID == display, row.membership == .known(recordIDs: [current]),
              let metadata = row.metadata, metadata.overviewOrdinaryRole == false else { return false }
        // Keep the same positive other-role distinction as BoundSidebarPair.observe.
        return metadata.minimized != nil || metadata.fullScreen != nil
    }

    /// Diagnostics from the original candidate read only. A failed AX role read
    /// remains an error; these rows never establish a role, departure or write permit.
    private static func rosterRoleRejection(_ error: Error, key: NativeSpaceWindow, snapshot: DesktopSnapshot,
                                            display: String, current: String, retained: Bool, authorized: Bool) -> [String: Any] {
        let code: String
        if let failure = error as? StageSwitchError {
            switch failure {
            case .busy: code = "busy"
            case .unavailable: code = "unavailable"
            case .interrupted: code = "interrupted"
            case .workAreaObstructed: code = "workAreaObstructed"
            case .incomplete: code = "incomplete"
            case .ownership: code = "ownership"
            case .recoveryRequired: code = "recoveryRequired"
            case .superseded: code = "superseded"
            case .minimizationFocusHandoffRequired: code = "minimizationFocusHandoffRequired"
            }
        } else { code = error is CancellationError ? "cancelled" : "other" }
        func frame(_ rect: SurfaceRect?) -> [String: Any] {
            guard let rect else { return ["present": false] }
            guard [rect.x, rect.y, rect.width, rect.height].allSatisfy(\.isFinite) else {
                return ["present": true, "finite": false]
            }
            return ["present": true, "finite": true, "x": rect.x, "y": rect.y,
                    "width": rect.width, "height": rect.height]
        }
        func known(_ value: Bool?) -> Any { value.map { $0 as Any } ?? NSNull() }
        let numbered = snapshot.windows.filter { $0.metadata?.number == key.number }
        let exact = numbered.filter { $0.metadata?.pid == key.pid && $0.metadata?.launchMicroseconds == key.birth }
        let rows = exact.prefix(4).map { row -> [String: Any] in
            var facts: [String: Any] = ["display": String(row.displayID.prefix(80)),
                "displayTruncated": row.displayID.count > 80, "identityConfidence": row.confidence.rawValue,
                "bounds": frame(row.bounds)]
            switch row.membership {
            case .unknown: facts["membership"] = "unknown"
            case .known(let records):
                facts["membership"] = "known"
                facts["membershipCount"] = records.count
                facts["membershipRecords"] = records.prefix(8).map { String($0.prefix(80)) }
                facts["membershipRecordsTruncated"] = records.count > 8 || records.contains { $0.count > 80 }
            }
            if let metadata = row.metadata {
                facts["pid"] = metadata.pid
                facts["birth"] = metadata.launchMicroseconds.map { $0 as Any } ?? NSNull()
                facts["window"] = metadata.number; facts["frontToBack"] = metadata.frontToBack
                facts["globalFrame"] = frame(metadata.globalFrame); facts["axFrame"] = frame(metadata.axFrame)
                facts["catalogLogicalFrame"] = frame(metadata.catalogLogicalFrame)
                facts["overviewOrdinaryRole"] = known(metadata.overviewOrdinaryRole)
                facts["overviewIsPresented"] = known(metadata.overviewIsPresented)
                facts["hasCatalogGeometry"] = known(metadata.hasCatalogGeometry)
                facts["minimized"] = known(metadata.minimized); facts["fullScreen"] = known(metadata.fullScreen)
                facts["isOnscreen"] = known(metadata.isOnscreen); facts["onActiveDesktop"] = known(metadata.onActiveDesktop)
                facts["axStandardWindowNumber"] = metadata.axStandardWindowNumber.map { $0 as Any } ?? NSNull()
            }
            return facts
        }
        return ["stage": "ordinary-roster", "reason": "role-read-error", "errorCode": code,
            "errorType": String(String(reflecting: type(of: error)).prefix(160)),
            "pid": key.pid, "birth": key.birth, "window": key.number, "revision": snapshot.revision,
            "display": String(display.prefix(80)), "currentRecord": String(current.prefix(80)),
            "retained": retained, "authorized": authorized,
            "sameNumberRowCount": numbered.count, "exactIdentityRowCount": exact.count,
            "rows": rows, "rowsTruncated": exact.count > 4]
    }

    static func ordinaryRoster(_ windows: [WindowObservation], on display: String, current: String,
                              rejected: (([String: Any]) -> Void)? = nil,
                              role: (NativeSpaceWindow) throws -> Bool) throws -> Set<NativeSpaceWindow> {
        func incomplete(_ reason: String, _ window: WindowObservation) -> StageSwitchError {
            if let rejected {
                var facts: [String: Any] = ["stage": "ordinary-roster", "reason": reason,
                    "pid": window.metadata?.pid ?? 0, "window": window.metadata?.number ?? 0,
                    "currentRecord": String(current.prefix(80))]
                switch window.membership {
                case .unknown: facts["membership"] = "unknown"
                case .known(let records):
                    facts["membership"] = "known"
                    facts["membershipCount"] = records.count
                    facts["membershipRecords"] = records.prefix(8).map { String($0.prefix(80)) }
                    facts["membershipRecordsTruncated"] = records.count > 8 || records.contains { $0.count > 80 }
                }
                rejected(facts)
            }
            return .incomplete
        }
        var candidates = Set<NativeSpaceWindow>(), keys = Set<NativeSpaceWindow>()
        for w in windows where w.displayID == display {
            guard case .known(let records) = w.membership else { throw incomplete("unknown-membership", w) }
            guard records.contains(current) else { continue }
            guard records == [current] else { throw incomplete("nonexclusive-current-membership", w) }
            guard let k = DesktopWindowKey(w) else { throw incomplete("window-identity", w) }
            let key = NativeSpaceWindow(pid: k.pid, birth: k.birth, number: k.number)
            guard candidates.insert(key).inserted else { throw incomplete("duplicate-window", w) }
            guard candidates.count <= 64 else { throw incomplete("window-count", w) }
            if try role(key) { keys.insert(key) }
        }
        return keys
    }

    /// Bounded metadata from the exact rejected read, never a later feed snapshot
    /// or a second native query. Failed-item CG geometry is diagnostic only;
    /// window titles, paths and contents are omitted.
    private static func rosterSnapshotFacts(_ snapshot: DesktopSnapshot, display: String) -> [String: Any] {
        let scopes = snapshot.scopes.filter { $0.displayID == display }
        var facts: [String: Any] = ["session": snapshot.sessionID.uuidString, "revision": snapshot.revision,
            "sampledFrom": snapshot.sampledFrom.timeIntervalSince1970, "sampledTo": snapshot.sampledTo.timeIntervalSince1970,
            "freshness": snapshot.freshness.rawValue, "topologyConsistent": snapshot.topologyConsistent,
            "separateSpaces": snapshot.separateSpaces.map { $0 ? "true" : "false" } ?? "unavailable",
            "displayCount": snapshot.displays.count, "displayPresent": snapshot.displays.contains { $0.id == display },
            "scopeCount": snapshot.scopes.count, "matchingScopeCount": scopes.count, "windowCount": snapshot.windows.count,
            "scopeFactsTruncated": scopes.count > 4 || scopes.contains { $0.records.count > 16 }]
        facts["scopes"] = scopes.prefix(4).map { scope -> [String: Any] in
            ["recordCount": scope.records.count, "records": scope.records.prefix(16).map { record -> [String: Any] in
                ["id": String(record.id.prefix(80)), "current": record.isCurrent,
                 "ordinaryUUID": record.ordinaryUUID?.uuidString ?? "unavailable",
                 "fullscreenUUID": record.fullscreenUUID?.uuidString ?? "unavailable"]
            }]
        }
        if let native = snapshot.native {
            let issues = native.catalogIssues ?? []
            facts["population"] = native.population.rawValue; facts["spaces"] = native.spaces.rawValue
            facts["catalogComplete"] = native.catalogComplete.map { $0 ? "true" : "false" } ?? "unavailable"
            facts["stageManagerEnabled"] = native.stageManagerEnabled.map { $0 ? "true" : "false" } ?? "unavailable"
            facts["windowLimitReached"] = native.windowLimitReached
            facts["nativeBeganUptime"] = native.beganUptime; facts["nativeEndedUptime"] = native.endedUptime
            facts["catalogIssueCount"] = issues.count
            facts["catalogIssues"] = issues.prefix(12).map { String($0.prefix(200)) }
            facts["catalogIssuesTruncated"] = issues.count > 12 || issues.contains { $0.count > 200 }
            if let census = native.catalogCensus,
               let data = try? JSONEncoder().encode(census),
               let counts = try? JSONSerialization.jsonObject(with: data) {
                facts["catalogCensus"] = counts
            }
            if let samples = native.catalogIssueWindows,
               let data = try? JSONEncoder().encode(Array(samples.prefix(CatalogIssueWindowFacts.limit))),
               let rows = try? JSONSerialization.jsonObject(with: data) {
                facts["catalogIssueWindows"] = rows
            }
        }
        return facts
    }

    /// A read-only foreground window can belong to no managed group on this
    /// same desktop. Each original target has already independently read this
    /// exact global AX focus key. Keep it as the real focus, without binding the
    /// bystander or treating an unknown AX role as an ordinary managed window.
    static func confirmsUnmanagedLocalFocus(_ key: NativeSpaceWindow, in scope: StageGroupScope,
                                            first: DesktopSnapshot, last: DesktopSnapshot) -> Bool {
        guard first.sessionID == last.sessionID, first.revision < last.revision,
              first.displays == last.displays, first.scopes == last.scopes,
              first.topologyFingerprint == last.topologyFingerprint else { return false }
        func locate(_ snapshot: DesktopSnapshot) -> SurfaceRect? {
            let matches = snapshot.windows.filter { $0.metadata?.number == key.number }
            guard matches.count == 1, let row = matches.first, let observed = DesktopWindowKey(row),
                  observed.pid == key.pid, observed.birth == key.birth,
                  let metadata = row.metadata, metadata.isOnscreen == true,
                  UUID(uuidString: row.displayID) == scope.display,
                  let catalog = homeCatalog(snapshot, display: row.displayID, space: scope.nativeSpace,
                      session: first.sessionID, topology: first.topologyFingerprint),
                  row.membership == .known(recordIDs: [catalog.current.id]),
                  metadata.globalFrame.geometry.isValid,
                  metadata.globalFrame.width > 0, metadata.globalFrame.height > 0 else { return nil }
            return metadata.globalFrame
        }
        guard let opening = locate(first), let closing = locate(last) else { return false }
        return opening == closing
    }

    /// The work-window catalogue excludes our management window and nonregular
    /// panels. Resolve only their already-observed real focus, never a new member.
    static func unlistedFocus(_ key: NativeSpaceWindow, in scope: StageGroupScope,
        first: DesktopSnapshot, last: DesktopSnapshot, controlled: Set<NativeSpaceWindow>,
        observations: [StageWindowPhysicalObservation],
        measure: (NativeSpaceWindow, [OrdinaryDesktopIdentity]) async throws -> StageUnmanagedFocusObservation) async throws -> StageGroupScope {
        guard !controlled.contains(key), !observations.isEmpty,
              observations.allSatisfy({ $0.focus == key && $0.nativeFocusEndpoint == .window(key) }),
              first.windows.allSatisfy({ $0.metadata?.number != key.number }),
              last.windows.allSatisfy({ $0.metadata?.number != key.number }),
              first.sessionID == last.sessionID, first.revision < last.revision,
              first.displays == last.displays, first.scopes == last.scopes,
              first.topologyFingerprint == last.topologyFingerprint,
              first.separateSpaces == last.separateSpaces,
              first.native?.catalogComplete == true, last.native?.catalogComplete == true,
              first.native?.stageManagerEnabled == false, last.native?.stageManagerEnabled == false
        else { throw StageSwitchError.incomplete }
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        let homes = first.displays.compactMap { display -> OrdinaryDesktopIdentity? in
            guard let opening = NativeSpaceCatalog(first, displayID: display.id, now: now, uptime: uptime),
                  let closing = NativeSpaceCatalog(last, displayID: display.id, now: now, uptime: uptime),
                  opening.current == closing.current, let uuid = opening.current.ordinaryUUID else { return nil }
            return .init(display: display.id, record: opening.current.id, uuid: uuid)
        }
        guard homes.contains(where: { UUID(uuidString: $0.display) == scope.display && $0.uuid == scope.nativeSpace })
        else { throw StageSwitchError.incomplete }
        let observed = try await measure(key, homes)
        guard !Task.isCancelled, observed.window == key, homes.contains(observed.home),
              let display = UUID(uuidString: observed.home.display),
              observed.frame.geometry.isValid, observed.frame.width > 0, observed.frame.height > 0
        else { throw StageSwitchError.incomplete }
        let rect = CGRect(x: observed.frame.x, y: observed.frame.y, width: observed.frame.width, height: observed.frame.height)
        let matchingDisplays = first.displays.filter { UUID(uuidString: $0.id) == display }
        guard matchingDisplays.count == 1, let screen = matchingDisplays.first else { throw StageSwitchError.incomplete }
        let bounds = CGRect(x: screen.frame.x, y: screen.frame.y, width: screen.frame.width, height: screen.frame.height)
        let intersection = bounds.intersection(rect)
        // This surface is only a focus baseline. Its proven home may contain a
        // visible portion of a cross-display or partially off-screen window.
        guard intersection.width > 0, intersection.height > 0 else { throw StageSwitchError.incomplete }
        return .init(display: display, nativeSpace: observed.home.uuid)
    }

    /// A foreground app can be active on a second monitor while this display keeps its work set.
    /// Both inventories must locate the exact key on the same ordinary desktop. The Host also
    /// reads its AX role, keyboard focus, physical frame and bidirectional membership.
    static func foreignFocus(_ key: NativeSpaceWindow, outside scope: StageGroupScope, first: DesktopSnapshot, last: DesktopSnapshot,
                             measure: (NativeSpaceWindow, OrdinaryDesktopIdentity) throws -> StageWindowPhysicalObservation?) throws -> StageGroupScope {
        guard first.sessionID == last.sessionID, first.revision < last.revision, first.displays == last.displays,
              first.topologyFingerprint == last.topologyFingerprint else { throw StageSwitchError.interrupted }
        let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
        func locate(_ snapshot: DesktopSnapshot) throws -> (NativeSpaceCatalog, UUID, SurfaceRect) {
            let matches = snapshot.windows.filter { $0.metadata?.number == key.number }
            guard snapshot.separateSpaces == true, snapshot.native?.stageManagerEnabled == false, snapshot.native?.catalogComplete == true,
                  matches.count == 1, let w = matches.first, let k = DesktopWindowKey(w), k.pid == key.pid, k.birth == key.birth,
                  let m = w.metadata, m.isOnscreen == true, let id = UUID(uuidString: w.displayID), id != scope.display,
                  let catalog = NativeSpaceCatalog(snapshot, displayID: w.displayID, now: now, uptime: uptime),
                  let uuid = catalog.current.ordinaryUUID, w.membership == .known(recordIDs: [catalog.current.id])
            else { throw StageSwitchError.incomplete }
            return (catalog, uuid, m.globalFrame)
        }
        let (opening, uuid, frame) = try locate(first)
        let (closing, lastUUID, lastFrame) = try locate(last)
        let home = OrdinaryDesktopIdentity(display: opening.display.id, record: opening.current.id, uuid: uuid)
        guard opening.display == closing.display, uuid == lastUUID, closing.current == opening.current, frame == lastFrame,
              let display = UUID(uuidString: home.display), let native = UInt64(home.record),
              let physical = try measure(key, home), physical.id.pid == key.pid, physical.id.launch == key.birth,
              physical.id.number == key.number, physical.focus == key, physical.frame == frame,
              try classify(physical, claim: nil, home: native, display: opening.display, displays: first.displays) == .visible
        else { throw StageSwitchError.incomplete }
        return .init(display: display, nativeSpace: uuid)
    }

    func read(_ requested: StageGroupScope, owner: StageEngineOwner) async throws -> StageWindowSample {
        try await read(requested, owner: owner, candidate: nil)
    }

    func read(_ requested: StageGroupScope, owner: StageEngineOwner,
              within metadata: StageMetadataReadScope?) async throws -> StageWindowSample {
        try await read(requested, owner: owner, candidate: nil, within: metadata)
    }

    func read(_ requested: StageGroupScope, owner: StageEngineOwner, within metadata: StageMetadataReadScope?,
              current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        try await read(requested, owner: owner, candidate: nil, within: metadata, current: current)
    }

    private func minimizationProofIsCurrent(_ proof: MinimizationReadProof) -> Bool {
        minimizationProof === proof && !Task.isCancelled && topology == proof.acceptedFingerprint &&
            bindings == proof.bindings && claims == proof.claims && Set(leases.keys) == proof.leases &&
            home == proof.home && self.owner == proof.backend && releaseInput == nil &&
            proof.metadata.map { hasMetadataReadScope($0, owner: proof.owner) } != false &&
            minimizationContextCurrent(proof.intent, proof.owner)
    }

    func readMinimizationTransition(_ requested: StageGroupScope, owner: StageEngineOwner,
                                    intent: StageWindowMinimization, baseline: StageWindowSample,
                                    within metadata: StageMetadataReadScope?) async throws -> StageWindowSample {
        discardDirectoryBoundary()
        guard requested == scope, owner.backend == .spaces, releaseInput == nil,
              minimizationContextCurrent(intent, owner), baseline.scope == scope, baseline.generation == generation,
              let current = minimizationTopology(intent, owner),
              permitsMinimizationTopology(current.displays, separateSpaces: current.separateSpaces,
                  intent: intent, owner: owner) else { throw StageSwitchError.interrupted }
        let proof: MinimizationReadProof
        if let existing = minimizationProof {
            guard existing.intent == intent, existing.owner == owner, existing.metadata == metadata,
                  existing.topology == current, existing.baselineSequence == baseline.sequence,
                  existing.results.count == 1, minimizationProofIsCurrent(existing) else { throw StageSwitchError.interrupted }
            proof = existing
        } else {
            proof = .init(intent: intent, owner: owner, metadata: metadata, topology: current,
                acceptedFingerprint: topology, baselineSequence: baseline.sequence, bindings: bindings, claims: claims,
                leases: Set(leases.keys), home: home, backend: self.owner)
            minimizationProof = proof
        }
        do {
            guard minimizationProofIsCurrent(proof) else { throw StageSwitchError.interrupted }
            return try await read(requested, owner: owner, candidate: nil, within: metadata, transition: proof)
        } catch {
            if minimizationProof === proof { minimizationProof = nil }
            throw error
        }
    }

    func commitMinimizationTransition(_ intent: StageWindowMinimization, owner: StageEngineOwner,
                                      observed: StageWindowSample) throws {
        guard let proof = minimizationProof, proof.intent == intent, proof.owner == owner,
              minimizationProofIsCurrent(proof), permits(owner, restoring: false),
              proof.results.count == 2, let first = proof.results.first, let last = proof.results.last,
              first.sample.sequence > proof.baselineSequence, last.sample.sequence > first.sample.sequence,
              last.sample.sequence == sequence, observed.sequence == sequence,
              observed.scope == scope, observed.generation == generation,
              observed.nativeID == last.sample.nativeID, observed.workArea == last.sample.workArea,
              observed.windows == last.sample.windows, observed.focus == last.sample.focus,
              observed.foreignFocusScope == last.sample.foreignFocusScope, observed.frontToBack == last.sample.frontToBack,
              first.sample.windows == observed.windows, first.sample.focus == observed.focus,
              first.sample.nativeFocusEndpoint == observed.nativeFocusEndpoint, last.sample.nativeFocusEndpoint == observed.nativeFocusEndpoint,
              first.sample.workArea == observed.workArea, first.sample.frontToBack == observed.frontToBack,
              first.snapshot.revision < last.snapshot.revision,
              first.snapshot.displays == last.snapshot.displays, first.snapshot.separateSpaces == last.snapshot.separateSpaces,
              minimizationTopology(intent, owner) == proof.topology,
              let feed, promoteMinimizationTopology(intent, owner, proof.topology) else { throw StageSwitchError.interrupted }
        // Core has already saved the equivalent absolute layouts and sealed the
        // known HIDE. This synchronous promotion has no await/OS write boundary.
        topology = proof.topology.fingerprint
        acceptedDisplays = proof.topology.displays; acceptedSeparateSpaces = proof.topology.separateSpaces
        lastAppearances = feed.confirmGroupLifetimes(previous: lastSample, current: observed, inventory: last.snapshot,
            previousAppearances: lastAppearances, enrolled: authorizedLifetimes)
        lastSnapshot = last.snapshot; lastStates = observed.windows; lastSample = observed
        pendingDeparture = nil; minimizationProof = nil
        IndependentStageTrace.record("minimize-transition-topology-committed", ["event": intent.event.uuidString,
            "source": intent.source.rawValue, "sequence": observed.sequence, "topology": topology,
            "changed": proof.acceptedFingerprint != topology])
    }

    func readPreparingHeldSelection(_ requested: StageGroupScope, owner: StageEngineOwner,
                                    current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        try await read(requested, owner: owner, candidate: nil, heldPreparationCurrent: current)
    }

    func readPreparingCoordinatedDispatch(_ requested: StageGroupScope, owner: StageEngineOwner,
                                         baseline: StageWindowSample, within metadata: StageMetadataReadScope,
                                         current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        try await read(requested, owner: owner, candidate: nil, within: metadata,
                       coordinatedOpening: (baseline, current))
    }

    func beginMetadataReadScope(owner: StageEngineOwner,
                                purpose: StageMetadataReadScope.Purpose = .witness) async throws -> StageMetadataReadScope? {
        guard owner.backend == .spaces else { return nil }
        guard let feed, !Task.isCancelled, permits(owner, restoring: false) || permits(owner, restoring: true)
        else { throw StageSwitchError.interrupted }
        let handoff = closingDirectory.flatMap { boundary in
            boundary.awaitingNextScope && (purpose == .hide || purpose == .show ||
                (purpose == .focusPreparation && boundary.state.metadata.purpose != .witness)) ? boundary : nil
        }
        if handoff == nil { discardDirectoryBoundary() }
        let metadata = StageMetadataReadScope(purpose: purpose)
        metadataScopes[metadata] = owner
        do {
            try await feed.acquireMetadataReadScope(metadata) { [weak self] in
                guard let self, metadataScopes[metadata] == owner else { return false }
                return permits(owner, restoring: false) || permits(owner, restoring: true)
            }
            if let handoff, closingDirectory === handoff,
               !handoff.receiveHandoff(within: metadata, matching: directoryReadState(owner: owner,
                    within: metadata, activeReads: 0, requiringPostWrite: false)) {
                discardDirectoryBoundary()
            }
            return metadata
        } catch {
            endMetadataReadScope(metadata)
            throw error
        }
    }

    func hasMetadataReadScope(_ metadata: StageMetadataReadScope, owner: StageEngineOwner) -> Bool {
        metadataScopes[metadata] == owner && feed?.hasMetadataReadScope(metadata) == true
    }

    func endMetadataReadScope(_ metadata: StageMetadataReadScope) {
        guard let owner = metadataScopes[metadata] else { return }
        let boundary = closingDirectory
        // A closing retained by a read-only settlement pair belongs only to
        // this reservation. Crossing into another scope still requires the
        // original write's postWriteScope below.
        let handingOff = boundary?.state.metadata == metadata &&
            boundary?.prepareHandoff(matching: directoryReadState(owner: owner, within: metadata, activeReads: 0,
                requiringPostWrite: metadata.purpose != .witness)) == true
        let retained = feed?.endMetadataReadScope(metadata, handingOff: handingOff ? boundary?.token : nil) == true
        metadataScopes.removeValue(forKey: metadata)
        if retained {
            // The old reservation is closed. Only its exact completed state,
            // not a read/write permit, survives for one adjacent primitive.
            postWriteScope = nil; postOrdinaryCurrent = nil
        } else { discardDirectoryBoundary() }
    }

    func cancelMetadataReadScopes() {
        selectionContinuation = nil
        initialDirectory = nil
        prepareSelectionOriginals = nil
        discardDirectoryBoundary()
        for metadata in Array(metadataScopes.keys) { endMetadataReadScope(metadata) }
    }

    func readBystanders(of command: StageWindowCommand, measured: SurfaceRect, owner: StageEngineOwner) async throws -> StageWindowSample {
        discardDirectoryBoundary()
        guard command.action == .hide, !command.restoring, command.generation == generation,
              let binding = bindings[command.before.window], binding.lifetime == command.before.lifetime,
              !binding.readOnly, claims[command.before.window] == nil else { throw StageSwitchError.ownership }
        return try await read(command.scope, owner: owner, candidate: nil, measured: (command.before.window, measured))
    }

    /// The prior directory supplies only the identities to request. Every field
    /// in the resulting proof is measured again by the Reader and original AX receivers.
    static func boundDirectoryWindows(after snapshot: DesktopSnapshot, retained: Set<NativeSpaceWindow>,
                                      required: Set<NativeSpaceWindow>) -> [NativeSpaceWindow]? {
        guard !retained.isEmpty, required.isSubset(of: retained), snapshot.isStructurallyValid,
              snapshot.native?.catalogComplete == true || snapshot.native?.confirmsBoundWindows(retained) == true
        else { return nil }
        let owners = Dictionary(grouping: retained, by: \.pid)
        guard owners.values.allSatisfy({ Set($0.map(\.birth)).count == 1 }) else { return nil }
        var windows = retained
        if let prior = snapshot.native?.boundWindows {
            windows.formUnion(prior.filter { owners[$0.pid]?.first?.birth == $0.birth })
        }
        var seen = Set<UInt32>()
        for row in snapshot.windows {
            guard let m = row.metadata, let originals = owners[m.pid] else { continue }
            guard let birth = m.launchMicroseconds, birth == originals.first?.birth,
                  seen.insert(m.number).inserted else { return nil }
            windows.insert(.init(pid: m.pid, birth: birth, number: m.number))
        }
        let result = windows.sorted { ($0.pid, $0.number) < ($1.pid, $1.number) }
        return DesktopReadRequest.validBoundWindows(result) ? result : nil
    }

    struct BoundDirectoryUnavailable: Error {}

    /// A private-directory miss and its full retry are one logical observation.
    /// Invalidate the write-confirmation context only if that observation fails;
    /// the retry still obtains its own physical observations and both directories.
    static func readWithFullDirectoryFallback(
        _ read: @MainActor (_ allowingBoundDirectory: Bool, _ fallbackMS: Double) async throws -> StageWindowSample,
        invalidating: @MainActor () -> Void,
        clock: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) async throws -> StageWindowSample {
        let began = clock()
        do {
            do { return try await read(true, 0) }
            catch is BoundDirectoryUnavailable {
                try Task.checkCancellation()
                return try await read(false, (clock() - began) * 1000)
            }
        } catch {
            invalidating()
            throw error
        }
    }

    static func permitsSameScopeOpening(_ boundary: ClosingDirectory?, state: DirectoryReadState?) -> Bool {
        guard let boundary, let state, !boundary.awaitingNextScope, boundary.inheritedMetadata == nil,
              state.metadata.purpose == .hide || state.metadata.purpose == .show || state.metadata.purpose == .witness,
              boundary.state == state else { return false }
        return true
    }

    private func read(_ requested: StageGroupScope, owner: StageEngineOwner,
                      candidate: (NativeSpaceWindow, Binding)?, measured: (NativeSpaceWindow, SurfaceRect)? = nil,
                      within supplied: StageMetadataReadScope? = nil,
                      heldPreparationCurrent: (@MainActor () -> Bool)? = nil,
                      coordinatedOpening: (baseline: StageWindowSample, current: @MainActor () -> Bool)? = nil,
                      transition: MinimizationReadProof? = nil,
                      current: (@MainActor () -> Bool)? = nil) async throws -> StageWindowSample {
        guard current?() != false else { throw StageSwitchError.interrupted }
        let completedSelection: SelectionContinuation?
        if candidate == nil, measured == nil, transition == nil, heldPreparationCurrent == nil,
           coordinatedOpening == nil, let value = selectionContinuation, value.owner == owner,
           value.pending == nil, !value.written,
           continuationIsCurrent(value, settling: false, readEnvironment: false) {
            completedSelection = value
        } else { completedSelection = nil }
        // No primitive can reuse this continuation while the full read is in
        // flight. Its completed original-window receipts are local to this read.
        selectionContinuation = nil; departureObservation = nil
        // An attempt consumes the offer even if acquiring its read scope fails.
        let preparedDirectory = initialDirectory
        initialDirectory = nil
        let metadata: StageMetadataReadScope?
        let receivingBoundary = supplied.map { closingDirectory?.inheritedMetadata == $0 } == true
        let receivingCoordinatedBoundary = coordinatedOpening.map { opening in
            supplied.map { closingDirectory?.canOpenCoordinatedRead(opening.baseline, within: $0,
                current: opening.current()) == true } == true
        } == true
        let sameScopeBoundary = supplied.map {
            Self.permitsSameScopeOpening(closingDirectory, state: directoryReadState(owner: owner,
                within: $0, activeReads: 0, requiringPostWrite: false))
        } == true
        if supplied == nil || (supplied != postWriteScope?.metadata && !receivingBoundary && !sameScopeBoundary) || candidate != nil || measured != nil ||
            transition != nil || heldPreparationCurrent != nil || (coordinatedOpening != nil && !receivingCoordinatedBoundary) {
            discardDirectoryBoundary()
        }
        if let supplied {
            guard metadataScopes[supplied] == owner, feed?.hasMetadataReadScope(supplied) == true
            else { discardDirectoryBoundary(); throw StageSwitchError.interrupted }
            metadata = supplied
        } else { metadata = try await beginMetadataReadScope(owner: owner) }
        defer { if supplied == nil, let metadata { endMetadataReadScope(metadata) } }
        return try await withTaskCancellationHandler {
            var incompleteOpening: BoundOpeningPolicy.Key?
            let observation = try await Self.readWithFullDirectoryFallback { allowingBoundDirectory, fallbackMS in
                guard current?() != false else { throw StageSwitchError.interrupted }
                return try await readObserved(requested, owner: owner, candidate: candidate, measured: measured,
                    within: metadata, heldPreparationCurrent: heldPreparationCurrent,
                    coordinatedOpening: coordinatedOpening, transition: transition, current: current,
                    completedSelection: completedSelection,
                    initialDirectory: allowingBoundDirectory ? preparedDirectory : nil,
                    allowingBoundDirectory: allowingBoundDirectory, fallbackMS: fallbackMS,
                    incompleteOpening: { incompleteOpening = $0 })
            } invalidating: {
                boundOpeningPolicy.reset()
                discardDirectoryBoundary()
            }
            if let incompleteOpening {
                let recovered = !Task.isCancelled && activeDirectoryReads == 0 &&
                    observation.sequence == sequence && observation.generation == generation
                if recovered { boundOpeningPolicy.recoveredMiss(for: incompleteOpening) }
                IndependentStageTrace.record("bound-opening-fallback", [
                    "recovered": recovered, "fullReadsRemaining": boundOpeningPolicy.fullReadsRemaining])
            }
            return observation
        } onCancel: { [weak self] in
            if let metadata { Task { @MainActor in self?.endMetadataReadScope(metadata) } }
        }
    }

    private func readObserved(_ requested: StageGroupScope, owner: StageEngineOwner,
                              candidate: (NativeSpaceWindow, Binding)?, measured: (NativeSpaceWindow, SurfaceRect)?,
                              within metadata: StageMetadataReadScope?,
                              heldPreparationCurrent: (@MainActor () -> Bool)?,
                              coordinatedOpening: (baseline: StageWindowSample, current: @MainActor () -> Bool)?,
                              transition: MinimizationReadProof?,
                              current: (@MainActor () -> Bool)?,
                              completedSelection: SelectionContinuation?,
                              initialDirectory: (@MainActor (StageMetadataReadScope) -> DesktopSnapshot?)?,
                              allowingBoundDirectory: Bool, fallbackMS: Double,
                              incompleteOpening: @MainActor (BoundOpeningPolicy.Key) -> Void) async throws -> StageWindowSample {
        guard current?() != false else { throw StageSwitchError.interrupted }
        let readStarted = ProcessInfo.processInfo.systemUptime
        let presentationInput = NativeSelectionPermit.inputCounters()
        let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
        let initialAttempt = sequence == 0 && bindings.isEmpty && claims.isEmpty && self.owner == nil
        activeDirectoryReads += 1
        if activeDirectoryReads > 1 { boundOpeningPolicy.reset(); discardDirectoryBoundary() }
        defer { activeDirectoryReads -= 1 }
        // Consume before the first suspension. D1-P1-D2 / D2-P2-D3 share only
        // D2's directory boundary; P2 still reads every original AX receiver,
        // membership, focus and physical state, then requires a new closing D3.
        let boundary = closingDirectory
        closingDirectory = nil
        let coordinatedBoundary = coordinatedOpening.map { opening in
            metadata.map { boundary?.canOpenCoordinatedRead(opening.baseline, within: $0,
                current: opening.current()) == true } == true
        } == true
        let allowsBoundary = !initialAttempt && candidate == nil && measured == nil && transition == nil &&
            heldPreparationCurrent == nil && (coordinatedOpening == nil || coordinatedBoundary) && releaseInput == nil
        let sharedOpening: DesktopSnapshot?
        if allowsBoundary, let boundary, let metadata, let feed {
            let sameScopeBoundary = Self.permitsSameScopeOpening(boundary,
                state: directoryReadState(owner: owner, within: metadata, requiringPostWrite: false))
            sharedOpening = boundary.take(matching: directoryReadState(owner: owner, within: metadata,
                requiringPostWrite: !sameScopeBoundary && boundary.inheritedMetadata != metadata), from: feed)
        } else {
            feed?.discardClosingDirectory()
            sharedOpening = nil
        }
        var step = "fresh-directory", reading: NativeSpaceWindow?, completed = false, boundFallback = false
        func requireFullDirectory() throws -> Never {
            boundFallback = true; step = "bound-directory-full-fallback"
            throw BoundDirectoryUnavailable()
        }
        var guardRejection: [String: Any]?, observationPhase: String?
        var rosterRejection: [String: Any]?, rejectedRoster: DesktopSnapshot?
        var openingRosterMetrics: [String: Any]?, closingRosterMetrics: [String: Any]?
        var physicalBeforeClosing: [String: Any]?
        var unchangedPermitCount = 0, unchangedPermitTotalMS: Double = 0, unchangedPermitMaxMS: Double = 0
        var physicalLocalPermitChecks = 0
        var unchangedPermitPhases = [String: (count: Int, totalMS: Double, maxMS: Double)]()
        func observePermitPhase(restoring: Bool, reason: String, durationMS: Double) {
            let key = (restoring ? "restoring/" : "ordinary/") + reason
            var timing = unchangedPermitPhases[key] ?? (count: 0, totalMS: 0, maxMS: 0)
            timing.count += 1; timing.totalMS += durationMS
            timing.maxMS = max(timing.maxMS, durationMS)
            unchangedPermitPhases[key] = timing
        }
        func unchangedPermit(restoring: Bool) -> (allowed: Bool, rejection: [String: Any]?) {
            guard tracing else { return checkedPermit(owner, restoring: restoring) }
            let began = ProcessInfo.processInfo.systemUptime
            defer {
                let elapsed = (ProcessInfo.processInfo.systemUptime - began) * 1000
                unchangedPermitCount += 1; unchangedPermitTotalMS += elapsed
                unchangedPermitMaxMS = max(unchangedPermitMaxMS, elapsed)
            }
            return checkedPermit(owner, restoring: restoring, phaseObserved: { reason, durationMS in
                observePermitPhase(restoring: restoring, reason: reason, durationMS: durationMS)
            })
        }
        // This subset overlaps the existing phase timings; do not add it to them.
        func unchangedPermitTiming() -> [String: Any] {
            ["count": unchangedPermitCount, "totalMS": unchangedPermitTotalMS,
             "maxMS": unchangedPermitMaxMS, "nestedInPhaseDurations": true,
             "physicalLocalChecksWithoutSessionQuery": physicalLocalPermitChecks,
             "phases": unchangedPermitPhases.mapValues { timing -> [String: Any] in
                 ["count": timing.count, "totalMS": timing.totalMS, "maxMS": timing.maxMS]
             }, "phaseDurationsNestedInPermit": true, "availabilityPhaseIncludesRejectionFacts": true,
             "physicalSessionPhaseIncludesQueueAndActorResume": true, "asynchronousPermitDurationsMayOverlap": true]
        }
        defer {
            // This predicate belongs to one initial selection, not the lifetime
            // of the subsequently enrolled owner or any later selection.
            if initialAttempt { initialSelectionCurrent = nil }
            if !completed && !boundFallback {
                var facts: [String: Any] = ["step": step,
                    "pid": reading?.pid ?? 0, "window": reading?.number ?? 0,
                    "bindings": bindings.count, "claims": claims.count, "sequence": sequence,
                    "durationMS": (ProcessInfo.processInfo.systemUptime - readStarted) * 1000 + fallbackMS,
                    "boundFallbackMS": fallbackMS,
                    "unchangedPermitTiming": unchangedPermitTiming()]
                if let guardRejection { facts["guardRejection"] = guardRejection }
                if let observationPhase { facts["observationPhase"] = observationPhase }
                if let rosterRejection { facts["rosterRejection"] = rosterRejection }
                if let openingRosterMetrics { facts["openingRosterMetrics"] = openingRosterMetrics }
                if let closingRosterMetrics { facts["closingRosterMetrics"] = closingRosterMetrics }
                if let physicalBeforeClosing { facts["physicalBeforeClosing"] = physicalBeforeClosing }
                if let rejectedRoster {
                    facts["rosterSnapshot"] = Self.rosterSnapshotFacts(rejectedRoster, display: display)
                    facts["expectedSession"] = session.uuidString
                    facts["expectedDisplay"] = display
                    facts["expectedSpace"] = scope.nativeSpace.uuidString
                }
                IndependentStageTrace.record("witness-read-rejected", facts)
            }
        }
        guard let feed, requested == scope, transition.map(minimizationProofIsCurrent) != false,
              permits(owner,restoring:false) || permits(owner,restoring:true)
        else { throw StageSwitchError.unavailable }
        let heldBindings = bindings, heldClaims = claims, heldLeases = Set(leases.keys)
        let heldHome = home, heldOwner = self.owner, heldSequence = sequence
        let heldStates = lastStates, heldSnapshot = lastSnapshot, heldSample = lastSample
        let heldFocus = heldSample.flatMap { Self.visibleMemberFocus(in: $0, confirmed: visibleMemberFocus) }
        func idleCatalogUnavailable(_ snapshot: DesktopSnapshot) -> IdleCatalogUnavailable? {
            guard !Task.isCancelled, !initialAttempt, candidate == nil, measured == nil, transition == nil,
                  heldPreparationCurrent == nil, coordinatedOpening == nil, releaseInput == nil,
                  let metadata, metadata.purpose == .witness, metadataScopes[metadata] == owner,
                  feed.hasMetadataReadScope(metadata), bindings == heldBindings, claims == heldClaims,
                  Set(leases.keys) == heldLeases, home == heldHome, self.owner == heldOwner, sequence == heldSequence,
                  feed.stageEngine.isVerifyingIdleGroup,
                  feed.stageEngine.retainsIdleOwnerDuringIncompleteCatalog(snapshot) else { return nil }
            return .init(snapshot: snapshot)
        }
        func heldContextCurrent() -> Bool {
            guard let heldPreparationCurrent, let metadata, !Task.isCancelled,
                  metadataScopes[metadata] == owner, feed.hasMetadataReadScope(metadata),
                  owner.backend == .spaces, heldOwner == .spaces, self.owner == heldOwner,
                  !initialAttempt, candidate == nil, measured == nil, releaseInput == nil,
                  sequence == heldSequence, heldSequence > 0, lastStates == heldStates,
                  lastSample?.sequence == heldSample?.sequence, lastSnapshot?.revision == heldSnapshot?.revision,
                  bindings == heldBindings, claims == heldClaims, Set(leases.keys) == heldLeases, home == heldHome,
                  heldSample?.windows == heldStates, Set(heldStates.keys) == Set(heldBindings.keys),
                  heldBindings.allSatisfy({ heldStates[$0.key]?.lifetime == $0.value.lifetime }),
                  heldPreparationCurrent() else { return false }
            return permits(owner, restoring: false)
        }
        func coordinatedContextCurrent() -> Bool {
            guard let coordinatedOpening, heldPreparationCurrent == nil, let metadata, !Task.isCancelled,
                  metadataScopes[metadata] == owner, feed.hasMetadataReadScope(metadata),
                  owner.backend == .spaces, heldOwner == .spaces, self.owner == heldOwner,
                  !initialAttempt, candidate == nil, measured == nil, releaseInput == nil,
                  sequence == heldSequence, heldSequence > 0, lastStates == heldStates,
                  lastSample?.sequence == heldSample?.sequence, lastSnapshot?.revision == heldSnapshot?.revision,
                  bindings == heldBindings, claims == heldClaims, Set(leases.keys) == heldLeases, home == heldHome,
                  let sample = heldSample, sample.windows == heldStates, Set(heldStates.keys) == Set(heldBindings.keys),
                  heldBindings.allSatisfy({ heldStates[$0.key]?.lifetime == $0.value.lifetime }),
                  sample.scope == coordinatedOpening.baseline.scope, sample.generation == coordinatedOpening.baseline.generation,
                  sample.sequence == coordinatedOpening.baseline.sequence, sample.nativeID == coordinatedOpening.baseline.nativeID,
                  sample.workArea == coordinatedOpening.baseline.workArea, sample.windows == coordinatedOpening.baseline.windows,
                  sample.focus == coordinatedOpening.baseline.focus, sample.foreignFocusScope == coordinatedOpening.baseline.foreignFocusScope,
                  sample.frontToBack == coordinatedOpening.baseline.frontToBack, coordinatedOpening.current() else { return false }
            return permits(owner, restoring: false)
        }
        var staging: CurrentDesktopWindows.InitialDirectoryStaging?
        var heldStaging: CurrentDesktopWindows.InitialDirectoryStaging?
        var coordinatedStaging: CurrentDesktopWindows.InitialDirectoryStaging?
        if initialAttempt, owner.backend == .spaces, candidate == nil, measured == nil,
           home == nil, enrolledTopology == nil, releaseInput == nil, initialSelectionCurrent != nil {
            let initialLeases = Set(leases.keys)
            staging = .init { [weak self, weak feed] sample in
                guard let self, let feed else { return false }
                let state = InitialReadState(sequence: self.sequence, bindings: self.bindings.count, claims: self.claims.count,
                    enrolled: self.owner != nil || self.home != nil || self.enrolledTopology != nil,
                    specialized: self.releaseInput != nil)
                guard Self.initialOpeningCandidate(sample, display: self.display, scope: self.scope, session: self.session,
                    topology: self.topology, authorized: Set(self.authorizedLifetimes.keys), state: state,
                    clock: { (.now, ProcessInfo.processInfo.systemUptime) }) != nil,
                    Set(self.leases.keys) == initialLeases,
                    self.permits(owner, restoring: false) || self.permits(owner, restoring: true),
                    self.initialSelectionCurrent?() == true,
                    self.authorizedLifetimes.allSatisfy({ key, lifetime in
                        feed.groupLifetime(of: .init(pid: key.pid, birth: key.birth, number: key.number)) == lifetime
                    }) else { return false }
                return true
            }
        }
        if heldPreparationCurrent != nil, !initialAttempt, candidate == nil, measured == nil,
           let original = heldSnapshot, let native = heldSample?.nativeID,
           heldHome?.record == String(native), heldHome?.uuid == scope.nativeSpace {
            let token = CurrentDesktopWindows.InitialDirectoryStaging.heldPreparation { sample in
                heldContextCurrent() && sample.scopes == original.scopes && sample.displays == original.displays &&
                    sample.separateSpaces == original.separateSpaces &&
                    Self.heldOpeningCandidate(sample, display: self.display, scope: self.scope,
                        session: self.session, topology: self.topology, nativeID: native,
                        retained: Set(heldBindings.keys), authorized: Set(self.authorizedLifetimes.keys),
                        expected: heldStates, clock: { (.now, ProcessInfo.processInfo.systemUptime) }) != nil
            }
            heldStaging = token; staging = token
        }
        if coordinatedOpening != nil, heldPreparationCurrent == nil, !initialAttempt,
           candidate == nil, measured == nil, let original = heldSnapshot, let native = heldSample?.nativeID,
           heldHome?.record == String(native), heldHome?.uuid == scope.nativeSpace {
            let token = CurrentDesktopWindows.InitialDirectoryStaging.coordinatedOpening { sample in
                coordinatedContextCurrent() && sample.scopes == original.scopes && sample.displays == original.displays &&
                    sample.separateSpaces == original.separateSpaces &&
                    Self.coordinatedOpeningCandidate(sample, display: self.display, scope: self.scope,
                        session: self.session, topology: self.topology, nativeID: native,
                        retained: Set(heldBindings.keys), authorized: Set(self.authorizedLifetimes.keys),
                        expected: heldStates, clock: { (.now, ProcessInfo.processInfo.systemUptime) }) != nil
            }
            coordinatedStaging = token; staging = token
        }
        let preparedOpening: DesktopSnapshot?
        if initialAttempt, activeDirectoryReads == 1, owner.backend == .spaces, candidate == nil, measured == nil,
           transition == nil, minimizationProof == nil, heldPreparationCurrent == nil, coordinatedOpening == nil,
           home == nil, enrolledTopology == nil, releaseInput == nil, let metadata,
           metadataScopes[metadata] == owner, initialSelectionCurrent?() == true,
           Set(leases.keys) == Set(authorizedLifetimes.keys),
           authorizedLifetimes.allSatisfy({ key, lifetime in
               feed.groupLifetime(of: .init(pid: key.pid, birth: key.birth, number: key.number)) == lifetime
           }), let offered = initialDirectory?(metadata), offered.displays == acceptedDisplays,
           offered.separateSpaces == acceptedSeparateSpaces,
           Self.acceptsPreparedInitialDirectory(offered, display: display, scope: scope, session: session, topology: topology,
               state: .init(sequence: sequence, bindings: bindings.count, claims: claims.count,
                            enrolled: self.owner != nil || home != nil || enrolledTopology != nil,
                            specialized: releaseInput != nil)) {
            preparedOpening = offered
        } else if !initialAttempt, activeDirectoryReads == 1, owner.backend == .spaces, self.owner == .spaces,
                  candidate == nil, measured == nil, transition == nil, minimizationProof == nil,
                  heldPreparationCurrent?() != false, coordinatedOpening == nil, releaseInput == nil,
                  let metadata, metadata.purpose == .witness, metadataScopes[metadata] == owner,
                  let baseline = lastSample, baseline.sequence == sequence, baseline.windows == lastStates,
                  let offered = initialDirectory?(metadata),
                  Self.acceptsPreparedOwnedDirectory(offered, display: display, scope: scope, session: session,
                      topology: topology, generation: generation, baseline: baseline,
                      lifetimes: bindings.mapValues(\.lifetime)) {
            preparedOpening = offered
        } else { preparedOpening = nil }
        let boundState: DirectoryReadState?
        if allowingBoundDirectory, feed.hasCurrentR4Selection, !initialAttempt,
           candidate == nil, measured == nil, transition == nil,
           nativeFullScreenReturn == nil, !hasPendingBoundArrival,
           let metadata, let focus = heldFocus, heldStates[focus]?.visibility == .visible,
           Set(heldStates.keys) == Set(heldBindings.keys),
           heldBindings.allSatisfy({ heldStates[$0.key]?.lifetime == $0.value.lifetime }) {
            boundState = directoryReadState(owner: owner, within: metadata, requiringPostWrite: false)
        } else { boundState = nil }
        let eligibleRequest = boundState.flatMap {
            Self.boundDirectoryWindows(after: $0.snapshot, retained: Set($0.bindings.keys),
                required: Set(authorizedLifetimes.keys).union(claims.keys).union(leases.keys))
        }
        // Shared and prepared openings keep their own provenance. Skip only an
        // actual private opening. Both rosters and the closing read then take
        // the normal full path, including staging and fresh physical checks.
        let openingKey: BoundOpeningPolicy.Key?
        if sharedOpening == nil, preparedOpening == nil, let boundState, eligibleRequest != nil {
            openingKey = .init(bindings: boundState.bindings, topology: boundState.topology, home: boundState.home)
        } else { openingKey = nil }
        let directFull = openingKey.map { boundOpeningPolicy.preferFull(for: $0) } ?? false
        let boundRequest = directFull ? nil : eligibleRequest
        let departingTarget = pendingDeparture?.target, departingSequence = pendingDeparture?.after
        func boundContextCurrent() -> Bool {
            guard let boundState, let metadata, boundRequest != nil,
                  directoryReadState(owner: owner, within: metadata, requiringPostWrite: false) == boundState,
                  pendingDeparture?.target == departingTarget, pendingDeparture?.after == departingSequence,
                  heldPreparationCurrent?() != false, coordinatedOpening?.current() != false,
                  current?() != false else { return false }
            return true
        }
        let openingRead: DesktopSnapshot?
        if let sharedOpening {
            openingRead = sharedOpening
        } else if let preparedOpening {
            openingRead = preparedOpening
        } else if let boundRequest, let metadata {
            guard let fresh = await feed.readBoundWindows(boundRequest, within: metadata, incomplete: {
                if let openingKey { incompleteOpening(openingKey) }
            }, current: boundContextCurrent) else { try requireFullDirectory() }
            boundOpeningPolicy.reset()
            openingRead = fresh.snapshot
        } else if let staging {
            let cancellation = staging.cancellation
            openingRead = await withTaskCancellationHandler {
                await feed.readAfterAction(staging: staging, within: metadata)
            } onCancel: { cancellation.cancel() }
        } else { openingRead = await feed.readAfterAction(within: metadata) }
        guard current?() != false else { throw StageSwitchError.interrupted }
        guard var first = openingRead else { throw StageSwitchError.unavailable }
        if boundRequest != nil && !boundContextCurrent() { try requireFullDirectory() }
        if let pending = idleCatalogUnavailable(first) {
            step = "idle-opening-catalog-incomplete"; rejectedRoster = first
            throw pending
        }
        var directoryReady = ProcessInfo.processInfo.systemUptime
        step = "host-access"
        let access = try hostAccess ?? StageHostAccess(expectedCDHash: owner.environment.hostCDHash)
        hostAccess = access
        var expectedBindings = bindings
        let expectedClaims = claims, expectedLeases = Set(leases.keys)
        var expectedHome = home, expectedOwner = self.owner
        let expectedReleaseInput = releaseInput
        func unchangedContextRejection() -> [String: Any]? {
            var rejection: [String: Any]?
            func checked(_ value: Bool, _ reason: String) -> Bool {
                if !value { rejection = ["reason": reason] }
                return value
            }
            guard checked(!Task.isCancelled, "cancelled"), checked(metadata.map(feed.hasMetadataReadScope) != false, "metadata-scope"),
                  checked(current?() != false, "read-intent"),
                  checked(transition.map(minimizationProofIsCurrent) != false, "minimization-transition"),
                  checked(bindings == expectedBindings, "bindings"),
                  checked(claims == expectedClaims, "claims"), checked(Set(leases.keys) == expectedLeases, "leases"),
                  checked(home == expectedHome, "home"), checked(self.owner == expectedOwner, "owner"),
                  checked(releaseInput == expectedReleaseInput, "release-input") else { return rejection }
            return nil
        }
        func unchanged() -> Bool {
            guardRejection = unchangedContextRejection()
            guard guardRejection == nil else { return false }
            let ordinary = unchangedPermit(restoring: false)
            if ordinary.allowed { return true }
            let restoring = unchangedPermit(restoring: true)
            if restoring.allowed { return true }
            guardRejection = ["reason": "permission"]
            if let facts = ordinary.rejection { guardRejection?["ordinary"] = facts }
            if let facts = restoring.rejection { guardRejection?["restoring"] = facts }
            return false
        }
        func physicalContextRejection() -> [String: Any]? {
            if let rejection = unchangedContextRejection() { return rejection }
            guard owner.generation == self.generation,
                  self.owner.map({ $0 == owner.backend }) != false else { return ["reason": "permission-owner"] }
            guard metadata.map({ self.metadataScopes[$0] == owner }) != false else { return ["reason": "metadata-owner"] }
            // New selection intent alone is not owner revocation. The old
            // job still needs fresh reads to seal a primitive or retire a
            // superseded prefix through the coordinator's original path.
            return nil
        }
        func unchangedForPhysicalRead() async -> (allowed: Bool, rejection: [String: Any]?) {
            await sessionReader.permits(context: physicalContextRejection, attempt: { restoring in
                let began = tracing ? ProcessInfo.processInfo.systemUptime : nil
                let check = PermitAttempt(phaseObserved: tracing ? { reason, durationMS in
                    observePermitPhase(restoring: restoring, reason: reason, durationMS: durationMS)
                } : nil, availabilityRejection: { self.availabilityRejection(restoring) })
                return .init(tracing: tracing,
                    begin: { self.permitPrefix(owner, restoring: restoring, attempt: check) },
                    session: { check.session($0, durationMS: $1) },
                    revalidateAvailability: {
                        // This is an additional live availability check after
                        // suspension, including its AX trust/freshness checks.
                        self.permitAvailability(restoring: restoring, attempt: check, afterSession: true)
                    },
                    finish: { self.permitSuffix(owner, restoring: restoring, attempt: check) },
                    rejection: { check.rejection }, ended: {
                        guard let began else { return }
                        let elapsed = (ProcessInfo.processInfo.systemUptime - began) * 1000
                        unchangedPermitCount += 1; unchangedPermitTotalMS += elapsed
                        unchangedPermitMaxMS = max(unchangedPermitMaxMS, elapsed)
                    })
            })
        }
        func unchangedWithinPhysicalBatch() -> (allowed: Bool, rejection: [String: Any]?)? {
            if let rejection = physicalContextRejection() { return (false, rejection) }
            guard activeDirectoryReads == 1, let metadata, metadata.purpose != .restoreShow,
                  releaseInput == nil, minimizationProof == nil else { return nil }
            let check = PermitAttempt(phaseObserved: nil, availabilityRejection: { self.availabilityRejection(false) })
            if tracing { physicalLocalPermitChecks += 1 }
            // No await occurs between these live checks. Each original window
            // still independently checks console/unlocked state, its app's
            // signature and identity on both sides of its native physical read.
            // A revoked ordinary permit falls back to the original full path;
            // this fast path never lends its result to recovery.
            guard permitPrefix(owner, restoring: false, attempt: check),
                  permitSuffix(owner, restoring: false, attempt: check) else { return nil }
            return (true, nil)
        }
        if initialAttempt, candidate == nil, measured == nil, first.native?.catalogComplete == false {
            first = try await Self.initialOpeningDirectory(first, display: display, scope: scope, session: session,
                topology: topology, authorized: Set(authorizedLifetimes.keys), state: {
                    .init(sequence: self.sequence, bindings: self.bindings.count, claims: self.claims.count,
                          enrolled: self.owner != nil || self.home != nil || self.enrolledTopology != nil,
                          specialized: self.releaseInput != nil)
                }, current: {
                    unchanged() && self.initialSelectionCurrent?() == true && self.authorizedLifetimes.allSatisfy { key, lifetime in
                        feed.groupLifetime(of: .init(pid: key.pid, birth: key.birth, number: key.number)) == lifetime
                    }
                }, read: {
                    let fresh = await feed.readAfterAction(within: metadata)
                    if let fresh { rejectedRoster = fresh }
                    return fresh
                }, retrying: {
                    step = "initial-opening-directory-retry"
                    rejectedRoster = first
                    IndependentStageTrace.record("witness-initial-directory-retry", ["revision": first.revision, "sequence": self.sequence])
                })
            directoryReady = ProcessInfo.processInfo.systemUptime
        }
        if let heldStaging, heldStaging.stagedRevision == first.revision,
           let original = heldSnapshot, let native = heldSample?.nativeID {
            let failedOpening = first
            first = try await Self.heldOpeningDirectory(failedOpening, display: display, scope: scope,
                session: session, topology: topology, nativeID: native,
                retained: Set(heldBindings.keys), authorized: Set(authorizedLifetimes.keys), expected: heldStates,
                current: {
                    heldContextCurrent() && unchanged() && failedOpening.scopes == original.scopes &&
                        failedOpening.displays == original.displays && failedOpening.separateSpaces == original.separateSpaces
                }, read: {
                    let fresh = await feed.readAfterAction(within: metadata)
                    if let fresh { rejectedRoster = fresh }
                    return fresh
                }, retrying: {
                    step = "held-opening-directory-retry"
                    rejectedRoster = failedOpening
                    IndependentStageTrace.record("witness-held-opening-directory-retry", ["revision": failedOpening.revision, "sequence": self.sequence])
                })
            directoryReady = ProcessInfo.processInfo.systemUptime
        }
        if let coordinatedStaging, coordinatedStaging.stagedRevision == first.revision,
           let original = heldSnapshot, let native = heldSample?.nativeID {
            let failedOpening = first
            first = try await Self.coordinatedOpeningDirectory(failedOpening, display: display, scope: scope,
                session: session, topology: topology, nativeID: native,
                retained: Set(heldBindings.keys), authorized: Set(authorizedLifetimes.keys), expected: heldStates,
                current: {
                    coordinatedContextCurrent() && unchanged() && failedOpening.scopes == original.scopes &&
                        failedOpening.displays == original.displays && failedOpening.separateSpaces == original.separateSpaces
                }, read: {
                    let fresh = await feed.readAfterAction(within: metadata)
                    if let fresh { rejectedRoster = fresh }
                    return fresh
                }, retrying: {
                    step = "coordinated-opening-directory-retry"
                    rejectedRoster = failedOpening
                    IndependentStageTrace.record("witness-coordinated-directory-retry", ["revision": failedOpening.revision,
                        "sequence": self.sequence])
                })
            directoryReady = ProcessInfo.processInfo.systemUptime
        }
        step = "opening-roster"
        let classifyingAtInitialBinding = initialAttempt && candidate == nil && measured == nil &&
            self.owner == nil && bindings.isEmpty
        let (opening, openingKeys) = try await roster(first, access: access, rejected: {
            rosterRejection = $0; rejectedRoster = first
        }, metrics: tracing ? { openingRosterMetrics = $0 } : nil,
           transitionTopology: transition?.topology.fingerprint, candidate: candidate?.0,
           boundWindows: boundRequest.map(Set.init), classifyingAtInitialBinding: classifyingAtInitialBinding,
           current: unchanged)
        var keys = openingKeys
        step = "opening-scope"
        let initial = enrolledTopology ?? first.scopes
        guard unchanged(), first.scopes == initial else { throw StageSwitchError.interrupted }
        guard (!keys.isEmpty || !bindings.isEmpty), keys.count <= 64, let native = UInt64(opening.current.id), native > 0, let usable = opening.display.usable
        else { throw StageSwitchError.incomplete }
        let desktop = OrdinaryDesktopIdentity(display:display,record:opening.current.id,uuid:scope.nativeSpace)
        if self.owner == nil {
            step = "initial-window-binding"
            let authorized = authorizedLifetimes
            func desktopKey(_ key: NativeSpaceWindow) -> DesktopWindowKey {
                DesktopWindowKey(pid: key.pid, birth: key.birth, number: key.number)
            }
            let lifetimes = try Dictionary(uniqueKeysWithValues: keys.map { key in
                guard let life = feed.groupLifetime(of: desktopKey(key)) else { throw StageSwitchError.interrupted }
                return (key, life)
            })
            // Initial enrollment always needs ordinary permission. Checking it once
            // per boundary also avoids running the same session query twice in a row.
            func enrollmentCurrent() -> Bool {
                guardRejection = unchangedContextRejection()
                guard guardRejection == nil, self.authorizedLifetimes == authorized else { return false }
                let permission = unchangedPermit(restoring: false)
                if !permission.allowed { guardRejection = permission.rejection }
                return permission.allowed
            }
            let enrolling = try await StagePhysicalReadBatch.bindOriginals(Array(keys), prepare: { siblings in
                guard enrollmentCurrent(), siblings.allSatisfy({ key in
                    lifetimes[key] != nil && feed.groupLifetime(of: desktopKey(key)) == lifetimes[key]
                }) else { throw StageSwitchError.interrupted }
                return try await StageHostWindow.prepareOriginals(siblings, access: access)
            }) { key, originals -> Binding? in
                do {
                    let k = desktopKey(key)
                    guard let life = lifetimes[key], feed.groupLifetime(of: k) == life, enrollmentCurrent()
                    else { throw StageSwitchError.interrupted }
                    guard let original = originals[key] else {
                        guard classifyingAtInitialBinding, authorized[key] != nil else { throw StageSwitchError.ownership }
                        return nil
                    }
                    let monitor = try StageHostWindow.bindPrepared(original, window: key, lifetime: life,
                        home: desktop, engine: owner, access: access)
                    guard enrollmentCurrent(), feed.groupLifetime(of: k) == life else { throw StageSwitchError.ownership }
                    return Binding(lifetime: life, monitor: monitor, readOnly: authorized[key] != life)
                } catch {
                    if reading == nil { reading = key }
                    throw error
                }
            }
            // A faster application may have changed while another was still
            // answering. Publish the cohort only after all original lifetimes agree.
            guard enrollmentCurrent(), lifetimes.allSatisfy({ feed.groupLifetime(of: desktopKey($0.key)) == $0.value })
            else { throw StageSwitchError.ownership }
            guard !enrolling.isEmpty else { throw StageSwitchError.incomplete }
            keys = Set(enrolling.keys)
            bindings = enrolling; self.owner = owner.backend; home = desktop; enrolledTopology = initial
            expectedBindings = bindings; expectedOwner = self.owner; expectedHome = home
        }
        var observedBindings = bindings
        if let (key, binding) = candidate {
            guard observedBindings[key] == nil, keys.contains(key) else { throw StageSwitchError.ownership }
            observedBindings[key] = binding
        }
        guard home == desktop, keys.isSubset(of:Set(observedBindings.keys)) else { throw StageSwitchError.interrupted }
        if owner.backend == .spaces, releaseInput == nil, metadata?.purpose == .witness,
           candidate == nil, measured == nil, transition == nil, coordinatedOpening == nil,
           let prepare = prepareSelectionOriginals {
            // Consume before suspending. A failure prevents this selection's
            // first write, but cannot become a prerequisite for its rollback.
            prepareSelectionOriginals = nil
            step = "minimize-original-subscription"
            guard unchanged(), let targets = minimizeObservationTargets(authorized: authorizedLifetimes),
                  await prepare(targets), unchanged() else { throw StageSwitchError.interrupted }
        }
        let bindingsReady = ProcessInfo.processInfo.systemUptime
        var states = [NativeSpaceWindow:StageWindowState](), focuses = [NativeSpaceWindow?]()
        let readingBindings = observedBindings
        var physicalFailure: (window: NativeSpaceWindow, phase: String, rejection: [String: Any]?)?
        let observations: [NativeSpaceWindow: StageWindowPhysicalObservation]
        // A held selection cannot borrow a prior directory boundary, but its
        // unchanged original receivers can share the physical batch's two fresh
        // session checks. Their own AX/CG/console observations remain per-window.
        let batchesHeldPreparation = heldPreparationCurrent != nil && coordinatedOpening == nil &&
            transition == nil && metadata?.purpose == .witness && heldContextCurrent()
        let batchesPhysicalSession = (allowsBoundary || batchesHeldPreparation) &&
            activeDirectoryReads == 1 && minimizationProof == nil &&
            owner.backend == .spaces && self.owner == .spaces && metadata.map({
                $0.purpose != .restoreShow && metadataScopes[$0] == owner && feed.hasMetadataReadScope($0)
            }) == true
        let physicalSessionBoundary: (@MainActor @Sendable () async throws -> Void)?
        if batchesPhysicalSession {
            physicalSessionBoundary = {
                let checked = await unchangedForPhysicalRead()
                guard checked.allowed else { guardRejection = checked.rejection; throw StageSwitchError.interrupted }
            }
        } else { physicalSessionBoundary = nil }
        step = "physical-window-observation"
        do {
            observations = try await StagePhysicalReadBatch.read(Array(readingBindings.keys), boundary: physicalSessionBoundary) { key in
                var phase = "before"
                var rejection: [String: Any]?
                do {
                    guard let binding = readingBindings[key] else { throw StageSwitchError.interrupted }
                    let before: (allowed: Bool, rejection: [String: Any]?)
                    if batchesPhysicalSession, let current = unchangedWithinPhysicalBatch() { before = current }
                    else { before = await unchangedForPhysicalRead() }
                    guard before.allowed else { rejection = before.rejection; throw StageSwitchError.interrupted }
                    phase = "await"
                    // Every original receiver performs the same fresh owner, AX,
                    // CG, global-focus and bidirectional membership checks. Only
                    // independent receivers' read-only waits can overlap.
                    // A new binding supplies identity only. This is its first
                    // physical observation; only a previously observed original
                    // may use the retained minimized-without-description path.
                    let observed = try await binding.monitor.observationAsync(home: desktop,
                        allowMinimizedWithoutDescription: heldStates[key]?.lifetime == binding.lifetime)
                    phase = "after"
                    let after: (allowed: Bool, rejection: [String: Any]?)
                    if batchesPhysicalSession, let current = unchangedWithinPhysicalBatch() { after = current }
                    else { after = await unchangedForPhysicalRead() }
                    guard after.allowed else { rejection = after.rejection; throw StageSwitchError.interrupted }
                    let sameBinding = self.bindings[key] == binding ||
                        (self.bindings[key] == nil && candidate?.0 == key && candidate?.1 == binding)
                    guard sameBinding else {
                        rejection = ["reason": "same-binding"]; throw StageSwitchError.interrupted
                    }
                    return observed
                } catch {
                    // Other children must drain, but cannot overwrite the first
                    // rejection's attribution while doing their cancellation checks.
                    if physicalFailure == nil { physicalFailure = (key, phase, rejection) }
                    throw error
                }
            }
            if !batchesPhysicalSession {
                let collected = await unchangedForPhysicalRead()
                guard collected.allowed else { guardRejection = collected.rejection; throw StageSwitchError.interrupted }
            }
        } catch {
            if let physicalFailure {
                reading = physicalFailure.window; observationPhase = physicalFailure.phase
                guardRejection = physicalFailure.rejection
            }
            throw error
        }
        for (key,b) in readingBindings {
            reading = key
            guard let observed = observations[key] else { throw StageSwitchError.incomplete }
            step = "physical-window-classification"
            if let (target, landing) = measured, key == target {
                let frame = CGRect(x: landing.x, y: landing.y, width: landing.width, height: landing.height)
                func bounds(_ display: DisplayObservation) -> CGRect {
                    .init(x: display.frame.x, y: display.frame.y, width: display.frame.width, height: display.frame.height)
                }
                let edge = bounds(opening.display).intersection(frame)
                guard observed.id.pid == key.pid, observed.id.launch == key.birth, observed.id.number == key.number,
                      observed.frame == landing, observed.membership == native, !observed.minimized, observed.focus != key,
                      !edge.isNull, !edge.isEmpty, edge.width <= 8,
                      first.displays.allSatisfy({ $0.id == opening.display.id || bounds($0).intersection(frame).isEmpty })
                else { throw StageSwitchError.ownership }
                focuses.append(observed.focus)
                continue
            }
            let state: StageWindowState.Visibility
            do {
                state = try Self.classify(observed,claim:claims[key],home:native,display:opening.display,displays:first.displays,
                                          listedAtHome: keys.contains(key))
            } catch {
                if tracing {
                    // Preserve only this completed original observation. Native
                    // clear-min can finish before the Host classifies its result;
                    // a later re-query cannot distinguish that first rejection.
                    let claim = claims[key]
                    guardRejection = ["reason": "physical-window-classification",
                        "onscreen": observed.onscreen, "minimized": observed.minimized,
                        "membership": observed.membership, "home": native, "listedAtHome": keys.contains(key),
                        "claimBackend": claim?.backend.rawValue ?? "none", "claimMembership": claim?.member ?? 0,
                        "claimFrameMatches": claim.map { $0.frame == observed.frame } as Any? ?? NSNull(),
                        "frontFocusPresent": observed.focus != nil, "frontFocusPID": observed.focus?.pid ?? 0,
                        "frontFocusBirth": observed.focus?.birth ?? 0, "frontFocusWindow": observed.focus?.number ?? 0,
                        "frontFocusMatchesOriginal": observed.focus == key]
                }
                if (error as? StageSwitchError) == .incomplete, let transition, transition.results.isEmpty,
                   let metadata = transition.metadata, minimizationProofIsCurrent(transition),
                   Self.mayResampleMinimizationClassification(observed, claim: claims[key], home: native,
                       intent: transition.intent, lifetime: b.lifetime, before: lastStates[key], within: metadata) {
                    throw StageMinimizationClassificationPending(owner: owner, intent: transition.intent, metadata: metadata,
                        baselineSequence: transition.baselineSequence, window: key, lifetime: b.lifetime,
                        membership: observed.membership, frame: observed.frame)
                }
                throw error
            }
            // A user-minimized original can have no CG description row. Its
            // retained AX receiver still supplied the full independent physical
            // proof above, including actual minimization and bidirectional home
            // membership. An absent presentation row alone never creates a state.
            // A confirmed parked sliver can be below the presentation reader's ordinary size cutoff.
            // Its still-retained AX object, actual CG frame and bidirectional home membership were read above.
            states[key] = .init(window:key,lifetime:b.lifetime,frame:observed.frame,visibility:state,
                                hiddenSpaceID: state == .stageSpace ? observed.membership : nil)
            focuses.append(observed.focus)
        }
        let physicalReady = ProcessInfo.processInfo.systemUptime
        if tracing {
            let prior = lastStates
            func ordered(_ keys: Set<NativeSpaceWindow>) -> [NativeSpaceWindow] {
                keys.sorted { ($0.pid, $0.birth, $0.number) < ($1.pid, $1.birth, $1.number) }
            }
            func keyFacts(_ key: NativeSpaceWindow) -> [String: Any] {
                ["pid": key.pid, "birth": key.birth, "window": key.number]
            }
            func stateFacts(_ state: StageWindowState?) -> Any {
                guard let state else { return NSNull() }
                let validFrame = state.frame.geometry.isValid
                return ["visibility": state.visibility.rawValue, "lifetime": state.lifetime.uuidString,
                    "frameValid": validFrame,
                    "frame": validFrame ? [state.frame.x, state.frame.y, state.frame.width, state.frame.height] as Any : NSNull(),
                    "hiddenSpaceID": state.hiddenSpaceID.map { $0 as Any } ?? NSNull()] as [String: Any]
            }
            let observedKeys = ordered(Set(observedBindings.keys))
            let changed = ordered(Set(prior.keys).union(states.keys)).filter { prior[$0] != states[$0] }
            physicalBeforeClosing = ["capturedBeforeClosingValidation": true, "coordinatorValidated": false,
                "physicalObservationCount": focuses.count, "physicalKeys": observedKeys.prefix(64).map(keyFacts),
                "physicalKeysTruncated": observedKeys.count > 64, "stateCount": states.count, "lastStateCount": prior.count,
                "statesEqualLastStates": states == prior,
                "matchingStateCount": states.filter { prior[$0.key] == $0.value }.count,
                "changedStateCount": changed.count, "changedStatesTruncated": changed.count > 8,
                "changedStates": changed.prefix(8).map { key -> [String: Any] in
                    ["key": keyFacts(key), "previous": stateFacts(prior[key]), "current": stateFacts(states[key])]
                },
                "focuses": focuses.prefix(64).map { $0.map { keyFacts($0) as Any } ?? NSNull() },
                "focusesTruncated": focuses.count > 64, "distinctFocusCount": Set(focuses).count]
        }
        step = "closing-roster"; reading = nil
        let closingRead: DesktopSnapshot?
        var boundClosing: CurrentDesktopWindows.BoundDirectoryRead?
        if let boundRequest, let metadata {
            // The real global focus is never inferred from an omitted directory
            // row. An external/nil endpoint uses the unchanged full focus path.
            if Set(focuses).count == 1, focuses.first.flatMap({ $0 }).map({ bindings[$0] != nil }) != true {
                try requireFullDirectory()
            }
            guard boundContextCurrent(), let fresh = await feed.readBoundWindows(boundRequest, within: metadata,
                current: boundContextCurrent), fresh.snapshot.scopes == first.scopes,
                fresh.snapshot.displays == first.displays, fresh.snapshot.separateSpaces == first.separateSpaces
            else { try requireFullDirectory() }
            boundClosing = fresh; closingRead = fresh.snapshot
        } else { closingRead = await feed.readAfterAction(within: metadata) }
        guard current?() != false else { throw StageSwitchError.interrupted }
        guard let last = closingRead else { throw StageSwitchError.interrupted }
        if boundRequest != nil && !boundContextCurrent() { try requireFullDirectory() }
        // A closing directory miss cannot conceal a physical change. The only
        // later focus allowed here is the original writer's confirmed readback
        // tied to this same whole-group sequence.
        if states == heldStates, Set(focuses).count == 1,
           focuses.allSatisfy({ $0 == heldFocus }), let pending = idleCatalogUnavailable(last) {
            step = "idle-closing-catalog-incomplete"; rejectedRoster = last
            throw pending
        }
        guard unchanged(),
              let closing = try? await roster(last, access: access, rejected: {
                  rosterRejection = $0; rejectedRoster = last
              }, metrics: tracing ? { closingRosterMetrics = $0 } : nil,
                 transitionTopology: transition?.topology.fingerprint, candidate: candidate?.0,
                 boundWindows: boundRequest.map(Set.init), current: unchanged), unchanged(), closing.1 == keys,
              first.revision < last.revision, last.displays == first.displays, closing.0.current == opening.current,
              last.topologyFingerprint == first.topologyFingerprint, Set(focuses).count == 1 else { throw StageSwitchError.interrupted }
        if boundRequest != nil && !boundContextCurrent() { try requireFullDirectory() }
        let focus = focuses[0]
        // A nil numbered focus can describe either a real Finder desktop or an
        // application's supported but empty AXFocusedWindow. A handoff needs
        // the same independently identified endpoint for every retained receiver.
        let observedEndpoint = observations.values.first?.nativeFocusEndpoint
        let endpoint = observations.values.allSatisfy { $0.nativeFocusEndpoint == observedEndpoint } ? observedEndpoint : nil
        if transition != nil, endpoint == nil { throw StageSwitchError.incomplete }
        if transition?.metadata?.purpose == .hide, case let .finderDesktop(pid, birth) = endpoint {
            guard StageHostAccess.confirmsFinderHandoff(pid: pid, birth: birth) else { throw StageSwitchError.incomplete }
        }
        let focuslessApplication: StageFocuslessApplication?
        if focus == nil, states.values.contains(where: { $0.visibility == .minimized }) {
            focuslessApplication = observations.values.first?.focuslessApplication
            guard observations.values.allSatisfy({ $0.focuslessApplication == focuslessApplication })
            else { throw StageSwitchError.interrupted }
        } else { focuslessApplication = nil }
        step = "focused-window-scope"; reading = focus
        var foreign: StageGroupScope?
        if let focus {
            var controlled = Set(authorizedLifetimes.keys).union(bindings.keys).union(claims.keys).union(leases.keys)
            if let candidate { controlled.insert(candidate.0) }
            if let local = states[focus] {
                guard local.visibility == .visible else { throw StageSwitchError.incomplete }
            } else if !controlled.contains(focus),
                      Self.confirmsUnmanagedLocalFocus(focus, in: scope, first: first, last: last) {
                // The real foreground identity remains in the sample. It gains
                // no lifetime, visibility claim, write lease or group membership.
            } else if !controlled.contains(focus),
                      first.windows.allSatisfy({ $0.metadata?.number != focus.number }),
                      last.windows.allSatisfy({ $0.metadata?.number != focus.number }) {
                let actual = try await Self.unlistedFocus(focus, in: scope, first: first, last: last,
                    controlled: controlled, observations: Array(observations.values)) { key, homes in
                    try await Task.detached(priority: .userInitiated) {
                        try access.unmanagedFocusedSurface(key, homes: homes)
                    }.value
                }
                guard unchanged() else { throw StageSwitchError.interrupted }
                if actual != scope {
                    guard actual.display != scope.display else { throw StageSwitchError.incomplete }
                    foreign = actual
                }
            } else {
                foreign = try Self.foreignFocus(focus, outside: scope, first: first, last: last) { try access.currentSurface($0, home: $1) }
            }
        }
        guard current?() != false else { throw StageSwitchError.interrupted }
        sequence += 1
        let stacking = last.windows.sorted { ($0.metadata?.frontToBack ?? .max) < ($1.metadata?.frontToBack ?? .max) }
            .compactMap(DesktopWindowKey.init).map { NativeSpaceWindow(pid: $0.pid, birth: $0.birth, number: $0.number) }
            .filter { states[$0]?.visibility == .visible }
        let sample = StageWindowSample(scope:scope,generation:generation,sequence:sequence,
            workArea:.init(x:opening.display.frame.x+usable.x,y:opening.display.frame.y+usable.y,width:usable.width,height:usable.height),
            windows:states,focus:focus,nativeID:native,foreignFocusScope:foreign,frontToBack:stacking,
            focuslessApplication:focuslessApplication,nativeFocusEndpoint:endpoint)
        if let transition {
            guard minimizationProofIsCurrent(transition), transition.results.count < 2 else { throw StageSwitchError.interrupted }
            transition.results.append((sample, last))
        } else if candidate == nil && measured == nil {
            let previousAppearances = lastAppearances
            let restoredOriginals: [NativeSpaceWindow: StageWindowState]
            if let value = completedSelection, value.owner == owner, self.owner == owner.backend,
               releaseInput == nil, value.pending == nil, !value.written,
               bindings == value.bindings, Set(leases.keys) == value.leases,
               directoryWriteRevision == value.writeRevision,
               lastSample?.sequence == value.baseline.sequence, lastStates == value.baseline.windows,
               sample.scope == value.baseline.scope, sample.generation == value.baseline.generation,
               sample.nativeID == value.baseline.nativeID, sample.workArea == value.baseline.workArea,
               sample.windows == value.states, sample.focus == value.focus, sample.foreignFocusScope == nil,
               feed.hasCurrentR4Selection, value.input == NativeSelectionPermit.inputCounters() {
                restoredOriginals = value.states
            } else { restoredOriginals = [:] }
            lastAppearances = feed.confirmGroupLifetimes(previous: lastSample, current: sample, inventory: last,
                previousAppearances: lastAppearances, enrolled: authorizedLifetimes,
                restoredOriginals: restoredOriginals)
            if let plan = pendingDeparture, let previous = lastSample, previous.sequence > plan.after,
               let opening = lastSnapshot, let gallery = feed.stageGallery {
                pendingDeparture = nil
                let stable = lastAppearances.filter { previousAppearances[$0.key] == $0.value }
                for group in feed.groups.groups(in:scope) where group.id != plan.target &&
                    group.members.contains(where: { states[$0.windowHint]?.visibility == .visible }) {
                    departures[group.id] = nil
                    guard let captured = StageGroupDeparture.read(group:group,first:previous,second:sample,
                        opening:opening,closing:last,appearances:stable,authorized:authorizedLifetimes) else { continue }
                    remember(captured, in: last, feed: feed)
                }
                departures = departures.filter { gallery.retains($0.value) }
            }
            lastSnapshot = last; lastStates = states; lastSample = sample
            if presentationInput == NativeSelectionPermit.inputCounters() {
                departureObservation = (sample.sequence, first, bindings, presentationInput, directoryWriteRevision)
            }
        }
        // The initial full read of an already enrolled foreground selection is
        // immediately followed by its first HIDE/SHOW preflight. Its closing can
        // supply that opening, too. The feed requires the same active selection;
        // idle/initial-binding/special reads cannot publish this offer, and the preflight
        // still reads every original physically and obtains a new closing.
        let selectionClosing = !initialAttempt && candidate == nil && measured == nil && transition == nil &&
            coordinatedOpening == nil && releaseInput == nil && metadata?.purpose == .witness &&
            heldPreparationCurrent?() != false
        // Continuation settlement opens a fresh read-only visibility scope.
        // Its first complete D1-P1-D2 can supply D2 to the adjacent P2-D3 in
        // that same scope, without borrowing the earlier HIDE's write permit.
        let readOnlyClosing = allowsBoundary && coordinatedOpening == nil && feed.hasCurrentR4Selection &&
            metadata.map { ($0.purpose == .hide || $0.purpose == .show) && postWriteScope?.metadata != $0 } == true
        if allowsBoundary || selectionClosing, let metadata,
           let state = directoryReadState(owner: owner, within: metadata,
                requiringPostWrite: !selectionClosing && !readOnlyClosing),
           let token = feed.retainClosingDirectory(last, within: metadata, boundRead: boundClosing) {
            closingDirectory = .init(token: token, state: state)
        }
        if boundClosing != nil { boundOpeningPolicy.reset() }
        IndependentStageTrace.record("witness-read-completed", ["sequence": sequence, "windows": states.count,
            "managed": states.values.filter(mayManage).count, "roster": keys.count,
            "focusPID": focus?.pid ?? 0, "focusWindow": focus?.number ?? 0,
            "focusLocal": focus.map { states[$0] != nil } ?? false, "foreignFocus": foreign != nil,
            "durationMS": (ProcessInfo.processInfo.systemUptime - readStarted) * 1000 + fallbackMS,
            "boundFallbackMS": fallbackMS,
            "unchangedPermitTiming": unchangedPermitTiming(),
            "openingRosterMetrics": openingRosterMetrics ?? [:], "closingRosterMetrics": closingRosterMetrics ?? [:],
            "openingDirectoryMS": (directoryReady - readStarted) * 1000,
            "sharedOpeningDirectory": sharedOpening != nil,
            "inheritedOpeningDirectory": sharedOpening != nil && boundary?.inheritedMetadata != nil,
            "preparedInitialDirectory": preparedOpening != nil,
            "boundDirectory": boundClosing != nil,
            "directFullAfterBoundMisses": directFull,
            "bindingMS": (bindingsReady - directoryReady) * 1000,
            "physicalWindowsMS": (physicalReady - bindingsReady) * 1000,
            "closingDirectoryMS": (ProcessInfo.processInfo.systemUptime - physicalReady) * 1000])
        completed = true
        return sample
    }

    func cancelArrivals(unlessFocusedPID pid: Int32? = nil) {
        discardDirectoryBoundary()
        // Unconditional cancellation is an owner/lifecycle boundary. A normal
        // application activation only changes which source can watch creation.
        if pid == nil { selectionContinuation = nil }
        if pid == nil || observedArrival?.notice.key.pid != pid { observedArrival = nil }
        if pid == nil || arrivalFocusedSource?.pid != pid { arrivalFocusedSource = nil }
        if let pid, arrivalAttempt?.pid == pid { return }
        cancelCreationWatch()
    }

    private func cancelCreationWatch() {
        // This epoch cancels an asynchronous subscription, not the original
        // windows. Our own cross-application focus also retires the old watch.
        arrivalEpoch &+= 1
        arrivalAttempt = nil
        if let watch = arrivalWatch {
            arrivalWatch = nil
            watch.monitor.endCreation(watch.token)
        }
    }

    /// The app observer already owns this real focus notification. Remember its
    /// exact enrolled receiver without altering the preceding physical sample.
    func observeArrivalFocus(_ key: DesktopWindowKey?, original: AXUIElement?) {
        arrivalFocusedSource = nil
        guard let key, let original else { return }
        let source = NativeSpaceWindow(pid: key.pid, birth: key.birth, number: key.number)
        guard let binding = bindings[source], !binding.readOnly,
              authorizedLifetimes[source] == binding.lifetime,
              binding.monitor.matchesRetainedReceiver(original), lastSample?.windows[source]?.visibility == .visible else { return }
        arrivalFocusedSource = source
    }

    var hasObservedArrival: Bool {
        guard let event = observedArrival else { return false }
        return event.current() && (0...5).contains(ProcessInfo.processInfo.systemUptime - event.notice.received)
    }

    /// Capture the original AXCreated object synchronously, while its registered
    /// owner and active-group context still exist. No catalogue row can call this.
    func observeCreatedWindow(_ notice: IndependentStageMinimizeObserver.CreatedWindow, in store: StageGroupStore,
                             owner: StageEngineOwner, current: @escaping @MainActor () -> Bool) -> Bool {
        let key = NativeSpaceWindow(pid: notice.key.pid, birth: notice.key.birth, number: notice.key.number)
        guard current(), owner.backend == .spaces, owner.generation == generation, let sample = lastSample,
              sample.generation == generation, bindings[key] == nil,
              !sample.windows.keys.contains(where: { $0.number == key.number }) else { return false }
        let originals = bindings.filter { source, binding in
            guard source.pid == key.pid, source.birth == key.birth, !binding.readOnly,
                  authorizedLifetimes[source] == binding.lifetime,
                  sample.windows[source]?.lifetime == binding.lifetime,
                  let original = notice.original(.init(pid: source.pid, birth: source.birth, number: source.number))
            else { return false }
            return binding.monitor.matchesRetainedReceiver(original)
        }
        guard !originals.isEmpty else { return false }
        // A real creation notice from a retained original invalidates the
        // transaction even if focus changes again and cancelArrivals clears
        // the notice before the next primitive. Group admission remains separate.
        selectionContinuation = nil
        guard let active = store.groups(in: scope).first(where: { $0.verifiedActive == true }) else { return false }
        var sources = active.members.map(\.windowHint).filter { $0.pid == key.pid && $0.birth == key.birth }
        if let focused = arrivalFocusedSource, let index = sources.firstIndex(of: focused) {
            sources.remove(at: index); sources.insert(focused, at: 0)
        }
        for source in sources {
            guard let binding = originals[source],
                  let baseline = store.observedCreationBaseline(sample, source: source) else { continue }
            observedArrival = .init(notice: notice, baseline: baseline, source: binding.monitor, owner: owner, current: current)
            IndependentStageTrace.record("created-window-notice-retained", ["pid": key.pid, "window": key.number,
                "source": source.number, "sampleFocus": sample.focus?.number ?? 0, "generation": generation.uuidString])
            return true
        }
        return false
    }

    /// Only the original focused member of the already-active, explicitly enrolled group can
    /// start a read-only creation subscription. Unsupported AX notifications give no admission.
    func armArrivals(in store: StageGroupStore, authorized: [NativeSpaceWindow: UUID],
                     current: @MainActor () -> Bool) async {
        discardDirectoryBoundary()
        guard current(), let sample = lastSample, let baseline = store.arrivalBaseline(sample),
              let source = bindings[baseline.source], !source.readOnly, authorized[baseline.source] == source.lifetime else {
            cancelArrivals(); return
        }
        if let watch = arrivalWatch, watch.source == baseline.source,
           Self.retainsArrivalBaseline(watch.baseline, latest: sample, in: store, generation: generation,
               subscriptionCurrent: watch.monitor.retainsCreation(watch.token)) { return }
        cancelCreationWatch()
        let epoch = arrivalEpoch, token = UUID()
        arrivalAttempt = baseline.source
        do { try source.monitor.beginCreation(token) }
        catch { arrivalAttempt = nil; return }
        guard current(), epoch == arrivalEpoch, store.directory.hasSameWindowGroups(as: baseline.directory, in: scope) else {
            source.monitor.endCreation(token); return
        }
        arrivalWatch = .init(token: token, monitor: source.monitor, baseline: baseline)
    }

    /// A complete idle read may already see the newly created window's real focus.
    /// That does not replace the subscription's original focused source. The AX
    /// creation watch still proves the event and its focus path; this only keeps
    /// its unchanged old roster available for the two candidate physical reads.
    static func retainsArrivalBaseline(_ baseline: StageGroupStore.ArrivalBaseline,
                                       latest: StageWindowSample?, in store: StageGroupStore,
                                       generation: UUID, subscriptionCurrent: Bool = true) -> Bool {
        let original = baseline.sample
        guard subscriptionCurrent, let latest, original.generation == generation, latest.generation == generation,
              original.scope == latest.scope, original.nativeID == latest.nativeID,
              original.workArea == latest.workArea, original.sequence <= latest.sequence,
              original.windows == latest.windows,
              baseline.requiresCreatedFocus || original.focus == baseline.source,
              original.windows[baseline.source]?.visibility == .visible,
              store.activeGroup(in: original.scope) == baseline.group,
              store.directory.hasSameWindowGroups(as: baseline.directory, in: original.scope) else { return false }
        return true
    }

    /// An AX creation notice is not admission: its unowned receiver may already
    /// have disappeared or never become an ordinary window. Only this initial
    /// read may be deferred. The caller must still prove the complete original
    /// group, and failures in the full candidate observations or commit propagate.
    static func consumeCandidateArrival<Receiver>(receiver: () throws -> Receiver?,
        record: (Receiver) async throws -> Bool) async throws -> Bool {
        let candidate: Receiver?
        do { candidate = try receiver() }
        catch {
            IndependentStageTrace.record("created-window-candidate-unavailable", ["reason": String(reflecting: error)])
            return false
        }
        guard let candidate else { return false }
        return try await record(candidate)
    }

    /// Called only from the idle read lane. Provisional reads cannot authorize or publish a target.
    func consumeArrival(in store: StageGroupStore, owner: StageEngineOwner, current: @MainActor () -> Bool) async throws -> Bool {
        discardDirectoryBoundary()
        if let event = observedArrival {
            observedArrival = nil
            if current(), event.current(), event.owner == owner,
               (0...5).contains(ProcessInfo.processInfo.systemUptime - event.notice.received),
               Self.retainsArrivalBaseline(event.baseline, latest: lastSample, in: store, generation: generation),
               bindings[event.baseline.source]?.monitor === event.source {
                if try await Self.consumeCandidateArrival(receiver: {
                    try event.source.createdWindow(original: event.notice.element, number: event.notice.key.number)
                }, record: { receiver in
                    try await recordArrival(receiver, since: event.baseline, in: store, owner: owner,
                        current: { current() && event.current() })
                }) { return true }
            }
        }
        guard let watch = arrivalWatch, current(), owner.generation == generation,
              Self.retainsArrivalBaseline(watch.baseline, latest: lastSample, in: store, generation: generation),
              let source = bindings[watch.source], source.monitor === watch.monitor, !source.readOnly,
              source.lifetime == watch.baseline.sample.windows[watch.source]?.lifetime,
              authorizedLifetimes[watch.source] == source.lifetime else { return false }
        let baseline = watch.baseline
        let epoch = arrivalEpoch
        return try await Self.consumeCandidateArrival(receiver: { try watch.monitor.nextCreation(watch.token) }, record: { monitor in
            guard current(), epoch == arrivalEpoch,
                  monitor.id.pid == watch.source.pid, monitor.id.launch == watch.source.birth else { throw StageSwitchError.ownership }
            return try await recordArrival(monitor, since: baseline, in: store, owner: owner,
                                           current: { current() && epoch == self.arrivalEpoch })
        })
    }

    private func recordArrival(_ monitor: StageHostWindow, since baseline: StageGroupStore.ArrivalBaseline,
                               in store: StageGroupStore, owner: StageEngineOwner,
                               current: @MainActor () -> Bool) async throws -> Bool {
        guard let feed, current(), owner.generation == generation,
              monitor.id.pid == baseline.source.pid, monitor.id.launch == baseline.source.birth else {
            throw StageSwitchError.ownership
        }
        let key = NativeSpaceWindow(pid: monitor.id.pid, birth: monitor.id.launch, number: monitor.id.number)
        let desktopKey = DesktopWindowKey(pid: key.pid, birth: key.birth, number: key.number)
        guard bindings[key] == nil, await feed.readAfterAction() != nil, current(),
              let lifetime = feed.lifetime(of: desktopKey) else { throw StageSwitchError.interrupted }
        let binding = Binding(lifetime: lifetime, monitor: monitor, readOnly: true)
        let first = try await read(scope, owner: owner, candidate: (key, binding))
        guard current(), feed.lifetime(of: desktopKey) == lifetime else { throw StageSwitchError.interrupted }
        // A background created window supplies no reason to take its focus. The
        // original focused-source subscription may still handle that other case.
        if baseline.requiresCreatedFocus, first.focus != key { return false }
        let second = try await read(scope, owner: owner, candidate: (key, binding))
        guard current(), feed.lifetime(of: desktopKey) == lifetime else { throw StageSwitchError.interrupted }
        try store.recordCreatedWindow(key, since: baseline, first: first, second: second,
                                      placement: feed.stageEngine.layoutPreferences?.newWindow ?? .newWorkspace)
        bindings[key] = binding
        IndependentStageTrace.record("created-window-arrival-recorded", ["pid": key.pid, "window": key.number,
            "source": baseline.source.number, "sampleFocus": baseline.sample.focus?.number ?? 0,
            "createdFocusRequired": baseline.requiresCreatedFocus, "focus": second.focus?.number ?? 0])
        cancelArrivals()
        return true
    }

    static func mayResampleMinimizationClassification(_ o: StageWindowPhysicalObservation, claim: VisibilityClaim?, home: UInt64,
        intent: StageWindowMinimization, lifetime: UUID, before: StageWindowState?, within metadata: StageMetadataReadScope) -> Bool {
        guard metadata.purpose == .hide, let before, let claim, claim.backend == .spaces,
              before.window == intent.window, before.lifetime == intent.lifetime, lifetime == intent.lifetime,
              before.visibility == .minimized, before.hiddenSpaceID == nil,
              o.id.pid == intent.window.pid, o.id.launch == intent.window.birth, o.id.number == intent.window.number,
              claim.member > 0, claim.member != home, o.membership == claim.member, !o.minimized,
              claim.frame == before.frame, o.frame == claim.frame else { return false }
        return o.onscreen || o.focus == intent.window
    }

    static func classify(_ o: StageWindowPhysicalObservation, claim: VisibilityClaim?, home: UInt64,
                         display: DisplayObservation, displays: [DisplayObservation],
                         listedAtHome: Bool = true) throws -> StageWindowState.Visibility {
        let rect = CGRect(x:o.frame.x,y:o.frame.y,width:o.frame.width,height:o.frame.height)
        func bounds(_ d: DisplayObservation) -> CGRect { .init(x:d.frame.x,y:d.frame.y,width:d.frame.width,height:d.frame.height) }
        if let claim {
            guard !o.minimized, claim.member == o.membership, claim.frame == o.frame else { throw StageSwitchError.ownership }
            if claim.backend == .spaces {
                guard claim.member > 0, claim.member != home, !o.onscreen, o.focus != .init(pid: o.id.pid, birth: o.id.launch, number: o.id.number)
                else { throw StageSwitchError.incomplete }
                return .stageSpace
            }
            let exposed = bounds(display).intersection(rect)
            // Independent upper bound for the physical remainder. Rust additionally verifies the actual corner
            // shield/zone and the live input tap; its classification alone cannot qualify this geometry.
            guard o.membership == home, !exposed.isEmpty, min(exposed.width,exposed.height) <= 8,
                  max(exposed.width,exposed.height) <= StageWindowState.maximumParkedExtent,
                  displays.allSatisfy({ $0.id == display.id || bounds($0).intersection(rect).isEmpty })
            else { throw StageSwitchError.incomplete }
            return .parked
        }
        guard o.membership == home else { throw StageSwitchError.ownership }
        if o.minimized {
            guard !o.onscreen else { throw StageSwitchError.incomplete }
            return .minimized
        }
        guard listedAtHome, o.onscreen, bounds(display).contains(rect),
              displays.allSatisfy({ $0.id == display.id || bounds($0).intersection(rect).isEmpty })
        else { throw StageSwitchError.incomplete }
        return .visible
    }

    func expectVisibility(_ c: StageWindowCommand, nativeID: UInt64, frame: SurfaceRect?) {
        discardDirectoryBoundary()
        guard c.scope == scope, c.generation == generation, let b = bindings[c.before.window], b.lifetime == c.before.lifetime,
              let owner, let frame else { return }
        if c.action == .hide { claims[c.before.window] = .init(backend:owner,frame:frame,member:nativeID) }
        if c.action == .show {
            claims.removeValue(forKey:c.before.window)
            feed?.stageGallery?.cancelPendingPicture(c.before.window, lifetime: c.before.lifetime)
        }
        if owner == .spaces, !c.restoring,
           (c.action == .hide && c.before.visibility == .visible) || (c.action == .show && c.before.visibility == .stageSpace) {
            let expectedPurpose: StageMetadataReadScope.Purpose = c.action == .hide ? .hide : .show
            let scopes = metadataScopes.filter { $0.key.purpose == expectedPurpose &&
                $0.value.generation == c.generation && hasMetadataReadScope($0.key, owner: $0.value) }
            if scopes.count == 1, let active = scopes.first { postWriteScope = (active.key, active.value) }
        }
    }

    func confirmsSystemReturn(_ returned: StageWindowReturn) async -> Bool {
        let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
        let boundLifetime = tracing ? bindings[returned.original.window]?.lifetime : nil
        let boundHome = tracing ? home : nil
        var phase = "binding", completed = false, homeReturned: Bool?
        var rejectedReads = [[String: Any]](), departurePresent: Bool?, departureMatches: Bool?, exitedMatches: Bool?
        var departureError: String?, exitedError: String?
        var nativeFrame: SurfaceRect?
        defer {
            if tracing {
                let frame = returned.original.frame
                let values = [frame.x, frame.y, frame.width, frame.height]
                var facts: [String: Any] = ["step": phase, "completed": completed,
                    "pid": returned.original.window.pid, "birth": returned.original.window.birth,
                    "window": returned.original.window.number, "lifetime": returned.original.lifetime.uuidString,
                    "display": returned.scope.display.uuidString, "homeUUID": returned.scope.nativeSpace.uuidString,
                    "homeRecord": returned.nativeID, "scopeMatches": returned.scope == scope,
                    "expectedFrame": values.map { $0.isFinite ? $0 as Any : NSNull() },
                    "expectedFrameFinite": values.allSatisfy(\.isFinite),
                    "originalVisibility": returned.original.visibility.rawValue,
                    "allowMinimized": returned.original.visibility == .minimized,
                    "boundLifetime": boundLifetime.map { $0.uuidString as Any } ?? NSNull(),
                    "boundHomeRecord": boundHome.map { $0.record as Any } ?? NSNull(),
                    "boundHomeUUID": boundHome.map { $0.uuid.uuidString as Any } ?? NSNull(),
                    "boundHomeDisplay": boundHome.map { $0.display as Any } ?? NSNull(),
                    "homeReturned": homeReturned.map { $0 as Any } ?? NSNull(),
                    "rejectedReads": rejectedReads,
                    "departurePresent": departurePresent.map { $0 as Any } ?? NSNull(),
                    "departureMatches": departureMatches.map { $0 as Any } ?? NSNull(),
                    "exitedMatches": exitedMatches.map { $0 as Any } ?? NSNull()]
                if let nativeFrame {
                    facts["nativeFullScreenReturnFrame"] = [nativeFrame.x, nativeFrame.y, nativeFrame.width, nativeFrame.height]
                }
                if let departureError { facts["departureErrorType"] = departureError }
                if let exitedError { facts["exitedErrorType"] = exitedError }
                IndependentStageTrace.record("system-return-witness", facts)
            }
        }
        guard returned.scope == scope, let home, UInt64(home.record) == returned.nativeID,
              let binding = bindings[returned.original.window], binding.lifetime == returned.original.lifetime else { return false }
        let rejected: ((String, [String: Any]) -> Void)?
        if tracing {
            rejected = { step, facts in
                guard rejectedReads.count < 4 else { return }
                var facts = facts; facts["step"] = step
                rejectedReads.append(facts)
            }
        } else { rejected = nil }
        phase = "returned-home"
        let returnedHome: Bool
        if let native = nativeFullScreenReturn,
           native.permits(returned, current: nativeFullScreenReturnCurrent?() == true,
               source: retainedMemberIdentity(native.source.window, owner: native.owner),
               member: retainedMemberIdentity(returned.original.window, owner: native.owner)) {
            // Core reaches this reader only after the original worker is
            // positively terminal. Its terminal status is not the return proof:
            // both original AX/CG samples must independently agree at home, and
            // Core's second confirmation must retain that exact measured frame.
            phase = "native-fullscreen-returned-home"
            nativeFrame = binding.monitor.returnedFullScreenFrame(home: home, rejected: rejected)
            returnedHome = nativeFullScreenReturn?.record(nativeFrame, for: returned.original.window) == true
        } else {
            returnedHome = binding.monitor.returnedHome(home: home, frame: returned.original.frame,
                allowMinimized: returned.original.visibility == .minimized, rejected: rejected)
        }
        homeReturned = returnedHome
        if returnedHome { completed = true; return true }
        phase = "departure"
        let closed: StageWindowDeparture?
        do { closed = try binding.monitor.departure() }
        catch {
            closed = nil
            if tracing { departureError = String(reflecting: type(of: error)) }
        }
        departurePresent = closed != nil
        if let closed, closed.window == returned.original.window, closed.lifetime == returned.original.lifetime {
            departureMatches = true; completed = true; return true
        }
        departureMatches = false
        phase = "exited"
        let gone: [StageWindowDeparture]?
        do {
            gone = try await StageWindowDeparture.exited(pid: returned.original.window.pid,
                bound: [returned.original.window: returned.original.lifetime])
        } catch {
            gone = nil
            if tracing { exitedError = String(reflecting: type(of: error)) }
        }
        let exited = gone?.contains { $0.window == returned.original.window && $0.lifetime == returned.original.lifetime } == true
        exitedMatches = exited; completed = exited
        return exited
    }

    func ordinary(_ c: StageWindowCommand, valid: @escaping @MainActor () -> Bool) async throws {
        try await ordinary(c, coordinatedReadback: false, valid: valid)
    }

    func ordinary(_ c: StageWindowCommand, coordinatedReadback: Bool,
                  valid: @escaping @MainActor () -> Bool) async throws {
        try await ordinary(c, coordinatedReadback: coordinatedReadback, expectedFocus: nil, valid: valid)
    }

    func ordinary(_ c: StageWindowCommand, coordinatedReadback: Bool, expectedFocus: NativeSpaceWindow?,
                  valid: @escaping @MainActor () -> Bool) async throws {
        discardDirectoryBoundary()
        if let expectedFocus {
            guard c.action == .focus, lastSample?.focus == expectedFocus, lastSample?.foreignFocusScope == nil
            else { throw StageSwitchError.interrupted }
        }
        let (binding, focusScope) = try ordinaryReceiver(c)
        guard valid() else { throw UnsubmittedStageOrdinaryCommand(owner: binding.monitor.engineOwner, command: c) }
        try await binding.monitor.perform(c, scope: focusScope, coordinatedReadback: coordinatedReadback,
                                    expectedFocus: expectedFocus, current: valid)
    }

    func focusVisibleMember(_ identity: RetainedMemberIdentity, group: UUID, member: UUID, owner: StageEngineOwner,
                            baseline: StageWindowSample, focused: NativeSpaceWindow,
                            current: @escaping @MainActor () -> Bool) throws -> Bool {
        guard current(), let original = visibleMemberFocusBaseline(identity, owner: owner),
              original.sample.sequence == baseline.sequence, original.focus == focused,
              let state = baseline.windows[identity.window] else { return false }
        let command = StageWindowCommand.visibleFocus(group: group, member: member, generation: generation,
            scope: scope, nativeID: baseline.nativeID, before: state)
        discardDirectoryBoundary()
        let (binding, focusScope) = try ordinaryReceiver(command)
        let confirmed = try binding.monitor.focusVisibleMember(command, scope: focusScope, expectedFocus: focused, current: current)
        if confirmed { visibleMemberFocus = (baseline.sequence, identity.window) }
        return confirmed
    }

    private func ordinaryReceiver(_ c: StageWindowCommand, continuedState: StageWindowState? = nil) throws -> (Binding, OrdinaryFocusScope) {
        guard c.scope == scope, c.generation == generation, let b = bindings[c.before.window], !b.readOnly, b.lifetime == c.before.lifetime,
              (continuedState ?? lastStates[c.before.window]) == c.before, c.before.visibility == .visible, let home, let snapshot = lastSnapshot,
              let order = snapshot.scopes.first(where: { $0.displayID == display })?.records,
              let physical = snapshot.displays.first(where: { $0.id == display }),
              let focusScope = OrdinaryFocusScope(display:display,topology:snapshot.topologyFingerprint,order:order,
                  physicalDisplay:physical,separateSpaces:snapshot.separateSpaces), focusScope.desktop == home
        else { throw StageSwitchError.interrupted }
        return (b, focusScope)
    }

    func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                         currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext? {
        guard scope == self.scope, available(), let feed,
              let area = feed.stageEngine.automaticLayoutArea(in: scope, currentWorkArea: currentWorkArea),
              let preferences = feed.stageEngine.layoutPreferences else { return nil }
        var constraints = [NativeSpaceWindow: StageWindowLayoutConstraint]()
        for key in windows {
            guard let binding = bindings[key], !binding.readOnly, authorizedLifetimes[key] == binding.lifetime,
                  let constraint = try binding.monitor.layoutConstraint(preferences: preferences, area: area) else { return nil }
            constraints[key] = constraint
        }
        guard available() else { throw StageSwitchError.interrupted }
        return .init(area: area, windows: constraints)
    }
}
