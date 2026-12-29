import AppKit
import ApplicationServices
import CReadOnlySpaces
import Darwin
import Foundation
import NearpaneCore
import Observation

/// Foundation can change a missing child's directory hint while resolving it.
/// Compare filesystem paths, not that URL presentation detail; an actual
/// symbolic-link redirection still changes the resolved path and is refused.
func isUnredirectedBoundaryPath(_ url: URL) -> Bool {
    let path = url.standardizedFileURL.path
    return url.isFileURL && !path.isEmpty && path == url.resolvingSymlinksInPath().standardizedFileURL.path
}

/// A capture, Space transition or briefly empty module can withdraw the
/// panel without changing its layout. Keep its last ordinary footprint only
/// for the screen and edge on which it was measured.
struct PublicBoundaryPresentation {
    private struct Placement {
        let screen: ScreenGeometry
        let edge: SurfaceEdge
        let frame: SurfaceRect
        let displacedRail: SurfaceRect?
        let primary: Bool
    }
    private var placements = [String: Placement]()
    private var hasPresentedFrame = false
    private(set) var fullscreenDisplays: Set<String> = []
    private(set) var unavailableDisplays: Set<String> = []

    mutating func commit(_ frames: [String: SurfaceRect], screens: [ScreenGeometry],
                         configuration: HostConfiguration, fullscreenDisplays: Set<String>,
                         unavailableDisplays: Set<String> = [], displacedRails: [String: SurfaceRect] = [:]) {
        self.fullscreenDisplays = fullscreenDisplays
        self.unavailableDisplays = unavailableDisplays
        hasPresentedFrame = false
        let primary = screens.first { $0.id == configuration.preferredDisplayID }?.id ?? screens.first?.id
        placements = placements.filter { id, value in
            screens.contains(value.screen) && value.primary == (id == primary) && !unavailableDisplays.contains(id)
        }
        for screen in screens {
            let id = screen.id
            let edge = configuration.displays[id]?.edge ?? configuration.edge
            if placements[id]?.edge != edge { placements[id] = nil }
            guard !fullscreenDisplays.contains(id), !unavailableDisplays.contains(id), let frame = frames[id], frame.geometry.isValid,
                  frame.geometry.intersection(screen.visibleFrame.geometry) != nil else { continue }
            hasPresentedFrame = true
            placements[id] = Placement(screen: screen, edge: edge, frame: frame,
                                       displacedRail: displacedRails[id], primary: id == primary)
        }
    }

    @MainActor mutating func reservations(host: HostSession, screens: [ScreenGeometry],
                                         spaceManagementEnabled: Bool) throws -> [PublicBoundaryReservation] {
        // Board keys retain their reservation across temporary withdrawals.
        // A menu-only entry or automatic song occupies space only while its
        // workspace is presented. Never invent a launch strip for either.
        let dot = host.configuration.showsDotShortcut
        let enabled = DualSurfacePolicy.enabled(host.registry.preferences)
        let board = (dot && !host.configuration.dotInStatusMenu) ||
            enabled.contains { !$0.inStatusMenu && DualSurfacePolicy.hasButton($0.id) }
        if !host.isRunning || board || (hasPresentedFrame && (dot || !enabled.isEmpty)) {
            return try reservations(configuration: host.configuration, screens: screens)
        }
        placements.removeAll()
        guard spaceManagementEnabled else { return [] }
        return try PublicBoundaryPolicy.reservations(configuration: host.configuration, screens: screens,
            presentationFrames: [:], fullscreenDisplays: fullscreenDisplays,
            unavailableDisplays: unavailableDisplays, splitOnly: true)
    }

    func reservations(configuration: HostConfiguration, screens: [ScreenGeometry]) throws -> [PublicBoundaryReservation] {
        let primary = screens.first { $0.id == configuration.preferredDisplayID }?.id ?? screens.first?.id
        let current = placements.filter { id, value in
            screens.contains(value.screen) && value.primary == (id == primary)
                && value.edge == (configuration.displays[id]?.edge ?? configuration.edge)
        }
        return try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens,
            presentationFrames: current.mapValues(\.frame), fullscreenDisplays: fullscreenDisplays,
            unavailableDisplays: unavailableDisplays, displacedRails: current.compactMapValues(\.displacedRail))
    }
}

/// The public Host's boundary service. No Spaces engine or tiling coordinator is
/// constructed. Permission requests are explicit actions in the sole main window.
@Observable @MainActor
public final class PublicBoundaryAvoidance {
    public private(set) var enabled = true
    public private(set) var spaceManagementEnabled = false
    public var effectiveAvoidanceEnabled: Bool { enabled || spaceManagementEnabled }
    @ObservationIgnored private var dividerDrag: SpaceManagementInput.Drag?

    // The module registry owns the opt-in. Do not overwrite the pre-existing
    // edge preference when a module is suspended, disabled or removed.
    func setSpaceManagementEnabled(_ value: Bool) {
        guard value != spaceManagementEnabled else { return }
        spaceManagementEnabled = value
        if !finishing { refreshMode() }
    }

    func recordDividerDrag(from: CGPoint, to: CGPoint) {
        guard spaceManagementEnabled, shouldAdjust, observedTrust == true else { return }
        dividerDrag = .init(from: from, to: to, uptime: ProcessInfo.processInfo.systemUptime)
        if refreshInProgress { worker.setPreference(enabled: false, revision: preferenceRevision) }
        scheduleRefresh()
    }

    public private(set) var needsPermission = false
    public private(set) var status = "为侧栏留出桌面边缘；可在这里关闭。"
    public private(set) var managedCount = 0
    public private(set) var adjustmentIssue: String?
    public var actionableAdjustmentIssue: String? {
        shouldAdjust && !needsPermission ? adjustmentIssue : nil
    }
    @ObservationIgnored private weak var host: HostSession?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let worker: any PublicBoundaryWorking
    private var preferenceIssue: String?
    private var preferenceSaveIssue: String?
    private(set) var needsDisableRetry = false
    public var settingsIssue: String? {
        if needsDisableRetry {
            return spaceManagementEnabled
                ? "未能保存关闭设置，重启后普通避让可能恢复。当前由「空间管理」控制避让。"
                : "本次已停止窗口避让。未能保存设置，重启后可能恢复。"
        }
        return preferenceSaveIssue ?? preferenceIssue
    }

    func retryDisableSave() {
        guard needsDisableRetry else { return }
        setEnabled(false)
    }
    @ObservationIgnored private var finishing = false
    @ObservationIgnored private var preferenceRevision: UInt64 = 0
    @ObservationIgnored private var observedTrust: Bool?
    @ObservationIgnored private let observation = PublicBoundaryObservation()
    @ObservationIgnored private var scheduledRefresh: Task<Void, Never>?
    @ObservationIgnored private var refreshInProgress = false
    @ObservationIgnored private var refreshRequested = false
    @ObservationIgnored private var observedReservations: [PublicBoundaryReservation]?
    @ObservationIgnored private var observedVisibleAreas: [SurfaceRect] = []
    @ObservationIgnored private var presentation = PublicBoundaryPresentation()
    @ObservationIgnored private var thicknessConstraints: [PublicBoundaryThicknessConstraint] = []
    @ObservationIgnored var thicknessConstraintsDidChange: (() -> Void)?

