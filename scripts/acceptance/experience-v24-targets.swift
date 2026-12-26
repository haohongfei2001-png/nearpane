import AppKit
import CoreGraphics
import Foundation
import QuartzCore

/// Owned ordinary/fullscreen window in an independent process. AppKit performs
/// real native fullscreen transitions; the product must observe them itself.
@MainActor final class ExperienceV24Target: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let manifest: URL
    private let nonce: String
    private var window: NSWindow?
    private var timer: Timer?
    private var lastCommand = ""
    private var phase = "ordinary"
    private var hideAfterExit = false
    private var lastScreen: NSScreen?
    private var captureWitness = false
    private var captureCover: NSPanel?
    private var captureCoverKind: String?

    init(manifest: URL, nonce: String) { self.manifest = manifest; self.nonce = nonce }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else { NSApp.terminate(nil); return }
        let panel = NSWindow(contentRect: screen.visibleFrame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        panel.title = "Nearpane 0.0.2 · Owned fullscreen fixture"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = true
        let background = NSColor(srgbRed: 0.18, green: 0.24, blue: 0.29, alpha: 1)
        panel.backgroundColor = background
        panel.collectionBehavior = [.fullScreenPrimary]
        panel.delegate = self
        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = background.cgColor
        panel.contentView = content
        let heading = NSTextField(labelWithString: "NEARPANE\n原生全屏 · 独立测试窗口")
        heading.alignment = .center
        heading.textColor = .white
        heading.font = .systemFont(ofSize: 34, weight: .medium)
        heading.translatesAutoresizingMaskIntoConstraints = false
        let detail = NSTextField(labelWithString: "AppKit toggleFullScreen · No personal content\nThe product observes this window through its normal read-only provider.")
        detail.alignment = .center
        detail.textColor = .white.withAlphaComponent(0.72)
        detail.font = .systemFont(ofSize: 15)
        detail.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(heading); content.addSubview(detail)
        NSLayoutConstraint.activate([
            heading.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            heading.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: -30),
            heading.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, multiplier: 0.85),
            detail.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            detail.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 24),
            detail.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, multiplier: 0.85)
        ])
        window = panel
        lastScreen = screen
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.setFrame(screen.visibleFrame, display: true)
        writeManifest()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readCommand() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func readCommand() {
        let command = manifest.deletingLastPathComponent().appendingPathComponent("v24-target-command.json")
        guard let data = try? Data(contentsOf: command),
              let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              value["nonce"] as? String == nonce, let id = value["id"] as? String, id != lastCommand,
              let window else { return }
        lastCommand = id
        switch value["action"] as? String {
        case "enter":
            hideAfterExit = false
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            if !window.styleMask.contains(.fullScreen), phase != "entering" {
                phase = "entering"; window.toggleFullScreen(nil)
            }
        case "exit", "exit-hide":
            hideAfterExit = value["action"] as? String == "exit-hide"
            if window.styleMask.contains(.fullScreen), phase != "exiting" {
                phase = "exiting"; window.toggleFullScreen(nil)
            } else if !window.styleMask.contains(.fullScreen), phase != "entering", phase != "exiting" {
                finishOrdinaryPresentation()
            }
        case "front", "show":
            hideAfterExit = false
            NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
            if !window.styleMask.contains(.fullScreen), phase != "entering", phase != "exiting" { phase = "ordinary" }
        case "capture-witness":
            // Deliberately change only this disposable independent target, after
            // the prior design/gallery scenarios are finished. Four authored
            // sRGB stripes have unambiguous horizontal position in a PNG.
            // The host may ask WindowServer for a reference as soon as it
            // sees this command acknowledged. Commit the replacement view first.
            let witness = CaptureWitnessView(frame: window.contentView?.bounds ?? .zero)
            window.contentView = witness
            witness.layoutSubtreeIfNeeded()
            window.display()
            CATransaction.flush()
            captureWitness = true
        case "capture-region-cover", "capture-display-cover":
            // This is a disposable hosted fixture only. Do not create a
            // high-level cover in any user's real Mac session.
            guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
                  ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
                  phase == "ordinary", let screen = window.screen else { break }
            captureCover?.close(); captureCover = nil; captureCoverKind = nil
            let kind = value["action"] as? String == "capture-display-cover" ? "display" : "region"
            let frame = kind == "display" ? screen.frame : window.frame
            let cover = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            cover.isReleasedWhenClosed = false
            cover.isOpaque = true; cover.backgroundColor = .black; cover.hasShadow = false
            cover.alphaValue = 1; cover.ignoresMouseEvents = false
            cover.isFloatingPanel = true; cover.hidesOnDeactivate = false
            cover.level = .popUpMenu // Below the real Nearpane selector (102) and controls (103).
            cover.collectionBehavior = [.ignoresCycle]
            cover.contentView = CaptureWitnessView(frame: CGRect(origin: .zero, size: frame.size))
            cover.setFrame(frame, display: true)
            cover.orderFrontRegardless(); cover.displayIfNeeded()
            captureCover = cover; captureCoverKind = kind
        case "capture-cover-close":
            captureCover?.close(); captureCover = nil; captureCoverKind = nil
        case "finish": NSApp.terminate(nil)
        default: break
        }
        writeManifest()
    }

    func windowDidEnterFullScreen(_ notification: Notification) { phase = "fullscreen"; writeManifest() }
    func windowDidExitFullScreen(_ notification: Notification) { finishOrdinaryPresentation(); writeManifest() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { phase = "enter-failed"; writeManifest() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { phase = "exit-failed"; writeManifest() }
    func windowDidResize(_ notification: Notification) { writeManifest() }
    func windowDidMove(_ notification: Notification) { writeManifest() }

    private func finishOrdinaryPresentation() {
        guard let window else { return }
        if hideAfterExit { window.orderOut(nil) }
        phase = window.isVisible ? "ordinary" : "ordinary-hidden"
        hideAfterExit = false
    }

    private func writeManifest() {
        guard let window, let screen = window.screen ?? lastScreen,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return }
        lastScreen = screen
        let bundle = Bundle.main
        let application = NSRunningApplication.current
        var value: [String: Any] = ["schema": 2, "nonce": nonce, "pid": getpid(),
            "bundleIdentifier": bundle.bundleIdentifier ?? "absent",
            "runningApplicationBundleIdentifier": application.bundleIdentifier ?? "absent",
            "bundleIsApplication": bundle.bundleURL.pathExtension == "app" &&
                bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
            "activationPolicy": application.activationPolicy.rawValue,
            "bundleNonce": bundle.object(forInfoDictionaryKey: "NearpaneAcceptanceNonce") as? String ?? "absent",
            "sourceRevision": bundle.object(forInfoDictionaryKey: "NearpaneAcceptanceSourceRevision") as? String ?? "absent",
            "command": lastCommand, "phase": phase, "nativeFullscreen": window.styleMask.contains(.fullScreen),
            "windowID": window.windowNumber, "visible": window.isVisible, "key": window.isKeyWindow,
            "captureWitness": captureWitness,
            "displayID": number.uint32Value, "displayUUID": CFUUIDCreateString(nil, uuid) as String,
            "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height],
            "source": "Owned NSWindow / real AppKit toggleFullScreen / delegate completion"]
        if let cover = captureCover, let kind = captureCoverKind {
            value["captureCover"] = ["kind": kind, "windowID": cover.windowNumber, "visible": cover.isVisible,
                "opaque": cover.isOpaque && cover.contentView?.isOpaque == true && cover.alphaValue == 1 &&
                    !cover.hasShadow && !cover.styleMask.contains(.titled),
                "level": cover.level.rawValue,
                "frame": [cover.frame.minX, cover.frame.minY, cover.frame.width, cover.frame.height]]
        }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: manifest, options: .atomic)
        }
    }
}

/// Authored flat colors; no personal image or filesystem source.
@MainActor private final class CaptureWitnessView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.8, 0.08, 0.12), (0.10, 0.74, 0.15),
                                                      (0.12, 0.24, 0.84), (0.83, 0.72, 0.08)]
        for (index, color) in colors.enumerated() {
            NSColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1).setFill()
            let x0 = bounds.minX + bounds.width * CGFloat(index) / 4
            let x1 = bounds.minX + bounds.width * CGFloat(index + 1) / 4
            NSRect(x: x0, y: bounds.minY, width: x1 - x0, height: bounds.height).fill()
        }
    }
}

MainActor.assumeIsolated {
    guard CommandLine.arguments.count == 3, let id = UUID(uuidString: CommandLine.arguments[2]),
          id.uuidString.lowercased() == CommandLine.arguments[2] else { exit(2) }
    let delegate = ExperienceV24Target(manifest: URL(fileURLWithPath: CommandLine.arguments[1]),
        nonce: CommandLine.arguments[2])
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
