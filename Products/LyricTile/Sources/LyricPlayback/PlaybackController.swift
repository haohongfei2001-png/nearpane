import Foundation
import LyricCore

/// Four native-player adapters, source arbitration, real clock anchors and
/// readback-confirmed transport. It never publishes test media or starts audio.
public actor PlaybackController {
    private let apple = AppleEventClient()
    private let remote: MediaRemoteClient
    private let artworkLoader: ArtworkLoader
    private let cachedArtwork: @Sendable (String) async -> Data?
    private let currentSourceProcessStart: @Sendable (Int32) async -> UInt64
    private var continuations: [UUID: AsyncStream<PlaybackSnapshot>.Continuation] = [:]
    private var snapshot: PlaybackSnapshot = .empty
    private var running = false
    private var sleeping = false
    private var lifecycle = UUID()
    private var observationEpoch: UInt64 = 0
    private var sourceRevision: UInt64 = 0
    private var reconciliationRevision: UInt64 = 0
    private var preferred: PlayerID?
    private var loopTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var observer: PlaybackEnvironmentObserver?
    private var processes: [PlayerID: PlayerProcess] = [:]
    private var observations: [PlayerID: PlayerObservation] = [:]
    // The source stream and a health read can finish in either order.
    // Revisions identify the freshest accepted observation for each player,
    // independently of cache/publication and source-ownership revisions.
    private var nextObservationRevision: UInt64 = 0
    private var observationRevisions: [PlayerID: UInt64] = [:]
    private var errors: [PlayerID: PlaybackError] = [:]
    private var due: [PlayerID: TimeInterval] = [:]
    private var lastPlayingTransition: [PlayerID: UInt64] = [:]
    private var newProcessAwaitingObservation: [PlayerID: UInt64] = [:]
    private var transitionCounter: UInt64 = 0
    private var tracker = PlaybackSelectionTracker()
    private var currentSource: MediaRemotePayload?
    private var sourcePIDStart: UInt64 = 0
    private var currentReadDue: TimeInterval = 0
    private var streamRetryAt: TimeInterval = 0
    private var streamFailures = 0
    private var inTick = false
    private var commandBusy = false
    private var reconnectID: UUID?
    // A confirmed seek side effect is different from a delayed/missing
    // acknowledgement. Only the former disables seeking for this recording.
    private var seekResumesPlayback = false
    private var artworkAttempts: [String: TimeInterval] = [:]
    private var artworkRequest: String?
    private var artworkRequestID: UUID?
    private var qualifications = ClockQualifications()
    private var systemBuild = "unknown"
    private var commandTrace: [TransportTrace] = []
    private var remoteClocks: [PlayerID: RemoteClockContinuity] = [:]
    private var pauseRecoveryPermit: PauseRecoveryPermit?

    #if DEBUG
    /// Replaces only external I/O for command regression tests. The production
    /// controller, source selection and recovery sequence remain under test.
    struct VerificationTransport: Sendable {
        var read: @Sendable (PlayerProcess) async throws -> PlayerObservation
        var send: @Sendable (TransportCommand, PlayerProcess) async throws -> Void
        var pauseIfSameRecording: @Sendable (PlayerObservation, PauseRecoveryPermit) async throws -> Void
        var wait: @Sendable (Int) async throws -> Void
    }
    private var verificationTransport: VerificationTransport?
    #endif

    // Host supplies its installed, signature-checked official package directory.
    // Standalone builds keep their bundled helper layout.
    public init(helperDirectory: URL? = nil) {
        remote = MediaRemoteClient(directory: helperDirectory)
        let loader = ArtworkLoader()
        artworkLoader = loader
        cachedArtwork = { key in await loader.cached(key) }
        currentSourceProcessStart = { pid in await PlayerEnvironment.processStart(pid) }
    }

    #if DEBUG
    /// Isolated source regression: feed synthetic observations through the real
    /// reconciler and suspend its cache boundary without starting native players,
    /// pollers, helpers or transport. The fixture cache supplies the artwork.
    init(verificationArtworkCache: (@Sendable (String) async -> Data?)?,
         verificationProcessStart: @escaping @Sendable (Int32) async -> UInt64 = { _ in 0 },
         verificationTransport: VerificationTransport? = nil) {
        remote = MediaRemoteClient()
        let loader = ArtworkLoader()
        artworkLoader = loader
        if let verificationArtworkCache { cachedArtwork = verificationArtworkCache }
        else { cachedArtwork = { key in await loader.cached(key) } }
        currentSourceProcessStart = verificationProcessStart
        self.verificationTransport = verificationTransport
        running = true
    }

    func receiveVerificationObservation(_ observation: PlayerObservation) async {
        await receiveVerificationObservations([observation])
    }

    func receiveVerificationObservations(_ values: [PlayerObservation]) async {
        precondition(loopTask == nil && observer == nil && streamTask == nil)
        let newPlayers = Set(values.filter { processes[$0.process.player] != $0.process }.map { $0.process.player })
        prepareForNewProcesses(newPlayers)
        for observation in values {
            let process = observation.process
            processes[process.player] = process
        }
        for observation in values { accept(observation) }
        await reconcile()
    }

    func receiveVerificationPayload(_ payload: MediaRemotePayload) async {
        precondition(loopTask == nil && observer == nil && streamTask == nil)
        await streamUpdate(payload, epoch: lifecycle, sampleEpoch: observationEpoch)
    }

    func readVerificationArtworkPayload(_ payload: MediaRemotePayload) -> PlayerObservation? {
        guard let player = payload.player, let process = processes[player] else { return nil }
        return remoteObservation(payload, process: process, mediaStart: sourcePIDStart,
                                 isCurrent: sourcePIDStart != 0, artworkOnly: true)
    }

    func receiveVerificationPlayerHealthPoll(_ process: PlayerProcess) async {
        precondition(loopTask == nil && observer == nil && streamTask == nil)
        await pollKnownPlayer(process, epoch: lifecycle, sampleEpoch: observationEpoch,
                              now: ProcessInfo.processInfo.systemUptime)
        await reconcile()
    }

    func receiveVerificationSourceHealthPoll(
        read: @Sendable () async throws -> MediaRemotePayload?
    ) async {
        precondition(loopTask == nil && observer == nil && streamTask == nil)
        await refreshCurrentSource(epoch: lifecycle, sampleEpoch: observationEpoch, read: read)
        await reconcile()
    }
    #endif

    /// Does not run during polling. The Host invokes it after the user chooses a player.
    public func authorize(_ player: PlayerID) async -> Int32 { await apple.authorize(player) }

    public func updates() -> AsyncStream<PlaybackSnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<PlaybackSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuations[id] = continuation; continuation.yield(snapshot)
        continuation.onTermination = { @Sendable [weak self] _ in Task { await self?.removeContinuation(id) } }
        return stream
    }
    private func removeContinuation(_ id: UUID) { continuations.removeValue(forKey: id) }

    public func start(preferred: PlayerID? = nil) async {
        if running { await select(preferred); return }
        running = true; sleeping = false; self.preferred = preferred; lifecycle = UUID()
        let epoch = lifecycle
        qualifications = ClockQualifications.load()
        systemBuild = await PlayerEnvironment.systemBuild()
        let newObserver = await PlaybackEnvironmentObserver { [weak self] signal in
            Task { await self?.signal(signal, expectedLifecycle: epoch) }
        }
        guard running, lifecycle == epoch else { await newObserver.stop(); return }
        observer = newObserver
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                await self.tick(epoch: epoch)
                let delay = await self.pollDelay()
                do { try await Task.sleep(for: .seconds(delay)) } catch { break }
            }
        }
    }
    public func stop() async {
        pauseRecoveryPermit?.invalidate(); pauseRecoveryPermit = nil
        running = false; lifecycle = UUID()
        reconnectID = nil
        observationEpoch &+= 1; sourceRevision &+= 1
        let epoch = lifecycle
        let oldObserver = observer; observer = nil
        loopTask?.cancel(); loopTask = nil
        streamTask?.cancel(); streamTask = nil
        artworkTask?.cancel(); artworkTask = nil; artworkRequest = nil; artworkRequestID = nil
        processes.removeAll(); observations.removeAll(); observationRevisions.removeAll(); errors.removeAll(); due.removeAll()
        currentSource = nil; sourcePIDStart = 0; tracker.clear(); seekResumesPlayback = false
        lastPlayingTransition.removeAll(); newProcessAwaitingObservation.removeAll()
        artworkAttempts.removeAll(); currentReadDue = 0
        remoteClocks.removeAll()
        snapshot = .empty; publish(snapshot)
        await remote.stop(); await oldObserver?.stop(); await apple.release()
        if lifecycle == epoch && !running { await artworkLoader.clear() }
    }
    public func select(_ player: PlayerID?) async {
        if preferred != player { pauseRecoveryPermit?.invalidate(); pauseRecoveryPermit = nil }
        preferred = player
        if let player { due[player] = 0 } else { for id in PlayerID.allCases { due[id] = 0 } }
        currentReadDue = 0
        await reconcile()
        if running { await tick(epoch: lifecycle) }
    }
    /// Rebuilds observation endpoints after an explicit user request. Preserve
    /// automatic source selection and the established paused song while the
    /// connection is checked again. This never retries a transport command.
    public func reconnect() async throws {
        guard running, !sleeping else {
            throw PlaybackError.unavailable(LyricLocalization.text("播放器连接未运行", "The player connection is not running."))
        }
        guard !commandBusy, reconnectID == nil else { throw PlaybackError.commandInProgress }
        let request = UUID(); reconnectID = request
        defer { if reconnectID == request { reconnectID = nil } }
        let epoch = lifecycle
        transportDiagnostic("reconnect_begin")
        observationEpoch &+= 1; sourceRevision &+= 1
        streamTask?.cancel(); streamTask = nil
        artworkTask?.cancel(); artworkTask = nil; artworkRequest = nil; artworkRequestID = nil
        currentSource = nil; sourcePIDStart = 0
        remoteClocks.removeAll(); artworkAttempts.removeAll()
        for id in observations.keys {
            observations[id]?.quality = .stale; observations[id]?.capabilities = .init()
        }
        await reconcile()
        guard running, lifecycle == epoch, !sleeping, reconnectID == request else { throw CancellationError() }
        await remote.stop()
        guard running, lifecycle == epoch, !sleeping, reconnectID == request else { throw CancellationError() }
        await apple.release()
        guard running, lifecycle == epoch, !sleeping, reconnectID == request else { throw CancellationError() }
        try Task.checkCancellation()
        seekResumesPlayback = false; errors.removeAll(); due.removeAll()
        currentReadDue = 0; streamRetryAt = 0; streamFailures = 0
        reconnectID = nil
        await tick(epoch: epoch)
        transportDiagnostic("reconnect_observation_requested")
    }
    public func openPlayer(_ player: PlayerID) async { await PlayerEnvironment.open(player) }
    private func pollDelay() -> Double { processes.isEmpty ? 5 : 1 }

    /// Explicit local diagnostic export. It contains real player metadata and
    /// observed command outcomes, no credentials and no synthetic success rows.
    /// The caller decides whether/where to save it; normal operation writes none.
    public func diagnosticReport() throws -> Data {
        let players = observations.values.map { value in
            DiagnosticPlayer(player: value.process.player.rawValue, bundleID: value.process.player.bundleID,
                pid: value.process.pid, processStartMicros: value.process.startMicros,
                mediaPID: value.mediaPID, mediaProcessStartMicros: value.mediaProcessStart,
                version: value.process.version, build: value.process.build,
                title: value.title, artist: value.artist, album: value.album, platformID: value.platformID,
                durationMS: value.durationMS, positionMS: value.positionMS, state: value.state.rawValue,
                observedUptimeNanoseconds: value.stamp.nanoseconds, quality: value.quality.rawValue,
                expectedErrorMS: value.expectedErrorMS, isCurrentSystemSource: value.sourceIsCurrent,
                capabilities: value.capabilities)
        }
        let report = PlaybackDiagnosticReport(dataOrigin: "real_player", exportedAt: Date(), systemBuild: systemBuild,
            appleEventsRevision: AppleEventClient.revision, mediaRemoteRevision: MediaRemoteClient.revision,
            selectedPlayer: snapshot.player?.rawValue, players: players,
            currentMediaRemotePayload: currentSource?.fields.filter { $0.key != "artworkData" }, commands: commandTrace)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(report)
    }

    func signal(_ signal: EnvironmentSignal, expectedLifecycle: UUID? = nil) async {
        guard running, expectedLifecycle == nil || expectedLifecycle == lifecycle else { return }
        let epoch = lifecycle
        switch signal {
        case .sleep:
            pauseRecoveryPermit?.invalidate(); pauseRecoveryPermit = nil
            observationEpoch &+= 1; sourceRevision &+= 1
            let sampleEpoch = observationEpoch
            sleeping = true; streamTask?.cancel(); streamTask = nil
            if let artworkRequest { artworkAttempts.removeValue(forKey: artworkRequest) }
            artworkTask?.cancel(); artworkTask = nil; artworkRequest = nil; artworkRequestID = nil
            for id in observations.keys { observations[id]?.quality = .stale; observations[id]?.capabilities = .init() }
            await remote.stop()
            // Wake or module restart may already have produced fresh playback
            // while the old helper drained. Never stale that new observation.
            guard running, lifecycle == epoch, sleeping, observationEpoch == sampleEpoch else { return }
            await reconcile()
        case .wake:
            observationEpoch &+= 1; sourceRevision &+= 1
            for id in remoteClocks.keys { remoteClocks[id]?.invalidate(wall: Date()) }
            sleeping = false; due.removeAll(); currentReadDue = 0; currentSource = nil; sourcePIDStart = 0
            streamRetryAt = 0; await tick(epoch: lifecycle)
        case .playersChanged:
            // NSWorkspace events wake an otherwise five-second idle heartbeat.
            // Stop the private helper immediately when its native sources exit;
            // Apple/Spotify observation never needs a replacement global get.
            let sampleEpoch = observationEpoch
            let live = await PlayerEnvironment.running()
            guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
            if !live.contains(where: { !$0.player.usesAppleEvents }) {
                streamTask?.cancel(); streamTask = nil
                await remote.stop()
                guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
                await acceptCurrent(nil)
            }
            for id in PlayerID.allCases { due[id] = 0 }
            currentReadDue = 0; await tick(epoch: lifecycle)
        case .playbackChanged:
            guard !sleeping else { return }
            for id in PlayerID.allCases { due[id] = 0 }
            currentReadDue = 0; await tick(epoch: lifecycle)
        }
    }

    private func tick(epoch: UUID) async {
        guard running, lifecycle == epoch, !sleeping, !inTick, !commandBusy, reconnectID == nil else { return }
        inTick = true; defer { inTick = false }
        let sampleEpoch = observationEpoch
        let discovered = await PlayerEnvironment.running()
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var found: [PlayerID: PlayerProcess] = [:]
        var ambiguous: Set<PlayerID> = []
        for process in discovered {
            // Multiple app instances are ambiguous; never silently select a PID.
            if found[process.player] != nil { ambiguous.insert(process.player); continue }
            found[process.player] = process
        }
        for id in ambiguous { found.removeValue(forKey: id); observations.removeValue(forKey: id) }
        for id in PlayerID.allCases where found[id] == nil {
            observations.removeValue(forKey: id); observationRevisions.removeValue(forKey: id)
            errors.removeValue(forKey: id); due.removeValue(forKey: id)
            lastPlayingTransition.removeValue(forKey: id); newProcessAwaitingObservation.removeValue(forKey: id)
            remoteClocks.removeValue(forKey: id)
        }
        prepareForNewProcesses(Set(found.filter { processes[$0.key] != $0.value }.map(\.key)))
        processes = found
        for id in ambiguous { errors[id] = .ambiguousSession }
        let hasRemote = preferred?.usesAppleEvents != true && found.keys.contains { !$0.usesAppleEvents }
        if hasRemote {
            if streamTask == nil, now >= streamRetryAt { beginStream(epoch: epoch) }
            if now >= currentReadDue {
                currentReadDue = now + 6
                await refreshCurrentSource(epoch: epoch, sampleEpoch: sampleEpoch,
                                           read: { [remote] in try await remote.read().first })
                guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
            }
        } else {
            streamTask?.cancel(); streamTask = nil; await remote.stop()
            guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
            // Invalidate a source read already awaiting its PID lookup.
            await acceptCurrent(nil)
        }
        for id in PlayerID.allCases {
            if let preferred, preferred != id { continue }
            guard let process = found[id], now >= (due[id] ?? 0) else { continue }
            let selected = preferred == id || snapshot.player == id
            due[id] = now + (id.usesAppleEvents ? (selected ? (observations[id]?.state == .playing ? 1 : 3) : 5) : 6)
            await pollKnownPlayer(process, epoch: epoch, sampleEpoch: sampleEpoch, now: now)
            guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
        }
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
        expireOldObservations()
        await reconcile()
    }

    /// A returned health snapshot can be older than an event delivered while
    /// its helper was suspended. This check covers both success and failure;
    /// a stale timeout must not clear the newest observed source.
    private func refreshCurrentSource(epoch: UUID, sampleEpoch: UInt64,
                                      read: @Sendable () async throws -> MediaRemotePayload?) async {
        let revision = sourceRevision
        do {
            let payload = try await read()
            guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch,
                  sourceRevision == revision else { return }
            await acceptCurrent(payload, expectedRevision: revision)
        } catch {
            guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch,
                  sourceRevision == revision else { return }
            guard await acceptCurrent(nil, expectedRevision: revision),
                  running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch,
                  sourceRevision == (revision &+ 1) else { return }
            for id in processes.keys where !id.usesAppleEvents { errors[id] = playbackError(error) }
        }
    }

    private struct PollReadScope {
        let lifecycle: UUID
        let epoch: UInt64
        let revision: UInt64
    }

    private func pollIsCurrent(_ process: PlayerProcess, scope: PollReadScope) -> Bool {
        running && lifecycle == scope.lifecycle && !sleeping && observationEpoch == scope.epoch
            && processes[process.player] == process
            && (observationRevisions[process.player] ?? 0) == scope.revision
    }

    private func pollKnownPlayer(_ process: PlayerProcess, epoch: UUID, sampleEpoch: UInt64,
                                 now: TimeInterval) async {
        let id = process.player
        let scope = PollReadScope(lifecycle: epoch, epoch: sampleEpoch,
                                  revision: observationRevisions[id] ?? 0)
        guard pollIsCurrent(process, scope: scope) else { return }
        do {
            let observation = try await read(process, pollScope: scope)
            guard pollIsCurrent(process, scope: scope) else { return }
            accept(observation)
        } catch {
            guard pollIsCurrent(process, scope: scope) else { return }
            errors[id] = playbackError(error)
            // A sparse read or transient media-source mismatch does not prove
            // the selected player has quit. The process census is the authority.
            observations[id]?.quality = .stale; observations[id]?.capabilities = .init()
            // TCC denial is retried slowly; notifications and explicit
            // source choice recheck immediately after Settings changes.
            due[id] = now + (errors[id] == .authorizationDenied ? 15 : 4)
        }
    }

    private func read(_ process: PlayerProcess, artwork: Bool = false, forceCurrent: Bool = false,
                      pollScope: PollReadScope? = nil) async throws -> PlayerObservation {
        #if DEBUG
        if let verificationTransport { return try await verificationTransport.read(process) }
        #endif
        try NativePlayerIdentityPolicy.validate(process, observedStart: await PlayerEnvironment.processStart(process.pid), phase: "before_read")
        if process.player.usesAppleEvents {
            let result = try await apple.read(process, artwork: artwork)
            try NativePlayerIdentityPolicy.validate(process, observedStart: await PlayerEnvironment.processStart(process.pid), phase: "after_apple_read")
            return result
        }
        let values = try await remote.read(target: forceCurrent ? nil : process.player, artwork: artwork)
        let matches = values.filter { $0.player == process.player }
        let payload: MediaRemotePayload
        if matches.count == 1 { payload = matches[0] }
        else if matches.count > 1, let currentPID = currentSource?.pid,
                let exact = matches.first(where: { $0.pid == currentPID }), matches.filter({ $0.pid == currentPID }).count == 1 {
            payload = exact
        } else if matches.count > 1 { throw PlaybackError.ambiguousSession }
        else if forceCurrent { throw PlaybackError.sourceNotCurrent }
        else { throw PlaybackError.unavailable(LyricLocalization.text("播放器暂未提供媒体信息", "The player has not reported media information yet.")) }
        if forceCurrent, !(await acceptCurrent(payload)) { throw PlaybackError.sourceNotCurrent }
        guard let pid = payload.pid else { throw PlaybackError.malformedPayload }
        let start = await PlayerEnvironment.processStart(pid)
        try NativePlayerIdentityPolicy.validate(process, observedStart: await PlayerEnvironment.processStart(process.pid), phase: "after_remote_read")
        // Discard before modifying the shared wall-clock continuity. A
        // superseded poll must not leave a rejected timestamp behind either.
        if let pollScope, !pollIsCurrent(process, scope: pollScope) { throw PlaybackError.selectionChanged }
        let isCurrent = payload.player == currentSource?.player && payload.pid == currentSource?.pid && start != 0 && start == sourcePIDStart
        guard let result = remoteObservation(payload, process: process, mediaStart: start, isCurrent: isCurrent, artworkOnly: artwork) else { throw PlaybackError.malformedPayload }
        return result
    }
    private func remoteObservation(_ payload: MediaRemotePayload, process: PlayerProcess,
                                   mediaStart: UInt64, isCurrent: Bool, artworkOnly: Bool = false) -> PlayerObservation? {
        let wall = Date(); let now = PlaybackClock.now()
        guard var value = payload.observation(process: process, mediaStart: mediaStart, isCurrent: isCurrent, now: now, wallNow: wall) else { return nil }
        // A helper read verifies artwork identity, not playback. Its delayed
        // state must never open/close the real source's clock barrier.
        if artworkOnly { return value }
        var continuity = remoteClocks[process.player] ?? RemoteClockContinuity()
        if let previous = observations[process.player],
           previous.process != value.process || previous.mediaPID != value.mediaPID ||
           previous.mediaProcessStart != value.mediaProcessStart ||
           PlaybackSelectionTracker.hasConflictingRecordingMetadata(previous, value) {
            continuity.resetPlaybackState(newRecording: true)
        }
        if !continuity.accepts(sourceTimestampMicros: payload.fields["timestampEpochMicros"]?.integer,
                               state: value.state, now: now, wall: wall,
                               confirmedNonPlayingAnchor: !value.clockNeedsReanchor) {
            value.positionMS = nil; value.quality = .unavailable; value.expectedErrorMS = nil
            value.capabilities.canSeek = false; value.clockNeedsReanchor = true
        }
        remoteClocks[process.player] = continuity
        return value
    }

    private func prepareForNewProcesses(_ ids: Set<PlayerID>) {
        guard !ids.isEmpty else { return }
        // A whole initial census has no observed start order. Only a process
        // appearing later gets a first-play transition. New peers in one census
        // share a rank: dictionary/polling order cannot invent their start order.
        let rank: UInt64?
        if processes.isEmpty { rank = nil }
        else { transitionCounter &+= 1; rank = transitionCounter }
        for id in ids {
            observations.removeValue(forKey: id); observationRevisions.removeValue(forKey: id)
            due[id] = 0; errors.removeValue(forKey: id)
            lastPlayingTransition.removeValue(forKey: id)
            // A new native process must not inherit a prior process's wall
            // clock discontinuity barrier or rejected source timestamp.
            remoteClocks.removeValue(forKey: id)
            newProcessAwaitingObservation[id] = rank
        }
    }

    private func accept(_ incoming: PlayerObservation) {
        let id = incoming.process.player
        let previous = observations[id]
        let firstPlaybackRank = newProcessAwaitingObservation.removeValue(forKey: id)
        var checked = incoming
        if let data = incoming.artwork, data != previous?.artwork, !ArtworkLoader.isUsable(data) {
            checked.artwork = nil
        }
        let continuous = PlaybackObservationContinuity.merging(checked, with: previous)
        let observation = qualifications.applying(to: continuous, systemBuild: systemBuild)
        if observation.state == .playing, observation.hasRecording,
           previous?.state != .playing || previous?.hasRecording != true {
            if previous != nil {
                transitionCounter &+= 1; lastPlayingTransition[id] = transitionCounter
            } else if let firstPlaybackRank { lastPlayingTransition[id] = firstPlaybackRank }
        }
        observations[id] = observation; errors.removeValue(forKey: id)
        nextObservationRevision &+= 1
        observationRevisions[id] = nextObservationRevision
    }
    @discardableResult private func acceptCurrent(_ payload: MediaRemotePayload?,
                                                   expectedRevision: UInt64? = nil) async -> Bool {
        guard running, !sleeping, expectedRevision.map({ $0 == sourceRevision }) ?? true else { return false }
        let epoch = lifecycle, sampleEpoch = observationEpoch
        sourceRevision &+= 1
        let revision = sourceRevision
        let start: UInt64
        if let pid = payload?.pid { start = await currentSourceProcessStart(pid) } else { start = 0 }
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch,
              revision == sourceRevision else { return false }
        let previousPlayer = currentSource?.player
        currentSource = payload; sourcePIDStart = start
        if let player = payload?.player, payload?.state == .playing, player != previousPlayer {
            transitionCounter &+= 1; lastPlayingTransition[player] = transitionCounter
        }
        for id in observations.keys where !id.usesAppleEvents {
            guard var observation = observations[id] else { continue }
            let current = payload?.player == id && payload?.pid == observation.mediaPID && sourcePIDStart == observation.mediaProcessStart && sourcePIDStart != 0
            observation.sourceIsCurrent = current
            observation.capabilities = current ? (payload?.capabilities(isCurrent: true) ?? .init()) : .init()
            if observation.positionMS == nil || observation.quality == .unavailable { observation.capabilities.canSeek = false }
            if observation.quality == .stale { observation.capabilities = .init() }
            observations[id] = observation
        }
        return true
    }
    private func beginStream(epoch: UUID) {
        let sampleEpoch = observationEpoch
        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let bytes = try await self.remote.stream()
                var framer = NDJSONFramer(); var reducer = MediaRemoteReducer()
                for try await chunk in bytes {
                    try Task.checkCancellation()
                    for line in try framer.append(chunk) {
                        if let fields = try reducer.consume(line) { await self.streamUpdate(MediaRemotePayload(fields: fields), epoch: epoch, sampleEpoch: sampleEpoch) }
                    }
                }
            } catch {
                if !Task.isCancelled { await self.streamEnded(error, epoch: epoch, sampleEpoch: sampleEpoch) }
            }
        }
    }
    private func streamUpdate(_ payload: MediaRemotePayload, epoch: UUID, sampleEpoch: UInt64) async {
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
        streamFailures = 0
        // A later global read may win while the native birth identity is being
        // resolved. Never apply this older payload with that newer source's PID
        // birth stamp or let it restore the previous song.
        guard await acceptCurrent(payload) else { return }
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { return }
        if let id = payload.player, !id.usesAppleEvents, let process = processes[id],
           let observation = remoteObservation(payload, process: process, mediaStart: sourcePIDStart, isCurrent: sourcePIDStart != 0) {
            accept(observation)
        }
        await reconcile()
    }
    private func streamEnded(_ error: any Error, epoch: UUID, sampleEpoch: UInt64) async {
        guard running, lifecycle == epoch, observationEpoch == sampleEpoch else { return }
        streamTask = nil; streamFailures = min(streamFailures + 1, 6)
        streamRetryAt = ProcessInfo.processInfo.systemUptime + min(30, pow(2, Double(streamFailures)))
        for id in processes.keys where !id.usesAppleEvents { errors[id] = playbackError(error) }
        // Health snapshots can still work while the event stream reconnects.
        currentReadDue = 0
    }
    private func expireOldObservations() {
        let now = PlaybackClock.now()
        for id in observations.keys {
            guard let old = observations[id] else { continue }
            if now.clockDomainID != old.stamp.clockDomainID || now.nanoseconds < old.stamp.nanoseconds || now.nanoseconds - old.stamp.nanoseconds > 12_000_000_000 {
                observations[id]?.quality = .stale; observations[id]?.capabilities = .init()
            }
        }
    }
    private func chosenPlayer() -> PlayerID? {
        PlaybackSourcePolicy.choose(preferred: preferred, previous: snapshot.player,
            currentSource: currentSource?.player, observations: observations,
            available: Set(processes.keys), transitions: lastPlayingTransition)
            ?? PlayerID.allCases.first { errors[$0] != nil }
    }
    private func reconcile() async {
        guard running else { return }
        reconciliationRevision &+= 1
        let revision = reconciliationRevision
        let epoch = lifecycle
        guard let chosen = chosenPlayer() else {
            tracker.clear(); publish(.empty); return
        }
        guard let observation = observations[chosen] else {
            tracker.clear()
            let message: String
            if errors[chosen] == .timeout && chosen.usesAppleEvents {
                // The first Apple Event can time out while the system consent sheet is open.
                message = LyricLocalization.text("正在连接 \(chosen.displayName)。若系统询问自动化权限，请选择“允许”。", "Connecting to \(chosen.displayName). Choose Allow if macOS requests Automation access.")
            } else {
                message = errors[chosen]?.localizedDescription ?? (processes[chosen] == nil ? LyricLocalization.text("打开 \(chosen.displayName) 开始播放", "Open \(chosen.displayName) and start playing music.") : LyricLocalization.text("正在连接播放器", "Connecting to player…"))
            }
            publish(PlaybackSnapshot(player: chosen, selection: nil, anchor: nil, state: .unknown,
                statusMessage: message,
                requiresAuthorization: errors[chosen] == .authorizationDenied)); return
        }
        let previous = tracker.selection
        let selection = tracker.update(observation)
        if selection?.generation != previous?.generation || selection?.sessionID != previous?.sessionID {
            pauseRecoveryPermit?.invalidate(); pauseRecoveryPermit = nil
            seekResumesPlayback = false; artworkTask?.cancel(); artworkTask = nil; artworkRequest = nil
        }
        var capabilities = observation.capabilities
        if seekResumesPlayback { capabilities.canSeek = false }
        if selection == nil || observation.quality == .stale || sleeping { capabilities = .init() }
        let anchor = selection.map { LyricDomain.PlaybackAnchor(selection: $0, positionMS: observation.positionMS,
            observedAt: observation.stamp, playbackRate: observation.rate, state: observation.state,
            quality: sleeping ? .stale : observation.quality, expectedErrorMS: observation.expectedErrorMS) }
        let artworkKey = selection.map { Self.artworkKey(for: $0, observation: observation) }
        let cover: Data?
        if let artworkKey { cover = await cachedArtwork(artworkKey) } else { cover = nil }
        // A newer pause, resume or seek can retain the same song identity. Its
        // publication must also win over a suspended older cache lookup.
        guard running, lifecycle == epoch, reconciliationRevision == revision,
              tracker.selection?.sessionID == selection?.sessionID,
              tracker.selection?.generation == selection?.generation else { return }
        let message: String?
        if observation.quality == .stale || sleeping { message = LyricLocalization.text("重新连接播放器", "Reconnecting to player…") }
        else if observation.clockNeedsReanchor { message = LyricLocalization.text("正在重新同步播放进度", "Resyncing playback position…") }
        else if observation.positionMS == nil && selection != nil { message = LyricLocalization.text("播放器不提供进度", "This player does not report playback position.") }
        else { message = nil }
        publish(PlaybackSnapshot(player: chosen, selection: selection, anchor: anchor, state: observation.state,
            capabilities: capabilities, artwork: selection == nil ? nil : (observation.artwork ?? cover),
            artworkSourceURL: selection == nil ? nil : observation.artworkURL, statusMessage: message,
            requiresAuthorization: errors[chosen] == .authorizationDenied))
        guard let selection, let artworkKey else { return }
        if let data = observation.artwork {
            // The current native artwork wins over a previous cached body.
            // A correction received while a helper is fetching is definitive.
            artworkTask?.cancel(); artworkTask = nil; artworkRequest = nil; artworkRequestID = nil
            if data != cover { await artworkLoader.insert(data, key: artworkKey, revision: revision) }
        } else if cover == nil {
            requestArtwork(observation, selection: selection, key: artworkKey, revision: revision)
        }
    }
    private func publish(_ value: PlaybackSnapshot) {
        if value.player == nil && value == snapshot { return }
        snapshot = value
        for continuation in continuations.values { continuation.yield(value) }
    }
    private static func artworkKey(for selection: LyricDomain.Selection, observation: PlayerObservation) -> String {
        // Some native players reuse a content ID after changing its title,
        // performer or edition. Do not let such an ID relabel a cached cover.
        let recording = selection.recording
        let title = recording.title ?? ""
        let artist = recording.artists.joined(separator: "\u{1f}")
        var fields = [recording.fingerprint, title, artist, recording.album ?? "",
                      recording.durationMS.map { String($0 / 1000) } ?? "",
                      observation.artworkURL?.absoluteString ?? ""]
        // With no corroborating title/artist, a bare reused source ID is
        // insufficient evidence for carrying a cover across native sessions.
        if title.isEmpty || artist.isEmpty { fields.append(selection.sessionID.uuidString + ":" + String(selection.generation)) }
        return fields.map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }
    private func requestArtwork(_ observation: PlayerObservation, selection: LyricDomain.Selection,
                                key: String, revision: UInt64) {
        guard running, !sleeping else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard artworkRequest != key, now >= (artworkAttempts[key] ?? 0) else { return }
        if artworkAttempts.count > 128 { artworkAttempts.removeAll() }
        artworkTask?.cancel()
        artworkAttempts[key] = now + 30; artworkRequest = key
        let requestID = UUID(); artworkRequestID = requestID
        let epoch = lifecycle
        artworkTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data: Data?
                if let existing = observation.artwork { data = existing }
                else if observation.process.player == .spotify, let url = observation.artworkURL {
                    data = try await self.artworkLoader.downloadSpotify(url)
                } else {
                    let fresh = try await self.read(observation.process, artwork: true)
                    guard PlaybackSelectionTracker.sameRecording(observation, fresh) else { throw PlaybackError.selectionChanged }
                    data = fresh.artwork
                }
                try Task.checkCancellation()
                if let data { await self.artworkReady(data, selection: selection, key: key, requestID: requestID, revision: revision, epoch: epoch) }
            } catch { /* Cover absence must not replace valid lyrics with an error. */ }
            await self.finishArtwork(key: key, requestID: requestID)
        }
    }
    private func finishArtwork(key: String, requestID: UUID) {
        if artworkRequest == key && artworkRequestID == requestID { artworkRequest = nil; artworkRequestID = nil; artworkTask = nil }
    }
    private func artworkReady(_ data: Data, selection: LyricDomain.Selection, key: String,
                              requestID: UUID, revision: UInt64, epoch: UUID) async {
        guard artworkIsCurrent(selection, key: key, requestID: requestID, epoch: epoch) else { return }
        guard await artworkLoader.insert(data, key: key, revision: revision) else { return }
        guard artworkIsCurrent(selection, key: key, requestID: requestID, epoch: epoch) else { return }
        await reconcile()
    }
    private func artworkIsCurrent(_ selection: LyricDomain.Selection, key: String, requestID: UUID, epoch: UUID) -> Bool {
        guard running, !sleeping, lifecycle == epoch, artworkRequest == key, artworkRequestID == requestID,
              let current = tracker.selection, PlaybackSelectionTracker.matches(current, selection),
              let player = chosenPlayer(), player.bundleID == current.playerBundleID,
              let observation = observations[player], observation.artwork == nil else { return false }
        return Self.artworkKey(for: current, observation: observation) == key
    }

    public func perform(_ command: TransportCommand, expected: LyricDomain.Selection) async throws {
        let traceID = UUID(); let began = PlaybackClock.now()
        let ownerBefore = currentSource?.fields["bundleIdentifier"]?.string
        let ownerPIDBefore = currentSource?.pid
        let traceProcess = PlayerID(bundleID: expected.playerBundleID).flatMap { processes[$0] }
        transportDiagnostic("command_\(command.name)_begin", process: traceProcess)
        var traceOutcome = "rejected_before_dispatch"
        defer {
            transportDiagnostic("command_\(command.name)_\(traceOutcome)", process: traceProcess)
            commandTrace.append(TransportTrace(id: traceID, intent: command.name,
                seekMS: { if case .seek(let ms) = command { return ms }; return nil }(),
                targetBundleID: expected.playerBundleID, sessionID: expected.sessionID, generation: expected.generation,
                startedUptimeNanoseconds: began.nanoseconds, finishedUptimeNanoseconds: PlaybackClock.now().nanoseconds,
                observedSystemOwnerBefore: ownerBefore, observedSystemPIDBefore: ownerPIDBefore,
                observedSystemOwnerAfter: currentSource?.fields["bundleIdentifier"]?.string,
                observedSystemPIDAfter: currentSource?.pid, outcome: traceOutcome))
            if commandTrace.count > 64 { commandTrace.removeFirst(commandTrace.count - 64) }
        }
        guard running, !sleeping else { throw PlaybackError.unavailable(LyricLocalization.text("播放器连接未运行", "The player connection is not running.")) }
        guard !commandBusy, reconnectID == nil else { throw PlaybackError.commandInProgress }
        guard PlaybackSelectionTracker.matches(snapshot.selection, expected), let id = snapshot.player,
              let process = processes[id] else { throw PlaybackError.selectionChanged }
        guard snapshot.capabilities.allows(command) else { throw PlaybackError.unsupported }
        commandBusy = true; defer { commandBusy = false }
        let epoch = lifecycle
        let sampleEpoch = observationEpoch
        // MR read(target:) does not target commands. Require a fresh global read
        // and the selected native process identity immediately before dispatch.
        let before = try await read(process, forceCurrent: !id.usesAppleEvents)
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch, PlaybackSelectionTracker.matches(tracker.selection, expected) else { throw PlaybackError.selectionChanged }
        if let prior = observations[id], !PlaybackSelectionTracker.sameRecording(prior, before) {
            accept(before); await reconcile(); throw PlaybackError.selectionChanged
        }
        accept(before); await reconcile()
        // Reconciliation can suspend while loading artwork. Recheck the
        // latest route immediately before dispatch instead of authorizing a
        // global media command against the earlier source's capabilities.
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch,
              processes[id] == process, chosenPlayer() == id,
              PlaybackSelectionTracker.matches(tracker.selection, expected),
              let latest = observations[id], PlaybackSelectionTracker.sameRecording(before, latest) else {
            throw PlaybackError.selectionChanged
        }
        if case .seek = command, latest.state != before.state { throw PlaybackError.selectionChanged }
        try TransportRoutePolicy.validate(command, expected: expected, current: tracker.selection, observation: latest)
        guard !(seekResumesPlayback && command.name == "seek") else { throw PlaybackError.unsupported }
        let sentAt = PlaybackClock.now()
        traceOutcome = "dispatch_attempted_unconfirmed"
        try await send(command, to: process)
        var lastFailure: PlaybackError = .notConfirmed(LyricLocalization.text("尚未读到目标状态", "The expected playback state has not been reported yet."))
        var observedUnintendedResume = false
        // Commands are sent once. Repeated reads are safe; previous/next retries are not.
        // QQ may publish its resumed play state more than two seconds after dispatch.
        let delays = id == .qqMusic ? [120, 250, 400, 650, 850, 1_100] : [120, 250, 400, 650]
        for delay in delays {
            try await waitForReadback(delay)
            guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { throw CancellationError() }
            do {
                let after = try await read(process, forceCurrent: !id.usesAppleEvents)
                guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { throw CancellationError() }
                let stillSelected = snapshot.player == id && processes[id] == process
                    && PlaybackSelectionTracker.matches(snapshot.selection, expected)
                guard stillSelected else { throw PlaybackError.selectionChanged }
                accept(after); await reconcile()
                if CommandReadback.confirms(command, before: before, after: after, sentAt: sentAt) {
                    traceOutcome = "readback_confirmed"; return
                }
                if before.state == .paused && after.state == .playing, case .seek = command {
                    observedUnintendedResume = true
                    // The user moved the position, not the play/pause state.
                    // Never retry the seek or a global media command as recovery.
                    let restored: Bool
                    do {
                        restored = try await restorePauseAfterSeek(before: before, expected: expected,
                            epoch: epoch, sampleEpoch: sampleEpoch)
                    } catch let error as PlaybackError {
                        if error == .selectionChanged || error == .sourceNotCurrent || error == .playerExited { throw error }
                        restored = false
                    }
                    traceOutcome = restored ? "seek_failed_pause_restored" : "seek_failed_pause_unconfirmed"
                    lastFailure = .notConfirmed(restored
                        ? LyricLocalization.text("跳转意外恢复了播放，现已恢复暂停。此歌曲的进度跳转暂不可用。", "Seeking unexpectedly resumed playback; playback is paused again. Seeking is unavailable for this track.")
                        : LyricLocalization.text("跳转意外恢复了播放，尚未确认恢复暂停。请在播放器中确认播放状态。", "Seeking unexpectedly resumed playback. Pausing could not be confirmed; check the player."))
                    break
                }
            } catch let error as PlaybackError {
                lastFailure = error
                if error == .sourceNotCurrent || error == .selectionChanged || error == .playerExited { throw error }
            }
        }
        // A readback timeout does not establish that the player lacks this
        // control. Do not replay the command, but let a new user click read the
        // current target and try again. Keep the proven paused-seek protection.
        if observedUnintendedResume && PlaybackSelectionTracker.matches(tracker.selection, expected) {
            seekResumesPlayback = true
            await reconcile()
        }
        throw lastFailure
    }

    private func send(_ command: TransportCommand, to process: PlayerProcess) async throws {
        #if DEBUG
        if let verificationTransport { return try await verificationTransport.send(command, process) }
        #endif
        if process.player.usesAppleEvents { try await apple.send(command, to: process) }
        else { try await remote.send(command) }
    }

    private func waitForReadback(_ milliseconds: Int) async throws {
        #if DEBUG
        if let verificationTransport { return try await verificationTransport.wait(milliseconds) }
        #endif
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    private func requireRecoveryScope(_ process: PlayerProcess, expected: LyricDomain.Selection,
                                      epoch: UUID, sampleEpoch: UInt64) throws {
        try Task.checkCancellation()
        guard running, lifecycle == epoch, !sleeping, observationEpoch == sampleEpoch else { throw CancellationError() }
        guard processes[process.player] == process, snapshot.player == process.player,
              chosenPlayer() == process.player,
              PlaybackSelectionTracker.matches(snapshot.selection, expected),
              PlaybackSelectionTracker.matches(tracker.selection, expected) else { throw PlaybackError.selectionChanged }
    }

    /// One explicit pause, addressed to the original Apple Event process. A
    /// global MediaRemote command cannot be pinned to that process/track, so it
    /// must not be used for automatic compensation after the source may change.
    private func restorePauseAfterSeek(before: PlayerObservation, expected: LyricDomain.Selection,
                                       epoch: UUID, sampleEpoch: UInt64) async throws -> Bool {
        let process = before.process
        try requireRecoveryScope(process, expected: expected, epoch: epoch, sampleEpoch: sampleEpoch)
        guard process.player.usesAppleEvents, let trackID = before.platformID, !trackID.isEmpty else { return false }
        let fresh = try await read(process)
        try requireRecoveryScope(process, expected: expected, epoch: epoch, sampleEpoch: sampleEpoch)
        guard fresh.platformID == trackID, PlaybackSelectionTracker.sameRecording(before, fresh) else { throw PlaybackError.selectionChanged }
        try TransportRoutePolicy.validate(.pause, expected: expected, current: tracker.selection, observation: fresh)
        accept(fresh); await reconcile()
        try requireRecoveryScope(process, expected: expected, epoch: epoch, sampleEpoch: sampleEpoch)
        if fresh.state == .paused { return true }
        guard fresh.state == .playing else { return false }
        let sentAt = PlaybackClock.now()
        transportDiagnostic("paused_seek_pause_recovery_begin", process: process)
        let permit = PauseRecoveryPermit()
        pauseRecoveryPermit = permit
        defer {
            permit.invalidate()
            if pauseRecoveryPermit === permit { pauseRecoveryPermit = nil }
        }
        try await withTaskCancellationHandler {
            #if DEBUG
            if let verificationTransport { try await verificationTransport.pauseIfSameRecording(fresh, permit) }
            else { try await apple.pauseIfSameRecording(fresh, permit: permit) }
            #else
            try await apple.pauseIfSameRecording(fresh, permit: permit)
            #endif
        } onCancel: { permit.invalidate() }
        for delay in [120, 250, 400, 650] {
            try await waitForReadback(delay)
            try requireRecoveryScope(process, expected: expected, epoch: epoch, sampleEpoch: sampleEpoch)
            let after = try await read(process)
            try requireRecoveryScope(process, expected: expected, epoch: epoch, sampleEpoch: sampleEpoch)
            guard after.platformID == trackID, PlaybackSelectionTracker.sameRecording(before, after) else { throw PlaybackError.selectionChanged }
            accept(after); await reconcile()
            try requireRecoveryScope(process, expected: expected, epoch: epoch, sampleEpoch: sampleEpoch)
            if CommandReadback.confirms(.pause, before: fresh, after: after, sentAt: sentAt) {
                transportDiagnostic("paused_seek_pause_recovery_confirmed", process: process)
                return true
            }
        }
        return false
    }
    private func playbackError(_ error: any Error) -> PlaybackError {
        (error as? PlaybackError) ?? .unavailable(error.localizedDescription)
    }
}
