import AppKit
import CoreGraphics
import CoreMedia
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox
@preconcurrency import ScreenCaptureKit

/// Keep WindowServer's documented front-to-back order. Never group by app or
/// substitute its focused window: overlapping windows of one app are distinct.
/// Source: CGWindowListOption.optionOnScreenOnly (Apple Quartz Window Services).
enum InteractiveScreenshotWindowDiscovery {
    @MainActor
    static func windows(from info: [[String: Any]], primaryScreenTop: CGFloat,
                        excludingPID: Int32, displayBounds: [CGRect]? = nil,
                        isSystemHost: @MainActor (Int32) -> Bool = isBackgroundSystemHost) -> [InteractiveScreenshotWindow] {
        // WindowServer's rectangle includes transparent pixels. System UI
        // processes can own elevated display-sized backing surfaces that are
        // not selectable application windows (e.g. notification overlays).
        // Classify only these large elevated surfaces; retain ordinary windows,
        // smaller system panels and genuine application popup/modal windows.
        let displays = displayBounds ?? NSScreen.screens.map {
            InteractiveScreenshotGeometry.quartzRect(fromAppKit: $0.frame, primaryScreenTop: primaryScreenTop)
        }
        var systemOwners: [Int32: Bool] = [:]
        return info.compactMap { value in
            guard let id = (value[kCGWindowNumber as String] as? NSNumber)?.uint32Value, id != 0,
                  let pid = (value[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid > 0, pid != excludingPID,
                  let layer = (value[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  // Modal panels (8) and application popups exceed floating (3).
                  // Dropping them selected an unrelated window underneath them.
                  layer >= 0, layer <= NSWindow.Level.popUpMenu.rawValue,
                  // The Dock's transparent host can report display-sized bounds
                  // while native -l produces only the Dock strip. Such system
                  // surfaces must not win a rectangular hit over an app window.
                  // Keep real app modal/utility panels and popup menus eligible.
                  ![Int(CGWindowLevelForKey(.dockWindow)), NSWindow.Level.mainMenu.rawValue,
                    NSWindow.Level.statusBar.rawValue].contains(layer),
                  let alpha = (value[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  alpha.isFinite, alpha > 0.001,
                  let dictionary = value[kCGWindowBounds as String] as? [String: Any] else { return nil }
            var bounds = CGRect.zero
            guard primaryScreenTop.isFinite,
                  CGRectMakeWithDictionaryRepresentation(dictionary as CFDictionary, &bounds),
                  InteractiveScreenshotGeometry.isUsable(bounds) else { return nil }
            if layer > NSWindow.Level.normal.rawValue,
               displays.contains(where: { InteractiveScreenshotGeometry.isUsable($0) &&
                   bounds.insetBy(dx: -1, dy: -1).contains($0) }) {
                let systemHost: Bool
                if let known = systemOwners[pid] { systemHost = known }
                else { systemHost = isSystemHost(pid); systemOwners[pid] = systemHost }
                if systemHost { return nil }
            }
            return InteractiveScreenshotWindow(id: id, ownerPID: pid,
                rect: InteractiveScreenshotGeometry.appKitRect(fromQuartz: bounds, primaryScreenTop: primaryScreenTop))
        }
    }

    // No process-name, machine or OS-build exception: identify background
    // system-owned UI by its installed system bundle and activation policy.
    @MainActor private static func isBackgroundSystemHost(_ pid: Int32) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid),
              app.activationPolicy != .regular,
              app.bundleIdentifier?.hasPrefix("com.apple.") == true else { return false }
        return [app.bundleURL, app.executableURL].compactMap { $0?.path }.contains {
            $0.hasPrefix("/System/Library/")
        }
    }
}

/// Explicit until the native mixed-density screenshot contract is measured.
/// Both policies preserve the complete global selection; neither drops a display.
enum FilteredScreenshotPixelPolicy: Sendable {
    case referenceDisplay
    case largestNativeScale
}

/// Native mouse-down hit-testing distinguishes visible application pixels from
/// transparent WindowServer bounding rectangles. Only Host-owned windows are
/// skipped; an unknown or ineligible foreign hit must not select a window below.
/// https://developer.apple.com/documentation/appkit/nswindow/windownumber(at:belowwindowwithwindownumber:)
@MainActor
enum InteractiveScreenshotWindowHit {
    static func windowID(at point: CGPoint, excluding ownWindowIDs: Set<Int>,
                         hitTest: (CGPoint, Int) -> Int = {
                             NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: $1)
                         }) -> UInt32? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        var below = 0
        var visited = Set<Int>()
        while visited.count <= ownWindowIDs.count {
            let next = hitTest(point, below)
            guard next > 0, next <= Int(UInt32.max), visited.insert(next).inserted else { return nil }
            guard ownWindowIDs.contains(next) else { return UInt32(next) }
            below = next
        }
        return nil
    }
}

struct FilteredScreenshotTile: Equatable, Sendable {
    let displayID: UInt32
    let displayFrame: CGRect
    let sourceRect: CGRect
    /// Pixel coordinates with the origin at the output's top left.
    let destination: CGRect
}

struct FilteredScreenshotPlan: Sendable {
    let width: Int
    let height: Int
    let scale: CGFloat
    let tiles: [FilteredScreenshotTile]

    init(target: InteractiveScreenshotTarget, policy: FilteredScreenshotPixelPolicy) throws {
        let rect = target.quartzRect
        guard InteractiveScreenshotGeometry.isUsable(rect), rect == rect.integral,
              !target.displays.isEmpty,
              Set(target.displays.map(\.id)).count == target.displays.count,
              target.displays.allSatisfy({ $0.scale.isFinite && $0.scale > 0 }) else {
            throw InteractiveScreenshotError.invalidSelection
        }
        let scale: CGFloat
        switch policy {
        case .referenceDisplay: scale = target.displays[0].scale
        case .largestNativeScale: scale = target.displays.map(\.scale).max()!
        }
        let width = rect.width * scale, height = rect.height * scale
        guard width.isFinite, height.isFinite, width == width.rounded(), height == height.rounded(),
              width >= 1, height >= 1, width <= 50_000, height <= 50_000,
              width * height <= Double(ValidatedImage.maximumPixels) else {
            throw InteractiveScreenshotError.imageTooLarge
        }
        var tiles: [FilteredScreenshotTile] = []
        for display in target.displays {
            let part = rect.intersection(display.quartzFrame)
            guard !part.isNull, part.width > 0, part.height > 0 else { continue }
            let destination = CGRect(x: (part.minX - rect.minX) * scale,
                                     y: (part.minY - rect.minY) * scale,
                                     width: part.width * scale, height: part.height * scale)
            guard destination == destination.integral else { throw InteractiveScreenshotError.invalidSelection }
            tiles.append(.init(displayID: display.id, displayFrame: display.quartzFrame,
                               sourceRect: part.offsetBy(dx: -display.quartzFrame.minX, dy: -display.quartzFrame.minY),
                               destination: destination))
        }
        guard !tiles.isEmpty else { throw InteractiveScreenshotError.invalidSelection }
        self.width = Int(width); self.height = Int(height); self.scale = scale; self.tiles = tiles
    }
}

/// One-shot completion shared only between a framework callback and cancellation.
/// All state is protected by the lock; continuations resume outside the lock.
final class FilteredScreenshotCompletion<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, any Error>?
    private var waiter: CheckedContinuation<Value, any Error>?

    func install(_ continuation: CheckedContinuation<Value, any Error>) {
        let finished = lock.withLock { () -> Result<Value, any Error>? in
            if let result { return result }
            precondition(waiter == nil)
            waiter = continuation
            return nil
        }
        if let finished { continuation.resume(with: finished) }
    }
    func resolve(_ result: Result<Value, any Error>) {
        let continuation = lock.withLock { () -> CheckedContinuation<Value, any Error>? in
            guard self.result == nil else { return nil }
            self.result = result
            defer { waiter = nil }
            return waiter
        }
        continuation?.resume(with: result)
    }
}

/// Read by storage workers, changed by the capture owner. A cancelled request
/// can never become an admitted screenshot merely because a callback arrived late.
final class FilteredScreenshotCancellation: @unchecked Sendable {
    enum Reason { case cancelled, timedOut }
    private let lock = NSLock()
    private var reason: Reason?
    func cancel(timedOut: Bool) { lock.withLock { if reason == nil { reason = timedOut ? .timedOut : .cancelled } } }
    var isCancelled: Bool { lock.withLock { reason != nil } }
    func check() throws { try commit {} }
    /// Linearize the final synchronous admission against cancellation. This
    /// lock never covers file IO, framework calls, callbacks or an await.
    func commit(_ admission: () throws -> Void) throws {
        try lock.withLock {
            switch reason {
            case .cancelled: throw CancellationError()
            case .timedOut: throw InteractiveScreenshotError.captureTimedOut
            case nil: try Task.checkCancellation()
            }
            try admission()
        }
    }
}

/// A published file is still pending until the controller's last synchronous
/// session check hands it to onCapture. Every abandoned return path owns cleanup;
/// a later cancel cannot delete an image already handed to the consumer.
final class FilteredScreenshotPendingOutput: @unchecked Sendable {
    private enum State { case pending, acknowledged, discarded }
    private let lock = NSLock()
    private var state = State.pending
    private let output: InteractiveScreenshotOwnedOutput
    private let signature: FileSignature
    private let cancellation: FilteredScreenshotCancellation

