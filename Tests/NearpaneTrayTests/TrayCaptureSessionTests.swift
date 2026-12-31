import AppKit
import SwiftUI
import Testing
import ImageIO
import UniformTypeIdentifiers
import RiftletCore
import struct NearpaneCore.WorkbenchButtonGrid
import struct NearpaneCore.WorkbenchViewport
@testable import RiftletCapture
@testable import NearpaneTray

@MainActor private final class CaptureFixturePermission: InteractiveScreenshotPermissionChecking {
    func hasAccess() -> Bool { true }
    func requestAccess() -> Bool { Issue.record("Fixture requested system permission"); return false }
}

/// Control the permission result without touching TCC. The real controller
/// still owns prompting decisions, denial, retry and capture admission.
@MainActor private final class CaptureRecoveryPermission: InteractiveScreenshotPermissionChecking {
    var granted = false
    private(set) var requests = 0
    func hasAccess() -> Bool { granted }
    func requestAccess() -> Bool { requests += 1; return granted }
}

/// Only the operating-system output is substituted. Session identity, mode
/// changes, countdown, cancellation and completion use the pinned real controller.
@MainActor private final class CaptureFixtureOutput: InteractiveScreenshotCapturing {
    var excludesHostWindows = false
    var pending: CheckedContinuation<InteractiveScreenshotFile, any Error>?
    var requests: [InteractiveScreenshotRequest] = []
    var cancellations = 0
    var latestFile: URL?
    private(set) var outputDirectory: URL?
    func capture(_ request: InteractiveScreenshotRequest, outputDirectory: URL) async throws -> InteractiveScreenshotFile {
        requests.append(request)
        self.outputDirectory = outputDirectory
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func cancel() { cancellations += 1 }
    func finish(in directory: URL, provisional: Bool = false) throws {
        let continuation = try #require(pending)
        pending = nil
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(UUID().uuidString + ".png")
        let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 0.4, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let image = try #require(context.makeImage())
        let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        try #require(CGImageDestinationFinalize(writer))
        let data = try Data(contentsOf: file)
        var result = InteractiveScreenshotFile(sourceURL: file, data: data,
            pixelWidth: 40, pixelHeight: 20, hasSystemScreenshotMetadata: false)
        if provisional {
            let output = try InteractiveScreenshotOwnedOutput.reserve(in: directory, requestID: UUID())
            let token = FilteredScreenshotCancellation()
            let signature = try output.writeOwnedPNG(data, cancellation: token)
            let pending = FilteredScreenshotPendingOutput(output: output, signature: signature, cancellation: token)
            let published = try output.publishWithoutReplacing()
            output.removeOwnedEmptyEntries()
            try FileManager.default.removeItem(at: file)
            result = .init(sourceURL: published.url, data: data, pixelWidth: 40, pixelHeight: 20,
                           hasSystemScreenshotMetadata: false, pendingOutput: pending)
        }
        latestFile = result.sourceURL
        continuation.resume(returning: result)
    }
}

private actor NoCaptureAttachment: AttachmentAdapter {
    nonisolated let id = "capture-fixture"
    func captureTarget() async throws -> TargetLease { throw CancellationError() }
    func validate(_ value: TargetLease) async throws -> Bool { false }
    func append(_ request: TransferRequest) async throws -> TransferReceipt { throw CancellationError() }
    func reconcile(_ request: TransferRequest) async throws -> TransferReceipt { throw CancellationError() }
}

@MainActor private final class CaptureFixture {
    let root: URL
    let output: CaptureFixtureOutput
    let display: InteractiveScreenshotDisplay
    let store: QueueStore
    let controller: InteractiveScreenshotController
    let module: TrayModule
    var target: InteractiveScreenshotTarget {
        .init(rect: CGRect(x: 100, y: 200, width: 40, height: 20),
              quartzRect: CGRect(x: 100, y: 680, width: 40, height: 20), displays: [display], window: nil)
    }
    init(defaultMode: ScreenshotMode = .region,
         permission: (any InteractiveScreenshotPermissionChecking)? = nil,
         hostPermission: @escaping @MainActor () -> Bool = { true },
         beforeOpen: @escaping @MainActor () async -> Void = {},
         windows: @escaping @MainActor () -> [InteractiveScreenshotWindow] = { [] }) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-capture-" + UUID().uuidString)
        let output = CaptureFixtureOutput()
        let display = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 1)
        self.root = root; self.output = output; self.display = display
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"))
        self.store = store
        let controller = InteractiveScreenshotController(outputDirectory: root.appendingPathComponent("captures"),
            permission: permission ?? CaptureFixturePermission(), capturer: output, displays: { [display] }, windows: windows, presentsPanels: false)
        self.controller = controller
        module = TrayModule { changed, report in
            await beforeOpen()
            return TrayOwner(store: store, root: root, adapter: NoCaptureAttachment(), policy: .init(), captureEntry: true,
                defaultMode: defaultMode, makeInteractiveCapture: { _ in controller },
                screenCaptureAccess: hostPermission,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
    }
    func open() async throws { try module.start(); await module.connect(); module.toggleMenu() }
    func close() async {
        module.stop()
        if let pending = output.pending { output.pending = nil; pending.resume(throwing: CancellationError()) }
        await module.finishStopping()
        try? FileManager.default.removeItem(at: root)
    }
}

/// Keep the state read inside View.body, as it is in production TraySurface.
/// Building the background once in the test would freeze its active flag.
@MainActor private struct CaptureReviewSurface: View {
    let module: TrayModule
    let size: CGSize

    var body: some View {
        TrayCaptureControls(module: module, cell: size)
            .background { TrayCaptureWindowLevel(active: module.captureSessionActive) }
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.accessibilityEnabled, true)
            .environment(\.colorScheme, .light)
            .transaction { $0.disablesAnimations = true }
    }
}

@MainActor @Suite(.serialized)
struct TrayCaptureSessionTests {
    @Test(arguments: [false, true])
    func latestDeliveryOwnsTheCaptureNotice(reversed: Bool) {
        var order = CaptureIssueOrder()
        let first = order.admit()
        let second = order.admit()
        var notice: String? = "旧提示"
        for ticket in (reversed ? [second, first] : [first, second]) {
            if order.publish(delivery: ticket) { notice = ticket == first ? nil : "第二张失败" }
        }
        #expect(notice == "第二张失败")
        let next = order.admit(), last = order.admit()
        let previousFailed = order.publish(delivery: next)
        let latestFailed = order.publish(delivery: last)
        #expect(!previousFailed && latestFailed)
        let pending = order.admit()
        let permission = order.publish()
        let late = order.publish(delivery: pending)
        #expect(permission && !late)
    }


