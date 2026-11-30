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
    var lastCommand = ""
    var timer: Timer?
    init(manifest: URL, nonce: String) { self.manifest = manifest; self.nonce = nonce }
    func applicationDidFinishLaunching(_ notification: Notification) {
        for (displayIndex, screen) in NSScreen.screens.enumerated() {
            let safe = screen.visibleFrame
            for index in 0..<3 {
                let standard = CGSize(width: min(420, safe.width * 0.38), height: min(240, safe.height * 0.32))
                let size = index == 2 ? CGSize(width: standard.width * 0.45, height: standard.height * 0.5) : standard
                let rect = CGRect(x: safe.minX + 45 + CGFloat(index) * standard.width * 0.48,
                                  y: safe.midY - standard.height * 0.5 + CGFloat(index) * standard.height * 0.35,
                                  width: size.width, height: size.height)
                let localRect = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                let window = NSWindow(contentRect: localRect, styleMask: [.titled, .closable, .resizable],
                                      backing: .buffered, defer: false, screen: screen)
                window.title = "Owned window \(displayIndex + 1)\(["A", "B", "dialog"][index])"
                window.isReleasedWhenClosed = false
                window.animationBehavior = .none
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                window.backgroundColor = index == 0 ? NSColor(srgbRed: 1, green: 0.8, blue: 0.18, alpha: 1)
                    : NSColor(srgbRed: 0.2, green: 0.8, blue: 0.7, alpha: 1)
                window.isOpaque = true
                if index == 2 { window.level = .modalPanel }
                let label = NSTextField(labelWithString: "\(window.title)\nIndependent capture target\nABCDEFG 0123456789\nNo personal content")
                label.frame = CGRect(x: 18, y: 26, width: size.width - 36, height: size.height - 50)
                label.font = .monospacedSystemFont(ofSize: index == 2 ? 12 : 19, weight: .semibold)
                label.textColor = .black
                label.lineBreakMode = .byWordWrapping
                window.contentView?.addSubview(label)
                windows.append(window)
                window.orderFrontRegardless()
                window.displayIfNeeded()
            }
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
        case "front": windows.filter(\.isVisible).forEach { $0.orderFrontRegardless() }
        case "move":
            if let index = value["index"] as? Int, windows.indices.contains(index), windows[index].isVisible {
                let window = windows[index]
                window.setFrameOrigin(CGPoint(x: window.frame.minX + 24, y: window.frame.minY - 18))
            }
        case "close":
            if let index = value["index"] as? Int, windows.indices.contains(index) { windows[index].close() }
        default: break
        }
        writeManifest()
    }
    func writeManifest() {
        let records: [[String: Any]] = windows.enumerated().map { index, window in
            let screen = window.screen ?? NSScreen.screens[min(index / 3, NSScreen.screens.count - 1)]
            return ["index": index, "windowID": window.windowNumber, "ownerPID": getpid(),
                    "title": window.title, "visible": window.isVisible,
                    "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height],
                    "scale": screen.backingScaleFactor, "level": window.level.rawValue,
                    "displayID": (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0]
        }
        let value: [String: Any] = ["nonce": nonce, "pid": getpid(), "command": lastCommand, "windows": records]
        if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
            try? bytes.write(to: manifest, options: .atomic)
        }
    }
}
let args = CommandLine.arguments
guard args.count == 3, UUID(uuidString: args[2]) != nil else { exit(2) }
let delegate = TargetDelegate(manifest: URL(fileURLWithPath: args[1]), nonce: args[2])
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