    init(output: InteractiveScreenshotOwnedOutput, signature: FileSignature,
         cancellation: FilteredScreenshotCancellation) {
        self.output = output; self.signature = signature; self.cancellation = cancellation
    }
    func acknowledge() throws {
        try cancellation.commit {
            try lock.withLock {
                guard state == .pending else { throw CancellationError() }
                state = .acknowledged
            }
        }
    }
    func discardUnlessAcknowledged() {
        let discard = lock.withLock { () -> Bool in
            guard state == .pending else { return false }
            state = .discarded; return true
        }
        if discard { output.removeUnacknowledgedEntries(matching: signature) }
    }
    deinit { discardUnlessAcknowledged() }
}

@MainActor protocol FilteredScreenshotStreamResource: AnyObject {
    func stopAndDrain() async throws
}

/// Retain every owned stream until its teardown acknowledges completion. Stop
/// failures retain ownership and block a replacement capture rather than leaking.
@MainActor final class FilteredScreenshotDrain {
    private var resources: [any FilteredScreenshotStreamResource] = []
    private var retirement: Task<Void, any Error>?
    private var retiring = false
    var isDrained: Bool { resources.isEmpty && retirement == nil }

    func insert(_ resource: any FilteredScreenshotStreamResource) async throws {
        if retiring {
            do { try await resource.stopAndDrain() }
            catch { resources.append(resource); throw error }
            throw CancellationError()
        }
        resources.append(resource)
    }
    func stopAndDrain() async throws {
        if let retirement { return try await retirement.value }
        retiring = true
        let owned = resources
        let work = Task { @MainActor in
            // Issue every stop without waiting for a different display's reply.
            let stops = owned.map { resource in Task { @MainActor in try await resource.stopAndDrain() } }
            var released = Set<ObjectIdentifier>()
            var firstError: (any Error)?
            for (resource, stop) in zip(owned, stops) {
                switch await stop.result {
                case .success: released.insert(ObjectIdentifier(resource))
                case .failure(let error): if firstError == nil { firstError = error }
                }
            }
            // A late preparation may have failed its own stop while these
            // acknowledgements were pending. Never discard that new owner.
            resources.removeAll { released.contains(ObjectIdentifier($0)) }
            if let firstError { throw firstError }
        }
        retirement = work
        do { try await work.value; retirement = nil }
        catch { retirement = nil; throw error }
    }
}

/// ScreenCaptureKit retains each delivered sample's immutable pixel buffer.
private struct FilteredScreenshotFrame: @unchecked Sendable {
    let sample: CMSampleBuffer
    let tile: FilteredScreenshotTile
    func image() throws -> CGImage {
        guard sample.isValid, let pixel = sample.imageBuffer else { throw InteractiveScreenshotError.invalidOutput }
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pixel, options: nil, imageOut: &image) == noErr,
              let image, image.width == Int(tile.destination.width), image.height == Int(tile.destination.height) else {
            throw InteractiveScreenshotError.unexpectedPixelDimensions
        }
        return image
    }
}

