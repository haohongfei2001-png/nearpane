import AppKit
import Combine
import Darwin
import NearpaneCore
import Observation
import SaytileKit
import SaytileVoiceUI

/// A burst of notifications denotes new durable speech, not a separate
/// read per event. Notifications before the read begins are already covered;
/// notifications arriving during the read need one trailing refresh.
struct VoiceRecognitionRefreshBatch {
    private enum Phase: Equatable { case idle, waiting, reading, readingWithPending }
    private var phase = Phase.idle

    mutating func request() -> Bool {
        switch phase {
        case .idle: phase = .waiting; return true
        case .reading: phase = .readingWithPending; return false
        case .waiting, .readingWithPending: return false
        }
    }

    mutating func beginRead() { phase = .reading }

    mutating func finishRead() -> Bool {
        let pending = phase == .readingWithPending
        phase = .idle
        return pending
    }
}

/// A presentation of Saytile's capture state, never an independent recognition state machine.
enum PanelCaptureVisualState { case paused, standby, recognizing }
struct PanelCapturePresentation: Equatable {
    let state: PanelCaptureVisualState
    let liveVoiceLevel: Double?
    init(_ capture: CaptureState, _ level: Float) {
        switch capture {
        case .speaking:
            state = .recognizing
            liveVoiceLevel = level.isFinite && level >= 0 ? Double(min(1, level)) : nil
        case .listening: state = .standby; liveVoiceLevel = nil
        case .paused, .starting, .interrupted: state = .paused; liveVoiceLevel = nil
        }
    }
}

@MainActor
protocol VoiceInput: AnyObject {
    func setCaptureIntent(_ id: UUID?)
    func start(requestPermission: Bool) async throws
    func pause() async
    func retry(_ id: UUID) async throws
    var isArchiveRetryInProgress: Bool { get }
    func playArchive(_ members: [UUID], id: UUID, notice: @escaping (String?) -> Void,
                     ended: @escaping () -> Void) async throws
    func stopArchivePlayback()
    func revokeCloud()
    func configure(_ configuration: RecognitionConfiguration) async
    func shutdown() async
}

extension VoiceInput {
    func setCaptureIntent(_ id: UUID?) {}
    var isArchiveRetryInProgress: Bool { false }
}

@MainActor
private final class DomainInput: VoiceInput {
    let audio: AudioController
    private let recordings: SaytileStore
    private var captureGeneration: UInt64 = 0
    var observation: AnyCancellable?
    private var playbackObservation: AnyCancellable?
    private var playbackNoticeObservation: AnyCancellable?
    private var playbackFailureObservation: AnyCancellable?
    private var archivePlayingID: UUID?
    private let requireExistingPermissions: Bool
    private let profile: VoiceRecognitionProfile?
    private let models: VoiceLocalModels
    private var configuration = RecognitionConfiguration()
    init(store: SaytileStore, requireExistingPermissions: Bool, profile: VoiceRecognitionProfile?,
         credentials: NearpaneVoiceCredentials?, models: VoiceLocalModels, changed: @escaping (CaptureState, Float, String?) -> Void) {
        self.profile = profile
        self.models = models
        recordings = store
        self.requireExistingPermissions = requireExistingPermissions
        // A controller first created for replay has no authority to resume recognition jobs.
        audio = credentials?.controller(store: store, configuration: configuration, startupRecoveryReady: false)
            ?? AudioController(store: store, recognitionConfiguration: configuration, startupRecoveryReady: false)
        audio.nearpaneLocalFinal = { intent, proof in
            if let intent {
                LocalToolStage.voiceRecordingLinked.emit(intent, hash: LocalToolStage.digest(Data(proof.recording.uuidString.utf8)))
            }
            if let audioHash = proof.audioSHA256 { LocalToolStage.voiceAudioPersisted.emit(proof.recording, hash: audioHash) }
            switch proof.state {
            case .final: LocalToolStage.voiceFinal.emit(proof.recording, hash: proof.finalSHA256)
            case .recoverable: LocalToolStage.voiceRecoverable.emit(proof.recording, hash: proof.audioSHA256)
            case .discarded: LocalToolStage.voiceDiscarded.emit(proof.recording)
            case .unverified: LocalToolStage.voiceUnverified.emit(proof.recording)
            }
        }
        observation = Publishers.CombineLatest3(audio.$state, audio.$level, audio.$issue).sink {
            changed($0, $1, $2)
        }
    }
    func setCaptureIntent(_ id: UUID?) {
        captureGeneration &+= 1
        audio.nearpaneCaptureIntent = id
    }
    func start(requestPermission: Bool) async throws {
        let generation = captureGeneration
        // Do not trigger engine asset installation as a side effect of trying the voice button.
        let route = VoiceInputRoute.current()
        if route.action != nil { throw AudioFailure.message(route.label) }
        try await prepareConfiguration()
        try await checkReadiness(configuration, generation: generation)
        audio.completeStartupRecovery()
        await audio.start(requestPermission: requestPermission && !requireExistingPermissions)
    }
    func pause() async {
        captureGeneration &+= 1
        await audio.pause()
    }
    private func checkReadiness(_ route: RecognitionConfiguration, generation: UInt64) async throws {
        if !route.cloudEnabled {
            try await models.apply(to: audio)
            let availability = await audio.nearpaneLocalAvailability()
            guard availability.installed else { throw AudioFailure.message(availability.message) }
        }
        try Task.checkCancellation()
        guard generation == captureGeneration else { throw CancellationError() }
    }
    var isArchiveRetryInProgress: Bool { audio.reprocessingID != nil }
    func retry(_ id: UUID) async throws {
        let generation = captureGeneration
        let expected = try await profile?.retryConfiguration(for: id, in: recordings) ?? RecognitionConfiguration()
        // A local retry restricts this ticket only. Replacing the input route
        // would also cancel unrelated recognition and change future speech.
        if expected.cloudEnabled { await configure(expected) }
        try await checkReadiness(expected, generation: generation)
        audio.completeStartupRecovery()
        await audio.retry(recordingID: id, expectedConfiguration: expected)
    }
    func playArchive(_ members: [UUID], id: UUID, notice: @escaping (String?) -> Void,
                     ended: @escaping () -> Void) async throws {
        guard audio.state == .paused, audio.playingID == nil else { throw StoreError.recordingActive }
        archivePlayingID = id
        playbackObservation = audio.$playingID.removeDuplicates().dropFirst().sink { if $0 == nil { ended() } }
        // Saytile may skip unavailable originals even when the paragraph
        // remains playable. Forward that real result throughout the playback.
        playbackNoticeObservation = audio.$playbackNotice.removeDuplicates().dropFirst().sink { notice($0) }
        // AVAudioPlayer can fail after play() has returned. Saytile publishes
        // that failure on issue immediately before clearing the playing ID.
        // Ignore the controller's existing issue, but allow a repeated failure.
        playbackFailureObservation = audio.$issue.dropFirst().sink { [weak self] issue in
            guard let self, let issue, self.archivePlayingID == id, self.audio.playingID == id else { return }
            notice(issue)
        }
        try await audio.play(recordingIDs: members, playbackID: id)
    }
    func stopArchivePlayback() {
        playbackObservation = nil
        playbackNoticeObservation = nil
        playbackFailureObservation = nil
        if let archivePlayingID, audio.playingID == archivePlayingID { audio.stopPlayback() }
        archivePlayingID = nil
    }
    private func prepareConfiguration() async throws {
        guard let profile else { return }
        try await configure(profile.configurationForInput())
    }
    func revokeCloud() { audio.revokeCloudRecognition() }
    func configure(_ value: RecognitionConfiguration) async {
        guard configuration != value else { return }
        configuration = value
        await audio.setRecognitionConfiguration(value)
    }
    func shutdown() async {
        captureGeneration &+= 1
        observation = nil
        await audio.shutdown()
        await models.release()
    }
}

public enum VoiceHostInterruption {
    case fullscreen, session
    var message: String {
        switch self {
        case .fullscreen: "已因进入全屏暂停收音，返回后可继续。"
        case .session: "桌面会话已中断收音，返回后可继续。"
        }
    }
}

