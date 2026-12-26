import AppKit
import NearpaneCore
import NearpaneOrdinaryWindowRuntime
@preconcurrency import ScreenCaptureKit

/// One WindowServer surface on the observed desktop. Observation IDs include a revision and
/// cannot be used to carry a click or an image across routine reader refreshes.
struct DesktopWindowKey: Hashable {
    let pid: pid_t
    let birth: UInt64
    let number: CGWindowID
}

struct DesktopWindowTarget: Equatable {
    let key: DesktopWindowKey
    let session: UUID
    let topology, display: String
    let current: String?
    let overviewSpace: String?
    private let focusSpaceOrder: [SpaceRecord]?
    private let focusPhysicalDisplay: DisplayObservation?
    private let focusSeparateSpaces: Bool?
    var currentFocusScope: OrdinaryFocusScope? {
        focusSpaceOrder.flatMap { OrdinaryFocusScope(display: display, topology: topology, order: $0,
                                                    physicalDisplay: focusPhysicalDisplay, separateSpaces: focusSeparateSpaces) }
    }
    let publiclyVisible: Bool
    let membership: WindowMembership
    let frame: SurfaceRect
    fileprivate let catalogSize: CGSize?
    fileprivate let desktopUUID: UUID?
    private let physicalScreen: DisplayObservation?
    fileprivate let stageEnabled: Bool
    fileprivate var presentedSize: CGSize { CGSize(width: frame.width, height: frame.height) }

    init?(_ window: WindowObservation, in snapshot: DesktopSnapshot) {
        guard snapshot.isCurrentDesktopWindow(window) else { return nil }
        self.init(surface: window, in: snapshot)
    }

    /// This constructor admits read-only pictures of native fullscreen surfaces. Input callers use the ordinary initializer.
    static func preview(_ window: WindowObservation, in snapshot: DesktopSnapshot, now: Date = .now,
                        uptime: Double = ProcessInfo.processInfo.systemUptime) -> Self? {
        let active = snapshot.scopes.first { $0.displayID == window.displayID }?.records.first(where: \.isCurrent)
        if active?.fullscreenUUID == nil { return Self(window, in: snapshot) }
        guard window.metadata?.activeFullscreenSpaceID == active?.id,
              snapshot.activeSpaceWindows(on: window.displayID, now: now, uptime: uptime).contains(window) else { return nil }
        return Self(surface: window, in: snapshot, fullscreenPicture: true)
    }

    /// For the tiler's separately authorized AX resolver. No gallery or input target escapes.
    static func tilingCandidate(_ window: WindowObservation, in snapshot: DesktopSnapshot) -> (key: DesktopWindowKey, visible: Bool)? {
        guard let target = Self(surface: window, in: snapshot), let current = target.overviewSpace,
              target.membership == .known(recordIDs: [current]) else { return nil }
        return (target.key, target.publiclyVisible)
    }

    private init?(surface window: WindowObservation, in snapshot: DesktopSnapshot, fullscreenPicture: Bool = false) {
        guard fullscreenPicture || snapshot.isCurrentDesktopSurface(window), let m = window.metadata, m.pid > 1, let birth = m.launchMicroseconds, birth > 0,
              m.number > 0, fullscreenPicture || m.fullScreen != true, m.globalFrame.geometry.isValid,
              window.confidence != .synthetic,
              window.confidence != .ambiguous || (m.element == nil && m.axFrame == nil && m.axStandardWindowNumber == nil),
              m.axFrame == nil || m.presentation == .confirmed,
              m.axStandardWindowNumber == nil || m.axStandardWindowNumber == m.number else { return nil }
        let active = snapshot.scopes.filter { $0.displayID == window.displayID }.flatMap(\.records).filter(\.isCurrent)
        guard active.count <= 1, fullscreenPicture || active.first?.fullscreenUUID == nil else { return nil }
        publiclyVisible = m.isOnscreen == true && (fullscreenPicture || m.onActiveDesktop == true) && m.minimized != true
        if fullscreenPicture {
            guard let space = m.activeFullscreenSpaceID, active.first?.id == space, active.first?.fullscreenUUID != nil,
                  window.membership == .known(recordIDs: [space]), publiclyVisible else { return nil }
        } else if let space = m.overviewSpaceID {
            guard active.first?.id == space, active.first?.ordinaryUUID != nil,
                  case .known(let members) = window.membership, members.contains(space) else { return nil }
        } else if !publiclyVisible { return nil }
        overviewSpace = fullscreenPicture ? m.activeFullscreenSpaceID : m.overviewSpaceID
        key = .init(pid: m.pid, birth: birth, number: m.number)
        session = snapshot.sessionID; topology = snapshot.topologyFingerprint
        display = window.displayID; current = active.first?.id
        physicalScreen = snapshot.displays.first { $0.id == window.displayID }
        membership = window.membership; frame = m.globalFrame
        desktopUUID = fullscreenPicture ? active.first?.fullscreenUUID : active.first?.ordinaryUUID
        stageEnabled = snapshot.native?.stageManagerEnabled == true
        if !fullscreenPicture, publiclyVisible, m.overviewIsPresented == true, m.overviewOrdinaryRole == true, m.minimized == false,
           snapshot.native?.population == .workWindows, snapshot.native?.spaces == .observed, snapshot.native?.accessibility != .denied,
           snapshot.native?.stageManagerEnabled == false, snapshot.native?.windowLimitReached == false,
           snapshot.topologyConsistent, snapshot.displays.count == 1, snapshot.scopes.count == 1,
           let scope = snapshot.scopes.first, scope.displayID == display, let record = current, m.overviewSpaceID == record,
           membership == .known(recordIDs: [record]) {
            focusSpaceOrder = scope.records
            focusPhysicalDisplay = snapshot.displays.first
            focusSeparateSpaces = snapshot.separateSpaces
        } else {
            focusSpaceOrder = nil
            focusPhysicalDisplay = nil
            focusSeparateSpaces = nil
        }
        catalogSize = m.catalogLogicalFrame.map { CGSize(width: $0.width, height: $0.height) }
    }

    /// Reordering the stage can leave the same window at a new origin. Resizing the
    /// real window invalidates the cached pixels regardless of its Space membership.
    func samePicture(as other: Self) -> Bool {
        if self == other { return true }
        return overviewSpace != nil && overviewSpace == other.overviewSpace && key == other.key &&
            session == other.session && topology == other.topology && display == other.display && desktopUUID == other.desktopUUID &&
            current == other.current && membership == other.membership && stageEnabled == other.stageEnabled &&
            frame.width == other.frame.width && frame.height == other.frame.height && catalogSize == other.catalogSize
    }

    /// A card may rescale its last accepted frame while its window is being resized.
    /// A transformed Stage Manager surface still needs the separate full-size proof.
    func sameCard(as other: Self) -> Bool {
        if stageEnabled || other.stageEnabled { return samePicture(as: other) }
        return key == other.key && session == other.session && matchesScreen(other.physicalScreen) &&
            display == other.display && current == other.current && desktopUUID == other.desktopUUID &&
            overviewSpace == other.overviewSpace && membership == other.membership
    }

    fileprivate func matchesScreen(_ screen: DisplayObservation?) -> Bool {
        guard let screen, let physicalScreen else { return false }
        return screen.id == physicalScreen.id && screen.frame == physicalScreen.frame &&
            screen.backingScale == physicalScreen.backingScale && screen.rotationDegrees == physicalScreen.rotationDegrees
    }

    func present(in snapshot: DesktopSnapshot?, now: Date = .now, uptime: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard let snapshot, snapshot.sessionID == session, snapshot.topologyFingerprint == topology else { return false }
        let matched = snapshot.activeSpaceWindows(on: display, now: now, uptime: uptime)
            .filter { $0.metadata?.number == key.number }
        return matched.count == 1 && matched.first.flatMap { DesktopWindowTarget.preview($0, in: snapshot, now: now, uptime: uptime) }.map(samePicture(as:)) == true
    }

    func liveOwner() -> NSRunningApplication? {
        if case let .found(app, _) = DesktopPreviewOwner.read(key, find: NSRunningApplication.init(processIdentifier:)) { return app }
        return nil
    }

    /// Never read window titles. Require the same shared layer-zero surface, its on-screen
    /// frame and the public current-desktop list on both sides of an asynchronous capture.
    @MainActor func isVisibleSurface(for purpose: SurfacePurpose = .picture) -> Bool {
        guard inPublicActiveList(for: purpose) else { return false }
        return sharedSurface(visible: true, matchFrame: true, for: purpose)
    }

    @MainActor func inPublicActiveList(for purpose: SurfacePurpose = .picture) -> Bool {
        let owner = purpose == .windowSelection ? selectionOwner().app : liveOwner()
        return owner != nil && (NSWindow.windowNumbers(options: .allApplications) ?? []).contains(NSNumber(value: key.number))
    }

    enum SurfacePurpose {
        case picture, windowSelection

        func accepts(drawn: Bool, allowsContent: Bool) -> Bool {
            drawn && (self == .windowSelection || allowsContent)
        }
    }

    @MainActor func pictureEligibility(needsMembership: Bool, owner: DesktopPreviewOwner?, audit: PreviewPipelineAudit?) -> PreviewPipelineAudit.Reason {
        #if DEBUG
        let began = ProcessInfo.processInfo.systemUptime
        var step = "owner"
        var stepBegan = began
        var costs = [String: Double]()
        func finishStep(_ next: String) {
            let now = ProcessInfo.processInfo.systemUptime
            costs[step] = (now - stepBegan) * 1_000
            step = next; stepBegan = now
        }
        defer {
            let now = ProcessInfo.processInfo.systemUptime
            costs[step] = (now - stepBegan) * 1_000
            if now - began >= 0.05 {
                IndependentStageTrace.record("preview-physical-check-slow", ["pid": key.pid, "window": key.number,
                    "beganUptime": began, "durationMS": (now - began) * 1_000, "stepsMS": costs])
            }
        }
        #endif
        let observed = DesktopPreviewOwner.read(key, find: NSRunningApplication.init(processIdentifier:))
        let checked = DesktopPreviewOwner.resolve(observed, key: key, bound: owner)
        audit?.record(key, .owner, checked.evidence)
        guard checked.allowed else { return .ownerUnavailable }
        // The single original surface read below already verifies onscreen
        // presence for ordinary live pictures, alongside owner, sharing and
        // exact geometry. Re-enumerating every application's current windows
        // for each delivery/draw can block the UI actor for seconds. Initial
        // stream admission and window actions retain their public-list proof;
        // offstage captures retain their independent membership witness.
        #if DEBUG
        finishStep("surfaceMetadata")
        #endif
        return surfaceReason(visible: !needsMembership, matchFrame: true, for: .picture)
    }

    func sharedSurface(visible: Bool, matchFrame: Bool, for purpose: SurfacePurpose = .picture) -> Bool {
        surfaceReason(visible: visible, matchFrame: matchFrame, for: purpose) == .allowed
    }

    /// WindowServer can set alpha to zero or animate the bounds while switching
    /// desktops. Neither changes the owner's permission to show an existing frame.
    func lastFrameAccess() -> PreviewPipelineAudit.Reason {
        guard let row = WindowSurfaceRecord(number: key.number) else { return .metadataMissing }
        guard row.pid == key.pid, row.layer == 0 else { return .surfaceMismatch }
        return row.allowsSharing ? .allowed : .sharingDenied
    }

    private func surfaceReason(visible: Bool, matchFrame: Bool, for purpose: SurfacePurpose) -> PreviewPipelineAudit.Reason {
        guard let row = WindowSurfaceRecord(number: key.number) else { return .metadataMissing }
        guard row.pid == key.pid, row.layer == 0 else { return .surfaceMismatch }
        guard row.isDrawn else { return .notDrawn }
        guard purpose.accepts(drawn: true, allowsContent: row.allowsContent) else { return .sharingDenied }
        guard !visible || row.isOnscreen else { return .offscreen }
        guard !matchFrame || row.frame == frame else { return .frameChanged }
        return .allowed
    }

