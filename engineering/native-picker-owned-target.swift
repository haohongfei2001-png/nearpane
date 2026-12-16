import AppKit
import QuartzCore

@MainActor private final class OwnedPickerTarget: NSObject, NSApplicationDelegate {
    let manifest: URL
    var window: NSWindow?
    init(_ manifest: URL) { self.manifest = manifest }
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else { NSApp.terminate(nil); return }
        let area = screen.visibleFrame
        let frame = CGRect(x: area.midX - 260, y: area.midY - 180, width: 520, height: 360)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        self.window = window
        window.isReleasedWhenClosed = false; window.isRestorable = false
        window.title = "Nearpane owned picker source"
        window.backgroundColor = .systemBlue; window.isOpaque = true
        window.level = .normal
        window.makeKeyAndOrderFront(nil); window.displayIfNeeded(); CATransaction.flush()
        NSApp.activate(ignoringOtherApps: true)
        let fields: [String: Any] = ["pid": getpid(), "windowID": window.windowNumber,
            "bundleID": Bundle.main.bundleIdentifier ?? "", "level": window.level.rawValue,
            "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height].map(Double.init)]
        if let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) {
            try? data.write(to: manifest, options: .atomic)
        }
    }
}

@main private struct OwnedPickerTargetMain {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2 else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = OwnedPickerTarget(URL(fileURLWithPath: CommandLine.arguments[1]))
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
