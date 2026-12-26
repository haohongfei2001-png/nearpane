import AppKit
import Combine
import Foundation
import LyricCore
import LyricPlayback
import LyricServices
import TileKit
import UniformTypeIdentifiers

@MainActor
public final class LyricAppModel: ObservableObject {
    @Published public private(set) var snapshot: PlaybackSnapshot = .empty
    @Published public private(set) var document: LyricDomain.Document? { didSet { rebuildLeadCues() } }
    @Published public private(set) var frame = LyricDomain.Frame(selection: nil, phase: .noPlayback, playbackState: .stopped, lookupMS: nil, presentedCues: [])
    @Published public private(set) var candidates: [LyricDomain.Candidate] = []
    @Published public private(set) var isResolving = false
    @Published public private(set) var isSearchingCandidates = false
    @Published public private(set) var candidateFailure: String?
    @Published public private(set) var isPerformingCommand = false
    @Published public private(set) var isSavingAdjustment = false
    @Published public private(set) var hasRejectedLyrics = false
    @Published public private(set) var rejectedSaveFailed = false
    @Published public private(set) var savingRejection = false
    private var pendingRejection: LyricDomain.Document?
    private func clearRejection() {
        hasRejectedLyrics = false
        pendingRejection = nil
        rejectedSaveFailed = false
        savingRejection = false
    }
    @Published public private(set) var ownsSession = false
    @Published public private(set) var ownershipMessage: String?
    @Published public private(set) var artwork: NSImage?
    @Published public private(set) var advanceMS: Int64 = 0
    // Position is projected from the real anchor when read. A hidden progress
    // label must not invalidate the entire lyric surface every second.
    public var playbackPositionMS: Int64? {
        guard snapshot.selection != nil else { return nil }
        return projectedPosition() ?? (snapshot.state == .paused ? retainedPausedPositionMS : nil)
    }
    // A confirmed paused position is stable until a fresh source position arrives.
    // Never derive this fallback from a playing anchor or use it to authorize seeking.
    private var retainedPausedPositionMS: Int64?
    @Published public var actionMessage: String?
    @Published public private(set) var playbackFeedback: LyricPlaybackFeedback?
    @Published public var lyricFailure: String?
    @Published public var presentation: LyricAuxiliaryPage? {
        didSet {
            if oldValue == .candidates && presentation != .candidates { cancelCandidateSearch() }
        }
    }
    @Published public var controlsVisible = false
    // A second surface can reveal already-visible controls without a new
    // publication. A pending hide on the first surface then becomes stale.
    private(set) var controlsRevealGeneration: UInt64 = 0
    /// Actual pointer/keyboard interaction, separate from accessibility's always-visible controls.
    @Published public var panelInteractionActive = false
    private var interactingSurfaces = Set<UUID>()

    func trackInteraction(_ active: Bool, on surface: UUID) {
        if active { interactingSurfaces.insert(surface) }
        else if interactingSurfaces.remove(surface) == nil { return }
        let interacting = !interactingSurfaces.isEmpty
        if panelInteractionActive != interacting { panelInteractionActive = interacting }
    }

    public func retirePanelInteractions() {
        interactingSurfaces.removeAll()
        if panelInteractionActive { panelInteractionActive = false }
    }
    @Published public var songMenuIsOpen = false
    @Published public var isVisible = false { didSet { if oldValue != isVisible { restartTimeline(refreshImmediately: isVisible) } } }
    private(set) var isFullLyricsVisible = false
    // The workbench and the standalone full-lyrics window can coexist.
    // Closing one reader must not release the other's current document.
    public var isWorkbenchReaderVisible = false
    @Published public var seekPreviewMS: Int64?
    @Published public private(set) var browsedCueIndex: Int?
    @Published private(set) var readingFollowRevision: UInt64 = 0
    @Published public var settings: LyricSettings { didSet { settingsChanged(from: oldValue) } }

    public var requestShowPanel: (@MainActor () -> Void)?
    public var requestHidePanel: (@MainActor () -> Void)?
    public var requestReposition: (@MainActor () -> Void)?
    public var requestUpdateCheck: (@MainActor () -> Void)?

    private let playback: PlaybackController
    private let repository: LyricRepository
    private let timeline = LyricTimeline()
    private let artworkDecoder = LyricArtworkDecoder()
    private let lease: TileSessionLease
    private let defaults: UserDefaults
    private let lookupUptime: () -> TimeInterval
    private var nextLyricRetryUptime: TimeInterval?
    private var lyricRetryAttempt = 0
    private var adjustment: LyricDomain.UserTimingAdjustment?
    private var documentIsBound = false
    private var instrumentalNeedsConfirmation = false
    private var seekSelection: LyricDomain.Selection?
    private var updateTask: Task<Void, Never>?
    private(set) var lyricTask: Task<Void, Never>?
    private(set) var candidateTask: Task<Void, Never>?
    private(set) var adjustmentTask: Task<Void, Never>?
    private var importPanel: NSOpenPanel?
    private var lyricRequestID = UUID()
    private var candidateRequestID = UUID()
    private var adjustmentRequestID = UUID()
    private enum LyricRequestKind { case automatic, candidate, localImport }
    private var lyricRequestKind = LyricRequestKind.automatic
    private var timelineTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?
    private var playbackFeedbackTask: Task<Void, Never>?
    private var browseTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var startBarrier: Task<Bool, Never>?
    private var stopBarrier: Task<Void, Never>?
    private var runID = UUID()
    private var stopping = false
    private var lastArtworkData: Data?
    private var lastArtworkSourceURL: URL?
    private var artworkToken = UUID()
    private var leadCueCache: [LyricDomain.Cue] = []
    private var displayLaneCache: [LyricDomain.Lane] = []
    private var projectedSourceDocumentID: UUID?
    // A script change updates the native full reader even though the saved
    // source document identity and timing adjustment are deliberately unchanged.
    private(set) var displayDocumentID: UUID?
    private var cueBoundaryCache: [Int64] = []
    // Keep controls under the pointer while a paused song receives its lyrics.
    // This is presentation-only: the repository result is still accepted normally.
    var pausedPanelContent: LyricPanelContent?

    public convenience init(storageURL: URL? = nil, defaults: UserDefaults = .standard, helperDirectory: URL? = nil) {
        let settings = LyricSettings.load(from: defaults)
        let directory = storageURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HOLDSNOW/LyricTile", isDirectory: true)
        self.init(repository: LyricRepository(storageURL: directory, onlineEnabled: settings.onlineLyrics), defaults: defaults, helperDirectory: helperDirectory)
    }

    // Internal composition keeps async regression tests on the real repository without
    // starting a player or acquiring the production session lease.
    init(repository: LyricRepository, defaults: UserDefaults, helperDirectory: URL? = nil,
         lookupUptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.defaults = defaults
        self.lookupUptime = lookupUptime
        settings = LyricSettings.load(from: defaults)
        playback = PlaybackController(helperDirectory: helperDirectory)
        self.repository = repository
        lease = TileSessionLease(moduleID: "lyrics")
    }

