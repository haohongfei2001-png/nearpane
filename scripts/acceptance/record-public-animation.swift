// Read-only, bounded recording of ONE already observed native window. No input,
// activation, app launch, AX access, permission request, audio, or profile write.
// Build: xcrun swiftc -swift-version 6 -parse-as-library record-public-animation.swift -o record-public-animation
// Usage: record-public-animation /absolute/pin.json /absolute/NEW-output-directory
// Pin uses public-native-input.swift's target/window/expiry fields (CG screen points):
// {"schema":1,"expiresUptime":UPTIME_PLUS_60,
//  "target":{"pid":PID,"birthSeconds":SECONDS,"birthMicros":MICROS,
//    "bundleID":"ID","bundlePath":"/canonical/App.app","liveCDHash":"HASH"},
//  "window":{"number":WINDOW_ID,"bounds":[X,Y,WIDTH,HEIGHT]}}
// Wait for ready.json before the separately authorized interaction. Recording ends
// two seconds later. Exit 0 means OBSERVED_NOT_QUALIFIED, never animation PASS.
// Apple references: ScreenCaptureKit/capturing-screen-content-in-macos,
// SCStreamConfiguration/{minimumFrameInterval,queueDepth,scalesToFit}, SCStreamFrameInfo.
import AppKit
import CoreMedia
import CoreVideo
import CryptoKit
import Darwin
import ImageIO
@preconcurrency import ScreenCaptureKit
import Security
import UniformTypeIdentifiers

private struct Refusal: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

private func birth(_ pid: pid_t) throws -> (UInt64, UInt64) {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
          info.pbi_pid == UInt32(pid), info.pbi_uid == getuid() else { throw Refusal("processOwnerOrBirthUnavailable") }
    return (info.pbi_start_tvsec, info.pbi_start_tvusec)
}

private struct Target: Codable, Sendable {
    let pid: Int32
    let birthSeconds, birthMicros: UInt64
    let bundleID, bundlePath, liveCDHash: String

    func checkBirth() throws {
        guard try birth(pid) == (birthSeconds, birthMicros) else { throw Refusal("pinnedProcessBirthChanged") }
    }
    @MainActor func validate() throws {
        guard pid > 1, pid != getpid(), birthSeconds > 0, birthMicros < 1_000_000,
              !bundleID.isEmpty, bundleID.count <= 256,
              bundlePath.hasPrefix("/"), bundlePath.hasSuffix(".app"),
              [40, 64].contains(liveCDHash.count),
              liveCDHash.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw Refusal("invalidProcessPin") }
        try checkBirth()
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let bundle = app.bundleURL?.resolvingSymlinksInPath(), bundle.path == bundlePath,
              app.bundleIdentifier == bundleID,
              let executable = app.executableURL?.resolvingSymlinksInPath(),
              let disk = Bundle(url: bundle), disk.bundleIdentifier == bundleID,
              disk.executableURL?.resolvingSymlinksInPath().path == executable.path else { throw Refusal("pinnedProcessChanged") }
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
              URL(fileURLWithPath: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                .resolvingSymlinksInPath().path == executable.path else { throw Refusal("kernelExecutableMismatch") }
        var live: SecCode?, code: SecStaticCode?, signing: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary,
                  [], &live) == errSecSuccess, let live,
              SecCodeCheckValidity(live, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data,
              hash.map({ String(format: "%02x", $0) }).joined() == liveCDHash,
              !app.isTerminated else { throw Refusal("liveSignatureOrProcessChanged") }
        try checkBirth()
    }
}

private struct WindowPin: Codable, Sendable {
    let number: UInt32
    let bounds: [Double]
    func rect() throws -> CGRect {
        guard number > 0, bounds.count == 4, bounds.allSatisfy(\.isFinite), bounds[2] > 0, bounds[3] > 0 else {
            throw Refusal("invalidWindowPin")
        }
        return CGRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3])
    }
    func check(pid: pid_t) throws {
        let expected = try rect()
        // Retrieve only this window's row; never retain other windows or titles.
        guard let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
              rows.count == 1, let row = rows.first,
              (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              (row[kCGWindowIsOnscreen as String] as? Bool) == true,
              ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
              let raw = row[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: raw) == expected else { throw Refusal("pinnedWindowChangedOrHidden") }
    }
}

