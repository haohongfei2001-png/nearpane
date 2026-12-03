// Standalone native diagnostic. Captures only its own opaque, synthetic panel.
// Build: xcrun swiftc -parse-as-library fullscreen-panel-sharing-probe.swift -o panel-sharing-probe
// Run: panel-sharing-probe /absolute/new/output-directory
import AppKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
import QuartzCore
import Darwin

private enum ProbeError: String, Error {
    case arguments, permissionUnavailable, noScreen, changedWindow, missingWindow, encoding
}

@MainActor private final class ProbePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class ProbeShapes: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        // Entirely opaque: this capture cannot sample the user's desktop behind it.
        NSColor(calibratedWhite: 0.85, alpha: 1).setFill()
        NSBezierPath(rect: bounds).fill()
        for (index, y) in [CGFloat(44), CGFloat(6)].enumerated() {
            let box = NSRect(x: 6, y: y, width: 32, height: 32)
            NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
            NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
            let text = String(index + 1) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2),
                      withAttributes: attributes)
        }
    }
}

@available(macOS 14.0, *) @MainActor private final class SharingProbe {
    let directory: URL
    var report: [String: Any] = [:]
    var samples: [[String: Any]] = []

    init(directory: URL) { self.directory = directory }

    private func kernel(_ key: String) -> String {
        var bytes = [CChar](repeating: 0, count: 256)
        var size = bytes.count
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0, size > 1, size <= bytes.count else { return "unavailable" }
        return String(cString: bytes)
    }

    private func rectangle(_ rect: CGRect) -> [Double] {
        [rect.minX, rect.minY, rect.width, rect.height].map(Double.init)
    }

    private func observation(_ panel: NSPanel) throws -> [String: Any] {
        let number = CGWindowID(panel.windowNumber)
        guard number > 0, panel.isVisible, panel.alphaValue == 1,
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
              rows.count == 1, let row = rows.first,
              (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid(),
              (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
              let raw = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: raw) else { throw ProbeError.changedWindow }
        return ["windowID": number, "pid": getpid(), "windowIdentity": String(describing: ObjectIdentifier(panel)),
                "appKitFrame": rectangle(panel.frame), "quartzFrame": rectangle(frame),
                "alpha": panel.alphaValue, "visible": panel.isVisible, "onScreen": true,
                "sharingType": panel.sharingType.rawValue,
                "quartzSharingState": (row[kCGWindowSharingState as String] as? NSNumber)?.intValue ?? -1,
                "backingScale": panel.backingScaleFactor, "level": panel.level.rawValue,
                "styleMask": panel.styleMask.rawValue, "collectionBehavior": panel.collectionBehavior.rawValue,
                "isOpaque": panel.isOpaque, "contentOpaque": panel.contentView?.isOpaque ?? false]
    }

    private func pixels(_ image: CGImage) throws -> [String: Any] {
        guard image.width > 0, image.height > 0, image.width <= 2048, image.height <= 2048,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { throw ProbeError.encoding }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { throw ProbeError.encoding }
        var nonzeroAlpha = 0, opaque = 0, nonzeroRGBA = 0, maximumAlpha: UInt8 = 0
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = bytes[offset + 3]
            if alpha > 0 { nonzeroAlpha += 1 }
            if alpha == 255 { opaque += 1 }
            if bytes[offset...offset + 3].contains(where: { $0 != 0 }) { nonzeroRGBA += 1 }
            maximumAlpha = max(maximumAlpha, alpha)
        }
        return ["width": image.width, "height": image.height, "totalPixels": image.width * image.height,
                "nonzeroAlphaPixels": nonzeroAlpha, "opaquePixels": opaque, "nonzeroRGBAPixels": nonzeroRGBA,
                "maximumAlpha": maximumAlpha, "allTransparent": nonzeroAlpha == 0,
                "imageAlphaInfo": image.alphaInfo.rawValue, "imageBitmapInfo": image.bitmapInfo.rawValue]
    }