    func matches(_ rect: CGRect) -> Bool {
        frame == SurfaceRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    /// When the catalogue proves the logical window is larger than its transformed
    /// WindowServer presentation, do not publish that presentation as the full picture.
    func acceptsContentSize(_ size: CGSize) -> Bool {
        guard size.width.isFinite, size.height.isFinite, min(size.width, size.height) > 0 else { return false }
        let presentation = CGSize(width: frame.width, height: frame.height)
        guard let catalogSize, catalogSize != presentation else { return true }
        return size == catalogSize
    }
}

@MainActor @Observable final class DesktopWindowGallery {
    struct Capture {
        let image: CGImage
        let logicalSize: CGSize
    }
    struct Still {
        let target: DesktopWindowTarget
        let lifetime: UUID
        let capture: Capture
        let time: TimeInterval
        enum Use { case current, previous, recent, mapOnly }
        var use: Use = .current
        var signedOwner: DesktopPreviewOwner? = nil
        var original: StagePictureOriginal? = nil
        var departure: StageGroupDeparture.Stamp? = nil

        /// Only reuse a full-size original. The transformed presentation alone
        /// cannot establish either the actual window size or the current Space.
        func canRetainPrevious(_ candidate: DesktopWindowTarget, lifetime current: UUID?, now: TimeInterval) -> Bool {
            guard use != .mapOnly, lifetime == current, now >= time, now - time < 60, candidate.stageEnabled,
                  target.key == candidate.key, target.session == candidate.session,
                  target.topology == candidate.topology, target.display == candidate.display,
                  target.desktopUUID != nil, target.desktopUUID == candidate.desktopUUID,
                  target.overviewSpace != nil, target.overviewSpace == candidate.overviewSpace,
                  target.membership == candidate.membership, target.catalogSize == capture.logicalSize,
                  target.presentedSize == capture.logicalSize else { return false }
            // A moving presentation can temporarily prevent two independent size reads
            // from agreeing. Keep the original in RAM briefly without publishing it.
            guard let logicalSize = candidate.catalogSize else { return now - time < 3 }
            return logicalSize == capture.logicalSize
        }

        func canShowPrevious(_ candidate: DesktopWindowTarget, lifetime current: UUID?, now: TimeInterval) -> Bool {
            if use == .recent {
                return lifetime == current && target.samePicture(as: candidate) && now >= time && now - time < 60
            }
            return canRetainPrevious(candidate, lifetime: current, now: now) && candidate.catalogSize == capture.logicalSize &&
                (use == .previous || candidate.presentedSize != capture.logicalSize)
        }

        func matches(_ candidate: DesktopWindowTarget, lifetime current: UUID?, now: TimeInterval,
                     confirmedAt: TimeInterval? = nil, continuousStream: Bool = false) -> Bool {
            let confirmation = confirmedAt ?? time
            // ScreenCaptureKit delivers changes, not periodic heartbeats. A
            // still-current continuous stream keeps its last actual picture.
            // Callers must bind that original live stream and published epoch;
            // read gaps and detached/suspended caches retain the bounded path.
            return use == .current && current == lifetime && target.samePicture(as: candidate) &&
                confirmation >= time && now >= confirmation &&
                (continuousStream || now - confirmation < DesktopWindowGallery.currentFrameLifetime)
        }

        func canDisplayLastFrame(_ candidate: DesktopWindowTarget, appearance: UUID?, originalMatches: (UUID) -> Bool) -> Bool {
            guard let appearance, use == .current || use == .recent, target.sameCard(as: candidate) else { return false }
            return lifetime == appearance || originalMatches(appearance)
        }

        func matchesDeparture(_ member: StageGroupDeparture.Member, _ group: StageGroupDeparture,
                              now: TimeInterval, appearance: UUID?) -> Bool {
            departure == group.stamp(for:member) && group.members.contains(member) && lifetime == member.appearance &&
                (appearance == nil || appearance == lifetime) && now >= time &&
                target.key == member.key && target.session == group.session && target.topology == group.topology &&
                UUID(uuidString:target.display) == group.scope.display && target.desktopUUID == group.scope.nativeSpace &&
                target.overviewSpace == String(group.nativeID) && target.membership == .known(recordIDs:[String(group.nativeID)]) &&
                target.frame == member.before.frame
        }
    }
    /// A departure can precede the first compositor delivery. Keep its original
    /// capture identity, not a claim that pixels already exist. One stream attempt
    /// uses the same first-frame budget as an ordinary visible card.
    @MainActor final class PendingHeldPicture {
        let departure: StageGroupDeparture, member: StageGroupDeparture.Member, target: DesktopWindowTarget
        let current: () -> Bool, confirmsHidden: () -> Bool
        let requested: TimeInterval
        private(set) var stream: UUID?, started: TimeInterval?
        init(departure: StageGroupDeparture, member: StageGroupDeparture.Member, target: DesktopWindowTarget,
             current: @escaping () -> Bool, confirmsHidden: @escaping () -> Bool,
             requested: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            self.departure = departure; self.member = member; self.target = target
            self.current = current; self.confirmsHidden = confirmsHidden
            self.requested = requested
        }
        func bind(_ stream: UUID, started: TimeInterval) -> Bool {
            guard self.stream == nil else { return self.stream == stream }
            self.stream = stream; self.started = started
            return true
        }
        func canStart(at now: TimeInterval) -> Bool {
            stream == nil && current() && now >= requested && now - requested <= DesktopWindowGallery.firstFrameTimeout
        }
        func matches(_ candidate: DesktopWindowTarget, appearance: UUID?) -> Bool {
            current() && (appearance == nil || appearance == member.appearance) &&
                candidate.samePicture(as: target) && candidate.frame == member.before.frame &&
                candidate.key == member.key
        }
        func accepts(_ still: Still, stream: UUID, now: TimeInterval, currentSurface: Bool = false) -> Still? {
            guard self.stream == stream, let started, now >= started,
                  currentSurface || now - started <= DesktopWindowGallery.firstFrameTimeout,
                  still.lifetime == member.appearance, matches(still.target, appearance: still.lifetime),
                  still.time >= started, still.time <= now else { return nil }
            var saved = still; saved.departure = departure.stamp(for: member)
            return saved.matchesDeparture(member, departure, now: now, appearance: member.appearance) ? saved : nil
        }
    }
    nonisolated private static let currentFrameLifetime: TimeInterval = 12
    private static let firstFrameTimeout: TimeInterval = 5
    /// A live stream can deliver up to 60 frames per second. Its native pixel
    /// admission reads must not compete with a queued or running window action
    /// on MainActor. Keep the stream and last admitted pixels; the bounded stream
    /// buffer retains its newest delivery. This wait grants no pixel permission:
    /// every caller performs its complete native admission again afterward.
    static func awaitDispatchTurn(navigation: NativeSidebarNavigation = .shared,
                                  current: () -> Bool) async -> Bool {
        let waitingSince = navigation.isDispatching ? ProcessInfo.processInfo.systemUptime : nil
        if waitingSince != nil { IndependentStageTrace.record("preview-dispatch-yield-began") }
        defer {
            if let waitingSince {
                IndependentStageTrace.record("preview-dispatch-yield-ended", [
                    "durationMS": (ProcessInfo.processInfo.systemUptime - waitingSince) * 1_000,
                    "dispatching": navigation.isDispatching, "cancelled": Task.isCancelled])
            }
        }
        while navigation.isDispatching {
            guard !Task.isCancelled, current() else { return false }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return false }
        }
        return !Task.isCancelled && current()
    }

    @ObservationIgnored private var pendingHeld = [DesktopWindowKey: PendingHeldPicture]()
    @MainActor private final class Live {
        let identity = UUID()
        var target: DesktopWindowTarget
        let incarnation: UUID, run: UUID, stream: WindowFrameStream
        let captureTicket: StagePreviewCaptureGate.Ticket
        let captureStop: StagePreviewCaptureGate.CaptureStop
        let window: SCWindow
        let screen: SCDisplay?
        let needsMembership: Bool
        let owner: DesktopPreviewOwner?
        lazy var original = StagePictureOriginal(target.key, forCard: true)
        var task: Task<Void, Never>?
        let acquired = ProcessInfo.processInfo.systemUptime
        var sequence: UInt64 = 0
        weak var lastShown: CGImage?
        var publishedEpoch: UInt64?
        var confirmedAt: TimeInterval?
        var checkedRevision: UInt64?
        var cancelled = false
        init(_ target: DesktopWindowTarget, incarnation: UUID, run: UUID, stream: WindowFrameStream,
             captureTicket: StagePreviewCaptureGate.Ticket, needsMembership: Bool,
             app: NSRunningApplication, window: SCWindow, screen: SCDisplay?,
             stopped: @escaping (Bool) -> Void) {
            self.target = target; self.incarnation = incarnation; self.run = run; self.stream = stream
            self.captureTicket = captureTicket
            captureStop = .init(stop: { await stream.stop() }, finished: stopped)
            self.window = window; self.screen = screen
            self.needsMembership = needsMembership
            #if DEBUG
            let ownerBegan = ProcessInfo.processInfo.systemUptime
            #endif
            owner = stream.enrollment?.bind(target.key, app: app)
            #if DEBUG
            IndependentStageTrace.record("preview-stream-owner-bound", [
                "pid": target.key.pid, "window": target.key.number, "stream": identity.uuidString,
                "acquiredUptime": acquired, "ownerBound": owner != nil,
                "durationMS": (ProcessInfo.processInfo.systemUptime - ownerBegan) * 1_000])
            #endif
        }
        func cancel() {
            cancelled = true
            stream.finishOutput()
            task?.cancel()
            StagePreviewCaptureGate.shared.mark(captureTicket, .stopping)
            captureStop.request()
        }
        func firstFrameTimedOut(at now: TimeInterval) -> Bool {
            sequence == 0 && now - acquired > DesktopWindowGallery.firstFrameTimeout &&
                !stream.receivedFirstFrame(by: acquired + DesktopWindowGallery.firstFrameTimeout)
        }
    }
    @ObservationIgnored private var streams = [DesktopWindowKey: Live]()
    @ObservationIgnored private let captureGate = StagePreviewCaptureGate.shared
    @ObservationIgnored private(set) var awaitingReadRecovery = false
    @ObservationIgnored private(set) var readRecoveryUptime: TimeInterval?

    /// A failed overview read withdraws frame publication, not the identity of
    /// an already owned stream. Normal in-flight reads never enter this state.
    func beginReadGap() {
        guard !awaitingReadRecovery else { return }
        awaitingReadRecovery = true
        IndependentStageTrace.record("preview-read-gap-began")
        for events in changes.values { events.yield(()) }
    }

    func finishReadGap() {
        guard awaitingReadRecovery else { return }
        awaitingReadRecovery = false
        let resumed = ProcessInfo.processInfo.systemUptime
        readRecoveryUptime = resumed
        IndependentStageTrace.record("preview-read-gap-ended", ["resumedUptime": resumed])
        for events in changes.values { events.yield(()) }
    }

    /// This only retains an existing capture. Physical owner, permission,
    /// visibility and the original first-frame deadline are checked by its caller.
    func retainsStreamDuringReadGap(_ target: DesktopWindowTarget, appearance: UUID) -> Bool {
        awaitingReadRecovery && lifetime(target.key) == appearance && permitsWindow(target.key) &&
            cards[target.display]?[target.key] != nil
    }
    private struct SuspendedFrame {
        let target: DesktopWindowTarget, incarnation: UUID
        weak var image: CGImage?
        let confirmedAt: TimeInterval?
        let shown: Bool, needsMembership: Bool
    }
    @ObservationIgnored private var suspendedFrames = [DesktopWindowKey: SuspendedFrame]()
    @ObservationIgnored private(set) var deliveredFrameCount: UInt64 = 0
    // Includes asynchronously stopping streams until ScreenCaptureKit acknowledges teardown.
    var activeStreamCount: Int { streams.count }
    #if DEBUG
    private struct DesktopVisualFrameStamp {
        let stream: UUID
        let epoch: UInt64
        let sequence: UInt64
        let received: TimeInterval
        let published: TimeInterval
    }
    @ObservationIgnored private var desktopVisualFrames = [DesktopWindowKey: DesktopVisualFrameStamp]()
    @ObservationIgnored private var desktopVisualStreamFailures = [DesktopWindowKey: String]()