private struct Request: Codable, Sendable {
    let schema: Int
    let expiresUptime: Double
    let target: Target
    let window: WindowPin
    func checkExpiry() throws {
        let remaining = expiresUptime - ProcessInfo.processInfo.systemUptime
        guard schema == 1, remaining.isFinite, remaining > 0, remaining <= 120 else { throw Refusal("unsupportedOrExpiredPin") }
    }
    func checkLiveWindow() throws {
        try checkExpiry(); try target.checkBirth(); try window.check(pid: target.pid)
    }
}

private struct Clock: Sendable {
    let numerator, denominator: UInt32
    let ticks: UInt64
    let before, after: Double
    init() throws {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { throw Refusal("hostClockUnavailable") }
        numerator = timebase.numer; denominator = timebase.denom
        before = ProcessInfo.processInfo.systemUptime
        ticks = mach_absolute_time()
        after = ProcessInfo.processInfo.systemUptime
        guard after - before < 0.01 else { throw Refusal("hostClockCalibrationUncertain") }
    }
    func uptime(_ value: UInt64) -> Double {
        (before + after) / 2 + (Double(value) - Double(ticks)) * Double(numerator) / Double(denominator) / 1e9
    }
}

private struct Frame: Sendable {
    let pixels: Data
    let originalBytesPerRow: Int
    let ptsValue, ptsEpoch: Int64
    let ptsTimescale: Int32
    let ptsFlags: UInt32
    let displayTicks: UInt64
    let receivedUptime: Double
    let contentRect: [Double]
    let contentScale, scaleFactor: Double
}