@MainActor @Observable
public final class VoiceModule: HostModule {
    typealias MakeInput = (SaytileStore, @escaping (CaptureState, Float, String?) -> Void) -> any VoiceInput
    @ObservationIgnored private let openStore: @MainActor () async throws -> SaytileStore
    @ObservationIgnored private let makeInput: MakeInput
    @ObservationIgnored private var store: SaytileStore?
    @ObservationIgnored private var panelReads = 0
    @ObservationIgnored private var waitingForPanelReads: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var audioRecoveryReady = false
    @ObservationIgnored private var input: (any VoiceInput)?
    private var intent: UUID?
    @ObservationIgnored private var awaitingFirstPCM = false
    private var boundaryPause: Task<Void, Never>?
    typealias ManualInputFactory = (SaytileStore) throws -> NearpaneManualInsertion
    @ObservationIgnored private var makeManualInput: ManualInputFactory?
    @ObservationIgnored private var manualInput: NearpaneManualInsertion?
    @ObservationIgnored private var manualTask: Task<Void, Never>?
    var canBindDraft: Bool { active && store != nil }
    var offersManualInput: Bool { makeManualInput != nil }
    private(set) var draftBinding: VoiceDraftBinding?
    private(set) var bindingDraft = false

    /// Capture on the menu event. An unavailable store must never defer target selection.
    @discardableResult func bindCurrentDraft() -> Task<Void, Never>? {
        guard active, let store, let makeManualInput, draftBinding == nil, !inserting, !bindingDraft else { return nil }
        let epoch = generation
        let binding: VoiceDraftBinding
        do { binding = VoiceDraftBinding(store: store, gesture: try makeManualInput(store)) }
        catch {
            insertionNotice = "请确认辅助功能权限并在目标草稿中放置光标。"
            return nil
        }
        bindingDraft = true
        draftBinding = binding
        return Task { [self] in
            defer { bindingDraft = false }
            guard active, generation == epoch, draftBinding === binding else { binding.stop(); return }
            await connectDraft(binding, epoch: epoch)
        }
    }

    private func connectDraft(_ binding: VoiceDraftBinding, epoch: Int) async {
        do {
            try await withPanelRead { _ in
                try await binding.bind { [weak self, weak binding] in
                    guard let self, let binding, draftBinding === binding else { return }
                    draftBinding = nil
                    insertionNotice = "草稿绑定已结束，后续文字只保存到语音档案。"
                }
            }
            guard active, generation == epoch, draftBinding === binding else { binding.stop(); return }
            insertionNotice = nil
        } catch {
            binding.stop()
            guard active, generation == epoch, draftBinding === binding else { return }
            draftBinding = nil
            insertionNotice = "请确认辅助功能权限并在目标草稿中放置光标。"
        }
    }

    @discardableResult func unbindDraft() -> Task<Void, Never>? {
        let ending = draftBinding?.stop()
        draftBinding = nil
        return ending
    }
    private(set) var inserting = false
    private(set) var insertionNotice: String?
    private(set) var recognitionProfile: VoiceRecognitionProfile?
    private(set) var changingRecognition = false
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var draftWrite: Task<Bool, Never>?
    @ObservationIgnored private var draftSearchRefresh: Task<Void, Never>?
    // One durable slot per recording, but a failed write belongs to an editor.
    // Keep its opening snapshot and text together until that editor settles.
    private struct PendingDraft {
        let text: String
        let opening: BoardEditBase?
    }
    private var failedDrafts: [UUID: [PendingDraft]] = [:]
    // An identical starting revision does not identify the writer of a draft.
    @ObservationIgnored private var writtenDrafts: [UUID: (text: String, opening: BoardEditBase, stamp: String)] = [:]
    // A nil preferred revision is itself a meaningful starting version.
    struct BoardEditBase: Sendable {
        let revision: UUID?
        // Each editor may replace only what it opened or subsequently wrote.
        let session = UUID()
        var draftAtOpen: String? = nil
        var stamp: String? = nil
    }
    struct BoardEditConflict: Identifiable {
        let id = UUID()
        let saved: Recording
        let local: String
        let session: UUID?
    }
    @ObservationIgnored private var boardEditBases: [UUID: BoardEditBase] = [:]
    private var boardEditConflicts: [UUID: BoardEditConflict] = [:]

    // The two boards may be editing the same recording, even with identical
    // text. A review only authorizes the editor which requested it.
    func boardEditConflict(_ id: UUID, base: BoardEditBase? = nil) -> BoardEditConflict? {
        guard let review = boardEditConflicts[id],
              review.session == (base ?? boardEditBases[id])?.session else { return nil }
        return review
    }
    private(set) var boardEditFailures: [UUID: String] = [:]
    // Archive corrections and independent recording drafts have different lifetimes.
    // A filtered-out paragraph still owns its unsaved text until its write succeeds.
    var failedArchiveEdits: [VoiceArchiveBuffer] {
        archiveWrites.values.filter { $0.failure != nil }.sorted { $0.id > $1.id }
    }

    public var pendingDraftCopy: String? {
        var drafts = failedDrafts.sorted { $0.key.uuidString < $1.key.uuidString }.flatMap { $0.value.map(\.text) }
        for edit in failedArchiveEdits {
            drafts.append(edit.text.isEmpty ? "（语音段落 \(edit.id) 的正文已清空，尚未保存）" : edit.text)
        }
        return drafts.isEmpty ? nil : drafts.joined(separator: "\n\n")
    }

    public var draftSaveIssue: String? {
        if !failedArchiveEdits.isEmpty { return "语音仓库有未保存的修改，请回到仓库核对或重试。" }
        return failedDrafts.isEmpty ? nil : "语音草稿未保存。请恢复写入后重试。"
    }
    @ObservationIgnored private var revisionObserver: NSObjectProtocol?
    @ObservationIgnored private var notifiedRefresh: Task<Void, Never>?
    @ObservationIgnored private var notificationBatch = VoiceRecognitionRefreshBatch()
    // Observed only in a dedicated acceptance session; text never leaves the domain.
    @ObservationIgnored public var acceptanceEvent: ((String) -> Void)?
    public var openRecordingIDs: [UUID] { rows.filter(\.isRecording).map(\.id) }
    @ObservationIgnored public var openingFailed: (() -> Void)?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshID = 0
    // A newer read in flight is not a published snapshot. Let the first
    // completed read publish, but never overwrite a newer result or a clear.
    @ObservationIgnored private var publishedRefresh = 0
    private var limit = 60
    private var hiddenThrough: Int64 = 0
    private var lastSeenPosition: Int64 = 0
    // An in-progress recording keeps its position as speech arrives. Hide
    // only the observed revision, never a future correction or final result.
    private struct LiveTail {
        let position: Int64
        let id: UUID
        let revision: UUID?
    }
    @ObservationIgnored private var liveTail: LiveTail?
    @ObservationIgnored private var clearedLive: LiveTail?

    func clearReadingSurface() {
        guard active, !isEditingOnBoard, !inserting else { return }
        clearedLive = liveTail
        hiddenThrough = max(hiddenThrough, liveTail.map { $0.position - 1 } ?? lastSeenPosition)
        boardParagraphs = []
        hasEarlier = false
        limit = 60
        refreshID += 1
        publishedRefresh = refreshID
    }

    @discardableResult func togglePin(_ id: Int64) async throws -> Bool {
        let pinned = try await withArchiveRead { store in try await store.toggleParagraphPinned(paragraphID: id) }
        archiveRevision += 1
        await refresh()
        return pinned
    }

