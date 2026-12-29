import AppKit
import SwiftUI
import Darwin
import NearpaneCore

/// The renderer may stop reading stdin. Never let a full pipe stall AppKit,
/// especially during host termination. Each short line fits one atomic pipe write.
@MainActor final class DotBoardCommands {
    private let writer: FileHandle
    private let failed: () -> Void
    private var writable: DispatchSourceWrite?
    private var waiting = false
    private var closed = false
    private var needsHide = false
    private var frame: String?

    init?(_ writer: FileHandle, failed: @escaping () -> Void) {
        let fd = writer.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags != -1, fcntl(fd, F_SETNOSIGPIPE, 1) == 0,
              fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return nil }
        self.writer = writer
        self.failed = failed
    }

    func send(_ line: String) -> Bool {
        guard !closed else { return false }
        if line == "hide" {
            needsHide = true
            frame = nil
        } else {
            guard line.hasPrefix("board "), line.utf8.count < 512, !line.contains("\n") else { return false }
            frame = line
        }
        return waiting || drain()
    }

    private func drain() -> Bool {
        guard !closed else { return false }
        // Never merge away a hide: the renderer must release voice capture
        // even if the panel is reopened before the reader recovers.
        while let line = needsHide ? "hide" : frame {
            let bytes = Array((line + "\n").utf8)
            let count = Darwin.write(writer.fileDescriptor, bytes, bytes.count)
            if count == bytes.count {
                if needsHide { needsHide = false } else { frame = nil }
                continue
            }
            guard count == -1, errno == EAGAIN || errno == EINTR else {
                close()
                return false
            }
            if writable == nil {
                let source = DispatchSource.makeWriteSource(fileDescriptor: writer.fileDescriptor, queue: .main)
                source.setEventHandler { [weak self] in
                    guard let self, !self.closed else { return }
                    if !self.drain() { self.failed() }
                }
                source.setCancelHandler { [writer] in try? writer.close() }
                writable = source
            }
            if !waiting { waiting = true; writable?.resume() }
            return true
        }
        if waiting { waiting = false; writable?.suspend() }
        return true
    }

    func close(quit: Bool = false) {
        guard !closed else { return }
        closed = true
        if quit {
            let line = Array("quit\n".utf8)
            _ = Darwin.write(writer.fileDescriptor, line, line.count)
        }
        // EOF is also a quit request in main.cjs. Discard unsent geometry.
        if let writable {
            writable.cancel()
            if !waiting { writable.resume() }
            self.writable = nil
        } else {
            try? writer.close()
        }
    }
}

/// Use only the component embedded in this build. No installed browser, user-supplied
/// executable, network listener or account data crosses the host boundary.
@MainActor final class DotChromiumPanel: DotPanelLifecycle {
    static let shared = DotChromiumPanel()
    private var process: Process?
    private var input: DotBoardCommands?
    private var shown = false
    private var moduleEnabled = true
    func setModuleEnabled(_ enabled: Bool) {
        moduleEnabled = enabled
        if !enabled { stop() }
    }
    private var lastShow = ""
    private weak var boardOwner: DotBoardAnchorView?
    // One complete rail key leaves 58 pt after the 2 + 8 pt surface insets.
    static let minimumBoardHeight = CGFloat(WorkbenchViewport.columnWidth) - 10
    static func boardCommand(_ frame: CGRect, desktopTop: CGFloat) -> String? {
        let values = [frame.minX, desktopTop - frame.maxY, frame.width, frame.height]
        guard (128...8192).contains(frame.width), (minimumBoardHeight...8192).contains(frame.height),
              values.allSatisfy({ $0.isFinite && abs($0) <= 999999 }) else { return nil }
        return "board " + values.map { String(Int($0.rounded())) }.joined(separator: " ")
    }

    func attach(_ owner: DotBoardAnchorView, command: String) -> Bool {
        guard moduleEnabled else { return false }
        if boardOwner === owner && isVisible && lastShow == command { return true }
        if let previous = boardOwner, previous !== owner, previous.selection !== owner.selection {
            previous.yieldToAnotherBoard()
        }
        boardOwner = owner
        lastShow = command
        return launchOrShow(retryIfBusy: true)
    }

    func detach(_ owner: DotBoardAnchorView) {
        if boardOwner === owner { hide() }
    }
    var isVisible: Bool { shown && process?.isRunning == true }

