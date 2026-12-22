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
private func isUnredirectedBoundaryPath(_ url: URL) -> Bool {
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
        let primary: Bool
    }
    private var placements = [String: Placement]()
    private(set) var fullscreenDisplays: Set<String> = []
    private(set) var unavailableDisplays: Set<String> = []

    mutating func commit(_ frames: [String: SurfaceRect], screens: [ScreenGeometry],
                         configuration: HostConfiguration, fullscreenDisplays: Set<String>,
                         unavailableDisplays: Set<String> = []) {
        self.fullscreenDisplays = fullscreenDisplays
        self.unavailableDisplays = unavailableDisplays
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
            placements[id] = Placement(screen: screen, edge: edge, frame: frame, primary: id == primary)
        }
    }

    func reservations(configuration: HostConfiguration, screens: [ScreenGeometry]) throws -> [PublicBoundaryReservation] {
        let primary = screens.first { $0.id == configuration.preferredDisplayID }?.id ?? screens.first?.id
        let frames = placements.filter { id, value in
            screens.contains(value.screen) && value.primary == (id == primary)
                && value.edge == (configuration.displays[id]?.edge ?? configuration.edge)
        }.mapValues(\.frame)
        return try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens,
            presentationFrames: frames, fullscreenDisplays: fullscreenDisplays, unavailableDisplays: unavailableDisplays)
    }
}

/// The public Host's boundary service. No Spaces engine or tiling coordinator is
/// constructed. Permission requests are explicit actions in the sole main window.
@Observable @MainActor
public final class PublicBoundaryAvoidance {
    public private(set) var enabled = true
    public private(set) var needsPermission = false
    // A refusal may belong to Sparkle or an ordinary quit. The caller
    // supplies the action, and settings retains the ordinary quit guidance.
    private struct Notice: Equatable {
        let text: String
        var summary: String?
    }
    private var notice = Notice(text: "为侧栏留出桌面边缘；可在这里关闭。")
    public var recoverySummary: String? { recoveringAfterQuit ? notice.summary : nil }
    public private(set) var status: String {
        get { notice.text }
        set { notice = Notice(text: newValue) }
    }
    public private(set) var managedCount = 0
    public private(set) var pendingRecoveryCount = 0
    public private(set) var recoveringAfterQuit = false
    public private(set) var adjustmentIssue: String?
    public var actionableAdjustmentIssue: String? {
        enabled && !needsPermission && !recoveringAfterQuit ? adjustmentIssue : nil
    }
    @ObservationIgnored private weak var host: HostSession?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let worker: any PublicBoundaryWorking
    private var preferenceIssue: String?
    private var preferenceSaveIssue: String?
    public var settingsIssue: String? { preferenceSaveIssue ?? preferenceIssue }
    @ObservationIgnored private var finishing = false
    @ObservationIgnored var stageOwnsWindows: @MainActor () -> Bool = { false }
    @ObservationIgnored private var yieldingToStage = false
    @ObservationIgnored private var stageReserved = false
    @ObservationIgnored private var restoringAfterFailedStage = false
    private struct RefreshInput {
        let processes: [PublicBoundaryProcess]
        let reservations: [PublicBoundaryReservation]
        let visibleAreas: [SurfaceRect]
        let trusted: Bool
    }
    @ObservationIgnored private var queuedRefresh: RefreshInput?
    @ObservationIgnored private var activeTick: Task<PublicBoundaryReport, Never>?

    /// Wait for the specific outstanding tick before restoring its journal.
    /// Keep new ticks out until the group has released native ownership.
    func reserveForStage() async -> Bool {
        await reserveForStage(processes: processes(), visibleAreas: visibleAreas(SystemScreens.geometry()),
                              trusted: AXIsProcessTrusted())
    }

