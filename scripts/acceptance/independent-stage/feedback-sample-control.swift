// Hosted, disposable composition control. Never records pixel buffers or window titles.
// Each side is taken with the same filter and pixel format as the Release frame observer.
import AppKit
import CoreMedia
import ScreenCaptureKit

private func emit(_ row: [String: Any]) {
    guard var bytes = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { exit(2) }
    bytes.append(10)
    FileHandle.standardOutput.write(bytes)
}

private func inventory(_ phase: String) {
    let begin = ProcessInfo.processInfo.systemUptime
    let opened = NPReadOnlySpacesOpen()
    let ids = opened == 1 ? NPReadAllSpaceNumbers() as? [UInt64] : nil
    emit(["event": "spaceInventory", "phase": phase, "connection": opened, "numbers": ids as Any? ?? NSNull(),
          "began": begin, "ended": ProcessInfo.processInfo.systemUptime])
}

private struct Sample: Sendable {
    let ticks: UInt64?, status: Int?, pts: Double?, began: Double, ended: Double
    let markerPixels: Int?
    var facts: [String: Any] {
        ["ticks": ticks as Any? ?? NSNull(), "status": status as Any? ?? NSNull(), "pts": pts as Any? ?? NSNull(),
         "began": began, "ended": ended, "markerPixels": markerPixels as Any? ?? NSNull()]
    }
}

private func configuration(_ crop: CGRect, cursor: Bool) -> SCStreamConfiguration {
    let config = SCStreamConfiguration()
    config.sourceRect = crop
    config.width = 60
    config.height = 16
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = cursor
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    return config
}

private func observe(_ filter: SCContentFilter, crop: CGRect) async throws -> Sample {
    let config = configuration(crop, cursor: false)
    let began = ProcessInfo.processInfo.systemUptime
    let frame = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
    return inspect(frame, began: began)
}

private func inspect(_ frame: CMSampleBuffer, began: Double) -> Sample {
    let ended = ProcessInfo.processInfo.systemUptime
    let metadata = (CMSampleBufferGetSampleAttachmentsArray(frame, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
    var markerPixels: Int?
    if frame.isValid, let surface = frame.imageBuffer, CVPixelBufferGetWidth(surface) == 60,
       CVPixelBufferGetHeight(surface) == 16, CVPixelBufferGetPixelFormatType(surface) == kCVPixelFormatType_32BGRA,
       CVPixelBufferLockBaseAddress(surface, .readOnly) == kCVReturnSuccess {
        defer { CVPixelBufferUnlockBaseAddress(surface, .readOnly) }
        if let pixels = CVPixelBufferGetBaseAddress(surface)?.assumingMemoryBound(to: UInt8.self) {
            var count = 0
            for y in 0..<16 {
                for x in 0..<60 {
                    let offset = CVPixelBufferGetBytesPerRow(surface) * y + x * 4
                    if pixels[offset] > 185 && pixels[offset + 1] < 70 && pixels[offset + 2] > 185 { count += 1 }
                }
            }
            markerPixels = count
        }
    }
    return .init(ticks: metadata?[.displayTime] as? UInt64, status: metadata?[.status] as? Int,
                 pts: frame.presentationTimeStamp.isNumeric ? frame.presentationTimeStamp.seconds : nil,
                 began: began, ended: ended, markerPixels: markerPixels)
}

private final class Sink: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "capture-control.frames")
    private var samples: [Sample] = []
    func stream(_ stream: SCStream, didOutputSampleBuffer frame: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        let sample = inspect(frame, began: ProcessInfo.processInfo.systemUptime)
        if samples.count < 64 { samples.append(sample) }
    }
    func drain() -> [[String: Any]] {
        queue.sync {
            defer { samples.removeAll(keepingCapacity: true) }
            return samples.map(\.facts)
        }
    }
}

