import AppKit
import CoreGraphics
import Foundation

// Separate, owned application windows. The product must discover their actual
// WindowServer identity and hit them through the ordinary desktop event stream.
// No user's windows, settings, permissions, files or playback are changed.
@MainActor final class TargetDelegate: NSObject, NSApplicationDelegate {
    let manifest: URL
    let nonce: String
    var windows: [NSWindow] = []
    var intendedFrames: [CGRect] = []
    var backdrops: [NSWindow] = []
    var protectedWindows: [NSWindow] = []
    var lastCommand = ""
    var timer: Timer?
    init(manifest: URL, nonce: String) { self.manifest = manifest; self.nonce = nonce }
    func applicationDidFinishLaunching(_ notification: Notification) {
        for (displayIndex, screen) in NSScreen.screens.enumerated() {
            let safe = screen.visibleFrame
            for index in 0..<4 {
                let standard = CGSize(width: min(420, safe.width * 0.38), height: min(240, safe.height * 0.32))
                let size = index >= 2 ? CGSize(width: standard.width * 0.45, height: standard.height * 0.5) : standard
                let rect = CGRect(x: safe.minX + 45 + CGFloat(index) * standard.width * 0.48,
                                  y: safe.midY - standard.height * 0.5 + CGFloat(index) * standard.height * 0.35,
                                  width: size.width, height: size.height).integral
                let localRect = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                let window = NSWindow(contentRect: localRect, styleMask: [.titled, .closable, .resizable],
                                      backing: .buffered, defer: false, screen: screen)
                window.title = "Owned window \(displayIndex + 1)\(["A", "B", "dialog", "popup"][index])"
                window.isReleasedWhenClosed = false
                window.animationBehavior = .none
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                window.backgroundColor = index == 0 ? NSColor(srgbRed: 1, green: 0.8, blue: 0.18, alpha: 1)
                    : NSColor(srgbRed: 0.2, green: 0.8, blue: 0.7, alpha: 1)
                window.isOpaque = true
                if index == 2 { window.level = .modalPanel }
                if index == 3 { window.level = .popUpMenu }
                let label = NSTextField(labelWithString: "\(window.title)\nIndependent capture target\nABCDEFG 0123456789\nNo personal content")
                label.frame = CGRect(x: 18, y: 26, width: size.width - 36, height: size.height - 50)
                label.font = .monospacedSystemFont(ofSize: index >= 2 ? 12 : 19, weight: .semibold)
                label.textColor = .black
                label.lineBreakMode = .byWordWrapping
                window.contentView?.addSubview(label)
                let intendedFrame = window.frameRect(forContentRect: rect)
                windows.append(window)
                intendedFrames.append(intendedFrame)
                window.orderFrontRegardless()
                // macOS may center a newly opened titled window despite the
                // initializer's content origin. Apply and read back global frame.
                window.setFrame(intendedFrame, display: true)
                window.displayIfNeeded()
            }
            // This belongs to the independent fixture process, so the real
            // product's host-exclusion filter cannot remove our privacy cover.
            // Keep it hidden for window selection; only full-screen verification
            // explicitly enables it, after switching the actual capture mode.
            let backdrop = NSWindow(contentRect: CGRect(origin: .zero, size: screen.frame.size),
                styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
            backdrop.title = "Owned full-screen verification cover \(displayIndex + 1)"
            backdrop.isReleasedWhenClosed = false
            backdrop.isOpaque = true; backdrop.hasShadow = false
            let hue = CGFloat((Double(displayIndex) * 0.38196601125).truncatingRemainder(dividingBy: 1))
            backdrop.backgroundColor = NSColor(calibratedHue: hue, saturation: 0.65, brightness: 0.58, alpha: 1)
            let width = screen.frame.width, height = screen.frame.height
            let heading = NSTextField(labelWithString: "DISPLAY \(displayIndex + 1)")
            heading.frame = CGRect(x: width * 0.08, y: height * 0.59, width: width * 0.84, height: height * 0.18)
            heading.font = .monospacedSystemFont(ofSize: min(96, height * 0.12, width * 0.09), weight: .bold)
            heading.textColor = .white; heading.alignment = .center
            backdrop.contentView?.addSubview(heading)
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let legend = NSTextField(labelWithString: "NEARPANE OWNED CAPTURE FIXTURE\nDisplay ID \(displayID) | ABCDEFG 0123456789 | No personal content")
            legend.frame = CGRect(x: width * 0.08, y: height * 0.43, width: width * 0.84, height: height * 0.14)
            legend.font = .monospacedSystemFont(ofSize: min(24, width / 55), weight: .semibold)
            legend.textColor = .white; legend.alignment = .center
            backdrop.contentView?.addSubview(legend)
            // Large asymmetric marks also reject a blank/flat-color image,
            // even when the display dimensions happen to match another screen.
            for mark in 0..<3 {
                let block = NSBox(frame: CGRect(x: width * (0.10 + CGFloat(mark) * 0.29), y: height * 0.13,
                    width: width * (0.12 + CGFloat((displayIndex + mark) % 3) * 0.025), height: height * 0.20))
                block.boxType = .custom; block.borderType = .noBorder; block.borderWidth = 0
                block.fillColor = mark == 1 ? .black : .white
                backdrop.contentView?.addSubview(block)
            }
            backdrop.ignoresMouseEvents = true
            backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
            backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            backdrop.animationBehavior = .none
            backdrops.append(backdrop)
        }
        writeManifest()
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readCommand() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func readCommand() {
        let url = manifest.deletingLastPathComponent().appendingPathComponent("targets-command.json")
        guard let data = try? Data(contentsOf: url),
              let value = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = value["id"] as? String, id != lastCommand, value["nonce"] as? String == nonce else { return }
        lastCommand = id
        switch value["action"] as? String {
        case "front":
            if let index = value["index"] as? Int, windows.indices.contains(index), windows[index].isVisible {
                windows[index].orderFrontRegardless()
                windows[index].setFrame(intendedFrames[index], display: true)
            }
        case "protect":
            protectedWindows = windows.filter(\.isVisible)
            protectedWindows.forEach { $0.orderOut(nil) }
            backdrops.forEach { $0.orderFrontRegardless(); $0.displayIfNeeded() }
        case "unprotect":
            backdrops.forEach { $0.orderOut(nil) }
            protectedWindows.forEach { $0.orderFrontRegardless() }
            protectedWindows.removeAll()
        case "move":
            if let index = value["index"] as? Int, windows.indices.contains(index), windows[index].isVisible {
                let window = windows[index]
                intendedFrames[index] = window.frame.offsetBy(dx: 24, dy: -18)
                window.setFrame(intendedFrames[index], display: true)
            }
        case "close":
            if let index = value["index"] as? Int, windows.indices.contains(index) { windows[index].close() }
        default: break
        }
        writeManifest()
    }
    func writeManifest() {
        func record(_ index: Int, _ window: NSWindow, screenIndex: Int) -> [String: Any] {
            let screen = window.screen ?? NSScreen.screens[min(screenIndex, NSScreen.screens.count - 1)]
            return ["index": index, "windowID": window.windowNumber, "ownerPID": getpid(),
                    "title": window.title, "visible": window.isVisible,
                    "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height],
                    "scale": screen.backingScaleFactor, "level": window.level.rawValue,
                    "displayID": (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0]
        }
        let records = windows.enumerated().map { record($0.offset, $0.element, screenIndex: $0.offset / 4) }
        let covers = backdrops.enumerated().map { record($0.offset, $0.element, screenIndex: $0.offset) }
        let value: [String: Any] = ["nonce": nonce, "pid": getpid(), "command": lastCommand,
                                  "windows": records, "backdrops": covers]
        if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
            try? bytes.write(to: manifest, options: .atomic)
        }
    }
}
// A command-line AppKit executable starts on the main thread; enter its actor
// explicitly before constructing the delegate and running the native event loop.
MainActor.assumeIsolated {
    let args = CommandLine.arguments
    guard args.count == 3, UUID(uuidString: args[2]) != nil else { exit(2) }
    let delegate = TargetDelegate(manifest: URL(fileURLWithPath: args[1]), nonce: args[2])
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
