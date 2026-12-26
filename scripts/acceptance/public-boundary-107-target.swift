import AppKit
import Darwin
import Foundation

/// The only fixture-owned windows. After their initial placement this process
/// never sets their geometry: only the normal Host may restore it. Commands are
/// limited to activation, standard miniaturize/fullscreen transitions and normal exit.
@MainActor final class BoundaryTarget: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let directory: URL
    let nonce: String
    private var windows: [NSWindow] = []
    private var timer: Timer?
    private var commandID = ""
    private var events: [[String: Any]] = []
    private var ready = false
    private var fullscreenTransition: String?
    private var exitAfterFullscreenEntry = false

    init(directory: URL, nonce: String) { self.directory = directory; self.nonce = nonce }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first, screen.visibleFrame.width >= 800,
              screen.visibleFrame.height >= 600 else { NSApp.terminate(nil); return }
        let area = screen.visibleFrame
        let frames = [area, CGRect(x: area.minX + 70, y: area.minY + 90,
                                  width: area.width - 70, height: area.height - 160)]
        for index in 0..<2 {
            // These are outer frames; AppKit must retain the matching initial content sizes.
            let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
            let contentRect = NSWindow.contentRect(forFrameRect: frames[index], styleMask: style)
            let window = NSWindow(contentRect: contentRect,
                styleMask: style, backing: .buffered, defer: false)
            window.title = "Nearpane Boundary Acceptance \(index + 1)"
            window.setAccessibilityIdentifier("nearpane-boundary-owned-\(index)")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.collectionBehavior = [.fullScreenPrimary]
            window.backgroundColor = index == 0 ? .init(srgbRed: 0.16, green: 0.22, blue: 0.29, alpha: 1)
                : .init(srgbRed: 0.25, green: 0.20, blue: 0.17, alpha: 1)
            let label = NSTextField(labelWithString: "NEARPANE 107\n自有恢复验收窗口 \(index + 1)\nNo personal content")
            label.alignment = .center
            label.font = .systemFont(ofSize: 28, weight: .medium)
            label.textColor = .white
            label.translatesAutoresizingMaskIntoConstraints = false
            let content = NSView()
            content.addSubview(label)
            NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                                         label.centerYAnchor.constraint(equalTo: content.centerYAnchor)])
            window.contentView = content
            windows.append(window)
            window.makeKeyAndOrderFront(nil)
            window.setFrame(frames[index], display: true)
        }
        ready = true
        NSApp.activate(ignoringOtherApps: true)
        record("initial-placement")
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private var canMinimizeFirst: Bool {
        guard NSApp.isActive, let first = windows.first, first.isKeyWindow, first.isVisible,
              first.isOnActiveSpace, !first.isMiniaturized, !first.styleMask.contains(.fullScreen),
              let button = first.standardWindowButton(.miniaturizeButton) else { return false }
        return button.isEnabled && !button.isHidden
    }

    private func poll() {
        let path = directory.appendingPathComponent("target-command.json")
        if let data = try? Data(contentsOf: path), data.count <= 4096,
           let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           value["nonce"] as? String == nonce, let id = value["id"] as? String, id != commandID {
            commandID = id
            switch value["action"] as? String {
            case "front":
                NSApp.activate(ignoringOtherApps: true)
                windows.last?.makeKeyAndOrderFront(nil)
            case "front-first":
                NSApp.activate(ignoringOtherApps: true)
                windows.first?.makeKeyAndOrderFront(nil)
            case "perform-minimize-first":
                guard canMinimizeFirst, let first = windows.first else {
                    record("minimizeRefused")
                    return
                }
                record("performMiniaturize")
                first.performMiniaturize(nil)
            case "minimize-first": windows.first?.miniaturize(nil)
            case "deminimize-first": windows.first?.deminiaturize(nil)
            case "enter-fullscreen":
                if let window = windows.last, !window.styleMask.contains(.fullScreen) {
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                    window.toggleFullScreen(nil)
                }
            case "leave-fullscreen":
                if fullscreenTransition == "entering" { exitAfterFullscreenEntry = true }
                else if fullscreenTransition == nil, let window = windows.last, window.styleMask.contains(.fullScreen) {
                    window.toggleFullScreen(nil)
                }
            case "finish":
                record("normal-exit-request")
                NSApp.terminate(nil)
                return
            default: break
            }
            record("command")
        }
        write()
    }

    private func birth() -> UInt64? {
        var value = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &value, size) == size else { return nil }
        return value.pbi_start_tvsec * 1_000_000 + value.pbi_start_tvusec
    }

    private func state() -> [[String: Any]] {
        windows.enumerated().map { index, window in
            ["index": index, "windowID": window.windowNumber,
             "identifier": "nearpane-boundary-owned-\(index)",
             "title": window.title, "frameAppKit": Self.rect(window.frame),
             "minimized": window.isMiniaturized, "visible": window.isVisible,
             "onActiveSpace": window.isOnActiveSpace, "nativeFullscreen": window.styleMask.contains(.fullScreen),
             "fullscreenTransition": window === windows.last ? fullscreenTransition as Any? ?? NSNull() : NSNull()]
        }
    }

    private func record(_ kind: String) {
        guard ready else { return }
        if events.count < 500 {
            events.append(["kind": kind, "uptime": ProcessInfo.processInfo.systemUptime,
                           "command": commandID, "windows": state()])
        }
        write()
    }

    private func write() {
        guard ready else { return }
        let bundle = Bundle.main
        let value: [String: Any] = [
            "schema": 1, "nonce": nonce, "pid": getpid(), "birth": birth() as Any? ?? NSNull(),
            "bundleID": bundle.bundleIdentifier ?? "", "bundlePath": bundle.bundleURL.resolvingSymlinksInPath().path,
            "bundleNonce": bundle.object(forInfoDictionaryKey: "NearpaneAcceptanceNonce") as? String ?? "",
            "sourceRevision": bundle.object(forInfoDictionaryKey: "NearpaneAcceptanceSourceRevision") as? String ?? "",
            "activationPolicy": NSRunningApplication.current.activationPolicy.rawValue,
            "canMinimizeFirst": canMinimizeFirst,
            "command": commandID, "uptime": ProcessInfo.processInfo.systemUptime,
            "windows": state(), "events": events,
            "geometryMutatorsAfterInitialPlacement": 0
        ]
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
            try? data.write(to: directory.appendingPathComponent("target.json"), options: .atomic)
        }
    }

    private static func rect(_ frame: CGRect) -> [Double] { [frame.minX, frame.minY, frame.width, frame.height] }
    func windowDidMove(_ notification: Notification) { record("windowDidMove") }
    func windowWillEnterFullScreen(_ notification: Notification) { fullscreenTransition = "entering" }
    func windowWillExitFullScreen(_ notification: Notification) { fullscreenTransition = "exiting" }
    func windowDidEnterFullScreen(_ notification: Notification) {
        fullscreenTransition = nil
        record("didEnterFullScreen")
        if exitAfterFullscreenEntry {
            exitAfterFullscreenEntry = false
            windows.last?.toggleFullScreen(nil)
        }
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        fullscreenTransition = nil
        exitAfterFullscreenEntry = false
        record("didExitFullScreen")
    }
    func windowDidResize(_ notification: Notification) { record("windowDidResize") }
    func windowWillMiniaturize(_ notification: Notification) { record("windowWillMiniaturize") }
    func windowDidMiniaturize(_ notification: Notification) { record("windowDidMiniaturize") }
    func windowDidDeminiaturize(_ notification: Notification) { record("windowDidDeminiaturize") }
}

MainActor.assumeIsolated {
    guard CommandLine.arguments.count == 3,
          let nonce = UUID(uuidString: CommandLine.arguments[2]),
          nonce.uuidString.lowercased() == CommandLine.arguments[2] else { exit(2) }
    let directory = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
    let delegate = BoundaryTarget(directory: directory, nonce: CommandLine.arguments[2])
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