    func maximumPanelThickness(on displayID: String, edge: SurfaceEdge) -> Double? {
        guard shouldAdjust, !needsPermission,
              let reservation = observedReservations?.first(where: { $0.displayID == displayID && $0.edge == edge }) else { return nil }
        return thicknessConstraints.first(where: { $0.matches(reservation) })?.maximumThickness
    }

    private func replaceThicknessConstraints(_ values: [PublicBoundaryThicknessConstraint]) {
        guard thicknessConstraints != values else { return }
        thicknessConstraints = values
        thicknessConstraintsDidChange?()
    }

    private struct Preferences: Codable { var format = 1; var enabled: Bool; var migratedFrom: String? = nil }

    public convenience init(support: URL) {
        self.init(support: support, worker: nil)
    }

    init(support: URL, worker: (any PublicBoundaryWorking)?) {
        directory = support.appendingPathComponent("PublicBoundary", isDirectory: true)
        self.worker = worker ?? PublicBoundaryWorker(directory: directory)
        let file = directory.appendingPathComponent("preferences.json")
        do {
            if let data = try Self.readPreference(file, limit: 4096) {
                if let saved = try? JSONDecoder().decode(Preferences.self, from: data) {
                    guard saved.format == 1 else { throw CocoaError(.fileReadUnknown) }
                    enabled = saved.enabled
                } else {
                    // Only an explicit choice can replace this exact damaged
                    // record. Never reinterpret another version as corruption.
                    if let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let format = fields["format"], format as? Int != 1 {
                        throw CocoaError(.fileReadUnknown)
                    }
                    damagedPreference = data
                    throw CocoaError(.fileReadCorruptFile)
                }
                return
            }
        } catch {
            enabled = false
            preferenceIssue = damagedPreference == nil
                ? "无法读取窗口避让设置，已停止避让并保留原文件。"
                : "窗口避让设置已损坏，已停止避让。重新开启时会先保留原文件。"
            status = preferenceIssue!
            return
        }
        // A verified absence is the only route to migration or fresh defaults.
        let legacy = support.deletingLastPathComponent().appendingPathComponent("WorkRect/management.json")
        do {
            guard let data = try Self.readPreference(legacy, limit: 64 * 1024),
                  let selected = try PublicBoundaryPolicy.legacyEnabled(from: data) else { return }
            try savePreference(Preferences(enabled: selected, migratedFrom: "WorkRect/management.json"), migrating: true)
            enabled = selected
        } catch {
            enabled = false
            preferenceIssue = "旧版避让设置无法迁移，已停止避让。请重新选择。"
            status = preferenceIssue!
        }
    }

    @ObservationIgnored private var damagedPreference: Data?

