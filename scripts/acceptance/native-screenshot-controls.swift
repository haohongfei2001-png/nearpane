// Capability observation only; this does not grant product/release acceptance.
// The Python runner builds an isolated app, imposes a total 120 s budget, and
// removes every temporary image. No permission request or TCC modification.
import AppKit
import ApplicationServices
import ImageIO
import QuartzCore
import Darwin

private typealias Fields = [String: Any]
private func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map(Double.init) }

private enum CursorPolicy: String {
    case strict = "interactive-or-unknown-cursor-contract"
    case admission = "metadata-only-admission-no-capture"
    case fixedCLI = "noninteractive-screencapture-without-C"
    case interactiveCancellation = "owned-interactive-cancellation-current-system-cursor"
}

private struct Surface {
    let id: CGWindowID, pid: pid_t, layer: Int, alpha: Double, frame: CGRect, sharing: Int
    var fields: Fields {
        ["windowID": id, "ownerPID": pid, "level": layer, "frame": rect(frame),
         "alpha": alpha, "sharingState": sharing]
    }
}

@MainActor private final class ProbePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class ColorView: NSView {
    let color: NSColor
    init(frame: NSRect, color: NSColor) { self.color = color; super.init(frame: frame) }
    required init?(coder: NSCoder) { return nil }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
}

@MainActor private final class CancelView: NSView {
    var eventTag: Int64 = 0
    var downs = 0, ups = 0, foreignEvents = 0, cancellations = 0
    var cancel: (() -> Void)?
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.9, green: 0.1, blue: 0.9, alpha: 1).setFill(); bounds.fill()
    }
    override func mouseDown(with event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == eventTag else {
            foreignEvents += 1; return
        }
        downs += 1
    }
    override func mouseUp(with event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == eventTag else {
            foreignEvents += 1; return
        }
        ups += 1
        if downs == 1, ups == 1, bounds.contains(convert(event.locationInWindow, from: nil)) {
            cancellations += 1; cancel?()
        }
    }
    func reset(_ value: Int64) { eventTag = value; downs = 0; ups = 0; foreignEvents = 0; cancellations = 0 }
    var counts: Fields { ["taggedMouseDown": downs, "taggedMouseUp": ups,
                          "otherMouseEvents": foreignEvents, "cancelActions": cancellations] }
}

@MainActor private final class ScreenshotProbe: NSObject, NSApplicationDelegate {
    let receipt: URL, images: URL, budget: Double
    var report: Fields = [:], cases: [Fields] = []
    var windows: [NSWindow] = [], children: [Process] = []
    var captureBirths: [pid_t: UInt64] = [:]
    var cover: NSWindow!, marker: ProbePanel!, control: CancelView!
    var display = CGRect.zero, region = CGRect.zero
    var fixedMarkerFrame = CGRect.zero
    var fixedMarkerID: CGWindowID?
    var deadline = 0.0, finishing = false, selectorLaunched = false
    let identifier = "nearpane.native-screenshot-probe.cancel"

    init(receipt: URL, images: URL, budget: Double) {
        self.receipt = receipt; self.images = images; self.budget = budget
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func pause(_ seconds: Double = 0.05) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
    private func save() {
        report["cases"] = cases
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            try? data.write(to: receipt, options: .atomic)
        }
    }