    /// A negative scheduling hint for the visual runner. A positive answer
    /// still needs the full WindowServer, AX, stream and stored-frame proofs.
    func hasPublishedDesktopFrame(for key: DesktopWindowKey) -> Bool {
        guard let live = streams[key], !live.cancelled, live.sequence > 0,
              live.publishedEpoch == live.stream.epoch, let stamp = desktopVisualFrames[key] else { return false }
        return stamp.stream == live.identity && stamp.epoch == live.publishedEpoch && stamp.sequence == live.sequence
    }

    /// Read-only evidence for the isolated desktop fixture. A previous/resize
    /// fallback never supplies this receipt; the original SCStream receive time
    /// must belong to the same currently accepted, stored frame and stream.
    func desktopVisualFrameReceipt(for target: DesktopWindowTarget) -> [String: Any]? {
        guard !awaitingReadRecovery, image(for: target, permitted: true) != nil,
              let live = streams[target.key], let stamp = desktopVisualFrames[target.key],
              let still = stills.peek(.current(target.key)),
              stamp.stream == live.identity, stamp.epoch == live.stream.epoch,
              stamp.sequence == live.sequence, stamp.published == still.time,
              live.target.samePicture(as: target), still.target.samePicture(as: target) else { return nil }
        return ["number": target.key.number, "pid": target.key.pid, "birth": target.key.birth,
                "sequence": stamp.sequence, "epoch": stamp.epoch,
                "receivedUptime": stamp.received, "publishedUptime": stamp.published,
                "pixelWidth": still.capture.image.width, "pixelHeight": still.capture.image.height,
                "logicalWidth": still.capture.logicalSize.width, "logicalHeight": still.capture.logicalSize.height,
                "source": "Current accepted SCStream frame; never previousImage"]
    }

    /// Failure diagnostics only. These values never admit pixels or refresh a
    /// frame's timestamp; they distinguish the production image lookup from the
    /// additional DEBUG provenance binding used by desktop acceptance.
    func desktopVisualFrameDiagnostic(for target: DesktopWindowTarget) -> [String: Any] {
        let now = ProcessInfo.processInfo.systemUptime
        let live = streams[target.key], still = stills.peek(.current(target.key)), stamp = desktopVisualFrames[target.key]
        let currentLifetime = lifetime(target.key)
        let mounted = cards[target.display]?[target.key]?.owners.count ?? 0
        let productionImage = image(for: target, permitted: true) != nil
        let eligibility = live.map { target.pictureEligibility(needsMembership: $0.needsMembership, owner: $0.owner, audit: nil).rawValue }
        let checks: [(String, Bool)] = [
            ("currentReadAvailable", !awaitingReadRecovery),
            ("permitted", permitsWindow(target.key)), ("mounted", mounted > 0), ("storedFramePresent", still != nil),
            ("liveStreamPresent", live != nil), ("liveStreamActive", live.map { !$0.cancelled && $0.sequence > 0 } == true),
            ("publishedEpochCurrent", live.map { $0.publishedEpoch == $0.stream.epoch } == true),
            ("storedFrameMatches", live.flatMap { stream in still.map {
                $0.matches(target, lifetime: currentLifetime, now: now, confirmedAt: stream.confirmedAt,
                    continuousStream: !awaitingReadRecovery && !stream.cancelled && stream.sequence > 0 &&
                        stream.publishedEpoch == stream.stream.epoch && stream.incarnation == currentLifetime)
            } } == true),
            ("sessionAvailable", WindowContentPreview.sessionAvailable()), ("screenPermission", WindowPermissionProbe.screen.allowed()),
            ("pictureEligibility", eligibility == PreviewPipelineAudit.Reason.allowed.rawValue),
            ("productionImageAvailable", productionImage), ("realFrameStampPresent", stamp != nil),
            ("stampStreamMatches", live.flatMap { stream in stamp.map { $0.stream == stream.identity } } == true),
            ("stampEpochMatches", live.flatMap { stream in stamp.map { $0.epoch == stream.stream.epoch } } == true),
            ("stampSequenceMatches", live.flatMap { stream in stamp.map { $0.sequence == stream.sequence } } == true),
            ("stampPublicationMatches", still.flatMap { stored in stamp.map { $0.published == stored.time } } == true),
            ("liveTargetMatches", live.map { $0.target.samePicture(as: target) } == true),
            ("storedTargetMatches", still.map { $0.target.samePicture(as: target) } == true)
        ]
        func frame(_ value: SurfaceRect) -> [String: Double] {
            ["x": value.x, "y": value.y, "width": value.width, "height": value.height]
        }
        var result: [String: Any] = ["observedUptime": now, "number": target.key.number,
            "pid": target.key.pid, "birth": target.key.birth, "targetFrame": frame(target.frame),
            "mountedOwners": mounted, "galleryRunActive": operations[target.display] != nil,
            "capturesInFlight": capturesInFlight, "captureRequests": captureRequests,
            "activeStreamCount": activeStreamCount, "deliveredFrameCount": deliveredFrameCount,
            "productionImageAvailable": productionImage, "checks": Dictionary(uniqueKeysWithValues: checks),
            "rejection": checks.first(where: { !$0.1 })?.0 ?? "none",
            "pictureEligibility": eligibility ?? "no-live-stream", "windowLifetime": currentLifetime?.uuidString ?? "absent"]
        if let failure = desktopVisualStreamFailures[target.key] { result["streamFailure"] = failure }
        if let live {
            result["stream"] = ["identity": live.identity.uuidString, "sequence": live.sequence,
                "epoch": live.stream.epoch, "publishedEpoch": live.publishedEpoch.map { $0 as Any } ?? NSNull(),
                "acquiredUptime": live.acquired, "confirmedUptime": live.confirmedAt.map { $0 as Any } ?? NSNull(),
                "cancelled": live.cancelled, "needsMembership": live.needsMembership,
                "nativeOutput": live.stream.desktopVisualState,
                "logicalWidth": live.stream.logicalSize.width, "logicalHeight": live.stream.logicalSize.height,
                "lifetimeMatches": live.incarnation == currentLifetime, "runMatches": live.run == operations[target.display],
                "targetFrame": frame(live.target.frame)] as [String: Any]
        }
        if let still {
            result["storedFrame"] = ["publishedUptime": still.time, "use": String(describing: still.use),
                "lifetimeMatches": still.lifetime == currentLifetime, "targetFrame": frame(still.target.frame),
                "logicalWidth": still.capture.logicalSize.width, "logicalHeight": still.capture.logicalSize.height,
                "pixelWidth": still.capture.image.width, "pixelHeight": still.capture.image.height] as [String: Any]
        }
        if let stamp {
            result["realFrameStamp"] = ["stream": stamp.stream.uuidString, "epoch": stamp.epoch,
                "sequence": stamp.sequence, "receivedUptime": stamp.received, "publishedUptime": stamp.published] as [String: Any]
        }
        return result
    }
    #endif

    func frameSequence(for target: DesktopWindowTarget) -> UInt64 {
        guard stills.peek(.current(target.key)) != nil, let live = streams[target.key], !live.cancelled, live.target.samePicture(as: target),
              live.incarnation == lifetime(target.key), live.publishedEpoch == live.stream.epoch else { return 0 }
        return live.sequence
    }

    func allowsSwitchPicture(_ target: DesktopWindowTarget) -> Bool {
        permitsWindow(target.key) && lifetime(target.key) != nil
    }

    func switchCaptureSource(_ target: DesktopWindowTarget, display: CGDirectDisplayID) -> (SCWindow, SCDisplay)? {
        guard let live = streams[target.key], !live.cancelled, live.target == target,
              live.incarnation == lifetime(target.key), let screen = live.screen, screen.displayID == display else { return nil }
        return (live.window, screen)
    }
    private struct MeasuredSize: Equatable {
        let target: DesktopWindowTarget
        let incarnation: UUID
        let size: CGSize
    }
    // Parent layout observes sizes only. Each card observes its own cached image.
    private var sizes = [DesktopWindowKey: MeasuredSize]()
    enum StillSlot: Hashable { case current(DesktopWindowKey), held(DesktopWindowKey), observed(DesktopWindowKey) }
    private let stills: PreviewPixelCache<StillSlot, Still>
    private(set) var observedGroups = [UUID:StageGroupDeparture]()
    private struct PictureInventory {
        let snapshot: DesktopSnapshot
        let lifetimes, appearances: [DesktopWindowKey: UUID]
    }
    @ObservationIgnored private var recentInventory = [String:PictureInventory]()
    @ObservationIgnored private var lastObservation = [String:TimeInterval]()
    @ObservationIgnored private(set) var captureRequests: UInt64 = 0
    @ObservationIgnored private(set) var capturesInFlight = 0
    var cacheCount: Int { stills.count }
    var activeCaptureLoops: Int { operations.count }
    var cacheBytes: Int { stills.bytes }
    private(set) var generation: UInt64 = 0
    // A per-display lease prevents cancelled or superseded captures from being published.
    @ObservationIgnored private var operations = [String: UUID]()
    @ObservationIgnored private var changes = [String: AsyncStream<Void>.Continuation]()
    private struct CardMounts {
        enum Exposure { case pending, visible, outside }
        var owners = [UUID: Exposure]()
        var viewport: Bool? {
            if owners.values.contains(.visible) { return true }
            if owners.isEmpty || owners.values.contains(.pending) { return nil }
            return false
        }
    }
    @ObservationIgnored private var cards = [String: [DesktopWindowKey: CardMounts]]()
    @ObservationIgnored private var lastService = [DesktopWindowKey: TimeInterval]()

    func setViewport(_ key: DesktopWindowKey, on display: String, owner: UUID, visible: Bool) {
        let exposure: CardMounts.Exposure = visible ? .visible : .outside
        guard var mounts = cards[display]?[key], let previous = mounts.owners[owner], previous != exposure else { return }
        let wasVisible = mounts.viewport
        mounts.owners[owner] = exposure
        cards[display]?[key] = mounts
        if mounts.viewport != wasVisible { changes[display]?.yield(()) }
    }
    func priority(_ target: DesktopWindowTarget) -> Int {
        if pendingHeld[target.key]?.matches(target, appearance: lifetime(target.key)) == true { return 2 }
        switch cards[target.display]?[target.key]?.viewport { case true: return 2; case false: return 0; case nil: return 1 }
    }

    @ObservationIgnored let audit: PreviewPipelineAudit?
    private let permitsWindow: (DesktopWindowKey) -> Bool
    private let lifetime: (DesktopWindowKey) -> UUID?
    private let pictureAppearance: (DesktopWindowKey) -> UUID?

    init(permitsWindow: @escaping (DesktopWindowKey) -> Bool, audit: PreviewPipelineAudit? = nil,
         cache: PreviewPixelCache<StillSlot, Still> = .init(),
         pictureAppearance: ((DesktopWindowKey) -> UUID?)? = nil, lifetime: @escaping (DesktopWindowKey) -> UUID?) {
        self.stills = cache
        self.permitsWindow = permitsWindow
        self.lifetime = lifetime
        self.pictureAppearance = pictureAppearance ?? lifetime
        self.audit = audit
        captureGate.observeResume(owner: self) { gallery in
            gallery.suspendedFrames.removeAll()
            // Existing display-loop tokens alone can resume. A hidden/cleared
            // or replaced owner is never recreated by the end of a Stage job.
            for (display, events) in gallery.changes where gallery.operations[display] != nil { events.yield(()) }
        }
        if let audit {
            stills.onRemoval = { [weak self] slot in
                guard case let .current(key) = slot else { return }
                let live = self?.streams[key]
                audit.record(key, .cache, .removed, epoch: live?.stream.epoch, sequence: live?.sequence)
            }
        }
    }

