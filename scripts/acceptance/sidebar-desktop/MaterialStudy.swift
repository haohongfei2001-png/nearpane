import AppKit
import CryptoKit

// A native material specimen, never product or dispatch acceptance evidence.
@MainActor final class Study: NSObject, NSApplicationDelegate {
    let output: URL
    var panels: [NSPanel] = []
    init(output: URL) { self.output = output }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fputs("Material study failed: \(error)\n", stderr); exit(1) }
        }
    }
    func label(_ text: String, frame: NSRect, dark: Bool, size: CGFloat = 14) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = frame; label.font = .systemFont(ofSize: size)
        label.textColor = dark ? .white : .black
        return label
    }
    func specimen(_ frame: NSRect, material: NSVisualEffectView.Material, wash: CGFloat,
                  dark: Bool, tool: Bool) -> NSView {
        let view = NSVisualEffectView(frame: frame)
        view.material = material; view.blendingMode = .behindWindow; view.state = .active
        view.alphaValue = 1; view.wantsLayer = true
        view.layer?.cornerRadius = tool ? 20 : 12; view.layer?.masksToBounds = true
        let veil = NSView(frame: view.bounds); veil.wantsLayer = true
        veil.layer?.backgroundColor = NSColor(white: dark ? 36 / 255 : 1, alpha: wash).cgColor
        view.addSubview(veil)
        if tool {
            view.addSubview(label("把正在处理的材料放在眼前。\n\n保留自然的文字层次。", frame: NSRect(x: 16, y: 22, width: 208, height: 102), dark: dark, size: 16))
        }
        return view
    }
    func capture(_ arguments: [String], file: URL) throws -> [String: Any] {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments + [file.path]; try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        let data = try Data(contentsOf: file)
        guard let image = NSBitmapImageRep(data: data), image.pixelsWide > 20 else { throw CocoaError(.fileReadCorruptFile) }
        return ["file": file.lastPathComponent, "width": image.pixelsWide, "height": image.pixelsHigh,
                "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()]
    }
    func run() async throws {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              NSScreen.screens.count == 1, let screen = NSScreen.screens.first,
              screen.frame.width == 1920, screen.frame.height == 1080,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { throw CocoaError(.featureUnsupported) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let materials: [(String, NSVisualEffectView.Material)] = [
            ("popover", .popover), ("sidebar", .sidebar), ("underWindowBackground", .underWindowBackground), ("hudWindow", .hudWindow)]
        var scenes: [[String: Any]] = []
        for dark in [false, true] { for (name, material) in materials { for lower in [false, true] {
            panels.forEach { $0.close() }; panels.removeAll()
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let tool: CGFloat = lower ? 0.58 : 0.76
            let space: CGFloat = lower ? (dark ? 0.24 : 0.18) : (dark ? 0.44 : 0.36)
            let id = "\(dark ? "dark" : "light")-\(name)-\(lower ? "lower" : "current")"
            // Both specimens keep exactly the same desktop position in every scene.
            let panel = NSPanel(contentRect: NSRect(x: screen.frame.maxX - 256, y: 350, width: 240, height: 390),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
            panel.hasShadow = false; panel.level = .floating; panel.ignoresMouseEvents = true
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 390))
            root.addSubview(specimen(NSRect(x: 0, y: 184, width: 240, height: 144), material: material, wash: tool, dark: dark, tool: true))
            root.addSubview(specimen(NSRect(x: 0, y: 16, width: 240, height: 142), material: material, wash: space, dark: dark, tool: false))
            root.addSubview(label("材质样本 · 非产品界面\n\(name) · \(dark ? "深色" : "浅色")", frame: NSRect(x: 0, y: 338, width: 240, height: 46), dark: dark))
            root.addSubview(label("工具 \(tool) · 空白 \(space)", frame: NSRect(x: 4, y: 160, width: 232, height: 20), dark: dark, size: 12))
            panel.contentView = root; panel.orderFrontRegardless(); panels.append(panel)
            try await Task.sleep(for: .milliseconds(650))
            panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
            let full = try capture(["-x", "-D", "1"], file: output.appendingPathComponent(id + "-desktop.png"))
            let close = try capture(["-x", "-o", "-l", String(panel.windowNumber)], file: output.appendingPathComponent(id + "-panel.png"))
            scenes.append(["id": id, "material": name, "dark": dark, "toolWash": tool, "spaceWash": space,
                           "nativeMaterialAlpha": 1, "panelFrame": NSStringFromRect(panel.frame), "desktop": full, "panel": close])
        } } }
        let receipt: [String: Any] = ["status": "PASS", "scope": "Native material study only; not a product screenshot or dispatch qualification",
            "pixels": "Raw WindowServer screencapture; no retouching", "backingScale": screen.backingScaleFactor,
            "desktopImage": NSWorkspace.shared.desktopImageURL(for: screen)?.path ?? "unknown", "scenes": scenes]
        try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys, .prettyPrinted])
            .write(to: output.appendingPathComponent("material-study.json"), options: .atomic)
        panels.forEach { $0.close() }
    }
}
guard CommandLine.arguments.count == 2 else { exit(2) }
MainActor.assumeIsolated {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let delegate = Study(output: URL(fileURLWithPath: CommandLine.arguments[1]))
    app.delegate = delegate; app.run()
}