private final class FilteredScreenshotOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let frames: AsyncThrowingStream<FilteredScreenshotFrame, any Error>
    private let continuation: AsyncThrowingStream<FilteredScreenshotFrame, any Error>.Continuation
    private let tile: FilteredScreenshotTile
    private let lock = NSLock()
    private var finished = false

    init(tile: FilteredScreenshotTile) {
        let pair = AsyncThrowingStream<FilteredScreenshotFrame, any Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        frames = pair.stream; continuation = pair.continuation; self.tile = tile
    }
    private func claimCompletion() -> Bool { lock.withLock { if finished { return false }; finished = true; return true } }
    func finish(_ error: any Error = CancellationError()) {
        if claimCompletion() { continuation.finish(throwing: error) }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard sample.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else {
            finish(InteractiveScreenshotError.invalidOutput); return
        }
        switch status {
        case .complete:
            guard let pixel = sample.imageBuffer,
                  CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferGetWidth(pixel) == Int(tile.destination.width),
                  CVPixelBufferGetHeight(pixel) == Int(tile.destination.height) else {
                finish(InteractiveScreenshotError.unexpectedPixelDimensions); return
            }
            if claimCompletion() {
                continuation.yield(.init(sample: sample, tile: tile)); continuation.finish()
            }
        case .started, .idle: break
        case .blank, .suspended, .stopped: finish(InteractiveScreenshotError.invalidOutput)
        @unknown default: finish(InteractiveScreenshotError.invalidOutput)
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) { finish(error) }
}