    func suspendStageCaptures() -> NativeSidebarNavigation.StageCaptureSuspension {
        for (key, live) in streams where !live.cancelled && live.sequence > 0 && live.publishedEpoch == live.stream.epoch {
            guard let still = stills.peek(.current(key)), still.use == .current,
                  still.lifetime == live.incarnation, still.target.samePicture(as: live.target) else { continue }
            // Only provenance is retained; no SCStream, SCWindow or frame buffer
            // outlives teardown through this record. The existing cache owns pixels.
            suspendedFrames[key] = .init(target: live.target, incarnation: live.incarnation,
                image: still.capture.image, confirmedAt: live.confirmedAt,
                shown: live.lastShown === still.capture.image, needsMembership: live.needsMembership)
        }
        return captureGate.suspend()
    }

    func recordCardSource(_ key: DesktopWindowKey, _ reason: PreviewPipelineAudit.Reason) {
        guard let audit else { return }
        let live = streams[key]
        audit.record(key, .card, reason, epoch: live?.stream.epoch, sequence: live?.sequence)
    }

    // A mount on another card or display must not make SwiftUI requery this card's pixels.
    private subscript(mounted key: DesktopWindowKey, on display: String) -> Bool {
        access(keyPath: \Self.[mounted: key, on: display])
        return cards[display]?[key] != nil
    }

    func setCard(_ key: DesktopWindowKey, on display: String, owner: UUID, visible onScreen: Bool) {
        var mounts = cards[display]?[key] ?? CardMounts()
        let alreadyRegistered = mounts.owners[owner] != nil
        guard alreadyRegistered != onScreen else { return }
        let wasMounted = !mounts.owners.isEmpty, previousViewport = mounts.viewport
        if onScreen { mounts.owners[owner] = .pending }
        else { mounts.owners.removeValue(forKey: owner) }
        let isMounted = !mounts.owners.isEmpty
        if isMounted == wasMounted {
            // During a transition each mounted view owns only its own viewport report.
            cards[display]?[key] = mounts
            if mounts.viewport != previousViewport { changes[display]?.yield(()) }
            return
        }
        withMutation(keyPath: \Self.[mounted: key, on: display]) {
            if isMounted {
                cards[display, default: [:]][key] = mounts
            } else {
                cards[display]?[key] = nil
                if cards[display]?.isEmpty == true { cards[display] = nil }
            }
        }
        if !isMounted { lastService.removeValue(forKey: key) }
        audit?.record(key, .lifecycle, isMounted ? .mounted : .unmounted)
        changes[display]?.yield(())
    }

    func clear(display: String? = nil, keepingCardFrames: Bool = false) {
        suspendedFrames = suspendedFrames.filter { display != nil && $0.value.target.display != display }
        pendingHeld = pendingHeld.filter { display != nil && $0.value.target.display != display }
        for live in streams.values where display == nil || display == live.target.display {
            audit?.record(live.target.key, .lifecycle, .cleared, epoch: live.stream.epoch, sequence: live.sequence)
            live.cancel()
        }
        if let display {
            recentInventory[display] = nil; lastObservation[display] = nil
            operations.removeValue(forKey: display)
            changes.removeValue(forKey: display)?.finish()
            if !keepingCardFrames {
                observedGroups = observedGroups.filter { $0.value.scope.display.uuidString.caseInsensitiveCompare(display) != .orderedSame }
                stills.remove { _, still in still.target.display == display }
                sizes = sizes.filter { $0.value.target.display != display }
            }
        } else {
            observedGroups.removeAll(); recentInventory.removeAll(); lastObservation.removeAll()
            generation &+= 1
            operations.removeAll(); stills.removeAll(); sizes.removeAll(); lastService.removeAll()
            for events in changes.values { events.finish() }
            changes.removeAll()
        }
    }

    func image(for target: DesktopWindowTarget, permitted: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> CGImage? {
        func rejected(_ reason: PreviewPipelineAudit.Reason) -> CGImage? {
            if let audit {
                let live = streams[target.key]
                audit.record(target.key, .lookup, reason, epoch: live?.stream.epoch, sequence: live?.sequence)
            }
            return nil
        }
        guard permitted, permitsWindow(target.key) else { return rejected(.notPermitted) }
        guard self[mounted: target.key, on: target.display] else { return rejected(.notVisible) }
        guard let still = stills.peek(.current(target.key)) else { return rejected(.noFrame) }
        if NativeSidebarNavigation.shared.isDispatching {
            guard WindowContentPreview.sessionAvailable(), WindowPermissionProbe.screen.allowed() else { return nil }
            let appearance = lifetime(target.key)
            return Self.shownCardPixels(target, still: still, appearance: appearance,
                shown: previouslyShownPixels(for: target, appearance: appearance))
        }
        guard let live = streams[target.key], !live.cancelled, live.sequence > 0 else { return rejected(.streamInactive) }
        guard live.publishedEpoch == live.stream.epoch else { return rejected(.streamEpochChanged) }
        guard still.matches(target, lifetime: lifetime(target.key), now: now, confirmedAt: live.confirmedAt,
            continuousStream: !awaitingReadRecovery && live.incarnation == lifetime(target.key)) else { return rejected(.stillMismatch) }
        guard WindowContentPreview.sessionAvailable() else { return rejected(.sessionUnavailable) }
        guard WindowPermissionProbe.screen.allowed() else { return rejected(.screenDenied) }
        let check = target.pictureEligibility(needsMembership: live.needsMembership, owner: live.owner, audit: audit)
        guard check == .allowed else { return rejected(check) }
        audit?.record(target.key, .lookup, .allowed, epoch: live.stream.epoch, sequence: live.sequence)
        live.lastShown = still.capture.image
        stills.touch(.current(target.key))
        return still.capture.image
    }

    /// Read-only presentation, including the very first draw of a returning card.
    /// This never starts capture, publishes a live sequence or grants a click.
    func previousImage(for target: DesktopWindowTarget, permitted: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> CGImage? {
        let key = target.key
        guard stills.peek(.current(key)) != nil else { return nil }
        guard permitted, permitsWindow(key),
              WindowContentPreview.sessionAvailable(), WindowPermissionProbe.screen.allowed() else { return nil }
        let navigating = NativeSidebarNavigation.shared.isDispatching
        guard !navigating || self[mounted: key, on: target.display] else { return nil }
        let appearance = pictureAppearance(key)
        return Self.lastCardPixels(target, in: stills, appearance: appearance, now: now,
            navigating: navigating, shown: navigating ? previouslyShownPixels(for: target, appearance: appearance) : nil,
            allows: { still in
            let owner = DesktopPreviewOwner.read(key, find: NSRunningApplication.init(processIdentifier:))
            let checked = DesktopPreviewOwner.resolve(owner, key: key, bound: still.signedOwner)
            let access = target.lastFrameAccess()
            if checked.evidence == .ownerChanged || access == .surfaceMismatch || access == .sharingDenied {
                discardRevokedPictures(key)
            }
            return checked.allowed && access == .allowed
        }, originalMatches: { still, appearance in
            still.original?.matches(key, appearance: appearance) { still.signedOwner?.stillSigned(as: key) == true } == true
        })
    }

    /// Keep only a bitmap that this exact card already displayed. The existing
    /// weak references carry no new pixels or permission and never rebind a new
    /// appearance while the window action owns the main actor.
    private func previouslyShownPixels(for target: DesktopWindowTarget, appearance: UUID?) -> CGImage? {
        guard let appearance else { return nil }
        if let live = streams[target.key], live.incarnation == appearance,
           live.target.sameCard(as: target), let shown = live.lastShown { return shown }
        if let suspended = suspendedFrames[target.key], suspended.shown,
           suspended.incarnation == appearance, suspended.target.sameCard(as: target) { return suspended.image }
        return nil
    }

    static func shownCardPixels(_ target: DesktopWindowTarget, still: Still, appearance: UUID?, shown: CGImage?) -> CGImage? {
        guard let appearance, still.lifetime == appearance, still.use != .mapOnly,
              still.target.sameCard(as: target), shown === still.capture.image else { return nil }
        return still.capture.image
    }

    static func lastCardPixels(_ target: DesktopWindowTarget, in cache: PreviewPixelCache<StillSlot, Still>,
                               appearance: UUID?, now: TimeInterval, navigating: Bool = false, shown: CGImage? = nil,
                               allows: (Still) -> Bool,
                               originalMatches: (Still, UUID) -> Bool) -> CGImage? {
        let slot = StillSlot.current(target.key)
        guard let still = cache.peek(slot) else { return nil }
        if navigating { return shownCardPixels(target, still: still, appearance: appearance, shown: shown) }
        let last = still.canDisplayLastFrame(target, appearance: appearance) { newAppearance in
            originalMatches(still, newAppearance)
        }
        guard last || still.canShowPrevious(target, lifetime: appearance, now: now), allows(still) else { return nil }
        cache.touch(slot)
        return still.capture.image
    }

    /// A native Stage thumbnail can replace the full-size CG surface while its document
    /// stays on the same desktop. Only read the original frame already in this gallery.
    func nativeStageHistory(_ key: DesktopWindowKey, display: String, snapshot: DesktopSnapshot,
                            permitted: Bool, nativeStripMember: Bool) -> CGImage? {
        guard permitted, permitsWindow(key), WindowContentPreview.sessionAvailable(),
              WindowPermissionProbe.screen.allowed() else { return nil }
        return Self.nativeStagePixels(key, display: display, snapshot: snapshot, cache: stills,
                                      appearance: pictureAppearance(key), nativeStripMember: nativeStripMember) { still, record, uuid in
            let access = still.target.lastFrameAccess()
            if access == .surfaceMismatch || access == .sharingDenied { discardRevokedPictures(key) }
            return access == .allowed && still.signedOwner?.stillSigned(as: key) == true &&
                OrdinaryDesktopMembership.contains(key.number, display: display, record: record, uuid: uuid) &&
                still.original?.matches(key) == true
        }
    }

    static func nativeStagePixels(_ key: DesktopWindowKey, display: String, snapshot: DesktopSnapshot,
                                 cache: PreviewPixelCache<StillSlot, Still>, appearance: UUID?, nativeStripMember: Bool,
                                 confirms: (Still, String, UUID) -> Bool) -> CGImage? {
        let slot = StillSlot.current(key)
        guard let appearance, let still = cache.peek(slot), still.use != .mapOnly,
              still.lifetime == appearance, still.target.stageEnabled, still.target.key == key,
              snapshot.native?.stageManagerEnabled == true, snapshot.native?.catalogComplete == true,
              snapshot.native?.windowLimitReached == false, snapshot.topologyConsistent,
              snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime),
              snapshot.sessionID == still.target.session, snapshot.topologyFingerprint == still.target.topology,
              display == still.target.display, still.target.matchesScreen(snapshot.displays.first { $0.id == display }),
              let uuid = still.target.desktopUUID, let record = still.target.current,
              still.target.membership == .known(recordIDs: [record]) else { return nil }
        let current = snapshot.scopes.filter { $0.displayID == display }.flatMap(\.records).filter(\.isCurrent)
        let rows = snapshot.windows.filter { $0.metadata?.number == key.number }
        guard current.count == 1, current[0].id == record, current[0].ordinaryUUID == uuid,
              rows.count == 1, let row = rows.first, DesktopWindowKey(row) == key, row.displayID == display,
              row.membership == .known(recordIDs: [record]), let metadata = row.metadata, metadata.fullScreen != true,
              nativeStripMember || metadata.minimized == false, metadata.overviewOrdinaryRole == true || row.canWitnessCurrentSpace,
              row.confidence != .synthetic, confirms(still, record, uuid) else { return nil }
        cache.touch(slot)
        return still.capture.image
    }

    private func discardRevokedPictures(_ key: DesktopWindowKey) {
        pendingHeld.removeValue(forKey: key)
        // SwiftUI may be drawing the card. Withdraw these exact images without erasing
        // a newer authorized frame that arrives before the end of the view update.
        let revoked = [StillSlot.current(key), .observed(key), .held(key)].compactMap { slot in
            stills.peek(slot).map { (slot, $0.capture.image) }
        }
        guard !revoked.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            for (slot, pixels) in revoked where stills.peek(slot)?.capture.image === pixels { stills.remove(slot) }
        }
    }

