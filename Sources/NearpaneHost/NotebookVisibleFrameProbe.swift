#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import CoreGraphics
import NearpaneUI
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit

/// Opt-in acceptance only. Streams pixels from the exact owned inactive
/// warehouse window; it never captures the display or refreshes its views.
@MainActor
enum NotebookVisibleFrameProbe {
    private struct Failure: LocalizedError { let errorDescription: String? }

    static func run(main: NSWindow, sidebar: NSWindow, original: String,
                    selection: NSRange, output: URL) async throws {
        let evidence = output.appendingPathComponent("notebook-visible-frames", isDirectory: true)
        try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: false)
        // These are synthetic fixtures, not the owner's notebook. The caller
        // already owns the executable-bound disposable acceptance session.
        let cases = [
            ("short", "已有中文正文，接下来继续书写。"),
            ("long", (1...36).map { "第\($0)段：连续阅读时保留原有的中文正文。" }.joined(separator: "\n"))
        ]
        for (name, seed) in cases {
            guard try await UnifiedWorkbenchAcceptance.replaceText(seed, identifier: "quick-notes-editor",
                in: sidebar, diagnostics: evidence, receipt: "seed-" + name),
                let side = UnifiedWorkbenchAcceptance.nativeTextEditor("quick-notes-editor", in: sidebar),
                let body = UnifiedWorkbenchAcceptance.nativeTextEditor("notebook-editor-document", in: main) else {
                throw Failure(errorDescription: "Cannot seed the disposable two-surface notebook.")
            }
            // Setup is complete before any frame sampling. No setNeedsDisplay,
            // layout, ordering, resizing or focus change during the capture.
            side.setSelectedRange(NSRange(location: seed.utf16.count, length: 0))
            try await runCase(name, seed: seed, side: side, body: body, main: main,
                              sidebar: sidebar, output: evidence)
        }
        guard try await UnifiedWorkbenchAcceptance.replaceText(original, identifier: "quick-notes-editor",
            in: sidebar, diagnostics: evidence, receipt: "restore"),
            let side = UnifiedWorkbenchAcceptance.nativeTextEditor("quick-notes-editor", in: sidebar) else {
            throw Failure(errorDescription: "Cannot restore the existing acceptance fixture.")
        }
        side.setSelectedRange(selection)
    }

    private static func axText(_ editor: NSTextView) -> String? {
        let selector = NSSelectorFromString("accessibilityValue")
        guard editor.responds(to: selector), let value = editor.perform(selector)?.takeUnretainedValue() else { return nil }
        if let plain = value as? String { return plain }
        return (value as? NSAttributedString)?.string
    }

    private static func runCase(_ name: String, seed: String, side: NSTextView, body: NSTextView,
                                main: NSWindow, sidebar: NSWindow, output: URL) async throws {
        let originalFrame = main.frame, sideFrame = sidebar.frame
        // Read only our own window geometry/layer, not other applications'
        // titles, UI or pixels. It separates own completion overlays from
        // an actual missing body in the isolated reader image.
        func ownedStack() -> [[String: Any]] {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
            return list.compactMap { row in
                guard (row[kCGWindowOwnerPID as String] as? Int32) == getpid(),
                      let number = row[kCGWindowNumber as String] as? Int,
                      let layer = row[kCGWindowLayer as String] as? Int,
                      let encoded = row[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: encoded) else { return nil }
                return ["number": number, "layer": layer, "bounds": NSStringFromRect(bounds)]
            }
        }
        func ownedFocus() -> Bool {
            main.isVisible && !main.isKeyWindow && sidebar.isVisible && sidebar.isKeyWindow &&
                NSApp.isActive && sidebar.firstResponder === side && side.window === sidebar &&
                body.window === main && !body.isHiddenOrHasHiddenAncestor &&
                main.frame == originalFrame && sidebar.frame == sideFrame
        }
        guard ownedFocus() && !side.hasMarkedText() && !body.hasMarkedText(),
              side.string == seed && body.string == seed && axText(body) == seed &&
              main.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua else {
            throw Failure(errorDescription: "The existing Chinese body or inactive light reader is not ready.")
        }
        // Exclude the date heading. The short seed has one body line; the
        // long seed has multiple body lines on the same synthetic day.
        let visible = body.visibleRect.intersection(body.bounds)
        let paper = main.convertToScreen(body.convert(visible, to: nil))
        let crop = CGRect(x: paper.minX - originalFrame.minX + 2,
                          y: originalFrame.maxY - paper.maxY + 28,
                          width: paper.width - 4, height: paper.height - 30)
        let relative = CGRect(x: crop.minX / originalFrame.width, y: crop.minY / originalFrame.height,
            width: crop.width / originalFrame.width, height: crop.height / originalFrame.height)
        let displayTop = NSScreen.screens.first?.frame.maxY ?? 0
        let bodyQuartz = CGRect(x: paper.minX, y: displayTop - paper.maxY, width: paper.width, height: paper.height)
        func noOwnedOverlay(_ stack: [[String: Any]]) -> Bool {
            guard let ownIndex = stack.firstIndex(where: { $0["number"] as? Int == main.windowNumber }) else { return false }
            return !stack.prefix(ownIndex).contains { row in
                guard let bounds = row["bounds"] as? String else { return true }
                return bodyQuartz.intersects(NSRectFromString(bounds))
            }
        }
        let beforeStack = ownedStack()
        guard crop.width > 80 && crop.height > 42, CGRect(x: 0, y: 0, width: 1, height: 1).contains(relative) else {
            throw Failure(errorDescription: "Cannot isolate the actual body pixel region.")
        }
        let available = try await SCShareableContent.currentProcess
        guard let target = available.windows.first(where: {
            $0.windowID == CGWindowID(main.windowNumber) && $0.owningApplication?.processID == getpid()
        }) else { throw Failure(errorDescription: "Exact owned warehouse capture window unavailable.") }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        // A one-pixel-per-point capture is sufficient for the body-ink
        // witness; no other application or display is included.
        config.width = Int(originalFrame.width.rounded())
        config.height = Int(originalFrame.height.rounded())
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 4
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = false
        config.includeChildWindows = false
        let recorder = NotebookWindowFrameRecorder(crop: relative)
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: recorder.queue)
        try await stream.startCapture()
        var stopped = false
        var expected = seed
        var sent: [[String: Any]] = []
        var stacks: [[String: Any]] = []
        var firstKey: Double?
        var end: Double?
        var reason: String?
        do {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while recorder.snapshot().first(where: { ($0.ink ?? 0) > 0 }) == nil,
                  ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard let baseline = recorder.snapshot().first(where: { ($0.ink ?? 0) > 0 }),
                  (baseline.ink ?? 0) >= 25, ownedFocus() else {
                throw Failure(errorDescription: "No visible native Chinese-body baseline.")
            }
            // Physical Latin key sequence with the runner's already active
            // keyboard layout; no Unicode injection or designated-view call.
            // Existing Chinese text must remain continuously visible.
            let keys: [(CGKeyCode, String)] = [(8,"c"),(15,"r"),(31,"o"),(1,"s"),(1,"s"),
                                               (7,"x"),(6,"z"),(0,"a"),(11,"b")]
            firstKey = ProcessInfo.processInfo.systemUptime
            recorder.beginObservation()
            for (code, character) in keys {
                guard ownedFocus(), side.string == expected, axText(body) == expected,
                      CGEventSource.flagsState(.combinedSessionState).intersection(
                        [.maskCommand,.maskControl,.maskAlternate,.maskShift]).isEmpty else {
                    throw Failure(errorDescription: "The physical key destination or current AX body changed.")
                }
                let sentAt = ProcessInfo.processInfo.systemUptime
                let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
                let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
                guard let keyDown, let keyUp else { throw Failure(errorDescription: "Missing physical key event.") }
                keyDown.flags = []; keyUp.flags = []
                keyDown.post(tap: .cghidEventTap); keyUp.post(tap: .cghidEventTap)
                expected += character
                let delivery = ContinuousClock.now.advanced(by: .milliseconds(350))
                while (side.string != expected || body.string != expected || axText(body) != expected),
                      ContinuousClock.now < delivery && ownedFocus() {
                    try await Task.sleep(for: .milliseconds(10))
                }
                let matched = side.string == expected && body.string == expected && axText(body) == expected
                sent.append(["sentUptime": sentAt, "verifiedUptime": ProcessInfo.processInfo.systemUptime,
                             "keyCode": Int(code), "length": expected.utf16.count, "readback": matched,
                             "inactiveReader": !main.isKeyWindow, "sideFocused": ownedFocus()])
                stacks.append(["uptime": ProcessInfo.processInfo.systemUptime, "windows": ownedStack()])
                guard matched && ownedFocus() && !side.hasMarkedText() else {
                    throw Failure(errorDescription: "A physical key or its peer AX text was not confirmed.")
                }
                try await Task.sleep(for: .milliseconds(70))
            }
            // Keep observing the inactive window through the settling tail.
            try await Task.sleep(for: .milliseconds(500))
            end = ProcessInfo.processInfo.systemUptime
            guard ownedFocus() && body.string == expected && axText(body) == expected else {
                throw Failure(errorDescription: "Final inactive body/focus changed.")
            }
        } catch { reason = error.localizedDescription }
        do { try await stream.stopCapture(); stopped = true }
        catch { if reason == nil { reason = error.localizedDescription } }

        // The stream has stopped; drain its private output queue before
        // writing the receipts. No main-thread wait happened during sampling.
        recorder.queue.sync {}
        let frames = recorder.snapshot()
        let start = firstKey ?? .infinity, finish = end ?? ProcessInfo.processInfo.systemUptime
        let baseline = frames.last(where: { $0.uptime <= start && $0.ink != nil })
        let active = frames.filter { $0.uptime >= start && $0.uptime <= finish }
        let times = [baseline?.uptime ?? start] + active.map(\.uptime) + [finish]
        let maxGap = zip(times, times.dropFirst()).map { pair in pair.1 - pair.0 }.max() ?? .infinity
        let minimumInk = active.compactMap(\.ink).min()
        let threshold = max(10, (baseline?.ink ?? 0) / 8)
        let invalidStatus = active.contains { $0.status != "complete" && $0.status != "idle" }
        let changedFrames = active.filter { $0.status == "complete" }.count
        // Missing/idle data is not invented pixel evidence. Idle is a real
        // WindowServer no-change witness; a completed frame must have pixels.
        let pixelObserved = active.filter { $0.status == "complete" }.allSatisfy { ($0.ink ?? 0) >= threshold }
        let afterStack = ownedStack()
        let noCover = noOwnedOverlay(beforeStack) && noOwnedOverlay(afterStack) && stacks.allSatisfy {
            guard let windows = $0["windows"] as? [[String: Any]] else { return false }
            return noOwnedOverlay(windows)
        }
        let coverage = firstKey != nil && end != nil && frames.count >= 10 && active.count >= 8 &&
            baseline?.ink != nil && (baseline?.ink ?? 0) >= 25 && maxGap <= 0.20 && changedFrames >= 3 &&
            !invalidStatus && stopped && noCover
        let passed = coverage && pixelObserved && reason == nil && sent.count == 9
        var receipt: [String: Any] = [
            "scenario": name, "passed": passed, "coverageQualified": coverage,
            "forcedDisplay": false, "captureTarget": "own-window-only", "hostPID": getpid(),
            "windowNumber": main.windowNumber, "streamRequestedFPS": 30,
            "cropInWindowPoints": NSStringFromRect(crop), "frameCount": frames.count,
            "activeFrames": active.count, "newPixelFrames": changedFrames,
            "maxGapSeconds": maxGap.isFinite ? maxGap : -1, "thresholdInk": threshold,
            "baselineInk": baseline?.ink ?? -1, "minimumInk": minimumInk ?? -1,
            "nativeKeyAndAXReadbacks": sent, "frames": frames.map(\.dictionary),
            "ownedWindowStackBefore": beforeStack, "ownedWindowStacksDuring": stacks,
            "ownedWindowStackAfter": afterStack, "noOwnedWindowCoverAtStackSamples": noCover
        ]
        if let reason { receipt["failureReason"] = reason }
        if !coverage { receipt["coverageNote"] = "Insufficient stream cadence, ownership or frame-status evidence: NOT QUALIFIED, not a false pass." }
        if coverage && !pixelObserved { receipt["failureReason"] = "Body pixels fell below the observed Chinese-text baseline." }
        receipt["imageUptimes"] = try recorder.writeImages(to: output, name: name)
        try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys, .prettyPrinted])
            .write(to: output.appendingPathComponent(name + ".json"), options: .atomic)
        guard passed else { throw Failure(errorDescription: "Continuous native notebook visibility not qualified: " + name) }
    }
}

