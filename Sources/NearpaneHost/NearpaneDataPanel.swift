import AppKit
import SwiftUI
import NearpaneUI
import NearpaneCore
#if canImport(NearpaneVoice)
import NearpaneVoice
#endif

private actor DailyNotebookRecovery {
    func change(_ archive: PersonalArchive, enabled: Bool) throws {
        try archive.setHistory(enabled)
    }

    func clear(_ archive: PersonalArchive) throws {
        try archive.clearHistory()
    }

    func save(_ archive: PersonalArchive) throws {
        try archive.checkpoint { try NotebookRecoveryText.read(in: $0) }
    }
}

/// Recovery creates an independent copy. Clearing generated snapshots never edits live notes.
@MainActor
final class NearpaneDataPanel: NSObject, ObservableObject {
    static let shared = NearpaneDataPanel()
    private weak var window: NSWindow?
    private var picker: NSOpenPanel?
    private var archive: PersonalArchive?
    private weak var configurationHost: HostSession?
    private var prepare: (@MainActor () async -> Bool)?
    private var acceptsWrites: @MainActor () -> Bool = { true }
    private(set) var historyChange: Task<Bool, Never>?
    private var operation: Task<Void, Never>?
    @Published fileprivate var hasHistoryFolder = false
    @Published fileprivate var keepHistory = false
    @Published fileprivate var historyWarning = false
    private let daily = DailyNotebookRecovery()
    private var scheduler: Task<Void, Never>?
    // An unsuccessful removal of the persistent opt-in still means the
    // user asked to stop. Do not restart a scheduler in this live session.
    private var historyPausedProfiles: Set<URL> = []
    private var epoch = 0
    private var usageEpoch = 0
    private(set) var isTransferring = false
    var transferWait: String? {
        committingWriting ? "正在保存已加入的笔记和待办。请等保存完成后再试。" : nil
    }

    func presentTransfer() {
        window?.makeKeyAndOrderFront(nil)
        message(transferWait ?? "正在复制资料，请完成或取消后再退出。", warning: true)
    }
    @Published fileprivate var report: PersonalArchive.Report?
    @Published private(set) var diskUsage: ProfileFootprint?
    @Published private(set) var recoveryPreview: PersonalArchive.Preview?
    @Published private var writingCopy: PersonalArchive.Transfer?
    var recoveredWriting: URL? { writingCopy?.folder }
    @Published private(set) var writingPlan: RecoveredWriting.Plan?
    @Published private var committingWriting = false
    @Published private(set) var inspectingCopy = false
    @Published private(set) var measuring = false
    @Published private(set) var busy = false
    @Published fileprivate var status = ""
    @Published fileprivate var failure = false
    @Published private(set) var canRecoverWritingOnly = false
    @Published private(set) var canBackupWritingOnly = false
    @Published fileprivate var result: URL?
    weak var writingModules: EmbeddedModules?
#if canImport(NearpaneVoice)
    @Published private(set) var voicePlan: VoiceBackupPlan?
    @Published private(set) var planningVoice = false
#endif
#if DEBUG
    // Exercise the production save, cancellation and copy path without a modal picker.
    var testDestination: URL?
    var testPicker: (@MainActor (Bool, @escaping @MainActor (URL?) -> Void) -> Void)?
    var transferMessage: String { status }
    var historyIsScheduled: Bool { scheduler.map { !$0.isCancelled } ?? false }
#endif

    func configure(root: URL, host: HostSession? = nil, acceptsWrites: @escaping @MainActor () -> Bool = { true },
                   prepare: @escaping @MainActor () async -> Bool) {
        // Replacing the data profile is a service-lifecycle transition, not
        // merely hiding the settings page. Retire the old scheduler here.
        cancelHistoryScheduler()
        hide()
        writingCopy = nil
        result = nil
        self.acceptsWrites = acceptsWrites
        archive = PersonalArchive(root: root)
        configurationHost = host
        self.prepare = prepare
        schedule()
    }