    #if DEBUG
    /// Native visual verification only: uses production rendering with explicitly
    /// synthetic data, without ownership, observers, lookup, audio or transport.
    public func installVerificationSnapshot(_ value: PlaybackSnapshot, document: LyricDomain.Document? = nil) {
        precondition(!ownsSession && startBarrier == nil && updateTask == nil)
        cancelLyricRequest(); cancelCandidateSearch(); cancelAdjustment()
        snapshot = value; self.document = document
        instrumentalNeedsConfirmation = false
        clearArtwork()
        artwork = value.artwork.flatMap { NSImage(data: $0) }
        lastArtworkData = value.artwork; lastArtworkSourceURL = value.artworkSourceURL
        retainedPausedPositionMS = value.state == .paused ? projectedPosition() : nil
        isResolving = false; lyricFailure = nil
        refreshFrame()
    }

    /// Exercise the production artwork decoder and selection guards without
    /// owning a player, reading lyrics, or opening a native source.
    func receiveVerificationArtworkSnapshot(_ value: PlaybackSnapshot) async {
        precondition(!ownsSession && startBarrier == nil && updateTask == nil)
        let changed = !Self.sameSession(snapshot.selection, value.selection)
        snapshot = value
        refreshArtwork(from: value, sessionChanged: changed, verificationOnly: true)
        await artworkTask?.value
    }
    #endif