    private func surfaces() -> [Surface]? {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                  kCGNullWindowID) as? [Fields] else { return nil }
        var result: [Surface] = []
        for row in rows {
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  alpha.isFinite, [frame.minX, frame.minY, frame.width, frame.height].allSatisfy({ $0.isFinite }) else {
                return nil // Missing metadata must not silently remove a potential occluder.
            }
            if alpha <= 0 || frame.isEmpty { continue }
            result.append(Surface(id: id, pid: pid, layer: layer, alpha: alpha, frame: frame,
                                  sharing: (row[kCGWindowSharingState as String] as? NSNumber)?.intValue ?? -1))
        }
        return result
    }

    private func isScreenshotUI(_ pid: pid_t) -> Bool {
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return false }
        let path = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        guard path.hasPrefix("/System/") else { return false }
        let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        return name.contains("screencapture") || name == "screenshot"
    }

    private func screenshotUI(_ list: [Surface]) -> [Surface] {
        var owners: [pid_t: Bool] = [:]
        return list.filter {
            if owners[$0.pid] == nil { owners[$0.pid] = isScreenshotUI($0.pid) }
            return owners[$0.pid] == true
        }
    }

    private func processBirth(_ pid: pid_t) -> UInt64? {
        var value = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &value, size) == size,
              value.pbi_pid == UInt32(pid), value.pbi_uid == getuid() else { return nil }
        return value.pbi_start_tvsec * 1_000_000 + value.pbi_start_tvusec
    }

    private func ownedCaptureIdentity(_ pid: pid_t) -> Fields? {
        guard let child = children.first(where: { $0.processIdentifier == pid && $0.isRunning }),
              let birth = captureBirths[pid], processBirth(pid) == birth else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
              String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) == "/usr/sbin/screencapture",
              child.isRunning, processBirth(pid) == birth else { return nil }
        return ["classification": "live-owned-capture-child", "ownerBirthMicroseconds": birth,
                "ownerExecutable": "/usr/sbin/screencapture"]
    }

    // Fixed, noninteractive CLI captures without -C exclude the cursor.
    // Admission captures nothing. Owned interactive cancellation recognizes
    // only an authenticated cursor whose small footprint contains the current
    // pointer; it still requires the owned click and no-PNG cancellation result.
    // This does not establish selector eligibility or successful image capture.
    // Unknown or unbound surfaces stay blocking. Each case repeats its policy.
    // There is still no atomic WindowServer metadata/image transaction.
    private func coverage(_ area: CGRect, allowingUI: Set<CGWindowID> = [],
                          cursorPolicy: CursorPolicy = .strict) -> (Bool, Fields) {
        guard let list = surfaces(), let cover,
              let index = list.firstIndex(where: { $0.id == CGWindowID(cover.windowNumber) && $0.pid == getpid() }) else {
            return (false, ["reason": "owned-cover-not-observed"])
        }
        let background = list[index]
        let ids = Set(windows.map { CGWindowID($0.windowNumber) })
        let cursorLevel = Int(CGWindowLevelForKey(.cursorWindow))
        let currentPointer = cursorPolicy == .interactiveCancellation ? CGEvent(source: nil)?.location : nil
        var blockers: [Surface] = [], systemCursors: [Fields] = [], captureSurfaces: [Fields] = []
        for surface in list.prefix(index) where surface.frame.intersects(area) {
            if (ids.contains(surface.id) && surface.pid == getpid()) || allowingUI.contains(surface.id) { continue }
            // The launched CLI can own a selector canvas in addition to the
            // separate system UI process. Bind it to this live child and birth,
            // never a window level, executable name or reused PID. This only
            // admits the bounded no-image cancellation observation; the actual
            // input still requires our exact window, PID and AX control.
            if cursorPolicy == .interactiveCancellation, let identity = ownedCaptureIdentity(surface.pid) {
                captureSurfaces.append(surface.fields.merging(identity) { _, new in new })
                continue
            }
            let pointerBound = currentPointer.map {
                PairSystemCursor.footprint(surface.frame, cursor: $0, candidate: $0)
            } ?? false
            if cursorPolicy != .strict, surface.layer == cursorLevel,
               let generation = PairSystemCursor.generation(surface.pid),
               cursorPolicy != .interactiveCancellation || pointerBound {
                var evidence = surface.fields
                evidence["classification"] = "authenticated-system-cursor"
                evidence["ownerExecutable"] = PairSystemCursor.path
                evidence["ownerBirthMicroseconds"] = generation
                evidence["ownerRequirement"] = "anchor apple and identifier \"com.apple.WindowServer\""
                evidence["levelKey"] = "CGWindowLevelForKey(.cursorWindow)"
                if cursorPolicy == .interactiveCancellation, let currentPointer {
                    evidence["currentPointer"] = [Double(currentPointer.x), Double(currentPointer.y)]
                    evidence["currentPointerFootprintBound"] = pointerBound
                }
                systemCursors.append(evidence)
            } else {
                blockers.append(surface) // Unknown identity or any other level stays blocking.
            }
        }
        let safe = cover.isVisible && cover.isOpaque && cover.contentView?.isOpaque == true &&
            cover.alphaValue == 1 && cover.sharingType == .readOnly && background.alpha == 1 &&
            background.layer == 102 && background.frame.contains(area) && blockers.isEmpty
        return (safe, ["safe": safe, "area": rect(area), "cover": background.fields,
                       "cursorPolicy": cursorPolicy.rawValue, "publicCursorLevel": cursorLevel,
                       "authenticatedSystemCursorCount": systemCursors.count, "authenticatedSystemCursors": systemCursors,
                       "ownedCaptureSurfaceCount": captureSurfaces.count, "ownedCaptureSurfaces": captureSurfaces,
                       "foreignOccluderCount": blockers.count, "foreignOccluders": blockers.prefix(6).map(\.fields)])
    }

    private func makeScene(_ screen: NSScreen) {
        let blue = NSColor(srgbRed: 0.05, green: 0.2, blue: 0.85, alpha: 1)
        // A normal owned window is also the only possible ordinary-window target
        // at the click point if the system chooser ignores the overlaid panels.
        let base = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        cover = ProbePanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        for (window, level) in [(base, 0), (cover!, 102)] {
            window.setFrame(screen.frame, display: true)
            window.level = NSWindow.Level(rawValue: level)
            window.isOpaque = true; window.backgroundColor = blue; window.hasShadow = false
            window.isReleasedWhenClosed = false; window.animationBehavior = .none
            window.sharingType = .readOnly
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentView = ColorView(frame: NSRect(origin: .zero, size: screen.frame.size), color: blue)
            window.orderFrontRegardless(); windows.append(window)
        }
        let frame = CGRect(x: screen.frame.midX - 48, y: screen.frame.midY - 32, width: 96, height: 64)
        marker = ProbePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        marker.level = NSWindow.Level(rawValue: 103)
        marker.isOpaque = true; marker.backgroundColor = .magenta; marker.hasShadow = false
        marker.hidesOnDeactivate = false; marker.isReleasedWhenClosed = false; marker.animationBehavior = .none
        marker.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        control = CancelView(frame: NSRect(origin: .zero, size: frame.size))
        control.setAccessibilityElement(true); control.setAccessibilityRole(.button)
        control.setAccessibilityIdentifier(identifier); control.setAccessibilityLabel("Probe cancel")
        marker.contentView = control; marker.sharingType = .readOnly
        marker.orderFrontRegardless(); windows.append(marker)
        fixedMarkerFrame = marker.frame
        windows.forEach { $0.displayIfNeeded() }; CATransaction.flush()
        region = CGRect(x: display.midX - 200, y: display.midY - 120, width: 400, height: 240).integral
    }

    private func launch(_ args: [String], output: URL) throws -> Process {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        child.arguments = args + [output.path]
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        try child.run(); children.append(child)
        captureBirths[child.processIdentifier] = processBirth(child.processIdentifier)
        report["ownedCapturePIDs"] = children.map(\.processIdentifier); save()
        return child
    }

    private func waitForExit(_ child: Process, seconds: Double) async -> Bool {
        let until = min(deadline, now + seconds)
        while child.isRunning, now < until { await pause() }
        return !child.isRunning
    }

    private func cleanup(_ child: Process) async -> [String] {
        var signals: [String] = []
        if child.isRunning { child.interrupt(); signals.append("SIGINT"); _ = await waitForExit(child, seconds: 0.5) }
        if child.isRunning { child.terminate(); signals.append("SIGTERM"); _ = await waitForExit(child, seconds: 0.5) }
        if child.isRunning {
            // The retained Process is our child, never the shared Screenshot UI service.
            _ = kill(child.processIdentifier, SIGKILL); signals.append("SIGKILL")
            _ = await waitForExit(child, seconds: 0.5)
        }
        return signals
    }

    private func imageFacts(_ url: URL, area: CGRect, compareColors: Bool) -> Fields {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return ["fileExists": false, "validPNG": false]
        }
        var facts: Fields = ["fileExists": true, "bytes": (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? Fields,
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0,
                  [kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceThumbnailMaxPixelSize: 512,
                   kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            facts["validPNG"] = false; return facts
        }
        facts["validPNG"] = true; facts["width"] = width; facts["height"] = height
        guard compareColors else { return facts }
        facts["scaleX"] = Double(width) / Double(area.width); facts["scaleY"] = Double(height) / Double(area.height)
        let w = thumb.width, h = thumb.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                    bytesPerRow: w * 4, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(thumb, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))); return true
        }
        guard rendered else { facts["colorObservation"] = "unavailable"; return facts }
        // Both capture bounds and the marker are centered; this patch is invariant
        // under the bitmap/CoreGraphics Y-axis difference.
        let dx = max(1, Int(Double(w) * 20 / Double(area.width))), dy = max(1, Int(Double(h) * 12 / Double(area.height)))
        var magenta = 0, blue = 0, count = 0, backgroundBlue = 0, backgroundCount = 0
        for y in 0..<h { for x in 0..<w {
            let p = (y * w + x) * 4
            let isBlue = pixels[p] < 80 && pixels[p + 1] < 120 && pixels[p + 2] > 150 && pixels[p + 3] > 245
            if abs(x - w / 2) <= dx && abs(y - h / 2) <= dy {
                count += 1
                if pixels[p] > 170 && pixels[p + 1] < 100 && pixels[p + 2] > 170 && pixels[p + 3] > 245 { magenta += 1 }
                if isBlue { blue += 1 }
            }
            if x < w / 5 && y < h / 5 { backgroundCount += 1; if isBlue { backgroundBlue += 1 } }
        } }
        let magentaRatio = Double(magenta) / Double(max(1, count)), blueRatio = Double(blue) / Double(max(1, count))
        let backgroundRatio = Double(backgroundBlue) / Double(max(1, backgroundCount))
        facts["centerSamplePixels"] = count; facts["magentaFraction"] = magentaRatio
        facts["blueFraction"] = blueRatio; facts["backgroundBlueFraction"] = backgroundRatio
        let geometryOK = abs(Double(width) / Double(area.width) - Double(height) / Double(area.height)) < 0.02
        facts["colorObservation"] = !geometryOK || backgroundRatio < 0.95 ? "inconclusive" :
            magentaRatio > 0.95 ? "marker-visible" : blueRatio > 0.95 ? "marker-absent-owned-blue" : "inconclusive"
        return facts
    }

    private func sharing(_ name: String, area: CGRect, flags: [String]) async -> Fields {
        let args = ["-x"] + flags + ["-t", "png"]
        var result: Fields = ["case": name, "scope": "fixed system CLI capture; not the interactive selector", "status": "NOT_RUN",
                              "cursorPolicy": CursorPolicy.fixedCLI.rawValue,
                              "cursorContract": "CLI -C includes the cursor only in noninteractive modes; these fixed arguments omit -C"]
        guard !args.contains("-C"), !args.contains("-i"), !args.contains("-U") else {
            result["reason"] = "fixed-cursor-exclusion-contract-not-confirmed"; return result
        }
        var samples: [Fields] = []
        for (label, value) in [("readOnly", NSWindow.SharingType.readOnly), ("none", .none)] {
            guard now < deadline - 8, let list = surfaces(), screenshotUI(list).isEmpty else {
                result["reason"] = "budget-or-existing-screenshot-ui"; break
            }
            marker.sharingType = value; marker.displayIfNeeded(); CATransaction.flush(); await pause(0.15)
            // Sharing privacy can remove a window from some inventories.
            // Center restoration was measured with readOnly before these
            // fixed captures; changing only sharing must keep that frame.
            guard let id = fixedMarkerID, marker.isVisible, marker.windowNumber > 0,
                  CGWindowID(marker.windowNumber) == id, sameMarkerFrame(marker.frame, fixedMarkerFrame),
                  let inventory = surfaces() else {
                result["reason"] = "fixed-marker-center-not-confirmed"; break
            }
            if value == .readOnly {
                guard let actual = observedMarker(in: inventory, id: id),
                      sameMarkerFrame(actual.frame, fixedMarkerQuartzFrame) else {
                    result["reason"] = "fixed-marker-center-not-confirmed"; break
                }
            }
            let before = coverage(area, cursorPolicy: .fixedCLI)
            guard before.0 else { result["reason"] = "coverage-not-authoritative"; result["coverage"] = before.1; break }
            let output = images.appendingPathComponent(name + "-" + label + ".png")
            defer { try? FileManager.default.removeItem(at: output) }
            var sample: Fields = ["sharingType": label, "arguments": args, "before": before.1]
            do {
                let child = try launch(args, output: output)
                let until = min(deadline - 3, now + 5)
                var auditSafe = true, audits = 0
                while child.isRunning, now < until {
                    audits += 1
                    if !coverage(area, cursorPolicy: .fixedCLI).0 { auditSafe = false; break }
                    await pause()
                }
                let exitedUnassisted = !child.isRunning
                sample["cleanupSignals"] = await cleanup(child)
                let after = coverage(area, cursorPolicy: .fixedCLI)
                sample["after"] = after.1; sample["duringAuditCount"] = audits
                sample["coverageStable"] = auditSafe && after.0
                sample["exitedUnassisted"] = exitedUnassisted
                sample["exitStatus"] = child.isRunning ? NSNull() : child.terminationStatus as Any
                sample["completed"] = exitedUnassisted && !child.isRunning && child.terminationStatus == 0 && auditSafe && after.0
                if auditSafe && after.0 {
                    sample["image"] = imageFacts(output, area: area, compareColors: true)
                } else { sample["image"] = ["discardedWithoutPixelRead": true] }
                result["status"] = "OBSERVED"
            } catch { sample["launchError"] = String(describing: error) }
            samples.append(sample)
        }
        result["samples"] = samples
        let readOnly = (samples.first?["image"] as? Fields)?["colorObservation"] as? String
        let none = (samples.last?["image"] as? Fields)?["colorObservation"] as? String
        result["sharingConclusion"] = samples.count == 2 && samples.allSatisfy { $0["completed"] as? Bool == true } && readOnly == "marker-visible" ?
            (none == "marker-visible" ? "none-marker-still-visible" : none == "marker-absent-owned-blue" ? "none-marker-excluded" : "inconclusive") : "inconclusive"
        return result
    }

    private func ownAXHit(_ point: CGPoint) -> Fields {
        let mouse = PublicReleaseUI.pointHit(point)
        let system = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(system, 0.2)
        var node: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &node)
        var pid: pid_t = 0, value: CFTypeRef?
        if let node { AXUIElementSetMessagingTimeout(node, 0.2); AXUIElementGetPid(node, &pid)
            AXUIElementCopyAttributeValue(node, kAXIdentifierAttribute as CFString, &value) }
        let matches = marker.windowNumber > 0 && mouse.matches(number: CGWindowID(marker.windowNumber), pid: getpid())
            && status == .success && pid == getpid() && value as? String == identifier
        return mouse.fields.merging(["matchesOwnedControl": matches, "status": status.rawValue, "ownerPID": pid]) { _, new in new }
    }

    private var fixedMarkerQuartzFrame: CGRect {
        CGRect(x: display.midX - fixedMarkerFrame.width / 2, y: display.midY - fixedMarkerFrame.height / 2,
               width: fixedMarkerFrame.width, height: fixedMarkerFrame.height)
    }

    private func sameMarkerFrame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 &&
            abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }

    private func observedMarker(in list: [Surface], id: CGWindowID) -> Surface? {
        guard marker.isVisible, marker.isOpaque, marker.contentView?.isOpaque == true,
              marker.alphaValue == 1, marker.windowNumber > 0, CGWindowID(marker.windowNumber) == id,
              let observed = list.first(where: { $0.pid == getpid() && $0.id == id && $0.layer == 103 }),
              observed.alpha == 1, display.contains(observed.frame),
              abs(observed.frame.width - fixedMarkerFrame.width) < 1,
              abs(observed.frame.height - fixedMarkerFrame.height) < 1 else { return nil }
        return observed
    }

    private func waitForMarker(_ target: CGRect, id: CGWindowID, budgetEnd: Double) async -> [Surface]? {
        let until = min(budgetEnd, now + 0.4)
        while now < until, !finishing {
            if let list = surfaces(), let observed = observedMarker(in: list, id: id),
               sameMarkerFrame(observed.frame, target) { return list }
            await pause()
        }
        return nil
    }

    private func controlPoint(in frame: CGRect, id: CGWindowID) -> CGPoint? {
        let candidates = [(0.5, 0.5), (0.25, 0.5), (0.75, 0.5), (0.5, 0.25), (0.5, 0.75)].map {
            CGPoint(x: frame.minX + frame.width * CGFloat($0.0),
                    y: frame.minY + frame.height * CGFloat($0.1))
        }
        return candidates.first { point in
            display.contains(point) && frame.insetBy(dx: 8, dy: 8).contains(point) &&
                PublicReleaseUI.pointHit(point).matches(number: id, pid: getpid())
        }
    }

    private func controlBlockers(_ frame: CGRect, inventory: [Surface]) -> [Surface] {
        inventory.filter { $0.pid != getpid() && $0.layer >= 0 && $0.frame.intersects(frame) }
    }

    private func blockerGeometry(_ blockers: [Surface]) -> [Fields] {
        blockers.prefix(6).map { ["level": $0.layer, "frame": rect($0.frame)] }
    }

    // Move only this probe's cancel panel to bounded interior locations. The
    // inventory's rectangles remain diagnostic: they cannot distinguish a
    // transparent Dock tracking surface from a real mouse-down target. After
    // each move require the exact observed panel, native mouse hit and AX
    // control, plus opaque display coverage, before starting the selector.
    private func positionOwnedControl(id: CGWindowID, result: inout Fields) async -> (Surface, CGPoint)? {
        var attempts: [Fields] = [], coveredLevels: Set<Int> = []
        defer {
            result["markerPlacementAttempts"] = attempts
            result["coveredControlLevels"] = coveredLevels.sorted()
        }
        guard let initial = surfaces(), let start = observedMarker(in: initial, id: id) else {
            result["reason"] = "owned-control-unavailable"; return nil
        }
        var inventory = initial, observed = start
        var targets = [start.frame]
        let centers: [(CGFloat, CGFloat)] = [(0.5, 0.5), (0.2, 0.5), (0.8, 0.5), (0.5, 0.2), (0.5, 0.8),
            (0.2, 0.2), (0.8, 0.2), (0.2, 0.8), (0.8, 0.8)]
        for (x, y) in centers {
            let target = CGRect(x: display.minX + display.width * x - fixedMarkerFrame.width / 2,
                y: display.minY + display.height * y - fixedMarkerFrame.height / 2,
                width: fixedMarkerFrame.width, height: fixedMarkerFrame.height)
            if display.insetBy(dx: 16, dy: 16).contains(target),
               !targets.contains(where: { sameMarkerFrame($0, target) }) { targets.append(target) }
        }
        var reason = "unowned-window-at-click-point"
        for target in targets {
            guard now < deadline - 12, !finishing, screenshotUI(inventory).isEmpty else {
                result["reason"] = "budget-or-existing-screenshot-ui"; return nil
            }
            var attempt: Fields = ["requestedFrame": rect(target)]
            let blockers = controlBlockers(target, inventory: inventory)
            coveredLevels.formUnion(blockers.map(\.layer))
            attempt["foreignControlBounds"] = blockerGeometry(blockers)
            if !sameMarkerFrame(observed.frame, target) {
                // Quartz window bounds are top-down while AppKit frames are
                // bottom-up. Use the observed current origin rather than
                // assuming an unverified screen/global coordinate offset.
                let appFrame = marker.frame.offsetBy(dx: target.minX - observed.frame.minX,
                                                     dy: observed.frame.minY - target.minY)
                marker.setFrame(appFrame, display: true)
                marker.displayIfNeeded(); CATransaction.flush()
                guard let moved = await waitForMarker(target, id: id, budgetEnd: deadline - 12),
                      let real = observedMarker(in: moved, id: id) else {
                    attempt["reason"] = "marker-move-not-observed"; attempts.append(attempt)
                    result["reason"] = "owned-control-unavailable-after-relocation"; return nil
                }
                inventory = moved; observed = real
            }
            attempt["observedMarkerID"] = observed.id; attempt["observedFrame"] = rect(observed.frame)
            let coverageAfterPlacement = coverage(display, cursorPolicy: .interactiveCancellation)
            result["coverageAfterMarkerPlacement"] = coverageAfterPlacement.1
            guard coverageAfterPlacement.0, let fresh = surfaces(), screenshotUI(fresh).isEmpty,
                  let real = observedMarker(in: fresh, id: id), sameMarkerFrame(real.frame, observed.frame),
                  !fresh.contains(where: { $0.pid != getpid() && $0.layer == 0 && $0.frame.intersects(display) }) else {
                attempt["reason"] = "post-placement-inventory-or-coverage-unsafe"; attempts.append(attempt)
                result["reason"] = "unowned-selectable-window-or-display-coverage"; return nil
            }
            inventory = fresh; observed = real
            let actualBlockers = controlBlockers(real.frame, inventory: inventory)
            coveredLevels.formUnion(actualBlockers.map(\.layer))
            attempt["observedForeignControlBounds"] = blockerGeometry(actualBlockers)
            guard let point = controlPoint(in: real.frame, id: id) else {
                attempt["reason"] = "observed-points-covered"; attempts.append(attempt); continue
            }
            let hit = ownAXHit(point)
            attempt["pointOwnershipBeforeSelector"] = hit
            attempt["AXBeforeSelectorMatchesOwnedControl"] = hit["matchesOwnedControl"] as? Bool == true
            guard hit["matchesOwnedControl"] as? Bool == true else {
                reason = "owned-control-AX-not-confirmed"; attempt["reason"] = reason
                attempts.append(attempt); continue
            }
            attempt["point"] = [Double(point.x), Double(point.y)]
            attempts.append(attempt)
            return (real, point)
        }
        result["reason"] = reason; return nil
    }

    private func restoreFixedMarker() async -> Bool {
        guard let id = fixedMarkerID, now < deadline - 8, !finishing else { return false }
        marker.sharingType = .readOnly
        marker.setFrame(fixedMarkerFrame, display: true)
        marker.displayIfNeeded(); CATransaction.flush()
        let wanted = fixedMarkerQuartzFrame
        guard let list = await waitForMarker(wanted, id: id, budgetEnd: deadline - 8),
              let real = observedMarker(in: list, id: id), screenshotUI(list).isEmpty else {
            report["fixedMarkerRestore"] = ["confirmed": false, "expectedFrame": rect(wanted)]
            return false
        }
        report["fixedMarkerRestore"] = ["confirmed": true, "markerID": id,
                                         "expectedFrame": rect(wanted), "observedFrame": rect(real.frame)]
        return true
    }

    private func interactive(_ mode: String, tag: Int64) async -> Fields {
        let args = ["-x", "-i", "-U", "-J", mode, "-t", "png"]
        var result: Fields = ["case": "interactive-" + mode, "arguments": args,
                              "status": "NOT_RUN", "controlLevel": 103, "eventPairsPosted": 0,
                              "cursorPolicy": CursorPolicy.interactiveCancellation.rawValue]
        guard CGPreflightPostEventAccess(), AXIsProcessTrusted() else {
            result["reason"] = "existing-post-event-or-AX-permission-unavailable"; return result
        }
        guard now < deadline - 12, let before = surfaces(), screenshotUI(before).isEmpty else {
            result["reason"] = "budget-or-existing-screenshot-ui"; return result
        }
        // The chooser may ignore high-level panels. Other ordinary selectable
        // windows are therefore forbidden even when our blue cover hides them.
        let foreignNormal = before.filter { $0.pid != getpid() && $0.layer == 0 && $0.frame.intersects(display) }
        let protectedBeforeSelector = coverage(display, cursorPolicy: .interactiveCancellation)
        result["coverageBeforeSelector"] = protectedBeforeSelector.1
        guard foreignNormal.isEmpty, protectedBeforeSelector.0 else {
            result["reason"] = "unowned-selectable-window-or-display-coverage"; result["foreignNormalWindowCount"] = foreignNormal.count
            return result
        }
        marker.sharingType = .none; marker.orderFrontRegardless(); control.reset(tag)
        marker.displayIfNeeded(); CATransaction.flush()
        guard let id = fixedMarkerID else { result["reason"] = "owned-control-unavailable"; return result }
        guard let (selected, point) = await positionOwnedControl(id: id, result: &result) else { return result }
        result["ownedControlPoint"] = [Double(point.x), Double(point.y)]
        result["ownedControlFrameBeforeSelector"] = rect(selected.frame)
        result["ownedControlID"] = id
        let output = images.appendingPathComponent("interactive-" + mode + ".png")
        defer { control.cancel = nil; try? FileManager.default.removeItem(at: output) }
        do {
            let child = try launch(args, output: output); selectorLaunched = true
            var interruptRequests = 0
            control.cancel = { if child.isRunning { interruptRequests += 1; child.interrupt() } }
            var ui: [Surface] = []
            let until = min(deadline - 6, now + 5)
            while child.isRunning, now < until {
                if let current = surfaces() { ui = screenshotUI(current) }
                if !ui.isEmpty { break }; await pause()
            }
            result["selectorUIObserved"] = !ui.isEmpty; result["selectorWindows"] = ui.prefix(6).map(\.fields)
            let protected = coverage(display, allowingUI: Set(ui.map(\.id)), cursorPolicy: .interactiveCancellation)
            let hit = ownAXHit(point); result["AXHitBeforeClick"] = hit; result["coverageBeforeClick"] = protected.1
            let uiIDs = Set(ui.map(\.id))
            let inputSceneSafe = surfaces().map { list in
                guard let real = observedMarker(in: list, id: id), sameMarkerFrame(real.frame, selected.frame),
                      display.contains(point), real.frame.insetBy(dx: 8, dy: 8).contains(point) else { return false }
                result["ownedControlFrameBeforeClick"] = rect(real.frame)
                return !list.contains { $0.pid != getpid() && !uiIDs.contains($0.id) &&
                    $0.layer == 0 && $0.frame.intersects(display) }
            } ?? false
            result["selectableSceneStillOwned"] = inputSceneSafe
            if child.isRunning, !ui.isEmpty, protected.0, inputSceneSafe, hit["matchesOwnedControl"] as? Bool == true,
               let source = CGEventSource(stateID: .hidSystemState),
               let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
               let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
                down.setIntegerValueField(.eventSourceUserData, value: tag); up.setIntegerValueField(.eventSourceUserData, value: tag)
                down.setIntegerValueField(.mouseEventClickState, value: 1); up.setIntegerValueField(.mouseEventClickState, value: 1)
                down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
                result["eventPairsPosted"] = 1; result["status"] = "OBSERVED"
                result["exitedAfterSingleClickBeforeCleanup"] = await waitForExit(child, seconds: 3)
            } else { result["reason"] = "selector-or-owned-hit-not-confirmed" }
            result["receivedEvents"] = control.counts
            result["childInterruptRequestsFromControl"] = interruptRequests
            result["cleanupSignals"] = await cleanup(child)
            result["childExited"] = !child.isRunning
            result["exitStatus"] = child.isRunning ? NSNull() : child.terminationStatus as Any
            await pause(0.3)
            let residual = surfaces().map { screenshotUI($0) }
            if let residual { result["selectorUIResidual"] = !residual.isEmpty }
            else { result["selectorUIResidual"] = NSNull() }
            result["residualWindows"] = residual?.prefix(6).map(\.fields) ?? []
            // UI itself can remain after the CLI child exits. Do not kill it or
            // synthesize Escape; preserve this fact and stop subsequent cases.
            let safeAfter = residual.map {
                coverage(display, allowingUI: Set($0.map(\.id)), cursorPolicy: .interactiveCancellation).0
            } ?? false
            let image = safeAfter ? imageFacts(output, area: display, compareColors: false) : ["discardedWithoutPixelRead": true]
            result["imageAfterCancelAndCleanup"] = image
            result["singleClickCancellationObserved"] = control.downs == 1 && control.ups == 1 &&
                control.cancellations == 1 && interruptRequests == 1 && control.foreignEvents == 0 &&
                result["exitedAfterSingleClickBeforeCleanup"] as? Bool == true &&
                image["validPNG"] as? Bool == false && residual?.isEmpty == true
        } catch { result["reason"] = "launch-failed"; result["launchError"] = String(describing: error) }
        return result
    }

    // Apple documents Escape as native region cancellation. This deliberately
    // does not claim that the product's mouse cancellation control was invoked.
    private func cancelRegionWithEscape() async -> Fields {
        let args = ["-x", "-i", "-U", "-J", "selection", "-t", "png"]
        let fm = FileManager.default
        let output = images.appendingPathComponent("interactive-selection-escape.png")
        var result: Fields = ["case": "interactive-selection-escape", "status": "NOT_RUN",
                              "scope": "macOS Screenshot Escape; not Nearpane click cancellation",
                              "arguments": args, "keyPairsPosted": 0, "escapeCancellationObserved": false]
        guard CGPreflightPostEventAccess(), AXIsProcessTrusted(), now < deadline - 16,
              let before = surfaces(), screenshotUI(before).isEmpty,
              !before.contains(where: { $0.pid != getpid() && $0.layer == 0 && $0.frame.intersects(display) }),
              coverage(display, cursorPolicy: .interactiveCancellation).0,
              !fm.fileExists(atPath: output.path) else {
            result["reason"] = "escape-owned-desktop-or-permission-unavailable"; return result
        }
        NSApp.activate()
        await pause(0.15)
        let afterActivation = surfaces()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
              let afterActivation, screenshotUI(afterActivation).isEmpty,
              !afterActivation.contains(where: { $0.pid != getpid() && $0.layer == 0 && $0.frame.intersects(display) }),
              coverage(display, cursorPolicy: .interactiveCancellation).0 else {
            result["reason"] = "owned-fixture-did-not-take-focus-or-desktop-changed"; return result
        }
        defer { try? fm.removeItem(at: output) }
        do {
            let child = try launch(args, output: output); selectorLaunched = true
            let readyBy = min(now + 5, deadline - 9)
            var scene: [Surface]?
            while child.isRunning, now < readyBy {
                if let current = surfaces(), current.contains(where: {
                    $0.pid == child.processIdentifier && $0.frame.intersects(display)
                }), screenshotUI(current).contains(where: { $0.pid != child.processIdentifier }) {
                    scene = current; break
                }
                await pause()
            }
            if let scene, child.isRunning, ownedCaptureIdentity(child.processIdentifier) != nil {
                let ui = screenshotUI(scene), ids = Set(ui.map(\.id))
                let allowedPIDs = Set(ui.map(\.pid)).union([getpid()])
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                result["frontmostPID"] = front.map { $0 as Any } ?? NSNull()
                result["selectorWindows"] = ui.prefix(6).map(\.fields)
                let protected = coverage(display, allowingUI: ids, cursorPolicy: .interactiveCancellation)
                result["coverageBeforeEscape"] = protected.1
                let foreignNormal = scene.contains { $0.pid != getpid() && !ids.contains($0.id) &&
                    $0.layer == 0 && $0.frame.intersects(display) }
                if front.map({ allowedPIDs.contains($0) }) == true, !foreignNormal, protected.0,
                   CGPreflightPostEventAccess(), AXIsProcessTrusted(), child.isRunning,
                   NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
                   let source = CGEventSource(stateID: .hidSystemState),
                   let down = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true),
                   let up = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false) {
                    down.flags = []; up.flags = []
                    down.setIntegerValueField(.eventSourceUserData, value: 0x4e535004)
                    up.setIntegerValueField(.eventSourceUserData, value: 0x4e535004)
                    down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
                    result["status"] = "OBSERVED"; result["keyPairsPosted"] = 1
                    let until = min(now + 4, deadline)
                    var cleared = false
                    while now < until {
                        if !child.isRunning, let current = surfaces(), screenshotUI(current).isEmpty,
                           coverage(display, cursorPolicy: .interactiveCancellation).0 {
                            cleared = true; break
                        }
                        await pause()
                    }
                    let noOutput = !fm.fileExists(atPath: output.path)
                    result["naturalExitAndSelectorUIAbsent"] = cleared
                    result["noOutputFileBeforeCleanup"] = noOutput
                    result["escapeCancellationObserved"] = cleared && noOutput
                } else { result["reason"] = "escape-focus-or-owned-scene-not-confirmed" }
            } else { result["reason"] = "live-owned-selector-and-system-ui-not-confirmed" }
            result["cleanupSignals"] = await cleanup(child)
        } catch { result["reason"] = "launch-failed"; result["launchError"] = String(describing: error) }
        return result
    }

    private func retrySelectionAfterCancel() async -> Fields {
        var result: Fields = ["case": "interactive-selection-retry", "status": "NOT_RUN",
                              "scope": "macOS selector mouse drag, not product tray persistence"]
        guard cases.last?["escapeCancellationObserved"] as? Bool == true else {
            result["reason"] = "preceding-escape-cancellation-not-established"; return result
        }
        guard CGPreflightPostEventAccess(), AXIsProcessTrusted(), now < deadline - 16,
              await restoreFixedMarker(), let id = fixedMarkerID, let initial = surfaces(),
              screenshotUI(initial).isEmpty, let controlSurface = observedMarker(in: initial, id: id),
              coverage(display, cursorPolicy: .interactiveCancellation).0 else {
            result["reason"] = "retry-owned-scene-or-permission-unavailable"; return result
        }
        let selection = controlSurface.frame.insetBy(dx: 14, dy: 12).integral
        let start = CGPoint(x: selection.minX, y: selection.minY)
        let end = CGPoint(x: selection.maxX, y: selection.maxY)
        let output = images.appendingPathComponent("interactive-selection-retry.png")
        defer { try? FileManager.default.removeItem(at: output) }
        let arguments = ["-x", "-i", "-U", "-J", "selection", "-t", "png"]
        result["arguments"] = arguments; result["expectedDragFrame"] = rect(selection)
        do {
            let startTime = now
            let child = try launch(arguments, output: output); selectorLaunched = true
            var ui: [Surface] = []
            let readyBy = min(now + 5, deadline - 8)
            while child.isRunning, now < readyBy {
                if let current = surfaces() { ui = screenshotUI(current) }
                if !ui.isEmpty { break }; await pause()
            }
            let uiIDs = Set(ui.map(\.id))
            result["selectorVisibleMilliseconds"] = ui.isEmpty ? NSNull() : Int((now - startTime) * 1000) as Any
            let protected = coverage(display, allowingUI: uiIDs, cursorPolicy: .interactiveCancellation)
            result["coverageBeforeDrag"] = protected.1
            let startHit = ownAXHit(start), endHit = ownAXHit(end)
            result["ownedStartHit"] = startHit; result["ownedEndHit"] = endHit
            let sceneSafe = surfaces().map { list in
                guard let fresh = observedMarker(in: list, id: id), sameMarkerFrame(fresh.frame, controlSurface.frame) else {
                    return false
                }
                return !list.contains { $0.pid != getpid() && !uiIDs.contains($0.id) &&
                    $0.layer == 0 && $0.frame.intersects(display) }
            } ?? false
            if child.isRunning, !ui.isEmpty, protected.0, sceneSafe,
               startHit["matchesOwnedControl"] as? Bool == true, endHit["matchesOwnedControl"] as? Bool == true,
               let source = CGEventSource(stateID: .hidSystemState) {
                func event(_ type: CGEventType, _ point: CGPoint) -> CGEvent? {
                    let value = CGEvent(mouseEventSource: source, mouseType: type,
                                        mouseCursorPosition: point, mouseButton: .left)
                    value?.setIntegerValueField(.eventSourceUserData, value: 0x4e535003)
                    return value
                }
                let path = (1...8).map { step in
                    let fraction = CGFloat(step) / 8
                    return CGPoint(x: start.x + selection.width * fraction, y: start.y + selection.height * fraction)
                }
                let drags = path.compactMap { event(.leftMouseDragged, $0) }
                if let moved = event(.mouseMoved, start), let down = event(.leftMouseDown, start),
                   let up = event(.leftMouseUp, end), drags.count == path.count {
                    let dragStart = now
                    moved.post(tap: .cghidEventTap); down.post(tap: .cghidEventTap)
                    for drag in drags { drag.post(tap: .cghidEventTap); await pause(0.017) }
                    up.post(tap: .cghidEventTap)
                    let naturalExit = await waitForExit(child, seconds: 4)
                    result["status"] = "OBSERVED"
                    result["postedDragMoves"] = drags.count
                    result["naturalExit"] = naturalExit
                    result["dragToExitMilliseconds"] = naturalExit ? Int((now - dragStart) * 1000) as Any : NSNull()
                    let after = surfaces()
                    let residual = after.map { screenshotUI($0) }
                    let canInspect = naturalExit && child.terminationStatus == 0 && residual?.isEmpty == true &&
                        coverage(display, cursorPolicy: .interactiveCancellation).0
                    if canInspect {
                        let facts = imageFacts(output, area: selection, compareColors: true)
                        result["image"] = facts
                        let scale = NSScreen.main?.backingScaleFactor ?? -1
                        let sizeMatches = abs(CGFloat(facts["width"] as? Int ?? 0) - selection.width * scale) <= 2 &&
                            abs(CGFloat(facts["height"] as? Int ?? 0) - selection.height * scale) <= 2
                        result["validOwnedRetryPixels"] = facts["validPNG"] as? Bool == true && sizeMatches &&
                            (facts["magentaFraction"] as? Double ?? 0) > 0.95
                    } else { result["reason"] = "retry-did-not-exit-cleanly-or-scene-no-longer-owned" }
                }
            } else { result["reason"] = "retry-selector-or-both-owned-endpoints-not-confirmed" }
            result["cleanupSignals"] = await cleanup(child)
        } catch { result["reason"] = "retry-launch-failed"; result["launchError"] = String(describing: error) }
        return result
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        deadline = now + budget
        let retrySelection = ProcessInfo.processInfo.environment["NEARPANE_NATIVE_SCREENSHOT_RETRY"] == "1"
        report = ["schema": 1, "purpose": "bounded native Screenshot capability probe; not release acceptance",
            "status": "RUNNING", "pid": getpid(), "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
            "screenCapturePreflight": CGPreflightScreenCaptureAccess(), "postEventPreflight": CGPreflightPostEventAccess(),
            "accessibilityTrusted": AXIsProcessTrusted(), "budgetSeconds": budget,
            "caseOrder": (retrySelection ? ["interactive-selection-escape", "interactive-selection-retry"] :
                ["interactive-window", "interactive-selection"]) + ["fixed-region", "fixed-display"],
            "caseOrderRationale": retrySelection
                ? "bounded native Escape cancellation then new region selection; no mouse cancel claim"
                : "attempt interactive cancellation before fixed captures can change the observed window stack",
            "uncovered": ["interactive window image completion", "live toolbar mode-change callbacks", "multi-display",
                          "production 18.7 pt button partitions", "atomic window-stack/image transaction"],
            "coverageMethod": "owned opaque cover; authenticated system cursor classified for metadata admission or fixed noninteractive CLI without -C; bounded interactive cancellation additionally binds the cursor footprint to the current pointer, retaining foreign-window, point/AX and no-PNG cancellation checks; unknown or unbound surfaces block; WindowServer before/during/after fixed capture; no titles or external pixels requested"]
        save()
        Task { @MainActor in
            await pause(max(1, budget - 3))
            if !finishing { await finish(status: "INCOMPLETE", reason: "native-runtime-budget") }
        }
        Task { @MainActor in await run() }
    }

    private func run() async {
        guard let initial = surfaces() else { await finish(status: "NOT_RUN", reason: "window-metadata-unavailable"); return }
        let existing = screenshotUI(initial)
        report["existingScreenshotUI"] = existing.prefix(6).map(\.fields)
        guard existing.isEmpty else { await finish(status: "NOT_RUN", reason: "existing-screenshot-ui-left-untouched"); return }
        guard CGPreflightScreenCaptureAccess() else { await finish(status: "NOT_RUN", reason: "existing-screen-recording-permission-unavailable"); return }
        var activeCount: UInt32 = 0
        guard NSScreen.screens.count == 1, let screen = NSScreen.screens.first,
              CGGetActiveDisplayList(0, nil, &activeCount) == .success, activeCount == 1,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              number.uint32Value == CGMainDisplayID() else {
            await finish(status: "NOT_RUN", reason: "single-primary-display-not-confirmed"); return
        }
        display = CGDisplayBounds(number.uint32Value)
        guard display.width >= 640, display.height >= 480 else { await finish(status: "NOT_RUN", reason: "display-too-small"); return }
        report["display"] = ["id": number.uint32Value, "quartzBounds": rect(display), "CLIIndex": 1]
        makeScene(screen); await pause(0.2)
        if marker.windowNumber > 0 { fixedMarkerID = CGWindowID(marker.windowNumber) }
        // This is only admission to the probe, not permission to capture pixels
        // or click. Interactive cancellation rechecks current-pointer coverage
        // and owned input; fixed cases recheck their no-cursor CLI contract throughout.
        let fullCoverage = coverage(display, cursorPolicy: .admission)
        report["initialCoverage"] = fullCoverage.1
        guard fullCoverage.0 else { await finish(status: "NOT_RUN", reason: "display-not-covered-exclusively-by-owned-windows"); return }
        let retrySelection = ProcessInfo.processInfo.environment["NEARPANE_NATIVE_SCREENSHOT_RETRY"] == "1"
        if retrySelection {
            cases.append(await cancelRegionWithEscape()); save()
            cases.append(await retrySelectionAfterCancel()); save()
        } else {
            cases.append(await interactive("window", tag: 0x4e535001)); save()
            cases.append(await interactive("selection", tag: 0x4e535002)); save()
        }
        let afterInteractive = surfaces()
        let residual = afterInteractive.map { screenshotUI($0) }
        var observation: Fields = ["windowMetadataAvailable": afterInteractive != nil,
                                   "residualWindows": residual?.prefix(6).map(\.fields) ?? []]
        if let residual { observation["selectorUIResidual"] = !residual.isEmpty }
        else { observation["selectorUIResidual"] = NSNull() }
        report["afterInteractive"] = observation; save()
        let fixedReason: String?
        if residual?.isEmpty != true {
            fixedReason = afterInteractive == nil ? "window-metadata-unavailable-after-interactive" : "screenshot-ui-remains-after-interactive"
        } else {
            fixedReason = await restoreFixedMarker() ? nil : "fixed-marker-center-not-confirmed"
        }
        save()
        if let reason = fixedReason {
            for name in ["fixed-region", "fixed-display"] {
                cases.append(["case": name, "scope": "fixed system CLI capture; not the interactive selector",
                              "status": "NOT_RUN", "reason": reason, "afterInteractive": observation,
                              "samples": [], "sharingConclusion": "inconclusive"])
            }
            save()
        } else {
            let r = [region.minX, region.minY, region.width, region.height].map { String(Int($0)) }.joined(separator: ",")
            cases.append(await sharing("fixed-region", area: region, flags: ["-R", r])); save()
            cases.append(await sharing("fixed-display", area: display, flags: ["-D", "1"])); save()
        }
        await finish(status: cases.contains { $0["status"] as? String == "OBSERVED" } ? "OBSERVED" : "NOT_RUN")
    }

    private func finish(status: String, reason: String? = nil) async {
        guard !finishing else { return }; finishing = true
        var finalSignals: [[String]] = []
        for child in children where child.isRunning { finalSignals.append(await cleanup(child)) }
        report["finalCleanupSignals"] = finalSignals
        let stopped = children.allSatisfy { !$0.isRunning }
        report["allOwnedProcessesExited"] = stopped
        if !stopped {
            report["status"] = "INCOMPLETE"; report["reason"] = "owned-child-survived-cleanup-canvas-kept-for-runner-cleanup"
            save(); return
        }
        // Keep the protective canvas in place until every owned capture child is stopped.
        windows.reversed().forEach { $0.orderOut(nil); $0.close() }
        report["ownedWindowsClosed"] = windows.allSatisfy { !$0.isVisible }
        if let list = surfaces() {
            let residual = screenshotUI(list)
            report["systemUIAfterCleanup"] = residual.prefix(6).map(\.fields)
            report["desktopReadyForFollowingGUI"] = stopped && residual.isEmpty && windows.allSatisfy { !$0.isVisible }
        } else {
            report["systemUIAfterCleanup"] = NSNull(); report["desktopReadyForFollowingGUI"] = NSNull()
        }
        report["status"] = status; if let reason { report["reason"] = reason }
        report["temporaryImagesRemoved"] = (try? FileManager.default.contentsOfDirectory(atPath: images.path).isEmpty) ?? false
        report["selectorLaunched"] = selectorLaunched
        save(); NSApp.terminate(nil)
    }
}

@main
private enum NativeScreenshotProbeMain {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 4, let budget = Double(CommandLine.arguments[3]),
              budget >= 12, budget <= 90 else { exit(2) }
        let delegate = ScreenshotProbe(receipt: URL(fileURLWithPath: CommandLine.arguments[1]),
            images: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true), budget: budget)
        let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