    private func saveReport() throws {
        report["samples"] = samples
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent("receipt.json"), options: .atomic)
    }

    private func capture(_ panel: NSPanel, phase: String) async -> [String: Any] {
        var sample: [String: Any] = ["phase": phase, "uptime": ProcessInfo.processInfo.systemUptime]
        do {
            let before = try observation(panel)
            sample["before"] = before
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let candidates = content.windows.filter { $0.windowID == CGWindowID(panel.windowNumber) &&
                $0.owningApplication?.processID == getpid() && $0.isOnScreen }
            guard candidates.count == 1, let window = candidates.first else { throw ProbeError.missingWindow }
            let afterEnumeration = try observation(panel)
            guard NSDictionary(dictionary: before).isEqual(to: afterEnumeration) else { throw ProbeError.changedWindow }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            config.width = max(1, Int((window.frame.width * CGFloat(filter.pointPixelScale)).rounded()))
            config.height = max(1, Int((window.frame.height * CGFloat(filter.pointPixelScale)).rounded()))
            config.ignoreShadowsSingleWindow = true
            config.showsCursor = false
            config.capturesAudio = false
            sample["configuration"] = ["width": config.width, "height": config.height,
                "sourceFrame": rectangle(window.frame), "filterPointPixelScale": filter.pointPixelScale,
                "filter": "desktopIndependentWindow", "ignoreShadowsSingleWindow": true,
                "showsCursor": false, "capturesAudio": false]
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let after = try observation(panel)
            sample["after"] = after
            guard NSDictionary(dictionary: before).isEqual(to: after) else { throw ProbeError.changedWindow }
            sample["pixels"] = try pixels(image)
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw ProbeError.encoding }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw ProbeError.encoding }
            let file = phase + ".png"
            try (data as Data).write(to: directory.appendingPathComponent(file), options: .withoutOverwriting)
            sample["image"] = file
            sample["sha256"] = SHA256.hash(data: data as Data).map { String(format: "%02x", $0) }.joined()
            sample["nativeCaptureCompleted"] = true
            sample["identityGeometryAlphaStable"] = true
        } catch {
            sample["nativeCaptureCompleted"] = false
            sample["error"] = String(describing: error)
        }
        return sample
    }

    func run() async throws {
        guard CGPreflightScreenCaptureAccess() else { throw ProbeError.permissionUnavailable }
        guard let screen = NSScreen.screens.first else { throw ProbeError.noScreen }
        let originalFront = NSWorkspace.shared.frontmostApplication
        report = ["schema": 1, "purpose": "same owned NSPanel sharingType none/readOnly/none native capture comparison",
            "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
            "kernelBuild": kernel("kern.osversion"), "kernelRelease": kernel("kern.osrelease"),
            "machine": kernel("hw.machine"), "pid": getpid(), "screenCapturePreflight": true,
            "privateContentCaptured": false, "screenshotMethod": "WindowServer SCScreenshotManager",
            "frontmostPIDBefore": originalFront?.processIdentifier ?? -1]
        let frame = NSRect(x: screen.visibleFrame.maxX - 68, y: screen.visibleFrame.maxY - 106,
                           width: 44, height: 82)
        let panel = ProbePanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.title = "Nearpane owned sharing probe"
        panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hasShadow = true; panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none; panel.isMovable = false
        panel.level = .floating; panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces, .transient, .ignoresCycle]
        if #available(macOS 15.0, *) { panel.collectionBehavior.insert(.canJoinAllApplications) }
        panel.contentView = ProbeShapes(frame: NSRect(origin: .zero, size: frame.size))
        panel.sharingType = .none
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.close() }
        let watchdog = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(35)) } catch { return }
            panel.orderOut(nil); panel.close()
            self.report["timeout"] = true
            self.report["ownedPanelClosed"] = true
            try? self.saveReport()
            FileHandle.standardError.write(Data("Owned panel probe timed out; its panel was closed.\n".utf8))
            exit(3)
        }
        defer { watchdog.cancel() }
        let phases: [(String, NSWindow.SharingType)] = [("01-none", .none), ("02-readOnly", .readOnly), ("03-none", .none)]
        for (phase, sharing) in phases {
            panel.sharingType = sharing
            panel.contentView?.needsDisplay = true
            panel.displayIfNeeded(); CATransaction.flush()
            try await Task.sleep(for: .milliseconds(500))
            samples.append(await capture(panel, phase: phase))
            try saveReport()
        }
        panel.orderOut(nil); panel.close()
        if let originalFront, !originalFront.isTerminated,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != originalFront.processIdentifier {
            report["frontmostRestorationRequested"] = originalFront.activate(options: [])
            try await Task.sleep(for: .milliseconds(200))
        }
        report["frontmostPIDAfter"] = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        report["ownedPanelClosed"] = !panel.isVisible
        report["allCapturesCompleted"] = samples.allSatisfy { $0["nativeCaptureCompleted"] as? Bool == true }
        try saveReport()
        print("Receipt: " + directory.appendingPathComponent("receipt.json").path)
        for sample in samples { print(String(data: try JSONSerialization.data(withJSONObject: sample, options: [.sortedKeys]), encoding: .utf8)!) }
    }
}

@main @MainActor private struct ProbeMain {
    static func main() async {
        do {
            guard CommandLine.arguments.count == 2, CommandLine.arguments[1].hasPrefix("/"),
                  !FileManager.default.fileExists(atPath: CommandLine.arguments[1]) else { throw ProbeError.arguments }
            let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                   attributes: [.posixPermissions: 0o700])
            let app = NSApplication.shared
            _ = app.setActivationPolicy(.accessory)
            app.finishLaunching()
            guard #available(macOS 14.0, *) else { throw ProbeError.arguments }
            try await SharingProbe(directory: directory).run()
        } catch {
            FileHandle.standardError.write(Data("Owned panel probe failed: \(error)\n".utf8))
            exit(2)
        }
    }
}
