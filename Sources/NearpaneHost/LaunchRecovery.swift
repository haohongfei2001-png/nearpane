import AppKit
import Darwin
import Foundation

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
        var manual = false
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

    var needsRecovery: Bool { record.manual || record.consecutive >= 2 }
    var requested: Bool { record.manual }
    var interruptedLaunches: Int { record.consecutive }
    var interruptions: Int { record.interruptions }
    var lastPhase: Phase? { record.lastPhase }

    // Accepting a retry, not merely opening the panel, consumes a manual request.
    mutating func start() {
        record.manual = false
        record.phase = .modules
        save()
    }

    mutating func reached(_ phase: Phase) {
        guard record.phase != phase, record.phase != .stopped else { return }
        record.phase = phase
        if phase == .running || phase == .stopped { record.consecutive = 0 }
        save()
    }

    mutating func setRequested(_ enabled: Bool) {
        let previous = record.manual
        record.manual = enabled
        save()
        if !saved { record.manual = previous }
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

    /// Called only for the public host, after acquiring its exclusive lease and
    /// before constructing modules, starting the updater or touching other windows.
    static func begin(profileRoot: URL, active: URL) -> Bool {
        let build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
        var next = LaunchJournal(profileRoot: profileRoot, build: build)
        if next.needsRecovery && !allowRetry(next, active: active) { return false }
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
        let panel = LaunchDiagnostics(summary: current.summary)
        if panel.present(manual: current.requested) {
            journal?.setRequested(!current.requested)
            if journal?.saved == false {
                let notice = NSAlert()
                notice.messageText = "无法保存下次启动的选择"
                notice.informativeText = "请检查磁盘空间和资料目录权限后重试。"
                notice.runModal()
            }
        }
    }

    private static func copy(_ current: LaunchJournal) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(current.summary, forType: .string)
    }

    private static func allowRetry(_ current: LaunchJournal, active: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Nearpane 安全模式"
        let reason = current.interruptedLaunches >= 2 ? "本版本已连续两次在启动期间中断。" : ""
        alert.informativeText = reason + "所有模块已暂停。你可以先把资料复制到其他位置，请保留原目录不变。正常启动会重新载入原有设置和模块。\n\n" + current.summary
        alert.addButton(withTitle: "正常启动")
        alert.addButton(withTitle: "退出").keyEquivalent = "\u{1b}"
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
        return withExtendedLifetime(callback) { alert.runModal() == .alertFirstButtonReturn }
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