    nonisolated static func readPreference(_ file: URL, limit: Int) throws -> Data? {
        var expected = stat()
        guard lstat(file.path, &expected) == 0 else {
            guard errno == ENOENT else { throw CocoaError(.fileReadNoPermission) }
            // ENOENT also describes a dangling parent link. Only a genuinely
            // absent file may select first-run defaults or older preferences.
            var parent = file.deletingLastPathComponent()
            while lstat(parent.path, &expected) != 0 {
                guard errno == ENOENT else { throw CocoaError(.fileReadNoPermission) }
                let next = parent.deletingLastPathComponent()
                guard next.path != parent.path else {
                    throw CocoaError(.fileReadNoPermission)
                }
                parent = next
            }
            guard expected.st_mode & S_IFMT == S_IFDIR, isUnredirectedBoundaryPath(parent)
            else { throw CocoaError(.fileReadCorruptFile) }
            return nil
        }
        guard expected.st_mode & S_IFMT == S_IFREG, expected.st_size <= limit,
              expected.st_nlink == 1, expected.st_uid == getuid(), isUnredirectedBoundaryPath(file)
        else { throw CocoaError(.fileReadCorruptFile) }
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == expected.st_dev, info.st_ino == expected.st_ino,
              info.st_nlink == 1, info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count == expected.st_size else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    private func savePreference(_ preference: Preferences, migrating: Bool = false) throws {
        guard isUnredirectedBoundaryPath(directory) else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("preferences.json")
        let bytes = try JSONEncoder().encode(preference)
        guard let current = try Self.readPreference(file, limit: 4096) else {
            try bytes.write(to: file, options: .withoutOverwriting)
            return
        }
        guard !migrating else { throw CocoaError(.fileWriteFileExists) }
        if let damagedPreference, current == damagedPreference {
            let backup = directory.appendingPathComponent("preferences-recovery-" + UUID().uuidString)
            try current.write(to: backup, options: .withoutOverwriting)
        } else {
            guard try JSONDecoder().decode(Preferences.self, from: current).format == 1 else {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        try bytes.write(to: file, options: .atomic)
    }

    public func start(host: HostSession) {
        self.host = host
        guard timer == nil, shouldAdjust else { return }
        observation.changed = { [weak self] in self?.scheduleRefresh() }
        observation.dividerDrag = { [weak self] from, to in self?.recordDividerDrag(from: from, to: to) }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.finishing else { return }
                await self.refresh()
                // AX notifications cover normal use. This low-frequency pass
                // discovers apps which do not publish complete notifications.
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    public func resumeAfterCancelledQuit() {
        guard finishing else { return }
        finishing = false
        refreshMode()
    }

    // Invalidate queued and in-flight adjustments synchronously. Never wait
    // for a third-party AX process, or consult a previous version's journal.
    private func refreshMode() {
        preferenceRevision &+= 1
        // A changed mode must obtain a fresh live permission read before
        // another external AX adjustment can start.
        observedTrust = nil
        dividerDrag = nil
        observation.tracksDividers = spaceManagementEnabled && shouldAdjust
        worker.setPreference(enabled: false, revision: preferenceRevision)
        if shouldAdjust {
            if let host { start(host: host) }
            scheduleRefresh(immediate: true)
        } else {
            timer?.cancel(); timer = nil
            scheduledRefresh?.cancel(); scheduledRefresh = nil
            refreshRequested = false
            observation.stop()
            replaceThicknessConstraints([])
            managedCount = 0
            needsPermission = false
            adjustmentIssue = nil
            status = userPaused && effectiveAvoidanceEnabled ? "窗口避让已暂停。" : "窗口避让已停止。"
        }
    }

    /// Explicit, session-only "暂停侧栏与避让". Ordinary concealment (including
    /// presentations) must never release a reserved strip or rewrite preferences.
    private(set) var userPaused = false
    private var shouldAdjust: Bool { effectiveAvoidanceEnabled && !finishing && !userPaused }
    func setUserPaused(_ paused: Bool) {
        guard userPaused != paused else { return }
        userPaused = paused
        if !finishing { refreshMode() }
    }

    public func setEnabled(_ value: Bool) {
        guard !finishing else { return }
        // Stop before filesystem access. Even an unwritable preference must
        // revoke queued AX work, without disabling a separately enabled split.
        if !value {
            enabled = false
            refreshMode()
        }
        do {
            try savePreference(Preferences(enabled: value))
            damagedPreference = nil
            enabled = value; preferenceIssue = nil; preferenceSaveIssue = nil
            needsDisableRetry = false
            adjustmentIssue = nil
            if value { refreshMode() }
        } catch {
            if !value { needsDisableRetry = true }
            preferenceSaveIssue = "无法保存避让设置，当前设置未更改。"
            status = settingsIssue ?? status
        }
    }

    public func requestPermission() {
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        refreshPermissions()
    }

    public func refreshPermissions() {
        if shouldAdjust { observeTrust(AXIsProcessTrusted()) }
        else { needsPermission = false }
        scheduleRefresh(immediate: true)
    }

    /// A live permission transition is also an adjustment lifetime boundary.
    /// Revoke the same synchronous worker gate used for pause/exit before
    /// releasing any constraint; a report from the old trusted pass cannot
    /// restore the width or authorize another AX setter afterward.
    private func observeTrust(_ trusted: Bool) {
        guard shouldAdjust else { return }
        if observedTrust != trusted {
            observedTrust = trusted
            preferenceRevision &+= 1
            worker.setPreference(enabled: trusted, revision: preferenceRevision)
        }
        needsPermission = !trusted
        if !trusted {
            dividerDrag = nil
            observation.update(processes: [], trusted: false)
            managedCount = 0
            adjustmentIssue = nil
            if preferenceIssue == nil { status = "窗口避让需要辅助功能授权。音乐与截图仍可使用。" }
            replaceThicknessConstraints([])
        }
    }

    /// An explicit retry may reconsider an application's earlier size refusal.
    public func retryAdjustments() async {
        guard shouldAdjust else { return }
        let revision = preferenceRevision
        await worker.retryAdjustments()
        guard shouldAdjust, revision == preferenceRevision else { return }
        scheduleRefresh(immediate: true)
    }

    /// An unreserved neighbour still owns part of a spanning window. Losing
    /// it invalidates the AX pass even when no docked edge changed thickness.
    /// Movement along an edge alone should not trigger another adjustment.
    public func configurationChanged(screens: [ScreenGeometry]) {
        guard !finishing, let host,
              let next = try? presentation.reservations(host: host, screens: screens,
                  spaceManagementEnabled: spaceManagementEnabled) else { return }
        let areas = visibleAreas(screens)
        guard next != observedReservations || areas != observedVisibleAreas else { return }
        observedReservations = next
        observedVisibleAreas = areas
        if refreshInProgress, shouldAdjust {
            worker.setPreference(enabled: false, revision: preferenceRevision)
        }
        scheduleRefresh()
    }

    /// Committed ordinary-panel frames, in AppKit global points. Fullscreen
    /// overlays never acquire a desktop reservation or replace a saved width.
    public func setPresentationFrames(_ frames: [String: SurfaceRect], screens: [ScreenGeometry],
                                      fullscreenDisplays: Set<String> = [], unavailableDisplays: Set<String> = [],
                                      displacedRails: [String: SurfaceRect] = [:]) {
        // Track only our own sidebar while disabled, so re-enabling starts from
        // the latest layout without observing or moving third-party windows.
        guard !finishing, let host else { return }
        presentation.commit(frames, screens: screens, configuration: host.configuration,
            fullscreenDisplays: fullscreenDisplays, unavailableDisplays: unavailableDisplays, displacedRails: displacedRails)
        configurationChanged(screens: screens)
    }

    func updatePresentationFrame(_ frame: SurfaceRect, on display: String, screens: [ScreenGeometry],
                                 displacedRail: SurfaceRect? = nil) {
        setPresentationFrames([display: frame], screens: screens, fullscreenDisplays: presentation.fullscreenDisplays,
            unavailableDisplays: presentation.unavailableDisplays.subtracting([display]),
            displacedRails: displacedRail.map { [display: $0] } ?? [:])
    }

    /// The last work area selected by the committed presentation path, in
    /// Accessibility coordinates. Reading this never publishes preview frames.
    public func committedWorkArea(on display: String) -> SurfaceRect? {
        observedReservations?.first { $0.displayID == display }?.ordinary
    }

    private func scheduleRefresh(immediate: Bool = false, settling: Bool = false) {
        guard shouldAdjust else { return }
        scheduledRefresh?.cancel()
        scheduledRefresh = Task { [weak self] in
            if !immediate {
                do { try await Task.sleep(for: .milliseconds(settling ? 350 : 120)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.scheduledRefresh = nil
            await self?.refresh()
        }
    }

    public func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func processes() -> [PublicBoundaryProcess] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.processIdentifier != getpid(), app.activationPolicy == .regular,
                  !app.isTerminated, let bundle = app.bundleIdentifier else { return nil }
            return .init(pid: app.processIdentifier, bundle: bundle)
        }
    }

    private func refresh() async {
        guard shouldAdjust, let host else { return }
        if let preferenceIssue, !spaceManagementEnabled { status = preferenceIssue; return }
        if refreshInProgress { refreshRequested = true; return }
        refreshInProgress = true
        defer { refreshInProgress = false }
        repeat {
            refreshRequested = false
            do {
                let screens = SystemScreens.geometry()
                // Keep one reservation per docked display; the worker applies each to windows on that screen.
                let reservations = try presentation.reservations(host: host, screens: screens,
                    spaceManagementEnabled: spaceManagementEnabled)
                observedReservations = reservations
                observedVisibleAreas = visibleAreas(screens)
                let trusted = AXIsProcessTrusted()
                let applications = trusted ? processes() : []
                observation.update(processes: applications, trusted: trusted)
                await refresh(processes: applications, reservations: reservations, visibleAreas: observedVisibleAreas, trusted: trusted)
            } catch { status = error.localizedDescription }
        } while refreshRequested && shouldAdjust && !Task.isCancelled
    }

    func refresh(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect], trusted: Bool) async {
        guard shouldAdjust else { return }
        // The injected worker path has no Host presenter. Production receives
        // this identity from configurationChanged and the refresh snapshot.
        if host == nil {
            observedReservations = reservations
            observedVisibleAreas = visibleAreas
        }
        observeTrust(trusted)
        guard trusted else { return }
        let revision = preferenceRevision
        worker.setPreference(enabled: shouldAdjust, revision: revision)
        // A compositor transition may make the first post-drag scan unusable.
        // Keep the event briefly. Each display session can consume it only once.
        if let drag = dividerDrag, ProcessInfo.processInfo.systemUptime - drag.uptime >= SpaceManagementInput.Drag.lifetime {
            dividerDrag = nil
        }
        let input = spaceManagementEnabled ? SpaceManagementInput(drag: dividerDrag) : nil
        let report = await worker.tick(processes: processes, reservations: reservations, visibleAreas: visibleAreas,
            enabled: shouldAdjust, preferenceRevision: revision, trusted: trusted, management: input)
        guard shouldAdjust, observedTrust == true, preferenceRevision == revision,
              observedReservations == reservations, observedVisibleAreas == visibleAreas else { return }
        apply(report)
        if let values = report.thicknessConstraints {
            // An older AX pass must not constrain a new edge or display setup.
            replaceThicknessConstraints(values)
        }
        // A movement or explicit refresh queued while this worker was running
        // already samples sooner. Do not replace it with a slower settling read.
        if report.needsFollowup && scheduledRefresh == nil && !refreshRequested { scheduleRefresh(settling: true) }
    }

    private func visibleAreas(_ screens: [ScreenGeometry]) -> [SurfaceRect] {
        guard let first = screens.first else { return [] }
        // Reordering the secondary screens does not change the desktop.
        return screens.sorted { $0.id < $1.id }.map { screen in
            let rect = screen.visibleFrame
            return .init(x: rect.x, y: first.frame.y + first.frame.height - rect.y - rect.height, width: rect.width, height: rect.height)
        }
    }

    private func apply(_ report: PublicBoundaryReport) {
        managedCount = report.managed
        if let unavailable = report.unavailable {
            adjustmentIssue = unavailable > 0 ? report.message : nil
        }
        status = report.message
    }

    public func stopForExit() {
        guard !finishing else { return }
        finishing = true
        refreshMode()
    }

    public func finish() async -> Bool {
        stopForExit()
        return true
    }
}

struct PublicBoundaryProcess: Sendable { let pid: Int32; let bundle: String }
struct PublicBoundaryReport: Sendable {
    let managed: Int
    let message: String
    var needsFollowup = false
    // nil means this was an interrupted observation, not a completed adjustment
    // observation. Do not briefly dismiss an unresolved issue on every drag.
    var unavailable: Int? = nil
    // nil preserves the last complete observation through pointer/desktop/AX
    // interruptions. [] is a complete observation with no remaining demand.
    var thicknessConstraints: [PublicBoundaryThicknessConstraint]? = nil
}

protocol PublicBoundaryWorking: Sendable {
    nonisolated func setPreference(enabled: Bool, revision: UInt64)
    func retryAdjustments() async
    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool, management: SpaceManagementInput?) async -> PublicBoundaryReport
}

extension PublicBoundaryWorking {
    nonisolated func setPreference(enabled: Bool, revision: UInt64) {}
    func retryAdjustments() async {}
}

/// The actor performs bounded synchronous AX calls. A small shared intent value
/// lets an explicit disable interrupt a queued batch before its next write,
/// without waiting for every other application in that batch to respond.
final class PublicBoundaryPreferenceSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var revision: UInt64 = 0
    private var enabled = true
    func update(enabled: Bool, revision: UInt64) {
        lock.withLock {
            guard revision >= self.revision else { return }
            self.revision = revision; self.enabled = enabled
        }
    }
    func permits(_ revision: UInt64) -> Bool { lock.withLock { enabled && self.revision == revision } }
}

/// A refused shrink is evidence of a floor on that axis, not of a fixed
/// window. Only retain an observed growth refusal while its size is unchanged.
struct SplitGrowthRefusal: Sendable {
    private let width, height: Double

    init?(target: SurfaceRect, actual: SurfaceRect) {
        guard actual.width < target.width - 1 || actual.height < target.height - 1 else { return nil }
        width = actual.width
        height = actual.height
    }

    func applies(to frame: SurfaceRect) -> Bool {
        abs(width - frame.width) <= 1 && abs(height - frame.height) <= 1
    }
}

/// Only visible ordinary windows participate in current-edge avoidance.
struct PublicBoundarySurface: Sendable {
    let pid: Int32, number: UInt32
    let frame: SurfaceRect
    let onScreen: Bool

    static func needsInventory(_ owned: [Self], adjusting: Bool, recovering: Bool) -> Bool {
        recovering || (adjusting && owned.contains(where: \.onScreen))
    }

    // A Stage Manager tile may retain the window number and on-screen
    // flag while AX still reports its full-size restore frame. Keep its
    // identity for recovery, but never size the workspace from that pair.
    func presentsWindow(at axFrame: SurfaceRect) -> Bool {
        onScreen && frame.geometry.isValid && axFrame.geometry.isValid &&
            PublicBoundaryPolicy.close(frame, axFrame, tolerance: 2)
    }

    // AppKit may round by one point on the safe side. An unchanged frame
    // one point inside a strip is still a refusal, even for a tiny move.
    static func acceptsAdjustment(_ actual: SurfaceRect, to target: SurfaceRect,
                                  clearing reservations: [PublicBoundaryReservation]) -> Bool {
        PublicBoundaryPolicy.close(actual, target) &&
            !reservations.contains { $0.overlapsReservedStrip(actual) }
    }

    // A successful AX write can be one compositor transaction ahead.
    // Only the old or intermediate frame of this exact write may wait.
    func isPublishing(_ record: PublicBoundaryRecord, axFrame: SurfaceRect) -> Bool {
        onScreen && pid == record.pid && number == record.window && record.valid &&
            !record.pendingFrames.isEmpty && PublicBoundaryPolicy.close(axFrame, record.applied) &&
            !presentsWindow(at: axFrame) && record.owns(frame)
    }

    func needsDetails(axFrame: SurfaceRect, reservations: [PublicBoundaryReservation], recovering: Bool) -> Bool {
        // Use both readings during transitions. Never rely on the earlier CG
        // snapshot alone to dismiss a window moving toward an edge.
        recovering || (onScreen && reservations.contains {
            $0.overlapsReservedStrip(axFrame) || $0.overlapsReservedStrip(frame)
        })
    }
}

/// AX and disk I/O stay off the main actor. Every write has a durable before/after
/// record, a process-birth check, a retained AX element and real geometry readback.
enum PublicBoundaryProcessState: Sendable {
    case running(UInt64), ended, unknown
    func hasEnded(_ originalLaunch: UInt64) -> Bool {
        switch self {
        case .ended: true
        case .running(let launch): launch != originalLaunch
        case .unknown: false
        }
    }
}

/// A long-lived application can close many managed windows without exiting.
/// Reuse its AX scan and only probe WindowServer for actual disappearance
/// candidates. A short or ambiguous inventory cannot retire a live obligation.
struct PublicBoundaryWindowInventory {
    let launch: UInt64
    let numbers: Set<UInt32>
    let complete: Bool

    func confirmsClosure(_ record: PublicBoundaryRecord,
                         accessible: @autoclosure () -> Bool?,
                         lookup: @autoclosure () -> PublicBoundaryWindowLookup) -> Bool {
        guard launch == record.launch, complete, !numbers.contains(record.window),
              accessible() == false else { return false }
        return record.isClosed(lookup(), accessibilityWindowExists: false)
    }
}

private actor PublicBoundaryWorker: PublicBoundaryWorking {
    private nonisolated let preference = PublicBoundaryPreferenceSignal()
    private var currentPreferenceRevision: UInt64 = 0
    nonisolated func setPreference(enabled: Bool, revision: UInt64) { preference.update(enabled: enabled, revision: revision) }
    private struct Window {
        let pid: Int32, launch: UInt64, number: UInt32, bundle: String
        let element: AXUIElement
        let frame: SurfaceRect
        let compositorFrame: SurfaceRect
        let presented: Bool
        var id: String { "\(pid):\(launch):\(number)" }
    }
    private var sessions = [String: SpaceManagementSession]()
    private var fixedWindows = [String: SplitGrowthRefusal]()
    private var ratios: SpaceManagementRatios
    private var ratioIssue: String?

    init(directory: URL) {
        ratios = SpaceManagementRatios(directory: directory)
    }

    private var lastReservations: [PublicBoundaryReservation] = []
    private var issue: String?
    private var unmatchedVisibleFrames: [SurfaceRect] = []
    private var desktopProbe = MissionControlVisibilityProbe()
    private var desktopGate = PublicBoundaryDesktopGate()
    private var desktopReading: MissionControlVisibilityProbe.Reading?
    // A confirmed application clamp should not trigger another identical resize
    // on every notification or fallback poll. Real geometry/reservation changes
    // reconsider it; transient AX failures never enter this cache.
    private var refusedAdjustments: [String: (frame: SurfaceRect, target: SurfaceRect)] = [:]
    private struct WindowDemand {
        let pid: Int32, launch: UInt64, number: UInt32
        var demand: PublicBoundaryWindowMinimum
    }
    // Separate from the repeat-write cache: a successful fit still
    // needs the same space. Releasing it on success would cause oscillation.
    private var windowDemands: [String: WindowDemand] = [:]
    private var spaceSnapshotComplete = false
    private var needsFollowup = false

    func retryAdjustments() {
        refusedAdjustments.removeAll()
        for id in Array(sessions.keys) { sessions[id]?.retryAdjustments() }
        fixedWindows.removeAll()
        do { try ratios.retry(); ratioIssue = nil }
        catch { ratioIssue = "已调整窗口，但无法保存这组分屏比例。" }
        for key in Array(windowDemands.keys) { windowDemands[key]?.demand.retry() }
    }

    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool, management: SpaceManagementInput?) -> PublicBoundaryReport {
        needsFollowup = false
        guard enabled, preference.permits(preferenceRevision), !Task.isCancelled else {
            return report("窗口避让已停止。")
        }
        if currentPreferenceRevision != preferenceRevision {
            refusedAdjustments.removeAll()
            windowDemands.removeAll()
            lastReservations.removeAll()
            sessions.removeAll()
            fixedWindows.removeAll()
            currentPreferenceRevision = preferenceRevision
        }
        guard !reservations.isEmpty else {
            sessions.removeAll()
            fixedWindows.removeAll()
            windowDemands.removeAll()
            return report("当前没有需要避让的桌面边缘。", unavailable: 0, thicknessConstraints: [])
        }
        guard trusted else { return report("窗口避让需要辅助功能授权。音乐与截图仍可使用。") }
        if PanelResizePointer.otherDrag {
            // A local resize does not send a global mouse-up notification.
            // Revisit its final geometry even if the last frame was committed
            // before the pointer was released.
            needsFollowup = reservations != lastReservations
            return report("正在移动窗口，松开后继续避让。")
        }
        desktopReading = nil
        guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
        let previousDemands = windowDemands
        let windows = snapshot(processes, reservations: reservations, includePairs: management != nil)
        guard ordinaryDesktop() else {
            windowDemands = previousDemands
            return report(desktopPauseMessage())
        }
        guard preference.permits(preferenceRevision), !PanelResizePointer.otherDrag else {
            return report("窗口避让状态已更改。")
        }
        var adjusted = 0
        lastReservations = reservations
        issue = nil
        var unavailable = unmatchedVisibleFrames.filter {
            (try? PublicBoundaryPolicy.correction($0, reservations: reservations)) != nil
        }.count
        if unavailable > 0 { issue = "部分窗口的系统信息不足，暂时无法确认其普通窗口身份。" }
        let split = management.map {
            splitWindows(windows, reservations: reservations, visibleAreas: visibleAreas, input: $0)
        }
        adjusted += split?.adjusted ?? 0
        for window in windows {
            guard split?.handled.contains(window.id) != true else { continue }
            guard !Task.isCancelled, preference.permits(preferenceRevision) else { break }
            guard window.presented, ordinary(window.element) else { continue }
            let declaredMinimum = minimum(window.element)
            var demand = windowDemands[window.id]?.demand ?? PublicBoundaryWindowMinimum(frame: window.frame)
            demand.observe(frame: window.frame, declared: declaredMinimum)
            rememberDemand(demand, window: window)
            let required = demand.minimum
            let correction: SurfaceRect?
            do { correction = try PublicBoundaryPolicy.correction(window.frame,
                reservations: reservations, minimum: required, visibleAreas: visibleAreas) }
            catch { unavailable += 1; issue = "此窗口的最小尺寸无法容纳在当前工作区域。"; continue }
            guard let target = correction else {
                refusedAdjustments.removeValue(forKey: window.id)
                continue
            }
            if let refused = refusedAdjustments[window.id], PublicBoundaryPolicy.close(refused.frame, window.frame),
               PublicBoundaryPolicy.close(refused.target, target) {
                unavailable += 1; issue = "应用未接受所需尺寸，可收起侧栏或稍后重试。"; continue
            }
            guard settable(window.element, from: window.frame, to: target) else {
                unavailable += 1; issue = "应用未允许调整这扇窗口。"; continue
            }
            do {
                if try adjust(window, to: target, clearing: reservations) { adjusted += 1 }
            } catch WindowWriteError.refused(let actual) {
                refusedAdjustments[window.id] = (actual, target)
                demand.observeRefusal(target: target, actual: actual)
                rememberDemand(demand, window: window)
                unavailable += 1; issue = "应用未接受窗口的位置或尺寸调整。"
            } catch { unavailable += 1; issue = error.localizedDescription }
        }
        let live = Set(windows.map(\.id))
        refusedAdjustments = refusedAdjustments.filter { live.contains($0.key) }
        let constraints: [PublicBoundaryThicknessConstraint]? = spaceSnapshotComplete && !Task.isCancelled && ordinaryDesktop()
            && !PanelResizePointer.otherDrag && preference.permits(currentPreferenceRevision)
            ? thicknessConstraints(for: reservations, visibleAreas: visibleAreas) : nil
        if constraints == nil { windowDemands = previousDemands }
        if unavailable == 0, let split, let problem = split.issue ?? ratioIssue {
            return report(problem, managed: adjusted, unavailable: 1, thicknessConstraints: constraints)
        }
        return report(unavailable > 0 ? "有 \(unavailable) 扇窗口未完成避让：\(issue ?? "应用未接受尺寸调整")" :
            "窗口避让已开启，本次调整 \(adjusted) 扇普通窗口。原生全屏不预留边缘。", managed: adjusted, unavailable: unavailable,
            thicknessConstraints: constraints)
    }

    private func rememberDemand(_ demand: PublicBoundaryWindowMinimum, window: Window) {
        windowDemands[window.id] = (demand.minimum.width > 1 || demand.minimum.height > 1)
            ? .init(pid: window.pid, launch: window.launch, number: window.number, demand: demand) : nil
    }

    private func thicknessConstraints(for reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect]) -> [PublicBoundaryThicknessConstraint] {
        reservations.compactMap { reservation in
            let proposals = windowDemands.compactMap { _, value -> PublicBoundaryThicknessConstraint? in
                let frame = value.demand.frame, area = reservation.screen
                let x = frame.x + frame.width / 2, y = frame.y + frame.height / 2
                guard x >= area.x && x < area.geometry.maxX && y >= area.y && y < area.geometry.maxY else { return nil }
                return PublicBoundaryPolicy.thicknessConstraint(for: frame, record: nil, reservation: reservation,
                    reservations: reservations, minimumWindowThickness: value.demand.minimumThickness(for: reservation.edge), visibleAreas: visibleAreas)
            }
            return proposals.min { $0.maximumThickness < $1.maximumThickness }
        }
    }

