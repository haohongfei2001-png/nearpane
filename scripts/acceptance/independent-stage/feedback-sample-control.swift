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

private func observe(_ filter: SCContentFilter, crop: CGRect) async throws -> Sample {
    let config = SCStreamConfiguration()
    config.sourceRect = crop
    config.width = 60
    config.height = 16
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = false
    let began = ProcessInfo.processInfo.systemUptime
    let frame = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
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
        guard CommandLine.arguments.count == 1 else { exit(2) }
        inventory("beforePanel")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard NSScreen.screens.count == 1, let screen = NSScreen.main else { throw CocoaError(.coderValueNotFound) }
        let rect = CGRect(x: screen.frame.midX - 80, y: screen.frame.midY - 50, width: 160, height: 100)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        panel.isOpaque = true
        panel.level = .floating
        panel.orderFrontRegardless()
        defer { panel.close(); inventory("panelClosed") }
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
        for turn in 0..<8 {
            // Switch our own marker between two known states. The composition must show
            // this actual panel and the same-tick exclusion must omit its marker.
            let marked = turn % 2 == 1
            let beforeChange = ProcessInfo.processInfo.systemUptime
            panel.backgroundColor = marked ? .magenta : .black
            panel.display()
            try await Task.sleep(for: .milliseconds(50))
            inventory("beforePair-\(turn)")
            async let actual = observe(full, crop: crop)
            async let excluded = observe(without, crop: crop)
            let (displaySample, control) = try await (actual, excluded)
            let low = ProcessInfo.processInfo.systemUptime, clock = mach_absolute_time()
            var base = mach_timebase_info_data_t()
            guard mach_timebase_info(&base) == KERN_SUCCESS, base.denom > 0 else { throw CocoaError(.coderInvalidValue) }
            let high = ProcessInfo.processInfo.systemUptime, scale = Double(base.numer) / Double(base.denom) / 1e9
            let origin = Double(clock) * scale
            emit(["event": "pair", "turn": turn, "marked": marked, "panel": original.windowID,
                  "beforeChange": beforeChange, "tickSeconds": scale, "offsetLow": low - origin, "offsetHigh": high - origin,
                  "expectedPixels": 960, "completeStatus": SCFrameStatus.complete.rawValue,
                  "display": displaySample.facts, "withoutPanel": control.facts])
            inventory("afterPair-\(turn)")
        }
    }
}