    /// Revalidate only an image already in the cache. A completed asynchronous capture
    /// with a changed target must never supply pixels for this fallback.
    private func keepPreviousIfEligible(for key: DesktopWindowKey, as target: DesktopWindowTarget?) {
        guard let target, permitsWindow(key), cards[target.display]?[key] != nil,
              streams[key].map({ $0.publishedEpoch == $0.stream.epoch }) != false, var still = stills.peek(.current(key)),
              still.canRetainPrevious(target, lifetime: lifetime(key), now: ProcessInfo.processInfo.systemUptime),
              target.liveOwner() != nil, target.sharedSurface(visible: false, matchFrame: false),
              let cost = PreviewPixelBudget.charge(still.capture.image) else {
            return
        }
        if still.use != .previous {
            audit?.record(key, .cache, .previous)
            still.use = .previous
            stills.store(still, for: .current(key), cost: cost)
        }
    }

    /// Pixel dimensions are downsampled. Keep the independent window filter's point
    /// dimensions with the same identity, lifetime and membership as its captured image.
    func capturedSizes(for windows: [WindowObservation], in snapshot: DesktopSnapshot, permitted: Bool) -> [UInt32: CGSize] {
        guard permitted else { return [:] }
        var result = [UInt32: CGSize]()
        for window in windows {
            guard let target = DesktopWindowTarget.preview(window, in: snapshot), permitsWindow(target.key),
                  let known = sizes[target.key], stills.contains(.current(target.key)), known.incarnation == lifetime(target.key),
                  known.target.samePicture(as: target) else { continue }
            result[target.key.number] = known.size
        }
        return result
    }

    /// The caller resolves this exact key from fresh membership in the requested map row.
    /// Never reuse an unscoped foreground capture or start a capture on a background desktop.
    func imageForMap(key: DesktopWindowKey, display: String, space: String, session: UUID,
                     topology: String, permitted: Bool) -> CGImage? {
        guard permitted, permitsWindow(key), WindowContentPreview.sessionAvailable(),
              WindowPermissionProbe.screen.allowed(), let still = stills.peek(.current(key)), still.use != .previous, still.lifetime == lifetime(key),
              still.target.session == session, still.target.topology == topology, still.target.display == display,
              still.target.overviewSpace == space, ProcessInfo.processInfo.systemUptime - still.time < 60,
              still.target.liveOwner() != nil, still.target.sharedSurface(visible: false, matchFrame: false)
        else { return nil }
        stills.touch(.current(key))
        return still.capture.image
    }