/// The SCStream queue sees only the opted-in window's buffers. The main actor
/// never waits synchronously for screencapture or forces a view redraw. Keep
/// frame times and ink, plus the first/lowest-ink actual image for inspection.
private final class NotebookWindowFrameRecorder: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Frame {
        let uptime: Double
        let displayTime: UInt64?
        let pts: Double?
        let status: String
        let ink: Int?
        var dictionary: [String: Any] {
            ["uptime": uptime, "displayTime": displayTime.map { String($0) } ?? "",
             "presentationTimeSeconds": pts ?? -1, "status": status, "ink": ink ?? -1]
        }
    }
    let queue = DispatchQueue(label: "nearpane.acceptance.notebook-owned-frames")
    private let lock = NSLock()
    private let crop: CGRect
    private let context = CIContext()
    private var frames: [Frame] = []
    private var firstImage: CGImage?
    private var worstImage: CGImage?
    private var lowestInk = Int.max
    private var observationStart: Double?
    private var firstImageUptime: Double?
    private var worstImageUptime: Double?

    init(crop: CGRect) { self.crop = crop }

    func snapshot() -> [Frame] { lock.withLock { frames } }
    func beginObservation() {
        lock.withLock { observationStart = ProcessInfo.processInfo.systemUptime }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let attachments = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,
            createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        let status = (attachments?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:))
        let label: String
        switch status {
        case .complete?: label = "complete"
        case .idle?: label = "idle"
        case .started?: label = "started"
        case .blank?: label = "blank"
        case .suspended?: label = "suspended"
        default: label = "other"
        }
        var count: Int?
        if status == .complete, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            count = ink(in: buffer)
            if let count {
                let need = lock.withLock {
                    observationStart.map { uptime >= $0 && count < lowestInk } ?? (firstImage == nil)
                }
                if need {
                    let ci = CIImage(cvPixelBuffer: buffer)
                    if let rendered = context.createCGImage(ci, from: ci.extent) {
                        lock.withLock {
                            if observationStart.map({ uptime >= $0 }) == true {
                                if count < lowestInk {
                                    lowestInk = count; worstImage = rendered; worstImageUptime = uptime
                                }
                            } else if firstImage == nil {
                                firstImage = rendered; firstImageUptime = uptime
                            }
                        }
                    }
                }
            }
        }
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        let frame = Frame(uptime: uptime, displayTime: attachments?[.displayTime] as? UInt64,
                          pts: pts.isFinite ? pts : nil, status: label, ink: count)
        lock.withLock { frames.append(frame) }
    }

    private func ink(in buffer: CVPixelBuffer) -> Int? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let raw = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let x0 = max(0, Int(crop.minX * CGFloat(width))), x1 = min(width, Int(crop.maxX * CGFloat(width)))
        let y0 = max(0, Int(crop.minY * CGFloat(height))), y1 = min(height, Int(crop.maxY * CGFloat(height)))
        guard x0 < x1 && y0 < y1 else { return nil }
        var count = 0
        // The inactive light-paper fixture is white. Exclude date headings
        // in the geometry and count actual dark text pixels, not AX values.
        for y in Swift.stride(from: y0, to: y1, by: 2) {
            for x in Swift.stride(from: x0, to: x1, by: 2) {
                let i = y * stride + x * 4
                if raw[i] < 170 && raw[i+1] < 170 && raw[i+2] < 170 { count += 1 }
            }
        }
        return count
    }

    func writeImages(to output: URL, name: String) throws -> [String: Double] {
        let images = lock.withLock { [("first", firstImage, firstImageUptime), ("minimum-ink", worstImage, worstImageUptime)] }
        var times: [String: Double] = [:]
        for (label, image, uptime) in images {
            guard let image else { continue }
            if let uptime { times[label] = uptime }
            let url = output.appendingPathComponent(name + "-" + label + ".png")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        }
        return times
    }
}
#endif
