import AppKit
import Darwin
import Foundation
import NearpaneCore
import NearpaneUI
import UniformTypeIdentifiers

/// Recovery is read-only. It uses the normal single-writer lease, format
/// marker and journal decoder, but never constructs a module or a live store.
enum StartupWritingCopy {
    @discardableResult
    static func save(profileRoot: URL, holding heldLease: ProfileLease? = nil, to destination: URL) throws -> NotebookRecoveryText.RescueScope {
        let lease = try heldLease ?? ProfileLease(root: profileRoot)
        defer { withExtendedLifetime(lease) {} }
        let root = profileRoot.standardizedFileURL
        guard lease.root.standardizedFileURL.path == root.path else { throw CocoaError(.fileReadNoPermission) }
        let generation = try lease.recoveryGeneration()
        let dir = generation.appendingPathComponent("Nearpane")
        try ProfileLease.checkPath(dir)
        let folder = destination.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard folder.path != root.path, !folder.path.hasPrefix(root.path + "/") else { throw CocoaError(.fileWriteNoPermission) }
        let rescue = try NotebookRecoveryText.readForExplicitRescue(in: dir)
        guard !rescue.text.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let bytes = Data(rescue.text.utf8)
        let stage = folder.appendingPathComponent(".nearpane-writing-" + UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let copy = stage.appendingPathComponent("writing.txt")
        try bytes.write(to: copy, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        guard try Data(contentsOf: copy) == bytes else { throw CocoaError(.fileWriteUnknown) }
        try fm.moveItem(at: copy, to: folder.appendingPathComponent(destination.lastPathComponent))
        return rescue.scope
    }
}


/// The profile already has a writer lease. Keep a single bounded record outside
/// generations, never mixing runtime evidence with notes or exported databases.
/// An unfinished launch can mean power loss or a forced quit, not just a crash.
struct LaunchJournal {
    enum Phase: String, Codable {
        case stopped, modules, host, sidebar, running

        var title: String {
            switch self {
            case .stopped: "已正常退出"
            case .modules: "载入模块"
            case .host: "启动工作台"
            case .sidebar: "显示侧栏"
            case .running: "正常运行期间"
            }
        }
    }

    private struct Record: Codable {
        var build = 0
        var phase = Phase.stopped
        var consecutive = 0
        var interruptions = 0
        var lastPhase: Phase?
        var lastBuild: Int?
    }

    private let file: URL
    private var record: Record
    private(set) var saved = true
    let build: Int

    init(profileRoot: URL, build: Int) {
        file = profileRoot.appendingPathComponent(".launch-status-v1.json")
        self.build = build
        record = Self.load(file) ?? Record()
        if record.phase != .stopped {
            record.lastPhase = record.phase
            record.lastBuild = record.build
            record.interruptions = min(999_999, max(0, record.interruptions)) + 1
        }
        // A replacement build gets a fresh chance, even after a failed update.
        if record.phase == .stopped || record.phase == .running || record.build != build {
            record.consecutive = 0
        } else {
            record.consecutive = min(99, max(0, record.consecutive)) + 1
        }
        record.build = build
    }

    var needsRecovery: Bool { record.consecutive >= 2 }
    var interruptedLaunches: Int { record.consecutive }
    var interruptions: Int { record.interruptions }
    var lastPhase: Phase? { record.lastPhase }

    mutating func start() {
        record.phase = .modules
        save()
    }

    mutating func reached(_ phase: Phase) {
        guard record.phase != phase, record.phase != .stopped else { return }
        record.phase = phase
        if phase == .running || phase == .stopped { record.consecutive = 0 }
        save()
    }

    private static func load(_ file: URL) -> Record? {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1, (1...4096).contains(info.st_size) else { return nil }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
        guard count == data.count else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private mutating func save() {
        // A diagnostic must never make the profile inaccessible on a full disk.
        do {
            var info = stat()
            if lstat(file.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1
                else { saved = false; return }
            } else if errno != ENOENT { saved = false; return }
            try JSONEncoder().encode(record).write(to: file, options: .atomic)
            saved = true
        } catch { saved = false }
    }

    var summary: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let latest = record.lastPhase.map { "\($0.title)（构建 \(record.lastBuild ?? 0)）" } ?? "无"
        return """
        Nearpane 构建 \(build) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
        本机累计异常中断 \(interruptions) 次
        最近一次中断阶段　\(latest)
        """ + (saved ? "" : "\n启动记录未能保存。请检查磁盘空间和资料目录权限。")
    }
}

@MainActor
enum LaunchRecovery {
    private static var journal: LaunchJournal?
    private static var settling: Task<Void, Never>?

    #if canImport(SaytileKit)
    /// Before modules exist a failure may be temporary. An explicit retry must
    /// repeat all checks. Never offer another writer when the lease is busy.
    static func openProfile(in parent: URL, publicRelease: Bool,
                            retry: @MainActor (URL, Error) async -> Bool) async -> (ProfileLease, URL)? {
        while !Task.isCancelled {
            do { return try await CandidateProfile.open(in: parent, publicRelease: publicRelease) }
            catch {
                if Task.isCancelled { return nil }
                guard await retry(parent.appendingPathComponent(CandidateProfile.containerName), error) else { return nil }
            }
        }
        return nil
    }

    static func retryFailedOpen(root: URL, error: Error) async -> Bool {
        let problem = error as NSError
        let busy = problem.domain == "Nearpane.Profile" && problem.code == 1
        while !Task.isCancelled {
            let alert = NSAlert()
            alert.messageText = busy ? "Nearpane 资料正在使用" : "暂时无法打开 Nearpane 资料"
            alert.informativeText = busy ? problem.localizedDescription :
                "请保留原目录，检查磁盘空间及资料是否可用后重试。可先另存已核验的笔记和待办文字。一组损坏时，仅取回独立完整核验的内容。副本不含截图、原音或设置。\n\n" + problem.localizedDescription
            alert.addButton(withTitle: "重试")
            alert.addButton(withTitle: "退出").keyEquivalent = "\u{1b}"
            if !busy { alert.addButton(withTitle: "另存文字副本…") }
            NSApp.activate()
            switch alert.runModal() {
            case .alertFirstButtonReturn: return true
            case .alertThirdButtonReturn: await exportWriting(profileRoot: root, holding: nil)
            default: return false
            }
        }
        return false
    }
    #endif

    private static func exportWriting(profileRoot: URL, holding lease: ProfileLease?) async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Nearpane 记事本与待办.txt"
        panel.message = "仅另存已保存并通过核验的文字。资料损坏时只取回独立完整核验的分组，并在副本中标明范围。请选择资料目录以外的新文件名。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let scope = try await Task.detached(priority: .userInitiated) {
                try StartupWritingCopy.save(profileRoot: profileRoot, holding: lease, to: url)
            }.value
            let alert = NSAlert()
            alert.messageText = scope == .complete ? "已另存记事本与待办文字" : "已另存独立核验的文字"
            alert.informativeText = scope == .complete ? "原资料未改动。" : scope.description + "\n原资料未改动。请保留原资料与增量记录。"
            alert.runModal()
        } catch {
            let alert = NSAlert()
            alert.messageText = "未能另存文字副本"
            alert.informativeText = error.localizedDescription + "\n请保留原资料目录和增量记录。"
            alert.runModal()
        }
    }

    /// Called only for the public host, after acquiring its exclusive lease and
    /// before constructing modules, starting the updater or touching other windows.
    static func begin(lease: ProfileLease, active: URL) async -> Bool {
        let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
        var next = LaunchJournal(profileRoot: lease.root, build: build)
        if next.needsRecovery {
            guard await allowRetry(next, lease: lease, active: active) else { return false }
        }
        next.start()
        journal = next
        return true
    }

    static func reached(_ phase: LaunchJournal.Phase) {
        journal?.reached(phase)
    }

    static func didOpen() {
        guard journal != nil else { return }
        // Include early failures of asynchronous services without blocking launch.
        settling?.cancel()
        settling = Task {
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            reached(.running)
        }
    }

    static func finish() {
        settling?.cancel()
        settling = nil
        reached(.stopped)
        journal = nil
    }

    static func showDiagnostics() {
        guard let current = journal else {
            let alert = NSAlert()
            alert.messageText = "启动诊断"
            alert.informativeText = "此运行环境不记录正式版的启动状态。"
            alert.runModal()
            return
        }
        LaunchDiagnostics(summary: current.summary).present()
    }

    private static func copy(_ current: LaunchJournal) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(current.summary, forType: .string)
    }

    private static func allowRetry(_ current: LaunchJournal, lease: ProfileLease, active: URL) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "Nearpane 启动恢复"
        let reason = current.interruptedLaunches >= 2 ? "本版本已连续两次在启动期间中断。" : ""
        alert.informativeText = reason + "所有模块已暂停。你可以先把资料复制到其他位置，请保留原目录不变。正常启动会重新载入原有设置和模块。\n\n" + current.summary
        alert.addButton(withTitle: "正常启动")
        alert.addButton(withTitle: "退出").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "另存文字副本…")
        let callback = RescueActions(summary: current, active: active)
        let actions = NSStackView(views: [
            NSButton(title: "在访达中查看资料", target: callback, action: #selector(RescueActions.reveal)),
            NSButton(title: "复制摘要", target: callback, action: #selector(RescueActions.copySummary)),
            NSButton(title: "查看正式版下载", target: callback, action: #selector(RescueActions.download))
        ])
        actions.orientation = .vertical
        actions.alignment = .leading
        actions.frame.size = actions.fittingSize
        alert.accessoryView = actions
        NSApp.activate()
        while !Task.isCancelled {
            let choice = withExtendedLifetime(callback) { alert.runModal() }
            if choice != .alertThirdButtonReturn { return choice == .alertFirstButtonReturn }
            await exportWriting(profileRoot: lease.root, holding: lease)
        }
        return false
    }

    @MainActor
    private final class RescueActions: NSObject {
        let summary: LaunchJournal
        let active: URL
        init(summary: LaunchJournal, active: URL) {
            self.summary = summary
            self.active = active
        }
        @objc func reveal() { NSWorkspace.shared.open(active) }
        @objc func copySummary() { LaunchRecovery.copy(summary) }
        @objc func download() {
            if let url = URL(string: "https://nearpane.com/release-notes.html") { NSWorkspace.shared.open(url) }
        }
    }
}