    /// The kernel lease is the authority. A handoff notification never grants ownership.
    @discardableResult public func start() async -> Bool {
        guard !stopping else { return false }
        if let startBarrier { return await startBarrier.value }
        if ownsSession { return true }
        do {
            guard try lease.acquire() else {
                ownershipMessage = LyricLocalization.text("歌词正在另一个 HOLDSNOW 窗口中显示", "Lyrics are showing in another HOLDSNOW window")
                return false
            }
        } catch {
            ownershipMessage = LyricLocalization.text("暂时无法取得歌词会话：\(error.localizedDescription)", "Unable to start the lyric session: \(error.localizedDescription)")
            return false
        }
        ownsSession = true
        ownershipMessage = nil
        runID = UUID()
        let currentRun = runID
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            defer { startBarrier = nil }
            let stream = await playback.updates()
            guard !stopping, runID == currentRun, !Task.isCancelled else { return false }
            updateTask = Task { [weak self] in
                for await update in stream {
                    guard let self, !Task.isCancelled, self.runID == currentRun, self.ownsSession else { return }
                    self.receive(update)
                }
            }
            if !settings.requiresPlayerChoice { await playback.start(preferred: settings.player) }
            guard !stopping, runID == currentRun, !Task.isCancelled else { return false }
            restartTimeline()
            return ownsSession
        }
        startBarrier = task
        return await task.value
    }

    /// Callers withdraw their visible surface before awaiting this method.
    public func stop() async {
        if let stopBarrier { await stopBarrier.value; return }
        guard ownsSession || startBarrier != nil else { return }
        stopping = true
        runID = UUID()
        clearPlaybackFeedback()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { stopBarrier = nil; stopping = false }
            startBarrier?.cancel()
            if let startBarrier { _ = await startBarrier.value }
            updateTask?.cancel(); updateTask = nil
            cancelLyricRequest()
            cancelCandidateSearch()
            cancelAdjustment()
            importPanel?.cancel(nil); importPanel = nil
            timelineTask?.cancel(); timelineTask = nil
            browseTask?.cancel(); browseTask = nil
            clearArtwork()
            // Already sent transport commands must drain before the new owner may dispatch.
            if let commandTask { await commandTask.value }
            await playback.stop()
            snapshot = .empty; document = nil; retainedPausedPositionMS = nil; clearRejection()
            candidates = []; adjustment = nil; advanceMS = 0; seekPreviewMS = nil; seekSelection = nil
            isResolving = false; isSearchingCandidates = false
            controlsVisible = false; retirePanelInteractions(); songMenuIsOpen = false; isVisible = false; browsedCueIndex = nil
            refreshFrame()
            lease.release()
            ownsSession = false
        }
        stopBarrier = task
        await task.value
    }

    public var title: String {
        guard let selection = snapshot.selection else { return LyricLocalization.text("尚未播放音乐", "No music playing") }
        let title = selection.recording.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title! : LyricLocalization.text("未提供曲名", "Untitled track")
    }
    public var artist: String { snapshot.selection?.recording.artists.joined(separator: LyricLocalization.text("、", ", ")) ?? "" }
    public var durationMS: Int64? { snapshot.selection?.recording.durationMS.flatMap { $0 > 0 ? $0 : nil } }
    public var leadCues: [LyricDomain.Cue] { leadCueCache }
    public var currentCue: LyricDomain.Cue? {
        if let browsedCueIndex, leadCues.indices.contains(browsedCueIndex) { return leadCues[browsedCueIndex] }
        return playbackCue
    }
    /// The full reader follows the player. Browsing the compact panel only
    /// moves that panel's cursor, including while playback is paused.
    var playbackCue: LyricDomain.Cue? {
        let ids = Set(frame.presentedCues.map(\.cueID))
        return leadCues.first(where: { ids.contains($0.id) }) ?? (document?.timingLevel == .some(.none) ? leadCues.first : nil)
    }
    public var currentCueIndex: Int? { currentCue.flatMap { cue in leadCues.firstIndex(where: { $0.id == cue.id }) } }
    public var previousText: String? { contextText(at: -1) }
    public var nextText: String? { contextText(at: 1) }
    /// Neighbouring authored cues stay distinct from translations and status messages.
    /// During an authored interlude the centre is a gap, with real lines on either side.
    public func contextText(at distance: Int) -> String? {
        guard distance != 0, (-2...2).contains(distance) else { return nil }
        let index: Int
        if let currentCueIndex { index = currentCueIndex + distance }
        else if frame.phase == .interlude, let lookup = frame.lookupMS,
                let next = leadCues.firstIndex(where: { ($0.sourceStartMS ?? Int64.min) > lookup }) {
            index = next + (distance > 0 ? distance - 1 : distance)
        } else { return nil }
        return leadCues.indices.contains(index) ? leadCues[index].text : nil
    }
    public var translationText: String? {
        guard settings.showTranslation, let cue = currentCue else { return nil }
        return translationsByCue[cue.id]
    }

    private var translationsByCue = [String: String]()

    public func readingText(for cue: LyricDomain.Cue) -> String {
        guard settings.showTranslation, let translated = translationsByCue[cue.id] else { return cue.text }
        return cue.text + "\n" + translated
    }
    public var backgroundText: String? {
        guard browsedCueIndex == nil else { return nil }
        let ids = Set(frame.presentedCues.map(\.cueID))
        if let background = displayLaneCache.filter({ $0.kind == .background }).flatMap(\.cues)
            .first(where: { ids.contains($0.id) }) { return background.text }
        let focus = currentCue?.id
        return leadCues.first { ids.contains($0.id) && $0.id != focus }?.text
    }
    public var idle: Bool { snapshot.selection == nil && !snapshot.requiresAuthorization && snapshot.statusMessage == nil }
    var supportsPlaybackToggle: Bool {
        snapshot.selection != nil && (snapshot.state == .playing
            ? snapshot.capabilities.canPause : snapshot.capabilities.canPlay)
    }
    public var canTogglePlayback: Bool {
        ownsSession && !stopping && !isPerformingCommand && supportsPlaybackToggle
    }
    public var canSeek: Bool {
        ownsSession && !stopping && snapshot.capabilities.canSeek && playbackPositionMS != nil && durationMS != nil && !isPerformingCommand
    }
    public var canAnimateTokens: Bool {
        guard isVisible, browsedCueIndex == nil, frame.phase == .syncedToken,
              snapshot.state == .playing, let anchor = snapshot.anchor,
              anchor.quality == .verifiedSourceAnchor, let error = anchor.expectedErrorMS, error >= 0, error <= 250 else { return false }
        return true
    }
    public var sourceCaption: String {
        if browsedCueIndex != nil { return LyricLocalization.text("正在浏览歌词", "Browsing lyrics") }
        if snapshot.state == .paused { return LyricLocalization.text("已暂停", "Paused") }
        if document?.timingLevel == .some(.none) { return LyricLocalization.text("未同步 · 可手动阅读", "Unsynced · scroll to read") }
        return snapshot.player?.displayName ?? "LyricTile"
    }
    public var sourceAdvanceMS: Int64 {
        document?.sourceTiming.interpretation == .normalizedKnownFormat ? (document?.sourceTiming.sourceAdvanceMS ?? 0) : 0
    }

    public func setControlsVisible(_ visible: Bool) {
        if visible { controlsRevealGeneration &+= 1 }
        guard controlsVisible != visible else { return }
        controlsVisible = visible
        if visible { browseTask?.cancel(); browseTask = nil }
        else { scheduleReturnToCurrent() }
        restartTimeline()
    }
    func setFullLyricsVisible(_ visible: Bool) {
        guard isFullLyricsVisible != visible else { return }
        isFullLyricsVisible = visible
        restartTimeline(refreshImmediately: visible)
    }
    public func selectPlayer(_ player: PlayerID?) {
        var updated = settings
        updated.requiresPlayerChoice = false
        updated.preferredPlayer = player?.rawValue
        settings = updated
    }
    public func openPlayer() {
        guard let player = snapshot.player ?? settings.player else { return }
        Task { await playback.openPlayer(player) }
    }
    public func reconnect() {
        guard ownsSession, !stopping, !isPerformingCommand else { return }
        clearPlaybackFeedback()
        let reconnectRun = runID
        isPerformingCommand = true
        actionMessage = nil
        // The same barrier drains before stop releases the session. A late
        // result may clear its busy state, but cannot update a later run.
        commandTask = Task { [weak self, playback] in
            guard let self else { return }
            defer {
                self.isPerformingCommand = false
                self.commandTask = nil
                if !self.stopping, self.runID == reconnectRun { self.refreshFrame() }
            }
            guard self.ownsSession, !self.stopping, self.runID == reconnectRun else { return }
            do { try await playback.reconnect() }
            catch {
                if !Task.isCancelled, self.ownsSession, !self.stopping, self.runID == reconnectRun {
                    self.actionMessage = error.localizedDescription
                }
            }
        }
    }
    // Explicit native verification only. Reuse the production actor's bounded
    // diagnostic snapshot; ordinary operation does not record player metadata.
    func nativePlayerDiagnosticReport() async throws -> Data {
        try await playback.diagnosticReport()
    }
    public func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
    }
    @Published public private(set) var requestingPlayerAuthorization = false
    @Published public private(set) var authorizingPlayer: PlayerID?
    // Last explicit native authorization result, not a conclusion from playback.
    // Keep this separate from song-scoped actionMessage and do not persist stale
    // permission assumptions across launches or replace another player's result.
    @Published public private(set) var playerAuthorizationResults: [PlayerID: Int32] = [:]
    public func requestPlayerAuthorization(_ player: PlayerID) {
        guard player == .appleMusic || player == .spotify,
              ownsSession, !requestingPlayerAuthorization else { return }
        requestingPlayerAuthorization = true
        authorizingPlayer = player
        Task { [weak self, playback] in
            let result = await playback.authorize(player)
            guard let self else { return }
            requestingPlayerAuthorization = false
            authorizingPlayer = nil
            recordPlayerAuthorizationResult(result, for: player)
            if result == 0 { reconnect() }
        }
    }
    func recordPlayerAuthorizationResult(_ result: Int32, for player: PlayerID) {
        guard player == .appleMusic || player == .spotify else { return }
        playerAuthorizationResults[player] = result
        // Preserve the standalone product's existing message presentation.
        switch result {
        case 0: actionMessage = "已允许访问播放器。播放一首歌后，音乐板会自动出现。"
        case -600: actionMessage = "请先打开这个播放器，再点击允许访问。"
        case -1743: actionMessage = "播放器访问未获允许。其他功能仍可使用；可在系统设置的「隐私与安全性 → 自动化」中重新允许。"
        default: actionMessage = "暂时无法连接播放器（\(result)）。请打开播放器后重试。"
        }
    }
    public func perform(_ command: TransportCommand) {
        guard ownsSession, !stopping, !isPerformingCommand, let expected = snapshot.selection else { return }
        clearPlaybackFeedback()
        let commandRun = runID
        isPerformingCommand = true; actionMessage = nil
        commandTask = Task { [weak self, playback] in
            do {
                try await playback.perform(command, expected: expected)
                if case .seek = command, let self, !Task.isCancelled, self.ownsSession,
                   self.runID == commandRun, self.isCurrent(expected) {
                    self.returnToCurrent()
                }
            }
            catch {
                if let self, !Task.isCancelled, self.ownsSession, self.runID == commandRun {
                    self.recordPlaybackFailure(error, for: expected)
                }
            }
            guard let self else { return }
            self.isPerformingCommand = false
            self.seekPreviewMS = nil
            self.commandTask = nil
            self.refreshFrame()
        }
    }

    /// Consume a real command result only for its original song/session. Later
    /// lyrics work may update actionMessage without erasing this local result.
    func recordPlaybackFailure(_ error: any Error, for expected: LyricDomain.Selection) {
        guard !(error is CancellationError), isCurrent(expected) else { return }
        clearPlaybackFeedback()
        let feedback = LyricPlaybackFeedback(error: error, selection: expected)
        actionMessage = feedback.detail
        playbackFeedback = feedback
        if isVisible, NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                userInfo: [.announcement: feedback.detail, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        playbackFeedbackTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.expirePlaybackFeedback(feedback.id)
        }
    }

    func expirePlaybackFeedback(_ id: UUID) {
        guard playbackFeedback?.id == id else { return }
        clearPlaybackFeedback()
    }

    private func clearPlaybackFeedback() {
        playbackFeedbackTask?.cancel(); playbackFeedbackTask = nil
        if let feedback = playbackFeedback, actionMessage == feedback.detail { actionMessage = nil }
        playbackFeedback = nil
    }
    public func togglePlayback() {
        // Capabilities may change between rendering a control and activating it.
        guard canTogglePlayback else { return }
        perform(snapshot.state == .playing ? .pause : .play)
    }
    public func beginSeek() {
        guard canSeek else { return }
        seekSelection = snapshot.selection
        seekPreviewMS = playbackPositionMS
    }
    /// Withdrawal must not leave an unfinished drag ready to seek on reappearance.
    public func cancelSeek() {
        seekSelection = nil
        if seekPreviewMS != nil { seekPreviewMS = nil }
    }
    func previewSeek(to value: Double) {
        guard canSeek, let selection = seekSelection, isCurrent(selection), let durationMS,
              value.isFinite, value >= 0, value < Double(Int64.max) else { seekPreviewMS = nil; return }
        seekPreviewMS = min(durationMS, Int64(value))
    }
    public func finishSeek() {
        defer { seekSelection = nil }
        guard canSeek, let selection = seekSelection, isCurrent(selection), let seekPreviewMS else {
            self.seekPreviewMS = nil
            return
        }
        perform(.seek(milliseconds: seekPreviewMS))
    }
    public func seek(to cue: LyricDomain.Cue) {
        guard canSeek, let position = cue.sourceStartMS else { return }
        let target = Double(position) - Double(sourceAdvanceMS) - Double(advanceMS)
        guard target.isFinite, target < Double(Int64.max), target > Double(Int64.min) else { return }
        perform(.seek(milliseconds: max(0, Int64(target))))
    }

    public func show(_ page: LyricAuxiliaryPage) {
        guard page != .candidates || settings.onlineLyrics else { return }
        presentation = page
        // Opening an already resolved list should not blank it and repeat
        // two network searches. Explicit refresh always starts a new request.
        if page == .candidates, !isSearchingCandidates,
           candidates.isEmpty || candidates.contains(where: { $0.request.selection != snapshot.selection }) {
            searchCandidates()
        }
    }
    public func retryLyrics() {
        if let selection = snapshot.selection { resolve(selection, ignoringNegativeCache: true) }
    }
    public var canRejectCurrentLyrics: Bool {
        document?.source.providerID != "local" && document?.source.providerRecordID != nil
    }

    /// The song continues normally. Only the wrong lyric version is withdrawn,
    /// immediately, and a later retry must not redisplay the rejected bytes.
    public func rejectCurrentLyrics() {
        guard !stopping, !savingRejection, !isResolving, let selection = snapshot.selection,
              let rejected = canRejectCurrentLyrics ? document : pendingRejection,
              selection.recording.fingerprint == rejected.recording.fingerprint else { return }
        pendingRejection = rejected
        let requestID = beginLyricRequest()
        savingRejection = true
        rejectedSaveFailed = false
        cancelCandidateSearch(); cancelAdjustment(); browseTask?.cancel()
        document = nil; adjustment = nil; advanceMS = 0; candidates = []; browsedCueIndex = nil
        pausedPanelContent = nil; isResolving = false; hasRejectedLyrics = true
        refreshFrame(); restartTimeline()
        lyricTask = Task { [weak self, repository] in
            do {
                // Persist the explicit user decision even if a track transition
                // cancels display work while this actor call is queued.
                try await repository.reject(rejected, for: selection.recording)
                guard let self, self.isCurrent(selection, lyricRequest: requestID) else { return }
                self.pendingRejection = nil
                self.savingRejection = false
                self.actionMessage = LyricLocalization.text("已停用这份歌词。可为当前歌曲导入歌词。",
                    "These lyrics are no longer used. You can import lyrics for this track.")
            } catch {
                guard let self, self.isCurrent(selection, lyricRequest: requestID) else { return }
                self.savingRejection = false
                self.hasRejectedLyrics = false
                self.rejectedSaveFailed = true
                self.actionMessage = LyricLocalization.text("本次已隐藏，未能保存停用设置。请重试。", "Hidden for now. Could not save this choice. Please retry.")
            }
        }
    }

    public var hasCandidateChoices: Bool {
        settings.onlineLyrics && snapshot.selection != nil && candidates.contains { $0.request.selection == snapshot.selection }
    }

    public func isChosen(_ candidate: LyricDomain.Candidate) -> Bool {
        guard documentIsBound, candidate.request.selection == snapshot.selection,
              let source = document?.source else { return false }
        return candidate.providerID == source.providerID && candidate.providerRecordID == source.providerRecordID
    }

    public func searchCandidates() {
        guard settings.onlineLyrics, !stopping, let selection = snapshot.selection else { return }
        cancelCandidateSearch()
        let requestID = candidateRequestID
        isSearchingCandidates = true; actionMessage = nil; candidateFailure = nil
        candidateTask = Task { [weak self, repository] in
            do {
                let result = try await repository.searchCandidates(for: selection)
                guard let self, !Task.isCancelled, self.candidateRequestID == requestID, self.isCurrent(selection) else { return }
                self.candidates = result; self.isSearchingCandidates = false
            } catch {
                guard let self, !Task.isCancelled, self.candidateRequestID == requestID, self.isCurrent(selection) else { return }
                self.isSearchingCandidates = false; self.candidateFailure = Self.message(for: error); self.actionMessage = self.candidateFailure
            }
        }
    }
    public func choose(_ candidate: LyricDomain.Candidate) {
        guard settings.onlineLyrics, !stopping, let selection = snapshot.selection,
              candidate.request.selection == selection else { return }
        let requestID = beginLyricRequest(kind: .candidate)
        cancelCandidateSearch()
        lyricTask = Task { [weak self, repository] in
            do {
                let result = try await repository.fetch(candidate)
                guard self?.isCurrent(selection, lyricRequest: requestID) == true else { return }
                try await repository.bind(result, to: selection.recording)
                await self?.accept(result, for: selection, requestID: requestID, isBound: true)
                guard let self, self.isCurrent(selection, lyricRequest: requestID), self.isChosen(candidate),
                      let index = self.candidates.firstIndex(of: candidate) else { return }
                let feedback = LyricLocalization.text("正在使用第 \(index + 1) 个版本", "Using version \(index + 1)")
                self.actionMessage = feedback
                if self.presentation == .candidates {
                    NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                        userInfo: [.announcement: feedback, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
                }
            } catch { self?.finishFailure(error, for: selection, requestID: requestID, reportAction: true) }
        }
    }
    public var canAdjustTiming: Bool { document?.supportsTimingAdjustment == true }
    public func changeAdvance(to value: Int64) {
        guard canAdjustTiming, !stopping, !isSavingAdjustment, let selection = snapshot.selection, let document else { return }
        let limits = LyricDomain.UserTimingAdjustment.allowedAdvanceMS
        let value = min(limits.upperBound, max(limits.lowerBound, value))
        guard value != advanceMS else { return }
        adjustmentRequestID = UUID()
        let requestID = adjustmentRequestID
        isSavingAdjustment = true; actionMessage = nil
        adjustmentTask = Task { [weak self, repository] in
            defer {
                if let self, self.adjustmentRequestID == requestID {
                    self.isSavingAdjustment = false
                    self.adjustmentTask = nil
                }
            }
            do {
                try await repository.setAdvance(value, for: selection.recording, document: document)
                guard let self, !Task.isCancelled, self.adjustmentRequestID == requestID,
                      self.isCurrent(selection), self.document?.contentHash == document.contentHash else { return }
                self.advanceMS = value
                self.adjustment = .init(recordingFingerprint: selection.recording.fingerprint, documentContentHash: document.contentHash, userAdvanceMS: value)
                self.refreshFrame(); self.restartTimeline()
            } catch {
                guard let self, !Task.isCancelled, self.adjustmentRequestID == requestID,
                      self.isCurrent(selection), self.document?.contentHash == document.contentHash else { return }
                self.actionMessage = Self.message(for: error)
            }
        }
    }
    public func importLyrics() {
        guard !stopping, let selection = snapshot.selection else { return }
        importPanel?.cancel(nil)
        let panel = NSOpenPanel()
        importPanel = panel
        panel.title = LyricLocalization.text("为当前歌曲导入歌词", "Import lyrics for this track")
        panel.prompt = LyricLocalization.text("导入歌词", "Import lyrics")
        panel.allowedContentTypes = [.plainText, .xml, .data]
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        Task { [weak self] in
            let response = await panel.begin()
            guard let self, self.importPanel === panel else { return }
            self.importPanel = nil
            guard response == .OK, let url = panel.url, self.isCurrent(selection) else { return }
            self.importLyrics(from: url, for: selection)
        }
    }

    func importLyrics(from url: URL, for selection: LyricDomain.Selection) {
        guard isCurrent(selection) else { return }
        let requestID = beginLyricRequest(kind: .localImport)
        cancelCandidateSearch(); candidates = []
        lyricTask = Task { [weak self, repository] in
            do {
                let bytes = try await Task.detached(priority: .userInitiated) {
                    let scope = url.startAccessingSecurityScopedResource()
                    defer { if scope { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= 2 * 1024 * 1024 else { throw LyricDomain.SourceFailure.malformedDocument(.tooLarge) }
                        let data = try Data(contentsOf: url, options: .mappedIfSafe)
                        guard data.count <= 2 * 1024 * 1024 else { throw LyricDomain.SourceFailure.malformedDocument(.tooLarge) }
                        return data
                    } catch let error as LyricDomain.SourceFailure { throw error }
                    catch { throw LyricDomain.SourceFailure.unreadableFile }
                }.value
                guard let self, self.isCurrent(selection, lyricRequest: requestID) else { return }
                let document = try await repository.importLyrics(bytes, format: Self.format(for: url), for: selection)
                await self.accept(document, for: selection, requestID: requestID, isBound: true)
            } catch { self?.finishFailure(error, for: selection, requestID: requestID, reportAction: true) }
        }
    }
    public func clearCache() {
        Task { [weak self, repository] in
            do { try await repository.clearCache(); self?.actionMessage = LyricLocalization.text("自动缓存已清理，已绑定的歌词文件仍保留。", "The automatic cache is cleared. Your saved lyric files are kept.") }
            catch { self?.actionMessage = Self.message(for: error) }
        }
    }
    public func browse(by delta: Int) {
        guard !leadCues.isEmpty else { return }
        browsedCueIndex = min(leadCues.count - 1, max(0, (currentCueIndex ?? 0) + delta))
        scheduleReturnToCurrent()
    }
    // Scrolling within a wrapped cue is the same reading intent as moving
    // to the next cue. Hold it even as playback advances, and restart only
    // the existing return deadline after each actual native scroll.
    func readWithinCue(_ cueID: String, documentID: UUID?) {
        guard displayDocumentID == documentID, currentCue?.id == cueID, let index = currentCueIndex else { return }
        if browsedCueIndex != index { browsedCueIndex = index }
        scheduleReturnToCurrent()
    }
    public func returnToCurrent() {
        browseTask?.cancel(); browseTask = nil
        guard browsedCueIndex != nil else { refreshFrame(); return }
        browsedCueIndex = nil
        readingFollowRevision &+= 1
        refreshFrame()
    }

    func receive(_ update: PlaybackSnapshot) {
        let metadataChanged = snapshot.selection != update.selection
        let changed = !Self.sameSession(snapshot.selection, update.selection)
        if changed || snapshot.state != update.state { clearPlaybackFeedback() }
        if changed || update.state != .paused {
            pausedPanelContent = nil
        } else if snapshot.state == .playing, isVisible,
                  panelInteractionActive || songMenuIsOpen || seekPreviewMS != nil {
            pausedPanelContent = panelContent
        }
        if changed || update.state != .paused { retainedPausedPositionMS = nil }
        snapshot = update
        if update.state == .paused, let confirmed = projectedPosition() {
            retainedPausedPositionMS = confirmed
        }
        refreshArtwork(from: update, sessionChanged: changed)
        if changed {
            cancelLyricRequest(); cancelCandidateSearch(); cancelAdjustment(); browseTask?.cancel()
            importPanel?.cancel(nil); importPanel = nil
            document = nil; adjustment = nil; advanceMS = 0; candidates = []; browsedCueIndex = nil
            lyricFailure = nil; actionMessage = nil; seekPreviewMS = nil; seekSelection = nil; clearRejection()
            isResolving = false; isSearchingCandidates = false
            if let selection = update.selection { resolve(selection) }
        } else if metadataChanged, let selection = update.selection {
            // Late album/artist/duration fields enrich the same recording; they never erase
            // a correctly bound document. An unresolved query may use the richer metadata.
            cancelCandidateSearch()
            candidates = []
            if !documentIsBound, let document, Self.contradictsMatch(document, selection.recording) {
                cancelAdjustment(); browseTask?.cancel()
                self.document = nil; adjustment = nil; advanceMS = 0
                pausedPanelContent = nil; browsedCueIndex = nil
            }
            if document == nil, lyricRequestKind == .automatic || !isResolving { resolve(selection) }
        }
        if (changed || metadataChanged), presentation == .candidates,
           lyricRequestKind == .automatic || !isResolving { searchCandidates() }
        // Reuse the existing player heartbeat instead of adding a network
        // poller. A transient outage must recover for the current song without
        // requiring a track change or a visit to Settings. Only read-only
        // automatic lookup retries; explicit imports and choices take priority.
        if let retryAt = nextLyricRetryUptime, lookupUptime() >= retryAt,
           settings.onlineLyrics, !isResolving,
           (document == nil || canPromoteAutomaticFallback),
           lyricRequestKind == .automatic, let selection = update.selection {
            resolve(selection, recovering: true)
        }
        refreshFrame(); restartTimeline()
    }
    // Some players publish an edition or corrected title after playback
    // starts. A sparse poll alone must not withdraw a known-good match.
    private static func contradictsMatch(_ document: LyricDomain.Document, _ current: LyricDomain.RecordingIdentity) -> Bool {
        guard let matched = document.matchedRecording else { return false }
        let original = document.recording
        func nonempty(_ value: String?) -> String? {
            value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? value : nil
        }
        let observed = LyricDomain.RecordingIdentity(fingerprint: current.fingerprint,
            platformIDs: current.platformIDs.isEmpty ? original.platformIDs : current.platformIDs,
            isrc: nonempty(current.isrc) ?? original.isrc, title: nonempty(current.title) ?? original.title,
            artists: nonempty(current.artists.first) == nil ? original.artists : current.artists,
            album: nonempty(current.album) ?? original.album,
            durationMS: current.durationMS.flatMap { $0 > 0 ? $0 : nil } ?? original.durationMS,
            versionTags: current.versionTags.isEmpty ? original.versionTags : current.versionTags)
        let matcher = LyricMatcher()
        return !matcher.mayAutomaticallyAccept(matcher.evidence(for: matched, against: observed))
    }
    private func clearArtwork() {
        artworkTask?.cancel(); artworkTask = nil
        artworkToken = UUID()
        artwork = nil; lastArtworkData = nil; lastArtworkSourceURL = nil
    }
    private func refreshArtwork(from update: PlaybackSnapshot, sessionChanged: Bool, verificationOnly: Bool = false) {
        if sessionChanged { clearArtwork() }
        if let source = update.artworkSourceURL, source != lastArtworkSourceURL {
            // A real new URL must not keep the previous source's cover while
            // waiting for its bytes. Nil alone is a sparse metadata read.
            if !sessionChanged { clearArtwork() }
            lastArtworkSourceURL = source
        }
        guard let selection = update.selection, let data = update.artwork,
              !data.isEmpty, data.count <= LyricArtworkDecoder.maximumInputBytes else {
            // A sparse update in the same verified recording is not proof
            // that its known valid cover disappeared. A track change already
            // clears both the decoder request and the previous image above.
            if update.selection == nil, artworkTask != nil || artwork != nil || lastArtworkData != nil { clearArtwork() }
            return
        }
        guard data != lastArtworkData else { return }
        artworkTask?.cancel()
        artworkToken = UUID()
        let token = artworkToken
        lastArtworkData = data
        artworkTask = Task(priority: .utility) { [weak self, artworkDecoder] in
            let thumbnail = await artworkDecoder.thumbnail(from: data)
            guard !Task.isCancelled, let self, (self.ownsSession || verificationOnly), !self.stopping,
                  self.artworkToken == token, self.isCurrent(selection), self.lastArtworkData == data else { return }
            if let image = thumbnail.flatMap(NSImage.init(data:)) { self.artwork = image }
            self.artworkTask = nil
        }
    }
    private func rebuildLeadCues() {
        let projected = LyricScriptPresentation.lanes(document?.lanes ?? [], script: settings.chineseScript)
        if projectedSourceDocumentID != document?.id || displayLaneCache != projected {
            projectedSourceDocumentID = document?.id
            displayDocumentID = document.map { _ in UUID() }
        }
        displayLaneCache = projected
        let cues = displayLaneCache.filter { $0.kind == .lead }.flatMap(\.cues)
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // Prefer an explicit cue link. A bare timestamp is usable only if
        // exactly one lead line owns it, including for simultaneous singers.
        let timed = Dictionary(grouping: cues.compactMap { cue in cue.sourceStartMS.map { ($0, cue.id) } }, by: { $0.0 })
        var linked = [String: String](), inferred = [String: String]()
        for lane in displayLaneCache where lane.kind == .translation {
            for cue in lane.cues where !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let id = cue.linkedCueID {
                    if linked[id] == nil { linked[id] = cue.text }
                } else if let time = cue.sourceStartMS, let matches = timed[time], matches.count == 1 {
                    let id = matches[0].1
                    if inferred[id] == nil { inferred[id] = cue.text }
                }
            }
        }
        translationsByCue = linked.merging(inferred) { explicit, _ in explicit }
        let timedCues = document?.lanes.filter { $0.kind == .lead || $0.kind == .background }.flatMap(\.cues) ?? []
        cueBoundaryCache = Array(Set(timedCues.flatMap {
            [$0.sourceStartMS, $0.sourceEndMS].compactMap { $0 }
        })).sorted()
        leadCueCache = cues.enumerated().sorted { left, right in
            if let a = left.element.sourceStartMS, let b = right.element.sourceStartMS, a != b { return a < b }
            if left.element.sourceStartMS == nil && right.element.sourceStartMS != nil { return false }
            if left.element.sourceStartMS != nil && right.element.sourceStartMS == nil { return true }
            return left.offset < right.offset
        }.map(\.element)
    }
    private var isAutomaticPlainText: Bool {
        guard !documentIsBound, let document else { return false }
        return !document.instrumental && document.timingLevel == .none
    }

    private var isAutomaticInstrumental: Bool {
        !documentIsBound && document?.instrumental == true
    }
    private var isAutomaticFallback: Bool { isAutomaticPlainText || isAutomaticInstrumental }
    private var canPromoteAutomaticFallback: Bool {
        isAutomaticFallback && !isFullLyricsVisible && !(isAutomaticPlainText && isWorkbenchReaderVisible) &&
            browsedCueIndex == nil && !panelInteractionActive && !songMenuIsOpen
    }

    private func resolve(_ selection: LyricDomain.Selection, recovering: Bool = false,
                         ignoringNegativeCache: Bool = false) {
        guard isCurrent(selection), pendingRejection == nil else { return }
        if !recovering { lyricRetryAttempt = 0 }
        let keepingFallback = recovering && isAutomaticFallback
        let wasInstrumental = isAutomaticInstrumental
        let requestID = beginLyricRequest(keepingVisiblePlainText: keepingFallback)
        let candidateID = candidateRequestID
        lyricTask = Task { [weak self, repository] in
            do {
                let lookup = try await repository.resolveForPlayback(selection, ignoringNegativeCache: ignoringNegativeCache)
                guard let self, self.isCurrent(selection, lyricRequest: requestID) else { return }
                switch lookup.resolution {
                case .document(let document):
                    if keepingFallback && !lookup.isBound && (wasInstrumental ? document.instrumental : document.timingLevel == .none) {
                        if wasInstrumental { self.instrumentalNeedsConfirmation = lookup.retryAfterSeconds != nil }
                        // No improvement. Leave the exact visible body and
                        // reading position untouched, even if the optional
                        // offline cache couldn't retain the preceding copy.
                        self.keepFallbackAfterRecovery(retryAfter: lookup.retryAfterSeconds)
                    } else if keepingFallback && !lookup.isBound && !self.canPromoteAutomaticFallback {
                        // The reader may have opened while the source request
                        // was suspended. Let the next eligible heartbeat use
                        // the improved result instead of moving their reading.
                        self.keepFallbackAfterRecovery(retryAfter: 0)
                    } else {
                        await self.accept(document, for: selection, requestID: requestID,
                                          isBound: lookup.isBound, retryAfter: lookup.retryAfterSeconds,
                                          preservingFallbackInteraction: keepingFallback)
                    }
                case .candidates(let candidates):
                    if self.candidateRequestID == candidateID { self.candidates = candidates }
                    if keepingFallback { self.keepFallbackAfterRecovery(retryAfter: nil) }
                    else { self.isResolving = false; self.refreshFrame() }
                case .notFound:
                    if keepingFallback { self.keepFallbackAfterRecovery(retryAfter: nil) }
                    else {
                        self.isResolving = false; self.document = nil
                        self.refreshFrame(); self.restartTimeline()
                    }
                }
            } catch {
                guard let self, self.isCurrent(selection, lyricRequest: requestID) else { return }
                if keepingFallback {
                    // A background timing upgrade never hides verified words
                    // or replaces them with a temporary service error.
                    let delay = Self.lyricRecoveryDelay(for: error, attempt: self.lyricRetryAttempt).map { max(wasInstrumental ? 300 : 60, $0) }
                    self.keepFallbackAfterRecovery(retryAfter: delay)
                } else {
                    self.finishFailure(error, for: selection, requestID: requestID)
                }
            }
        }
    }
    private func keepFallbackAfterRecovery(retryAfter: TimeInterval?) {
        nextLyricRetryUptime = retryAfter.flatMap { settings.onlineLyrics ? lookupUptime() + $0 : nil }
        isResolving = false
        refreshFrame(); restartTimeline()
    }
    private func accept(_ value: LyricDomain.Document, for selection: LyricDomain.Selection, requestID: UUID,
                        isBound: Bool, retryAfter: TimeInterval? = nil,
                        preservingFallbackInteraction: Bool = false) async {
        let timing = await repository.adjustment(for: selection.recording, document: value)
        guard isCurrent(selection, lyricRequest: requestID) else { return }
        if preservingFallbackInteraction && !isBound && !canPromoteAutomaticFallback {
            keepFallbackAfterRecovery(retryAfter: 0)
            return
        }
        if document?.id != value.id { cancelAdjustment() }
        documentIsBound = isBound
        document = value; adjustment = timing; advanceMS = timing?.userAdvanceMS ?? 0
        instrumentalNeedsConfirmation = isAutomaticInstrumental && retryAfter != nil
        nextLyricRetryUptime = retryAfter.flatMap {
            isAutomaticFallback && settings.onlineLyrics ? lookupUptime() + $0 : nil
        }
        lyricRetryAttempt = 0
        isResolving = false; lyricFailure = nil; actionMessage = nil; browsedCueIndex = nil; clearRejection()
        refreshFrame(); restartTimeline()
    }
    private func finishFailure(_ error: Error, for selection: LyricDomain.Selection, requestID: UUID, reportAction: Bool = false) {
        guard isCurrent(selection, lyricRequest: requestID) else { return }
        var message = Self.message(for: error)
        if lyricRequestKind == .localImport, document != nil, error is LyricDomain.SourceFailure {
            message += LyricLocalization.text(" 原有歌词已保留。", " Your previous lyrics are kept.")
        }
        isResolving = false; lyricFailure = message; refreshFrame()
        if reportAction { actionMessage = message }
        if !reportAction, lyricRequestKind == .automatic, settings.onlineLyrics, document == nil,
           let delay = Self.lyricRecoveryDelay(for: error, attempt: lyricRetryAttempt) {
            nextLyricRetryUptime = lookupUptime() + delay
            lyricRetryAttempt = min(lyricRetryAttempt + 1, 4)
        }
    }
    static func lyricRecoveryDelay(for error: Error, attempt: Int) -> TimeInterval? {
        guard let failure = error as? LyricDomain.SourceFailure else { return nil }
        switch failure {
        case .transportUnavailable: return min(60, 5 * pow(2, Double(max(0, min(attempt, 4)))))
        case .rateLimited(let seconds): return max(5, Double(seconds))
        default: return nil
        }
    }
    private func beginLyricRequest(kind: LyricRequestKind = .automatic, keepingVisiblePlainText: Bool = false) -> UUID {
        cancelLyricRequest()
        lyricRequestKind = kind
        isResolving = true
        if !keepingVisiblePlainText { lyricFailure = nil; actionMessage = nil }
        refreshFrame()
        return lyricRequestID
    }
    private func cancelLyricRequest() {
        if savingRejection {
            savingRejection = false
            rejectedSaveFailed = pendingRejection != nil
            hasRejectedLyrics = false
        }
        nextLyricRetryUptime = nil
        lyricRequestID = UUID()
        lyricTask?.cancel(); lyricTask = nil
    }
    private func cancelCandidateSearch() {
        if let candidateFailure {
            if actionMessage == candidateFailure { actionMessage = nil }
            self.candidateFailure = nil
        }
        candidateRequestID = UUID()
        candidateTask?.cancel(); candidateTask = nil
        isSearchingCandidates = false
    }
    private func cancelAdjustment() {
        adjustmentRequestID = UUID()
        adjustmentTask?.cancel(); adjustmentTask = nil
        isSavingAdjustment = false
    }
    private func refreshFrame() {
        guard let selection = snapshot.selection else {
            frame = .init(selection: nil, phase: .noPlayback, playbackState: snapshot.state, lookupMS: nil, presentedCues: [])
            return
        }
        if document?.instrumental == true && instrumentalNeedsConfirmation {
            // A catalogue's instrumental flag is not confirmation when another
            // source was temporarily unavailable. Keep the status honest while
            // the existing heartbeat waits for the permitted recovery window.
            frame = .init(selection: selection, phase: .sourceUnavailable, playbackState: snapshot.state,
                          lookupMS: projectedPosition(), presentedCues: [])
            return
        }
        let previous = frame
        defer {
            // Sparse polls retain the last rendered cue while the same session
            // reconnects. The source status still reports stale/unavailable data;
            // no elapsed time or new lyric position is invented.
            if frame.phase == .positionUnavailable, let document,
               previous.presentedCues.allSatisfy({ presented in
                   document.lanes.contains { $0.cues.contains { $0.id == presented.cueID } }
               }),
               Self.sameSession(previous.selection, snapshot.selection),
               [.syncedLine, .syncedToken, .plainText, .interlude].contains(previous.phase) {
                frame = .init(selection: selection, phase: previous.phase, playbackState: snapshot.state,
                              lookupMS: previous.lookupMS, presentedCues: previous.presentedCues)
            }
        }
        if let anchor = snapshot.anchor, let projected = try? timeline.frame(anchor: anchor, at: PlaybackClock.now(), document: document, adjustment: adjustment) {
            if isResolving && document == nil {
                frame = .init(selection: selection, phase: .resolving, playbackState: snapshot.state, lookupMS: projected.lookupMS, presentedCues: [])
            } else if document == nil && !isResolving {
                frame = .init(selection: selection, phase: lyricFailure == nil ? .notFound : .sourceUnavailable, playbackState: snapshot.state, lookupMS: projected.lookupMS, presentedCues: [])
            } else { frame = projected }
        } else {
            let phase: LyricDomain.DisplayPhase = document?.instrumental == true ? .instrumental
                : document?.timingLevel == .some(.none) ? .plainText
                : isResolving && document == nil ? .resolving : .positionUnavailable
            frame = .init(selection: selection, phase: phase, playbackState: snapshot.state, lookupMS: nil, presentedCues: [])
        }
    }
    public func projectedPosition(at now: LyricDomain.MonotonicStamp = PlaybackClock.now()) -> Int64? {
        guard let anchor = snapshot.anchor, let position = anchor.positionMS,
              anchor.quality != .unavailable, anchor.quality != .stale else { return nil }
        guard now.clockDomainID == anchor.observedAt.clockDomainID, now.nanoseconds >= anchor.observedAt.nanoseconds else { return nil }
        let elapsed = Double(now.nanoseconds - anchor.observedAt.nanoseconds) / 1_000_000
        guard anchor.state != .unknown, anchor.playbackRate.isFinite,
              anchor.state != .playing || elapsed <= Double(timeline.maximumPlayingAnchorAgeMS) else { return nil }
        let value = Double(position) + (anchor.state == .playing ? elapsed * max(0, anchor.playbackRate) : 0)
        guard value.isFinite, value >= 0, value < Double(Int64.max) else { return nil }
        return durationMS.map { min($0, Int64(value)) } ?? Int64(value)
    }
    private func restartTimeline(refreshImmediately: Bool = false) {
        timelineTask?.cancel(); timelineTask = nil
        guard ownsSession, isVisible || isFullLyricsVisible,
              snapshot.state == .playing, snapshot.anchor?.positionMS != nil else { return }
        timelineTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            if refreshImmediately { self?.refreshFrame() }
            while !Task.isCancelled {
                guard let self, self.ownsSession, self.isVisible || self.isFullLyricsVisible,
                      self.snapshot.state == .playing else { return }
                let delay = self.nextRefreshDelay()
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                self.refreshFrame()
            }
        }
    }
    func nextRefreshDelay(at now: LyricDomain.MonotonicStamp = PlaybackClock.now()) -> Double {
        guard let anchor = snapshot.anchor, anchor.state == .playing,
              let position = projectedPosition(at: now) else { return 1 }
        let ageSeconds = Double(now.nanoseconds - anchor.observedAt.nanoseconds) / 1_000_000_000
        // Wake when this exact source anchor expires even without lyrics. The
        // extra millisecond crosses the timeline's inclusive freshness limit.
        var delay = max(0.025, Double(timeline.maximumPlayingAnchorAgeMS + 1) / 1000 - ageSeconds)
        // Hover updates the progress readout at least four times per second.
        // A nearer line boundary or anchor expiry still takes precedence.
        if controlsVisible { delay = min(0.25, delay) }
        else if frame.phase == .syncedToken { delay = min(1, delay) }
        if anchor.playbackRate > 0, durationMS.map({ position < $0 }) ?? true {
            let lookup = Double(position) + Double(sourceAdvanceMS) + Double(advanceMS)
            var low = 0, high = cueBoundaryCache.count
            while low < high {
                let middle = low + (high - low) / 2
                if Double(cueBoundaryCache[middle]) <= lookup { low = middle + 1 } else { high = middle }
            }
            if low < cueBoundaryCache.count {
                delay = min(delay, (Double(cueBoundaryCache[low]) - lookup) / (1000 * anchor.playbackRate))
            }
        }
        return max(0.025, delay)
    }
    private func scheduleReturnToCurrent() {
        browseTask?.cancel()
        guard browsedCueIndex != nil, !controlsVisible else { return }
        browseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.returnToCurrent()
        }
    }
    private func isCurrent(_ selection: LyricDomain.Selection) -> Bool {
        !stopping && Self.sameSession(snapshot.selection, selection)
    }
    private func isCurrent(_ selection: LyricDomain.Selection, lyricRequest requestID: UUID) -> Bool {
        !Task.isCancelled && lyricRequestID == requestID && isCurrent(selection)
    }
    static func sameSession(_ left: LyricDomain.Selection?, _ right: LyricDomain.Selection?) -> Bool {
        guard let left, let right else { return left == nil && right == nil }
        return left.playerBundleID == right.playerBundleID && left.sessionID == right.sessionID
            && left.generation == right.generation && left.recording.fingerprint == right.recording.fingerprint
    }
    private func settingsChanged(from previous: LyricSettings) {
        settings.save(to: defaults)
        if settings.chineseScript != previous.chineseScript {
            rebuildLeadCues()
            pausedPanelContent = nil
        }
        if settings.preferredPlayer != previous.preferredPlayer { clearPlaybackFeedback() }
        if settings.onlineLyrics != previous.onlineLyrics {
            let enabled = settings.onlineLyrics
            if !enabled {
                if lyricRequestKind != .localImport { cancelLyricRequest(); isResolving = false }
                cancelCandidateSearch(); candidates = []
            }
            Task { [weak self, repository] in
                guard let self, self.settings.onlineLyrics == enabled else { return }
                await repository.setOnlineEnabled(enabled)
                guard self.settings.onlineLyrics == enabled else { return }
                guard self.lyricRequestKind != .localImport || !self.isResolving else { self.refreshFrame(); return }
                if enabled && self.presentation == .candidates { self.searchCandidates() }
                if enabled || (self.document == nil && !self.isResolving) { self.retryLyrics() }
                else { self.refreshFrame() }
            }
        }
        if ownsSession, !settings.requiresPlayerChoice,
           previous.requiresPlayerChoice || settings.preferredPlayer != previous.preferredPlayer {
            let run = runID
            Task { [weak self] in
                guard let self, ownsSession, !stopping, runID == run else { return }
                // start also selects the requested target if already running.
                await playback.start(preferred: settings.player)
            }
        }
    }
    private static func format(for url: URL) -> LyricDomain.Format {
        switch url.pathExtension.lowercased() {
        case "lrc": .lrc
        case "lrcx": .lrcx
        case "ttml", "xml": .ttmlAppleAMLL
        case "qrc": .qrcPlaintext
        case "yrc": .yrcPlaintext
        case "yaml", "yml", "lyricsfile": .lyricsfileV1Draft
        default: .plainText
        }
    }
    nonisolated static func message(for error: Error, language: LyricLanguage? = nil) -> String {
        func localized(_ chinese: String, _ english: String) -> String {
            LyricLocalization.text(chinese, english, language: language)
        }
        guard let failure = error as? LyricDomain.SourceFailure else { return error.localizedDescription }
        return switch failure {
        case .notFound: localized("还没有找到歌词", "No lyrics found")
        case .rateLimited(let seconds): localized("歌词服务暂时繁忙，请在约 \(max(1, seconds)) 秒后再试。", "The lyric service is busy. Try again in about \(max(1, seconds)) seconds.")
        case .transportUnavailable: localized("暂时连接不到歌词服务，稍后可以重试。", "Unable to reach the lyric service. Try again later.")
        case .invalidServiceResponse: localized("歌词服务返回的内容暂时无法使用，请稍后重新查找。", "The lyric service returned unusable content. Try searching again later.")
        case .unreadableFile: localized("无法打开选中的歌词文件，请确认文件仍在原处且可以读取。", "The selected lyric file could not be opened. Check that it still exists and is readable.")
        case .invalidDocument: localized("歌词内容格式不正确，请检查文件内容后重试。", "The lyric content is not in a valid format. Check the file contents and try again.")
        case .malformedDocument(let issue):
            switch issue {
            case .invalidOffset(let line): localized("第 \(line) 行的 offset 必须是整数毫秒，例如 [offset:0]。", "The offset on line \(line) must be an integer in milliseconds, for example [offset:0].")
            case .invalidTimestamp(let line): localized("第 \(line) 行的时间标记格式不正确，例如应写为 [01:23.45]。", "The timestamp on line \(line) is invalid. Use a time such as [01:23.45].")
            case .missingTimestamps: localized("没有找到有效的歌词时间标记，请检查 [分:秒] 格式。", "No valid lyric timestamps were found. Check the [minutes:seconds] format.")
            case .invalidEncoding: localized("歌词文件不是有效的 UTF-8 文本，请转换编码后重试。", "The lyric file is not valid UTF-8 text. Convert its encoding and try again.")
            case .tooLarge: localized("歌词文件超过 2 MiB，请选择较小的歌词文件。", "The lyric file exceeds 2 MiB. Choose a smaller lyric file.")
            }
        case .unsupportedFormat: localized("暂不支持这个歌词格式。", "This lyric format is not supported yet.")
        case .unsupportedTimingProfile: localized("歌词使用了暂不支持的时间格式。", "This lyric timing format is not supported yet.")
        case .staleGeneration: localized("歌曲已经切换，请为当前歌曲重试。", "The track has changed. Try again for the current track.")
        case .accessUnavailable: localized("此歌词来源暂不可用，可以导入本地歌词。", "This lyric source is unavailable. You can import a local lyric file.")
        }
    }
}