    static func executable(in bundle: Bundle) -> URL? {
        guard bundle.object(forInfoDictionaryKey: "NearpaneDotChromium") as? Bool == true else { return nil }
        let url = bundle.bundleURL.appendingPathComponent("Contents/Helpers/Nearpane Dot.app/Contents/MacOS/Electron")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    // A signed acceptance run may use the exact distribution bundle. Electron
    // resolves its default Application Support independently of the host HOME.
    static func boardArguments(environment: [String: String], accountHome: String?) -> [String] {
        let roots = ["HOME", "CFFIXED_USER_HOME"].compactMap { environment[$0] }
        let isolated = roots.contains { value in
            guard let accountHome, value.hasPrefix("/") else { return true }
            return URL(fileURLWithPath: value).resolvingSymlinksInPath().path !=
                URL(fileURLWithPath: accountHome).resolvingSymlinksInPath().path
        }
        return isolated ? ["--nearpane-board", "--nearpane-isolated"] : ["--nearpane-board"]
    }

    private func launchOrShow(retryIfBusy: Bool) -> Bool {
        if process?.isRunning != true {
            guard let executable = Self.executable(in: .main) else { return false }
            let child = Process()
            let pipe = Pipe()
            guard let commands = DotBoardCommands(pipe.fileHandleForWriting, failed: { [weak self] in
                guard let self, shown else { return }
                shown = false
                boardOwner?.failed()
            }) else { return false }
            child.executableURL = executable
            child.arguments = Self.boardArguments(environment: ProcessInfo.processInfo.environment,
                accountHome: getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) })
            child.standardInput = pipe
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            child.environment = ProcessInfo.processInfo.environment.filter {
                ["HOME", "TMPDIR", "PATH", "LANG", "USER", "LOGNAME", "__CF_USER_TEXT_ENCODING"].contains($0.key)
            }
            child.terminationHandler = { [weak self] finished in
                Task { @MainActor [weak self] in
                    if retryIfBusy && finished.terminationStatus == 73 {
                        try? await Task.sleep(for: .milliseconds(300))
                        guard let self, self.process === finished, self.shown else { return }
                        if !self.launchOrShow(retryIfBusy: false) { self.boardOwner?.failed() }
                    } else if let self, self.process === finished, self.shown {
                        self.boardOwner?.failed()
                    }
                }
            }
            do { try child.run() } catch { commands.close(); return false }
            input?.close()
            input = commands
            process = child
        }
        shown = input?.send(lastShow) == true
        return shown
    }

    func hide() {
        boardOwner = nil
        if isVisible { _ = input?.send("hide") }
        shown = false
    }

    func stop() {
        boardOwner = nil
        input?.close(quit: process?.isRunning == true)
        input = nil
        process = nil
        shown = false
    }

}

/// The native board owns selection, layout and visibility. The sandboxed
/// renderer gets only this board's clipped screen rectangle in points.
struct DotBoardSurface: NSViewRepresentable {
    let presented: Bool
    let selection: DualSurfaceSelection
    func makeNSView(context: Context) -> DotBoardAnchorView { DotBoardAnchorView(frame: .zero) }
    func updateNSView(_ view: DotBoardAnchorView, context: Context) {
        view.selection = selection
        view.setPresented(presented)
    }
    static func dismantleNSView(_ view: DotBoardAnchorView, coordinator: ()) { view.setPresented(false) }
}

@MainActor final class DotBoardAnchorView: NSView {
    weak var selection: DualSurfaceSelection?
    private var presented = false
    func yieldToAnotherBoard() {
        presented = false
        guard let selection, selection.activeModuleID == DualSurfacePolicy.dot else { return }
        selection.closeDomain()
    }
    private var scheduled = false
    private var unavailable = false
    private var renderer: DotChromiumPanel { .shared }
    private let status = NSTextField(labelWithString: "正在打开 dot…")

    private lazy var retryButton: NSButton = {
        let button = NSButton(title: "重试", target: self, action: #selector(retryOpening))
        button.bezelStyle = .rounded
        button.setAccessibilityLabel("重新打开 dot")
        button.isHidden = true
        return button
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.alignment = .center
        status.maximumNumberOfLines = 2
        let stack = NSStackView(views: [status, retryButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: centerXAnchor),
                                     stack.centerYAnchor.constraint(equalTo: centerYAnchor),
                                     stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor)])
    }
    required init?(coder: NSCoder) { nil }

    func failed() {
        unavailable = true
        status.isHidden = false
        status.stringValue = "dot 暂不可用"
        retryButton.isHidden = false
    }

    @objc private func retryOpening() {
        guard presented, unavailable else { return }
        resetStatus()
        schedule()
    }

    private func resetStatus() {
        unavailable = false
        retryButton.isHidden = true
        status.isHidden = false
        status.stringValue = "正在打开 dot…"
    }

    func setPresented(_ value: Bool) {
        if value != presented { resetStatus() }
        presented = value
        if !value { renderer.detach(self) } else { schedule() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let nc = NotificationCenter.default
        nc.removeObserver(self)
        guard let window else { renderer.detach(self); return }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.didChangeScreenNotification, NSWindow.didChangeOcclusionStateNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didMiniaturizeNotification] {
            nc.addObserver(self, selector: #selector(schedule), name: name, object: window)
        }
        if let clip = enclosingScrollView?.contentView {
            nc.addObserver(self, selector: #selector(schedule), name: NSView.boundsDidChangeNotification, object: clip)
        }
        schedule()
    }
    override func layout() { super.layout(); schedule() }
    override func setFrameOrigin(_ point: NSPoint) { super.setFrameOrigin(point); schedule() }
    override func viewDidHide() { super.viewDidHide(); renderer.detach(self) }
    override func viewDidUnhide() { super.viewDidUnhide(); schedule() }

    @objc private func schedule() {
        guard presented, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.synchronize()
        }
    }

    private func synchronize() {
        guard presented, selection?.activeModuleID == DualSurfacePolicy.dot,
              !unavailable, !isHiddenOrHasHiddenAncestor,
              let window, window.isVisible, !window.isMiniaturized, window.isOnActiveSpace,
              let top = NSScreen.screens.first?.frame.maxY,
              let command = DotChromiumPanel.boardCommand(
                window.convertToScreen(convert(visibleRect.intersection(bounds), to: nil)), desktopTop: top)
        else { renderer.detach(self); return }
        if renderer.attach(self, command: command) { status.isHidden = true } else { failed() }
    }
}
