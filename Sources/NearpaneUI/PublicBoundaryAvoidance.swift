import AppKit
import ApplicationServices
import Darwin
import Foundation
import NearpaneCore
import Observation

/// The public Host's boundary service. The R4 owner must drain it before changing windows. Permission requests are explicit actions in the sole main window.
@Observable @MainActor
public final class PublicBoundaryAvoidance {
    public private(set) var enabled = true
    public private(set) var needsPermission = false
    public private(set) var status = "为侧栏留出桌面边缘；可在这里关闭。"
    public private(set) var managedCount = 0
    public private(set) var pendingRecoveryCount = 0
    public private(set) var recoveringAfterQuit = false
    @ObservationIgnored private weak var host: HostSession?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let worker: any PublicBoundaryWorking
    @ObservationIgnored private var preferenceIssue: String?
    @ObservationIgnored private var finishing = false
    @ObservationIgnored var stageOwnsWindows: @MainActor () -> Bool = { false }
    @ObservationIgnored private var yieldingToStage = false
    @ObservationIgnored private var stageReserved = false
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
        yieldingToStage = true
        defer { yieldingToStage = false }
        _ = await activeTick?.value
        let report = await worker.finish(processes: processes, visibleAreas: visibleAreas,
            preferenceRevision: preferenceRevision, trusted: trusted)
        apply(report)
        stageReserved = !finishing && report.pending == 0 && !report.recoveryBlocked
        return stageReserved
    }

    func resumeAfterStage() {
        guard stageReserved else { return }
        stageReserved = false
        // R4 borrowed this service for an explicit group action, not a quit.
        // Resume its previous preference only after native ownership is returned.
        // An actual pending quit remains restoration-only.
        if !recoveringAfterQuit { preferenceRevision += 1 }
    }

    @ObservationIgnored private var finishCompleted = false
    @ObservationIgnored private var preferenceRevision: UInt64 = 0
    @ObservationIgnored private var recoveryAttempt: UInt64 = 0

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
                    guard legacy.standardizedFileURL == legacy.resolvingSymlinksInPath().standardizedFileURL,
                          directory.standardizedFileURL == directory.resolvingSymlinksInPath().standardizedFileURL else {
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
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.finishing else { return }
                await self.refresh()
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            }
        }
    }

    public func setEnabled(_ value: Bool) {
        guard !finishing else { return }
        do {
            guard directory.standardizedFileURL == directory.resolvingSymlinksInPath().standardizedFileURL else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(Preferences(enabled: value)).write(to: directory.appendingPathComponent("preferences.json"), options: .atomic)
            enabled = value; preferenceIssue = nil
            // This is the only operation that resumes avoidance after an
            // interrupted quit. A background retry must not change a preference.
            preferenceRevision += 1
            recoveringAfterQuit = false
            Task { await refresh() }
        } catch { status = "无法保存避让设置，当前设置未更改。" }
    }

    public func requestPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        needsPermission = !AXIsProcessTrusted()
        Task { await refresh() }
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
        guard !finishing, !yieldingToStage, !stageReserved, !stageOwnsWindows(), activeTick == nil, let host else { return }
        if let preferenceIssue, !recoveringAfterQuit { status = preferenceIssue; return }
        do {
            let screens = SystemScreens.geometry()
            let reservation = try PublicBoundaryPolicy.reservation(configuration: host.configuration, screens: screens)
            await refresh(processes: processes(), reservation: reservation, visibleAreas: visibleAreas(screens), trusted: AXIsProcessTrusted())
        } catch { status = error.localizedDescription }
    }

    func refresh(processes: [PublicBoundaryProcess], reservation: PublicBoundaryReservation?, visibleAreas: [SurfaceRect], trusted: Bool) async {
        guard !finishing, !yieldingToStage, !stageReserved, !stageOwnsWindows(), activeTick == nil else { return }
        let revision = preferenceRevision
        let attempt = recoveryAttempt
        let active = enabled && !recoveringAfterQuit
        let tick = Task { [worker] in
            await worker.tick(processes: processes, reservation: reservation, visibleAreas: visibleAreas,
                enabled: active, preferenceRevision: revision, trusted: trusted)
        }
        activeTick = tick
        let report = await tick.value
        activeTick = nil
        guard !finishing, !yieldingToStage, !stageReserved, !stageOwnsWindows(),
              preferenceRevision == revision, recoveryAttempt == attempt else { return }
        needsPermission = !trusted && ((enabled && !recoveringAfterQuit) || report.pending > 0)
        apply(report)
    }

    private func visibleAreas(_ screens: [ScreenGeometry]) -> [SurfaceRect] {
        guard let first = screens.first else { return [] }
        return screens.map { screen in
            let rect = screen.visibleFrame
            return .init(x: rect.x, y: first.frame.y + first.frame.height - rect.y - rect.height, width: rect.width, height: rect.height)
        }
    }

    private func apply(_ report: PublicBoundaryReport) {
        managedCount = report.managed; pendingRecoveryCount = report.pending
        if recoveringAfterQuit {
            status = report.pending > 0 || report.recoveryBlocked
                ? "正在恢复窗口；已恢复窗口保持原位。" + report.message + "稍后请重试退出 Nearpane。"
                : "窗口已恢复；已恢复窗口保持原位。请重试退出 Nearpane。"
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
        timer?.cancel(); timer = nil
        _ = await activeTick?.value
        let report = await worker.finish(processes: processes, visibleAreas: visibleAreas,
            preferenceRevision: preferenceRevision, trusted: trusted)
        needsPermission = !trusted && report.pending > 0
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
}

protocol PublicBoundaryWorking: Sendable {
    func tick(processes: [PublicBoundaryProcess], reservation: PublicBoundaryReservation?, visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) async -> PublicBoundaryReport
    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) async -> PublicBoundaryReport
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

/// AX and disk I/O stay off the main actor. Every write has a durable before/after
/// record, a process-birth check, a retained AX element and real geometry readback.
private actor PublicBoundaryWorker: PublicBoundaryWorking {
    private struct Journal: Codable { var format = 1; var windows: [PublicBoundaryRecord] }
    private struct Window {
        let pid: Int32, launch: UInt64, number: UInt32, bundle: String
        let element: AXUIElement
        let frame: SurfaceRect
        let onScreen: Bool
        var id: String { "\(pid):\(launch):\(number)" }
    }
    private struct Surface {
        let pid: Int32, number: UInt32
        let frame: SurfaceRect
        let onScreen: Bool
    }
    private let directory: URL
    private var journal: URL { directory.appendingPathComponent("recovery.json") }
    private var entries: [String: PublicBoundaryRecord] = [:]
    private var retained: [String: AXUIElement] = [:]
    private var windowLeases: [String: OrdinaryFileLease] = [:]
    private var previous: [String: SurfaceRect] = [:]
    private var lastReservation: PublicBoundaryReservation?
    private var lease: Int32 = -1
    private var loaded = false
    private var recoverFirst = true
    private var issue: String?
    private var recoveryGate = PublicBoundaryRecoveryGate()
    private var recoveryReasons: [String: PublicBoundaryRecoveryReason] = [:]
    private var recoveryCommitPending = false
    private var fullscreenObservations = Set<String>()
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

    init(directory: URL) { self.directory = directory }
    deinit { if lease >= 0 { _ = flock(lease, LOCK_UN); _ = Darwin.close(lease) } }

    private func load() throws {
        guard !loaded else { return }
        guard directory.standardizedFileURL == directory.resolvingSymlinksInPath().standardizedFileURL else { throw CocoaError(.fileReadNoPermission) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(directory.appendingPathComponent("owner.lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { _ = Darwin.close(fd); throw CocoaError(.fileLocking) }
        lease = fd
        defer { if !loaded && lease >= 0 { _ = flock(lease, LOCK_UN); _ = Darwin.close(lease); lease = -1 } }
        if FileManager.default.fileExists(atPath: journal.path) {
            guard !journal.resolvingSymlinksInPath().path.isEmpty, journal == journal.resolvingSymlinksInPath() else { throw CocoaError(.fileReadNoPermission) }
            let data = try Data(contentsOf: journal)
            guard data.count <= 512 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
            let saved = try JSONDecoder().decode(Journal.self, from: data)
            guard saved.format == 1, saved.windows.count <= 512, saved.windows.allSatisfy(\.valid),
                  Set(saved.windows.map(\.id)).count == saved.windows.count else { throw CocoaError(.fileReadCorruptFile) }
            entries = Dictionary(uniqueKeysWithValues: saved.windows.map { ($0.id, $0) })
        }
        loaded = true
    }

    private func save() throws {
        recoveryCommitPending = true
        guard lease >= 0 else { throw CocoaError(.fileLocking) }
        try JSONEncoder().encode(Journal(windows: entries.values.sorted { $0.id < $1.id })).write(to: journal, options: .atomic)
        // Flush the committed journal before changing a user's window.
        let fd = Darwin.open(journal.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { _ = Darwin.close(fd) }
        guard fsync(fd) == 0 else { throw CocoaError(.fileWriteUnknown) }
        recoveryCommitPending = false
    }

    func tick(processes: [PublicBoundaryProcess], reservation: PublicBoundaryReservation?, visibleAreas: [SurfaceRect],
              enabled: Bool, preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        guard let allowAvoidance = recoveryGate.allowsAdjustment(enabled: enabled, preferenceRevision: preferenceRevision) else {
            return report("窗口避让设置已更新。")
        }
        do { try load() } catch {
            return .init(managed: entries.count, pending: entries.count,
                message: "无法打开避让恢复记录，已停止调整窗口。" + error.localizedDescription, recoveryBlocked: true)
        }
        if !allowAvoidance && entries.isEmpty {
            // A failed final fsync is still unfinished recovery, even when all
            // windows restored in memory. Retry that commit before reporting it.
            if recoveryCommitPending {
                do { try save() }
                catch { return report("窗口恢复记录尚未确认保存：" + error.localizedDescription) }
            }
            return report("窗口避让已关闭。")
        }
        guard trusted else {
            invalidateGeometryObservations()
            return report(!entries.isEmpty ? "等待辅助功能授权，以恢复尚未还原的窗口。" :
                allowAvoidance ? "窗口避让需要辅助功能授权。音乐与截图仍可使用；可暂不开启避让。" : "窗口避让已关闭。")
        }
        observationRound &+= 1
        guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
        let windows = snapshot(processes)
        guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
        do {
            if recoverFirst || !allowAvoidance || reservation != lastReservation {
                let generation = desktopGate.generation
                try restore(windows: windows, visibleAreas: visibleAreas)
                guard generation == desktopGate.generation else {
                    recoverFirst = true
                    return report(desktopPauseMessage())
                }
                recoverFirst = false
                lastReservation = reservation
                previous.removeAll()
            }
            guard allowAvoidance, let reservation else {
                return report(entries.isEmpty ? "窗口避让已关闭，已还原 Nearpane 调整的窗口。" : recoveryMessage())
            }
            // Never fight the user while dragging/resizing a window.
            guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else { return report("正在移动窗口，松开后继续避让。") }
            var unavailable = unmatchedVisibleFrames.filter {
                (try? PublicBoundaryPolicy.correction($0, reservation: reservation)) != nil
            }.count
            if unavailable > 0 { issue = "部分窗口的系统信息不足，暂时无法确认其普通窗口身份。" }
            for window in windows where window.onScreen {
                if Task.isCancelled { break }
                let prior = previous[window.id]
                previous[window.id] = window.frame
                if entries[window.id]?.owns(window.frame) == true ||
                    prior.map({ !PublicBoundaryPolicy.close($0, window.frame) }) == true {
                    userGeometry.remove(window.id)
                }
                guard let prior, PublicBoundaryPolicy.close(prior, window.frame) else { continue }
                guard ordinary(window.element, forRecovery: false) else { continue }
                try confirmPendingAdjustment(window)
                guard let target = try PublicBoundaryPolicy.correction(window.frame, reservation: reservation, minimum: minimum(window.element)) else {
                    if let record = entries[window.id], !record.owns(window.frame),
                       stableUserGeometry(record, element: window.element, current: window.frame) {
                        try retireUserAdjustedRecord(record)
                    }
                    continue
                }
                guard settable(window.element, from: window.frame, to: target) else {
                    unavailable += 1; issue = "应用未允许调整这扇窗口。"; continue
                }
                do { if try adjust(window, to: target) { previous[window.id] = target } }
                catch { unavailable += 1; issue = error.localizedDescription }
            }
            let live = Set(windows.map(\.id))
            previous = previous.filter { live.contains($0.key) }
            elementGenerations = elementGenerations.filter { entries[$0.key] != nil }
            userGeometry.retain(Set(entries.keys))
            completedGeometry.retain(Set(entries.keys))
            awaitingAdjustmentConfirmation = awaitingAdjustmentConfirmation.filter { entries[$0.key] == $0.value }
            appliedGeometry.retain(Set(awaitingAdjustmentConfirmation.keys))
            return report(unavailable > 0 ? "有 \(unavailable) 扇窗口未完成避让：\(issue ?? "应用未接受尺寸调整")" :
                "窗口避让已开启，已调整 \(entries.count) 扇普通窗口。原生全屏不预留边缘。")
        } catch { return report("窗口恢复记录未能保存，已停止调整。" + error.localizedDescription) }
    }

    func finish(processes: [PublicBoundaryProcess], visibleAreas: [SurfaceRect],
                preferenceRevision: UInt64, trusted: Bool) -> PublicBoundaryReport {
        recoveryGate.beginRecovery(preferenceRevision: preferenceRevision)
        do {
            try load()
            guard entries.isEmpty || trusted else {
                invalidateGeometryObservations()
                return report("等待辅助功能授权，以恢复尚未还原的窗口。")
            }
            observationRound &+= 1
            var windows: [Window] = []
            if !entries.isEmpty {
                guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
                windows = snapshot(processes)
                guard ordinaryDesktop() else { return report(desktopPauseMessage()) }
            }
            try restore(windows: windows, visibleAreas: visibleAreas)
            if entries.isEmpty, lease >= 0 { _ = flock(lease, LOCK_UN); _ = Darwin.close(lease); lease = -1; loaded = false }
            return report(entries.isEmpty ? "窗口已还原，避让已停止。" : recoveryMessage())
        } catch {
            return .init(managed: entries.count, pending: entries.count,
                message: "窗口恢复记录尚未确认保存：" + error.localizedDescription, recoveryBlocked: true)
        }
    }

    private func report(_ message: String) -> PublicBoundaryReport {
        .init(managed: entries.count, pending: entries.count, message: message, recoveryBlocked: recoveryCommitPending)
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
        let reading = desktopProbe.read()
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
        return userGeometry.observe(record: record,
            sample: .init(pid: surface.pid, launch: image.launch, window: surface.number, frame: surface.frame),
            axFrame: lastAX, ordinaryConfirmed: true, elementGeneration: elementGeneration,
            desktopGeneration: generation, round: observationRound, uptime: ProcessInfo.processInfo.systemUptime)
    }

    private func geometryGeneration(_ key: String, element: AXUIElement) -> UUID {
        if let old = elementGenerations[key], CFEqual(old.element, element) { return old.generation }
        let generation = UUID()
        elementGenerations[key] = (element, generation)
        return generation
    }

    private func retireUserAdjustedRecord(_ record: PublicBoundaryRecord) throws {
        guard entries[record.id] == record, ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
        entries.removeValue(forKey: record.id)
        do { try save() }
        catch { entries[record.id] = record; throw error }
        retained.removeValue(forKey: record.id)
        windowLeases.removeValue(forKey: record.id)
        previous.removeValue(forKey: record.id)
        userGeometry.remove(record.id)
        completedGeometry.remove(record.id)
        appliedGeometry.remove(record.id)
        awaitingAdjustmentConfirmation.removeValue(forKey: record.id)
        elementGenerations.removeValue(forKey: record.id)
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
              ordinaryDesktop(), generation == desktopGate.generation, entries[window.id] == record else { return }
        entries[window.id] = confirmed
        do { try save() }
        catch { entries[window.id] = record; throw error }
        // Keep the original/applied frames, retained AX element and window lease.
        // This acknowledges an adjustment; it does not complete recovery.
        awaitingAdjustmentConfirmation.removeValue(forKey: window.id)
        appliedGeometry.remove(window.id)
    }

    private func adjust(_ window: Window, to target: SurfaceRect) throws -> Bool {
        try verifyProcess(window.pid, launch: window.launch, bundle: window.bundle)
        guard ordinaryDesktop(), !CGEventSource.buttonState(.combinedSessionState, button: .left),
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
        awaitingAdjustmentConfirmation.removeValue(forKey: window.id)
        appliedGeometry.remove(window.id)
        entries[window.id] = .init(pid: window.pid, launch: window.launch, window: window.number, bundle: window.bundle,
            original: original, applied: target, pendingFrames: [current,
                .init(x: current.x, y: current.y, width: target.width, height: target.height)])
        retained[window.id] = window.element
        try save()
        awaitingAdjustmentConfirmation[window.id] = entries[window.id]
        do {
            try write(window.element, target, expectedCurrent: current)
            guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
            guard let actual = frame(window.element), ordinary(window.element, forRecovery: false),
                  surfaceMatches(pid: window.pid, launch: window.launch, number: window.number, frame: actual) else { throw WindowWriteError.inaccessible }
            guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
            let pending = entries[window.id]
            entries[window.id]?.applied = actual; entries[window.id]?.pendingFrames = []
            userGeometry.remove(window.id)
            do { try save() }
            catch { entries[window.id] = pending; throw error }
            awaitingAdjustmentConfirmation.removeValue(forKey: window.id)
            guard PublicBoundaryPolicy.close(actual, target) else {
                throw NSError(domain: "Nearpane.Boundary", code: 1, userInfo: [NSLocalizedDescriptionKey: "应用限制了窗口的最小尺寸或位置。"])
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
        for (key, record) in entries {
            if record.isClosed(windowLookup(record.window)) {
                entries.removeValue(forKey: key); retained.removeValue(forKey: key); windowLeases.removeValue(forKey: key); continue
            }
            // Read failure is not proof that the process ended. Retain its
            // journal until the original window's absence or PID reuse is known.
            guard let processImage = try? OrdinaryProcessImage.read(record.pid) else {
                recoveryReasons[key] = .identityUnavailable; continue
            }
            if processImage.launch != record.launch {
                entries.removeValue(forKey: key); retained.removeValue(forKey: key); windowLeases.removeValue(forKey: key); continue
            }
            guard ordinaryDesktop() else { recoveryReasons[key] = .desktopUnavailable; continue }
            guard let element = matches[key]?.element ?? retained[key] else {
                recoveryReasons[key] = fullscreenObservations.contains(key) ? .fullscreen : .inaccessible; continue
            }
            if (attribute(element, "AXFullScreen") as? Bool) == true {
                recoveryReasons[key] = .fullscreen; continue
            }
            guard ordinary(element, forRecovery: true), let current = frame(element) else {
                recoveryReasons[key] = .inaccessible; continue
            }
            // Preserve a real later user move, but never retire the recovery
            // obligation from one temporary Mission Control/App Exposé frame.
            guard record.owns(current) else {
                if stableUserGeometry(record, element: element, current: current) {
                    try retireUserAdjustedRecord(record)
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
            // A crash or AX refusal between restoring size and position
            // must leave enough durable evidence to retry that partial write.
            entries[key]?.prepareRecovery(from: current, to: target)
            try save()
            do {
                try write(element, target, expectedCurrent: current)
                guard ordinaryDesktop() else { recoveryReasons[key] = .desktopUnavailable; continue }
                if let actual = frame(element) {
                    guard ordinary(element, forRecovery: true), ordinaryDesktop() else {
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
                        entries.removeValue(forKey: key); retained.removeValue(forKey: key); windowLeases.removeValue(forKey: key)
                    } else {
                        entries[key]?.applied = actual; entries[key]?.pendingFrames = []
                        recoveryReasons[key] = .geometryRefused
                    }
                } else { recoveryReasons[key] = .readbackUnavailable }
            } catch WindowWriteError.inaccessible { recoveryReasons[key] = .inaccessible }
            catch WindowWriteError.desktopUnavailable { recoveryReasons[key] = .desktopUnavailable }
            catch { recoveryReasons[key] = .writeFailed }
        }
        try save()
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
                }
            } catch { continue }
        }
        guard !completed.isEmpty, ordinaryDesktop(), generation == desktopGate.generation else { return }
        for record in completed { entries.removeValue(forKey: record.id) }
        do { try save() }
        catch {
            // Retain both the in-memory obligation and its existing window lease
            // until the retirement has crossed the same durable save barrier.
            for record in completed { entries[record.id] = record }
            throw error
        }
        for record in completed {
            retained.removeValue(forKey: record.id)
            windowLeases.removeValue(forKey: record.id)
            previous.removeValue(forKey: record.id)
            recoveryReasons.removeValue(forKey: record.id)
            userGeometry.remove(record.id)
            completedGeometry.remove(record.id)
            elementGenerations.removeValue(forKey: record.id)
        }
    }

    private func recoveryGeometry(_ number: UInt32) -> Surface? {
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
        let owner = OrdinaryOwnerIdentity()
        try owner.verify(pid, launch: launch, bundle: bundle)
    }

    private func windowLookup(_ number: UInt32) -> PublicBoundaryWindowLookup {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]] else { return .unavailable }
        if rows.isEmpty { return .absent }
        guard let row = rows.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number }),
              let owner = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, owner > 0 else { return .unavailable }
        return .present(owner: owner)
    }

    private func liveSurfaceMatches(_ window: Window) -> Bool {
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, window.number) as? [[String: Any]], rows.count == 1,
              let row = rows.first, (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == window.pid,
              (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
              let bounds = row[kCGWindowBounds as String] as? [String: Any],
              let rectangle = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
        return PublicBoundaryPolicy.close(window.frame, .init(x: rectangle.minX, y: rectangle.minY, width: rectangle.width, height: rectangle.height), tolerance: 2)
    }

    private func snapshot(_ processes: [PublicBoundaryProcess]) -> [Window] {
        unmatchedVisibleFrames = []
        fullscreenObservations.removeAll()
        guard let raw = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let surfaces: [Surface] = raw.compactMap { row in
            guard (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rectangle = CGRect(dictionaryRepresentation: bounds as CFDictionary), rectangle.width > 0, rectangle.height > 0 else { return nil }
            return .init(pid: pid, number: number, frame: .init(x: rectangle.minX, y: rectangle.minY, width: rectangle.width, height: rectangle.height),
                         onScreen: (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true)
        }
        var result: [Window] = []
        for process in processes {
            if Task.isCancelled { break }
            guard let birth = try? OrdinaryProcessImage.read(process.pid).launch else { continue }
            let app = AXUIElementCreateApplication(process.pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            let owned = surfaces.filter { $0.pid == process.pid }
            guard let elements = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else {
                unmatchedVisibleFrames += owned.filter { $0.onScreen }.map(\.frame); continue
            }
            var used = Set<UInt32>()
            for element in elements.prefix(128) {
                AXUIElementSetMessagingTimeout(element, 0.15)
                guard let rectangle = frame(element) else { continue }
                let candidates = owned.filter { PublicBoundaryPolicy.close($0.frame, rectangle, tolerance: 2) }
                guard candidates.count == 1, let candidate = candidates.first else { continue }
                let fullscreen = (attribute(element, "AXFullScreen") as? Bool) == true
                if fullscreen { fullscreenObservations.insert("\(process.pid):\(birth):\(candidate.number)") }
                if attribute(element, kAXSubroleAttribute) as? String != kAXStandardWindowSubrole || fullscreen {
                    used.insert(candidate.number); continue
                }
                guard ordinary(element, forRecovery: true), used.insert(candidate.number).inserted else { continue }
                result.append(.init(pid: process.pid, launch: birth, number: candidate.number, bundle: process.bundle,
                    element: element, frame: rectangle, onScreen: candidate.onScreen))
            }
            unmatchedVisibleFrames += owned.filter { $0.onScreen && !used.contains($0.number) }.map(\.frame)
        }
        return result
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
    private func minimum(_ element: AXUIElement) -> SurfaceRect {
        guard let value = attribute(element, "AXMinSize"), CFGetTypeID(value) == AXValueGetTypeID() else { return .init(width: 1, height: 1) }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return .init(width: 1, height: 1) }
        return .init(width: size.width, height: size.height)
    }
    private enum WindowWriteError: LocalizedError {
        case inaccessible, refused, desktopUnavailable
        var errorDescription: String? {
            switch self {
            case .inaccessible: "窗口暂不可访问，等待应用重新提供窗口信息。"
            case .refused: "应用未接受窗口的位置或尺寸调整。"
            case .desktopUnavailable: "系统窗口状态正在变化，窗口调整与恢复已暂缓。"
            }
        }
    }

    private func write(_ element: AXUIElement, _ rect: SurfaceRect, expectedCurrent: SurfaceRect) throws {
        guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
        var size = CGSize(width: rect.width, height: rect.height), point = CGPoint(x: rect.x, y: rect.y)
        guard let current = frame(element), let s = AXValueCreate(.cgSize, &size), let p = AXValueCreate(.cgPoint, &point) else { throw WindowWriteError.inaccessible }
        guard PublicBoundaryPolicy.close(current, expectedCurrent),
              !CGEventSource.buttonState(.combinedSessionState, button: .left) else { throw WindowWriteError.desktopUnavailable }
        if current.width != rect.width || current.height != rect.height {
            guard ordinary(element, forRecovery: true), ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
            guard AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, s) == .success else { throw WindowWriteError.refused }
        }
        guard ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
        guard let afterSize = frame(element) else { throw WindowWriteError.inaccessible }
        if afterSize.x != rect.x || afterSize.y != rect.y {
            guard ordinary(element, forRecovery: true), ordinaryDesktop() else { throw WindowWriteError.desktopUnavailable }
            guard AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, p) == .success else { throw WindowWriteError.refused }
        }
    }
}