/// Preparation transfers a newly constructed, never-started stream from its
/// worker to one MainActor owner; the framework snapshots are not mutated.
private struct FilteredScreenshotPreparedStream: @unchecked Sendable {
    let stream: SCStream
    let output: FilteredScreenshotOutput
}
private struct FilteredScreenshotContent: @unchecked Sendable { let content: SCShareableContent }

@MainActor private final class FilteredScreenshotNativeStream: FilteredScreenshotStreamResource {
    private let stream: SCStream
    private let output: FilteredScreenshotOutput
    private var startup: Task<Void, any Error>?
    private var teardown: Task<Void, any Error>?
    private var stopRequested = false
    private var captureStopped = false
    private var removed = false

    init(_ prepared: FilteredScreenshotPreparedStream) { stream = prepared.stream; output = prepared.output }

    func firstFrame() async throws -> FilteredScreenshotFrame {
        guard !stopRequested, startup == nil else { throw CancellationError() }
        let stream = self.stream
        let task = Task { try await stream.startCapture() }
        startup = task
        try await task.value
        try Task.checkCancellation()
        guard !stopRequested else { throw CancellationError() }
        for try await frame in output.frames { try Task.checkCancellation(); return frame }
        throw InteractiveScreenshotError.invalidOutput
    }

    func stopAndDrain() async throws {
        stopRequested = true; output.finish()
        if removed { return }
        if let teardown { return try await teardown.value }
        let startup = self.startup, stream = self.stream, output = self.output
        let task = Task {
            if !captureStopped, let startup {
                // Ask the framework to stop immediately, including while its
                // start callback is pending. Retain both acknowledgements. If
                // an early stop was refused because start was not complete,
                // retire the now-started stream before releasing ownership.
                let immediateStop = Task { try await stream.stopCapture() }
                let started = await startup.result
                let stopped = await immediateStop.result
                if case .success = started, case .failure = stopped {
                    try await stream.stopCapture()
                }
            }
            captureStopped = true
            try stream.removeStreamOutput(output, type: .screen)
        }
        teardown = task
        do { try await task.value; removed = true; teardown = nil }
        catch { teardown = nil; throw error }
    }
}

@MainActor
final class InteractiveScreenshotFilteredCapture: InteractiveScreenshotCapturing {
    let excludesHostWindows = true
    private let pixelPolicy: FilteredScreenshotPixelPolicy
    private let timeoutNanoseconds: UInt64
    private let windowCapture = InteractiveScreenshotSystemCapture()
    private var current: Job?

    @MainActor private final class Job {
        let cancellation = FilteredScreenshotCancellation()
        let drain = FilteredScreenshotDrain()
        var readers: [Task<FilteredScreenshotFrame, any Error>] = []
        var worker: Task<InteractiveScreenshotFile, any Error>?
        var deadline: Task<Void, Never>?
        func cancel(timedOut: Bool) {
            cancellation.cancel(timedOut: timedOut)
            worker?.cancel(); readers.forEach { $0.cancel() }
            Task { try? await drain.stopAndDrain() }
        }
    }

