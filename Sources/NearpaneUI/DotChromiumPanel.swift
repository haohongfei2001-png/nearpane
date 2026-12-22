import AppKit
import SwiftUI
import Darwin
import NearpaneCore

/// Use only the component embedded in this build. No installed browser, user-supplied
/// executable, network listener or account data crosses the host boundary.
@MainActor final class DotChromiumPanel: DotPanelLifecycle {
    static let shared = DotChromiumPanel()
    private var process: Process?
    private var input: FileHandle?
    private var shown = false
    private var lastShow = ""
    private weak var boardOwner: DotBoardAnchorView?
    static func boardCommand(_ frame: CGRect, desktopTop: CGFloat) -> String? {
        let values = [frame.minX, desktopTop - frame.maxY, frame.width, frame.height]
        guard (128...8192).contains(frame.width), (96...8192).contains(frame.height),
              values.allSatisfy({ $0.isFinite && abs($0) <= 999999 }) else { return nil }
        return "board " + values.map { String(Int($0.rounded())) }.joined(separator: " ")
    }

    func attach(_ owner: DotBoardAnchorView, command: String) -> Bool {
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

    private func launchOrShow(retryIfBusy: Bool) -> Bool {
        if process?.isRunning != true {
            guard let executable = Self.executable(in: .main) else { return false }
            let child = Process()
            let pipe = Pipe()
            let writer = pipe.fileHandleForWriting
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return false }
            child.executableURL = executable
            child.arguments = ["--nearpane-board"]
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
            do { try child.run() } catch { return false }
            input = writer
            process = child
        }
        shown = send(lastShow)
        return shown
    }

    func hide() {
        boardOwner = nil
        if isVisible { _ = send("hide") }
        shown = false
    }

    func stop() {
        boardOwner = nil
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
        if !renderer.attach(self, command: command) { failed() }
    }
}
