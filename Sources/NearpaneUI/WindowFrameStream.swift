import AppKit
import CoreMedia
@preconcurrency import ScreenCaptureKit
import VideoToolbox
import os

/// One queue for one immutable window filter. At most one pending frame crosses to the gallery.
@MainActor final class WindowFrameStream {
    static let limit = 8
    static let longestEdge: CGFloat = 420

    struct Frame: @unchecked Sendable {
        // The consumer can await membership or UI work for many refreshes. Carry
        // only our own thumbnail storage across that boundary. Neither the pending
        // update, the comparison baseline nor an image provider pins an SC surface.
        fileprivate let pixels: CVPixelBuffer?
        let received: TimeInterval
        let epoch: UInt64
        let sequence: UInt64
        let overlappedPublication: Bool

        init(sample: CMSampleBuffer, received: TimeInterval, epoch: UInt64, sequence: UInt64,
             overlappedPublication: Bool = false) {
            self.received = received
            self.epoch = epoch
            self.sequence = sequence
            self.overlappedPublication = overlappedPublication
            pixels = sample.isValid ? sample.imageBuffer.flatMap { Self.detachedPixels($0) } : nil
        }

        private static func detachedPixels(_ source: CVPixelBuffer) -> CVPixelBuffer? {
            let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
            let format = CVPixelBufferGetPixelFormatType(source)
            guard width > 0, height > 0, width <= Int.max / 4, !CVPixelBufferIsPlanar(source),
                  format == kCVPixelFormatType_32BGRA || format == kCVPixelFormatType_32ARGB else { return nil }
            var storage: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, width, height, format, nil, &storage) == kCVReturnSuccess,
                  let copy = storage else { return nil }
            let bytes = width * 4, srcStride = CVPixelBufferGetBytesPerRow(source)
            let dstStride = CVPixelBufferGetBytesPerRow(copy)
            guard srcStride >= bytes, dstStride >= bytes,
                  CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
            guard CVPixelBufferLockBaseAddress(copy, []) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(copy, []) }
            guard let src = CVPixelBufferGetBaseAddress(source),
                  let dst = CVPixelBufferGetBaseAddress(copy) else { return nil }
            for row in 0..<height {
                memcpy(dst.advanced(by: row * dstStride), src.advanced(by: row * srcStride), bytes)
            }
            CVBufferPropagateAttachments(source, copy)
            return copy
        }

        func image(reusing previous: CGImage? = nil) -> CGImage? {
            if let previous, repeats(previous) { return previous }
            guard let buffer = pixels else { return nil }
            var image: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr else { return nil }
            return image
        }

        /// Compare a resumed or overlapping buffer with its already-decoded card.
        /// Padding is allocator-specific. Compare every visible BGRA byte, including alpha.
        func repeats(_ image: CGImage) -> Bool {
            guard let buffer = pixels,
                  CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
                  image.width == CVPixelBufferGetWidth(buffer), image.height == CVPixelBufferGetHeight(buffer),
                  image.bitsPerComponent == 8, image.bitsPerPixel == 32,
                  image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little,
                  image.alphaInfo == .premultipliedFirst, image.colorSpace?.name == CGColorSpace.sRGB,
                  let data = image.dataProvider?.data, let prior = CFDataGetBytePtr(data) else { return false }
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer), visibleBytes = image.width * 4
            guard visibleBytes <= rowBytes, visibleBytes <= image.bytesPerRow,
                  CFDataGetLength(data) >= (image.height - 1) * image.bytesPerRow + visibleBytes,
                  CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
            for y in 0..<image.height {
                if memcmp(base.advanced(by: y * rowBytes), prior.advanced(by: y * image.bytesPerRow), visibleBytes) != 0 { return false }
            }
            return true
        }
    }

    enum Update: Sendable {
        case frame(Frame)
        case idle(epoch: UInt64, received: TimeInterval)
        case unavailable
    }
    struct OutputAudit: Sendable {
        let audit: PreviewPipelineAudit, key: DesktopWindowKey
        func note(_ reason: PreviewPipelineAudit.Reason, epoch: UInt64, uptime: TimeInterval?) {
            audit.record(key, .stream, reason, epoch: epoch, uptime: uptime)
        }
    }
    final class Output: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
        let events: AsyncStream<Update>.Continuation
        let sampleQueue = DispatchQueue(label: "com.holdsnow.nearpane.window-preview", qos: .userInitiated)
        private var receivedSample = false
        func drainedWithoutSamples() async -> Bool {
            await withCheckedContinuation { reply in
                sampleQueue.async { reply.resume(returning: !self.receivedSample) }
            }
        }
        // Accessed only by this stream's serial sample queue.
        private var lastSignal = -Double.infinity
        private struct Delivery {
            var epoch: UInt64 = 0
            var issued: UInt64 = 0
            var published: UInt64?
            var publishedFrame: Frame?
            var firstFrameReceived: TimeInterval?
            #if DEBUG
            var latestFrameReceived: TimeInterval?
            var latestIdleReceived: TimeInterval?
            var latestSampleReceived: TimeInterval?
            var latestSampleStatus: Int?
            var latestIdleYielded: TimeInterval?
            var lastUnavailableReason: String?
            #endif
        }
        private let delivery = OSAllocatedUnfairLock(initialState: Delivery())
        private struct Terminal {
            var stopped = false
            var notify: (@Sendable () -> Void)?
        }
        private let terminal = OSAllocatedUnfairLock(initialState: Terminal())
        var epoch: UInt64 { delivery.withLock { $0.epoch } }
        var stopped: Bool { terminal.withLock { $0.stopped } }
        /// Native delivery can precede the main actor's start completion and
        /// publication. A timely buffer satisfies this epoch's first-frame
        /// deadline even while that actor is busy. Invalid output resets it.
        func receivedFirstFrame(by deadline: TimeInterval) -> Bool {
            delivery.withLock { $0.firstFrameReceived.map { $0 <= deadline } ?? false }
        }
        #if DEBUG
        var desktopVisualState: [String: Any] {
            let state = delivery.withLock {
                (epoch: $0.epoch, issued: $0.issued, published: $0.published,
                 first: $0.firstFrameReceived, latest: $0.latestFrameReceived, unavailable: $0.lastUnavailableReason,
                 sample: $0.latestSampleReceived, status: $0.latestSampleStatus,
                 idle: $0.latestIdleReceived, yieldedIdle: $0.latestIdleYielded)
            }
            return ["epoch": state.epoch, "issued": state.issued,
                "published": state.published.map { $0 as Any } ?? NSNull(),
                "firstFrameReceivedUptime": state.first.map { $0 as Any } ?? NSNull(),
                "latestFrameReceivedUptime": state.latest.map { $0 as Any } ?? NSNull(),
                "latestSampleReceivedUptime": state.sample.map { $0 as Any } ?? NSNull(),
                "latestSampleStatus": state.status.map { $0 as Any } ?? NSNull(),
                "latestIdleReceivedUptime": state.idle.map { $0 as Any } ?? NSNull(),
                "latestIdleYieldedUptime": state.yieldedIdle.map { $0 as Any } ?? NSNull(),
                "lastUnavailableReason": state.unavailable as Any? ?? NSNull()]
        }
        #endif

        func onTerminal(_ notify: @escaping @Sendable () -> Void) {
            let alreadyStopped = terminal.withLock { state in
                if state.stopped { return true }
                state.notify = notify
                return false
            }
            if alreadyStopped { notify() }
        }

        private func markStopped() {
            let notify = terminal.withLock { state in
                state.stopped = true
                let notify = state.notify
                state.notify = nil
                return notify
            }
            notify?()
        }
        func published(_ frame: Frame) {
            delivery.withLock {
                if $0.epoch == frame.epoch {
                    $0.published = frame.sequence
                    $0.publishedFrame = frame.sequence == $0.issued ? frame : nil
                }
            }
        }

        /// A static card needs no new buffer. An empty damage list is only a
        /// hint. Verify the visible bytes against the detached published copy.
        private func repeatsPublishedPixels(_ sample: CMSampleBuffer) -> Bool {
            let prior = delivery.withLock { state in
                state.published == state.issued ? state.publishedFrame : nil
            }
            guard let prior, sample.isValid,
                  let current = sample.imageBuffer, let original = prior.pixels,
                  CVPixelBufferGetPixelFormatType(current) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferGetPixelFormatType(original) == kCVPixelFormatType_32BGRA,
                  !CVPixelBufferIsPlanar(current), !CVPixelBufferIsPlanar(original),
                  CVPixelBufferGetWidth(current) == width, CVPixelBufferGetHeight(current) == height,
                  CVPixelBufferGetWidth(original) == width, CVPixelBufferGetHeight(original) == height,
                  width > 0, height > 0, width <= Int.max / 4 else { return false }
            let visibleBytes = width * 4
            let currentStride = CVPixelBufferGetBytesPerRow(current)
            let originalStride = CVPixelBufferGetBytesPerRow(original)
            guard visibleBytes <= currentStride, visibleBytes <= originalStride,
                  CVPixelBufferLockBaseAddress(current, .readOnly) == kCVReturnSuccess else { return false }
            defer { CVPixelBufferUnlockBaseAddress(current, .readOnly) }
            if current === original { return true }
            guard CVPixelBufferLockBaseAddress(original, .readOnly) == kCVReturnSuccess else { return false }
            defer { CVPixelBufferUnlockBaseAddress(original, .readOnly) }
            guard let currentBytes = CVPixelBufferGetBaseAddress(current),
                  let originalBytes = CVPixelBufferGetBaseAddress(original) else { return false }
            for row in 0..<height {
                if memcmp(currentBytes.advanced(by: row * currentStride),
                          originalBytes.advanced(by: row * originalStride), visibleBytes) != 0 { return false }
            }
            return true
        }
        private let diagnostic: OutputAudit?
        private func unavailable(_ reason: PreviewPipelineAudit.Reason, now: TimeInterval? = nil) {
            let epoch = delivery.withLock {
                $0 = Delivery(epoch: $0.epoch &+ 1)
                #if DEBUG
                $0.lastUnavailableReason = reason.rawValue
                #endif
                return $0.epoch
            }
            diagnostic?.note(reason, epoch: epoch, uptime: now)
            events.yield(.unavailable)
        }
        let width: Int, height: Int
        init(_ events: AsyncStream<Update>.Continuation, width: Int, height: Int, diagnostic: OutputAudit? = nil) {
            self.events = events; self.width = width; self.height = height; self.diagnostic = diagnostic
        }
        func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen else { return }
            receivedSample = true
            guard sample.isValid, let rows = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]], let value = rows.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: value) else { unavailable(.invalidMetadata); return }
            receive(sample, status: status, now: ProcessInfo.processInfo.systemUptime)
        }
        func receive(_ sample: CMSampleBuffer, status: SCFrameStatus, now: TimeInterval, hasDamage _: Bool? = nil) {
            #if DEBUG
            delivery.withLock {
                $0.latestSampleReceived = now
                $0.latestSampleStatus = status.rawValue
            }
            #endif
            switch status {
            case .complete, .started:
                guard sample.isValid, let pixel = sample.imageBuffer, CVPixelBufferGetWidth(pixel) == width,
                      CVPixelBufferGetHeight(pixel) == height else { unavailable(.invalidBuffer, now: now); return }
                if status == .complete, repeatsPublishedPixels(sample) {
                    idle(now)
                    return
                }
                let (epoch, sequence, overlapped) = delivery.withLock {
                    let pending = $0.issued > 0 && $0.issued != $0.published
                    $0.issued &+= 1
                    if $0.firstFrameReceived == nil { $0.firstFrameReceived = now }
                    #if DEBUG
                    $0.latestFrameReceived = now
                    #endif
                    // A changed frame makes the old comparison baseline ineligible.
                    $0.publishedFrame = nil
                    return ($0.epoch, $0.issued, pending)
                }
                let frame = Frame(sample: sample, received: now, epoch: epoch, sequence: sequence,
                                  overlappedPublication: overlapped)
                guard frame.pixels != nil else { unavailable(.invalidBuffer, now: now); return }
                diagnostic?.note(status == .started ? .started : .complete, epoch: frame.epoch, uptime: now)
                lastSignal = now
                events.yield(.frame(frame))
            case .idle:
                idle(now)
            case .stopped:
                markStopped()
                unavailable(.stopped, now: now)
                events.finish()
            case .blank: unavailable(.blank, now: now)
            case .suspended: unavailable(.suspended, now: now)
            @unknown default: unavailable(.unknownStatus, now: now)
            }
        }
        private func idle(_ now: TimeInterval) {
            // The channel holds only one update. A heartbeat must never displace the
            // final changed frame of a window that has just stopped drawing.
            let state = delivery.withLock {
                #if DEBUG
                $0.latestIdleReceived = now
                #endif
                return $0
            }
            diagnostic?.note(.idle, epoch: state.epoch, uptime: now)
            guard now - lastSignal >= 3, state.issued == 0 || state.published == state.issued else { return }
            lastSignal = now
            #if DEBUG
            delivery.withLock { $0.latestIdleYielded = now }
            #endif
            events.yield(.idle(epoch: state.epoch, received: now))
        }
        func stream(_ stream: SCStream, didStopWithError error: any Error) {
            markStopped()
            unavailable(.streamError)
            events.finish()
        }
    }

    let updates: AsyncStream<Update>
    let logicalSize: CGSize
    let enrollment: DesktopPreviewOwner.Enrollment?
    private let output: Output
    private let lifetime: Lifetime
    private let nativeStream: SCStream
    private final class StartReadback { var error: NSError? }
    #if DEBUG
    private(set) static var lastUnconfirmedStop: [String: Any]?
    private(set) static var lastRejectedStartReadback: [String: Any]?
    #endif

    static func confirmRejectedStart(start: NSError?, stop: NSError, capturing: () -> Bool,
        emptyQueue: () async -> Bool, detach: () throws -> Void) async -> Bool {
        guard start?.domain == "CoreGraphicsErrorDomain", start?.code == Int(CGError.invalidContext.rawValue),
              stop.domain == SCStreamErrorDomain, stop.code == SCStreamError.Code.attemptToStopStreamState.rawValue,
              !capturing(), await emptyQueue() else { return false }
        do { try detach() } catch { return false }
        return await emptyQueue() && !capturing()
    }

    /// The original native start is never abandoned when its consumer is
    /// cancelled. Stop joins that exact call before invoking native teardown,
    /// so a late start cannot reappear behind a successful drain.
    @MainActor final class Lifetime {
        private let nativeStart: () async throws -> Void
        private let nativeStop: (Bool) async -> Bool
        private let finishOutput: () -> Void
        private var startTask: Task<Void, Error>?
        private var stopTask: Task<Bool, Never>?

        init(start: @escaping () async throws -> Void, stop: @escaping (Bool) async -> Bool,
             finishOutput: @escaping () -> Void) {
            nativeStart = start; nativeStop = stop; self.finishOutput = finishOutput
        }

        func start() async throws {
            guard startTask == nil, stopTask == nil else { throw CancellationError() }
            let work = Task { try await nativeStart() }
            startTask = work
            try await work.value
        }

        func stop() async -> Bool {
            if let stopTask { return await stopTask.value }
            finishOutput()
            let started = startTask
            let work = Task {
                if let started { _ = await started.result }
                return await nativeStop(started != nil)
            }
            stopTask = work
            return await work.value
        }
    }

    var epoch: UInt64 { output.epoch }
    func published(_ frame: Frame) { output.published(frame) }
    func receivedFirstFrame(by deadline: TimeInterval) -> Bool { output.receivedFirstFrame(by: deadline) }
    #if DEBUG
    var desktopVisualState: [String: Any] { output.desktopVisualState }
    #endif

    static func rate(on display: String) -> Int32 {
        let screen = NSScreen.screens.first {
            guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
            return (CFUUIDCreateString(nil, uuid) as String).caseInsensitiveCompare(display) == .orderedSame
        }
        let refresh = screen?.maximumFramesPerSecond ?? 0
        return Int32(refresh > 0 ? min(60, refresh) : 30)
    }

    nonisolated static func sRGBConfiguration() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        // Keep the captured BGRA bytes in the same color space VideoToolbox uses for untagged RGB.
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        return config
    }

    /// Shareable-content objects are immutable snapshots. Construction transfers
    /// them to one worker; the resulting SCStream has not started and is transferred
    /// back only after its configuration and serial output queue are installed.
    private struct Preparation: @unchecked Sendable {
        let window: SCWindow, target: DesktopWindowTarget
        let rate: Int32, longestEdge: CGFloat, audit: PreviewPipelineAudit?

        struct Result: @unchecked Sendable {
            let stream: SCStream, output: Output, updates: AsyncStream<Update>, size: CGSize
            let enrollment: DesktopPreviewOwner.Enrollment?
        }
        struct Outcome: @unchecked Sendable {
            let result: Result?
            let failure: String?
        }

        func build() -> Outcome {
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let size = filter.contentRect.size
            guard window.windowID == target.key.number, window.windowLayer == 0,
                  window.owningApplication?.processID == target.key.pid, target.acceptsContentSize(size),
                  window.frame.width > 0, window.frame.height > 0 else {
                return .init(result: nil, failure: "windowIdentityOrContentSizeRejected")
            }
            let scale = min(1, longestEdge / max(size.width, size.height))
            let config = WindowFrameStream.sRGBConfiguration()
            config.width = max(1, Int((size.width * scale).rounded()))
            config.height = max(1, Int((size.height * scale).rounded()))
            config.minimumFrameInterval = CMTime(value: 1, timescale: rate)
            config.queueDepth = 3
            config.showsCursor = false
            config.capturesAudio = false
            config.ignoreShadowsSingleWindow = true
            config.ignoreGlobalClipSingleWindow = true
            config.preservesAspectRatio = true
            if #available(macOS 14.2, *) { config.includeChildWindows = false }
            let (events, continuation) = AsyncStream<Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let output = Output(continuation, width: config.width, height: config.height,
                                diagnostic: audit.map { OutputAudit(audit: $0, key: target.key) })
            // Even with capturesAudio=false, this constructor initializes CoreAudio
            // clocks on a cold host. It must not delay delivery of a sidebar click.
            let stream = SCStream(filter: filter, configuration: config, delegate: output)
            do {
                try stream.addStreamOutput(output, type: .screen,
                    sampleHandlerQueue: output.sampleQueue)
            } catch {
                continuation.finish()
                let failure = error as NSError
                return .init(result: nil, failure: "addStreamOutput:\(failure.domain):\(failure.code)")
            }
            let enrollment = DesktopPreviewOwner.Enrollment(target.key)
            return .init(result: Result(stream: stream, output: output, updates: events, size: size,
                                        enrollment: enrollment), failure: nil)
        }
    }

    static func prepareOffActor<Value: Sendable>(_ build: @escaping @Sendable () -> Value) async -> Value {
        await Task.detached(priority: .utility, operation: build).value
    }

    init?(window: SCWindow, target: DesktopWindowTarget, audit: PreviewPipelineAudit? = nil,
          onPreparationFailure: (@MainActor (String) -> Void)? = nil) async {
        let began = ProcessInfo.processInfo.systemUptime
        var constructed = false
        IndependentStageTrace.record("preview-stream-construction-began", [
            "pid": target.key.pid, "window": target.key.number,
            "dispatching": NativeSidebarNavigation.shared.isDispatching])
        defer {
            IndependentStageTrace.record("preview-stream-construction-ended", [
                "pid": target.key.pid, "window": target.key.number, "constructed": constructed,
                "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1_000,
                "dispatching": NativeSidebarNavigation.shared.isDispatching])
        }
        // NSScreen belongs to AppKit. Resolve only its refresh rate here; all cold
        // framework construction happens away from the input/UI actor.
        let request = Preparation(window: window, target: target, rate: Self.rate(on: target.display),
                                  longestEdge: Self.longestEdge, audit: audit)
        let outcome = await Self.prepareOffActor({ request.build() })
        guard let ready = outcome.result else {
            onPreparationFailure?(outcome.failure ?? "preparationFailed")
            return nil
        }
        logicalSize = ready.size
        enrollment = ready.enrollment
        updates = ready.updates
        output = ready.output
        nativeStream = ready.stream
        constructed = true
        let startReadback = StartReadback()
        lifetime = Lifetime(start: { [stream = ready.stream] in
            let began = ProcessInfo.processInfo.systemUptime
            var started = false
            IndependentStageTrace.record("preview-stream-start-began", [
                "pid": target.key.pid, "window": target.key.number,
                "dispatching": NativeSidebarNavigation.shared.isDispatching])
            defer {
                IndependentStageTrace.record("preview-stream-start-ended", [
                    "pid": target.key.pid, "window": target.key.number, "started": started,
                    "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1_000,
                    "dispatching": NativeSidebarNavigation.shared.isDispatching])
            }
            do { try await stream.startCapture(); started = true }
            catch {
                startReadback.error = error as NSError
                #if DEBUG
                let failure = error as NSError
                IndependentStageTrace.record("preview-stream-start-failed", [
                    "pid": target.key.pid, "window": target.key.number,
                    "domain": failure.domain, "code": failure.code,
                    "targetWidth": target.frame.width, "targetHeight": target.frame.height])
                #endif
                throw error
            }
        },
            stop: { [stream = ready.stream, output = ready.output] attempted in
                let began = ProcessInfo.processInfo.systemUptime
                var stopped = !attempted
                IndependentStageTrace.record("preview-stream-stop-began", [
                    "pid": target.key.pid, "window": target.key.number, "startAttempted": attempted,
                    "dispatching": NativeSidebarNavigation.shared.isDispatching])
                defer {
                    IndependentStageTrace.record("preview-stream-stop-ended", [
                        "pid": target.key.pid, "window": target.key.number, "stopped": stopped,
                        "durationMS": (ProcessInfo.processInfo.systemUptime - began) * 1_000,
                        "dispatching": NativeSidebarNavigation.shared.isDispatching])
                }
                if attempted {
                    do { try await stream.stopCapture(); stopped = true }
                    catch {
                        stopped = output.stopped
                        // The original asynchronous start already returned a concrete failure.
                        // On systems with native capturing state, read twice across detaching
                        // this exact output and draining its original serial delivery queue.
                        #if compiler(>=6.4)
                        if !stopped, #available(macOS 27, *), await Self.confirmRejectedStart(
                            start: startReadback.error, stop: error as NSError, capturing: { stream.isCapturing },
                            emptyQueue: output.drainedWithoutSamples,
                            detach: { try stream.removeStreamOutput(output, type: .screen) }) {
                            #if DEBUG
                            if ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] != nil {
                                Self.lastRejectedStartReadback = ["sourcePID": target.key.pid, "sourceWindow": target.key.number,
                                    "originalOutputDetached": true, "inactiveReads": 2, "emptyQueueDrains": 2]
                            }
                            #endif
                            stopped = true
                            return true
                        }
                        #endif
                        if !stopped {
                            let failure = error as NSError
                            IndependentStageTrace.record("preview-capture-stop-pending", [
                                "reason": "\(failure.domain)/\(failure.code)",
                                "step": startReadback.error.map { "start=\($0.domain)/\($0.code)" } ?? "started",
                                "pid": target.key.pid, "window": target.key.number])
                        }
                        #if DEBUG
                        if !stopped && ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] != nil {
                            let failure = error as NSError
                            Self.lastUnconfirmedStop = ["domain": failure.domain, "code": failure.code,
                                "sourceWindow": target.key.number, "sourcePID": target.key.pid,
                                "startErrorDomain": startReadback.error?.domain as Any? ?? NSNull(),
                                "startErrorCode": startReadback.error?.code as Any? ?? NSNull()]
                        }
                        #endif
                    }
                }
                if stopped { try? stream.removeStreamOutput(output, type: .screen) }
                return stopped
            }, finishOutput: { [output = ready.output] in output.events.finish() })
    }

    func start() async throws {
        try await lifetime.start()
    }
    func finishOutput() { output.events.finish() }

    /// stopCapture can reject before its independent WindowServer termination callback.
    /// Keep this exact stream/output together until either native terminal witness arrives.
    func whenNativeStopped(_ notify: @escaping @MainActor @Sendable () -> Void) {
        output.onTerminal { [weak self] in
            Task { @MainActor in
                guard let self, self.output.stopped else { return }
                try? self.nativeStream.removeStreamOutput(self.output, type: .screen)
                notify()
            }
        }
    }

    func stop() async -> Bool {
        await lifetime.stop()
    }
}