    /// An independent departure may retain a delivered frame before SwiftUI draws
    /// it, or let the existing capture loop finish one first-frame attempt. An
    /// observed (unmanaged) group still requires the previously displayed picture.
    @discardableResult func remember(_ departure: StageGroupDeparture, in snapshot: DesktopSnapshot, observed: Bool = false,
        current: ((StageGroupDeparture.Member) -> Bool)? = nil,
        confirmsHidden: ((StageGroupDeparture.Member) -> Bool)? = nil) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        guard departure.matches(snapshot), snapshot.nativeIsFresh(now:.now,uptime:now),
              WindowContentPreview.sessionAvailable(), WindowPermissionProbe.screen.allowed() else { return false }
        var saved = false
        for member in departure.members {
            let key = member.key
            let slot = observed ? StillSlot.observed(key) : .held(key)
            let previous = stills.peek(slot)
            guard permitsWindow(key), lifetime(key) == member.appearance, let row = snapshot.windows.first(where: { DesktopWindowKey($0) == key }),
                  let target = DesktopWindowTarget.preview(row, in:snapshot), target.publiclyVisible, target.frame == member.before.frame else { continue }
            if !observed, let current, let confirmsHidden {
                let pending = PendingHeldPicture(departure: departure, member: member, target: target,
                    current: { current(member) }, confirmsHidden: { confirmsHidden(member) })
                if let live = streams[key], !live.cancelled, live.incarnation == member.appearance,
                   pending.matches(live.target, appearance: live.incarnation) {
                    _ = pending.bind(live.identity, started: live.acquired)
                }
                pendingHeld[key] = pending
                changes[target.display]?.yield(())
            }
            let live = streams[key].flatMap { !$0.cancelled && $0.sequence > 0 && $0.publishedEpoch == $0.stream.epoch ? $0 : nil }
            let suspended = captureGate.suspended ? suspendedFrames[key] : nil
            // With the same departure and the same stored publication there is
            // nothing to write. This does not return an image or refresh a time.
            // observedImage still rechecks the signed AX receiver on every use.
            if observed, observedGroups[departure.group] == departure, let previous, previous.original != nil,
               previous.departure == departure.stamp(for: member),
               let displayed = stills.peek(.current(key)), displayed.use == .current,
               previous.lifetime == displayed.lifetime, displayed.lifetime == member.appearance,
               previous.time == displayed.time, previous.capture.image === displayed.capture.image,
               previous.target.samePicture(as: target), displayed.target.samePicture(as: target) { continue }
            guard var still = stills.peek(.current(key)),
                  live != nil || (suspended?.incarnation == member.appearance && suspended?.target.samePicture(as: target) == true &&
                    suspended?.image === still.capture.image),
                  still.matches(target,lifetime:member.appearance,now:now,confirmedAt:live?.confirmedAt ?? suspended?.confirmedAt,
                    continuousStream: live?.incarnation == member.appearance && !awaitingReadRecovery),
                  !observed || ((live.map { $0.lastShown === still.capture.image } ?? suspended?.shown) == true && cards[target.display]?[key]?.viewport == true),
                  still.signedOwner?.stillSigned(as:key) == true,
                  target.pictureEligibility(needsMembership:live?.needsMembership ?? suspended?.needsMembership ?? true,
                      owner:live?.owner ?? still.signedOwner,audit:audit) == .allowed,
                  let cost = PreviewPixelBudget.charge(still.capture.image) else { continue }
            if observed {
                if previous?.departure == departure.stamp(for:member), let original = previous?.original {
                    guard original.matches(key) else { stills.remove(slot); continue }
                    still.original = original
                } else {
                    guard let original = StagePictureOriginal(key) else { continue }
                    still.original = original
                }
            }
            still.departure = departure.stamp(for:member)
            stills.store(still, for:slot,cost:cost)
            saved = saved || stills.contains(slot)
            if !observed, stills.peek(slot)?.departure == departure.stamp(for: member) { pendingHeld[key] = nil }
        }
        return saved || (!observed && departure.members.contains { pendingHeld[$0.key]?.departure == departure })
    }

    func clearHeldPictures() {
        pendingHeld.removeAll()
        stills.remove { slot, _ in if case .held = slot { return true }; return false }
    }

    func cancelPendingPicture(_ window: NativeSpaceWindow, lifetime original: UUID) {
        let key = DesktopWindowKey(pid: window.pid, birth: window.birth, number: window.number)
        guard pendingHeld[key]?.member.before.lifetime == original else { return }
        pendingHeld.removeValue(forKey: key)
    }

    func retains(_ departure: StageGroupDeparture) -> Bool {
        departure.members.contains { stills.peek(.held($0.key))?.departure == departure.stamp(for:$0) ||
            (pendingHeld[$0.key]?.departure == departure && pendingHeld[$0.key]?.current() == true) }
    }

    func heldImage(_ member: StageGroupDeparture.Member, departure: StageGroupDeparture,
                   snapshot: DesktopSnapshot, permitted: Bool, confirmOwner: () -> Bool) -> CGImage? {
        retainedImage(member, departure: departure, snapshot: snapshot, permitted: permitted,
            appearance: lifetime(member.key), confirmOriginal: confirmOwner)
    }

    /// The owner links the visible original to its saved departure. Keep the
    /// stored appearance on those historical pixels; never relabel a live frame.
    func returnedImage(_ member: StageGroupDeparture.Member, departure: StageGroupDeparture,
                       snapshot: DesktopSnapshot, permitted: Bool, confirmOriginal: () -> Bool) -> CGImage? {
        retainedImage(member, departure: departure, snapshot: snapshot, permitted: permitted,
            appearance: member.appearance, confirmOriginal: confirmOriginal)
    }

    private func retainedImage(_ member: StageGroupDeparture.Member, departure: StageGroupDeparture,
                               snapshot: DesktopSnapshot, permitted: Bool, appearance: UUID?,
                               confirmOriginal: () -> Bool) -> CGImage? {
        let key = member.key, now = ProcessInfo.processInfo.systemUptime
        guard permitted, permitsWindow(key), snapshot.nativeIsFresh(now:.now,uptime:now),
              WindowContentPreview.sessionAvailable(), WindowPermissionProbe.screen.allowed() else { return nil }
        return Self.heldPixels(member, departure:departure, snapshot:snapshot, cache:stills, appearance:appearance, now:now) { still in
            guard confirmOriginal(), still.signedOwner?.stillSigned(as:key) == true else { return false }
            let access = still.target.lastFrameAccess()
            if access == .surfaceMismatch || access == .sharingDenied { discardRevokedPictures(key) }
            return access == .allowed
        }
    }

    static func heldPixels(_ member: StageGroupDeparture.Member, departure: StageGroupDeparture, snapshot: DesktopSnapshot,
                           cache: PreviewPixelCache<StillSlot, Still>, appearance: UUID?, now: TimeInterval, observed: Bool = false,
                           allows: (Still) -> Bool) -> CGImage? {
        let slot = observed ? StillSlot.observed(member.key) : .held(member.key)
        guard departure.matches(snapshot), let still = cache.peek(slot),
              still.matchesDeparture(member,departure,now:now,appearance:appearance), allows(still) else { return nil }
        cache.touch(slot)
        return still.capture.image
    }

    func observedImage(_ key: DesktopWindowKey, group id: UUID, snapshot:DesktopSnapshot, permitted:Bool) -> CGImage? {
        let now = ProcessInfo.processInfo.systemUptime
        guard permitted, permitsWindow(key), let group = observedGroups[id], let member = group.members.first(where:{ $0.key == key }),
              snapshot.nativeIsFresh(now:.now,uptime:now), snapshot.native?.catalogComplete == true,
              WindowContentPreview.sessionAvailable(), WindowPermissionProbe.screen.allowed() else { return nil }
        guard group.matches(snapshot), let saved = stills.peek(.observed(key)), saved.departure == group.stamp(for:member) else { return nil }
        let appearance = observedAppearance(for: member, in: saved)
        guard group.containsOriginal(member,in:snapshot,appearance:appearance) else { return nil }
        return Self.heldPixels(member,departure:group,snapshot:snapshot,cache:stills,appearance:appearance,now:now,observed:true) { still in
            let access = still.target.lastFrameAccess()
            if access == .surfaceMismatch || access == .sharingDenied { discardRevokedPictures(key) }
            return access == .allowed && still.signedOwner?.stillSigned(as:key) == true && still.original?.matches(key) == true
        }
    }

    // The roster gives a returning window a new appearance. Only the retained AX
    // object and the same signed process can link it to this historical picture.
    private func observedAppearance(for member: StageGroupDeparture.Member, in still: Still) -> UUID? {
        let current = lifetime(member.key)
        guard let current, current != member.appearance,
              still.original?.matches(member.key, appearance: current, ownerUnchanged: {
                  still.signedOwner?.stillSigned(as:member.key) == true
              }) == true else { return current }
        return member.appearance
    }

    private func observePictures(on display: String, snapshot: DesktopSnapshot?, now: TimeInterval,
                                 groups: (DesktopSnapshot) -> ObservedPictureGroups?) {
        let existing = observedGroups.filter { $0.value.scope.display.uuidString.caseInsensitiveCompare(display) == .orderedSame }
        guard !existing.isEmpty || streams.values.contains(where: {
            $0.target.display == display && !$0.cancelled && $0.lastShown != nil && cards[display]?[$0.target.key]?.viewport == true
        }) else {
            recentInventory[display] = nil
            return
        }
        let old = recentInventory[display]
        if let snapshot, let old, old.snapshot.sessionID == snapshot.sessionID, old.snapshot.revision == snapshot.revision,
           snapshot.nativeIsFresh(now:.now,uptime:now) { return }
        guard let snapshot, snapshot.nativeIsFresh(now:.now,uptime:now), snapshot.native?.catalogComplete == true,
              snapshot.topologyConsistent, let directory = groups(snapshot) else {
            recentInventory[display] = nil
            return
        }
        var currentAppearances = [DesktopWindowKey: UUID]()
        for key in directory.lifetimes.keys { currentAppearances[key] = lifetime(key) }
        recentInventory[display] = .init(snapshot:snapshot,lifetimes:directory.lifetimes,appearances:currentAppearances)
        for (id, group) in existing {
            if group.scope != directory.scope {
                if !group.members.contains(where: { stills.peek(.observed($0.key))?.departure == group.stamp(for:$0) }) {
                    observedGroups[id] = nil
                }
                continue
            }
            let entry = directory.groups.first { $0.id == id }
            let current = entry.map { $0.needsReorganization != true &&
                Set($0.members.map(\.id)) == Set(group.members.map(\.id)) } == true
            var remaining = false
            for member in group.members {
                let slot = StillSlot.observed(member.key)
                guard let still = stills.peek(slot), still.departure == group.stamp(for:member) else { continue }
                // A returning original may not answer AX during this inventory.
                // Retain on matching membership. Drawing still requires the original AX object.
                if current, group.containsOriginal(member,in:snapshot,appearance:nil),
                   now >= still.time { remaining = true }
                else { stills.remove(slot) }
            }
            if !remaining { observedGroups[id] = nil }
        }
        // Optional history enrollment performs AX and signature reads for every
        // displayed original. Keep pruning above, but let actual first frames and
        // newly mounted cards use the UI actor before collecting that history.
        guard !streams.values.contains(where: { live in
            live.target.display == display && !live.cancelled && live.sequence == 0
        }) else { return }
        guard let old, old.snapshot.revision < snapshot.revision, old.snapshot.nativeIsFresh(now:.now,uptime:now),
              now - (lastObservation[display] ?? -.infinity) >= 1 else { return }
        lastObservation[display] = now
        for group in directory.groups where directory.visible.contains(group.id) {
            guard let next = StageGroupDeparture.observed(group,scope:directory.scope,area:directory.area,
                opening:old.snapshot,closing:snapshot,earlierLifetimes:old.lifetimes,lifetimes:directory.lifetimes,
                earlierAppearances:old.appearances,appearances:currentAppearances) else { continue }
            let prior = observedGroups[group.id]
            let held = prior.flatMap { $0.sameLayout(as:next) ? $0 : nil } ?? next
            let saved = remember(held,in:snapshot,observed:true)
            if saved, prior != held { observedGroups[group.id] = held }
        }
    }

    /// A visible surface has an independent public identity check. Keep these batches
    /// separate so an unavailable Space inventory cannot stall foreground thumbnails.
    static func captureBatches(_ targets: [DesktopWindowTarget], membership: Set<DesktopWindowKey>) -> [[DesktopWindowTarget]] {
        let ordered = [targets.filter { !membership.contains($0.key) }, targets.filter { membership.contains($0.key) }]
        return ordered.flatMap { group in
            stride(from: 0, to: group.count, by: 4).map { start in Array(group[start..<min(start + 4, group.count)]) }
        }
    }

    static func shouldYieldStream(serving: Int, waiting: Int, servingSince: TimeInterval, delivered: Bool,
                                  lastServedWaiting: TimeInterval?, now: TimeInterval) -> Bool {
        if serving != waiting { return serving < waiting }
        let minimum = delivered ? (lastServedWaiting == nil ? 0.35 : 2.0) : 3.0
        return now - servingSince >= minimum && (lastServedWaiting ?? -.infinity) < servingSince
    }

    private func pendingPicture(_ target: DesktopWindowTarget, snapshot: DesktopSnapshot?) -> PendingHeldPicture? {
        guard let pending = pendingHeld[target.key], pending.matches(target, appearance: lifetime(target.key)),
              let snapshot, pending.departure.matches(snapshot) else { return nil }
        return pending
    }

    private func pendingPicture(_ live: Live, snapshot: DesktopSnapshot?, bounded: Bool = true) -> PendingHeldPicture? {
        guard let pending = pendingPicture(live.target, snapshot: snapshot), pending.stream == live.identity,
              pending.member.appearance == live.incarnation, let started = pending.started,
              !bounded || ProcessInfo.processInfo.systemUptime - started <= Self.firstFrameTimeout else { return nil }
        return pending
    }

    private func canAwaitFirstHeldFrame(_ live: Live, snapshot: DesktopSnapshot?, allowed: () -> Bool) -> Bool {
        !live.cancelled && !Task.isCancelled && streams[live.target.key] === live &&
            operations[live.target.display] == live.run && allowed() && permitsWindow(live.target.key) &&
            WindowContentPreview.sessionAvailable() && WindowPermissionProbe.screen.allowed() &&
            pendingPicture(live, snapshot: snapshot) != nil && live.owner?.stillSigned(as: live.target.key) == true &&
            live.target.lastFrameAccess() == .allowed
    }

    /// The timer reconciles the roster and retries unavailable windows. The compositor drives picture updates.
    func run(on display: String, snapshot: @escaping () -> DesktopSnapshot?, allowed: @escaping () -> Bool,
             recheck: (() async -> DesktopSnapshot?)? = nil, groups: ((DesktopSnapshot) -> ObservedPictureGroups?)? = nil) async {
        let token = UUID(), (stream, events) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        changes[display]?.finish()
        operations[display] = token
        changes[display] = events
        let timer = Task {
            while !Task.isCancelled {
                events.yield(())
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
        defer {
            timer.cancel()
            if operations[display] == token {
                clear(display: display, keepingCardFrames: allowed() && WindowContentPreview.sessionAvailable() && WindowPermissionProbe.screen.allowed())
            }
        }
        var retry = [DesktopWindowKey: TimeInterval]()
        func permitted() -> Bool {
            !Task.isCancelled && operations[display] == token && allowed() &&
                WindowContentPreview.sessionAvailable() && WindowPermissionProbe.screen.allowed()
        }
        func currentRun() -> Bool {
            !Task.isCancelled && operations[display] == token && allowed()
        }
        for await _ in stream {
            guard await Self.awaitDispatchTurn(current: currentRun) else { return }
            guard permitted() else { return }
            guard captureGate.permitsCapture else { continue }
            if awaitingReadRecovery {
                for live in streams.values where live.target.display == display && !live.cancelled {
                    guard canRetainDuringReadGap(live, allowed: allowed),
                          live.target.pictureEligibility(needsMembership: live.needsMembership,
                            owner: live.owner, audit: audit) == .allowed else {
                        live.cancel()
                        retry.removeValue(forKey: live.target.key)
                        continue
                    }
                }
                // Unknown inventory is not an observed empty desktop. No new
                // capture can be constructed until a fresh roster is published.
                continue
            }
            let sample = snapshot()
            var targets = sample.map { sample in
                sample.activeSpaceWindows(on: display, now: .now, uptime: ProcessInfo.processInfo.systemUptime)
                    .compactMap { DesktopWindowTarget.preview($0, in: sample) }
                    .filter { permitsWindow($0.key) && cards[display]?[$0.key] != nil }
            } ?? []
            for (key, pending) in pendingHeld where pending.target.display == display {
                guard pending.current(), lifetime(key) == nil || lifetime(key) == pending.member.appearance,
                      sample.map(pending.departure.matches) != false, permitsWindow(key) else {
                    pendingHeld.removeValue(forKey: key); continue
                }
                // A bound stream is never replaced while its window is hidden.
                // Timeout, stop or blank output cannot create an endless retry loop.
                let live = streams[key]
                let unattempted = pending.canStart(at: ProcessInfo.processInfo.systemUptime)
                let continuing = live.map { !$0.cancelled && pending.stream == $0.identity &&
                    ProcessInfo.processInfo.systemUptime - $0.acquired <= Self.firstFrameTimeout } == true
                if (unattempted || continuing), !targets.contains(where: { $0.key == key }) { targets.append(pending.target) }
            }
            let active = Dictionary(grouping: targets, by: \.key).compactMapValues { $0.count == 1 ? $0.first : nil }
            for (key, live) in streams where live.target.display == display && !live.cancelled {
                let appearance = lifetime(key) ?? pendingHeld[key]?.member.appearance
                guard live.run == token, live.incarnation == appearance, let target = active[key],
                      live.target.samePicture(as: target), live.target.publiclyVisible == target.publiclyVisible else {
                    audit?.record(key, .lifecycle, .targetChanged, epoch: live.stream.epoch, sequence: live.sequence)
                    #if DEBUG
                    IndependentStageTrace.record("preview-stream-target-retired", [
                        "pid": key.pid, "window": key.number, "stream": live.identity.uuidString,
                        "sequence": live.sequence, "oldWidth": live.target.frame.width,
                        "oldHeight": live.target.frame.height,
                        "newWidth": active[key]?.frame.width as Any? ?? NSNull(),
                        "newHeight": active[key]?.frame.height as Any? ?? NSNull()])
                    #endif
                    live.cancel()
                    keepPreviousIfEligible(for: key, as: active[key])
                    retry.removeValue(forKey: key)
                    continue
                }
                live.target = target
            }
            let now = ProcessInfo.processInfo.systemUptime
            if let groups { observePictures(on:display,snapshot:sample,now:now,groups:groups) }
            for live in streams.values where live.target.display == display && !live.cancelled && live.firstFrameTimedOut(at: now) {
                #if DEBUG
                IndependentStageTrace.record("preview-first-frame-timeout", [
                    "pid": live.target.key.pid, "window": live.target.key.number,
                    "stream": live.identity.uuidString, "acquiredUptime": live.acquired,
                    "elapsedMS": (now - live.acquired) * 1_000,
                    "nativeOutput": live.stream.desktopVisualState,
                    "captureGate": captureGate.desktopVisualState])
                #endif
                live.cancel()
                retry[live.target.key] = now + 2
                #if DEBUG
                desktopVisualStreamFailures[live.target.key] = "firstFrameTimeout"
                #endif
            }
            let screen = sample?.displays.first { $0.id == display }
            let owners = Dictionary(grouping: sample?.windows.compactMap(DesktopWindowKey.init) ?? [], by: \.number)
            stills.remove { slot, still in
                guard still.target.display == display else { return false }
                let key = still.target.key
                guard permitsWindow(key) else { return true }
                guard let sample else { return false }
                guard sample.sessionID == still.target.session, still.target.matchesScreen(screen) else { return true }
                if owners[key.number]?.contains(where: { $0 != key }) == true { return true }
                if case .current = slot, still.use == .previous, let target = active[key] {
                    // A complete signed-window history can survive a long inactive Stage.
                    // Display requires the current original AX object, sharing and native home.
                    if still.target.stageEnabled, still.original != nil, still.signedOwner != nil,
                       still.lifetime == lifetime(key), target.stageEnabled, still.target.desktopUUID != nil,
                       still.target.desktopUUID == target.desktopUUID, still.target.membership == target.membership {
                        return false
                    }
                    return !still.canRetainPrevious(target, lifetime: lifetime(key), now: now)
                }
                // The owner remains on its home desktop while the user visits
                // another. Every history lookup separately verifies that home scope.
                return false
            }
            for (key, measurement) in sizes where measurement.target.display == display && !stills.contains(.current(key)) {
                sizes.removeValue(forKey: key)
            }
            retry = retry.filter { active[$0.key] != nil }
            let due = targets.filter { active[$0.key] != nil && streams[$0.key] == nil && now >= (retry[$0.key] ?? 0) }
                .sorted { a, b in
                    if priority(a) != priority(b) { return priority(a) > priority(b) }
                    let left = lastService[a.key] ?? -.infinity, right = lastService[b.key] ?? -.infinity
                    return left == right ? a.key.number < b.key.number : left < right
                }
            guard let next = due.first else { continue }
            if streams.count >= WindowFrameStream.limit {
                // Give newly visible cards an exact first frame. Retire at most one lease until its OS stop completes.
                if !streams.values.contains(where: { $0.cancelled }),
                   let victim = streams.values.filter({ live in
                       Self.shouldYieldStream(serving: priority(live.target), waiting: priority(next),
                           servingSince: live.acquired, delivered: live.sequence > 0,
                           lastServedWaiting: lastService[next.key], now: now)
                   }).min(by: { a, b in
                       let left = priority(a.target), right = priority(b.target)
                       return left == right ? a.acquired < b.acquired : left < right
                   }) {
                    if victim.publishedEpoch == victim.stream.epoch, var still = stills.peek(.current(victim.target.key)), still.use == .current,
                       let cost = PreviewPixelBudget.charge(still.capture.image) {
                        audit?.record(victim.target.key, .cache, .recent)
                        still.use = .recent; stills.store(still, for: .current(victim.target.key), cost: cost)
                    }
                    victim.cancel()
                }
                continue
            }
            let issued = Dictionary(uniqueKeysWithValues: due.compactMap { target in
                (lifetime(target.key) ?? pendingHeld[target.key]?.member.appearance).map { (target.key, $0) }
            })
            guard !issued.isEmpty else { continue }
            for target in due { retry[target.key] = now + 1 }
            guard let contentRead = captureGate.beginRead() else { continue }
            let contentBegan = ProcessInfo.processInfo.systemUptime
            let contentResult = try? await SCShareableContent.excludingDesktopWindows(true,
                onScreenWindowsOnly: !due.contains(where: { $0.overviewSpace != nil }))
            let contentCurrent = captureGate.current(contentRead)
            IndependentStageTrace.record("preview-content-query-ended", [
                "durationMS": (ProcessInfo.processInfo.systemUptime - contentBegan) * 1_000,
                "current": contentCurrent, "available": contentResult != nil
            ])
            guard contentCurrent, let content = contentResult else {
                continue
            }
            guard await Self.awaitDispatchTurn(current: currentRun) else { return }
            guard permitted() else { return }
            guard captureGate.current(contentRead) else { continue }
            guard !awaitingReadRecovery else { continue }
            let shared = Dictionary(grouping: content.windows, by: \.windowID)
            // Admit immediately verifiable public surfaces first. Off-stage membership checks can take a reader round-trip.
            let membership = Set(due.compactMap { target -> DesktopWindowKey? in
                guard target.overviewSpace != nil, let window = shared[target.key.number]?.first else { return nil }
                return target.publiclyVisible && window.isOnScreen && target.matches(window.frame) && target.isVisibleSurface() ? nil : target.key
            })
            for batch in Self.captureBatches(due, membership: membership) {
                let offstage = membership.contains(batch[0].key)
                let before = offstage ? await recheck?() : snapshot()
                guard await Self.awaitDispatchTurn(current: currentRun) else { return }
                guard permitted() else { return }
                guard captureGate.current(contentRead) else { break }
                for target in batch {
                    guard captureGate.permitsCapture, !awaitingReadRecovery else { break }
                    let key = target.key
                    let pending = pendingPicture(target, snapshot: snapshot()).flatMap {
                        $0.canStart(at: ProcessInfo.processInfo.systemUptime) ? $0 : nil
                    }
                    let hidden = pending?.confirmsHidden() == true && target.lastFrameAccess() == .allowed
                    let appearance = lifetime(key) ?? pending?.member.appearance
                    guard streams.count < WindowFrameStream.limit, streams[key] == nil,
                          let incarnation = issued[key], appearance == incarnation, permitsWindow(key),
                          (hidden || cards[display]?[key] != nil),
                          hidden || (target.present(in: before) && target.present(in: snapshot())),
                          let windows = shared[key.number], windows.count == 1, let window = windows.first,
                          target.liveOwner() != nil, hidden || (offstage ? target.sharedSurface(visible: false, matchFrame: true) : target.isVisibleSurface()) else {
                        continue
                    }
                    guard let ticket = captureGate.begin(after: contentRead) else { break }
                    captureGate.mark(ticket, .construction, pid: key.pid, window: key.number)
                    guard let pipe = await WindowFrameStream(window: window, target: target, audit: audit,
                        onPreparationFailure: { [weak self] failure in
                            #if DEBUG
                            self?.desktopVisualStreamFailures[key] = failure
                            #endif
                        }) else {
                        captureGate.finish(ticket); continue
                    }
                    // A click can arrive during detached construction. Defer
                    // physical admission without making dispatch wait for this
                    // read-only capture; teardown can still revoke the ticket.
                    guard await Self.awaitDispatchTurn(current: {
                        captureGate.current(ticket) && currentRun()
                    }) else {
                        captureGate.mark(ticket, .stopping)
                        let stopped = await pipe.stop()
                        captureGate.finish(ticket, stopped: stopped, observeStop: pipe.whenNativeStopped)
                        continue
                    }
                    // Construction may cross a click, hide, close, display change or
                    // replacement capture. Enroll only the original incarnation and
                    // a still-unattempted pending departure after fresh physical reads.
                    #if DEBUG
                    let admissionBegan = ProcessInfo.processInfo.systemUptime
                    #endif
                    let currentPending = pendingPicture(target, snapshot: snapshot()).flatMap {
                        $0.canStart(at: ProcessInfo.processInfo.systemUptime) ? $0 : nil
                    }
                    let currentlyHidden = currentPending?.confirmsHidden() == true && target.lastFrameAccess() == .allowed
                    guard permitted(), !awaitingReadRecovery, streams.count < WindowFrameStream.limit, streams[key] == nil,
                          (lifetime(key) ?? currentPending?.member.appearance) == incarnation, permitsWindow(key),
                          currentlyHidden || cards[display]?[key] != nil,
                          currentlyHidden || (target.present(in: before) && target.present(in: snapshot())),
                          let app = target.liveOwner(), currentlyHidden || (offstage ? target.sharedSurface(visible: false, matchFrame: true) : target.isVisibleSurface()) else {
                        #if DEBUG
                        IndependentStageTrace.record("preview-stream-enrollment-admission", [
                            "pid": key.pid, "window": key.number, "admitted": false,
                            "durationMS": (ProcessInfo.processInfo.systemUptime - admissionBegan) * 1_000])
                        #endif
                        captureGate.mark(ticket, .stopping)
                        let stopped = await pipe.stop(); captureGate.finish(ticket, stopped: stopped, observeStop: pipe.whenNativeStopped)
                        continue
                    }
                    #if DEBUG
                    IndependentStageTrace.record("preview-stream-enrollment-admission", [
                        "pid": key.pid, "window": key.number, "admitted": true,
                        "durationMS": (ProcessInfo.processInfo.systemUptime - admissionBegan) * 1_000])
                    #endif
                    let screen = content.displays.first { $0.frame.contains(window.frame) }
                    let live = Live(target, incarnation: incarnation, run: token, stream: pipe,
                                    captureTicket: ticket, needsMembership: offstage,
                                    app: app, window: window, screen: screen) { [weak self, captureGate] stopped in
                        if let self, streams[key]?.captureTicket == ticket {
                            streams[key]?.task = nil
                            streams.removeValue(forKey: key)
                            changes[target.display]?.yield(())
                        }
                        captureGate.finish(ticket, stopped: stopped, observeStop: pipe.whenNativeStopped)
                    }
                    if let currentPending, !currentPending.bind(live.identity, started: live.acquired) {
                        live.cancel()
                        await live.captureStop.wait()
                        continue
                    }
                    audit?.record(key, .lifecycle, .created, epoch: pipe.epoch, sequence: 0)
                    streams[key] = live
                    captureGate.onCancellation(ticket) { [weak live] in live?.cancel() }
                    lastService[key] = live.acquired
                    captureRequests &+= 1
                    live.task = Task { await self.consume(live, snapshot: snapshot, allowed: allowed, recheck: recheck) }
                }
            }
        }
    }

    private func admissionReason(_ live: Live, snapshot: DesktopSnapshot?, allowed: () -> Bool) -> PreviewPipelineAudit.Reason {
        let target = live.target
        let pending = pendingPicture(live, snapshot: snapshot)
        guard !live.cancelled, !Task.isCancelled, streams[target.key] === live, operations[target.display] == live.run else { return .leaseChanged }
        guard allowed() else { return .notPermitted }
        guard pending != nil || cards[target.display]?[target.key] != nil else { return .notVisible }
        guard permitsWindow(target.key) else { return .notPermitted }
        guard (lifetime(target.key) ?? pending?.member.appearance) == live.incarnation else { return .incarnationChanged }
        guard WindowContentPreview.sessionAvailable() else { return .sessionUnavailable }
        guard WindowPermissionProbe.screen.allowed() else { return .screenDenied }
        guard !awaitingReadRecovery else { return .snapshotChanged }
        guard let snapshot, snapshot.sessionID == target.session, snapshot.topologyFingerprint == target.topology else { return .snapshotChanged }
        guard snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) else { return .staleSnapshot }
        if let pending, pending.confirmsHidden() {
            guard live.owner?.stillSigned(as: target.key) == true else { return .ownerChanged }
            return target.lastFrameAccess()
        }
        if live.checkedRevision != snapshot.revision {
            guard target.present(in: snapshot) else { return .rosterMismatch }
            live.checkedRevision = snapshot.revision
        }
        return target.pictureEligibility(needsMembership: live.needsMembership, owner: live.owner, audit: audit)
    }

    private func admitted(_ live: Live, snapshot: DesktopSnapshot?, allowed: () -> Bool) -> Bool {
        #if DEBUG
        let began = ProcessInfo.processInfo.systemUptime
        defer {
            let elapsed = ProcessInfo.processInfo.systemUptime - began
            if elapsed >= 0.05 {
                IndependentStageTrace.record("preview-admission-check-slow", ["pid": live.target.key.pid,
                    "window": live.target.key.number, "beganUptime": began, "durationMS": elapsed * 1_000])
            }
        }
        #endif
        let result = admissionReason(live, snapshot: snapshot, allowed: allowed)
        audit?.record(live.target.key, .admission, result, epoch: live.stream.epoch, sequence: live.sequence)
        #if DEBUG
        if result != .allowed {
            IndependentStageTrace.record("preview-frame-admission-rejected", [
                "pid": live.target.key.pid, "window": live.target.key.number,
                "stream": live.identity.uuidString, "reason": result.rawValue,
                "sequence": live.sequence, "captureGate": captureGate.desktopVisualState])
        }
        #endif
        return result == .allowed
    }

    /// State-only continuity while yielding. The physical admission and original
    /// hidden-window witness are deliberately deferred until dispatch releases
    /// the actor; no timestamp or first-frame budget is refreshed by this wait.
    private func captureIsCurrent(_ live: Live, allowed: () -> Bool) -> Bool {
        #if DEBUG
        let began = ProcessInfo.processInfo.systemUptime
        defer {
            let elapsed = ProcessInfo.processInfo.systemUptime - began
            if elapsed >= 0.05 {
                IndependentStageTrace.record("preview-continuity-check-slow", ["pid": live.target.key.pid,
                    "window": live.target.key.number, "beganUptime": began, "durationMS": elapsed * 1_000])
            }
        }
        #endif
        return captureGate.current(live.captureTicket) && !live.cancelled && !Task.isCancelled && streams[live.target.key] === live &&
            operations[live.target.display] == live.run && allowed() &&
            !live.firstFrameTimedOut(at: ProcessInfo.processInfo.systemUptime)
    }

    private func canRetainDuringReadGap(_ live: Live, allowed: () -> Bool) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime, confirmed = live.confirmedAt ?? live.acquired
        return retainsStreamDuringReadGap(live.target, appearance: live.incarnation) &&
            captureIsCurrent(live, allowed: allowed) && WindowContentPreview.sessionAvailable() &&
            WindowPermissionProbe.screen.allowed() && now >= confirmed && now - confirmed < Self.currentFrameLifetime
    }

    /// Keep an actual delivery during the brief membership transaction. Waiting
    /// belongs to this existing capture consumer, never to window dispatch.
    private func awaitFrameAdmission(_ live: Live, snapshot: () -> DesktopSnapshot?, allowed: () -> Bool) async -> Bool {
        while true {
            guard await Self.awaitDispatchTurn(current: { self.captureIsCurrent(live, allowed: allowed) }) else { return false }
            if admitted(live, snapshot: snapshot(), allowed: allowed) { return true }
            guard canRetainDuringReadGap(live, allowed: allowed) ||
                  canAwaitFirstHeldFrame(live, snapshot: snapshot(), allowed: allowed) else { return false }
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return false }
        }
    }

    private func consume(_ live: Live, snapshot: @escaping () -> DesktopSnapshot?, allowed: @escaping () -> Bool,
                         recheck: (() async -> DesktopSnapshot?)?) async {
        let target = live.target, key = target.key, pipe = live.stream
        capturesInFlight += 1
        var started = false
        if await Self.awaitDispatchTurn(current: { self.captureIsCurrent(live, allowed: allowed) }),
           admitted(live, snapshot: snapshot(), allowed: allowed) || canAwaitFirstHeldFrame(live, snapshot: snapshot(), allowed: allowed) {
            captureGate.mark(live.captureTicket, .starting)
            do {
                try await pipe.start()
                started = true
                #if DEBUG
                desktopVisualStreamFailures.removeValue(forKey: key)
                #endif
            } catch {
                #if DEBUG
                let failure = error as NSError
                desktopVisualStreamFailures[key] = "startCapture:\(failure.domain):\(failure.code)"
                #endif
            }
        }
        if started { captureGate.mark(live.captureTicket, .streaming) }
        capturesInFlight -= 1
        if started {
            updates: for await update in pipe.updates {
                if case .unavailable = update {
                    continue
                }
                // Receiving or decoding an already-owned buffer does not publish
                // pixels. Yield to navigation here using only its current lease;
                // the native owner/surface proof belongs after the possible
                // membership await and conversion, immediately before publishing.
                guard await Self.awaitDispatchTurn(current: {
                    self.captureIsCurrent(live, allowed: allowed)
                }) else { break }
                if awaitingReadRecovery {
                    // Keep the actual pending buffer. Dropping the final changed
                    // buffer would leave Output.issued > Output.published and
                    // suppress every later native idle heartbeat permanently.
                    guard await awaitFrameAdmission(live, snapshot: snapshot, allowed: allowed) else { break updates }
                }
                let target = live.target
                let received: TimeInterval, epoch: UInt64
                switch update {
                case let .frame(frame): received = frame.received; epoch = frame.epoch
                case let .idle(value, nativeReceived): received = nativeReceived; epoch = value
                case .unavailable: continue
                }
                guard pipe.epoch == epoch else {
                    audit?.record(key, .membership, .streamEpochChanged, epoch: pipe.epoch, sequence: live.sequence); continue
                }
                let pending = pendingPicture(live, snapshot: snapshot())
                let hidden = pending?.confirmsHidden() == true
                let publicMembership = !hidden && live.needsMembership && target.inPublicActiveList()
                if !hidden && live.needsMembership && !publicMembership {
                    // A covered or staged window can be absent from AppKit's public current-only list.
                    // A coalesced read may already have begun before this delivery. Join a fresh one then.
                    captureGate.mark(live.captureTicket, .membershipRead)
                    let recoveryBeforeRead = readRecoveryUptime
                    var after = await recheck?()
                    if let began = after?.native?.beganUptime, began < received, !live.cancelled { after = await recheck?() }
                    captureGate.mark(live.captureTicket, .streaming)
                    if awaitingReadRecovery || readRecoveryUptime != recoveryBeforeRead {
                        guard await awaitFrameAdmission(live, snapshot: snapshot, allowed: allowed) else { break updates }
                        after = snapshot()
                    }
                    guard await Self.awaitDispatchTurn(current: { self.captureIsCurrent(live, allowed: allowed) }),
                          let after, let began = after.native?.beganUptime, began >= received,
                          target.present(in: after) else {
                        audit?.record(key, .membership, .membershipUnconfirmed, epoch: epoch, sequence: live.sequence); continue
                    }
                    audit?.record(key, .membership, .freshMembership, epoch: epoch, sequence: live.sequence)
                } else { audit?.record(key, .membership, hidden ? .freshMembership : .publicMembership, epoch: epoch, sequence: live.sequence) }
                let capture: Capture
                switch update {
                case let .frame(frame):
                    #if DEBUG
                    let conversionBegan = ProcessInfo.processInfo.systemUptime
                    defer {
                        let elapsed = ProcessInfo.processInfo.systemUptime - conversionBegan
                        if elapsed >= 0.05 {
                            IndependentStageTrace.record("preview-frame-conversion-slow", ["pid": key.pid,
                                "window": key.number, "beganUptime": conversionBegan, "durationMS": elapsed * 1_000])
                        }
                    }
                    #endif
                    // If publication lagged, the next queued buffer bypassed
                    // Output's comparison. Compare only actual BGRA pixels with
                    // this exact live card. A changed buffer still replaces it.
                    let previous = live.publishedEpoch != epoch || frame.overlappedPublication
                        ? stills.peek(.current(key)) : nil
                    let priorImage = previous.flatMap { still in
                        still.lifetime == live.incarnation && target.sameCard(as: still.target)
                            && still.capture.logicalSize == pipe.logicalSize ? still.capture.image : nil
                    }
                    guard let image = frame.image(reusing: priorImage) else {
                        audit?.record(key, .membership, .conversionFailed, epoch: epoch, sequence: live.sequence)
                        continue
                    }
                    capture = Capture(image: image, logicalSize: pipe.logicalSize)
                case .idle:
                    // Refresh live evidence without assigning the same bitmap to an observable card.
                    guard await awaitFrameAdmission(live, snapshot: snapshot, allowed: allowed) else { break updates }
                    guard live.sequence > 0, live.publishedEpoch == epoch, let last = stills.peek(.current(key)), last.use == .current,
                          last.lifetime == live.incarnation, last.target.samePicture(as: target),
                          pipe.epoch == epoch, !publicMembership || target.inPublicActiveList() else { continue }
                    live.confirmedAt = received
                    continue
                case .unavailable: continue
                }
                guard await awaitFrameAdmission(live, snapshot: snapshot, allowed: allowed) else { break updates }
                guard let cost = PreviewPixelBudget.charge(capture.image) else {
                    audit?.record(key, .cache, .invalidPixelCost, epoch: epoch, sequence: live.sequence)
                    break
                }
                guard pipe.epoch == epoch else {
                    audit?.record(key, .membership, .streamEpochChanged, epoch: pipe.epoch, sequence: live.sequence); continue
                }
                guard !publicMembership || target.inPublicActiveList() else {
                    audit?.record(key, .membership, .publicListMissing, epoch: epoch, sequence: live.sequence); continue
                }
                // A show/close can revoke the pending stamp during the awaits
                // above. Choose the destination from the current intent again.
                let finalSnapshot = snapshot()
                let finalPending = pendingPicture(live, snapshot: finalSnapshot, bounded: false)
                let finalHidden = pendingPicture(live, snapshot: finalSnapshot)?.confirmsHidden() == true
                // The completed admission above already read this original's
                // owner, sharing, frame and required public membership. Nothing
                // awaits between that proof and storing the pixels below.
                let currentSurface = !finalHidden && target.samePicture(as: live.target) && target.present(in: finalSnapshot)
                guard finalHidden || currentSurface else { continue }
                // A lagged duplicate can be acknowledged only after all the
                // ordinary live checks and an exact cache recheck. Do not
                // change the stored picture's time, held evidence or UI.
                if currentSurface, finalPending == nil, live.sequence > 0,
                   live.publishedEpoch == epoch, case let .frame(frame) = update,
                   frame.overlappedPublication, let prior = stills.peek(.current(key)),
                   prior.use == .current, prior.lifetime == live.incarnation,
                   prior.target.samePicture(as: target), prior.capture.logicalSize == capture.logicalSize,
                   prior.capture.image === capture.image {
                    live.confirmedAt = max(live.confirmedAt ?? prior.time, received)
                    pipe.published(frame)
                    continue
                }
                live.sequence &+= 1
                live.publishedEpoch = epoch
                deliveredFrameCount &+= 1
                let published = ProcessInfo.processInfo.systemUptime
                live.confirmedAt = published
                // Current ordinary pixels do not consume an AX history object.
                // Independent held pictures use their retained engine witness;
                // observed groups bind their own original when remembering them.
                let still = Still(target: target, lifetime: live.incarnation, capture: capture,
                                  time: published, signedOwner: live.owner,
                                  original: target.stageEnabled && !finalHidden ? live.original : nil)
                if !finalHidden { stills.store(still, for: .current(key), cost: cost) }
                #if DEBUG
                if !finalHidden, let stored = stills.peek(.current(key)), stored.capture.image === capture.image,
                   stored.time == published, case .frame = update {
                    desktopVisualFrames[key] = .init(stream: live.identity, epoch: epoch,
                        sequence: live.sequence, received: received, published: published)
                }
                #endif
                if let pending = finalPending, pendingHeld[key] === pending,
                   let held = pending.accepts(still, stream: live.identity, now: published, currentSurface: currentSurface) {
                    stills.store(held, for: .held(key), cost: cost)
                    if stills.peek(.held(key))?.departure == pending.departure.stamp(for: pending.member), pendingHeld[key] === pending {
                        pendingHeld.removeValue(forKey: key)
                    }
                }
                let stored = stills.peek(finalHidden ? .held(key) : .current(key))
                let accepted = stored?.use == .current && stored?.capture.image === capture.image
                #if DEBUG
                if live.sequence == 1 {
                    IndependentStageTrace.record("preview-first-frame-storage", [
                        "pid": key.pid, "window": key.number, "stream": live.identity.uuidString,
                        "acquiredUptime": live.acquired, "receivedUptime": received,
                        "publishedUptime": published, "epoch": epoch, "stored": accepted,
                        "logicalWidth": pipe.logicalSize.width, "logicalHeight": pipe.logicalSize.height])
                }
                #endif
                // Only pixels actually retained for this card may suppress later
                // identical deliveries. A rejected cache write still needs them.
                if accepted, case let .frame(frame) = update { pipe.published(frame) }
                if let audit {
                    audit.record(key, .cache, accepted ? (finalHidden ? .allowed : .current) : .notStored, epoch: epoch, sequence: live.sequence)
                }
                let measurement = MeasuredSize(target: target, incarnation: live.incarnation, size: capture.logicalSize)
                if !finalHidden, sizes[key] != measurement { sizes[key] = measurement }
            }
        }
        audit?.record(key, .lifecycle, .ended, epoch: pipe.epoch, sequence: live.sequence)
        #if DEBUG
        IndependentStageTrace.record("preview-stream-consumer-ended", [
            "pid": key.pid, "window": key.number, "stream": live.identity.uuidString,
            "started": started, "sequence": live.sequence, "cancelled": live.cancelled,
            "nativeOutput": live.stream.desktopVisualState,
            "captureGate": captureGate.desktopVisualState])
        #endif
        live.cancel()
        await live.captureStop.wait()
    }
}