// The serial sample queue copies visible BGRA rows synchronously, then immediately
// releases the CVPixelBuffer. It never encodes, hashes, dispatches a sample to an
// actor, or retains an IOSurface. All shared mutable state is protected by lock;
// the delegate error callback is not assumed to use the sample queue.
private final class Frames: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "nearpane.acceptance.public-animation", qos: .userInitiated)
    let request: Request
    let width, height: Int
    let scale: Double
    private let lock = NSLock()
    private var frames: [Frame] = []
    private var statuses: [String: Int] = [:]
    private var failure: String?
    private var sealed = false
    private var stopping = false
    private var byteCount = 0
    init(_ request: Request, width: Int, height: Int, scale: Double) {
        self.request = request; self.width = width; self.height = height; self.scale = scale
    }
    func state() -> (count: Int, failure: String?) { lock.withLock { (frames.count, failure) } }
    func beginStopping() { lock.withLock { stopping = true } }
    func finish() -> ([Frame], [String: Int], String?) {
        lock.withLock { sealed = true; return (frames, statuses, failure) }
    }
    private func refuse(_ reason: String) { lock.withLock { if failure == nil { failure = reason }; sealed = true } }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { refuse("screenStreamStoppedWithError") }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !lock.withLock({ sealed }) else { return }
        do {
            let received = ProcessInfo.processInfo.systemUptime
            guard sample.isValid,
                  let metadata = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]])?.first,
                  let rawStatus = (metadata[.status] as? NSNumber)?.intValue,
                  let status = SCFrameStatus(rawValue: rawStatus) else { throw Refusal("missingFrameStatus") }
            lock.withLock { statuses[String(rawStatus), default: 0] += 1 }
            if status == .idle || status == .started { return }
            if status == .stopped, lock.withLock({ stopping }) { return }
            guard status == .complete, CMSampleBufferDataIsReady(sample) else { throw Refusal("incompleteOrInterruptedFrame") }
            try request.checkLiveWindow()
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            guard pts.isNumeric, pts.timescale > 0,
                  let display = (metadata[.displayTime] as? NSNumber)?.uint64Value, display > 0,
                  let content = metadata[.contentRect] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: content),
                  let contentScale = (metadata[.contentScale] as? NSNumber)?.doubleValue,
                  let factor = (metadata[.scaleFactor] as? NSNumber)?.doubleValue,
                  contentScale.isFinite, factor.isFinite,
                  abs(contentScale - 1) < 0.001, abs(factor - scale) < 0.001 else { throw Refusal("missingOrScaledFrameMetadata") }
            guard let buffer = sample.imageBuffer, !CVPixelBufferIsPlanar(buffer),
                  CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height,
                  CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { throw Refusal("nonNativeOrUnreadableFrame") }
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let sourceStride = CVPixelBufferGetBytesPerRow(buffer), rowBytes = width * 4, bytes = rowBytes * height
            guard sourceStride >= rowBytes, let source = CVPixelBufferGetBaseAddress(buffer) else { throw Refusal("emptyFramePixels") }
            guard lock.withLock({ frames.count < 192 && byteCount + bytes <= 512 * 1024 * 1024 }) else {
                throw Refusal("nativeFrameMemoryLimitExceeded")
            }
            var pixels = Data(count: bytes)
            pixels.withUnsafeMutableBytes { target in
                for row in 0..<height {
                    memcpy(target.baseAddress!.advanced(by: row * rowBytes), source.advanced(by: row * sourceStride), rowBytes)
                }
            }
            try request.checkLiveWindow()
            let frame = Frame(pixels: pixels, originalBytesPerRow: sourceStride,
                ptsValue: pts.value, ptsEpoch: pts.epoch, ptsTimescale: pts.timescale, ptsFlags: pts.flags.rawValue,
                displayTicks: display, receivedUptime: received,
                contentRect: [rect.minX, rect.minY, rect.width, rect.height], contentScale: contentScale, scaleFactor: factor)
            lock.withLock {
                guard !sealed else { return }
                frames.append(frame); byteCount += bytes
            }
        } catch { refuse((error as? Refusal)?.reason ?? "frameReadFailed") }
    }
}