    private func cancelHistoryScheduler() {
        scheduler?.cancel()
        scheduler = nil
    }

    private func schedule(immediate: Bool = true) {
        cancelHistoryScheduler()
        guard let archive else { return }
        hasHistoryFolder = archive.hasHistoryFolder
        if historyPausedProfiles.contains(archive.root.standardizedFileURL) {
            // The persistent opt-out failed; do not let reconfiguration of the
            // same live profile erase the user's intent. Keep a retryable Off.
            keepHistory = true
            historyWarning = true
            return
        }
        historyWarning = false
        do {
            keepHistory = try archive.historyOptIn()
        } catch {
            keepHistory = false
            historyWarning = true
            return
        }
        guard keepHistory else { return }
        guard hasHistoryFolder else { historyWarning = true; return }
        scheduler = Task { [weak self, daily] in
            // Clearing copies must not trigger immediate re-creation.
            if !immediate {
                do { try await Task.sleep(for: .seconds(3600)) } catch { return }
            }
            while !Task.isCancelled {
                do {
                    try await daily.save(archive)
                    if !Task.isCancelled { self?.historyWarning = false }
                } catch {
                    if !Task.isCancelled { self?.historyWarning = true }
                }
                do { try await Task.sleep(for: .seconds(3600)) } catch { return }
            }
        }
    }

    private func mayWrite() -> Bool {
        guard acceptsWrites() else {
            message("Nearpane 正在退出，未开始新的资料操作。", warning: true)
            return false
        }
        return true
    }

    func changeHistory(clear: Bool = false) {
        guard let archive, !busy, mayWrite() else { return }
        let enabled = !keepHistory
        // Stop any in-flight checkpoint before queuing its state change.
        // A cancellation during a copy is checked again before publication.
        cancelHistoryScheduler()
        busy = true
        let generation = epoch
        historyChange = Task {
            defer {
                if generation == epoch {
                    busy = false
                    historyChange = nil
                }
            }
            do {
                if clear { try await daily.clear(archive) }
                else { try await daily.change(archive, enabled: enabled) }
            } catch {
                if generation == epoch {
                    if !clear && !enabled {
                        historyPausedProfiles.insert(archive.root.standardizedFileURL)
                        historyWarning = true
                        message(error.localizedDescription + "\n本次会话已停止生成文字副本。关闭设置尚未保存，请恢复目录权限并再次关闭，以免重启后恢复保存。", warning: true)
                    } else {
                        message(error.localizedDescription, warning: true)
                        schedule(immediate: false)
                    }
                }
                return false
            }
            if generation == epoch {
                if clear { hasHistoryFolder = archive.hasHistoryFolder }
                else { historyPausedProfiles.remove(archive.root.standardizedFileURL) }
                schedule(immediate: !clear)
            }
            return true
        }
    }

    fileprivate func revealHistory() {
        guard let archive, archive.hasHistoryFolder else { return }
        NSWorkspace.shared.open(archive.history)
    }

    // The retained host owns the window. Leaving this page must not cancel
    // an in-flight copy or recreate its progress model.
    func content(in parent: NSWindow) -> some View {
        ScrollView {
            DataStorageView(model: self).frame(maxWidth: .infinity, alignment: .leading)
        }.onAppear { [weak parent] in
            self.window = parent
            if !self.busy && self.report == nil && self.result == nil { self.refresh() }
        }.onDisappear { self.leavePage() }
    }

    private func dismissPicker() {
        // A queued OK can arrive after cancellation or after the next sheet opens.
        // Retire this particular panel before calling AppKit, which may reenter.
        let previous = picker
        picker = nil
        previous?.cancel(nil)
    }

    func leavePage() {
        dismissPicker()
        recoveryPreview = nil
        writingPlan = nil
#if canImport(NearpaneVoice)
        // Speech is an explicit one-time choice, not a saved preference.
        if voicePlan != nil { voicePlan = nil; message("") }
#endif
        // Only the inventory scan belongs to the page. Never reset the transfer
        // guard or cancel a user-requested write when navigating away.
        guard operation != nil, !isTransferring else { return }
        reset()
    }