@main private struct SampleControl {
    @MainActor static func main() async {
        do { try await run() }
        catch {
            emit(["event": "error", "domain": (error as NSError).domain, "code": (error as NSError).code])
            exit(3)
        }
    }
    @MainActor static func run() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
              env["GITHUB_REPOSITORY"] == "haohongfei2001-png/nearpane" else { exit(2) }
        if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--inventory" {
            inventory("separateProcess")
            return
        }
        let streamControl = Array(CommandLine.arguments.dropFirst()) == ["--stream-with-cursor"]
        guard CommandLine.arguments.count == 1 || streamControl else { exit(2) }
        emit(["event": "configuration", "mode": streamControl ? "streamWithCursor" : "oneShot"])
        inventory("beforePanel")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard NSScreen.screens.count == 1, let screen = NSScreen.main else { throw CocoaError(.coderValueNotFound) }
        let rect = CGRect(x: screen.frame.minX + 80, y: screen.frame.minY + 80, width: 160, height: 100)
        // Give the exclusion stream an independently changing neutral backdrop.
        let backdrop = streamControl ? NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                               backing: .buffered, defer: false) : nil
        backdrop?.isReleasedWhenClosed = false
        backdrop?.level = .floating
        backdrop?.orderFrontRegardless()
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        panel.isOpaque = true
        panel.level = .floating
        panel.orderFrontRegardless()
        defer { panel.close(); backdrop?.close(); inventory("panelClosed") }
        try await Task.sleep(for: .milliseconds(250))
        inventory("beforeShareableContent")
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        inventory("afterShareableContent")
        guard content.displays.count == 1, let display = content.displays.first,
              let original = content.windows.first(where: {
                  $0.windowID == CGWindowID(panel.windowNumber) && $0.owningApplication?.processID == getpid()
              }), display.frame.contains(original.frame) else { throw CocoaError(.coderValueNotFound) }
        let crop = CGRect(x: original.frame.midX - display.frame.minX - 30,
                          y: original.frame.midY - display.frame.minY - 8, width: 60, height: 16)
        let full = SCContentFilter(display: display, excludingWindows: [])
        let without = SCContentFilter(display: display, excludingWindows: [original])
        let left = Sink(), right = Sink()
        let displayStream = streamControl ? SCStream(filter: full, configuration: configuration(crop, cursor: true), delegate: nil) : nil
        let exclusionStream = streamControl ? SCStream(filter: without, configuration: configuration(crop, cursor: true), delegate: nil) : nil
        if let displayStream, let exclusionStream {
            try displayStream.addStreamOutput(left, type: .screen, sampleHandlerQueue: left.queue)
            try exclusionStream.addStreamOutput(right, type: .screen, sampleHandlerQueue: right.queue)
            inventory("beforeExclusionStart")
            try await exclusionStream.startCapture()
            inventory("afterExclusionStart")
            do { try await displayStream.startCapture() }
            catch { try? await exclusionStream.stopCapture(); throw error }
            inventory("afterDisplayStart")
        }
        for turn in 0..<8 {
            // Switch our own marker between two known states. The composition must show
            // this actual panel and the same-tick exclusion must omit its marker.
            let marked = turn % 2 == 1
            let beforeChange = ProcessInfo.processInfo.systemUptime
            panel.backgroundColor = marked ? .magenta : .black
            backdrop?.backgroundColor = marked ? .white : .darkGray
            backdrop?.display()
            panel.display()
            try await Task.sleep(for: .milliseconds(streamControl ? 200 : 50))
            inventory("beforePair-\(turn)")
            let displays: [[String: Any]], controls: [[String: Any]]
            if streamControl {
                displays = left.drain()
                controls = right.drain()
            } else {
                async let actual = observe(full, crop: crop)
                async let excluded = observe(without, crop: crop)
                let pair = try await (actual, excluded)
                displays = [pair.0.facts]
                controls = [pair.1.facts]
            }
            let low = ProcessInfo.processInfo.systemUptime, clock = mach_absolute_time()
            var base = mach_timebase_info_data_t()
            guard mach_timebase_info(&base) == KERN_SUCCESS, base.denom > 0 else { throw CocoaError(.coderInvalidValue) }
            let high = ProcessInfo.processInfo.systemUptime, scale = Double(base.numer) / Double(base.denom) / 1e9
            let origin = Double(clock) * scale
            emit(["event": "pair", "turn": turn, "marked": marked, "panel": original.windowID,
                  "beforeChange": beforeChange, "tickSeconds": scale, "offsetLow": low - origin, "offsetHigh": high - origin,
                  "expectedPixels": 960, "completeStatus": SCFrameStatus.complete.rawValue,
                  "displaySamples": displays, "exclusionSamples": controls])
            inventory("afterPair-\(turn)")
        }
        if let displayStream, let exclusionStream {
            do { try await displayStream.stopCapture() }
            catch { try? await exclusionStream.stopCapture(); throw error }
            try await exclusionStream.stopCapture()
            inventory("afterStreamsStopped")
        }
    }
}
