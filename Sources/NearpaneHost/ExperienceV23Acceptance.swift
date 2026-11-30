#if DEBUG && canImport(RiftletCore)
import AppKit
import CryptoKit
import Foundation
import ImageIO
import ScreenCaptureKit
import NearpaneCore
import NearpaneUI
import RiftletCore
import RiftletCapture

/// Executable-bound disposable profile, real production board, owned fixture pixels.
@MainActor enum ExperienceV23Acceptance {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
    private struct TargetManifest: Decodable {
        struct Window: Decodable {
            let index: Int
            let windowID: Int
            let ownerPID: Int32
            let visible: Bool
            let frame: [Double]
            let scale: Double
            let displayID: UInt32
            let level: Int
            var rect: CGRect { CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]) }
        }
        let nonce: String
        let pid: Int32
        let command: String
        let windows: [Window]
    }
    private struct AnimationFrame: Sendable {
        let file: String
        let elapsedMS: Double
        let sha256: String
        var receipt: [String: Any] {
            ["file": file, "method": "WindowServer SCScreenshotManager", "elapsedMS": elapsedMS, "sha256": sha256]
        }
    }
    static func run(session: NativeAcceptanceSession, host: HostSession, modules: EmbeddedModules, mainWindow: NSWindow) async throws {
        guard ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23"] == session.directory.lastPathComponent,
              let screen = SystemScreens.geometry().first, let nativeScreen = NSScreen.screens.first else { throw Failure("Isolated fixture/display missing") }
        let output = session.directory.appendingPathComponent("experience-v23")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let library = session.support.appendingPathComponent("Riftlet")
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        guard let targetPath = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_TARGETS"] else {
            throw Failure("Independent target manifest missing")
        }
        let targetURL = URL(fileURLWithPath: targetPath)
        var pictures: [[String: Any]] = [], checks: [[String: Any]] = [], targets: [NSWindow] = []
        let edge = EdgeWindowController(host: host, modules: modules), pointer = NSEvent.mouseLocation
        defer {
            edge.hide(); edge.close(); targets.forEach { $0.close() }
            CGWarpMouseCursorPosition(CGPoint(x: pointer.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - pointer.y))
        }
        func receipt(_ status: String, error: String? = nil) {
            var value: [String: Any] = ["schema": 1, "status": status, "checks": checks, "pictures": pictures,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "capturePermission": CGPreflightScreenCaptureAccess(), "moduleScope": ["screenshots", "lyrics"],
                "nativeUI": "Production EdgeWindowController/TraySurface; CGEvent desktop routing with observed delivery; independent-process windows; raw WindowServer images",
                "playbackScope": "Authored lyric fixture, not real-player or online-content qualification",
                "profile": "Disposable NativeAcceptanceSession only; installed app and user profile untouched"]
            if let error { value["error"] = error }
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("receipt.json"), options: .atomic)
            }
        }
        func require(_ name: String, _ passed: Bool, detail: [String: Any] = [:]) throws {
            checks.append(["name": name, "passed": passed, "detail": detail])
            if !passed { throw Failure(name) }
        }
        func settle(_ predicate: @MainActor () async throws -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            while ContinuousClock.now < deadline {
                if try await predicate() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            throw Failure("Native state timed out: " + (modules.tray.issue ?? "no product error reported"))
        }
        func picture(_ name: String, _ window: NSWindow) async throws {
            let item = try await UnifiedWorkbenchAcceptance.capture(window, name: name, to: output)
            try require(name + "-real-pixels", item["method"] as? String == "WindowServer screencapture")
            pictures.append(item)
        }
        func readTargets() throws -> TargetManifest {
            let value = try JSONDecoder().decode(TargetManifest.self, from: Data(contentsOf: targetURL))
            guard value.nonce == session.directory.lastPathComponent, value.pid != getpid(),
                  value.windows.allSatisfy({ $0.ownerPID == value.pid && $0.frame.count == 4 && $0.frame.allSatisfy(\.isFinite) }) else {
                throw Failure("Target identity invalid")
            }
            return value
        }
        func targetCommand(_ action: String, index: Int = 0) async throws {
            let id = UUID().uuidString
            let bytes = try JSONSerialization.data(withJSONObject: ["id": id, "nonce": session.directory.lastPathComponent,
                "action": action, "index": index])
            try bytes.write(to: targetURL.deletingLastPathComponent().appendingPathComponent("targets-command.json"), options: .atomic)
            try await settle { try readTargets().command == id }
        }
        func target(_ name: String, rect: CGRect, color: NSColor, backdrop: Bool = false) -> NSWindow {
            let result = NSWindow(contentRect: rect, styleMask: backdrop ? [.borderless] : [.titled], backing: .buffered, defer: false)
            result.title = name; result.isReleasedWhenClosed = false; result.backgroundColor = color; result.isOpaque = true
            if !backdrop {
                let label = NSTextField(labelWithString: name + "\nNearpane owned capture fixture\nABCDEFG 0123456789")
                label.frame = CGRect(x: 20, y: 35, width: rect.width - 40, height: rect.height - 60)
                label.font = .systemFont(ofSize: 22); label.textColor = .black; label.lineBreakMode = .byWordWrapping
                result.contentView?.addSubview(label)
            }
            targets.append(result); result.orderFront(nil); return result
        }
        do {
            for pref in host.registry.preferences { host.handle(.setEnabled(pref.id, [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics].contains(pref.id))) }
            await modules.tray.connect()
            modules.tray.setDefaultCapture(.window); modules.tray.setScreenshotDisplaySeconds(120)
            mainWindow.orderOut(nil)
            let safe = nativeScreen.visibleFrame
            for display in NSScreen.screens {
                _ = target("Opaque evidence backdrop", rect: display.frame, color: .windowBackgroundColor, backdrop: true)
            }
            _ = modules.installLyricsVerificationState("playing")
            edge.place(on: screen, primary: screen.id, content: .toolsOnly); edge.presentIfNeeded()
            guard let panel = edge.window else { throw Failure("Production panel missing") }
            panel.appearance = NSAppearance(named: .aqua)
            try await picture("01-empty-two-modules", panel)
            try require("only-two-modules", Set(host.registry.preferences.filter(\.enabled).map(\.id)) == PublicReleasePreset.moduleIDs)
            try require("safe-edge-position", abs(safe.maxX - panel.frame.maxX - WorkbenchVisualPolicy.outerEdgeInset) <= 1,
                        detail: ["panel": NSStringFromRect(panel.frame), "safeFrame": NSStringFromRect(safe)])
            try require("safe-top-position", abs(safe.maxY - panel.frame.maxY - WorkbenchVisualPolicy.menuBarGap) <= 1)
            _ = modules.installLyricsVerificationState("paused")
            try await settle { modules.lyricsVerificationHeight > 0 }
            try await picture("02-paused-retained", panel)
            _ = modules.installLyricsVerificationState("playing")
            guard CGPreflightScreenCaptureAccess() else { throw Failure("Screen capture permission unavailable; no synthetic PASS or permission bypass") }
            guard CGPreflightPostEventAccess() else { throw Failure("Desktop input permission unavailable; no direct window dispatch substituted") }
            try await targetCommand("front")
            let external = try readTargets()
            panel.orderFrontRegardless()
            try await click("tray-camera-entry", in: panel)
            try await settle { modules.tray.captureSelection == .window }
            try await picture("03-default-window-cancel", panel)
            let captures = external.windows.map(\.index) + [0]
            for (index, targetIndex) in captures.enumerated() {
                if index == external.windows.count { try await targetCommand("move", index: targetIndex) }
                guard let item = try readTargets().windows.first(where: { $0.index == targetIndex && $0.visible }) else { throw Failure("Target disappeared") }
                let observed = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
                try require("independent-target-\(index)", observed.contains { ($0[kCGWindowNumber as String] as? Int) == item.windowID &&
                    ($0[kCGWindowOwnerPID as String] as? Int32) == item.ownerPID })
                let point = CGPoint(x: item.rect.minX + 35, y: item.rect.minY + 40)
                guard let overlay = NSApp.windows.first(where: { $0.isVisible && $0.frame.contains(point) && String(describing: type(of: $0)).contains("Selection") }) else { throw Failure("Actual selection overlay missing") }
                try await mouse(in: overlay, at: point)
                try await settle { try await store.assets(includeUsed: true).count == index + 1 }
                try require("continuous-shot-\(index + 1)", modules.tray.captureSelection == .window)
                guard let row = try await store.assets(includeUsed: true).max(by: { $0.sequence < $1.sequence }) else { throw Failure("Captured asset missing") }
                let actual = library.appendingPathComponent("media").appendingPathComponent(row.image.fileName)
                let reference = output.appendingPathComponent("window-\(index + 1)-system-reference.png")
                try systemCapture(number: item.windowID, to: reference)
                let match = try compare(actual, reference)
                try require("window-\(index + 1)-native-match", match.sameSize && match.difference < 0.015,
                    detail: ["windowID": item.windowID, "ownerPID": item.ownerPID, "displayID": item.displayID,
                             "backingScale": item.scale, "windowLevel": item.level,
                             "sameSize": match.sameSize, "pixelDifferenceFraction": match.difference])
                try await picture("04-shot-\(index + 1)-natural-layout", panel)
            }
            guard let regionFrame = UnifiedWorkbenchAcceptance.nativeControlFrame("tray-capture-mode-region", in: panel) else {
                throw Failure("Region mode hit frame missing")
            }
            _ = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(x: regionFrame.midX, y: regionFrame.midY))
            let frames = try await animationFrames(panel, output: output) {
                try await mouse(in: panel, at: NSPoint(x: regionFrame.midX, y: regionFrame.midY), movePointer: false, settle: false)
            }
            pictures.append(contentsOf: frames.map(\.receipt))
            try require("cancel-cover-has-changing-native-frames", Set(frames.map(\.sha256)).count >= 3,
                        detail: ["frames": frames.count, "elapsedMS": frames.last?.elapsedMS ?? 0])
            try require("cancel-cover-switches-mode", modules.tray.captureSelection == .region)
            try await picture("05-region-cancel", panel)
            try await click("tray-capture-cancel", in: panel)
            try await settle { modules.tray.captureSelection == nil }
            let before = try await store.assets(includeUsed: true).count
            try await Task.sleep(for: .milliseconds(300))
            let after = try await store.assets(includeUsed: true).count
            try require("real-cancel-no-late-image", modules.tray.captureSelection == nil && before == after)
            panel.appearance = NSAppearance(named: .darkAqua)
            try await picture("06-populated-dark", panel)
            let importer = PrivateAssetImporter(privateRoot: library, store: store)
            let fixture = output.appendingPathComponent("window-1-system-reference.png")
            let input = session.directory.appendingPathComponent("warehouse-input")
            try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
            for index in 0..<12 {
                let copy = input.appendingPathComponent("owned-\(index).png")
                try FileManager.default.copyItem(at: fixture, to: copy)
                try await importer.importFile(at: copy, origin: .synthetic)
            }
            await modules.tray.refresh(); try await Task.sleep(for: .milliseconds(250))
            guard let scroll = collectionScroll(panel.contentView) else { throw Failure("Real warehouse scroll missing") }
            let scrollPoint = panel.convertPoint(toScreen: scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil))
            _ = await UnifiedWorkbenchAcceptance.movePointer(to: scrollPoint)
            for _ in 0..<5 {
                if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -43, wheel2: 0, wheel3: 0) {
                    event.location = CGPoint(x: scrollPoint.x, y: nativeScreen.frame.maxY - scrollPoint.y)
                    event.post(tap: .cghidEventTap)
                }
                try await Task.sleep(for: .milliseconds(40))
            }
            try require("native-continuous-history", scroll.contentView.bounds.minY > 20, detail: ["offset": scroll.contentView.bounds.minY])
            try await picture("07-history-no-camera", panel)
            let incoming = input.appendingPathComponent("new-while-browsing.png")
            try FileManager.default.copyItem(at: fixture, to: incoming)
            try await importer.importFile(at: incoming, origin: .synthetic)
            await modules.tray.refresh(); try await Task.sleep(for: .milliseconds(200))
            try require("arrival-keeps-history", scroll.contentView.bounds.minY > 20)
            modules.tray.setScreenshotDisplaySeconds(10)
            try await settle { modules.tray.visibleIDs.isEmpty }
            let retained = try await store.assets(includeUsed: true).count
            try require("expiry-keeps-data-and-history", retained == captures.count + 13 && scroll.contentView.bounds.minY > 20)
            try await picture("08-expired-history-retained", panel)
            receipt("PASS")
        } catch {
            if let panel = edge.window, panel.isVisible { try? await picture("failed-native-state", panel) }
            receipt("FAIL", error: error.localizedDescription); throw error
        }
    }
    private static func click(_ identifier: String, in window: NSWindow) async throws {
        guard let frame = UnifiedWorkbenchAcceptance.nativeControlFrame(identifier, in: window), frame.width >= 20, frame.height >= 20 else { throw Failure("Missing hit frame: " + identifier) }
        try await mouse(in: window, at: NSPoint(x: frame.midX, y: frame.midY))
    }
    private static func mouse(in window: NSWindow, at point: NSPoint, movePointer: Bool = true, settle: Bool = true) async throws {
        if movePointer { _ = await UnifiedWorkbenchAcceptance.movePointer(to: point) }
        let local = window.convertPoint(fromScreen: point)
        guard let content = window.contentView, content.bounds.contains(content.convert(local, from: nil)) else { throw Failure("Hit outside window") }
        var delivered = false
        let observer = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                if event.windowNumber == window.windowNumber { delivered = true }
            }
            return event
        }
        defer { if let observer { NSEvent.removeMonitor(observer) } }
        let quartz = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
        for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: kind,
                mouseCursorPosition: quartz, mouseButton: .left) else { throw Failure("Mouse event unavailable") }
            event.post(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(30))
        }
        if settle { try await Task.sleep(for: .milliseconds(100)) }
        guard delivered else { throw Failure("Desktop mouse event did not reach the intended visible window") }
    }
    private static func systemCapture(number: Int, to url: URL) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-l", String(number), url.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failure("Native reference capture failed") }
    }
    private static func compare(_ a: URL, _ b: URL) throws -> (sameSize: Bool, difference: Double) {
        func image(_ url: URL) throws -> CGImage {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure("Image decode failed") }
            return image
        }
        let first = try image(a), second = try image(b)
        guard first.width == second.width && first.height == second.height else { return (false, 1) }
        func pixels(_ image: CGImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            bytes.withUnsafeMutableBytes { memory in
                let context = CGContext(data: memory.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return bytes
        }
        let x = pixels(first), y = pixels(second)
        return (true, Double(zip(x, y).filter { abs(Int($0) - Int($1)) > 8 }.count) / Double(x.count))
    }
    private static func animationFrames(_ window: NSWindow, output: URL,
        switchMode: @MainActor () async throws -> Void) async throws -> [AnimationFrame] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else { throw Failure("Animation window not shareable") }
        let filter = SCContentFilter(desktopIndependentWindow: source), configuration = SCStreamConfiguration()
        configuration.width = Int(window.frame.width * window.backingScaleFactor)
        configuration.height = Int(window.frame.height * window.backingScaleFactor); configuration.showsCursor = false
        let began = ProcessInfo.processInfo.systemUptime
        var frames: [AnimationFrame] = []
        for index in 0..<8 {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            guard let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw Failure("Animation PNG failed") }
            let name = "animation-\(index).png"
            try bytes.write(to: output.appendingPathComponent(name), options: .atomic)
            frames.append(.init(file: name, elapsedMS: (ProcessInfo.processInfo.systemUptime - began) * 1000,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()))
            if index == 0 { try await switchMode() }
            try await Task.sleep(for: .milliseconds(12))
        }
        return frames
    }
    private static func collectionScroll(_ root: NSView?) -> NSScrollView? {
        guard let root else { return nil }
        if let scroll = root as? NSScrollView, scroll.documentView is NSCollectionView { return scroll }
        return root.subviews.lazy.compactMap { collectionScroll($0) }.first
    }
}
#endif