    init(pixelPolicy: FilteredScreenshotPixelPolicy, timeoutNanoseconds: UInt64 = 30_000_000_000) {
        self.pixelPolicy = pixelPolicy; self.timeoutNanoseconds = timeoutNanoseconds
    }
    func cancel() { windowCapture.cancel(); current?.cancel(timedOut: false) }

    func capture(_ request: InteractiveScreenshotRequest, outputDirectory: URL) async throws -> InteractiveScreenshotFile {
        if let previous = current {
            guard previous.cancellation.isCancelled || previous.worker == nil else { throw InteractiveScreenshotError.captureFailed(-1) }
            _ = await previous.worker?.result
            try await previous.drain.stopAndDrain()
            Self.clearRetiredCapture(previous, ifCurrent: &current)
        }
        try Task.checkCancellation()
        guard current == nil else { throw InteractiveScreenshotError.captureFailed(-1) }
        if request.mode == .window { return try await windowCapture.capture(request, outputDirectory: outputDirectory) }
        let plan = try FilteredScreenshotPlan(target: request.target, policy: pixelPolicy)
        let job = Job(); current = job
        let task = Task { try await self.perform(request, plan: plan, outputDirectory: outputDirectory, job: job) }
        job.worker = task
        let timeout = timeoutNanoseconds
        job.deadline = Task {
            do { try await Task.sleep(nanoseconds: timeout) } catch { return }
            job.cancel(timedOut: true)
        }
        defer {
            job.deadline?.cancel(); job.deadline = nil; job.worker = nil; job.readers.removeAll()
            if current === job, job.drain.isDrained { current = nil }
        }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: {
            job.cancellation.cancel(timedOut: false)
            task.cancel()
            Task { @MainActor in job.cancel(timedOut: false) }
        })
    }

    /// A different retry may have resumed first while this caller awaited the
    /// same retired job. Only clear the slot if it still belongs to that job.
    static func clearRetiredCapture<Owner: AnyObject>(_ retired: Owner, ifCurrent current: inout Owner?) {
        if current === retired { current = nil }
    }

    private func perform(_ request: InteractiveScreenshotRequest, plan: FilteredScreenshotPlan,
                         outputDirectory: URL, job: Job) async throws -> InteractiveScreenshotFile {
        do {
            let snapshot = try await Self.shareableContent()
            try job.cancellation.check()
            guard CGPreflightScreenCaptureAccess() else {
                throw InteractiveScreenshotError.screenRecordingPermissionRequired
            }
            guard let own = snapshot.content.applications.first(where: { $0.processID == getpid() }) else {
                // A missing exclusion identity is not evidence of TCC denial.
                // Never substitute an empty filter and capture the cancel board.
                throw InteractiveScreenshotError.captureFailed(-1)
            }
            var streams: [FilteredScreenshotNativeStream] = []
            for tile in plan.tiles {
                guard let display = snapshot.content.displays.first(where: { $0.displayID == tile.displayID }),
                      display.frame == tile.displayFrame else { throw InteractiveScreenshotError.displayConfigurationChanged }
                let prepared = try await Self.prepare(display: display, excluding: own, tile: tile,
                                                      showPointer: request.options.showPointer)
                let stream = FilteredScreenshotNativeStream(prepared)
                try await job.drain.insert(stream)
                try job.cancellation.check()
                streams.append(stream)
            }
            job.readers = streams.map { stream in
                Task {
                    let frame = try await stream.firstFrame()
                    try await stream.stopAndDrain()
                    return frame
                }
            }
            var frames: [FilteredScreenshotFrame] = []
            for reader in job.readers { frames.append(try await reader.value); try job.cancellation.check() }
            try await job.drain.stopAndDrain()
            try job.cancellation.check()
            // The framework already delivered the requested pixels. A later
            // permission observation must not turn that completed capture into
            // a false failure; cancellation still governs final admission.
            let token = job.cancellation
            let storage = Task.detached(priority: .userInitiated) {
                try token.check()
                let data = try Self.encodePNG(frames, plan: plan, cancellation: token)
                try token.check()
                let output = try InteractiveScreenshotOwnedOutput.reserve(in: outputDirectory, requestID: request.id)
                defer { output.removeOwnedEmptyEntries() }
                let signature = try output.writeOwnedPNG(data, cancellation: token)
                let pending = FilteredScreenshotPendingOutput(output: output, signature: signature, cancellation: token)
                var transferred = false
                defer { if !transferred { pending.discardUnlessAcknowledged() } }
                try token.check()
                let published = try output.publishWithoutReplacing()
                try token.check()
                var file = try InteractiveScreenshotSystemCapture.readOriginal(at: published.url, expectedSignature: published.signature)
                try InteractiveScreenshotSystemCapture.validatePixelDimensions(file, for: request)
                guard file.pixelWidth == plan.width, file.pixelHeight == plan.height else {
                    throw InteractiveScreenshotError.unexpectedPixelDimensions
                }
                try token.check()
                file.pendingOutput = pending
                transferred = true
                return file
            }
            return try await withTaskCancellationHandler(operation: { try await storage.value }, onCancel: { storage.cancel() })
        } catch {
            job.readers.forEach { $0.cancel() }
            try await job.drain.stopAndDrain()
            try job.cancellation.check()
            throw error
        }
    }

    private static func shareableContent() async throws -> FilteredScreenshotContent {
        let completion = FilteredScreenshotCompletion<FilteredScreenshotContent>()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                completion.install(continuation)
                SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, error in
                    if let content { completion.resolve(.success(.init(content: content))) }
                    else { completion.resolve(.failure(error ?? InteractiveScreenshotError.invalidOutput)) }
                }
            }
        }, onCancel: { completion.resolve(.failure(CancellationError())) })
    }

    private struct Preparation: @unchecked Sendable {
        let display: SCDisplay, own: SCRunningApplication
        let tile: FilteredScreenshotTile
        let showPointer: Bool
        func build() throws -> FilteredScreenshotPreparedStream {
            let filter = SCContentFilter(display: display, excludingApplications: [own], exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = tile.sourceRect
            configuration.width = Int(tile.destination.width); configuration.height = Int(tile.destination.height)
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.colorSpaceName = CGColorSpace.sRGB
            configuration.showsCursor = showPointer; configuration.capturesAudio = false
            // Apple documents a supported surface pool of 3...8. Only one
            // complete frame is accepted by our independent output gate.
            configuration.queueDepth = 3
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            configuration.preservesAspectRatio = true
            let output = FilteredScreenshotOutput(tile: tile)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
            try stream.addStreamOutput(output, type: .screen,
                sampleHandlerQueue: DispatchQueue(label: "com.holdsnow.nearpane.screenshot.frame", qos: .userInitiated))
            return .init(stream: stream, output: output)
        }
    }
    private static func prepare(display: SCDisplay, excluding own: SCRunningApplication,
                                tile: FilteredScreenshotTile, showPointer: Bool) async throws -> FilteredScreenshotPreparedStream {
        let preparation = Preparation(display: display, own: own, tile: tile, showPointer: showPointer)
        return try await Task.detached(priority: .userInitiated) { try preparation.build() }.value
    }

    nonisolated private static func encodePNG(_ frames: [FilteredScreenshotFrame], plan: FilteredScreenshotPlan,
                                              cancellation: FilteredScreenshotCancellation) throws -> Data {
        guard frames.count == plan.tiles.count,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: plan.width, height: plan.height, bitsPerComponent: 8,
                  bytesPerRow: plan.width * 4, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw InteractiveScreenshotError.invalidOutput
        }
        // Virtual desktop gaps contain no display pixels. Keep them transparent;
        // the native mixed-display gap contract remains an explicit acceptance item.
        context.clear(CGRect(x: 0, y: 0, width: plan.width, height: plan.height))
        context.interpolationQuality = .none
        for frame in frames {
            try cancellation.check()
            let box = frame.tile.destination
            let destination = CGRect(x: box.minX, y: CGFloat(plan.height) - box.maxY, width: box.width, height: box.height)
            context.draw(try frame.image(), in: destination)
        }
        try cancellation.check()
        guard let image = context.makeImage() else { throw InteractiveScreenshotError.invalidOutput }
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw InteractiveScreenshotError.invalidOutput
        }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw InteractiveScreenshotError.invalidOutput }
        try cancellation.check()
        guard data.length > 0, Int64(data.length) <= ValidatedImage.maximumBytes else {
            throw InteractiveScreenshotError.imageTooLarge
        }
        return data as Data
    }
}