    private func until(_ stage: String = "capture state", diagnostics: () -> String = { "" },
                       _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready(), "Timed out waiting for \(stage). \(diagnostics())")
    }

    @Test func systemCaptureUsesNativeScreenshotToolbarWithoutChangingOwnedWindowCapture() {
        let output = URL(fileURLWithPath: "/tmp/nearpane-system-capture.png")
        #expect(MacSystemCaptureProcess.arguments(output: output, ownedWindow: nil) ==
            ["-i", "-U", "-t", "png", output.path])
        #expect(MacSystemCaptureProcess.arguments(output: output, ownedWindow: 41) ==
            ["-x", "-o", "-l", "41", "-t", "png", output.path])
    }

    @Test func ordinaryRegionDragStillCapturesOnReleaseWithoutAnotherAction() async throws {
        let f = try CaptureFixture()
        try await f.open()
        f.controller.pointerDown(at: CGPoint(x: 100, y: 200))
        f.controller.pointerDragged(to: CGPoint(x: 240, y: 290))
        f.controller.pointerUp(at: CGPoint(x: 250, y: 300))
        try await until { f.output.pending != nil }
        #expect(f.output.requests.count == 1)
        #expect(f.output.requests.first?.target.rect == CGRect(x: 100, y: 200, width: 150, height: 100))
        #expect(f.output.requests.first?.target.quartzRect == CGRect(x: 100, y: 600, width: 150, height: 100))
        try f.output.finish(in: #require(f.output.outputDirectory))
        try await until { f.module.rows.count == 1 }
        #expect(f.controller.isActive && f.module.captureSelection == .region)
        await f.close()
    }

    @Test func outOfDirectoryCallbackNeverMovesOrAdoptsAnUnownedOriginal() async throws {
        let f = try CaptureFixture()
        try await f.open()
        f.controller.pointerDown(at: CGPoint(x: 100, y: 200))
        f.controller.pointerDragged(to: CGPoint(x: 240, y: 290))
        f.controller.pointerUp(at: CGPoint(x: 250, y: 300))
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root)
        let file = try #require(f.output.latestFile)
        let bytes = try Data(contentsOf: file)
        try await until { f.module.issue?.contains("原文件已保留") == true }
        let persisted = try await f.store.assets(includeUsed: true)
        #expect(f.module.rows.isEmpty && persisted.isEmpty)
        #expect(try Data(contentsOf: file) == bytes)
        await f.close()
    }

    @Test func regionPrecisionModifiersKeepTheVisibleFrameWhenPressedOrReleased() {
        let display = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        var drag = InteractiveScreenshotRegionDrag(start: CGPoint(x: 100, y: 100))
        func update(_ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
            drag.update(to: point, modifiers: flags, translating: false, displays: [display])
        }
        update(CGPoint(x: 200, y: 150))
        update(CGPoint(x: 230, y: 152), [.shift])
        update(CGPoint(x: 235, y: 180), [.shift])
        let constrained = CGRect(x: 100, y: 100, width: 135, height: 50)
        #expect(drag.rect(displays: [display]) == constrained)
        update(CGPoint(x: 235, y: 180))
        update(CGPoint(x: 235, y: 180), [.option])
        #expect(drag.rect(displays: [display]) == constrained)
        update(CGPoint(x: 245, y: 185), [.option])
        let centered = CGRect(x: 90, y: 95, width: 155, height: 60)
        #expect(drag.rect(displays: [display]) == centered)
        #expect(centered.midX == constrained.midX && centered.midY == constrained.midY)
        update(CGPoint(x: 245, y: 185))
        #expect(drag.rect(displays: [display]) == centered)
    }

    @Test func regionTranslationKeepsSizeAtFractionalCoordinatesAndDesktopEdges() {
        let display = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        var drag = InteractiveScreenshotRegionDrag(start: CGPoint(x: 10.25, y: 20.25))
        drag.update(to: CGPoint(x: 110.25, y: 80.25), modifiers: [], translating: false, displays: [display])
        #expect(drag.rect(displays: [display]) == CGRect(x: 10, y: 20, width: 101, height: 61))
        for point in [CGPoint(x: 110.25, y: 80.25), CGPoint(x: 110.75, y: 80.75), CGPoint(x: 111.25, y: 81.25)] {
            drag.update(to: point, modifiers: [], translating: true, displays: [display])
            #expect(drag.rect(displays: [display])?.size == CGSize(width: 101, height: 61))
        }
        #expect(drag.rect(displays: [display]) == CGRect(x: 11, y: 21, width: 101, height: 61))
        drag.update(to: CGPoint(x: 1511.25, y: 81.25), modifiers: [], translating: true, displays: [display])
        #expect(drag.rect(displays: [display]) == CGRect(x: 1339, y: 21, width: 101, height: 61))
        drag.update(to: CGPoint(x: 1501.25, y: 81.25), modifiers: [], translating: true, displays: [display])
        #expect(drag.rect(displays: [display]) == CGRect(x: 1329, y: 21, width: 101, height: 61))
    }

    @Test func nativeRegionEventsCommitTheMovedAndConstrainedSelection() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-region-events-" + UUID().uuidString)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let frame = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048,
                           y: desktop.isNull ? 10_000 : desktop.maxY + 2048, width: 600, height: 400)
        let display = InteractiveScreenshotDisplay(id: 1, frame: frame,
            quartzFrame: CGRect(x: frame.minX, y: 0, width: frame.width, height: frame.height), scale: 1)
        let output = CaptureFixtureOutput(); output.excludesHostWindows = true
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: CaptureFixturePermission(), capturer: output, displays: { [display] },
            windows: { [] }, presentsPanels: true)
        var captures = 0
        controller.onCapture = { _ in captures += 1 }
        controller.start(mode: .region)
        defer {
            controller.cancel()
            if let pending = output.pending { output.pending = nil; pending.resume(throwing: CancellationError()) }
            try? FileManager.default.removeItem(at: root)
        }
        let number = try #require(controller.selectionWindowIDs.first)
        let panel = try #require(NSApp.windows.first { $0.windowNumber == number })
        let view = try #require(panel.contentView)
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat,
                   flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        func space(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil,
                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        }
        // Invoke the real AppKit handlers, including Space down/up. This catches
        // a view that draws a moved rectangle but submits the initial endpoints.
        view.mouseDown(with: try mouse(.leftMouseDown, 20, 20))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 120, 80))
        view.keyDown(with: try space(.keyDown))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 140, 90))
        view.keyUp(with: try space(.keyUp))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 160, 110, flags: [.shift]))
        view.mouseUp(with: try mouse(.leftMouseUp, 160, 110, flags: [.shift]))
        try await until { output.pending != nil }
        #expect(output.requests.count == 1)
        #expect(output.requests.first?.target.rect == CGRect(x: frame.minX + 40, y: frame.minY + 30, width: 120, height: 60))
        #expect(output.requests.first?.target.quartzRect == CGRect(x: frame.minX + 40, y: 310, width: 120, height: 60))
        #expect(panel.isVisible && controller.isActive)
        try output.finish(in: root)
        try await until { captures == 1 && !controller.isCapturing }

        // Release the mouse while Space is held. The last mouse-up delta is
        // still translation, but AppKit can deliver no key-up to this view.
        view.mouseDown(with: try mouse(.leftMouseDown, 40, 40))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 140, 100))
        view.keyDown(with: try space(.keyDown))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 160, 110))
        view.mouseUp(with: try mouse(.leftMouseUp, 170, 120))
        try await until { output.pending != nil }
        #expect(output.requests.count == 2)
        #expect(output.requests.last?.target.rect == CGRect(x: frame.minX + 70, y: frame.minY + 60, width: 100, height: 60))
        try output.finish(in: root)
        try await until { captures == 2 && !controller.isCapturing }

        // Same window, session and mode, with no Space-up between gestures.
        // Ordinary dragging must create a fresh rectangle without a mode
        // change, extra key press, dismissal or restart.
        #expect(controller.selectionWindowIDs == [number])
        view.mouseDown(with: try mouse(.leftMouseDown, 30, 20))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 130, 90))
        view.mouseUp(with: try mouse(.leftMouseUp, 130, 90))
        try await until { output.pending != nil }
        #expect(output.requests.count == 3)
        #expect(output.requests.last?.target.rect == CGRect(x: frame.minX + 30, y: frame.minY + 20, width: 100, height: 70))
        try output.finish(in: root)
        try await until { captures == 3 && !controller.isCapturing }
        #expect(panel.isVisible && controller.isActive && controller.currentMode == .region)
    }

    @Test(arguments: [ScreenshotMode.region, .window])
    func visibleSelectionMatchesTheFinalMouseUpGeometry(mode: ScreenshotMode) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-final-selection-" + UUID().uuidString)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let frame = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048,
                           y: desktop.isNull ? 10_000 : desktop.maxY + 2048, width: 320, height: 400)
        let display = InteractiveScreenshotDisplay(id: 1, frame: frame,
            quartzFrame: CGRect(x: frame.minX, y: 0, width: frame.width, height: frame.height), scale: 1)
        let initial = CGRect(x: frame.minX + 20, y: frame.minY + 140, width: 80, height: 100)
        let finalRect = CGRect(x: frame.minX + 20, y: frame.minY + 140, width: 140, height: 120)
        var windows = [InteractiveScreenshotWindow(id: 41, ownerPID: 2026, rect: initial)]
        let output = CaptureFixtureOutput(); output.excludesHostWindows = true
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: CaptureFixturePermission(), capturer: output, displays: { [display] },
            windows: { windows }, presentsPanels: true)
        controller.start(mode: mode)
        defer {
            controller.cancel()
            if let pending = output.pending { output.pending = nil; pending.resume(throwing: CancellationError()) }
            try? FileManager.default.removeItem(at: root)
        }
        let number = try #require(controller.selectionWindowIDs.first)
        let panel = try #require(NSApp.windows.first { $0.windowNumber == number })
        let view = try #require(panel.contentView)
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        func newlySelectedAlpha() throws -> CGFloat {
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 400,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32))
            let pixels = try #require(bitmap.bitmapData)
            pixels.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            view.cacheDisplay(in: view.bounds, to: bitmap)
            // The centre row avoids image/view y-axis ambiguity. This point
            // lies outside the earlier selection, but inside the committed one.
            return try #require(bitmap.colorAt(x: 140, y: 200)).alphaComponent
        }
        if mode == .region {
            view.mouseDown(with: try mouse(.leftMouseDown, 20, 140))
            view.mouseDragged(with: try mouse(.leftMouseDragged, 100, 240))
        } else {
            view.mouseDown(with: try mouse(.leftMouseDown, 50, 200))
        }
        #expect(try newlySelectedAlpha() > 0.14)
        if mode == .region {
            // A final pointer delta can arrive with mouse-up, without another
            // mouse-dragged event. The pixels kept visible must follow it.
            view.mouseUp(with: try mouse(.leftMouseUp, 160, 260))
        } else {
            windows = [.init(id: 41, ownerPID: 2026, rect: finalRect)]
            view.mouseUp(with: try mouse(.leftMouseUp, 50, 200))
        }
        try await until { output.pending != nil }
        #expect(output.requests.count == 1)
        #expect(output.requests.first?.target.rect == finalRect)
        #expect(output.requests.first?.target.quartzRect == CGRect(x: frame.minX + 20, y: 140, width: 140, height: 120))
        let alpha = try newlySelectedAlpha()
        // The region remains an input surface while its original pixels are
        // being obtained. A fully transparent hole lets a second click fall
        // through to another application instead of the active selector.
        #expect(mode == .region ? (alpha >= 1.0 / 255 && alpha < 0.02) : alpha < 0.13)
        #expect(panel.isVisible && panel.alphaValue == 1 && controller.isActive)
        controller.cancel()
        #expect(!panel.isVisible && controller.selectionWindowIDs.isEmpty)
    }

    @Test func movedRegionUsesItsFinalDisplayAndCoordinateScale() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-region-display-" + UUID().uuidString)
        let left = InteractiveScreenshotDisplay(id: 2, frame: CGRect(x: -400, y: 0, width: 400, height: 900),
            quartzFrame: CGRect(x: -400, y: 0, width: 400, height: 900), scale: 2)
        let right = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 1)
        let output = CaptureFixtureOutput()
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: CaptureFixturePermission(), capturer: output, displays: { [left, right] },
            windows: { [] }, presentsPanels: false)
        controller.start(mode: .region)
        defer {
            controller.cancel()
            if let pending = output.pending { output.pending = nil; pending.resume(throwing: CancellationError()) }
            try? FileManager.default.removeItem(at: root)
        }
        controller.pointerDown(at: CGPoint(x: -250, y: 100))
        controller.pointerDragged(to: CGPoint(x: -150, y: 160))
        controller.pointerDragged(to: CGPoint(x: 100, y: 200), translating: true)
        controller.pointerUp(at: CGPoint(x: 100, y: 200), translating: true)
        try await until { output.pending != nil }
        let target = try #require(output.requests.first?.target)
        #expect(target.rect == CGRect(x: 0, y: 140, width: 100, height: 60))
        #expect(target.quartzRect == CGRect(x: 0, y: 700, width: 100, height: 60))
        #expect(target.displays == [right])
        #expect(target.topology == [left, right])
    }

    @Test func initialSelectionIsPreparedBeforeOverlayOrderAndModeChangePublishesFinalTint() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-selection-transition-" + UUID().uuidString)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let rect = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048,
                          y: desktop.isNull ? 10_000 : desktop.maxY + 2048, width: 160, height: 100)
        let display = InteractiveScreenshotDisplay(id: 1, frame: rect, quartzFrame: rect, scale: 1)
        let pointer = CGPoint(x: rect.midX, y: rect.midY)
        let output = CaptureFixtureOutput(); output.excludesHostWindows = true
        var visibleAtHit = [Bool]()
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: CaptureFixturePermission(), capturer: output, displays: { [display] },
            windows: { [.init(id: 41, ownerPID: 2026, rect: rect)] }, presentsPanels: true,
            pointerLocation: {
                visibleAtHit.append(NSApp.windows.contains {
                    $0.frame == rect && $0.level == InteractiveScreenshotController.selectionWindowLevel && $0.isVisible
                })
                return pointer
            })
        controller.start(mode: .window)
        defer { controller.cancel(); try? FileManager.default.removeItem(at: root) }
        #expect(visibleAtHit.first == false)
        let number = try #require(controller.selectionWindowIDs.first)
        let panel = try #require(NSApp.windows.first { $0.windowNumber == number })
        let view = try #require(panel.contentView)
        func centerAlpha() -> CGFloat? {
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 100,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32),
                let pixels = bitmap.bitmapData else { return nil }
            pixels.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return bitmap.colorAt(x: 80, y: 50)?.alphaComponent
        }
        let windowTint = try #require(centerAlpha())
        #expect(windowTint > 0.07 && windowTint < 0.13)
        var transitions = [CGFloat]()
        controller.onStateChange = { state in
            if case .selecting = state, let alpha = centerAlpha() { transitions.append(alpha) }
        }
        controller.updateMode(.fullScreen)
        // The state callback can synchronously resize the board; even at that
        // boundary the overlay must already show the final target, not a blank
        // or fully dimmed intermediate frame.
        let fullTint = try #require(transitions.first)
        #expect(fullTint >= 1.0 / 255 && fullTint <= 0.02)
        #expect(panel.isVisible && controller.selectionWindowIDs == [number])
        controller.updateMode(.window)
        #expect(transitions.count == 2)
        #expect(abs((try #require(transitions.last)) - windowTint) < 1.0 / 255)
        #expect(controller.selectionWindowIDs == [number] && output.requests.isEmpty)
    }

    @Test(arguments: [ScreenshotMode.window, .fullScreen])
    func abandonedClickRestoresHoverAtReleasePositionWithoutRequiringMouseMovement(mode: ScreenshotMode) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-release-hover-" + UUID().uuidString)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let leftRect = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048,
                              y: desktop.isNull ? 10_000 : desktop.maxY + 2048, width: 160, height: 100)
        let rightRect = leftRect.offsetBy(dx: leftRect.width, dy: 0)
        let left = InteractiveScreenshotDisplay(id: 1, frame: leftRect, quartzFrame: leftRect, scale: 1)
        let right = InteractiveScreenshotDisplay(id: 2, frame: rightRect, quartzFrame: rightRect, scale: 1)
        let starts = CGPoint(x: leftRect.midX, y: leftRect.midY)
        let ends = CGPoint(x: rightRect.midX, y: rightRect.midY)
        let output = CaptureFixtureOutput(); output.excludesHostWindows = true
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: CaptureFixturePermission(), capturer: output, displays: { [left, right] },
            windows: { [.init(id: 41, ownerPID: 2026, rect: leftRect), .init(id: 42, ownerPID: 2026, rect: rightRect)] },
            presentsPanels: true, pointerLocation: { starts })
        controller.start(mode: mode)
        defer {
            controller.cancel()
            if let pending = output.pending { output.pending = nil; pending.resume(throwing: CancellationError()) }
            try? FileManager.default.removeItem(at: root)
        }
        func centerAlpha(on rect: CGRect) throws -> CGFloat {
            let panel = try #require(NSApp.windows.first {
                controller.selectionWindowIDs.contains($0.windowNumber) && $0.frame == rect
            })
            let view = try #require(panel.contentView)
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 100,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32))
            let pixels = try #require(bitmap.bitmapData)
            pixels.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return try #require(bitmap.colorAt(x: 80, y: 50)).alphaComponent
        }
        let panelIDs = controller.selectionWindowIDs
        #expect(try centerAlpha(on: leftRect) < 0.13)
        #expect(try centerAlpha(on: rightRect) > 0.14)
        controller.pointerDown(at: starts)
        controller.pointerUp(at: ends)
        // A release outside the original click target must not take a shot,
        // flash both displays or keep showing the wrong one until a new move.
        #expect(!controller.isCapturing && output.requests.isEmpty)
        #expect(try centerAlpha(on: leftRect) > 0.14)
        #expect(try centerAlpha(on: rightRect) < 0.13)
        #expect(controller.selectionWindowIDs == panelIDs)
        var captures = 0
        controller.onCapture = { _ in captures += 1 }
        controller.pointerDown(at: ends)
        controller.pointerUp(at: ends)
        try await until { output.pending != nil }
        #expect(output.requests.count == 1 && output.requests.first?.target.rect == rightRect)
        #expect(output.requests.first?.target.displays == [right])
        try output.finish(in: root, provisional: true)
        try await until { captures == 1 && !controller.isCapturing }
        #expect(controller.isActive && controller.selectionWindowIDs == panelIDs)
    }

    @Test func filteredCaptureKeepsSelectionVisibleAndRestoresStationaryPointerFeedback() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-continuous-capture-" + UUID().uuidString)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let rect = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048,
                          y: desktop.isNull ? 10_000 : desktop.maxY + 2048, width: 160, height: 100)
        let display = InteractiveScreenshotDisplay(id: 1, frame: rect, quartzFrame: rect, scale: 1)
        let pointer = CGPoint(x: rect.midX, y: rect.midY)
        let output = CaptureFixtureOutput(); output.excludesHostWindows = true
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: CaptureFixturePermission(), capturer: output, displays: { [display] },
            windows: { [] }, presentsPanels: true, pointerLocation: { pointer })
        var captures = 0
        var hostVisibility: [Bool] = []
        controller.onCapture = { _ in captures += 1 }
        controller.onCaptureVisibilityChanged = { hostVisibility.append($0) }
        controller.start(mode: .fullScreen)
        defer { controller.cancel(); try? FileManager.default.removeItem(at: root) }
        controller.pointerMoved(pointer)
        let number = try #require(controller.selectionWindowIDs.first)
        let panel = try #require(NSApp.windows.first { $0.windowNumber == number })
        let view = try #require(panel.contentView)
        func centerAlpha() throws -> CGFloat {
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 100,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32))
            let pixels = try #require(bitmap.bitmapData)
            pixels.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return try #require(bitmap.colorAt(x: 80, y: 50)).alphaComponent
        }
        let selectedAlpha = try centerAlpha()
        #expect(selectedAlpha >= 1.0 / 255 && selectedAlpha <= 0.02)
        controller.pointerDown(at: pointer); controller.pointerUp(at: pointer)
        try await until { output.pending != nil }
        #expect(panel.isVisible && panel.alphaValue == 1)
        #expect(abs(try centerAlpha() - selectedAlpha) < 1.0 / 255)
        #expect(hostVisibility.isEmpty)
        try output.finish(in: root, provisional: true)
        try await until { captures == 1 && !controller.isCapturing }
        #expect(controller.isActive && panel.isVisible && panel.alphaValue == 1)
        #expect(abs(try centerAlpha() - selectedAlpha) < 1.0 / 255)
        // No mouse-move event occurs between shots. A temporary error and an
        // in-flight next-mode change must also restore the correct selection.
        controller.pointerDown(at: pointer); controller.pointerUp(at: pointer)
        try await until { output.pending != nil }
        controller.updateMode(.region)
        let pending = try #require(output.pending); output.pending = nil
        pending.resume(throwing: InteractiveScreenshotError.invalidOutput)
        try await until { !controller.isCapturing }
        #expect(controller.isActive && controller.currentMode == .region)
        #expect(try centerAlpha() > 0.04)
        controller.updateMode(.fullScreen)
        #expect(abs(try centerAlpha() - selectedAlpha) < 1.0 / 255)
        #expect(captures == 1 && hostVisibility.isEmpty)
        controller.cancel()
        #expect(!panel.isVisible && controller.selectionWindowIDs.isEmpty)
    }

    @Test func captureServiceRecoveryDoesNotMisreportGrantedHostPermission() async throws {
        let permission = CaptureRecoveryPermission()
        let f = try CaptureFixture(permission: permission)
        try f.module.start(); await f.module.connect()
        #expect(permission.requests == 0)

        f.module.toggleMenu()
        #expect(!f.module.captureSessionActive)
        let denied = try #require(f.module.issue)
        // The Host preflight is granted in this fixture. An upstream failure
        // must not tell the user to regrant TCC or restart the app.
        #expect(denied.contains("截图服务") && !denied.contains("Riftlet"))
        #expect(!denied.contains("权限") && !denied.contains("重新打开"))
        #expect(permission.requests == 1 && !f.controller.isActive && !f.module.expanded)
        #expect(f.module.captureSelection == nil && f.output.requests.isEmpty)
        #expect(f.module.boardFeedback == denied && f.module.activeCaptureFeedback == nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(permission.requests == 1 && f.output.requests.isEmpty)

        permission.granted = true
        f.module.toggleMenu()
        #expect(f.module.issue == nil && f.controller.isActive && f.module.expanded)
        #expect(f.module.captureSessionActive)
        #expect(permission.requests == 1)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 1 }
        #expect(f.module.issue == nil && f.controller.isActive)
        #expect(f.module.captureSessionActive) // A completed shot does not end the session.
        let original = try #require(f.module.rows.first)

        // A real blocked attachment click has its own recovery guidance.
        // Capture retries must neither dismiss it nor authorize attachments.
        #expect(f.module.beginPress(original) == nil)
        let attachmentIssue = try #require(f.module.issue)
        #expect(!attachmentIssue.isEmpty && attachmentIssue != denied && !f.module.mayAttach)
        permission.granted = false
        f.controller.submitSelection(f.target)
        try await until { f.module.issue == denied }
        #expect(f.module.boardFeedback == denied && f.module.activeCaptureFeedback == denied)
        #expect(f.module.feedbackHeight > 0)
        #expect(permission.requests == 1 && f.output.requests.count == 1)
        #expect(f.module.beginPress(original) == nil)
        #expect(f.module.issue == attachmentIssue)
        f.controller.submitSelection(f.target)
        try await until { f.module.issue == denied }
        f.module.capture(.window)
        #expect(f.module.issue == attachmentIssue && f.controller.currentMode == .window)
        f.module.capture(.region)

        // Retry a failed shot within the same continuous session. Its stale
        // capture error stays until a real PNG is successfully imported.
        f.controller.submitSelection(f.target)
        try await until { f.module.issue == denied }
        permission.granted = true
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        #expect(f.module.issue == denied)
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 2 }
        #expect(f.module.issue == attachmentIssue && !f.module.mayAttach)
        #expect(f.module.boardFeedback == nil && f.module.activeCaptureFeedback == nil)
        #expect(permission.requests == 1 && f.controller.isActive)
        let saved = try await f.store.assets(includeUsed: true)
        #expect(saved.count == 2)
        #expect(saved.first(where: { $0.id == original.id })?.image.sha256 == original.image.sha256)
        #expect(try await f.store.asset(id: original.id)?.activeOperationID == nil)
        await f.close()
    }

    @Test func missingHostGrantUsesSharedGuideAndRefreshesWithoutRestart() async throws {
        var granted = false, guides = 0
        let f = try CaptureFixture(hostPermission: { granted })
        f.module.screenCapturePermissionRequired = { guides += 1 }
        try f.module.start(); await f.module.connect()
        f.module.toggleMenu()
        #expect(guides == 1)
        #expect(!f.controller.isActive && f.output.requests.isEmpty)
        #expect(f.module.issue?.contains("屏幕录制权限") == true)
        #expect(f.module.boardFeedback == nil && f.module.feedbackHeight == 0)
        #expect(f.module.boardFeedbackRecovery == nil)
        #expect(f.output.requests.isEmpty)
        granted = true
        await f.module.refreshSystemPermissions()
        #expect(f.module.issue == nil)
        f.module.toggleMenu()
        #expect(f.controller.isActive && guides == 1 && f.module.boardFeedbackRecovery == nil)
        await f.close()
    }

    @Test func revocationDuringConfirmedCaptureWithdrawsSelectorBeforeSharedGuide() async throws {
        let permission = CaptureRecoveryPermission(); permission.granted = true
        var granted = true, guideCalls = 0
        let f = try CaptureFixture(permission: permission, hostPermission: { granted })
        try await f.open()
        f.module.screenCapturePermissionRequired = {
            guideCalls += 1
            // A permission guide below an active selector is unusable.
            #expect(!f.controller.isActive && !f.module.captureSessionActive)
        }
        let previousSession = try #require(f.controller.activeSessionID)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 1 }
        let original = try #require(f.module.rows.first)

        // Permission is missing at the controller's exposure check, not at
        // the caller's entry check; this used to leave the selector active.
        permission.granted = false; granted = false
        f.controller.submitSelection(f.target)
        try await until { guideCalls == 1 }
        #expect(!f.controller.isActive && f.module.captureSelection == nil && !f.module.expanded)
        #expect(f.module.issue?.contains("屏幕录制权限") == true)
        #expect(f.output.requests.count == 1 && permission.requests == 0)
        #expect(f.module.rows.first?.id == original.id)
        #expect(f.module.rows.first?.image.sha256 == original.image.sha256)

        permission.granted = true; granted = true
        await f.module.refreshSystemPermissions()
        #expect(!f.controller.isActive && f.module.issue == nil && guideCalls == 1)
        f.module.startBoardCapture()
        #expect(f.controller.isActive && f.controller.activeSessionID != previousSession)
        #expect(f.module.captureSessionActive && f.module.captureSelection == .region)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 2 }
        #expect(guideCalls == 1 && permission.requests == 0)
        await f.close()
    }

    @Test func nativeToolFailureOnlyOffersGuideForAnActualMissingGrant() async throws {
        var granted = true, guides = 0
        let f = try CaptureFixture(hostPermission: { granted })
        try await f.open()
        f.module.screenCapturePermissionRequired = { guides += 1 }
        let session = try #require(f.controller.activeSessionID)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        var pending = try #require(f.output.pending); f.output.pending = nil
        pending.resume(throwing: InteractiveScreenshotError.captureFailed(1))
        try await until { f.module.issue != nil }
        #expect(f.module.issue?.contains("截图服务") == true)
        #expect(f.module.issue?.contains("权限") == false)
        #expect(guides == 0 && f.controller.activeSessionID == session)

        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        granted = false
        pending = try #require(f.output.pending); f.output.pending = nil
        pending.resume(throwing: InteractiveScreenshotError.captureFailed(1))
        try await until { guides == 1 }
        #expect(!f.controller.isActive && f.module.captureSelection == nil)
        #expect(f.module.issue?.contains("屏幕录制权限") == true)
        await f.close()
    }

    @Test func passivePermissionRevocationDoesNotInterruptWithASecondGuide() async throws {
        var granted = true, guides = 0
        let f = try CaptureFixture(hostPermission: { granted })
        try await f.open()
        f.module.screenCapturePermissionRequired = { guides += 1 }
        #expect(f.module.captureSessionActive)
        granted = false
        await f.module.refreshSystemPermissions()
        #expect(!f.controller.isActive && !f.module.captureSessionActive)
        #expect(guides == 0 && f.output.requests.isEmpty)
        f.module.startBoardCapture()
        #expect(guides == 1 && !f.controller.isActive)
        #expect(f.module.issue?.contains("屏幕录制权限") == true)
        granted = true
        await f.module.refreshSystemPermissions()
        f.module.startBoardCapture()
        #expect(f.controller.isActive && guides == 1 && f.module.issue == nil)
        await f.close()
    }

    @Test(arguments: [false, true])
    func passiveRevocationDuringExposurePreservesTheAdmittedImage(restoredBeforeCompletion: Bool) async throws {
        let permission = CaptureRecoveryPermission(); permission.granted = true
        var granted = true, guides = 0
        let f = try CaptureFixture(permission: permission, hostPermission: { granted })
        try await f.open()
        f.module.screenCapturePermissionRequired = { guides += 1 }
        let session = try #require(f.controller.activeSessionID)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        #expect(f.controller.state == .capturing(.region))

        // An actual frame may already exist while the backend encodes and
        // publishes it. A later Settings read cannot discard that result.
        granted = false; permission.granted = false
        await f.module.refreshSystemPermissions()
        #expect(f.controller.activeSessionID == session && f.controller.isCapturing)
        #expect(f.output.cancellations == 0 && guides == 0)
        if restoredBeforeCompletion {
            granted = true; permission.granted = true
            await f.module.refreshSystemPermissions()
        }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 1 }
        let saved = try await f.store.assets(includeUsed: true)
        #expect(saved.count == 1 && saved.first?.id == f.module.rows.first?.id)
        #expect(f.controller.isActive == restoredBeforeCompletion)
        #expect(f.module.captureSessionActive == restoredBeforeCompletion)
        #expect(guides == 0 && f.module.issue == nil && permission.requests == 0)
        if !restoredBeforeCompletion {
            granted = true; permission.granted = true
            await f.module.refreshSystemPermissions()
            #expect(!f.controller.isActive)
            f.module.startBoardCapture()
            #expect(f.controller.isActive && f.controller.activeSessionID != session)
            #expect(f.module.rows.first?.id == saved.first?.id && guides == 0)
        }
        await f.close()
    }

    @Test(arguments: [false, true])
    func modePressAfterPermissionLossCannotDiscardAnEarlierExposure(cancelExplicitly: Bool) async throws {
        var granted = true, guides = 0
        let f = try CaptureFixture(hostPermission: { granted })
        try await f.open()
        f.module.screenCapturePermissionRequired = {
            guides += 1
            #expect(!f.controller.isActive)
        }
        let session = try #require(f.controller.activeSessionID)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        granted = false
        f.module.pressBoardMode(.window)
        #expect(f.controller.activeSessionID == session && f.controller.isCapturing)
        #expect(f.output.cancellations == 0 && guides == 0)
        if cancelExplicitly {
            // The current mode's close/cancel is always immediate, even if a
            // different-mode authorization action was deferred behind exposure.
            f.module.endBoardCapture()
            #expect(!f.controller.isActive && !f.module.captureSessionActive)
        }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        if cancelExplicitly {
            let file = try #require(f.output.latestFile)
            try await until { !FileManager.default.fileExists(atPath: file.path) }
            #expect(f.module.rows.isEmpty && guides == 0)
        } else {
            try await until { guides == 1 && f.module.rows.count == 1 }
            #expect(!f.controller.isActive && !f.module.captureSessionActive)
            #expect(f.module.issue?.contains("屏幕录制权限") == true)
        }
        #expect(f.output.requests.count == 1)
        await f.close()
    }

    @Test func passiveRevocationDuringCountdownWithdrawsUnexposedWork() async throws {
        var granted = true, guides = 0
        let f = try CaptureFixture(hostPermission: { granted })
        try await f.open()
        f.module.screenCapturePermissionRequired = { guides += 1 }
        f.controller.updateOptions(.init(delay: 20))
        f.controller.submitSelection(f.target)
        try await until { if case .countdown = f.controller.state { true } else { false } }
        granted = false
        await f.module.refreshSystemPermissions()
        #expect(!f.controller.isActive && !f.module.captureSessionActive)
        #expect(f.output.requests.isEmpty && guides == 0)
        granted = true
        await f.module.refreshSystemPermissions()
        f.module.startBoardCapture()
        #expect(f.controller.isActive && guides == 0)
        await f.close()
    }

    @Test func nonPermissionExposureFailureStillWithdrawsPassivelyRevokedSelector() async throws {
        var granted = true, guides = 0
        let f = try CaptureFixture(hostPermission: { granted })
        try await f.open()
        f.module.screenCapturePermissionRequired = { guides += 1 }
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        granted = false
        await f.module.refreshSystemPermissions()
        #expect(f.controller.isActive && f.controller.isCapturing)
        let pending = try #require(f.output.pending); f.output.pending = nil
        pending.resume(throwing: InteractiveScreenshotError.invalidOutput)
        try await until { !f.controller.isActive }
        #expect(!f.module.captureSessionActive && guides == 0)
        #expect(f.module.issue == InteractiveScreenshotError.invalidOutput.localizedDescription)
        #expect(f.module.rows.isEmpty)
        await f.close()
    }

    @Test func permissionGuideDoesNotCoverTrayOrStealThumbnailSpace() async throws {
        var guides = 0
        let f = try CaptureFixture(hostPermission: { false })
        f.module.screenCapturePermissionRequired = { guides += 1 }
        try f.module.start(); await f.module.connect()
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 240, height: 200),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        let view = NSHostingView(rootView: TraySurface(f.module, left: false, settings: .init(), showsCaptureControls: true)
            .frame(width: 240, height: 200).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        panel.contentView = view
        panel.center(); panel.orderFront(nil)
        defer { f.module.stop(); panel.orderOut(nil); panel.close() }
        try await until("the real screenshot control is available") {
            view.layoutSubtreeIfNeeded()
            return Self.accessibilityNode("tray-capture-mode-region", in: panel) != nil
        }
        #expect(Self.accessibilityPress(try #require(Self.accessibilityNode("tray-capture-mode-region", in: panel))))
        try await until("the host receives the only system permission request") { guides == 1 }
        view.layoutSubtreeIfNeeded()
        #expect(Self.accessibilityNode("tray-feedback", in: panel) == nil)
        #expect(f.module.feedbackHeight == 0)
        #expect(f.output.requests.isEmpty && !f.controller.isActive)
        // Standalone hosts without a guide must still explain a failed capture.
        f.module.screenCapturePermissionRequired = nil
        #expect(Self.accessibilityPress(try #require(Self.accessibilityNode("tray-capture-mode-region", in: panel))))
        try await until("standalone permission feedback") {
            view.layoutSubtreeIfNeeded()
            return Self.accessibilityNode("tray-feedback", in: panel) != nil
        }
        #expect(f.module.boardFeedback?.contains("屏幕录制权限") == true)
        await f.close()
    }

    @Test func activeCoverFollowsNextModeWithoutChangingPendingShotOrFixedSlots() async throws {
        let f = try CaptureFixture(); try await f.open()
        let slots = f.module.menuOrder
        #expect(slots == [.window, .region, .fullScreen])
        #expect(f.controller.isActive && f.module.captureSelection == .region)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        let request = try #require(f.controller.presentationSnapshot)
        f.module.capture(.fullScreen)
        #expect(f.module.captureSelection == .fullScreen)
        #expect(f.controller.presentationSnapshot?.requestID == request.requestID)
        #expect(f.controller.presentationSnapshot?.confirmedMode == .region)
        #expect(f.controller.presentationSnapshot?.nextMode == .fullScreen)
        #expect(f.module.menuOrder == slots && f.module.expanded)
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { !f.module.visibleIDs.isEmpty }
        #expect(f.module.visibleIDs.count == 1 && f.controller.isActive && f.module.expanded)
        f.module.capture(.fullScreen) // The selected physical button is now Exit.
        #expect(!f.controller.isActive && f.module.captureSelection == nil && !f.module.expanded)
        #expect(try await f.store.assets().count == 1)
        await f.close()
    }

    @Test func cancelDiscardsLateOutputWithoutEndingTheNextSession() async throws {
        let f = try CaptureFixture(); try await f.open()
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        let oldID = f.controller.activeSessionID
        f.module.collapseMenu()
        #expect(!f.controller.isActive && f.output.cancellations == 1)
        f.module.toggleMenu()
        #expect(f.controller.currentMode == .region && f.controller.activeSessionID != oldID)
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await Task.sleep(for: .milliseconds(80))
        #expect(try await f.store.assets().isEmpty)
        let lateFile = try #require(f.output.latestFile)
        #expect(!FileManager.default.fileExists(atPath: lateFile.path))
        #expect(f.module.captureSelection == .region && f.controller.isActive && f.module.expanded)
        // The same callback used by the selection panel's Escape receiver updates the host.
        f.controller.cancel()
        #expect(f.module.captureSelection == nil && !f.module.expanded)
        await f.close()
    }

    @Test func stopInCompletionCallbackWaitsForTheAlreadyAcceptedScreenshot() async throws {
        let f = try CaptureFixture(); try await f.open()
        let accept = try #require(f.controller.onCapture)
        var stoppedAtCompletion = false
        f.controller.onCapture = { capture in
            accept(capture)
            // Stop before the import Task can begin. The real controller has
            // completed and delivered the PNG, so it must remain user data.
            f.module.stop()
            stoppedAtCompletion = true
        }
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { stoppedAtCompletion }
        await f.module.finishStopping()
        let saved = try await f.store.assets(includeUsed: true)
        #expect(saved.count == 1)
        #expect(saved.first?.image.pixelWidth == 40 && saved.first?.image.pixelHeight == 20)
        #expect(!f.module.active && !f.module.captureSessionActive)
        await f.close()
    }

    @Test func completedScreenshotKeepsItsHandoffTimeBeforeImporterScheduling() async throws {
        let f = try CaptureFixture(); try await f.open()
        let accept = try #require(f.controller.onCapture)
        var handoff: ClosedRange<Date>?
        f.controller.onCapture = { capture in
            let before = Date()
            accept(capture)
            handoff = before...Date()
            // Keep this synchronous callback occupied briefly, so its importer
            // Task cannot supply a later first-seen time when it finally runs.
            Thread.sleep(forTimeInterval: 0.03)
        }
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { handoff != nil && !f.module.visibleIDs.isEmpty }
        let interval = try #require(handoff)
        let saved = try await f.store.assets(includeUsed: true)
        let row = try #require(saved.first)
        #expect(saved.count == 1 && row.image.capturedAt == nil)
        #expect(interval.contains(row.image.firstSeenAt))
        #expect(row.image.importedAt > interval.upperBound)
        await f.close()
    }

    @Test func lateImportFailureDoesNotHidePermissionNeededForTheNextCapture() async throws {
        let f = try CaptureFixture()
        var granted = true
        var issue: String?
        var permissionRequests = 0
        let owner = TrayOwner(store: f.store, root: f.root, adapter: NoCaptureAttachment(),
            policy: .init(), captureEntry: true, makeInteractiveCapture: { _ in f.controller },
            screenCaptureAccess: { granted }, pin: { throw CancellationError() },
            permission: { _, _ in .denied }, notify: {}, report: { issue = $0 })
        owner.captureIssueChanged = { issue = $0 }
        owner.capturePermissionRequired = { permissionRequests += 1 }
        owner.capture(.region)
        let handoff = try #require(f.controller.onCapture)
        f.controller.onCapture = { image in
            handoff(image)
            // Replace the output with a missing-file condition before the
            // importer runs. The next click occurs ahead of that old failure.
            try? FileManager.default.removeItem(at: image.sourceURL)
            granted = false
            owner.capture(.window, replacingPending: true)
        }
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"))
        try await until { permissionRequests == 1 && !owner.hasPendingWork }
        #expect(issue == "需要屏幕录制权限才能截图，可在 Nearpane 的权限引导中授权。")
        #expect(try await f.store.assets().isEmpty)

        // Once authorized, retrying enters a real new mode and clears the old
        // status without changing the user's default capture preference.
        granted = true
        owner.capture(.window)
        #expect(f.controller.isActive && f.controller.currentMode == .window && issue == nil)
        owner.cancelCapture()
        await f.close()
    }

    @Test func compactModeChangeAfterPermissionLossClosesTheOldSelectorAndCanRetry() async throws {
        var granted = true
        let f = try CaptureFixture(hostPermission: { granted })
        try await f.open()
        #expect(f.controller.isActive && f.module.captureSelection == .region)
        let originalSession = try #require(f.controller.activeSessionID)

        granted = false
        f.module.capture(.window)
        #expect(!f.controller.isActive && !f.module.captureSessionActive)
        #expect(f.module.captureSelection == nil && !f.module.expanded)
        #expect(f.module.issue?.contains("屏幕录制权限") == true)
        #expect(f.output.requests.isEmpty && f.module.defaultCapture == .region)

        granted = true
        f.module.capture(.window)
        #expect(f.controller.isActive && f.controller.activeSessionID != originalSession)
        #expect(f.module.captureSelection == .window && f.module.issue == nil)
        await f.close()
    }

    @Test func exitDuringCountdownPreventsExposureAndPreservesSavedDefault() async throws {
        let f = try CaptureFixture(); try await f.open()
        f.controller.updateOptions(.init(delay: 20))
        f.controller.submitSelection(f.target)
        try await until { if case .countdown = f.controller.state { true } else { false } }
        f.module.capture(.region)
        #expect(f.output.requests.isEmpty && !f.controller.isActive && !f.module.expanded)
        f.module.toggleMenu(); f.module.capture(.window)
        #expect(f.module.defaultCapture == .region && f.controller.currentMode == .window)
        f.module.collapseMenu()
        await f.close()
    }

    @Test func boardStartsSavedDefaultCancelsCountdownAndIgnoresStaleCallbacks() async throws {
        let f = try CaptureFixture()
        try f.module.start()
        await f.module.connect()
        f.module.startBoardCapture()
        #expect(f.module.captureSelection == .region && f.controller.isActive)
        let previousCancel = try #require(f.controller.onCancel)
        let previousState = try #require(f.controller.onStateChange)
        let previousError = try #require(f.controller.onError)
        f.controller.updateOptions(.init(delay: 20))
        f.controller.submitSelection(f.target)
        try await until { if case .countdown = f.controller.state { true } else { false } }
        f.module.pressBoardMode(.window)
        previousCancel()
        previousState(f.controller.state)
        previousError(.screenRecordingPermissionRequired)
        #expect(f.module.captureSelection == .window && f.controller.currentMode == .window)
        #expect(f.output.requests.isEmpty && f.module.issue == nil)
        #expect(f.module.defaultCapture == .region)
        f.module.pressBoardMode(.window)
        #expect(!f.controller.isActive && !f.module.captureSessionActive && !f.module.expanded)
        f.module.startBoardCapture()
        #expect(f.module.captureSelection == .region)
        f.module.endBoardCapture()
        f.module.pressBoardMode(.fullScreen)
        #expect(!f.controller.isActive && f.output.requests.isEmpty)
        await f.close()
    }

    @Test func switchingBoardModesInPlaceInvalidatesGesturesWithoutTakingAFullScreenShot() async throws {
        let f = try CaptureFixture()
        try f.module.start()
        await f.module.connect()
        f.module.startBoardCapture()
        let session = try #require(f.controller.activeSessionID)
        let oldCancel = try #require(f.controller.onCancel)
        let oldError = try #require(f.controller.onError)
        f.controller.pointerDown(at: CGPoint(x: 60, y: 70))
        f.controller.pointerDragged(to: CGPoint(x: 210, y: 190))
        f.module.pressBoardMode(.fullScreen)
        f.controller.pointerUp(at: CGPoint(x: 210, y: 190))
        oldCancel()
        oldError(.screenRecordingPermissionRequired)
        #expect(f.module.captureSelection == .fullScreen && f.module.issue == nil)
        for _ in 0..<5 {
            for mode in TrayCapture.menuCases {
                f.module.pressBoardMode(mode)
                #expect(f.controller.activeSessionID == session && f.module.captureSelection == mode)
                #expect(f.controller.currentMode == mode.mode)
            }
        }
        #expect(!f.controller.isCapturing && f.output.requests.isEmpty && f.output.cancellations == 0)
        #expect(f.module.defaultCapture == .region)
        f.controller.cancel()
        #expect(!f.module.captureSessionActive && f.module.captureSelection == nil)
        await f.close()
    }

    @Test func boardModeSwitchKeepsTheConfirmedShotAndSelectsTheNextMode() async throws {
        let f = try CaptureFixture()
        try f.module.start()
        await f.module.connect()
        f.module.startBoardCapture()
        let session = try #require(f.controller.activeSessionID)
        f.controller.pointerDown(at: CGPoint(x: 100, y: 200))
        f.controller.pointerDragged(to: CGPoint(x: 140, y: 220))
        f.controller.pointerUp(at: CGPoint(x: 140, y: 220))
        try await until { f.output.pending != nil }
        let confirmed = try #require(f.output.requests.first)
        #expect(confirmed.mode == .region)
        #expect(confirmed.target.rect == f.target.rect)

        f.module.pressBoardMode(.fullScreen)
        #expect(f.controller.activeSessionID == session && f.controller.isCapturing)
        #expect(f.output.cancellations == 0)
        #expect(f.module.captureSelection == .fullScreen && f.controller.currentMode == .fullScreen)
        #expect(f.output.requests.count == 1)
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        let completed = try #require(f.output.latestFile)
        try await until { !f.controller.isCapturing && f.module.rows.count == 1 }
        let kept = try #require(f.module.rows.first)
        let media = f.root.appendingPathComponent("media").appendingPathComponent(kept.image.fileName)
        let original = try Data(contentsOf: media)
        #expect(!FileManager.default.fileExists(atPath: completed.path))
        #expect(!original.isEmpty && original.count == kept.image.byteCount)
        #expect(try await f.store.assets().count == 1)

        // The following gesture uses the new mode. The same explicit X still
        // cancels a pending exposure and must not delete the earlier original.
        f.controller.pointerDown(at: CGPoint(x: 100, y: 200))
        f.controller.pointerUp(at: CGPoint(x: 100, y: 200))
        try await until { f.output.pending != nil }
        #expect(f.output.requests.last?.mode == .fullScreen)
        #expect(f.output.requests.last?.target.rect == f.display.frame)
        f.module.pressBoardMode(.fullScreen)
        #expect(!f.controller.isActive && f.output.cancellations == 1)
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        let cancelled = try #require(f.output.latestFile)
        try await until { !FileManager.default.fileExists(atPath: cancelled.path) }
        #expect(try Data(contentsOf: media) == original)
        #expect(!FileManager.default.fileExists(atPath: completed.path))
        #expect(try await f.store.assets().count == 1)
        #expect(f.module.defaultCapture == .region)
        await f.close()
    }

    @Test(arguments: [true, false])
    func firstCameraClickJoinsOpeningLibraryAndCanBeRetiredBeforeItOpens(cancel: Bool) async throws {
        let gate = AsyncStream<Void>.makeStream()
        let f = try CaptureFixture(defaultMode: .window, beforeOpen: {
            var signal = gate.stream.makeAsyncIterator()
            _ = await signal.next()
        })
        try f.module.start()
        f.module.startBoardCapture()
        try await until { f.module.connecting }
        if cancel { f.module.endBoardCapture() }
        gate.continuation.yield()
        try await until { f.module.connected && !f.module.connecting }
        if !cancel { try await until { f.module.captureSelection == .window } }
        #expect(f.controller.isActive == !cancel)
        #expect(f.module.captureSessionActive == !cancel)
        await f.close()
    }

    @Test func hidingTheLastSurfaceRetiresAnOpeningPressWithoutCancellingAnExposure() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let f = try CaptureFixture(defaultMode: .region, beforeOpen: {
            var signal = gate.stream.makeAsyncIterator()
            _ = await signal.next()
        })
        try f.module.start()
        f.module.startBoardCapture()
        try await until { f.module.connecting }
        #expect(f.module.blocksAutomaticBoardPresentation)
        f.module.surfaceHidden(true)
        #expect(!f.module.blocksAutomaticBoardPresentation)
        f.module.startBoardCapture()
        #expect(!f.module.blocksAutomaticBoardPresentation)
        f.module.surfaceHidden(false)
        gate.continuation.yield()
        try await until { f.module.connected && !f.module.connecting }
        #expect(!f.controller.isActive && f.module.captureSelection == nil)
        // A new *visible* click starts normally. The host's temporary
        // concealment during exposure must still deliver this original.
        f.module.startBoardCapture()
        #expect(f.module.captureSelection == .region)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        f.module.surfaceHidden(true)
        try f.output.finish(in: f.root.appendingPathComponent("captures"))
        try await until { f.module.rows.count == 1 }
        f.module.surfaceHidden(false)
        #expect(f.controller.isActive && f.module.captureSelection == .region)
        await f.close()
    }

    @Test func boardCaptureStaysContinuousAndImageClickAlsoRunsTheOriginalAction() async throws {
        let f = try CaptureFixture()
        try f.module.start()
        await f.module.connect()
        f.module.startBoardCapture()
        let session = try #require(f.controller.activeSessionID)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 1 }
        #expect(f.module.captureSelection == .region && f.controller.activeSessionID == session)
        let original = try #require(f.module.rows.first)
        let thumbnail = ThumbnailHit.HitView()
        thumbnail.configure(row: original, module: f.module)
        // With no attachment grant the same click must still request the
        // original permission guidance and preserve the already admitted file.
        #expect(!thumbnail.accessibilityPerformPress())
        #expect(!f.controller.isActive && f.module.captureSelection == nil)
        #expect(f.module.issue != nil && !f.module.mayAttach)
        let assets = try await f.store.assets()
        #expect(assets.count == 1 && assets.first?.image.sha256 == original.image.sha256)
        await f.close()
    }

    private final class CaptureDragSource: ThumbnailHit.HitView {
        var activeAtRegistration: Bool?
        override func startDragging(_ item: NSDraggingItem, event: NSEvent) {
            activeAtRegistration = module?.captureSessionActive
        }
    }

    @Test func draggingAnExistingImageEndsSelectionOnlyAfterNativeAdmission() async throws {
        let f = try CaptureFixture()
        try f.module.start()
        await f.module.connect()
        f.module.startBoardCapture()
        let session = try #require(f.controller.activeSessionID)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"))
        try await until { f.module.rows.count == 1 }
        let original = try #require(f.module.rows.first)
        let panel = NSPanel(contentRect: CGRect(x: 10_000, y: 10_000, width: 100, height: 60),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let hit = CaptureDragSource(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        panel.contentView = hit
        panel.orderFront(nil)
        defer { hit.abort(); _ = hit.finishDrag([]); panel.orderOut(nil); panel.close(); f.module.stop() }
        hit.configure(row: original, module: f.module)
        hit.mouseButtonIsDown = { true }
        hit.mouseReleaseCount = { 17 }
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 16),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        hit.mouseDown(with: try mouse(.leftMouseDown, x: 12))
        hit.mouseDragged(with: try mouse(.leftMouseDragged, x: 32))
        let read = try #require(hit.dragLoad)
        #expect(f.controller.activeSessionID == session && hit.activeAtRegistration == nil)
        hit.mouseUp(with: try mouse(.leftMouseUp, x: 32))
        await read.value
        try #require(hit.dragURL != nil)
        #expect(f.controller.activeSessionID == session && hit.activeAtRegistration == nil)
        hit.mouseDown(with: try mouse(.leftMouseDown, x: 12))
        hit.mouseDragged(with: try mouse(.leftMouseDragged, x: 32))
        #expect(hit.activeAtRegistration == true)
        #expect(!f.controller.isActive && !f.module.captureSessionActive && f.module.captureSelection == nil)
        #expect(f.module.dragOriginalInUse(original.id))
        f.module.startBoardCapture()
        let next = try #require(f.controller.activeSessionID)
        #expect(hit.finishDrag([]) == nil)
        #expect(!f.module.dragOriginalInUse(original.id) && f.controller.activeSessionID == next)
        #expect(try await f.store.asset(id: original.id)?.visibility == .visible)
        #expect(try await f.store.historySnapshot().allSatisfy { $0.operation == nil })
        await f.close()
    }

    @Test func selectingScreenshotDomainWaitsForTheExistingConnectionWithoutStartingCapture() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let entered = AsyncStream<Void>.makeStream()
        let f = try CaptureFixture(beforeOpen: {
            entered.continuation.yield()
            var release = gate.stream.makeAsyncIterator()
            _ = await release.next()
        })
        try f.module.start()
        let connecting = Task { await f.module.connect() }
        var signal = entered.stream.makeAsyncIterator()
        _ = await signal.next()
        var prepared = false
        let preparationStarted = AsyncStream<Void>.makeStream()
        let preparing = Task {
            preparationStarted.continuation.yield()
            await f.module.prepareCaptureDomain(); prepared = true
        }
        var preparationSignal = preparationStarted.stream.makeAsyncIterator()
        _ = await preparationSignal.next()
        #expect(f.module.connecting && !f.module.connected && !prepared)
        gate.continuation.yield()
        await preparing.value; await connecting.value
        #expect(prepared && f.module.connected && f.module.captureEntry)
        #expect(!f.controller.isActive && f.module.captureSelection == nil)
        await f.close()
    }

    @Test func dualSurfacePreparesCaptureControlsWithoutOpeningLegacyMenuOrStartingCapture() async throws {
        let f = try CaptureFixture()
        try f.module.start()
        await f.module.connect()
        #expect(f.module.connected && f.module.captureEntry)
        await f.module.prepareCaptureDomain()
        #expect(!f.module.expanded)
        #expect(f.module.captureSelection == nil)
        #expect(!f.controller.isActive)
        // Choosing a mode is the operation that starts the actual capture session.
        f.module.capture(.window)
        try await until { f.controller.isActive }
        #expect(f.module.captureSelection == .window)
        f.module.collapseMenu()
        #expect(!f.controller.isActive)
        #expect(!f.module.expanded)
        // The selected domain itself remains the capture surface; after a
        // cancelled session its mode controls remain immediately usable.
        f.module.capture(.region)
        try await until { f.controller.isActive && f.module.captureSelection == .region }
        f.module.collapseMenu()
        await f.close()
    }

    @Test func passiveScreenshotBoardRefitNeverClearsCurrentAttachmentFeedback() async throws {
        let f = try CaptureFixture()
        try await f.open()
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 1 }
        let original = try #require(f.module.rows.first)
        f.module.endBoardCapture()
        #expect(f.module.beginPress(original) == nil)
        let feedback = try #require(f.module.boardFeedback)
        for _ in 0..<2 {
            await f.module.prepareCaptureDomain()
            #expect(f.module.boardFeedback == feedback)
            #expect(!f.module.captureSessionActive)
        }
        await f.close()
    }

    @Test func passiveDismissalAndExpiryKeepTheActiveCancelTarget() async throws {
        let f = try CaptureFixture(); try await f.open()
        f.module.dismissCaptureMenuIfIdle()
        #expect(f.module.expanded && f.controller.isActive)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"))
        try await until { !f.module.visibleIDs.isEmpty }
        let id = try #require(f.module.visibleIDs.first)
        let row = try #require(try await f.store.asset(id: id))
        let ticket = try await f.store.beginTraySelection(assetID: id, expectedRevision: row.visibilityRevision, fromHistory: false)
        await f.store.endTraySelection(ticket)
        await f.module.refresh()
        // Using a screenshot no longer removes or reorders it. It becomes
        // overflow only at its original deadline, with the selector still active.
        #expect(f.module.visibleIDs == [id])
        #expect(!f.module.hasRecentHistory)
        let session = f.controller.activeSessionID
        f.module.dismissCaptureMenuIfIdle()
        f.module.visibilityNow = { Date().addingTimeInterval(3600) }
        f.module.recomputeVisibleScreenshots()
        #expect(f.module.visibleIDs.isEmpty && f.module.hasRecentHistory)
        #expect(f.controller.activeSessionID == session && f.controller.isActive)
        #expect(f.module.expanded && f.module.captureSelection == .region)
        #expect(f.module.slots.contains(.camera))
        f.module.capture(.region)
        #expect(!f.controller.isActive && !f.module.expanded)
        await f.close()
    }

    @Test func imageOnlyBoardOffersExpiredHistoryWhileTheSelectorOwnsCancellation() async throws {
        let f = try CaptureFixture()
        try f.module.start(); await f.module.connect()
        f.module.startBoardCapture()
        let session = try #require(f.controller.activeSessionID)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        try f.output.finish(in: f.root.appendingPathComponent("captures"))
        try await until { !f.module.visibleIDs.isEmpty }
        f.module.visibilityNow = { Date().addingTimeInterval(3600) }
        f.module.recomputeVisibleScreenshots()
        try #require(f.module.visibleIDs.isEmpty && f.module.hasRecentHistory)
        let panel = NSPanel(contentRect: CGRect(x: 10_000, y: 10_000, width: 240, height: 76),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: TraySurface(f.module, left: true, settings: .init(), imagesOnly: true)
            .frame(width: 240, height: 76))
        panel.contentView = view
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.close(); f.module.stop() }

        func scroll(in view: NSView) -> TrayWarehouseScroll.CaptureAwareScrollView? {
            if let matched = view as? TrayWarehouseScroll.CaptureAwareScrollView { return matched }
            return view.subviews.lazy.compactMap { scroll(in: $0) }.first
        }
        try await until {
            view.layoutSubtreeIfNeeded()
            return scroll(in: view)?.historyButton.isHidden == false
        }
        let button = try #require(scroll(in: view)?.historyButton)
        button.performClick(nil)
        try await until { f.module.browsingWarehouse && button.isHidden }
        #expect(f.controller.activeSessionID == session && f.module.captureSelection == .region)
        #expect(f.module.visibleIDs.isEmpty && f.module.imageSlots.count == 1)
        f.module.endBoardCapture()
        await f.close()
    }

    @Test func reservedVoiceKeyDoesNotObscureAnyCaptureTarget() throws {
        for count in 4...7 {
            for camera in 0..<count {
                for voice in 0..<count where voice != camera {
                    let grid = WorkbenchButtonGrid(count: count, horizontal: false, thickness: Double(count * 58 + 8), captureIndex: camera)
                    for launch in TrayCapture.menuCases {
                        let keys = TrayCaptureModeBoard.keys(grid: grid, launch: launch, reservedSlot: voice)
                        #expect(keys.count == 3)
                        #expect(!keys.contains { $0.frame == grid.frames[voice] })
                        #expect(keys.first { $0.id == launch }?.frame == grid.frames[camera])
                    }
                }
            }
        }
    }

    @Test func shortRailCancelStaysUnderTheCameraForEveryLaunchMode() throws {
        for width in [68.0, 188, 220, 240, 280, 320] {
            for height in [124.0, 182, 240, 298] {
                for count in 1...2 {
                    let idle = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68,
                        transposedLength: width, railViewportHeight: height)
                    for camera in 0..<count {
                        let active = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68,
                            captureIndex: camera, transposedLength: width, railViewportHeight: height)
                        let old = idle.frames[camera]
                        let initialPage = min(idle.height - height, max(0, old.y - idle.scrollInset(in: height)))
                        for launch in TrayCapture.menuCases {
                            let keys = TrayCaptureModeBoard.keys(grid: active, launch: launch)
                            let cancel = try #require(keys.first { $0.id == launch })
                            let frame = cancel.frame
                            // Same top anchor and clipping limits as DomainButtonBoard.
                            let page = min(active.height - height, max(0, frame.y - active.scrollInset(in: height)))
                            if height == 124 {
                                #expect(frame.width == 36 && frame.height == 36 && active.height == 124)
                                #expect(keys.allSatisfy { $0.frame.y >= 0 && $0.frame.y + $0.frame.height <= height })
                            } else if height >= 240 || count == 1 {
                                #expect(frame.x == old.x)
                                #expect(frame.y - page == old.y - initialPage)
                            }
                            #expect(frame.y - page >= 0 && frame.y + frame.height - page <= height)
                            #expect(cancel.symbol(selected: launch) == "xmark")
                        }
                    }
                }
            }
        }
        let ordinary = WorkbenchButtonGrid(count: 1, horizontal: false, thickness: 68,
            transposedLength: 240, railViewportHeight: 124)
        #expect(ordinary.frames[0].y + 28 == 62)
    }

    @Test func captureBoardUsesExactlyThreeWholeKeysAndCoversOnlyTheSelectedSymbol() throws {
        for width in [WorkbenchViewport.columnWidth, 68.0, 160, 220, 240, 420] {
            for count in 1...5 {
                for camera in 0..<count {
                    let grid = WorkbenchButtonGrid(count: count, horizontal: width == 160,
                                                   thickness: width, captureIndex: camera)
                    let anchor = try #require(grid.captureSlot)
                    for launch in TrayCapture.menuCases {
                        let keys = TrayCaptureModeBoard.keys(grid: grid, launch: launch)
                        #expect(Set(keys.map(\.id)) == Set(TrayCapture.menuCases))
                        #expect(keys.count == 3)
                        #expect(keys.first(where: { $0.id == launch })?.frame == grid.frames[anchor])
                        let side = width == 160 ? 36.0 : 56.0
                        #expect(keys.allSatisfy { $0.frame.width == side && $0.frame.height == side })
                        for choice in TrayCapture.menuCases {
                            #expect(keys.filter { $0.symbol(selected: choice) == "xmark" }.map(\.id) == [choice])
                            #expect(keys.allSatisfy { $0.id == choice || $0.symbol(selected: choice) == $0.id.symbol })
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: [CGSize(width: 240, height: 68), CGSize(width: 68, height: 240), CGSize(width: 68, height: 124)])
    func wholeBoardReplacesTheSelectedModeWithAFullSizeCancelTarget(board: CGSize) async throws {
        let f = try CaptureFixture(defaultMode: .window)
        try f.module.start()
        await f.module.connect()
        f.module.startBoardCapture()
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000)
            : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let vertical = board.height > board.width
        let compact = board.height == 124
        let grid = WorkbenchButtonGrid(count: compact ? 2 : 3, horizontal: vertical,
            thickness: max(board.width, board.height), captureIndex: compact ? 0 : 1)
        let side: CGFloat = compact ? 36 : 56
        #expect(CGSize(width: grid.width, height: grid.height) == board)
        let size = CGSize(width: grid.width + 248, height: max(grid.height, 144))
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        let view = NSHostingView(rootView: HStack(alignment: .top, spacing: 8) {
            TrayCaptureModeBoard(module: f.module, grid: grid)
            TraySurface(f.module, left: true, settings: .init(), imagesOnly: true)
                .frame(width: 240, height: 144)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .environment(\.accessibilityEnabled, true)
        .transaction { $0.disablesAnimations = vertical })
        panel.contentView = view
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.close(); f.module.stop() }

        // The camera starts in the first compact slot or the middle regular
        // slot. Move the cover through all three keys without reordering them.
        let order: [TrayCapture] = compact ? [.window, .region, .fullScreen] : [.region, .window, .fullScreen]
        for (index, mode) in TrayCapture.menuCases.enumerated() {
            let position = try #require(order.firstIndex(of: mode))
            let expected = grid.frames[position]
            let id = "tray-capture-mode-" + String(describing: mode)
            if index > 0 {
                let button = try #require(Self.accessibilityNode(id, in: panel))
                #expect(Self.accessibilityPress(button))
            }
            try await until("moving the cancel cover between full-size mode keys", diagnostics: {
                let cover = Self.accessibilityNode("tray-capture-cancel", in: panel)
                let frame = cover.map(Self.accessibilityFrame)
                return "selection=\(String(describing: f.module.captureSelection)) active=\(f.module.captureSessionActive) " +
                    "controller=\(f.controller.currentMode) level=\(panel.level.rawValue) " +
                    "frame=\(String(describing: frame)) panel=\(panel.frame)"
            }) {
                view.layoutSubtreeIfNeeded()
                guard let cancel = Self.accessibilityNode("tray-capture-cancel", in: panel) else { return false }
                let frame = Self.accessibilityFrame(cancel)
                return abs(frame.width - side) < 1 && abs(frame.height - side) < 1
                    && panel.frame.contains(frame)
                    && abs(panel.frame.maxY - frame.maxY - expected.y) < 1
                    && abs(frame.minX - panel.frame.minX - expected.x) < 1
                    && f.module.captureSelection != nil
                    && f.controller.isActive
                    && panel.level == InteractiveScreenshotController.controlsWindowLevel
            }
            let activeCover = try #require(Self.accessibilityNode("tray-capture-cancel", in: panel))
            let frame = Self.accessibilityFrame(activeCover)
            let title = try #require(Self.objectValue(activeCover, "accessibilityLabel") as? String)
            #expect(title == "退出截图")
            #expect(Self.objectValue(activeCover, "accessibilityValue") as? String == mode.label)
            #expect(Self.accessibilityNode(id, in: panel) == nil)
            #expect(Self.accessibilityNode("tray-camera-entry", in: panel) == nil)
            #expect(Self.accessibilityNode("screenshot-capture-controls", in: panel) == nil)
            #expect(f.controller.currentMode == mode.mode && f.module.captureSelection == mode)
            #expect(f.module.defaultCapture == .window && f.output.requests.isEmpty)
            #expect(f.module.boardCaptureDefault == .window)
            let local = view.convert(panel.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)), from: nil)
            #expect(view.hitTest(local) != nil)
            for other in TrayCapture.menuCases where other != mode {
                let otherID = "tray-capture-mode-" + String(describing: other)
                let otherButton = try #require(Self.accessibilityNode(otherID, in: panel))
                let otherFrame = Self.accessibilityFrame(otherButton)
                #expect(abs(otherFrame.width - side) < 1 && abs(otherFrame.height - side) < 1)
                #expect(!otherFrame.intersects(frame))
                #expect(Self.objectValue(otherButton, "accessibilityLabel") as? String == other.label)
                #expect((Self.objectValue(otherButton, "accessibilityHelp") as? String ?? "").isEmpty)
            }
            #expect(!Self.accessibilityNodes(in: panel).contains { node in
                Self.objectValue(node, "accessibilityRole") as? String == "AXStaticText" &&
                TrayCapture.menuCases.contains { action in
                    Self.objectValue(node, "accessibilityLabel") as? String == action.label
                }
            })
        }
        let cancel = try #require(Self.accessibilityNode("tray-capture-cancel", in: panel))
        #expect(Self.accessibilityPress(cancel))
        try await until("releasing whole-board capture controls") { panel.level == .floating }
        #expect(!f.controller.isActive && f.output.requests.isEmpty)
        #expect(!panel.isKeyWindow && !panel.isMainWindow)
        await f.close()
    }

    @Test(arguments: [CGSize(width: 96, height: 72), CGSize(width: 114, height: 44), CGSize(width: 228, height: 44)])
    func cancelControlIsReachableInTheNativeBoardAndRestoresItsWindowLevel(size: CGSize) async throws {
        let f = try CaptureFixture(); try await f.open()
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.level = .floating
        let view = NSHostingView(rootView: CaptureReviewSurface(module: f.module, size: size))
        view.appearance = NSAppearance(named: .aqua)
        panel.contentView = view; panel.orderFront(nil)
        defer { f.module.stop(); panel.orderOut(nil); panel.close() }
        func diagnostic() -> String {
            let ids = Self.accessibilityNodes(in: panel).compactMap {
                Self.objectValue($0, "accessibilityIdentifier") as? String
            }
            return "level=\(panel.level.rawValue), expected=\(InteractiveScreenshotController.controlsWindowLevel.rawValue), "
                + "selection=\(String(describing: f.module.captureSelection)), active=\(f.controller.isActive), "
                + "expanded=\(f.module.expanded), identifiers=\(ids)"
        }
        view.layoutSubtreeIfNeeded()
        let dimension = "\(Int(size.width))x\(Int(size.height))"
        try await render(view, name: "capture-controls-default-started-" + dimension)
        try await until("raising capture controls above selection", diagnostics: diagnostic) {
            view.layoutSubtreeIfNeeded(); return panel.level == InteractiveScreenshotController.controlsWindowLevel
        }
        try await render(view, name: "capture-controls-region-cancel-" + dimension)
        f.module.capture(.window)
        try await render(view, name: "capture-controls-window-cancel-" + dimension)
        var cancel: NSObject?
        try await until("publishing the switched X accessibility target", diagnostics: diagnostic) {
            cancel = Self.accessibilityNode("tray-capture-cancel", in: panel)
            return cancel != nil && Self.accessibilityNode("tray-capture-mode-region", in: panel) != nil
        }
        let control = try #require(cancel)
        let frame = Self.accessibilityFrame(control)
        #expect(frame.width >= 26 && frame.height >= 26 && panel.frame.contains(frame))
        let local = view.convert(panel.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)), from: nil)
        #expect(view.hitTest(local) != nil)
        #expect(Self.accessibilityPress(control))
        try await until("restoring the original floating level after X", diagnostics: diagnostic) {
            view.layoutSubtreeIfNeeded(); return panel.level == .floating
        }
        #expect(!f.controller.isActive && f.module.captureSelection == nil && !f.module.expanded)
        #expect(!panel.isKeyWindow && !panel.isMainWindow)
        await f.close()
    }

    @Test func overlappingBoardAndRailMountsShareTheOriginalPanelLevelUntilBothDetach() {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(x: 10_000, y: 10_000, width: 240, height: 144),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.level = .floating
        let content = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: 144))
        panel.contentView = content
        defer { panel.close() }
        let board = CaptureControlWindowView(), rail = CaptureControlWindowView()
        content.addSubview(board); board.setActive(true)
        content.addSubview(rail); rail.setActive(true)
        #expect(panel.level == InteractiveScreenshotController.controlsWindowLevel)
        board.restore(); board.removeFromSuperview()
        #expect(panel.level == InteractiveScreenshotController.controlsWindowLevel)
        // Repeated SwiftUI updates do not acquire extra leases.
        rail.setActive(true); rail.setActive(true)
        rail.restore(); rail.removeFromSuperview()
        #expect(panel.level == .floating)
        // The reverse transition can dismantle the rail after the new board mounts.
        content.addSubview(rail); rail.setActive(true)
        content.addSubview(board); board.setActive(true)
        rail.restore(); rail.removeFromSuperview()
        #expect(panel.level == InteractiveScreenshotController.controlsWindowLevel)
        board.restore(); board.removeFromSuperview()
        #expect(panel.level == .floating)
    }

    @Test(arguments: [false, true])
    func selectedWindowIsResolvedAtExposureWithoutSubstitutingTheNewFrontWindow(cancelBeforeExposure: Bool) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-window-exposure-" + UUID().uuidString)
        let right = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        let left = InteractiveScreenshotDisplay(id: 2, frame: CGRect(x: -1280, y: 400, width: 1280, height: 800),
            quartzFrame: CGRect(x: -1280, y: -300, width: 1280, height: 800), scale: 1)
        let original = InteractiveScreenshotWindow(id: 41, ownerPID: 2026,
            rect: CGRect(x: 200, y: 250, width: 400, height: 240))
        let moved = InteractiveScreenshotWindow(id: 41, ownerPID: 2026,
            rect: CGRect(x: -600, y: 600, width: 420, height: 250))
        let replacementAtPointer = InteractiveScreenshotWindow(id: 42, ownerPID: 2026, rect: original.rect)
        var windows = [original]
        let output = CaptureFixtureOutput(); output.excludesHostWindows = true
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: CaptureFixturePermission(), capturer: output, displays: { [right, left] },
            windows: { windows }, presentsPanels: false)
        var captures: [InteractiveScreenshotCapture] = []
        var exposureReached = false
        controller.onCapture = { captures.append($0) }
        controller.onStateChange = { [weak controller] state in
            guard state == .capturing(.window), let controller else { return }
            exposureReached = true
            // The selected native window moves after the click has confirmed
            // its identity, before the backend is called. Another window of
            // the same app now occupies the old pointer location.
            windows = [replacementAtPointer, moved]
            if cancelBeforeExposure {
                controller.cancel()
                controller.start(mode: .region)
            }
        }
        controller.start(mode: .window)
        let originalSession = try #require(controller.activeSessionID)
        defer {
            controller.cancel()
            if let pending = output.pending { output.pending = nil; pending.resume(throwing: CancellationError()) }
            try? FileManager.default.removeItem(at: root)
        }
        controller.pointerDown(at: CGPoint(x: 300, y: 300))
        controller.pointerUp(at: CGPoint(x: 300, y: 300))
        try await until { exposureReached }
        if cancelBeforeExposure {
            #expect(output.requests.isEmpty && captures.isEmpty)
            #expect(controller.activeSessionID != originalSession && controller.currentMode == .region)
            #expect(controller.isActive && !controller.isCapturing)
            return
        }
        try await until { output.pending != nil }
        let request = try #require(output.requests.first)
        #expect(request.target.window == moved && request.target.rect == moved.rect)
        #expect(request.target.quartzRect == CGRect(x: -600, y: 50, width: 420, height: 250))
        #expect(request.target.displays == [left] && request.target.topology == [right, left])
        #expect(request.sessionID == originalSession && request.mode == .window)
        try output.finish(in: root, provisional: true)
        try await until { captures.count == 1 }
        let captured = try #require(captures.first)
        #expect(captured.rect == moved.rect && captured.windowID == moved.id)
        #expect(captured.displayID == left.id && captured.displayIDs == [left.id])
        #expect(controller.isActive && !controller.isCapturing && controller.activeSessionID == originalSession)
    }

    @Test func windowMovementKeepsItsIdentityAndUsesItsCurrentBounds() async throws {
        let initial = InteractiveScreenshotWindow(id: 41, ownerPID: 2026, rect: CGRect(x: 100, y: 200, width: 400, height: 240))
        var windows = [initial]
        let f = try CaptureFixture(defaultMode: .window, windows: { windows })
        try await f.open()
        f.controller.pointerDown(at: CGPoint(x: 200, y: 300))
        let moved = InteractiveScreenshotWindow(id: 41, ownerPID: 2026, rect: CGRect(x: 102, y: 202, width: 420, height: 250))
        windows = [moved]
        f.controller.pointerUp(at: CGPoint(x: 200, y: 300))
        try await until { f.output.pending != nil }
        #expect(f.output.requests.first?.target.window == moved)
        windows = [.init(id: 41, ownerPID: 2026, rect: CGRect(x: 104, y: 204, width: 420, height: 250))]
        try f.output.finish(in: #require(f.output.outputDirectory))
        try await until { f.module.rows.count == 1 }
        #expect(f.controller.isActive && f.module.captureSelection == .window)
        await f.close()
    }

    @Test func closingTheSelectedWindowAfterExposureKeepsItsCompletedOriginal() async throws {
        let original = InteractiveScreenshotWindow(id: 41, ownerPID: 2026,
            rect: CGRect(x: 100, y: 200, width: 400, height: 240))
        var windows = [original]
        let f = try CaptureFixture(defaultMode: .window, windows: { windows })
        try await f.open()
        f.controller.pointerDown(at: CGPoint(x: 200, y: 300))
        f.controller.pointerUp(at: CGPoint(x: 200, y: 300))
        try await until { f.output.pending != nil }
        #expect(f.output.requests.first?.target.window == original)
        // The selected window closes after the backend has obtained its pixels.
        // Its absence is not a wrong-target witness and must not lose the PNG.
        windows = []
        try f.output.finish(in: f.root.appendingPathComponent("captures"), provisional: true)
        try await until { f.module.rows.count == 1 }
        let row = try #require(f.module.rows.first)
        #expect(row.image.pixelWidth == 40 && row.image.pixelHeight == 20)
        let source = try #require(f.output.latestFile)
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(await ScreenshotArchiveMedia.shared.originalBytes(row.image, root: f.root) != nil)
        #expect(f.controller.isActive && f.module.captureSelection == .window)
        #expect(f.module.issue == nil)
        await f.close()
    }

    @Test func overlappingWindowsOfOneAppNeverSubstituteAChangedFrontWindow() async throws {
        let first = InteractiveScreenshotWindow(id: 41, ownerPID: 2026, rect: CGRect(x: 100, y: 200, width: 400, height: 240))
        let second = InteractiveScreenshotWindow(id: 42, ownerPID: 2026, rect: CGRect(x: 250, y: 100, width: 400, height: 260))
        var windows = [first, second]
        let f = try CaptureFixture(defaultMode: .window, windows: { windows })
        try await f.open()
        f.controller.pointerDown(at: CGPoint(x: 300, y: 250))
        windows = [second, first]
        f.controller.pointerUp(at: CGPoint(x: 300, y: 250))
        #expect(f.output.requests.isEmpty)
        f.controller.pointerDown(at: CGPoint(x: 550, y: 150))
        f.controller.pointerUp(at: CGPoint(x: 550, y: 150))
        try await until { f.output.pending != nil }
        #expect(f.output.requests.first?.target.window?.id == second.id)
        try f.output.finish(in: #require(f.output.outputDirectory))
        try await until { f.module.rows.count == 1 }
        await f.close()
    }

    @Test func windowIDReusedByAnotherProcessCannotAdmitALateImage() async throws {
        var windows = [InteractiveScreenshotWindow(id: 41, ownerPID: 2026, rect: CGRect(x: 100, y: 200, width: 400, height: 240))]
        let f = try CaptureFixture(defaultMode: .window, windows: { windows })
        try await f.open()
        f.controller.pointerDown(at: CGPoint(x: 200, y: 300))
        f.controller.pointerUp(at: CGPoint(x: 200, y: 300))
        try await until { f.output.pending != nil }
        windows = [.init(id: 41, ownerPID: 9090, rect: windows[0].rect)]
        try f.output.finish(in: #require(f.output.outputDirectory))
        try await until { f.module.issue != nil }
        #expect(f.module.issue == InteractiveScreenshotError.selectedWindowUnavailable.localizedDescription)
        let persisted = try await f.store.assets(includeUsed: true)
        #expect(f.module.rows.isEmpty && persisted.isEmpty)
        await f.close()
    }

    /// Optional native component evidence. This renders only the test's actual
    /// NSHostingView; it is not a WindowServer screenshot or desktop capture.
    private func render(_ view: NSView, name: String) async throws {
        guard let path = ProcessInfo.processInfo.environment["NEARPANE_CAPTURE_REVIEW_DIR"] else { return }
        try await Task.sleep(for: .milliseconds(100))
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(name + ".png"))
    }

    private static func objectValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }
    // Shared by the archive continuity test; each lookup remains scoped to its
    // actual native window, with no global AX or model-action fallback.
    static func accessibilityNode(_ identifier: String, in panel: NSWindow) -> NSObject? {
        accessibilityNodes(in: panel).first { objectValue($0, "accessibilityIdentifier") as? String == identifier }
    }
    private static func accessibilityNodes(in panel: NSWindow) -> [NSObject] {
        var queue: [NSObject] = [panel]
        if let view = panel.contentView { queue.append(view) }
        var seen = Set<ObjectIdentifier>()
        var result: [NSObject] = []
        while let object = queue.popLast(), seen.count < 500 {
            guard seen.insert(ObjectIdentifier(object)).inserted else { continue }
            result.append(object)
            if let view = object as? NSView { queue.append(contentsOf: view.subviews) }
            for name in ["accessibilityChildren", "accessibilityContents", "accessibilityChildrenInNavigationOrder"] {
                queue.append(contentsOf: (objectValue(object, name) as? [NSObject] ?? []).prefix(100))
            }
        }
        return result
    }
    static func accessibilityFrame(_ object: NSObject) -> CGRect {
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .null }
        typealias Getter = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(object.method(for: selector), to: Getter.self)(object, selector)
    }
    static func accessibilityPress(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}