    func reserveForStage(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect], trusted: Bool) async -> Bool {
        guard !finishing, !yieldingToStage, !recoveringAfterQuit else { return false }
        if stageReserved { return true }
        guard !stageOwnsWindows() else { return false }
        let attempt = recoveryAttempt
        yieldingToStage = true
        defer { yieldingToStage = false }
        _ = await activeTick?.value
        guard !finishing, !recoveringAfterQuit, recoveryAttempt == attempt, !stageOwnsWindows() else { return false }
        let report = await worker.finish(processes: processes, visibleAreas: visibleAreas,
            preferenceRevision: preferenceRevision, trusted: trusted)
        guard !finishing, !recoveringAfterQuit, recoveryAttempt == attempt, !stageOwnsWindows() else { return false }
        apply(report)
        stageReserved = report.pending == 0 && !report.recoveryBlocked
        // A rejected handoff still put the worker into recovery mode. Complete
        // that restoration before returning to the user's avoidance preference.
        restoringAfterFailedStage = !stageReserved
        if restoringAfterFailedStage { scheduleRefresh(immediate: true) }
        return stageReserved
    }

    func resumeAfterStage() {
        guard stageReserved else { return }
        stageReserved = false
        // R4 borrowed this service for an explicit group action, not a quit.
        // Resume its previous preference only after native ownership is returned.
        // An actual pending quit remains restoration-only.
        if !recoveringAfterQuit {
            preferenceRevision += 1
            scheduleRefresh(immediate: true)
        }
    }

    @ObservationIgnored private var finishCompleted = false
    @ObservationIgnored private var preferenceRevision: UInt64 = 0
    @ObservationIgnored private var recoveryAttempt: UInt64 = 0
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
        guard enabled, !needsPermission, !recoveringAfterQuit,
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
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let data = try Data(contentsOf: file)
                guard data.count <= 4096 else { throw CocoaError(.fileReadCorruptFile) }
                let saved = try JSONDecoder().decode(Preferences.self, from: data)
                guard saved.format == 1 else { throw CocoaError(.fileReadCorruptFile) }
                enabled = saved.enabled
            } catch { preferenceIssue = "无法读取窗口避让设置，原文件已保留。"; status = preferenceIssue! }
        } else {
            let legacy = support.deletingLastPathComponent().appendingPathComponent("WorkRect/management.json")
            if FileManager.default.fileExists(atPath: legacy.path) {
                do {
                    guard isUnredirectedBoundaryPath(legacy), isUnredirectedBoundaryPath(directory) else {
                        throw CocoaError(.fileReadNoPermission)
                    }
                    if let selected = try PublicBoundaryPolicy.legacyEnabled(from: Data(contentsOf: legacy)) {
                        enabled = selected
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                                attributes: [.posixPermissions: 0o700])
                        try JSONEncoder().encode(Preferences(enabled: selected, migratedFrom: "WorkRect/management.json"))
                            .write(to: file, options: .atomic)
                    }
                } catch { preferenceIssue = "旧版窗口设置无法迁移，原文件已保留。请在这里重新选择避让设置。"; status = preferenceIssue! }
            }
        }
    }

    public func start(host: HostSession) {
        guard timer == nil else { return }
        finishing = false
        finishCompleted = false
        self.host = host
        observation.changed = { [weak self] in self?.scheduleRefresh() }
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

    /// Called after the cancelled termination's accepted work has finished.
    /// Reopen settings and observation, while retaining restoration-only mode
    /// until the user explicitly changes the avoidance setting.
    public func resumeAfterCancelledQuit() {
        guard finishCompleted, let host else { return }
        start(host: host)
    }

    public func setEnabled(_ value: Bool) {
        guard !finishing else { return }
        do {
            guard isUnredirectedBoundaryPath(directory) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(Preferences(enabled: value)).write(to: directory.appendingPathComponent("preferences.json"), options: .atomic)
            enabled = value; preferenceIssue = nil; preferenceSaveIssue = nil
            adjustmentIssue = nil
            // This is the only operation that resumes avoidance after an
            // interrupted quit. A background retry must not change a preference.
            preferenceRevision += 1
            recoveringAfterQuit = false
            worker.setPreference(enabled: value, revision: preferenceRevision)
            if !value { observation.stop(); replaceThicknessConstraints([]) }
            scheduleRefresh(immediate: true)
        } catch {
            let issue = "无法保存避让设置，当前设置未更改。"
            preferenceSaveIssue = issue
            status = issue
        }
    }

    public func requestPermission() {
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        refreshPermissions()
    }

    public func refreshPermissions() {
        needsPermission = !AXIsProcessTrusted() && (enabled || pendingRecoveryCount > 0)
        if needsPermission { replaceThicknessConstraints([]) }
        scheduleRefresh(immediate: true)
    }

    /// An explicit retry may reconsider an application's earlier size refusal.
    /// It never discards its original frame, rewrites a preference, or resumes
    /// avoidance while the Host is still restoring windows after a failed quit.
    public func retryAdjustments() async {
        guard enabled, !finishing, !recoveringAfterQuit else { return }
        let revision = preferenceRevision
        await worker.retryAdjustments()
        guard enabled, !finishing, !recoveringAfterQuit, revision == preferenceRevision else { return }
        scheduleRefresh(immediate: true)
    }

    /// An unreserved neighbour still owns part of a spanning window. Losing
    /// it invalidates the AX pass even when no docked edge changed thickness.
    /// Movement along an edge alone should not trigger another adjustment.
    public func configurationChanged(screens: [ScreenGeometry]) {
        guard !finishing, let host,
              let next = try? presentation.reservations(configuration: host.configuration, screens: screens) else { return }
        let areas = visibleAreas(screens)
        guard next != observedReservations || areas != observedVisibleAreas else { return }
        observedReservations = next
        observedVisibleAreas = areas
        if refreshInProgress, enabled, !recoveringAfterQuit {
            worker.setPreference(enabled: false, revision: preferenceRevision)
        }
        scheduleRefresh()
    }

    /// Committed ordinary-panel frames, in AppKit global points. Fullscreen
    /// overlays never acquire a desktop reservation or replace a saved width.
    public func setPresentationFrames(_ frames: [String: SurfaceRect], screens: [ScreenGeometry],
                                      fullscreenDisplays: Set<String> = [], unavailableDisplays: Set<String> = []) {
        guard !finishing, let host else { return }
        presentation.commit(frames, screens: screens, configuration: host.configuration,
            fullscreenDisplays: fullscreenDisplays, unavailableDisplays: unavailableDisplays)
        configurationChanged(screens: screens)
    }

    func updatePresentationFrame(_ frame: SurfaceRect, on display: String, screens: [ScreenGeometry]) {
        setPresentationFrames([display: frame], screens: screens, fullscreenDisplays: presentation.fullscreenDisplays,
            unavailableDisplays: presentation.unavailableDisplays.subtracting([display]))
    }

    /// The last work area selected by the committed presentation path, in
    /// Accessibility coordinates. Reading this never publishes preview frames.
    public func committedWorkArea(on display: String) -> SurfaceRect? {
        observedReservations?.first { $0.displayID == display }?.ordinary
    }

    private func scheduleRefresh(immediate: Bool = false, settling: Bool = false) {
        guard !finishing else { return }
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
        guard !finishing, !yieldingToStage, !stageReserved, !stageOwnsWindows(), let host else { return }
        if let preferenceIssue, !recoveringAfterQuit { status = preferenceIssue; return }
        if refreshInProgress { refreshRequested = true; return }
        refreshInProgress = true
        defer { refreshInProgress = false }
        repeat {
            refreshRequested = false
            do {
                let screens = SystemScreens.geometry()
                // Keep one reservation per docked display; the worker applies each to windows on that screen.
                let reservations = try presentation.reservations(configuration: host.configuration, screens: screens)
                observedReservations = reservations
                observedVisibleAreas = visibleAreas(screens)
                let trusted = AXIsProcessTrusted()
                let applications = trusted ? processes() : []
                if enabled || pendingRecoveryCount > 0 { observation.update(processes: applications, trusted: trusted) }
                else { observation.stop() }
                await refresh(processes: applications, reservations: reservations, visibleAreas: observedVisibleAreas, trusted: trusted)
            } catch { status = error.localizedDescription }
        } while refreshRequested && !finishing && !Task.isCancelled
    }

    func refresh(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect], trusted: Bool) async {
        guard !finishing, !yieldingToStage, !stageReserved, !stageOwnsWindows() else { return }
        // A display can disappear while AX is returning. Coalesce to the last
        // request, without issuing concurrent writes or awaiting our own tick.
        if activeTick != nil {
            queuedRefresh = .init(processes: processes, reservations: reservations,
                                  visibleAreas: visibleAreas, trusted: trusted)
            return
        }
        // The injected worker path has no Host presenter. Production receives
        // this identity from configurationChanged and the refresh snapshot.
        if host == nil {
            observedReservations = reservations
            observedVisibleAreas = visibleAreas
        }
        let revision = preferenceRevision
        let attempt = recoveryAttempt
        let active = enabled && !recoveringAfterQuit && !restoringAfterFailedStage
        worker.setPreference(enabled: active, revision: revision)
        let tick = Task { [worker] in
            await worker.tick(processes: processes, reservations: reservations, visibleAreas: visibleAreas,
                enabled: active, preferenceRevision: revision, trusted: trusted)
        }
        activeTick = tick
        let report = await tick.value
        activeTick = nil
        if let next = queuedRefresh {
            queuedRefresh = nil
            guard recoveryAttempt == attempt, preferenceRevision == revision else { return }
            await refresh(processes: next.processes, reservations: next.reservations,
                          visibleAreas: next.visibleAreas, trusted: next.trusted)
            return
        }
        guard !finishing, !yieldingToStage, !stageReserved, !stageOwnsWindows(),
              preferenceRevision == revision, recoveryAttempt == attempt, observedVisibleAreas == visibleAreas else { return }
        needsPermission = !trusted && ((enabled && !recoveringAfterQuit) || report.pending > 0)
        apply(report)
        if !enabled || !trusted || recoveringAfterQuit { replaceThicknessConstraints([]) }
        else if observedReservations == reservations, let values = report.thicknessConstraints {
            // An older AX pass must not constrain a new edge or display setup.
            replaceThicknessConstraints(values)
        }
        if restoringAfterFailedStage && report.pending == 0 && !report.recoveryBlocked {
            restoringAfterFailedStage = false
            preferenceRevision += 1
            scheduleRefresh(immediate: true)
        } else if report.needsFollowup && scheduledRefresh == nil && !refreshRequested { scheduleRefresh(settling: true) }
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
        managedCount = report.managed; pendingRecoveryCount = report.pending
        if let unavailable = report.unavailable {
            adjustmentIssue = unavailable > 0 ? report.message : nil
        }
        if report.recoveryBlocked && enabled && !recoveringAfterQuit { adjustmentIssue = report.message }
        if recoveringAfterQuit {
            let pending = report.pending > 0 || report.recoveryBlocked
            let summary = pending ? "正在恢复窗口。已恢复窗口保持原位。" + report.message : "窗口已恢复。"
            notice = Notice(text: summary + (pending ? "稍后请重试退出 Nearpane。" : "请重试退出 Nearpane。"),
                            summary: summary)
        } else { status = report.message }
    }

    /// False means the durable recovery journal still contains windows that
    /// could not be restored. The Host must retain its termination recovery UI.
    public func finish() async -> Bool {
        await finish(processes: processes(), visibleAreas: visibleAreas(SystemScreens.geometry()), trusted: AXIsProcessTrusted())
    }

    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect], trusted: Bool) async -> Bool {
        guard !finishing else { return finishCompleted }
        finishing = true
        finishCompleted = false
        recoveryAttempt += 1
        recoveringAfterQuit = true
        restoringAfterFailedStage = false
        replaceThicknessConstraints([])
        worker.setPreference(enabled: false, revision: preferenceRevision)
        timer?.cancel(); timer = nil
        scheduledRefresh?.cancel(); scheduledRefresh = nil
        observation.stop()
        _ = await activeTick?.value
        let report = await worker.finish(processes: processes, visibleAreas: visibleAreas,
            preferenceRevision: preferenceRevision, trusted: trusted)
        needsPermission = !trusted && report.pending > 0 && !report.recoveryBlocked
        apply(report)
        if report.pending > 0 || report.recoveryBlocked {
            // Continue restoration only. Previously restored windows must not
            // be adjusted again while another window is temporarily unreadable.
            finishing = false
            if let host { start(host: host) }
            return false
        }
        finishCompleted = true
        return true
    }
}