    func concealForPresentation() { leavePage() }

    func hide() {
        // Closing or hiding this UI never changes the user's automatic
        // history preference or stops the background scheduler.
        reset()
        window = nil
    }

    private func reset() {
        epoch += 1
        usageEpoch += 1
#if canImport(NearpaneVoice)
        voicePlan = nil
        planningVoice = false
#endif
        isTransferring = false
        operation?.cancel()
        operation = nil
        historyChange = nil
        dismissPicker()
        report = nil
        recoveryPreview = nil
        writingPlan = nil
        committingWriting = false
        inspectingCopy = false
        diskUsage = nil
        measuring = false
        status = ""
        busy = false
        failure = false
        canRecoverWritingOnly = false
        canBackupWritingOnly = false
    }

    deinit { scheduler?.cancel() }

    fileprivate var selectedBytes: Int64 {
        let ordinary = report?.size ?? 0
#if canImport(NearpaneVoice)
        return ordinary + (voicePlan?.bytes ?? 0)
#else
        return ordinary
#endif
    }

    fileprivate var canCancelTransfer: Bool {
#if canImport(NearpaneVoice)
        (isTransferring && !committingWriting) || planningVoice || measuring || inspectingCopy
#else
        (isTransferring && !committingWriting) || measuring || inspectingCopy
#endif
    }

    func stop() {
        guard !committingWriting else { return }
        operation?.cancel()
    }

    func collapseUsage() {
        usageEpoch += 1
        if measuring { stop() }
        diskUsage = nil
    }

    func measure() {
        guard !busy, let archive else { return }
        measuring = true
        diskUsage = nil
        let requestedUsage = usageEpoch
        run("", transferring: false, work: {
            try ProfileFootprint.read(root: archive.root)
        }) { usage in
            if requestedUsage == self.usageEpoch { self.diskUsage = usage }
        }
    }

    func refresh() {
        guard let archive else { return }
        guard !busy else { return }
#if canImport(NearpaneVoice)
        voicePlan = nil
#endif
        let refreshUsage = diskUsage != nil
        let requestedUsage = usageEpoch
        diskUsage = nil
        run("正在统计本机资料…", transferring: false, backupWritingFallback: true, work: {
            let report = try archive.report()
            let usage = refreshUsage ? try ProfileFootprint.read(root: archive.root) : nil
            return (report, usage)
        }) { result in
            let (report, usage) = result
            self.report = report
            if requestedUsage == self.usageEpoch { self.diskUsage = usage }
            if let free = report.free, free < 256 * 1024 * 1024 {
                self.message("本机磁盘空间较少。请尽快腾出空间或备份到其他磁盘。", warning: true)
            } else {
                self.message("备份不含登录信息、应用程序及模块安装包。")
            }
        }
    }

    private func message(_ text: String, warning: Bool = false) {
        status = text
        failure = warning
        canRecoverWritingOnly = false
        canBackupWritingOnly = false
    }

    private func finishTransfer(_ transfer: PersonalArchive.Transfer, _ summary: String) {
        if writingCopy?.folder != transfer.folder { writingCopy = nil }
        result = transfer.folder
        let warnings = transfer.notices.warnings
        let outcome = transfer.notices.mediaNotice == nil ? summary : "副本已保存，截图原件未通过完整性核对。"
        message(([outcome] + warnings).joined(separator: "\n"))
    }

    fileprivate func revealCaptures() {
        do {
            guard let folder = try archive?.capturesFolder(), NSWorkspace.shared.open(folder) else {
                message("未找到截图原件目录，请刷新后再试。", warning: true)
                return
            }
        } catch { message(error.localizedDescription, warning: true) }
    }

