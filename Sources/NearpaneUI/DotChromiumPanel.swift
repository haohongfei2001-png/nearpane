import AppKit
import Darwin
import NearpaneCore

/// Use only the component embedded in this build. No installed browser, user-supplied
/// executable, network listener or account data crosses the host boundary.
@MainActor final class DotChromiumPanel {
    private var process: Process?
    private var input: FileHandle?
    private var shown = false
    private var lastShow = "show"
    var isVisible: Bool { shown && process?.isRunning == true }

    static func executable(in bundle: Bundle) -> URL? {
        guard bundle.object(forInfoDictionaryKey: "NearpaneDotChromium") as? Bool == true else { return nil }
        let url = bundle.bundleURL.appendingPathComponent("Contents/Helpers/Nearpane Dot.app/Contents/MacOS/Electron")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    static func command(at placement: DotPlacement?) -> String {
        guard let rect = placement?.webFrame() else { return "show" }
        return "show " + [rect.minX, rect.minY, rect.width, rect.height]
            .map { String(Int($0.rounded())) }.joined(separator: " ")
    }

    func show(at placement: DotPlacement?) -> Bool {
        lastShow = Self.command(at: placement)
        return launchOrShow(retryIfBusy: true)
    }

    private func launchOrShow(retryIfBusy: Bool) -> Bool {
        if process?.isRunning != true {
            guard let executable = Self.executable(in: .main) else { return false }
            let child = Process()
            let pipe = Pipe()
            let writer = pipe.fileHandleForWriting
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return false }
            child.executableURL = executable
            child.standardInput = pipe
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            child.environment = ProcessInfo.processInfo.environment.filter {
                ["HOME", "TMPDIR", "PATH", "LANG", "USER", "LOGNAME", "__CF_USER_TEXT_ENCODING"].contains($0.key)
            }
            if retryIfBusy {
                // A just-closed helper may still be flushing its own profile.
                // Only retry a denied single-instance lock, never a normal close.
                child.terminationHandler = { [weak self] finished in
                    guard finished.terminationReason == .exit, finished.terminationStatus == 73 else { return }
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(300))
                        guard let self, self.process === finished, self.shown else { return }
                        _ = self.launchOrShow(retryIfBusy: false)
                    }
                }
            }
            do { try child.run() } catch { return false }
            input = writer
            process = child
        }
        shown = send(lastShow)
        return shown
    }

    func hide() {
        if isVisible { _ = send("hide") }
        shown = false
    }

    func stop() {
        if process?.isRunning == true { _ = send("quit") }
        try? input?.close()
        input = nil
        process = nil
        shown = false
    }

    private func send(_ command: String) -> Bool {
        guard let input else { return false }
        do {
            try input.write(contentsOf: Data((command + "\n").utf8))
            return true
        } catch { return false }
    }
}