struct PublicBoundaryProcess: Sendable { let pid: Int32; let bundle: String }
struct PublicBoundaryReport: Sendable {
    let managed: Int
    let pending: Int
    let message: String
    var recoveryBlocked = false
    var needsFollowup = false
    // nil means this was a pause/recovery report, not a completed adjustment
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
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) async -> PublicBoundaryReport
    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) async -> PublicBoundaryReport
}

extension PublicBoundaryWorking {
    nonisolated func setPreference(enabled: Bool, revision: UInt64) {}
    func retryAdjustments() async {}
}

/// The actor performs bounded synchronous AX calls. A small shared intent value
/// lets an explicit disable interrupt a queued batch before its next write,
/// without waiting for every other application in that batch to respond.
private final class PublicBoundaryPreferenceSignal: @unchecked Sendable {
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

/// An actor-side fence also rejects refreshes queued before the quit attempt.
/// Only a newer explicit setting change can clear this session's recovery mode.
struct PublicBoundaryRecoveryGate: Sendable {
    private var latestPreferenceRevision: UInt64 = 0
    private var recoveryRevision: UInt64?

    mutating func beginRecovery(preferenceRevision: UInt64) {
        latestPreferenceRevision = max(latestPreferenceRevision, preferenceRevision)
        recoveryRevision = latestPreferenceRevision
    }

    mutating func allowsAdjustment(enabled: Bool, preferenceRevision: UInt64) -> Bool? {
        guard preferenceRevision >= latestPreferenceRevision else { return nil }
        latestPreferenceRevision = preferenceRevision
        if let recoveryRevision, preferenceRevision > recoveryRevision { self.recoveryRevision = nil }
        return enabled && recoveryRevision == nil
    }
}

enum PublicBoundaryRecoveryReason: CaseIterable, Equatable, Sendable {
    case inaccessible, fullscreen, identityUnavailable, screenUnavailable, writeFailed, readbackUnavailable, geometryRefused, desktopUnavailable, geometryUnsettled

    func message(count: Int) -> String {
        switch self {
        case .inaccessible: "有 \(count) 个窗口暂不可访问，等待应用重新提供窗口信息。"
        case .fullscreen: "有 \(count) 个窗口仍在原生全屏，请先退出这些窗口的全屏状态。"
        case .identityUnavailable: "有 \(count) 个窗口暂时无法确认恢复条件，恢复记录已保留。"
        case .screenUnavailable: "当前没有可用的显示器工作区，连接显示器后会继续恢复。"
        case .writeFailed: "应用未接受 \(count) 个窗口的恢复操作，稍后会自动重试。"
        case .readbackUnavailable: "有 \(count) 个窗口的恢复结果暂无法确认，恢复记录已保留。"
        case .geometryRefused: "应用限制了 \(count) 个窗口的位置或尺寸，尚未恢复到原位。"
        case .desktopUnavailable: "等待系统窗口总览结束或窗口状态稳定后继续恢复。"
        case .geometryUnsettled: "有 \(count) 个窗口的位置仍在变化，稳定后继续恢复。"
        }
    }
}

/// Only on-screen windows can receive a new adjustment. Recovery still
/// needs an AX inventory when a window has no WindowServer row at all.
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
    private struct Journal: Codable { var format = 1; var windows: [PublicBoundaryRecord] }
    private struct Window {
        let pid: Int32, launch: UInt64, number: UInt32, bundle: String
        let element: AXUIElement
        let frame: SurfaceRect
        let presented: Bool
        var id: String { "\(pid):\(launch):\(number)" }
    }
    private let directory: URL
    private var journal: URL { directory.appendingPathComponent("recovery.json") }
    private var entries: [String: PublicBoundaryRecord] = [:]
    private var retained: [String: AXUIElement] = [:]
    private var windowLeases: [String: OrdinaryFileLease] = [:]
    private var previous: [String: SurfaceRect] = [:]
    private var lastReservations: [PublicBoundaryReservation] = []
    private var lease: Int32 = -1
    private var loaded = false
    private var recoverFirst = true
    private var issue: String?
    private var recoveryGate = PublicBoundaryRecoveryGate()
    private var recoveryReasons: [String: PublicBoundaryRecoveryReason] = [:]
    // Compare with the last *durable* state. An empty dictionary after a failed
    // commit is still dirty, while a clean shutdown needs no filesystem write.
    private var committedEntries: [String: PublicBoundaryRecord] = [:]
    private var recoveryCommitPending = false
    private var fullscreenObservations = Set<String>()
    private var accessibilityWindowNumbers: [Int32: PublicBoundaryWindowInventory] = [:]
    private var unmatchedVisibleFrames: [SurfaceRect] = []
    private var desktopProbe = MissionControlVisibilityProbe()
    private var desktopGate = PublicBoundaryDesktopGate()
    private var userGeometry = PublicBoundaryGeometryStability()
    private var completedGeometry = PublicBoundaryGeometryStability()
    private var appliedGeometry = PublicBoundaryGeometryStability()
    // Only writes durably prepared by this running worker may use the delayed
    // confirmation path. Loaded records and prepareRecovery phases still restore.
    private var awaitingAdjustmentConfirmation: [String: PublicBoundaryRecord] = [:]
    private var elementGenerations: [String: (element: AXUIElement, generation: UUID)] = [:]
    private var observationRound: UInt64 = 0
    private var desktopReading: MissionControlVisibilityProbe.Reading?
    // A confirmed application clamp should not trigger another identical resize
    // on every notification or fallback poll. Real geometry/reservation changes
    // reconsider it; transient AX failures never enter this cache.
    private var refusedAdjustments: [String: (frame: SurfaceRect, target: SurfaceRect)] = [:]
    private struct WindowDemand {
        let pid: Int32, launch: UInt64, number: UInt32
        var demand: PublicBoundaryWindowMinimum
    }
    // Separate from the journal and repeat-write cache: a successful fit still
    // needs the same space. Releasing it on success would cause oscillation.
    private var windowDemands: [String: WindowDemand] = [:]
    private var spaceSnapshotComplete = false
    private var needsFollowup = false

    init(directory: URL) { self.directory = directory }
    deinit { if lease >= 0 { _ = flock(lease, LOCK_UN); _ = Darwin.close(lease) } }

    func retryAdjustments() {
        refusedAdjustments.removeAll()
        for key in Array(windowDemands.keys) { windowDemands[key]?.demand.retry() }
    }