    fileprivate func revealResult() {
        guard let result else { return }
        guard let values = try? result.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              values.isDirectory == true, values.isSymbolicLink != true else {
            message("找不到上次的副本。若已移动，请从新位置重新选择备份。", warning: true)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([result])
    }

    private func offerWritingBackup(after reason: String) {
        message(reason + "\n可只备份笔记和待办，其他资料不会包含在副本中。也可修复后重试完整备份。", warning: true)
        canBackupWritingOnly = true
    }

    private func run<T: Sendable>(_ progress: String, transferring: Bool, flush: Bool = false,
                                  flushConfiguration: Bool = true,
                                  writingFallback: Bool = false, backupWritingFallback: Bool = false,
                                  work: @escaping @Sendable () async throws -> T,
                                  done: @escaping @MainActor (T) -> Void) {
        // Also check the callback of a sheet opened before termination began.
        guard !busy, !transferring || mayWrite() else { return }
        busy = true
        isTransferring = transferring
        if !measuring {
            message(progress)
        }
        let generation = epoch
        operation = Task {
            defer {
                if generation == epoch {
                    busy = false
                    isTransferring = false
                    operation = nil
                    measuring = false
                    inspectingCopy = false
                    committingWriting = false
#if canImport(NearpaneVoice)
                    planningVoice = false
#endif
                }
            }
            guard generation == epoch else { return }
            if flush, !Task.isCancelled {
                guard await prepare?() == true else {
                    if generation == epoch { message("记事本或待办仍有未保存的内容。请重试保存后再备份。", warning: true) }
                    return
                }
                // A consistent copy of the old configuration can still lose a
                // live module choice. Drain the same ordered writer as quit,
                // without stopping the host or replaying rejected changes.
                if flushConfiguration, !Task.isCancelled, generation == epoch, let host = configurationHost,
                   !(await host.finishConfigurationSaving(retryFailed: true)) {
                    if generation == epoch {
                        let reason = "设置尚未保存。请检查磁盘空间和写入权限后再备份。"
                        if backupWritingFallback { offerWritingBackup(after: reason) }
                        else { message(reason, warning: true) }
                    }
                    return
                }
            }
            guard !Task.isCancelled else {
                if generation == epoch { message("已取消。当前资料保持原样。") }
                return
            }
            let worker = Task.detached(priority: .utility, operation: work)
            do {
                let value = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                // A read-only worker may finish on the same turn as a cancel.
                // Ignore late data, but still report a completed write if the
                // transfer already published its independent copy.
                if !transferring { try Task.checkCancellation() }
                if generation == epoch { done(value) }
            } catch is CancellationError {
                if generation == epoch && !measuring { message("已取消。当前资料保持原样。") }
            } catch {
                if generation == epoch {
                    if backupWritingFallback { offerWritingBackup(after: error.localizedDescription) }
                    else {
                        message(error.localizedDescription, warning: true)
                        canRecoverWritingOnly = writingFallback
                    }
                }
            }
        }
    }

    fileprivate func reveal(_ group: PersonalArchive.Group) {
        do {
            guard let folder = try archive?.folder(group), NSWorkspace.shared.open(folder) else {
                message("没有找到该资料目录。请刷新后再试。", warning: true)
                return
            }
        } catch { message(error.localizedDescription, warning: true) }
    }

    private func choose(_ title: String, _ prompt: String, destination: Bool,
                        completion: @escaping @MainActor (URL) -> Void) {
        guard mayWrite() else { return }
#if DEBUG
        if destination, let testDestination, !busy { completion(testDestination); return }
#endif
        guard picker == nil, !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = destination
        panel.message = title
        panel.prompt = prompt
        panel.treatsFilePackagesAsDirectories = false
        picker = panel
        let finish: @MainActor (URL?) -> Void = { [weak self, weak panel] url in
            guard let self, let panel, self.picker === panel else { return }
            self.picker = nil
            if let url { completion(url) }
        }
#if DEBUG
        if let testPicker { testPicker(destination, finish); return }
#endif
        guard let window else { picker = nil; return }
        panel.beginSheetModal(for: window) { response in
            finish(response == .OK ? panel.url : nil)
        }
    }

#if canImport(NearpaneVoice)
    func selectSpeech(audio: Bool?) {
        guard !busy, mayWrite(), let archive else { return }
        voicePlan = nil
        message("")
        guard let audio else { return }
        guard let voice = writingModules?.voice else {
            message("语音资料暂不可用。", warning: true)
            return
        }
        planningVoice = true
        run("正在核对语音片段…", transferring: false, work: {
            try archive.requireVoiceDatabase()
            return try await voice.previewVoiceBackup(includeAudio: audio)
        }) { plan in
            self.voicePlan = plan
            self.message("请核对语音范围后再创建备份。")
        }
    }
#endif

    func backup(writingOnly: Bool = false) {
        guard let archive else { return }
        if writingOnly {
            guard canBackupWritingOnly else { return }
            // The same backup action changes scope only after a full-backup
            // failure. The chooser repeats the limited scope before any write.
            choose("只保存当前可读取的笔记和待办。副本未经加密，不含历史原件、计算草稿、生词或其他资料。", "仅备份笔记和待办", destination: true) { folder in
                guard self.canBackupWritingOnly else { return }
                self.run("正在核验并备份笔记和待办…", transferring: true, flush: true, flushConfiguration: false, work: {
                    try archive.backupResult(to: folder, writingOnly: true)
                }) { final in
                    self.finishTransfer(final, "已仅备份笔记和待办。历史原件、计算草稿、生词及其他资料未备份。")
                }
            }
            return
        }
#if canImport(NearpaneVoice)
        if let plan = voicePlan, let voice = writingModules?.voice {
            choose("备份含记事本原件及恢复文件，未经加密。\(plan.summary)。只含已保存的语音文字与所选原音，不含草稿和修订历史。", "创建备份", destination: true) { folder in
                guard self.voicePlan == plan else { return }
                self.voicePlan = nil
                self.run("正在核验并复制语音和其他资料…", transferring: true, flush: true, backupWritingFallback: true, work: {
                    try archive.requireVoiceDatabase()
                    return try await archive.backupResult(to: folder, voiceBytes: plan.bytes) { stage in
                        try await voice.stageVoiceBackup(plan, in: stage)
                    }
                }) { final in
                    self.finishTransfer(final, "已备份。\(plan.summary)。语音副本可在 VoiceExport 中查看。")
                }
            }
            return
        }
        guard voicePlan == nil else { message("语音资料暂不可用，请重新选择。", warning: true); return }
#endif
        choose("备份含记事本原件、恢复文件及其他私人资料，未经加密。不含语音板录音与转写。请选择可信位置。", "创建备份", destination: true) { folder in
            self.run("正在备份并校验，请暂停编辑和截图…", transferring: true, flush: true, backupWritingFallback: true, work: {
                try archive.backupResult(to: folder)
            }) { final in
                self.finishTransfer(final, "备份完成。请妥善保管整个备份文件夹。")
            }
        }
    }

    func recover(writingOnly: Bool = false) {
        guard let archive else { return }
#if canImport(NearpaneVoice)
        voicePlan = nil
#endif
        choose("选择包含 Nearpane-Backup.json 的备份文件夹。", "选择备份", destination: false) { source in
            self.choose("将资料取回到一个新文件夹。不会替换当前资料。", "取回副本", destination: true) { destination in
                guard !self.busy, self.mayWrite() else { return }
                self.inspectingCopy = true
                self.run("正在读取备份清单…", transferring: false, writingFallback: !writingOnly, work: {
                    try archive.preview(source, to: destination, writingOnly: writingOnly)
                }) { preview in
                    self.recoveryPreview = preview
                    self.message("")
                }
            }
        }
    }

    func reviewRecoveredWriting() {
        guard !busy, let copy = writingCopy, result == copy.folder, let archive, let modules = writingModules else { return }
        inspectingCopy = true
        run("正在核对取回的笔记和待办…", transferring: false, work: {
            let source = try archive.verifiedWriting(in: copy) { try RecoveredWriting(directory: $0) }
            return try await modules.reviewWriting(source)
        }) { plan in
            self.result = copy.folder
            self.writingPlan = plan
            self.message("")
        }
    }

    func dismissWriting() { writingPlan = nil }

    func confirmWriting(scope: RecoveredWriting.Plan.Scope = .all) {
        guard !busy, let plan = writingPlan?.selecting(scope), plan.canAdd, let copy = writingCopy,
              result == copy.folder, let archive, let modules = writingModules, mayWrite() else { return }
        writingPlan = nil
        // The selected data is already in memory. Once admitted, saving must
        // drain completely, just like keyboard input and pending text exports.
        committingWriting = true
        run("正在加入笔记和待办…", transferring: true, work: {
            // The review sheet may have stayed open while the copy moved.
            try archive.verifiedWriting(in: copy) { _ in () }
            try await modules.addWriting(plan)
        }) { _ in
            self.result = copy.folder
            // A user who brought back only one collection may still need the other.
            if scope == .all { self.writingCopy = nil }
            self.diskUsage = nil
            self.report = nil
            self.message("已加入 \(plan.notes) 段笔记和 \(plan.tasks) 项待办。原副本已保留。")
        }
    }

    func dismissRecovery() { recoveryPreview = nil }

    func confirmRecovery() {
        guard let archive, let preview = recoveryPreview, !busy, mayWrite() else { return }
        recoveryPreview = nil
        run("正在校验并取回副本…", transferring: true, writingFallback: !preview.writingOnly, work: {
            try archive.recoverResult(preview)
        }) { final in
            self.writingCopy = final.notices.health == .ready ? final : nil
            let speech = preview.report.count(.speech) > 0
            self.finishTransfer(final, speech ? "已取回独立副本。转写与所选原音在 VoiceExport 中，未导入当前资料库。" : "已取回独立副本。当前应用中的内容未改变。")
        }
    }
}

private typealias StorageState<Value> = State<Value>

private struct DataStorageView: View {
    private func storageSize(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @ObservedObject var model: NearpaneDataPanel
    @StorageState private var showingDisk = false
    @StorageState private var confirmingClear = false
    @StorageState private var restoreScope = RecoveredWriting.Plan.Scope.all

    @ViewBuilder var body: some View {
        if let plan = model.writingPlan {
            VStack(alignment: .leading, spacing: 14) {
                Text("核对取回的记录").font(.headline)
                Text(plan.summary)
                if plan.notes > 0 && plan.tasks > 0 {
                    Picker("加入范围", selection: $restoreScope) {
                        Text("全部").tag(RecoveredWriting.Plan.Scope.all)
                        Text("仅笔记").tag(RecoveredWriting.Plan.Scope.notes)
                        Text("仅待办").tag(RecoveredWriting.Plan.Scope.tasks)
                    }.pickerStyle(.segmented).accessibilityIdentifier("storage-writing-scope")
                }
                if !plan.previousText.isEmpty {
                    DisclosureGroup("查看冲突原文") {
                        ScrollView {
                            Text(verbatim: plan.previousText)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 150)
                    }
                }
                Text("只加入当前缺少的记录，包括过去删除的内容。已有记录保持原样。")
                    .foregroundStyle(.secondary)
                if plan.notes > 0 && (plan.tasks == 0 || restoreScope != .tasks) {
                    Text("取回的笔记排在当前正文之前，保留日期。加入后将重新开始记录正文的撤销历史。")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("返回") { model.dismissWriting() }
                    Spacer()
                    if plan.canAdd {
                        Button("确认加入") {
                            model.confirmWriting(scope: plan.notes > 0 && plan.tasks > 0 ? restoreScope : .all)
                        }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("storage-confirm-writing")
                    }
                }
            }
            .onAppear { restoreScope = .all }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 26).padding(.bottom, 22)
        } else if let preview = model.recoveryPreview {
            VStack(alignment: .leading, spacing: 16) {
                Text(preview.writingOnly ? "仅取回笔记和待办" : "取回备份副本").font(.headline)
                VStack(alignment: .leading, spacing: 4) {
                    Text("原备份时间 · " + preview.created.formatted(date: .abbreviated, time: .shortened))
                    if let date = preview.recovered {
                        Text("上次取回 · " + date.formatted(date: .abbreviated, time: .shortened))
                    }
                }.foregroundStyle(.secondary)
                if !preview.notices.warnings.isEmpty {
                    Text(preview.notices.warnings.joined(separator: "\n"))
                        .fixedSize(horizontal: false, vertical: true)
                } else if preview.notices.health == nil && preview.report.count(.notes) > 0 {
                    Text("旧清单未记录笔记和待办能否加入，取回时将重新核对。")
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("来源 · " + preview.source.path).textSelection(.enabled)
                        Text("保存到 · " + preview.target.path).textSelection(.enabled)
                        Divider()
                        Text((preview.writingOnly ? "来源文件 · " : "文件数 · ") + preview.counts)
                        let size = storageSize(preview.report.size)
                        let free = preview.report.free.map { storageSize($0) }
                        let prefix = preview.writingOnly ? "来源约 " : "副本约 "
                        Text(prefix + size + (free.map { "，目标磁盘可用 " + $0 } ?? ""))
                            .monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                if preview.writingOnly {
                    Text("只取回当前可读取的笔记和待办，不复制历史原件、计算草稿或生词。")
                } else {
                    Text(preview.report.count(.speech) > 0
                        ? "语音另存为独立文件，不含草稿和历史修订。"
                        : "这份备份不含语音。")
                }
                Text("确认后逐项校验，在目标位置新建独立文件夹。当前笔记、设置和登录状态不变。")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("返回") { model.dismissRecovery() }
                    Spacer()
                    Button("校验并取回副本") { model.confirmRecovery() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("storage-confirm-recovery")
                }
            }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 26).padding(.bottom, 22)
        } else { inventory }
    }