    @discardableResult func removeAudioOnly(_ id: UUID) async throws -> AudioState {
        guard canPlayArchive, !isEditingOnBoard, !inserting, archivePlaybackParagraph == nil else {
            throw StoreError.recordingActive
        }
        let epoch = generation
        busy = true
        defer { if generation == epoch { busy = false } }
        let state = try await withPanelRead { store -> AudioState in
            guard let current = try await store.recording(id: id) else { throw StoreError.missingRecording }
            if current.audioState == .deleted { return .deleted }
            guard !current.isRecording, current.recognitionState != .running else { throw StoreError.recordingActive }
            guard current.audioState == .available || current.audioState == .deletePending else {
                throw StoreError.audioUnavailable
            }
            // Saytile commits the erasure intent before touching the file.
            // A lease can defer removal without throwing, and a filesystem
            // error can throw after admission. Retry only this recording.
            do { try await store.deleteAudio(recordingID: id) }
            catch {
                if let state = try await store.recording(id: id)?.audioState,
                   state == .deletePending || state == .deleted { return state }
                throw error
            }
            guard let state = try await store.recording(id: id)?.audioState else { throw StoreError.missingRecording }
            return state
        }
        if active, generation == epoch {
            archiveRevision += 1
            await refresh()
        }
        return state
    }

    public private(set) var active = false
    private(set) var busy = false
    public private(set) var capture: CaptureState = .paused
    // Session-only presentation demand. Editing remains in the same sidebar
    // board and never changes capture intent or the stored transcript schema.
    private var editingBoardSurfaces = Set<UUID>()
    public var isEditingOnBoard: Bool { !editingBoardSurfaces.isEmpty }
    public var sidebarMinimumHeight: Double { WorkbenchButtonGrid.minimumHeight }
    func setBoardEditing(_ editing: Bool, surface: UUID) {
        if editing { editingBoardSurfaces.insert(surface) }
        else { editingBoardSurfaces.remove(surface) }
    }
    public var panelIsCompact: Bool {
        if isEditingOnBoard { return false }
        switch capture {
        case .paused, .interrupted: return true
        case .starting, .listening, .speaking: return false
        }
    }
    /// Only activity flags enter the app updater. Audio and transcript stay in the domain.
    public var updateRequiresVoiceToFinish: Bool {
        if busy || changingRecognition || inserting || archivePlaybackParagraph != nil
            || archiveRetry?.recognitionState == .running { return true }
        switch capture {
        case .starting, .listening, .speaking: return true
        case .paused, .interrupted:
            return rows.contains { $0.isRecording || $0.recognitionState == .running }
        }
    }
    private(set) var control = PanelCapturePresentation(.paused, 0)
    private(set) var rows: [Recording] = []
    // An explicit archive retry may be outside both current windows.
    private var archiveRetry: Recording?
    private(set) var archiveRetryFailure: ArchiveRetryFailure?

    struct ArchiveRetryFailure: Equatable {
        let recordingID: UUID
        let message: String
    }
    private(set) var boardParagraphs: [BoardParagraph] = []
    public var needsLocalSetup: Bool {
        active && recognitionProfile?.enabled != true && localModels?.needsSetup == true
    }
    public var isListening: Bool { capture == .speaking || capture == .listening }
    public var latestPreview: String {
        guard let last = boardParagraphs.last else { return "" }
        return String(last.text.suffix(160))
    }

    // A device can be armed before first PCM or while waiting for a reconnect.
    // Only isListening permits a live waveform or a recording announcement.
    public var canPauseFromButtonBoard: Bool {
        active && intent != nil && !busy && !changingRecognition && boundaryPause == nil
    }

    package var captureStatus: String {
        switch capture {
        case .starting: "正在启动收音"
        case .listening: "待命"
        case .speaking: "正在识别"
        case .interrupted: intent == nil ? "暂停" : "收音中断"
        case .paused: "暂停"
        }
    }

    /// A stale context menu can only pause, never restart a later session.
    public func pauseFromButtonBoard() async {
        guard canPauseFromButtonBoard else { return }
        await toggle(requestPermission: false, pauseOnly: true)
    }

    /// Freeze exactly the visible revisions and reading boundary at the
    /// user's click. No database work is done while preparing this value.
    struct BoardCopyRequest: Sendable {
        fileprivate let generation: Int
        fileprivate let intent: VoiceCopyToken?
        fileprivate let paragraph: Int64
        fileprivate let through: Int64
        fileprivate let after: Int64
        fileprivate let displayed: [Int64: String]
    }

    struct VoiceCopyToken: Sendable {
        fileprivate let generation: Int
        let intent: ClipboardCopyIntent
    }

    func beginVoiceCopyIntent(_ board: NSPasteboard = .general) -> VoiceCopyToken {
        VoiceCopyToken(generation: generation,
                       intent: .init(board: board.name.rawValue, changeCount: board.changeCount))
    }

    func isCurrentVoiceCopy(_ token: VoiceCopyToken) -> Bool {
        generation == token.generation && token.intent.isCurrent
    }

    func prepareBoardCopy(_ id: Int64?, editing: BoardEntry? = nil, draft: String = "",
                          intent: VoiceCopyToken? = nil) -> BoardCopyRequest? {
        // The rolling timeline may evict the edited recording, or even its entire
        // paragraph. Hold one stable position, never an unbounded recording list.
        guard active, store != nil, let tail = boardParagraphs.last?.last,
              let key = editing?.paragraphID ?? id ?? boardParagraphs.last?.id,
              intent.map({ isCurrentVoiceCopy($0) }) ?? true else { return nil }
        let visible = boardParagraphs.first { $0.id == key }
        guard editing != nil || visible != nil else { return nil }
        var displayed = visible?.document.displayed ?? [:]
        if let editing {
            guard editing.position <= tail else { return nil }
            displayed[editing.position] = draft
        }
        return .init(generation: generation, intent: intent, paragraph: key,
                     through: tail, after: clearedLive?.position ?? hiddenThrough, displayed: displayed)
    }