    private func report(_ message: String, managed: Int = 0, unavailable: Int? = nil,
                        thicknessConstraints: [PublicBoundaryThicknessConstraint]? = nil) -> PublicBoundaryReport {
        .init(managed: managed, message: message, needsFollowup: needsFollowup,
              unavailable: unavailable, thicknessConstraints: thicknessConstraints)
    }

    private func ordinaryDesktop() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let reading: MissionControlVisibilityProbe.Reading
        if let cached = desktopReading, now >= cached.endUptime, now - cached.startUptime < 0.12 {
            reading = cached
        } else { reading = desktopProbe.read(); desktopReading = reading }
        guard desktopGate.observe(reading, now: ProcessInfo.processInfo.systemUptime) else {
            return false
        }
        return true
    }

    private func desktopPauseMessage() -> String {
        desktopGate.visibility == .exposed
            ? "系统窗口总览已打开，结束后继续避让。"
            : "暂时无法确认系统窗口状态，已暂缓避让。"
    }

    private func adjust(_ window: Window, to target: SurfaceRect, heldLease: OrdinaryFileLease? = nil,
                        clearing reservations: [PublicBoundaryReservation] = []) throws -> Bool {
        guard preference.permits(currentPreferenceRevision), !Task.isCancelled else { return false }
        try verifyProcess(window.pid, launch: window.launch, bundle: window.bundle)
        guard ordinaryDesktop(), !PanelResizePointer.otherDrag,
              let current = frame(window.element), PublicBoundaryPolicy.close(current, window.frame),
              ordinary(window.element), liveSurfaceMatches(window) else { throw CocoaError(.featureUnsupported) }
        // Scope ownership to this live correction, not the window's lifetime.
        let lease = try heldLease ?? OrdinaryFileLease.forWindow(NativeSpaceWindow(pid: window.pid, birth: window.launch, number: window.number))
        defer { withExtendedLifetime(lease) {} }
        let phases = PublicBoundaryRecord(pid: window.pid, launch: window.launch, window: window.number,
            bundle: window.bundle, original: current, applied: target,
            pendingFrames: PublicBoundaryPolicy.writePlan(from: current, to: target).frames)
        try write(window.element, target, expectedCurrent: current)
        guard ordinaryDesktop(), let actual = frame(window.element), ordinary(window.element),
              let surface = liveGeometry(window.number), surface.pid == window.pid,
              (try? OrdinaryProcessImage.read(window.pid).launch) == window.launch else { throw WindowWriteError.inaccessible }
        if surface.isPublishing(phases, axFrame: actual) {
            needsFollowup = true
            return false
        }
        guard surface.presentsWindow(at: actual), ordinaryDesktop() else { throw WindowWriteError.inaccessible }
        guard PublicBoundarySurface.acceptsAdjustment(actual, to: target, clearing: reservations) else {
            throw WindowWriteError.refused(actual)
        }
        refusedAdjustments[window.id] = nil
        return true
    }

    private func liveGeometry(_ number: UInt32) -> PublicBoundarySurface? {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
              rows.count == 1, let row = rows.first,
              (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number,
              (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid > 0,
              let values = row[kCGWindowBounds as String] as? [String: Any],
              let rectangle = CGRect(dictionaryRepresentation: values as CFDictionary) else { return nil }
        let frame = SurfaceRect(x: rectangle.minX, y: rectangle.minY, width: rectangle.width, height: rectangle.height)
        guard frame.geometry.isValid else { return nil }
        return .init(pid: pid, number: number, frame: frame,
                     onScreen: (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true)
    }

    private func verifyProcess(_ pid: Int32, launch: UInt64, bundle: String) throws {
        // Boundary correction writes a live AX window; it does not load code or
        // execute the target app. A third-party app's signing policy is not a
        // product permission. Preserve PID/birth/bundle/executable identity.
        let before = try OrdinaryProcessImage.read(pid)
        guard before.launch == launch, let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated, app.activationPolicy == .regular, app.bundleIdentifier == bundle,
              app.executableURL?.resolvingSymlinksInPath() == before.executable,
              try OrdinaryProcessImage.read(pid) == before else { throw WindowWriteError.inaccessible }
    }

    private func liveSurfaceMatches(_ window: Window) -> Bool {
        guard let surface = liveGeometry(window.number), surface.pid == window.pid else { return false }
        return surface.presentsWindow(at: window.frame)
    }

    private func snapshot(_ processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], includePairs: Bool) -> [Window] {
        spaceSnapshotComplete = false
        unmatchedVisibleFrames = []
        guard let raw = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let surfaces: [PublicBoundarySurface] = raw.compactMap { row in
            guard (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rectangle = CGRect(dictionaryRepresentation: bounds as CFDictionary), rectangle.width > 0, rectangle.height > 0 else { return nil }
            return .init(pid: pid, number: number, frame: .init(x: rectangle.minX, y: rectangle.minY, width: rectangle.width, height: rectangle.height),
                         onScreen: (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true)
        }
        // Only a new WindowServer inventory may release an absent/offscreen
        // window's demand. An unreadable inventory leaves the old budget held.
        spaceSnapshotComplete = true
        windowDemands = windowDemands.filter { _, value in
            guard let row = raw.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == value.number }) else { return false }
            // A missing bound, owner or visibility field is an unreadable
            // window, not a newly freed desktop. Preserve its last demand.
            if let owner = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, owner != value.pid { return false }
            return (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue != false
        }
        let byOwner = Dictionary(grouping: surfaces, by: \.pid)
        var result: [Window] = []
        for process in processes {
            if Task.isCancelled || !preference.permits(currentPreferenceRevision) { spaceSnapshotComplete = false; break }
            let owned = byOwner[process.pid] ?? []
            guard PublicBoundarySurface.needsInventory(owned, adjusting: !reservations.isEmpty,
                recovering: false) else { continue }
            guard let birth = try? OrdinaryProcessImage.read(process.pid).launch else {
                if includePairs { unmatchedVisibleFrames += owned.filter(\.onScreen).map(\.frame) }
                continue
            }
            windowDemands = windowDemands.filter { $0.value.pid != process.pid || $0.value.launch == birth }
            let app = AXUIElementCreateApplication(process.pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            guard let elements = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else {
                unmatchedVisibleFrames += owned.filter { $0.onScreen }.map(\.frame); continue
            }
            var used = Set<UInt32>()
            var outstanding = Set(windowDemands.values.filter { $0.pid == process.pid && $0.launch == birth }.map(\.number))
            for (index, element) in elements.enumerated() {
                if Task.isCancelled || !preference.permits(currentPreferenceRevision) { spaceSnapshotComplete = false; break }
                if index >= 128, outstanding.isEmpty { break }
                AXUIElementSetMessagingTimeout(element, 0.15)
                let number = windowNumber(element)
                if index >= 128, number > 0, !outstanding.contains(number) { continue }
                outstanding.remove(number)
                guard let rectangle = frame(element) else { continue }
                // Geometry alone is ambiguous for two stacked browser windows.
                // Use the window's real AX number first; retain a unique geometry
                // fallback for apps which cannot expose that read-only attribute.
                let candidates = number > 0 ? owned.filter { $0.number == number }
                    : owned.filter { PublicBoundaryPolicy.close($0.frame, rectangle, tolerance: 2) }
                guard candidates.count == 1, let candidate = candidates.first else { continue }
                let matchedID = "\(process.pid):\(birth):\(candidate.number)"
                if index >= 128, windowDemands[matchedID] == nil { continue }
                guard (includePairs && candidate.onScreen && reservations.contains(where: {
                    $0.affectsSplit(rectangle) || $0.affectsSplit(candidate.frame)
                }))
                        || candidate.needsDetails(axFrame: rectangle, reservations: reservations,
                    recovering: windowDemands[matchedID] != nil) else {
                    used.insert(candidate.number)
                    continue
                }
                let fullscreen = (attribute(element, "AXFullScreen") as? Bool) == true
                if fullscreen { windowDemands[matchedID] = nil }
                let subrole = attribute(element, kAXSubroleAttribute) as? String
                if includePairs && subrole == nil && !fullscreen { continue }
                if subrole != kAXStandardWindowSubrole || fullscreen {
                    used.insert(candidate.number); continue
                }
                guard ordinary(element), used.insert(candidate.number).inserted else { continue }
                result.append(.init(pid: process.pid, launch: birth, number: candidate.number, bundle: process.bundle,
                    element: element, frame: rectangle, compositorFrame: candidate.frame,
                    presented: candidate.presentsWindow(at: rectangle)))
            }
            unmatchedVisibleFrames += owned.filter { $0.onScreen && !used.contains($0.number) }.map(\.frame)
        }
        return result
    }

    private func windowNumber(_ element: AXUIElement) -> UInt32 {
        if let number = attribute(element, "AXWindowNumber") as? NSNumber,
           let value = UInt32(exactly: number.int64Value), value > 0 { return value }
        return NPReadAXWindowNumber(element)
    }

    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    private func ordinary(_ element: AXUIElement) -> Bool {
        guard attribute(element, kAXRoleAttribute) as? String == kAXWindowRole,
              attribute(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              (attribute(element, "AXFullScreen") as? Bool) == false else { return false }
        return (attribute(element, kAXMinimizedAttribute) as? Bool) == false
    }
    private func settable(_ element: AXUIElement, from: SurfaceRect, to: SurfaceRect) -> Bool {
        var position = DarwinBoolean(false), size = DarwinBoolean(false)
        let canPosition = (from.x == to.x && from.y == to.y) ||
            (AXUIElementIsAttributeSettable(element, kAXPositionAttribute as CFString, &position) == .success && position.boolValue)
        let canSize = (from.width == to.width && from.height == to.height) ||
            (AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &size) == .success && size.boolValue)
        return canPosition && canSize
    }
    private func frame(_ element: AXUIElement) -> SurfaceRect? {
        guard let p = attribute(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        let result = SurfaceRect(x: point.x, y: point.y, width: size.width, height: size.height)
        return result.geometry.isValid ? result : nil
    }
    private func minimum(_ element: AXUIElement) -> SurfaceRect? {
        guard let value = attribute(element, "AXMinSize"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        // A window may only constrain one axis. Let the observation policy
        // validate each value separately and distinguish zero from no reading.
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return .init(width: size.width, height: size.height)
    }
    private enum WindowWriteError: LocalizedError {
        case inaccessible, refused(SurfaceRect), desktopUnavailable
        var errorDescription: String? {
            switch self {
            case .inaccessible: "窗口暂不可访问，等待应用重新提供窗口信息。"
            case .refused: "应用未接受窗口的位置或尺寸调整。"
            case .desktopUnavailable: "系统窗口状态正在变化，已暂缓窗口调整。"
            }
        }
    }

    private func write(_ element: AXUIElement, _ rect: SurfaceRect, expectedCurrent: SurfaceRect) throws {
        func set(_ attribute: String, _ value: AXValue?) throws {
            guard let value else { throw WindowWriteError.inaccessible }
            guard ordinary(element), ordinaryDesktop(), !PanelResizePointer.otherDrag,
                  !Task.isCancelled, preference.permits(currentPreferenceRevision)
            else { throw WindowWriteError.desktopUnavailable }
            // A busy/unresponsive AX server is retryable. Only a successful
            // setter followed by a different AX/CG-confirmed frame establishes
            // an application clamp. Later geometry changes reconsider it.
            guard AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success else {
                throw WindowWriteError.inaccessible
            }
        }
        func position(_ frame: SurfaceRect) throws {
            var point = CGPoint(x: frame.x, y: frame.y)
            try set(kAXPositionAttribute, AXValueCreate(.cgPoint, &point))
        }
        guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
        guard let current = frame(element) else { throw WindowWriteError.inaccessible }
        guard PublicBoundaryPolicy.close(current, expectedCurrent) else { throw WindowWriteError.desktopUnavailable }
        let beforeSize = PublicBoundaryPolicy.writePlan(from: expectedCurrent, to: rect).beforeSize
        if beforeSize != expectedCurrent {
            try position(beforeSize)
            guard let moved = frame(element), PublicBoundaryPolicy.close(moved, beforeSize) else {
                throw WindowWriteError.inaccessible
            }
        }
        if current.width != rect.width || current.height != rect.height {
            var size = CGSize(width: rect.width, height: rect.height)
            try set(kAXSizeAttribute, AXValueCreate(.cgSize, &size))
        }
        guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
        guard let afterSize = frame(element) else { throw WindowWriteError.inaccessible }
        if afterSize.x != rect.x || afterSize.y != rect.y { try position(rect) }
    }
}

extension PublicBoundaryReservation {
    // Ownership controls where we can move a window. An obstruction on the
    // other side of a display seam can still prevent this pair from tiling.
    func affectsSplit(_ frame: SurfaceRect) -> Bool {
        ownsCenter(of: frame) || ordinary.geometry.intersection(frame.geometry) != nil
    }

    fileprivate func ownsCenter(of frame: SurfaceRect) -> Bool {
        let x = frame.x + frame.width / 2, y = frame.y + frame.height / 2
        return x >= screen.x && x < screen.geometry.maxX && y >= screen.y && y < screen.geometry.maxY
    }
}

// Space management is a mode of the existing single AX writer. It has no
// focus, ordering, hiding, desktop-switching or window-creation operations.
private extension PublicBoundaryWorker {
    struct SplitResult {
        var handled = Set<String>()
        var adjusted = 0
        var issue: String?
    }

    private func splitWindows(_ windows: [Window], reservations: [PublicBoundaryReservation],
                      visibleAreas: [SurfaceRect], input: SpaceManagementInput) -> SplitResult {
        var result = SplitResult()
        guard spaceSnapshotComplete else { return result }
        sessions = sessions.filter { id, _ in reservations.contains { $0.displayID == id } }
        let live = Set(windows.map(\.id))
        fixedWindows = fixedWindows.filter { live.contains($0.key) }
        for reservation in reservations {
            guard preference.permits(currentPreferenceRevision), !Task.isCancelled else { break }
            let id = reservation.displayID
            let group = windows.filter {
                reservation.affectsSplit($0.frame) || reservation.affectsSplit($0.compositorFrame)
            }
            // Do not tile a guessed pair through an unreadable third window,
            // a stale compositor frame or a window spanning two displays.
            guard !unmatchedVisibleFrames.contains(where: { reservation.affectsSplit($0) }),
                  group.allSatisfy({ window in
                      reservation.ownsCenter(of: window.frame) && window.presented && !visibleAreas.contains { area in
                          area != reservation.usable && (area.geometry.intersection(window.frame.geometry) != nil ||
                              area.geometry.intersection(window.compositorFrame.geometry) != nil)
                      }
                  }) else {
                if input.drag != nil { needsFollowup = true }
                continue
            }

            let members = group.compactMap { window -> SpaceManagementMember? in
                let size: SpaceManagementLayout.Size
                if group.count == 2 {
                    var writable = DarwinBoolean(false)
                    guard AXUIElementIsAttributeSettable(window.element, kAXSizeAttribute as CFString,
                        &writable) == .success else { return nil }
                    let writableSize = writable.boolValue
                    if let refusal = fixedWindows[window.id], !refusal.applies(to: window.frame) {
                        fixedWindows[window.id] = nil
                    }
                    let resizable = writableSize && fixedWindows[window.id] == nil
                    var demand = windowDemands[window.id]?.demand ?? .init(frame: window.frame)
                    demand.observe(frame: window.frame, declared: minimum(window.element))
                    rememberDemand(demand, window: window)
                    size = resizable ? .flexible(minimum: demand.minimum) : .fixed(window.frame)
                } else {
                    // Keep arrival order without querying sizing capabilities.
                    size = .fixed(window.frame)
                }
                return .init(id: window.id, bundle: window.bundle, number: window.number, frame: window.frame, size: size)
            }
            // An unreadable AX capability is neither a fixed window nor a
            // declared minimum. Leave the pair intact for the next observation.
            guard members.count == group.count else { continue }
            var session = sessions[id] ?? SpaceManagementSession()
            defer { sessions[id] = session }
            let decision = session.propose(members, area: reservation.ordinary, displacedRail: reservation.displacedRail, drag: input.drag,
                now: ProcessInfo.processInfo.systemUptime) { pair in
                    do { return try ratios.ratio(for: pair) }
                    catch { ratioIssue = "无法读取分屏比例。已保留原文件，暂用均分。"; return 0.5 }
                }
            switch decision {
            case .edgesOnly: continue
            case .noRoom:
                result.issue = "两扇窗口的最小尺寸超出可用区域，已保留窗口并仅做侧栏避让。"
            case .refused:
                result.issue = "应用未接受分屏，已暂停该组合的调整。"
            case .split(let plan):
                if plan.awaitingPeer {
                    result.handled.formUnion([plan.first.id, plan.second.id])
                    needsFollowup = true
                    continue
                }
                guard let a = group.first(where: { $0.id == plan.first.id }),
                      let b = group.first(where: { $0.id == plan.second.id }) else { continue }
                do {
                    let settled = try applySplit(plan, a, b, result: &result)
                    result.handled.formUnion([a.id, b.id])
                    guard settled, preference.permits(currentPreferenceRevision), !Task.isCancelled,
                          let ratio = session.confirm(plan) else { continue }
                    do { try ratios.save(ratio, for: plan.pair); ratioIssue = nil }
                    catch { ratioIssue = "已调整窗口，但无法保存这组分屏比例。" }
                } catch WindowWriteError.refused {
                    // A fresh observation re-plans around the measured size.
                    // Suppress this exact rejected request if nothing changed.
                    session.decline(plan)
                    needsFollowup = true
                    result.issue = "应用限制了窗口尺寸，将按实际大小分屏。"
                } catch {
                    result.issue = "暂时无法确认两扇窗口的分屏位置，已保留侧栏避让。"
                }
            }
        }
        return result
    }

    private func applySplit(_ plan: SpaceManagementSession.Plan, _ a: Window, _ b: Window,
                    result: inout SplitResult) throws -> Bool {
        let targets = [(a, plan.layout.first), (b, plan.layout.second)]
        let work = targets.filter { window, target in
            !PublicBoundarySurface.acceptsAdjustment(window.frame, to: target, clearing: lastReservations) ||
                plan.layout.workArea.geometry.intersection(window.frame.geometry) != window.frame.geometry
        }
        guard !work.isEmpty else { return true }
        // Preflight both members before shrinking either. Hold both non-blocking
        // leases until the last readback. Shrink before moving the shared edge.
        guard work.allSatisfy({ settable($0.0.element, from: $0.0.frame, to: $0.1) }) else {
            throw WindowWriteError.inaccessible
        }
        let leases = try targets.map { window, _ in
            try OrdinaryFileLease.forWindow(NativeSpaceWindow(pid: window.pid, birth: window.launch, number: window.number))
        }
        defer { withExtendedLifetime(leases) {} }
        let ordered = work.sorted { lhs, rhs in
            func delta(_ entry: (Window, SurfaceRect)) -> Double {
                entry.1.width * entry.1.height - entry.0.frame.width * entry.0.frame.height
            }
            return delta(lhs) < delta(rhs)
        }
        var expected = [a.id: a.frame, b.id: b.frame]
        for (window, target) in ordered {
            let peer = window.id == a.id ? b : a
            guard let peerFrame = expected[peer.id], stillPresented(peer, at: peerFrame) else {
                throw WindowWriteError.inaccessible
            }
            do {
                guard try adjust(window, to: target, heldLease: leases[window.id == a.id ? 0 : 1]) else {
                    return false
                }
                guard let actual = frame(window.element) else { throw WindowWriteError.inaccessible }
                guard PublicBoundarySurface.acceptsAdjustment(actual, to: target, clearing: lastReservations),
                      plan.layout.workArea.geometry.intersection(actual.geometry) == actual.geometry else {
                    throw WindowWriteError.refused(actual)
                }
                result.adjusted += 1
                expected[window.id] = target
            } catch WindowWriteError.refused(let actual) {
                var demand = windowDemands[window.id]?.demand ?? .init(frame: window.frame)
                demand.observeRefusal(target: target, actual: actual)
                rememberDemand(demand, window: window)
                fixedWindows[window.id] = SplitGrowthRefusal(target: target, actual: actual)
                throw WindowWriteError.refused(actual)
            }
        }
        return stillPresented(a, at: plan.layout.first) && stillPresented(b, at: plan.layout.second)
    }

    private func stillPresented(_ window: Window, at expected: SurfaceRect) -> Bool {
        guard preference.permits(currentPreferenceRevision), !Task.isCancelled,
              !PanelResizePointer.otherDrag, ordinaryDesktop(), ordinary(window.element),
              let actual = frame(window.element), PublicBoundaryPolicy.close(actual, expected),
              let surface = liveGeometry(window.number), surface.pid == window.pid,
              surface.presentsWindow(at: actual) else { return false }
        return (try? OrdinaryProcessImage.read(window.pid).launch) == window.launch
    }
}