    private var inventory: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("可备份资料").font(.headline)
                Spacer()
                if model.report != nil {
                    Text(storageSize(model.selectedBytes))
                        .font(.title3.monospacedDigit())
                }
                Button("刷新", systemImage: "arrow.clockwise") { model.refresh() }
                    .labelStyle(.iconOnly).disabled(model.busy)
            }
            if let available = model.report?.free {
                Text("磁盘可用 " + storageSize(available))
                    .foregroundStyle(.secondary)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(PersonalArchive.Group.allCases, id: \.rawValue) { group in
                        if group != .speech && (group != .previous || (model.report?.count(group) ?? 0) > 0) {
                            HStack {
                                Text(group.rawValue)
                                Spacer()
                                if let report = model.report {
                                    Text(storageSize(report.bytes(group)))
                                        .foregroundStyle(.secondary).monospacedDigit()
                                }
                                if group == .previous {
                                    Button("在访达中取回") { model.reveal(group) }.disabled(model.busy)
                                }
                            }
                        }
                    }
                }.padding(10)
            }
            if let notice = model.report?.captureNotice {
                HStack {
                    Text(notice).fixedSize(horizontal: false, vertical: true)
                    Button("查看截图原件") { model.revealCaptures() }.disabled(model.busy)
                }.font(.callout)
            }
            DisclosureGroup(isExpanded: $showingDisk) {
                if let usage = model.diskUsage {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(ProfileFootprint.Group.allCases, id: \.rawValue) { group in
                            if let details = usage.groups[group] {
                                HStack {
                                    Text(group.rawValue)
                                    Spacer()
                                    Text(storageSize(details.bytes))
                                        .monospacedDigit()
                                }
                            }
                        }
                        if usage.incomplete {
                            Text("部分文件不可读或为链接，统计不完整。").foregroundStyle(.secondary)
                        }
                        Text("仅统计当前资料目录的已分配空间。不含 dot 网页数据、外部模型与更新包。共享磁盘块的文件可能重复计量。")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.font(.callout).padding(.vertical, 6)
                } else if !model.measuring {
                    Button("统计占用") { model.measure() }.disabled(model.busy)
                }
            } label: {
                HStack {
                    Text(model.measuring ? "正在统计目录占用…" : "当前资料目录占用")
                    Spacer()
                    if let disk = model.diskUsage {
                        Text((disk.incomplete ? "已统计 " : "") + storageSize(disk.total))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .accessibilityIdentifier("storage-profile-usage")
            .onChange(of: showingDisk) { _, show in
                if show && model.diskUsage == nil { model.measure() }
                if !show { model.collapseUsage() }
            }
            HStack {
                Text("本机文字历史").fontWeight(.medium)
                Spacer()
                if model.hasHistoryFolder {
                    Button("查看副本") { model.revealHistory() }
                    Button("清除副本…", role: .destructive) { confirmingClear = true }
                        .confirmationDialog("清除未修改的文字副本？", isPresented: $confirmingClear, titleVisibility: .visible) {
                            Button("清除副本", role: .destructive) { model.changeHistory(clear: true) }
                            Button("取消", role: .cancel) {}
                        } message: { Text("不影响当前记事本、待办和自动保存开关。") }
                }
                Button(model.keepHistory ? "关闭" : "开启") { model.changeHistory() }
            }.disabled(model.busy)
            Text("每天最多保存一份记事本和待办纯文本，按世界时零点换日。最多保留三份，可能含后来删除的文字。开启时自动清理七天前的副本，关闭后保留已有副本。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.historyWarning {
                Text("文字历史暂不可用，请检查空间和资料权限。权限异常时关闭只停用保存，保留已有副本。").foregroundStyle(.red)
            }
#if canImport(NearpaneVoice)
            if model.writingModules != nil {
                HStack {
                    Text("本次语音备份")
                    Spacer()
                    Picker("本次语音备份", selection: Binding(
                        get: { model.voicePlan.map { $0.includeAudio ? 2 : 1 } ?? 0 },
                        set: { model.selectSpeech(audio: $0 == 0 ? nil : $0 == 2) }
                    )) {
                        Text("不包含").tag(0)
                        Text("仅转写").tag(1)
                        Text("转写与原音").tag(2)
                    }.labelsHidden().pickerStyle(.menu).fixedSize().disabled(model.busy)
                }
                if let plan = model.voicePlan {
                    Text(plan.summary + " · " + storageSize(plan.bytes))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
#endif
            Text("默认只备份上方列出的资料。语音可另附为文字和音频，不含草稿与历史修订。取回后先生成独立副本，可再选择加入笔记和待办。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("打开资料位置") { model.reveal(.notes) }
                Spacer()
                Button("从备份取回…") { model.recover() }
                if model.canBackupWritingOnly {
                    Menu("创建备份…") {
                        Button("重试完整备份…") { model.backup() }
                        Button("仅备份笔记和待办…") { model.backup(writingOnly: true) }
                    }.menuStyle(.borderlessButton)
                } else {
                    Button("创建备份…") { model.backup() }.buttonStyle(.borderedProminent)
                }
            }.disabled(model.busy)
            if let folder = model.recoveredWriting, folder == model.result, model.writingModules != nil, !model.busy {
                Button("加入当前笔记和待办…") { model.reviewRecoveredWriting() }
                    .accessibilityIdentifier("storage-review-writing")
            }
            if model.canRecoverWritingOnly, !model.busy {
                Button("从备份只取回笔记和待办…") { model.recover(writingOnly: true) }
                    .accessibilityIdentifier("storage-recover-writing-only")
            }
            if model.failure, !model.canRecoverWritingOnly, !model.canBackupWritingOnly, !model.busy, let modules = model.writingModules {
                HStack {
                    modules.writingCopyButton
                    Text("仅含记事本和待办文字，不含截图、文件、歌词和设置。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.status).foregroundStyle(model.failure ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer()
                if model.canCancelTransfer { Button("取消") { model.stop() } }
                if model.result != nil {
                    Button("在访达中查看") { model.revealResult() }
                }
            }.font(.callout).frame(minHeight: 36)
        }.padding(.horizontal, 26).padding(.bottom, 22)
    }
}