    func copiedParagraph(_ request: BoardCopyRequest) async -> String? {
        func stillCurrent() -> Bool {
            active && generation == request.generation &&
                (request.intent.map { isCurrentVoiceCopy($0) } ?? true) && !Task.isCancelled
        }
        guard stillCurrent() else { return nil }
        do {
            let result = try await withPanelRead { store in
                // The pinned read-only SQLite has a 5s busy timeout. Keep it
                // off the UI actor and retain the live-store read barrier until
                // its real query finishes.
                let read = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let text = try store.paragraphCopy(paragraphID: request.paragraph, through: request.through,
                                                       after: request.after, displayed: request.displayed)
                    try Task.checkCancellation()
                    return text
                }
                return try await withTaskCancellationHandler {
                    try await read.value
                } onCancel: { read.cancel() }
            }
            return stillCurrent() ? result : nil
        } catch is CancellationError {
            return nil
        } catch {
            if stillCurrent() { issue = "未能读取完整段落，剪贴板未更改。" }
            return nil
        }
    }

    func copiedParagraph(_ id: Int64?, editing: BoardEntry? = nil, draft: String = "") async -> String? {
        guard let request = prepareBoardCopy(id, editing: editing, draft: draft) else { return nil }
        return await copiedParagraph(request)
    }
    // The scroll clip reports sub-row offsets at display frequency. They are
    // restoration data, not navigation events. Keep value snapshots for the
    // asynchronous reads without re-rendering every row on each wheel tick.
    @ObservationIgnored private var archiveNavigation = VoiceArchiveLocation()
    var archiveLocation: VoiceArchiveLocation {
        get {
            access(keyPath: \.archiveLocation)
            return archiveNavigation
        }
        set {
            guard archiveNavigation != newValue else { return }
            withMutation(keyPath: \.archiveLocation) { archiveNavigation = newValue }
        }
    }

    func rememberArchivePosition(_ anchor: Int64?, inset: CGFloat) {
        archiveNavigation.remember(anchor, inset: inset)
    }

    // A pending paragraph belongs to its profile even if the browser is
    // dismissed or the module retires while an asynchronous lease is opening.
    @ObservationIgnored let archiveEditingHistory = VoiceArchiveEditingHistory()
    var archiveWrites = [Int64: VoiceArchiveBuffer]()
    @ObservationIgnored weak var focusedArchiveEditor: VoiceArchiveTextView?
    func archiveEditDidCommit() {
        if active { didPublish(generation) }
        else { archiveRevision &+= 1 }
    }
    private(set) var archiveRevision = 0
    private(set) var archivePlaybackParagraph: Int64?
    private var archivePlaybackNotice: (paragraph: Int64, message: String)?
    var archivePlaybackIssue: String? { archivePlaybackNotice?.message }

    func playbackNotice(for paragraph: Int64) -> String? {
        guard let notice = archivePlaybackNotice, notice.paragraph == paragraph else { return nil }
        return notice.message
    }
    @ObservationIgnored private var archivePlaybackRequest: UUID?
    @ObservationIgnored private var archivePlaybackTask: Task<Void, Never>?
    private(set) var hasEarlier = false
    private(set) var issue: String?
    public var transcript: String { rows.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") }

    private(set) var localModels: VoiceLocalModels?

    nonisolated private static func validateArchiveFiles(in directory: URL) throws -> Bool {
        let parent = directory.deletingLastPathComponent()
        if (try? parent.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw CocoaError(.fileReadNoPermission)
        }
        // SQLite can write, truncate or remove recovery files as soon as
        // it opens. Check the full set first, including the writer lock.
        try ProfileLease.checkPath(directory)
        func ownedSize(_ name: String) throws -> off_t? {
            var info = stat()
            if lstat(directory.appendingPathComponent(name).path, &info) != 0 {
                if errno == ENOENT { return nil }
                throw CocoaError(.fileReadNoPermission)
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
                  info.st_nlink == 1 else { throw StoreError.invalidPath }
            return info.st_size
        }
        _ = try ownedSize(".writer-lock")
        let main = try ownedSize("Saytile.sqlite")
        for suffix in ["-wal", "-shm", "-journal"] {
            if try ownedSize("Saytile.sqlite" + suffix) != nil, (main ?? 0) == 0 {
                throw StoreError.database("语音主库缺失或为空，已保留恢复文件。")
            }
        }
        return main != nil
    }

    public static func retainedText(in directory: URL, page: Int = 0, probe: Bool = false) async throws -> (String, Bool) {
        try await Task.detached(priority: .utility) {
            guard try validateArchiveFiles(in: directory) else { return ("", false) }
            return try NearpaneVoiceReadback.retainedText(at: directory.appendingPathComponent("Saytile.sqlite"),
                                                          page: page, probe: probe)
        }.value
    }

    public convenience init(directory: URL, requireExistingPermissions: Bool = false, allowAPISettings: Bool = false, allowManualInsertion: Bool = false) {
        let credentials = allowAPISettings && !requireExistingPermissions
            ? NearpaneVoiceCredentials(profileID: VoiceRecognitionProfile.identifier(for: directory)) : nil
        let models = VoiceLocalModels()
        let profile = credentials.map { VoiceRecognitionProfile(directory: directory, credentials: $0) }
        self.init(openStore: {
            // Actor construction itself is synchronous: SQLite performs schema
            // migration, full-sync transactions and lock acquisition in init.
            // Wait for that work away from AppKit, while the enclosing
            // transition still owns the complete open/close lifetime.
            try await Task.detached(priority: .userInitiated) {
                _ = try Self.validateArchiveFiles(in: directory)
                return try SaytileStore(directory: directory)
            }.value
        },
                  makeInput: { DomainInput(store: $0, requireExistingPermissions: requireExistingPermissions,
                                           profile: profile, credentials: credentials, models: models, changed: $1) })
        recognitionProfile = profile
        localModels = models
        if allowManualInsertion && !requireExistingPermissions { makeManualInput = { try NearpaneManualInsertion(store: $0) } }
    }
    init(openStore: @escaping @MainActor () async throws -> SaytileStore, recognitionProfile: VoiceRecognitionProfile? = nil,
         makeManualInput: ManualInputFactory? = nil, makeInput: @escaping MakeInput) {
        self.openStore = openStore; self.makeInput = makeInput; self.makeManualInput = makeManualInput
        self.recognitionProfile = recognitionProfile
    }

    public func start() throws {
        guard !active else { return }
        active = true; generation += 1; issue = nil
        let epoch = generation
        let previous = transition
        transition = Task { [weak self] in
            await previous?.value
            guard let self, active, generation == epoch else { return }
            do {
                let opened = try await openStore()
                // Stop/restart may arrive while the background constructor
                // owns the database lock. Never publish a retired store.
                // Its close belongs to this transition, before any successor.
                guard active, generation == epoch else {
                    try? await opened.close()
                    return
                }
                attach(opened)
            } catch {
                guard active, generation == epoch else { return }
                active = false
                issue = "无法打开语音资料库；原有文字已保留。"
                openingFailed?()
                return
            }
            await recoverOnOpen(epoch)
        }
    }

    private func recoverOnOpen(_ epoch: Int) async {
        guard active, generation == epoch, let store else { return }
        do {
            try await store.installNearpaneAudioIntegrity()
            guard active, generation == epoch else { return }
            _ = try await AudioDiagnostics.recoverAudio(store: store)
            guard active, generation == epoch else { return }
            audioRecoveryReady = true
        } catch {
            guard active, generation == epoch else { return }
            issue = "原音恢复尚未完成，可在语音档案中查看已保存的文字。"
        }
        await refresh()
        guard active, generation == epoch, recognitionProfile?.enabled != true else { return }
        // Only inspect installed resources. No download, input or TCC request.
        _ = await localModels?.resolve()
    }

    private func attach(_ opened: SaytileStore) {
        store = opened
        guard revisionObserver == nil else { return }
        let epoch = generation
        // Both original ingress paths post after publishing to SaytileStore. A late correction
        // must reach a quiet panel even after the capture/status polling window has ended.
        revisionObserver = NotificationCenter.default.addObserver(forName: .init("SaytileRecognitionUpdated"),
            object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.didPublish(epoch) }
            }
    }

    private func didPublish(_ epoch: Int) {
        guard active, generation == epoch, notificationBatch.request() else { return }
        notifiedRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let self, active, generation == epoch else { return }
            notificationBatch.beginRead()
            await refreshPublishedRevision(epoch)
            guard active, generation == epoch, !Task.isCancelled else { return }
            let pending = notificationBatch.finishRead()
            notifiedRefresh = nil
            if pending { didPublish(epoch) }
        }
    }
    // Recognition and manual edits can both change a recording outside
    // the rolling panel. The open archive still needs to read that revision.
    private func refreshPublishedRevision(_ epoch: Int) async {
        let before = archiveRevision
        await refresh()
        guard active, generation == epoch, !Task.isCancelled else { return }
        if archiveRevision == before { archiveRevision += 1 }
    }

    public func waitForTransition() async { await transition?.value }

    public func stop() {
        _ = focusedArchiveEditor?.finishMarkedText()
        guard active else { return }
        let endingPlayback = archivePlaybackTask
        let endingPause = boundaryPause
        boundaryPause = nil
        if let intent { LocalToolStage.voiceInterrupted.emit(intent) }
        input?.setCaptureIntent(nil)
        intent = nil
        awaitingFirstPCM = false
        stopArchivePlayback()
        let endingDirect = unbindDraft()
        manualInput?.finish()
        manualInput = nil
        manualTask?.cancel()
        let endingInsertion = manualTask
        manualTask = nil
        inserting = false
        insertionNotice = nil
        active = false; generation += 1; updates?.cancel(); updates = nil
        if let revisionObserver { NotificationCenter.default.removeObserver(revisionObserver); self.revisionObserver = nil }
        notifiedRefresh?.cancel(); notifiedRefresh = nil
        draftSearchRefresh?.cancel(); draftSearchRefresh = nil
        notificationBatch = VoiceRecognitionRefreshBatch()
        let closingGeneration = generation
        let previous = transition, oldInput = input, oldStore = store, writes = draftWrite
        let pendingParagraphs = Array(archiveWrites.values)
        input = nil; store = nil; audioRecoveryReady = false; rows = []; boardParagraphs = []; capture = .paused; control = .init(.paused, 0)
        busy = false; hasEarlier = false; issue = nil; limit = 60; archiveRetry = nil; archiveRetryFailure = nil
        hiddenThrough = 0; lastSeenPosition = 0
        liveTail = nil; clearedLive = nil
        boardEditFailures.removeAll()
        boardEditBases.removeAll()
        boardEditConflicts.removeAll()
        transition = Task {
            await previous?.value
            await endingInsertion?.value
            await endingDirect?.value
            await endingPlayback?.value
            await endingPause?.value
            await oldInput?.shutdown()
            _ = await writes?.value
            writtenDrafts = writtenDrafts.filter { failedDrafts[$0.key] != nil }
            // Cancelling a view refresh does not cancel an already admitted SQLite read.
            // Keep the old store open across all awaits until that reader has left.
            if panelReads != 0 { await withCheckedContinuation { waitingForPanelReads = $0 } }
            if let oldStore {
                for paragraph in pendingParagraphs where paragraph.conflicts.isEmpty {
                    do { try paragraph.commit(to: oldStore, module: self) }
                    catch { paragraph.retain(error) }
                }
            }
            do { try await oldStore?.close() }
            catch { if generation == closingGeneration { issue = "语音资料库未能正常关闭。" } }
        }
    }
    public func suspend() { stop() }
    public func resume() throws { try start() }
    public func perform(_ action: ModuleAction) throws {}
    public func snapshot() throws -> ModuleProjection { .init(message: "Voice module") }

    private func currentInput() throws -> any VoiceInput {
        if let input { return input }
        guard audioRecoveryReady else { throw StoreError.database("原音恢复尚未完成。") }
        guard let store else { throw StoreError.missingRecording }
        let epoch = generation
        let input = makeInput(store) { [weak self] state, level, error in
            guard let self, active, generation == epoch else { return }
            // A reconnect notification queued before a deliberate pause must
            // not revive the waveform after capture intent has been revoked.
            guard intent != nil || !state.isRunning else { return }
            let changed = capture != state
            capture = state
            if awaitingFirstPCM, state == .listening || state == .speaking, let intent {
                LocalToolStage.firstPCM.emit(intent)
                awaitingFirstPCM = false
            }
            if changed, case .interrupted = state { unbindDraft() }
            if changed, case .interrupted = state, let intent {
                LocalToolStage.voiceInterrupted.emit(intent)
                awaitingFirstPCM = false
            }
            if changed { acceptanceEvent?("captureState") }
            if changed && state == .speaking { trackRevisions() }
            control = .init(state, level)
            if case let .interrupted(reason) = state { issue = reason } else if let error { issue = error }
        }
        self.input = input
        return input
    }

    /// A verified boundary on the resident display pauses the existing capture, including a start awaiting assets.
    /// Returning to the ordinary desktop requires another explicit start.
    @discardableResult public func interruptForHost(_ reason: VoiceHostInterruption) -> Task<Void, Never>? {
        unbindDraft()
        guard active, boundaryPause == nil, let device = input, let intent else { return nil }
        LocalToolStage.voiceInterrupted.emit(intent)
        self.intent = nil
        device.setCaptureIntent(nil)
        awaitingFirstPCM = false
        let epoch = generation
        boundaryPause = Task { [weak self] in
            await device.pause()
            guard let self, active, epoch == generation else { return }
            capture = .interrupted(reason.message)
            control = .init(capture, 0)
            issue = reason.message
            boundaryPause = nil
            trackRevisions()
            await refresh()
        }
        return boundaryPause
    }

    func toggle(requestPermission: Bool = true, pauseOnly: Bool = false) async {
        guard active, !busy, !changingRecognition, boundaryPause == nil else { return }
        stopArchivePlayback()
        busy = true
        let epoch = generation
        defer { if generation == epoch { busy = false } }
        await waitForTransition()
        guard active, generation == epoch else { return }
        if pauseOnly && intent == nil { return }
        issue = nil
        do {
            let device = try currentInput()
            if pauseOnly || capture.isRunning {
                if let intent { LocalToolStage.voicePaused.emit(intent) }
                device.setCaptureIntent(nil)
                intent = nil
                awaitingFirstPCM = false
                acceptanceEvent?("userPause")
                await device.pause()
                if active, generation == epoch, let draftBinding {
                    await draftBinding.publish()?.value
                    if self.draftBinding === draftBinding { unbindDraft() }
                }
            } else {
                let id = UUID()
                intent = id
                awaitingFirstPCM = true
                device.setCaptureIntent(id)
                LocalToolStage.voiceStarted.emit(id)
                acceptanceEvent?("userStart")
                var failure: Error?
                do { try await device.start(requestPermission: requestPermission) }
                catch { failure = error }
                // A host pause owns the outcome once it has revoked this start.
                guard active, generation == epoch, intent == id else { return }
                if failure != nil || !capture.isRunning {
                    // A failed engine start can still be armed for a device reconnect.
                    // Disarm it before making playback or a fresh user start available.
                    if failure != nil || capture == .paused { LocalToolStage.voiceInterrupted.emit(id) }
                    let message = failure is CancellationError ? nil : (failure?.localizedDescription ?? issue)
                    intent = nil
                    awaitingFirstPCM = false
                    device.setCaptureIntent(nil)
                    await device.pause()
                    guard active, generation == epoch else { return }
                    unbindDraft()
                    issue = message
                }
            }
            guard active, generation == epoch else { return }
            trackRevisions(); await refresh()
        } catch {
            if generation == epoch { issue = error.localizedDescription }
        }
    }

    private func trackRevisions() {
        updates?.cancel()
        updates = Task { [weak self] in
            var quietReads = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: quietReads > 8 ? .seconds(3) : .milliseconds(400)) } catch { break }
                guard let self, active else { break }
                await refresh()
                if capture == .speaking { quietReads = 0; continue }
                quietReads += 1
                // Allow the last revision to land, then sleep until actual voice activity.
                // A permanently queued failure does not keep polling an idle database indefinitely.
                if quietReads >= 3 && archiveRetry?.recognitionState != .running &&
                    archiveRetry?.recognitionState != .queued && !rows.contains(where: { $0.recognitionState == .running || $0.recognitionState == .queued }) { break }
                if quietReads >= 28 { break }
            }
        }
    }
    /// The first page and the count must share ownership of the same open store.
    /// A restart waits on the previous transition before opening the new store.
    func withPanelRead<T>(_ operation: (SaytileStore) async throws -> T) async throws -> T {
        let epoch = generation
        if active && store == nil { await transition?.value }
        try Task.checkCancellation()
        guard active, generation == epoch, let store else { throw CancellationError() }
        panelReads += 1
        defer {
            panelReads -= 1
            if panelReads == 0 {
                waitingForPanelReads?.resume()
                waitingForPanelReads = nil
            }
        }
        return try await operation(store)
    }

    func withArchiveRead<T>(_ operation: (SaytileStore) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let epoch = generation
        // A cancelled playback may be one of the jobs the next transition must join.
        let opening = transition
        if !active {
            // Even a passive visit takes the store's exclusive lease. Reserve
            // our place before yielding, so searches, restart, draft retry and
            // profile release all wait through the final close. Never start audio.
            let closed = AsyncStream<Void>.makeStream()
            transition = Task { for await _ in closed.stream {} }
            defer { closed.continuation.finish() }
            await opening?.value
            try Task.checkCancellation()
            guard !active, generation == epoch else { throw CancellationError() }
            let archive = try await openStore()
            guard !Task.isCancelled, !active, generation == epoch else {
                try? await archive.close()
                throw CancellationError()
            }
            let result: T
            do { result = try await operation(archive) }
            catch {
                try? await archive.close()
                throw error
            }
            try await archive.close()
            try Task.checkCancellation()
            guard !active, generation == epoch else { throw CancellationError() }
            return result
        }
        await opening?.value
        try Task.checkCancellation()
        guard active, generation == epoch else { throw CancellationError() }
        guard store != nil else { throw StoreError.database("语音资料库未打开。") }
        let result = try await withPanelRead(operation)
        try Task.checkCancellation()
        guard active, generation == epoch else { throw CancellationError() }
        return result
    }

    // A completed host pause retains the interruption reason for Settings.
    // A transient device interruption can still resume and must stay exclusive.
    private var captureIsStopped: Bool {
        !capture.isRunning && intent == nil && boundaryPause == nil
    }

    var canPlayArchive: Bool { active && captureIsStopped && !busy && !changingRecognition }

    @discardableResult func playArchiveParagraph(_ paragraph: TimelineParagraph) -> Task<Void, Never>? {
        guard canPlayArchive, paragraph.hasAudio else { return nil }
        stopArchivePlayback()
        let request = UUID()
        archivePlaybackRequest = request
        archivePlaybackParagraph = paragraph.id
        archivePlaybackTask = Task {
            do {
                let ids = try await withArchiveRead { try await $0.paragraphRecordingIDs(paragraphID: paragraph.id) }
                guard archivePlaybackRequest == request, canPlayArchive else { throw CancellationError() }
                guard ids.first == paragraph.firstRecordingID else { throw StoreError.missingRecording }
                let device = try currentInput()
                try await device.playArchive(ids, id: paragraph.firstRecordingID, notice: { [weak self] notice in
                    guard let self, archivePlaybackRequest == request,
                          archivePlaybackParagraph == paragraph.id else { return }
                    archivePlaybackNotice = notice.map { (paragraph.id, $0) }
                }) { [weak self] in
                    guard let self, archivePlaybackRequest == request else { return }
                    archivePlaybackParagraph = nil
                }
            } catch {
                if archivePlaybackRequest == request {
                    archivePlaybackParagraph = nil
                    if !(error is CancellationError) {
                        archivePlaybackNotice = (paragraph.id, error.localizedDescription)
                    }
                }
            }
            if archivePlaybackRequest == request { archivePlaybackTask = nil }
        }
        return archivePlaybackTask
    }

    public func stopArchivePlayback() {
        archivePlaybackTask?.cancel()
        archivePlaybackTask = nil
        if archivePlaybackRequest != nil { input?.stopArchivePlayback() }
        archivePlaybackRequest = nil
        archivePlaybackParagraph = nil
        archivePlaybackNotice = nil
    }

    public func refresh() async {
        guard active, store != nil else { return }
        let epoch = generation
        refreshID += 1
        let request = refreshID
        do {
            let requested = limit
            let tracked = archiveRetry
            let (entries, older, ordered, retry, tail) = try await withPanelRead { store in
                // Saytile pages by *text* for reading. Audio-only fragments still
                // participate in capture, archive, recovery and update safety.
                var page = try await store.panelTimeline(.latest).page
                var batches = [page.entries]
                var count = page.entries.count
                while count < requested, page.hasOlder, let first = page.entries.first {
                    try Task.checkCancellation()
                    page = try await store.panelTimeline(.ending(at: first.position - 1)).page
                    batches.append(page.entries)
                    count += page.entries.count
                }
                let text = Array(batches.reversed().joined().suffix(requested))
                let recent = try await store.timelinePage(.latest).entries.suffix(60)
                let start = recent.first?.position ?? Int64.max
                let rows = (text.prefix { $0.position < start } + recent).map(\.recording)
                var retry: Recording?
                if let tracked { retry = try await store.recording(id: tracked.id) }
                return (text, page.hasOlder || count > requested, rows, retry, recent.last)
            }
            guard active, generation == epoch, request > publishedRefresh else { return }
            publishedRefresh = request
            lastSeenPosition = max(lastSeenPosition, tail?.position ?? 0)
            if let tail, tail.recording.isRecording {
                // The text query can predate the lifecycle query. Only the
                // revision actually shown is eligible to be cleared.
                let shown = entries.last(where: { $0.id == tail.id })?.recording.preferredRevisionID
                liveTail = LiveTail(position: tail.position, id: tail.id, revision: shown)
            } else { liveTail = nil }
            // Recognition can revise the entire sentence. Redisplay the
            // complete new revision, without cutting by character offset.
            if let cleared = clearedLive, entries.contains(where: {
                $0.id == cleared.id && $0.recording.preferredRevisionID != cleared.revision
            }) { clearedLive = nil }
            let boundary = clearedLive?.position ?? hiddenThrough
            let readable = entries.filter { $0.position > boundary }
            let paragraphs = BoardParagraph.group(readable)
            // Another explicit retry may have been admitted while this read
            // was suspended. An older observation must not retire that job.
            let retryChanged = archiveRetry?.id == tracked?.id && retry != tracked
            if retryChanged {
                if let retry, retry.recognitionState == .failed,
                   archiveRetryFailure == nil || archiveRetryFailure?.recordingID == retry.id {
                    archiveRetryFailure = .init(recordingID: retry.id,
                        message: retry.lastError == "RecogRejected" ? (retry.displayedError ?? "重新识别未完成。")
                            : "重新识别未完成，已有资料仍保留。")
                }
                archiveRetry = retry?.recognitionState == .running || retry?.recognitionState == .queued ? retry : nil
            }
            if rows != ordered || boardParagraphs != paragraphs || retryChanged {
                rows = ordered
                boardParagraphs = paragraphs
                archiveRevision += 1
                acceptanceEvent?("voiceRows")
            }
            hasEarlier = older && readable.count == entries.count
            draftBinding?.publish()
        } catch is CancellationError {
            return
        } catch {
            if generation == epoch, request > publishedRefresh { issue = "暂时无法读取文字，请稍后再试。" }
        }
    }
    /// The gesture captures both the visible revisions and its foreground field before any await.
    @discardableResult func insertDisplayedText() -> Task<Void, Never>? {
        guard active, !inserting, draftBinding == nil, let store, let makeManualInput else { return nil }
        let visible = boardParagraphs.flatMap { $0.document.entries.map { $0.value.recording } }
        let revisions = visible.compactMap { row in row.preferredRevisionID.map { (row.id, $0, row.text) } }
        guard !revisions.isEmpty, revisions.count == visible.count else { return nil }
        let action: NearpaneManualInsertion
        do { action = try makeManualInput(store) }
        catch {
            switch error as? NativeInputError {
            case .permission: insertionNotice = "当前没有辅助功能权限，可复制文字。"
            case .noTarget: insertionNotice = "未找到前台输入框，可复制文字。"
            default: insertionNotice = "无法安全绑定当前输入框，可复制文字。"
            }
            return nil
        }
        manualInput = action
        inserting = true
        insertionNotice = nil
        let epoch = generation
        let task = Task {
            defer {
                action.finish()
                if epoch == generation { manualInput = nil; inserting = false; manualTask = nil }
            }
            do {
                try await action.bind()
                var frozen = [TranscriptRevision]()
                for (recording, revision, text) in revisions {
                    try Task.checkCancellation()
                    frozen.append(try await store.freezeRevision(recordingID: recording, revisionID: revision, text: text))
                }
                var confirmed = 0
                for item in frozen {
                    try Task.checkCancellation()
                    let result = await action.insert(recording: item.recordingID, revision: item.id)
                    guard epoch == generation else { return }
                    guard result == .confirmed else {
                        insertionNotice = (confirmed == 0 ? "" : "已确认 " + String(confirmed) + " 段。") + result.message
                        return
                    }
                    confirmed += 1
                }
                if epoch == generation { insertionNotice = "已插入 " + String(confirmed) + " 段文字。" }
            } catch {
                if epoch == generation { insertionNotice = "目标或文字已变化，已停止插入。" }
            }
        }
        manualTask = task
        return task
    }

    func loadEarlier() async {
        limit += 60; await refresh()
    }
    // A file may have disappeared since startup recovery. Do not change the
    // stored state or reset retries on a transient read failure.
    nonisolated private static func audioReady(_ id: UUID, store: SaytileStore) async throws -> Bool {
        let chunks = try await store.audioChunks(recordingID: id).filter { $0.frames > 0 }
        guard !chunks.isEmpty else { return false }
        for chunk in chunks {
            try Task.checkCancellation()
            let url = try await store.audioURL(for: chunk)
            // Saytile's replay skips its canonical 44-byte PCM WAV header
            // and streams to EOF. A file replaced, truncated or extended after
            // startup recovery must not begin a new recognition generation.
            guard Self.hasCompleteJournal(url, frames: chunk.frames) else { return false }
        }
        return true
    }

    nonisolated private static func hasCompleteJournal(_ url: URL, frames: Int64) -> Bool {
        guard frames > 0, frames <= (Int64(UInt32.max) - 36) / 2 else { return false }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return false }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == 44 + frames * 2 else { return false }
        // Use the same fixed little-endian layout as the pinned PCMJournal
        // writer, not a general WAV decoder which accepts alternate offsets.
        var expected = Data()
        func ascii(_ value: String) { expected.append(contentsOf: value.utf8) }
        func u16(_ number: UInt16) {
            var value = number.littleEndian
            withUnsafeBytes(of: &value) { expected.append(contentsOf: $0) }
        }
        func u32(_ number: UInt32) {
            var value = number.littleEndian
            withUnsafeBytes(of: &value) { expected.append(contentsOf: $0) }
        }
        ascii("RIFF"); u32(UInt32(frames * 2 + 36)); ascii("WAVEfmt "); u32(16); u16(1); u16(1)
        u32(16_000); u32(32_000); u16(2); u16(16); ascii("data"); u32(UInt32(frames * 2))
        guard let actual = try? file.read(upToCount: 44), actual == expected else { return false }
        return true
    }

    var canRetryArchive: Bool {
        active && !busy && !changingRecognition && archiveRetry?.recognitionState != .running
            && input?.isArchiveRetryInProgress != true
    }

    private func reportRetryFailure(_ id: UUID, _ message: String) {
        archiveRetryFailure = .init(recordingID: id, message: message)
        issue = message
    }

    func retry(_ id: UUID) async {
        guard active else { return }
        guard canRetryArchive else {
            reportRetryFailure(id, "已有识别操作正在进行，请稍后重试。")
            return
        }
        archiveRetryFailure = nil
        if recognitionProfile?.enabled == true, capture == .speaking || capture == .starting {
            reportRetryFailure(id, "请等待本次讲话结束后重试。")
            return
        }
        busy = true
        let epoch = generation
        defer { if epoch == generation { busy = false } }
        do {
            // Archive details can be older than the sidebar. Revalidate the
            // selected UUID and every audio chunk before constructing input.
            let source: Recording? = try await withPanelRead { store in
                guard let current = try await store.recording(id: id), current.canRetryTranscription,
                      try await Self.audioReady(id, store: store) else { return nil }
                return current
            }
            guard active, epoch == generation else { return }
            guard let source else {
                reportRetryFailure(id, "录音状态已变化，或原音缺失、不符合重识别要求。未改动已有资料。")
                await refresh()
                return
            }
            issue = nil
            let device = try currentInput()
            // The underlying engine resets a record before testing its retry
            // task. Check admission again after file validation and before the
            // reset, in case an automatic recovery became active meanwhile.
            guard !device.isArchiveRetryInProgress else {
                reportRetryFailure(id, "已有重新识别任务，请稍后再试。")
                return
            }
            try await device.retry(id)
            guard active, epoch == generation else { return }
            archiveRetry = source
            archiveRevision += 1
            trackRevisions(); await refresh()
        } catch is CancellationError {
        } catch { if active, epoch == generation { reportRetryFailure(id, error.localizedDescription) } }
    }

    func enableAPI(language: LanguagePreference, workspace: String, region: String, expertKey: String,
                   fusionKey: String, consent: Bool) async throws {
        guard let recognitionProfile, !busy, !changingRecognition, captureIsStopped else {
            throw AudioFailure.message("请先暂停收音，再启用 API。")
        }
        changingRecognition = true
        defer { changingRecognition = false }
        let value = try recognitionProfile.enable(language: language, workspace: workspace, region: region,
                                                  expertKey: expertKey, fusionKey: fusionKey, consent: consent)
        await input?.configure(value)
    }

    func disableAPI() async throws {
        guard let recognitionProfile, !changingRecognition else { throw AudioFailure.message("语音设置正在更新。") }
        changingRecognition = true
        defer { changingRecognition = false }
        let current = input
        current?.revokeCloud()
        let result = Result { try recognitionProfile.disable() }
        await current?.configure(RecognitionConfiguration())
        try result.get()
    }
    // A live detail row follows its own draft without reloading the archive
    // on every keystroke. No additional transcript cache survives the row.
    let draftChanges = PassthroughSubject<(id: UUID, text: String?), Never>()

    // The list searches persisted drafts, but ordinary previews never display
    // them. Debounce only active searches, never the write or live detail row.
    private func refreshDraftSearch() {
        guard active, !archiveLocation.query.isEmpty else { return }
        draftSearchRefresh?.cancel()
        draftSearchRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard let self, active, !archiveLocation.query.isEmpty else { return }
            archiveRevision += 1
            draftSearchRefresh = nil
        }
    }

    func currentDraft(_ id: UUID, in store: SaytileStore) async throws -> String? {
        _ = await draftWrite?.value
        if let retained = failedDrafts[id]?.last { return retained.text }
        return try await store.loadDraft(recordingID: id)
    }

    func boardEdit(_ id: UUID) async -> (text: String, base: BoardEditBase)? {
        guard active else { return nil }
        let epoch = generation
        do {
            return try await withPanelRead { store -> (text: String, base: BoardEditBase)? in
                _ = await draftWrite?.value
                guard let row = try await store.recording(id: id) else { return nil }
                let draft = try await store.boardDraft(recordingID: id)
                guard active, generation == epoch, !Task.isCancelled else { return nil }
                let pending = failedDrafts[id]?.last
                let base = pending?.opening ?? draft.map { BoardEditBase(revision: $0.base, draftAtOpen: $0.text, stamp: $0.stamp) }
                    ?? BoardEditBase(revision: row.preferredRevisionID)
                return (pending?.text ?? draft?.text ?? row.text, base)
            }
        } catch { if generation == epoch { issue = "暂时无法读取修改草稿。" }; return nil }
    }

    func editText(_ id: UUID) async -> String? {
        guard let edit = await boardEdit(id) else { return nil }
        boardEditBases[id] = edit.base
        return edit.text
    }

    private func persistBoardDraft(_ id: UUID, text: String, base: BoardEditBase?, store: SaytileStore) async throws {
        let pending = pendingIndex(id, for: base)
        var opening = base ?? failedDrafts[id]?.last?.opening ?? writtenDrafts[id]?.opening
        do {
            // Draft-only callers may have no explicit editor snapshot. Resolve
            // their base before the write so an aborted INSERT cannot lose it.
            if opening == nil {
                if let draft = try await store.boardDraft(recordingID: id) {
                    opening = BoardEditBase(revision: draft.base, draftAtOpen: draft.text, stamp: draft.stamp)
                } else if let row = try await store.recording(id: id) {
                    opening = BoardEditBase(revision: row.preferredRevisionID)
                }
            }
            guard let opening else { throw StoreError.missingRecording }
            let prior = writtenDrafts[id]
            let own = prior?.opening.session == opening.session
            let stamp = try await store.saveBoardDraft(recordingID: id, text: text, basedOn: opening.revision,
                checkingCurrent: true, previousText: own ? prior?.text : opening.draftAtOpen,
                previousStamp: own ? prior?.stamp : opening.stamp)
            removeFailure(id, at: pending)
            // Admitted saves still run after stop(). Retire ownership only after
            // the existing drain barrier has finished all queued edits.
            writtenDrafts[id] = (text, opening, stamp)
            refreshDraftSearch()
        } catch {
            removeFailure(id, at: pending)
            failedDrafts[id, default: []].append(PendingDraft(text: text, opening: opening))
            throw error
        }
    }

    // Preserve typing in Saytile's own edit-draft table, in UI order. Never publish it as recognized text.
    func stageDraft(_ id: UUID, text: String, base: BoardEditBase? = nil) {
        guard active, store != nil else { return }
        let starting = base ?? boardEditBases[id]
        if boardEditConflict(id, base: starting) != nil { boardEditConflicts[id] = nil }
        acceptanceEvent?("userEdit")
        _ = queueEdit(failure: nil) { [self] store in
            defer { draftChanges.send((id, failedDrafts[id]?.last?.text ?? text)) }
            try await persistBoardDraft(id, text: text, base: starting, store: store)
        }
    }

    func discardDraft(_ id: UUID, base: BoardEditBase? = nil, reviewed: BoardEditConflict? = nil) async -> Bool {
        let epoch = generation
        let starting = base ?? boardEditBases[id]
        if let reviewed, boardEditConflict(id, base: starting)?.id != reviewed.id { return false }
        guard let change = queueEdit(failure: "无法取消修改草稿。", recording: id, { [self] store in
            let opening = starting ?? failedDrafts[id]?.last?.opening
            let previous = writtenDrafts[id]
            let own = opening == nil || previous?.opening.session == opening?.session
            let remaining: String?
            do {
                remaining = try await store.discardMatchingBoardDraft(recordingID: id,
                    previousText: own ? previous?.text : opening?.draftAtOpen,
                    base: own ? previous?.opening.revision : opening?.revision,
                    stamp: own ? previous?.stamp : opening?.stamp, reviewed: reviewed?.saved)
            } catch StoreError.archiveEditingConflict(let saved) {
                if generation == epoch, let reviewed {
                    boardEditConflicts[id] = BoardEditConflict(saved: saved, local: reviewed.local, session: starting?.session)
                }
                throw StoreError.archiveEditingConflict(saved)
            }
            settleDraft(id, for: starting)
            draftSearchRefresh?.cancel(); draftSearchRefresh = nil
            if !archiveLocation.query.isEmpty { archiveRevision += 1 }
            draftChanges.send((id, failedDrafts[id]?.last?.text ?? remaining))
        }) else { return false }
        let saved = await change.value
        return saved && epoch == generation
    }

    @discardableResult func saveEdit(_ id: UUID, text: String, base: BoardEditBase? = nil,
                                     reviewed: BoardEditConflict? = nil) async -> Bool {
        let epoch = generation
        let starting = base ?? boardEditBases[id]
        if let reviewed {
            guard reviewed.saved.id == id, reviewed.local.utf16.elementsEqual(text.utf16),
                  boardEditConflict(id, base: starting)?.id == reviewed.id else { return false }
        }
        guard let change = queueEdit(failure: "修改尚未保存，请重试。", recording: id, { [self] store in
            let opening = starting ?? failedDrafts[id]?.last?.opening
            let prior = writtenDrafts[id]
            let ownWrite = opening == nil || prior?.opening.session == opening?.session
            let previous = ownWrite ? prior?.text : opening?.draftAtOpen
            let base = ownWrite ? prior?.opening.revision : opening?.revision
            let stamp = ownWrite ? prior?.stamp : opening?.stamp
            // A rejected autosave leaves the editor's previous version on disk.
            // Otherwise a save cannot settle newer typing from the same editor.
            let replacesPrevious = starting == nil || pendingIndex(id, for: starting) != nil
            // A comparison changes which revision may be overwritten, never
            // the owner of a draft rescued after another conflicting edit.
            let owner = opening ?? prior?.opening ?? BoardEditBase(revision: nil)
            let revision = reviewed.map { $0.saved.preferredRevisionID } ?? owner.revision
            let remaining: String?
            do {
                remaining = try await store.saveBoardEdit(recordingID: id, text: text, basedOn: revision,
                    previousText: replacesPrevious ? previous : text, base: base, stamp: stamp)
            } catch StoreError.archiveEditingConflict(let saved) {
                if generation == epoch {
                    boardEditConflicts[id] = BoardEditConflict(saved: saved, local: text, session: starting?.session)
                }
                if try await store.boardDraft(recordingID: id) == nil {
                    try await persistBoardDraft(id, text: text, base: owner, store: store)
                    draftChanges.send((id, text))
                }
                throw StoreError.archiveEditingConflict(saved)
            }
            settleDraft(id, for: starting)
            draftSearchRefresh?.cancel(); draftSearchRefresh = nil
            draftChanges.send((id, failedDrafts[id]?.last?.text ?? remaining))
        }), await change.value, epoch == generation else { return false }
        archiveEditingHistory.didCommit()
        await refreshPublishedRevision(epoch)
        return epoch == generation
    }

    private func pendingIndex(_ id: UUID, for opening: BoardEditBase?) -> Int? {
        guard let failures = failedDrafts[id] else { return nil }
        guard let opening else { return failures.indices.last }
        return failures.lastIndex { $0.opening?.session == opening.session }
    }

    private func removeFailure(_ id: UUID, at index: Int?) {
        guard let index else { return }
        failedDrafts[id]?.remove(at: index)
        if failedDrafts[id]?.isEmpty == true { failedDrafts[id] = nil }
    }

    private func settleDraft(_ id: UUID, for starting: BoardEditBase?) {
        let opening = starting ?? failedDrafts[id]?.last?.opening
        if opening == nil || writtenDrafts[id]?.opening.session == opening?.session {
            writtenDrafts[id] = nil
        }
        if boardEditConflict(id, base: starting) != nil { boardEditConflicts[id] = nil }
        if boardEditBases[id]?.session == starting?.session { boardEditBases[id] = nil }
        removeFailure(id, at: pendingIndex(id, for: starting))
    }

    private func retryFailedDrafts(in store: SaytileStore) async {
        for (id, drafts) in failedDrafts {
            for draft in drafts {
                try? await persistBoardDraft(id, text: draft.text, base: draft.opening, store: store)
            }
        }
    }

    private func drainEdits() async {
        while let tail = draftWrite {
            _ = await tail.value
            if draftWrite == tail { draftWrite = nil }
        }
    }

    /// The same writing owner decides whether its profile may be released.
    /// Checking is synchronous: a newly admitted edit must not be lost between
    /// a successful async drain and the host's final termination decision.
    public var draftsReadyForRelease: Bool {
        draftWrite == nil && failedDrafts.isEmpty && archiveWrites.isEmpty && focusedArchiveEditor?.hasMarkedText() != true
    }

    /// No store access for an idle module. A failed edit survives board changes,
    /// module retirement and a refused quit. Never restart capture to save it.
    public func finishDraftSaving() async -> Bool {
        guard focusedArchiveEditor?.finishMarkedText() != false else { return false }
        await drainEdits()
        for writer in Array(archiveWrites.values) {
            await writer.flush(module: self)
        }
        // A separate draft may have entered the serial writer while the
        // archive paragraph was committing. Its failure is unknown until then.
        await drainEdits()
        guard archiveWrites.isEmpty, focusedArchiveEditor?.hasMarkedText() != true else { return false }
        guard !failedDrafts.isEmpty else { return draftsReadyForRelease }
        if active && store == nil { await transition?.value }
        if active {
            guard let write = queueEdit(failure: nil, { [self] store in
                await retryFailedDrafts(in: store)
            }) else { return false }
            _ = await write.value
        } else {
            // Serialize with both the retiring writer and a concurrent restart.
            let previous = transition
            let retry = Task { [self] in
                await previous?.value
                guard !failedDrafts.isEmpty, let archive = try? await openStore() else { return }
                await retryFailedDrafts(in: archive)
                writtenDrafts = writtenDrafts.filter { failedDrafts[$0.key] != nil }
                try? await archive.close()
            }
            transition = retry
            await retry.value
        }
        await drainEdits()
        return draftsReadyForRelease
    }

    /// Every admitted edit participates in both user ordering and the store-close barrier.
    func queueEdit(failure: String?, recording: UUID? = nil, _ operation: @escaping @MainActor (SaytileStore) async throws -> Void) -> Task<Bool, Never>? {
        guard active, let store else { return nil }
        let previous = draftWrite, epoch = generation
        let change = Task { [weak self] in
            _ = await previous?.value
            do {
                try await operation(store)
                if self?.generation == epoch, let recording { self?.boardEditFailures[recording] = nil }
                return true
            }
            catch StoreError.archiveEditingConflict(_) {
                if self?.generation == epoch, let recording { self?.boardEditFailures[recording] = nil }
                // The editor has its own review UI. Do not leave a generic
                // capture failure behind after a successful resolution.
                return false
            }
            catch {
                if self?.generation == epoch, let failure {
                    if let recording { self?.boardEditFailures[recording] = failure }
                    else { self?.issue = failure }
                }
                return false
            }
        }
        draftWrite = change
        return change
    }
}