@main @MainActor private struct RecordPublicAnimation {
    static let help = """
    Usage: record-public-animation /absolute/pin.json /absolute/NEW-output-directory
    Pin fields: schema=1, expiresUptime, target{pid,birthSeconds,birthMicros,bundleID,bundlePath,liveCDHash},
                window{number,bounds:[x,y,width,height]} (same fields as public-native-input).
    Observe identities first. This tool requests no permissions and emits no input.
    Wait for NEW-output-directory/ready.json, then perform the separately authorized interaction.
    Capture: one pinned window, native BGRA/sRGB, up to 60 Hz, two seconds after ready;
             at most 192 complete frames / 512 MiB raw pixels; no audio or cursor.
    PNG encoding and hashes happen only after capture stops. Idle frames are never fabricated.
    manifest.json records OBSERVED_NOT_QUALIFIED; exit 0 is not an animation PASS.
    """
    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func writeJSON(_ object: [String: Any], to url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw Refusal("evidenceFileAlreadyExists") }
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
    }
    static func console() throws {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else { throw Refusal("consoleUnavailableOrLocked") }
    }
    @available(macOS 14.0, *)
    static func record(_ request: Request, inputSHA: String, output: URL) async throws {
        try request.checkExpiry(); try request.target.validate(); try request.window.check(pid: request.target.pid); try console()
        guard CGPreflightScreenCaptureAccess() else { throw Refusal("screenCapturePermissionNotGranted") }
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: {
            $0.windowID == request.window.number && $0.owningApplication?.processID == request.target.pid
        }), window.isOnScreen, window.frame == (try request.window.rect()) else { throw Refusal("shareableWindowDoesNotMatchPin") }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let rect = filter.contentRect, scale = Double(filter.pointPixelScale)
        let pixelWidth = Double(rect.width) * scale, pixelHeight = Double(rect.height) * scale
        guard scale.isFinite, scale > 0, pixelWidth.isFinite, pixelHeight.isFinite,
              pixelWidth >= 1, pixelHeight >= 1, pixelWidth <= 16384, pixelHeight <= 16384,
              abs(pixelWidth - pixelWidth.rounded()) < 0.01, abs(pixelHeight - pixelHeight.rounded()) < 0.01 else {
            throw Refusal("nativePixelDimensionsUnavailable")
        }
        let width = Int(pixelWidth.rounded()), height = Int(pixelHeight.rounded())
        let configuration = SCStreamConfiguration()
        configuration.width = width; configuration.height = height
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 3; configuration.scalesToFit = false
        configuration.ignoreShadowsSingleWindow = true; configuration.showsCursor = false
        configuration.capturesAudio = false
        if #available(macOS 15.0, *) { configuration.captureMicrophone = false }
        let clock = try Clock(), receiver = Frames(request, width: width, height: height, scale: scale)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: receiver)
        try stream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: receiver.queue)
        try request.target.validate(); try request.checkLiveWindow()
        let started = ProcessInfo.processInfo.systemUptime
        var ready = 0.0, stopped = 0.0
        do {
            try await stream.startCapture()
            while receiver.state().count == 0 {
                if let error = receiver.state().failure { throw Refusal(error) }
                guard ProcessInfo.processInfo.systemUptime - started < 5 else { throw Refusal("completeFrameWarmupTimedOut") }
                try request.checkLiveWindow(); try console()
                try await Task.sleep(for: .milliseconds(10))
            }
            try request.checkLiveWindow()
            if let error = receiver.state().failure { throw Refusal(error) }
            ready = ProcessInfo.processInfo.systemUptime
            guard request.expiresUptime > ready + 2.5 else { throw Refusal("pinExpiresBeforeRecordingEnds") }
            try writeJSON(["schema": 1, "status": "READY", "readyUptime": ready, "recordUntilUptime": ready + 2,
                "warmupCompleteFrames": receiver.state().count, "pid": request.target.pid, "windowID": request.window.number,
                "nativePixels": [width, height], "inputPinSHA256": inputSHA,
                "interaction": "External operator only; this process emits no events"], to: output.appendingPathComponent("ready.json"))
            while ProcessInfo.processInfo.systemUptime < ready + 2 {
                if let error = receiver.state().failure { throw Refusal(error) }
                try request.checkLiveWindow(); try console()
                try await Task.sleep(for: .milliseconds(20))
            }
            receiver.beginStopping()
            try await stream.stopCapture()
            receiver.queue.sync {}
            stopped = ProcessInfo.processInfo.systemUptime
        } catch {
            _ = receiver.finish()
            try? await stream.stopCapture()
            receiver.queue.sync {}
            throw error
        }
        let (frames, statuses, failure) = receiver.finish()
        if let failure { throw Refusal(failure) }
        try request.target.validate(); try request.checkLiveWindow(); try console()
        guard !frames.isEmpty, let colors = CGColorSpace(name: CGColorSpace.sRGB) else { throw Refusal("noCompleteNativeFrames") }
        var pictures: [[String: Any]] = []
        for (index, frame) in frames.enumerated() {
            let name = String(format: "frame-%04d.png", index), destination = output.appendingPathComponent(String(format: "frame-%04d.png", index))
            guard let provider = CGDataProvider(data: frame.pixels as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: width * 4, space: colors,
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                  let encoder = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw Refusal("nativePNGEncoderUnavailable")
            }
            CGImageDestinationAddImage(encoder, image, nil)
            guard CGImageDestinationFinalize(encoder) else { throw Refusal("nativePNGEncodingFailed") }
            let displayUptime = clock.uptime(frame.displayTicks)
            pictures.append(["file": name, "sha256": hash(try Data(contentsOf: destination)), "rawPackedBGRASHA256": hash(frame.pixels),
                "width": width, "height": height, "bytesPerRow": width * 4, "sourceBytesPerRow": frame.originalBytesPerRow,
                "pts": ["value": frame.ptsValue, "timescale": frame.ptsTimescale, "epoch": frame.ptsEpoch, "flags": frame.ptsFlags],
                "displayTimeMachTicks": frame.displayTicks, "displayUptime": displayUptime,
                "receivedUptime": frame.receivedUptime, "displayRelativeToReadyMS": (displayUptime - ready) * 1000,
                "contentRect": frame.contentRect, "contentScale": frame.contentScale, "scaleFactor": frame.scaleFactor])
        }
        try writeJSON(["schema": 1, "status": "OBSERVED_NOT_QUALIFIED", "inputPinSHA256": inputSHA,
            "scope": "One pinned native window; all received complete samples; no resized, synthesized, repeated idle, or interpolated frames",
            "assessment": "Inspect actual first/intermediate/last pixels and pair with external input/business receipts; hashes and counts do not qualify animation",
            "requestedFPS": 60, "recordingSecondsAfterReady": 2, "pixelFormat": "BGRA8 premultiplied sRGB",
            "filterContentRectPoints": [rect.minX, rect.minY, rect.width, rect.height], "pointPixelScale": scale,
            "startedUptime": started, "readyUptime": ready, "stoppedUptime": stopped,
            "clock": ["machNumerator": clock.numerator, "machDenominator": clock.denominator,
                "calibrationMachTicks": clock.ticks, "calibrationUptimeBefore": clock.before, "calibrationUptimeAfter": clock.after],
            "frameStatusesByRawValue": statuses, "completeFrameCount": frames.count,
            "frames": pictures], to: output.appendingPathComponent("manifest.json"))
    }
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] { print(help); return }
        var output: URL?
        do {
            guard args.count == 2, args.allSatisfy({ $0.hasPrefix("/") }) else { throw Refusal("argumentsUseHelp") }
            let input = try Data(contentsOf: URL(fileURLWithPath: args[0]))
            guard input.count <= 65_536 else { throw Refusal("pinTooLarge") }
            let request = try JSONDecoder().decode(Request.self, from: input)
            try request.checkExpiry(); try request.target.validate(); _ = try request.window.rect()
            let requestedOutput = URL(fileURLWithPath: args[1]).standardizedFileURL
            let parent = requestedOutput.deletingLastPathComponent().resolvingSymlinksInPath()
            let directory = parent.appendingPathComponent(requestedOutput.lastPathComponent, isDirectory: true)
            guard !directory.pathComponents.contains(where: { $0.hasSuffix(".app") }) else {
                throw Refusal("outputMustBeOutsideTargetApp")
            }
            _ = umask(0o077)
            guard mkdir(directory.path, 0o700) == 0 else { throw Refusal("outputMustBeNewDirectoryWithExistingParent") }
            output = directory
            try input.write(to: directory.appendingPathComponent("pin.json"), options: .withoutOverwriting)
            if #available(macOS 14.0, *) { try await record(request, inputSHA: hash(input), output: directory) }
            else { throw Refusal("macOS14Required") }
            print("{\"status\":\"OBSERVED_NOT_QUALIFIED\",\"manifest\":\"manifest.json\"}")
        } catch {
            let reason = (error as? Refusal)?.reason ?? "\((error as NSError).domain):\((error as NSError).code)"
            if let output {
                try? writeJSON(["schema": 1, "status": "INCOMPLETE", "reason": reason,
                    "uptime": ProcessInfo.processInfo.systemUptime,
                    "assessment": "No animation qualification; any partial files are incomplete evidence"], to: output.appendingPathComponent("failure.json"))
            }
            FileHandle.standardError.write(Data("Animation recording incomplete: \(reason)\n".utf8))
            exit(2)
        }
    }
}