    private func readJournal() throws -> [String: PublicBoundaryRecord] {
        guard isUnredirectedBoundaryPath(directory) else { throw CocoaError(.fileReadNoPermission) }
        var metadata = stat()
        guard lstat(journal.path, &metadata) == 0 else {
            // Only a proven absence is empty. An unreadable directory can
            // still contain a live user's window recovery information.
            if errno == ENOENT { return [:] }
            throw CocoaError(.fileReadNoPermission)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadCorruptFile) }
        guard isUnredirectedBoundaryPath(journal) else { throw CocoaError(.fileReadNoPermission) }
        // v1 writers had no count or byte limit. Every valid v1 record is
        // a restoration obligation, including the 513th and later windows.
        let data = try Data(contentsOf: journal, options: .mappedIfSafe)
        let saved = try JSONDecoder().decode(Journal.self, from: data)
        guard saved.format == 1, saved.windows.allSatisfy(\.valid),
              Set(saved.windows.map(\.id)).count == saved.windows.count else { throw CocoaError(.fileReadCorruptFile) }
        return Dictionary(uniqueKeysWithValues: saved.windows.map { ($0.id, $0) })
    }

    /// A profile directory can be moved while the process still holds its
    /// original descriptor. Never write the old journal into a new profile
    /// that happens to occupy the same path.
    private func verifyLease() throws {
        var held = stat(), current = stat()
        guard lease >= 0, fstat(lease, &held) == 0, held.st_mode & S_IFMT == S_IFREG,
              lstat(directory.appendingPathComponent("owner.lock").path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino else {
            throw CocoaError(.fileLocking)
        }
    }

    private func load() throws {
        if loaded { try verifyLease(); return }
        guard isUnredirectedBoundaryPath(directory) else { throw CocoaError(.fileReadNoPermission) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(directory.appendingPathComponent("owner.lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { _ = Darwin.close(fd); throw CocoaError(.fileLocking) }
        lease = fd
        defer { if !loaded && lease >= 0 { _ = flock(lease, LOCK_UN); _ = Darwin.close(lease); lease = -1 } }
        try verifyLease()
        entries = try readJournal()
        committedEntries = entries
        loaded = true
    }

    private func save() throws {
        guard recoveryCommitPending || entries != committedEntries else { return }
        guard entries.values.allSatisfy(\.valid) else { throw CocoaError(.fileWriteUnknown) }
        try verifyLease()
        guard isUnredirectedBoundaryPath(directory), isUnredirectedBoundaryPath(journal) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try JSONEncoder().encode(Journal(windows: entries.values.sorted { $0.id < $1.id })).write(to: journal, options: .atomic)
        // Before the atomic write succeeds a rejected preparation can roll
        // back in memory. Once published, even a failed fsync needs a retry.
        recoveryCommitPending = true
        // Flush the committed journal before changing a user's window.
        let fd = Darwin.open(journal.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { _ = Darwin.close(fd) }
        guard fsync(fd) == 0 else { throw CocoaError(.fileWriteUnknown) }
        committedEntries = entries
        recoveryCommitPending = false
    }

    /// Independent of AX and the visible Space. A missing process-list entry,
    /// a read error or an inaccessible window is never proof of termination.
    private func pruneEndedProcesses() throws {
        var observations: [Int32: PublicBoundaryProcessState] = [:]
        var expired = [PublicBoundaryRecord]()
        for record in entries.values {
            let state: PublicBoundaryProcessState
            if let known = observations[record.pid] { state = known }
            else {
                if let image = try? OrdinaryProcessImage.read(record.pid) {
                    state = .running(image.launch)
                } else if Darwin.kill(record.pid, 0) != 0 && errno == ESRCH {
                    state = .ended
                } else { state = .unknown }
                observations[record.pid] = state
            }
            guard state.hasEnded(record.launch) else { continue }
            expired.append(record)
        }
        try commitRetirements(expired)
    }

    /// Keep outstanding obligations, AX references and leases together until
    /// their removal is durable, including after a successful AX restore. An
    /// empty batch still flushes a previously failed journal commit.
    private func commitRetirements(_ records: [PublicBoundaryRecord]) throws {
        let original = entries
        let keys = records.filter { entries[$0.id] == $0 }.map(\.id)
        for key in keys { entries[key] = nil }
        do { try save() } catch { entries = original; throw error }
        for key in keys {
            userGeometry.remove(key)
            completedGeometry.remove(key)
            appliedGeometry.remove(key)
            retained[key] = nil
            windowLeases[key] = nil
            previous[key] = nil
            awaitingAdjustmentConfirmation[key] = nil
            refusedAdjustments[key] = nil
            elementGenerations[key] = nil
            recoveryReasons[key] = nil
        }
    }

    func tick(processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        // A settling request belongs only to the observation that produced
        // it. Early returns (notably revoked AX access) must not keep a
        // previous 350 ms retry alive indefinitely.
        needsFollowup = false
        guard let allowAvoidance = recoveryGate.allowsAdjustment(enabled: enabled, preferenceRevision: preferenceRevision) else {
            return report("窗口避让设置已更新。")
        }
        currentPreferenceRevision = preferenceRevision
        do { try load() } catch {
            return .init(managed: entries.count, pending: entries.count,
                message: "无法打开避让恢复记录，已停止调整窗口。" + error.localizedDescription, recoveryBlocked: true)
        }
        do { try pruneEndedProcesses() }
        catch { return report("窗口恢复记录尚未确认保存：" + error.localizedDescription) }
        if !allowAvoidance && entries.isEmpty {
            windowDemands.removeAll()
            return report("窗口避让已关闭。")
        }
        if allowAvoidance && reservations.isEmpty && entries.isEmpty {
            // All active docked displays may be fullscreen. Do not restore
            // off-Space windows behind the user's back on every Space change.
            return report("当前没有需要避让的桌面边缘。", unavailable: 0, thicknessConstraints: [])
        }
        guard trusted else {
            invalidateGeometryObservations()
            return report(!entries.isEmpty ? "等待辅助功能授权，以恢复尚未还原的窗口。" :
                allowAvoidance ? "窗口避让需要辅助功能授权。音乐与截图仍可使用；可暂不开启避让。" : "窗口避让已关闭。")
        }
        if allowAvoidance, PanelResizePointer.otherDrag {
            // A local resize does not send a global mouse-up notification.
            // Revisit its final geometry even if the last frame was committed
            // before the pointer was released.
            needsFollowup = reservations != lastReservations
            return report("正在移动窗口，松开后继续避让。")
        }
        observationRound &+= 1
        desktopReading = nil
        guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
        let previousDemands = windowDemands
        let windows = snapshot(processes, reservations: allowAvoidance ? reservations : [])
        guard ordinaryDesktop() else {
            windowDemands = previousDemands
            return report(desktopPauseMessage())
        }
        do {
            if recoverFirst || !allowAvoidance {
                let generation = desktopGate.generation
                let hadRecovery = !entries.isEmpty
                try restore(windows: windows, visibleAreas: visibleAreas)
                guard generation == desktopGate.generation else {
                    recoverFirst = true
                    return report(desktopPauseMessage())
                }
                recoverFirst = false
                previous.removeAll()
                refusedAdjustments.removeAll()
                windowDemands.removeAll()
                // A recovered window can no longer be adjusted from the
                // pre-recovery snapshot. Start with current AX and CG frames.
                if hadRecovery && allowAvoidance {
                    needsFollowup = true
                    return report(entries.isEmpty ? "窗口已恢复。" : recoveryMessage())
                }
            }
            guard allowAvoidance else {
                return report(entries.isEmpty ? "窗口避让已关闭，已还原 Nearpane 调整的窗口。" : recoveryMessage())
            }
            // Never fight the user while dragging/resizing a window.
            guard !PanelResizePointer.otherDrag else {
                needsFollowup = reservations != lastReservations
                return report("正在移动窗口，松开后继续避让。")
            }
            // Otherwise a browser's closed windows keep their journal entries,
            // retained AX elements and leases until avoidance stops or it quits.
            let closed = entries.values.filter { record in
                accessibilityWindowNumbers[record.pid]?.confirmsClosure(record,
                    accessible: accessibilityWindowExists(record, retained: retained[record.id]),
                    lookup: windowLookup(record.window)) == true
            }
            if !closed.isEmpty {
                guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
                try commitRetirements(closed)
            }
            lastReservations = reservations
            issue = nil
            var unavailable = unmatchedVisibleFrames.filter {
                (try? PublicBoundaryPolicy.correction($0, reservations: reservations)) != nil
            }.count
            if unavailable > 0 { issue = "部分窗口的系统信息不足，暂时无法确认其普通窗口身份。" }
            for window in windows {
                guard window.presented else {
                    previous.removeValue(forKey: window.id)
                    userGeometry.remove(window.id)
                    appliedGeometry.remove(window.id)
                    continue
                }
                if Task.isCancelled { break }
                let prior = previous[window.id]
                previous[window.id] = window.frame
                if entries[window.id]?.owns(window.frame) == true ||
                    prior.map({ !PublicBoundaryPolicy.close($0, window.frame) }) == true {
                    userGeometry.remove(window.id)
                }
                // A newly opened or moved window can be adjusted immediately
                // once its live AX/CG geometry agrees and the pointer is up.
                // Waiting for a second whole-desktop poll added visible delay.
                guard ordinary(window.element, forRecovery: false) else { continue }
                try confirmPendingAdjustment(window)
                let declaredMinimum = minimum(window.element)
                var demand = windowDemands[window.id]?.demand ?? PublicBoundaryWindowMinimum(frame: window.frame)
                demand.observe(frame: window.frame, declared: declaredMinimum)
                rememberDemand(demand, window: window)
                let required = demand.minimum
                let correction: SurfaceRect?
                do { correction = try PublicBoundaryPolicy.adjustment(window.frame, record: entries[window.id],
                    reservations: reservations, minimum: required, visibleAreas: visibleAreas) }
                catch { unavailable += 1; issue = "此窗口的最小尺寸无法容纳在当前工作区域。"; continue }
                guard let target = correction else {
                    refusedAdjustments.removeValue(forKey: window.id)
                    if let record = entries[window.id], !record.owns(window.frame),
                       stableUserGeometry(record, element: window.element, current: window.frame) {
                        try retireResolvedRecord(record)
                    }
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
                    if try adjust(window, to: target) {
                        previous[window.id] = target
                        refusedAdjustments.removeValue(forKey: window.id)
                        // The original now fits, so this successful AX/CG
                        // readback also completes our recovery obligation.
                        if let record = entries[window.id], record.pendingFrames.isEmpty,
                           PublicBoundaryPolicy.close(record.applied, record.original) {
                            try retireResolvedRecord(record)
                        }
                    }
                } catch WindowWriteError.refused(let actual) {
                    refusedAdjustments[window.id] = (actual, target)
                    demand.observeRefusal(target: target, actual: actual)
                    rememberDemand(demand, window: window)
                    unavailable += 1; issue = "应用未接受窗口的位置或尺寸调整。"
                } catch { unavailable += 1; issue = error.localizedDescription }
            }
            let live = Set(windows.map(\.id))
            previous = previous.filter { live.contains($0.key) }
            refusedAdjustments = refusedAdjustments.filter { live.contains($0.key) }
            elementGenerations = elementGenerations.filter { entries[$0.key] != nil }
            userGeometry.retain(Set(entries.keys))
            completedGeometry.retain(Set(entries.keys))
            awaitingAdjustmentConfirmation = awaitingAdjustmentConfirmation.filter { entries[$0.key] == $0.value }
            appliedGeometry.retain(Set(awaitingAdjustmentConfirmation.keys))
            let constraints: [PublicBoundaryThicknessConstraint]? = spaceSnapshotComplete && !Task.isCancelled && ordinaryDesktop()
                && !PanelResizePointer.otherDrag && preference.permits(currentPreferenceRevision)
                ? thicknessConstraints(for: reservations, visibleAreas: visibleAreas) : nil
            if constraints == nil { windowDemands = previousDemands }
            return report(unavailable > 0 ? "有 \(unavailable) 扇窗口未完成避让：\(issue ?? "应用未接受尺寸调整")" :
                "窗口避让已开启，已调整 \(entries.count) 扇普通窗口。原生全屏不预留边缘。", unavailable: unavailable,
                thicknessConstraints: constraints)
        } catch {
            windowDemands = previousDemands
            return report("窗口恢复记录未能保存，已停止调整。" + error.localizedDescription)
        }
    }

    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) async -> PublicBoundaryReport {
        needsFollowup = false
        recoveryGate.beginRecovery(preferenceRevision: preferenceRevision)
        do {
            // A worker that never obtained a lease never adjusted a window.
            // A read-only, empty profile must not need a new lock just to quit.
            if !loaded, lease < 0, !recoveryCommitPending, entries.isEmpty, try readJournal().isEmpty {
                return report("无需恢复窗口。")
            }
            if loaded, entries.isEmpty, committedEntries.isEmpty, !recoveryCommitPending {
                // A clean worker has nothing to publish to a profile moved
                // after startup. Release its original descriptor and stop.
                releaseLease()
                return report("无需恢复窗口。")
            }
            try load()
            try pruneEndedProcesses()
            guard entries.isEmpty || trusted else {
                invalidateGeometryObservations()
                return report("等待辅助功能授权，以恢复尚未还原的窗口。")
            }
            observationRound &+= 1
            desktopReading = nil
            var windows: [Window] = []
            if !entries.isEmpty {
                guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
                windows = snapshot(processes, reservations: [])
                guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
            }
            try restore(windows: windows, visibleAreas: visibleAreas)
            try await confirmLastUserMoves()
            if entries.isEmpty { releaseLease() }
            return report(entries.isEmpty ? "窗口已还原，避让已停止。" : recoveryMessage())
        } catch {
            return .init(managed: entries.count, pending: entries.count,
                message: "窗口恢复记录尚未确认保存：" + error.localizedDescription, recoveryBlocked: true)
        }
    }

    /// If the *only* remaining work is confirming a later user move, let
    /// this quit supply the second observation instead of showing a retry
    /// panel for an already stationary window. Never repeat an AX write.
    private func confirmLastUserMoves() async throws {
        guard !entries.isEmpty, !recoveryCommitPending, needsFollowup else { return }
        let round = observationRound, generation = desktopGate.generation
        let pending = entries
        let now = ProcessInfo.processInfo.systemUptime
        var delay: TimeInterval = 0
        for record in pending.values {
            guard recoveryReasons[record.id] == .geometryUnsettled,
                  let interval = userGeometry.confirmationDelay(for: record, round: round,
                      desktopGeneration: generation, now: now) else { return }
            delay = max(delay, interval)
        }
        if delay > 0 {
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        }
        guard !Task.isCancelled, AXIsProcessTrusted(), observationRound == round, pending == entries,
              generation == desktopGate.generation, !recoveryCommitPending else { return }
        desktopReading = nil
        guard ordinaryDesktop() else { return }
        observationRound &+= 1
        var confirmed = [PublicBoundaryRecord]()
        for record in pending.values {
            guard let element = elementGenerations[record.id]?.element, recoverable(element, record: record),
                  let current = frame(element), !record.owns(current),
                  stableUserGeometry(record, element: element, current: current) else { continue }
            confirmed.append(record)
        }
        guard !confirmed.isEmpty, !Task.isCancelled, ordinaryDesktop(),
              desktopGate.generation == generation else { return }
        try commitRetirements(confirmed)
    }

    private func releaseLease() {
        guard lease >= 0 else { return }
        _ = flock(lease, LOCK_UN)
        _ = Darwin.close(lease)
        lease = -1
        loaded = false
    }

    private func rememberDemand(_ demand: PublicBoundaryWindowMinimum, window: Window) {
        windowDemands[window.id] = (demand.minimum.width > 1 || demand.minimum.height > 1)
            ? .init(pid: window.pid, launch: window.launch, number: window.number, demand: demand) : nil
    }

    private func thicknessConstraints(for reservations: [PublicBoundaryReservation], visibleAreas: [SurfaceRect]) -> [PublicBoundaryThicknessConstraint] {
        reservations.compactMap { reservation in
            let proposals = windowDemands.compactMap { id, value -> PublicBoundaryThicknessConstraint? in
                let frame = value.demand.frame, area = reservation.screen
                let x = frame.x + frame.width / 2, y = frame.y + frame.height / 2
                guard x >= area.x && x < area.geometry.maxX && y >= area.y && y < area.geometry.maxY else { return nil }
                return PublicBoundaryPolicy.thicknessConstraint(for: frame, record: entries[id], reservation: reservation,
                    reservations: reservations, minimumWindowThickness: value.demand.minimumThickness(for: reservation.edge), visibleAreas: visibleAreas)
            }
            return proposals.min { $0.maximumThickness < $1.maximumThickness }
        }
    }

    private func report(_ message: String, unavailable: Int? = nil,
                        thicknessConstraints: [PublicBoundaryThicknessConstraint]? = nil) -> PublicBoundaryReport {
        .init(managed: entries.count, pending: entries.count, message: message,
              recoveryBlocked: recoveryCommitPending, needsFollowup: needsFollowup, unavailable: unavailable,
              thicknessConstraints: thicknessConstraints)
    }

    private func recoveryMessage() -> String {
        let reasons = entries.keys.map { recoveryReasons[$0] ?? .inaccessible }
        return PublicBoundaryRecoveryReason.allCases.compactMap { reason in
            let count = reasons.filter { $0 == reason }.count
            return count > 0 ? reason.message(count: count) : nil
        }.joined()
    }

    private func invalidateGeometryObservations() {
        previous.removeAll()
        userGeometry.reset()
        completedGeometry.reset()
        appliedGeometry.reset()
        elementGenerations.removeAll()
    }

    private func ordinaryDesktop() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let reading: MissionControlVisibilityProbe.Reading
        if let cached = desktopReading, now >= cached.endUptime, now - cached.startUptime < 0.12 {
            reading = cached
        } else { reading = desktopProbe.read(); desktopReading = reading }
        guard desktopGate.observe(reading, now: ProcessInfo.processInfo.systemUptime) else {
            invalidateGeometryObservations()
            return false
        }
        return true
    }

    private func desktopPauseMessage() -> String {
        desktopGate.visibility == .exposed
            ? "系统窗口总览已打开，结束后继续调整或恢复窗口。"
            : "暂时无法确认系统窗口状态，窗口调整与恢复已暂缓，原恢复记录已保留。"
    }

    private func stableUserGeometry(_ record: PublicBoundaryRecord, element: AXUIElement, current: SurfaceRect) -> Bool {
        let generation = desktopGate.generation
        var owner: pid_t = 0
        guard ordinaryDesktop(), !CGEventSource.buttonState(.combinedSessionState, button: .left),
              AXUIElementGetPid(element, &owner) == .success, owner == record.pid,
              ordinary(element, forRecovery: false), let ax = frame(element), PublicBoundaryPolicy.close(ax, current),
              let image = try? OrdinaryProcessImage.read(record.pid), image.launch == record.launch,
              let surface = recoveryGeometry(record.window), surface.pid == record.pid else {
            userGeometry.remove(record.id); return false
        }
        do { try verifyProcess(record.pid, launch: record.launch, bundle: record.bundle) }
        catch { userGeometry.remove(record.id); return false }
        guard let last = recoveryGeometry(record.window), last.pid == surface.pid, last.frame == surface.frame,
              ordinary(element, forRecovery: false), let lastAX = frame(element), PublicBoundaryPolicy.close(ax, lastAX),
              (try? OrdinaryProcessImage.read(record.pid)) == image,
              !CGEventSource.buttonState(.combinedSessionState, button: .left), ordinaryDesktop(),
              generation == desktopGate.generation else {
            userGeometry.remove(record.id); return false
        }
        let elementGeneration = geometryGeneration(record.id, element: element)
        let settled = userGeometry.observe(record: record,
            sample: .init(pid: surface.pid, launch: image.launch, window: surface.number, frame: surface.frame),
            axFrame: lastAX, ordinaryConfirmed: true, elementGeneration: elementGeneration,
            desktopGeneration: generation, round: observationRound, uptime: ProcessInfo.processInfo.systemUptime)
        if !settled { needsFollowup = true }
        return settled
    }

    private func geometryGeneration(_ key: String, element: AXUIElement) -> UUID {
        if let old = elementGenerations[key], CFEqual(old.element, element) { return old.generation }
        let generation = UUID()
        elementGenerations[key] = (element, generation)
        return generation
    }

    private func retireResolvedRecord(_ record: PublicBoundaryRecord) throws {
        guard entries[record.id] == record, ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
        try commitRetirements([record])
    }

    private func confirmPendingAdjustment(_ window: Window) throws {
        guard let record = awaitingAdjustmentConfirmation[window.id], entries[window.id] == record,
              !record.pendingFrames.isEmpty else { appliedGeometry.remove(window.id); return }
        let generation = desktopGate.generation
        var owner: pid_t = 0
        guard ordinaryDesktop(), !CGEventSource.buttonState(.combinedSessionState, button: .left),
              AXUIElementGetPid(window.element, &owner) == .success, owner == record.pid,
              ordinary(window.element, forRecovery: false), let ax = frame(window.element),
              PublicBoundaryPolicy.close(ax, window.frame), PublicBoundaryPolicy.close(ax, record.applied),
              let image = try? OrdinaryProcessImage.read(record.pid), image.launch == record.launch,
              let surface = recoveryGeometry(record.window), surface.pid == record.pid, surface.onScreen else {
            appliedGeometry.remove(window.id); return
        }
        do { try verifyProcess(record.pid, launch: record.launch, bundle: record.bundle) }
        catch { appliedGeometry.remove(window.id); return }
        guard let last = recoveryGeometry(record.window), last.pid == surface.pid, last.frame == surface.frame, last.onScreen,
              ordinary(window.element, forRecovery: false), let lastAX = frame(window.element), PublicBoundaryPolicy.close(ax, lastAX),
              (try? OrdinaryProcessImage.read(record.pid)) == image,
              !CGEventSource.buttonState(.combinedSessionState, button: .left), ordinaryDesktop(),
              generation == desktopGate.generation else { appliedGeometry.remove(window.id); return }
        let elementGeneration = geometryGeneration(window.id, element: window.element)
        guard let confirmed = appliedGeometry.confirmApplied(record: record, preparedAdjustment: awaitingAdjustmentConfirmation[window.id],
            sample: .init(pid: surface.pid, launch: image.launch, window: surface.number, frame: surface.frame),
            axFrame: lastAX, ordinaryConfirmed: true, elementGeneration: elementGeneration,
            desktopGeneration: generation, round: observationRound, uptime: ProcessInfo.processInfo.systemUptime),
              ordinaryDesktop(), generation == desktopGate.generation, entries[window.id] == record else {
            needsFollowup = true; return
        }
        entries[window.id] = confirmed
        do { try save() }
        catch { entries[window.id] = record; throw error }
        // Keep the original/applied frames, retained AX element and window lease.
        // This acknowledges an adjustment; it does not complete recovery.
        awaitingAdjustmentConfirmation.removeValue(forKey: window.id)
        appliedGeometry.remove(window.id)
    }

    private func adjust(_ window: Window, to target: SurfaceRect) throws -> Bool {
        guard preference.permits(currentPreferenceRevision), !Task.isCancelled else { return false }
        try verifyProcess(window.pid, launch: window.launch, bundle: window.bundle)
        guard ordinaryDesktop(), !PanelResizePointer.otherDrag,
              let current = frame(window.element), PublicBoundaryPolicy.close(current, window.frame),
              ordinary(window.element, forRecovery: false), liveSurfaceMatches(window) else { throw CocoaError(.featureUnsupported) }
        let existing = entries[window.id]
        if let existing, !existing.owns(current), !stableUserGeometry(existing, element: window.element, current: current) {
            return false
        }
        if windowLeases[window.id] == nil {
            windowLeases[window.id] = try OrdinaryFileLease.forWindow(NativeSpaceWindow(pid: window.pid, birth: window.launch, number: window.number))
        }
        guard ordinaryDesktop() else {
            if existing == nil { windowLeases.removeValue(forKey: window.id) }
            throw WindowWriteError.desktopUnavailable
        }
        let original = existing?.owns(current) == true ? existing!.original : current
        entries[window.id] = .init(pid: window.pid, launch: window.launch, window: window.number, bundle: window.bundle,
            original: original, applied: target, pendingFrames: PublicBoundaryPolicy.writePlan(from: current, to: target).frames)
        do { try save() }
        catch {
            // AX has not been touched. Do not claim an unperformed adjustment
            // or replace the user's last real recovery state on write failure.
            entries[window.id] = existing
            if existing == nil { windowLeases[window.id] = nil }
            throw error
        }
        appliedGeometry.remove(window.id)
        retained[window.id] = window.element
        awaitingAdjustmentConfirmation[window.id] = entries[window.id]
        do {
            try write(window.element, target, expectedCurrent: current, adjustment: true)
            guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
            guard let actual = frame(window.element), ordinary(window.element, forRecovery: false),
                  let surface = recoveryGeometry(window.number), surface.pid == window.pid,
                  (try? OrdinaryProcessImage.read(window.pid).launch) == window.launch else { throw WindowWriteError.inaccessible }
            if let pending = entries[window.id], surface.isPublishing(pending, axFrame: actual) {
                // Keep the saved phases intact. The normal confirmation path
                // will require two agreeing observations before clearing them.
                needsFollowup = true
                return false
            }
            guard surface.presentsWindow(at: actual) else { throw WindowWriteError.inaccessible }
            guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
            let pending = entries[window.id]
            entries[window.id]?.applied = actual; entries[window.id]?.pendingFrames = []
            userGeometry.remove(window.id)
            do { try save() }
            catch { entries[window.id] = pending; throw error }
            awaitingAdjustmentConfirmation.removeValue(forKey: window.id)
            guard PublicBoundaryPolicy.close(actual, target) else {
                throw WindowWriteError.refused(actual)
            }
        } catch WindowWriteError.desktopUnavailable {
            throw WindowWriteError.desktopUnavailable
        } catch {
            // Keep the pre-write recovery phases when a system transition
            // interrupts the write; an overview frame is never our new baseline.
            if ordinaryDesktop(), ordinary(window.element, forRecovery: false), let actual = frame(window.element),
               surfaceMatches(pid: window.pid, launch: window.launch, number: window.number, frame: actual), ordinaryDesktop() {
                let pending = entries[window.id]
                entries[window.id]?.applied = actual; entries[window.id]?.pendingFrames = []
                do { try save(); awaitingAdjustmentConfirmation.removeValue(forKey: window.id) }
                catch { entries[window.id] = pending }
            }
            throw error
        }
        return true
    }

    private func restore(windows: [Window], visibleAreas: [SurfaceRect]) throws {
        awaitingAdjustmentConfirmation.removeAll()
        appliedGeometry.reset()
        recoveryReasons.removeAll()
        guard entries.isEmpty || ordinaryDesktop() else {
            recoveryReasons = Dictionary(uniqueKeysWithValues: entries.keys.map { ($0, .desktopUnavailable) })
            return
        }
        try retireCompletedRecoveries(windows: windows, visibleAreas: visibleAreas)
        let matches = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
        var completed = [PublicBoundaryRecord]()
        for (key, record) in entries {
            let element = matches[key]?.element ?? retained[key]
            let lookup = windowLookup(record.window)
            if let exists = accessibilityWindowExists(record, retained: element),
               record.isClosed(lookup, accessibilityWindowExists: exists) {
                completed.append(record); continue
            }
            if case .present(let owner) = lookup, owner != record.pid {
                // AX still owns the minimized window but the CG number was
                // reused. Neither restore nor retire on conflicting identities.
                recoveryReasons[key] = .identityUnavailable; continue
            }
            // Read failure is not proof that the process ended. Retain its
            // journal until the original window's absence or PID reuse is known.
            guard let processImage = try? OrdinaryProcessImage.read(record.pid) else {
                if Darwin.kill(record.pid, 0) != 0 && errno == ESRCH {
                    completed.append(record); continue
                }
                recoveryReasons[key] = .identityUnavailable; continue
            }
            if processImage.launch != record.launch {
                completed.append(record); continue
            }
            guard ordinaryDesktop() else { recoveryReasons[key] = .desktopUnavailable; continue }
            guard let element else {
                recoveryReasons[key] = fullscreenObservations.contains(key) ? .fullscreen : .inaccessible; continue
            }
            if (attribute(element, "AXFullScreen") as? Bool) == true {
                recoveryReasons[key] = .fullscreen; continue
            }
            guard recoverable(element, record: record), let current = frame(element) else {
                recoveryReasons[key] = .inaccessible; continue
            }
            // Preserve a real later user move, but never retire the recovery
            // obligation from one temporary Mission Control/App Exposé frame.
            guard record.owns(current) else {
                if stableUserGeometry(record, element: element, current: current) {
                    try retireResolvedRecord(record)
                } else { recoveryReasons[key] = .geometryUnsettled }
                continue
            }
            userGeometry.remove(key)
            do {
                try verifyProcess(record.pid, launch: record.launch, bundle: record.bundle)
                if windowLeases[key] == nil {
                    windowLeases[key] = try OrdinaryFileLease.forWindow(NativeSpaceWindow(pid: record.pid, birth: record.launch, number: record.window))
                }
            } catch { recoveryReasons[key] = .identityUnavailable; continue }
            guard let target = PublicBoundaryPolicy.recoveryTarget(record.original, visibleAreas: visibleAreas) else {
                recoveryReasons[key] = .screenUnavailable; continue
            }
            guard ordinaryDesktop() else { recoveryReasons[key] = .desktopUnavailable; continue }
            // A crash or AX refusal between a position and size change
            // must leave enough durable evidence to retry that partial write.
            entries[key]?.prepareRecovery(from: current, to: target)
            do { try save() }
            catch { entries[key] = record; throw error }
            do {
                try write(element, target, expectedCurrent: current, recovery: record)
                guard ordinaryDesktop() else { recoveryReasons[key] = .desktopUnavailable; continue }
                if let actual = frame(element) {
                    guard recoverable(element, record: record), ordinaryDesktop() else {
                        recoveryReasons[key] = .desktopUnavailable; continue
                    }
                    // A minimized/off-Space window's AX restore frame remains
                    // authoritative here. Its CG presentation may lag or differ;
                    // the stricter CG-only completion route is separate below.
                    guard (try? OrdinaryProcessImage.read(record.pid)) == processImage else {
                        recoveryReasons[key] = .readbackUnavailable; continue
                    }
                    guard ordinaryDesktop() else { recoveryReasons[key] = .desktopUnavailable; continue }
                    if PublicBoundaryPolicy.close(actual, target) {
                        if let prepared = entries[key] { completed.append(prepared) }
                    } else {
                        entries[key]?.applied = actual; entries[key]?.pendingFrames = []
                        recoveryReasons[key] = .geometryRefused
                    }
                } else { recoveryReasons[key] = .readbackUnavailable }
            } catch WindowWriteError.inaccessible { recoveryReasons[key] = .inaccessible }
            catch WindowWriteError.desktopUnavailable { recoveryReasons[key] = .desktopUnavailable }
            catch { recoveryReasons[key] = .writeFailed }
        }
        try commitRetirements(completed)
        userGeometry.retain(Set(entries.keys))
        completedGeometry.retain(Set(entries.keys))
        elementGenerations = elementGenerations.filter { entries[$0.key] != nil }
    }

    /// AX can still confirm the retained, unminimized ordinary window while failing to expose
    /// its position/size. Stable WindowServer geometry can then prove completion
    /// without a write. No AX ordinary proof means no retirement: a fullscreen
    /// surface can temporarily match the old ordinary frame while retaining a
    /// different restore frame underneath it.
    private func retireCompletedRecoveries(windows: [Window], visibleAreas: [SurfaceRect]) throws {
        guard !entries.isEmpty, ordinaryDesktop() else { return }
        let generation = desktopGate.generation
        let matches = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
        var completed: [PublicBoundaryRecord] = []
        for record in entries.values {
            guard ordinaryDesktop(), !fullscreenObservations.contains(record.id),
                  let element = matches[record.id]?.element ?? retained[record.id],
                  ordinary(element, forRecovery: false) else { continue }
            do {
                let beforeImage = try OrdinaryProcessImage.read(record.pid)
                guard beforeImage.launch == record.launch,
                      let first = recoveryGeometry(record.window) else { continue }
                let before = PublicBoundaryRecoverySample(pid: first.pid, launch: beforeImage.launch,
                    window: first.number, frame: first.frame)
                // Avoid signing work unless this first positive observation is
                // already at the target. It never grants permission for a write.
                guard PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: before, after: before,
                    visibleAreas: visibleAreas, ordinaryConfirmed: true, readableAXFrame: frame(element)) else { continue }
                try verifyProcess(record.pid, launch: record.launch, bundle: record.bundle)
                guard let last = recoveryGeometry(record.window), ordinary(element, forRecovery: false) else { continue }
                let finalAXFrame = frame(element)
                let afterImage = try OrdinaryProcessImage.read(record.pid)
                guard beforeImage == afterImage else { continue }
                let after = PublicBoundaryRecoverySample(pid: last.pid, launch: afterImage.launch,
                    window: last.number, frame: last.frame)
                guard PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: before, after: after,
                    visibleAreas: visibleAreas, ordinaryConfirmed: true, readableAXFrame: finalAXFrame),
                      ordinaryDesktop(), generation == desktopGate.generation else { continue }
                let elementGeneration = geometryGeneration(record.id, element: element)
                if completedGeometry.observeCompleted(record: record, sample: after, readableAXFrame: finalAXFrame,
                    visibleAreas: visibleAreas, ordinaryConfirmed: true, elementGeneration: elementGeneration,
                    desktopGeneration: generation, round: observationRound, uptime: ProcessInfo.processInfo.systemUptime) {
                    completed.append(record)
                } else { needsFollowup = true }
            } catch { continue }
        }
        guard !completed.isEmpty, ordinaryDesktop(), generation == desktopGate.generation else { return }
        try commitRetirements(completed)
    }

    private func recoveryGeometry(_ number: UInt32) -> PublicBoundarySurface? {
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

    private func surfaceMatches(pid: Int32, launch: UInt64, number: UInt32, frame: SurfaceRect) -> Bool {
        guard let surface = recoveryGeometry(number), surface.pid == pid,
              (try? OrdinaryProcessImage.read(pid).launch) == launch else { return false }
        return PublicBoundaryPolicy.close(surface.frame, frame, tolerance: 2)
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

    private func windowLookup(_ number: UInt32) -> PublicBoundaryWindowLookup {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]] else { return .unavailable }
        if rows.isEmpty { return .absent }
        guard let row = rows.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number }),
              let owner = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, owner > 0 else { return .unavailable }
        return .present(owner: owner)
    }

    private func accessibilityWindowExists(_ record: PublicBoundaryRecord, retained element: AXUIElement?) -> Bool? {
        let inventory = accessibilityWindowNumbers[record.pid]
        if inventory?.numbers.contains(record.window) == true { return true }
        if let element {
            var role: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            var pid: pid_t = 0
            if result == .success, role as? String == kAXWindowRole,
               AXUIElementGetPid(element, &pid) == .success, pid == record.pid {
                let number = windowNumber(element)
                if number == record.window || (number == 0 && retained[record.id].map({ CFEqual($0, element) }) == true) { return true }
            }
            if result == .invalidUIElement { return false }
            return nil
        }
        // Incomplete AX enumeration or a busy AX server says nothing about a
        // missing CG row. Keep recovery until the live window can be resolved.
        return inventory?.complete == true ? false : nil
    }

    private func liveSurfaceMatches(_ window: Window) -> Bool {
        guard let surface = recoveryGeometry(window.number), surface.pid == window.pid else { return false }
        return surface.presentsWindow(at: window.frame)
    }

    private func snapshot(_ processes: [PublicBoundaryProcess], reservations: [PublicBoundaryReservation]) -> [Window] {
        spaceSnapshotComplete = false
        unmatchedVisibleFrames = []
        fullscreenObservations.removeAll()
        accessibilityWindowNumbers.removeAll()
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
        let recovering = Dictionary(grouping: entries.values, by: \.pid)
        var result: [Window] = []
        for process in processes {
            if Task.isCancelled { spaceSnapshotComplete = false; break }
            let owned = byOwner[process.pid] ?? []
            guard PublicBoundarySurface.needsInventory(owned, adjusting: !reservations.isEmpty,
                recovering: recovering[process.pid] != nil) else { continue }
            guard let birth = try? OrdinaryProcessImage.read(process.pid).launch else { continue }
            windowDemands = windowDemands.filter { $0.value.pid != process.pid || $0.value.launch == birth }
            let app = AXUIElementCreateApplication(process.pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            guard let elements = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else {
                unmatchedVisibleFrames += owned.filter { $0.onScreen }.map(\.frame); continue
            }
            var used = Set<UInt32>()
            var observedNumbers = Set<UInt32>()
            var outstanding = Set((recovering[process.pid] ?? []).filter { $0.launch == birth }.map(\.window))
            outstanding.formUnion(windowDemands.values.filter { $0.pid == process.pid && $0.launch == birth }.map(\.number))
            var completeNumbers = true
            for (index, element) in elements.enumerated() {
                // A bounded scan for new adjustments must not permanently
                // strand a previously journaled window behind 128 newer ones.
                // Inspect only missing restoration identities beyond the cap.
                if index >= 128, outstanding.isEmpty { completeNumbers = false; break }
                AXUIElementSetMessagingTimeout(element, 0.15)
                let number = windowNumber(element)
                if number > 0 { observedNumbers.insert(number) } else { completeNumbers = false }
                if index >= 128, number > 0, !outstanding.contains(number) { continue }
                outstanding.remove(number)
                guard let rectangle = frame(element) else { continue }
                // Geometry alone is ambiguous for two stacked browser windows.
                // Use the window's real AX number first; retain a unique geometry
                // fallback for apps which cannot expose that read-only attribute.
                let key = "\(process.pid):\(birth):\(number)"
                if number > 0, let record = entries[key],
                   (attribute(element, kAXMinimizedAttribute) as? Bool) == true,
                   recoverable(element, record: record), used.insert(number).inserted {
                    // A known minimized window may have no CG row and AppKit
                    // may expose AXDialog while it is in the Dock. Its exact
                    // AX window number retains recovery, never new avoidance.
                    result.append(.init(pid: process.pid, launch: birth, number: number, bundle: process.bundle,
                        element: element, frame: rectangle, presented: false))
                    continue
                }
                let candidates = number > 0 ? owned.filter { $0.number == number }
                    : owned.filter { PublicBoundaryPolicy.close($0.frame, rectangle, tolerance: 2) }
                guard candidates.count == 1, let candidate = candidates.first else { continue }
                let matchedID = "\(process.pid):\(birth):\(candidate.number)"
                if index >= 128, entries[matchedID] == nil, windowDemands[matchedID] == nil { continue }
                guard candidate.needsDetails(axFrame: rectangle, reservations: reservations,
                    recovering: entries[matchedID] != nil || windowDemands[matchedID] != nil) else {
                    used.insert(candidate.number)
                    continue
                }
                let fullscreen = (attribute(element, "AXFullScreen") as? Bool) == true
                if fullscreen { fullscreenObservations.insert(matchedID); windowDemands[matchedID] = nil }
                if attribute(element, kAXSubroleAttribute) as? String != kAXStandardWindowSubrole || fullscreen {
                    used.insert(candidate.number); continue
                }
                guard ordinary(element, forRecovery: true), used.insert(candidate.number).inserted else { continue }
                result.append(.init(pid: process.pid, launch: birth, number: candidate.number, bundle: process.bundle,
                    element: element, frame: rectangle, presented: candidate.presentsWindow(at: rectangle)))
            }
            accessibilityWindowNumbers[process.pid] = .init(launch: birth, numbers: observedNumbers, complete: completeNumbers)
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
    private func ordinary(_ element: AXUIElement, forRecovery: Bool) -> Bool {
        guard attribute(element, kAXRoleAttribute) as? String == kAXWindowRole,
              attribute(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              (attribute(element, "AXFullScreen") as? Bool) == false else { return false }
        return forRecovery || (attribute(element, kAXMinimizedAttribute) as? Bool) == false
    }
    private func recoverable(_ element: AXUIElement, record: PublicBoundaryRecord) -> Bool {
        var pid: pid_t = 0
        let number = windowNumber(element)
        guard AXUIElementGetPid(element, &pid) == .success, pid == record.pid,
              number == 0 || number == record.window else { return false }
        if ordinary(element, forRecovery: true) { return true }
        // This exception is restricted to a journaled, originally standard
        // window. A new dialog never acquires an adjustment or recovery record.
        let sameWindow = number == record.window ||
            (number == 0 && retained[record.id].map({ CFEqual($0, element) }) == true)
        return entries[record.id] != nil &&
            sameWindow && attribute(element, kAXRoleAttribute) as? String == kAXWindowRole &&
            attribute(element, kAXSubroleAttribute) as? String == kAXDialogSubrole &&
            (attribute(element, kAXMinimizedAttribute) as? Bool) == true &&
            (attribute(element, "AXFullScreen") as? Bool) == false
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
            case .desktopUnavailable: "系统窗口状态正在变化，窗口调整与恢复已暂缓。"
            }
        }
    }

    private func write(_ element: AXUIElement, _ rect: SurfaceRect, expectedCurrent: SurfaceRect,
                       adjustment: Bool = false, recovery: PublicBoundaryRecord? = nil) throws {
        func set(_ attribute: String, _ value: AXValue?) throws {
            guard let value else { throw WindowWriteError.inaccessible }
            if adjustment && !preference.permits(currentPreferenceRevision) { throw WindowWriteError.desktopUnavailable }
            guard recovery.map({ recoverable(element, record: $0) }) ?? ordinary(element, forRecovery: true),
                  ordinaryDesktop(), !(adjustment ? PanelResizePointer.otherDrag :
                      CGEventSource.buttonState(.combinedSessionState, button: .left))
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
