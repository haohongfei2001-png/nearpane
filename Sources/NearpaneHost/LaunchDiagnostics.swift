import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

/// Only the user-selected .ips is opened. Apple type 309 consists of one
/// metadata line and a JSON crash body. Never include arbitrary report strings.
enum SelectedCrashReport {
    private struct Header: Decodable {
        let bug_type: String
        let bundleID: String
        let build_version: String
    }

    private struct Report: Decodable {
        struct BundleInfo: Decodable { let CFBundleIdentifier: String }
        struct Exception: Decodable { let type: String }
        struct System: Decodable { let train: String }
        let bundleInfo: BundleInfo
        let exception: Exception
        let osVersion: System
    }

    private static let types: Set<String> = [
        "EXC_BAD_ACCESS", "EXC_BAD_INSTRUCTION", "EXC_ARITHMETIC", "EXC_EMULATION",
        "EXC_SOFTWARE", "EXC_BREAKPOINT", "EXC_SYSCALL", "EXC_MACH_SYSCALL",
        "EXC_RPC_ALERT", "EXC_CRASH", "EXC_RESOURCE", "EXC_GUARD", "EXC_CORPSE_NOTIFY"
    ]

    static func summary(from url: URL) -> String? {
        guard url.isFileURL, url.pathExtension.lowercased() == "ips" else { return nil }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (1...8_388_608).contains(info.st_size) else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: Int(info.st_size)), data.count == info.st_size,
              let newline = data.firstIndex(of: 10), newline < 65_536 else { return nil }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data[..<newline]),
              header.bug_type == "309", header.bundleID == "com.holdsnow.nearpane.alpha",
              let report = try? decoder.decode(Report.self, from: data[(newline + 1)...]),
              report.bundleInfo.CFBundleIdentifier == header.bundleID,
              let build = UInt32(header.build_version), build > 0,
              types.contains(report.exception.type),
              let version = report.osVersion.train.wholeMatch(of: /macOS ([0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?)/)
        else { return nil }
        return "所选崩溃报告　\(report.exception.type)\n报告构建 \(build) · macOS \(version.1)"
    }
}

/// All actions operate on exactly the displayed text. Dismissing the panel
/// drops any loaded crash report summary. No report path is retained.
@MainActor
final class LaunchDiagnostics: NSObject {
    private let base: String
    private var preview: String
    private let alert = NSAlert()

    init(summary: String) {
        base = summary
        preview = summary
        super.init()
    }

    func present(manual: Bool) -> Bool {
        alert.messageText = "启动诊断"
        let actions = NSStackView(views: [
            NSButton(title: "复制摘要", target: self, action: #selector(copySummary)),
            NSButton(title: "导出文本…", target: self, action: #selector(exportText)),
            NSButton(title: "选取崩溃报告…", target: self, action: #selector(selectReport))
        ])
        actions.orientation = .horizontal
        actions.frame.size = actions.fittingSize
        alert.accessoryView = actions
        alert.addButton(withTitle: "完成")
        alert.addButton(withTitle: manual ? "取消下次安全模式" : "下次以安全模式启动")
        updatePreview()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func updatePreview() {
        alert.informativeText = preview + "\n\n强制退出和断电也可能导致中断。只复制或导出上方摘要，不会自动发送。安全模式会在载入模块前暂停启动。"
        alert.layout()
    }

    @objc private func copySummary() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(preview, forType: .string)
    }

    @objc private func exportText() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Nearpane-诊断.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try preview.write(to: url, atomically: true, encoding: .utf8) }
        catch { explain("未能导出摘要。请检查剩余空间或选择其他位置。") }
    }

    @objc private func selectReport() {
        let panel = NSOpenPanel()
        panel.message = "选择 Nearpane 的 .ips 崩溃报告（最多 8 MB）。仅提取异常类型、构建号与系统版本。"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        if let ips = UTType(filenameExtension: "ips") { panel.allowedContentTypes = [ips] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let summary = SelectedCrashReport.summary(from: url) else {
            preview = base
            updatePreview()
            explain("未识别出受支持的 Nearpane 崩溃报告。请检查文件类型和大小。")
            return
        }
        preview = base + "\n\n" + summary
        updatePreview()
    }

    private func explain(_ message: String) {
        let notice = NSAlert()
        notice.messageText = message
        notice.runModal()
    }
}
