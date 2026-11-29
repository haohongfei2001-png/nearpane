import AppKit
import SwiftUI
import Testing
import ImageIO
import UniformTypeIdentifiers
import RiftletCore
@testable import RiftletCapture
@testable import NearpaneTray

@MainActor private final class CaptureFixturePermission: InteractiveScreenshotPermissionChecking {
    func hasAccess() -> Bool { true }
    func requestAccess() -> Bool { Issue.record("Fixture requested system permission"); return false }
}

/// Only the operating-system output is substituted. Session identity, mode
/// changes, countdown, cancellation and completion use the pinned real controller.
@MainActor private final class CaptureFixtureOutput: InteractiveScreenshotCapturing {
    var pending: CheckedContinuation<InteractiveScreenshotFile, any Error>?
    var requests: [InteractiveScreenshotRequest] = []
    var cancellations = 0
    func capture(_ request: InteractiveScreenshotRequest, outputDirectory: URL) async throws -> InteractiveScreenshotFile {
        requests.append(request)
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    func cancel() { cancellations += 1 }
    func finish(in directory: URL) throws {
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
        continuation.resume(returning: .init(sourceURL: file, data: try Data(contentsOf: file),
            pixelWidth: 40, pixelHeight: 20, hasSystemScreenshotMetadata: false))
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
    init() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-capture-" + UUID().uuidString)
        let output = CaptureFixtureOutput()
        let display = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 1)
        self.root = root; self.output = output; self.display = display
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"))
        self.store = store
        let controller = InteractiveScreenshotController(outputDirectory: root.appendingPathComponent("captures"),
            permission: CaptureFixturePermission(), capturer: output, displays: { [display] }, windows: { [] }, presentsPanels: false)
        self.controller = controller
        module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: NoCaptureAttachment(), policy: .init(), captureEntry: true,
                defaultMode: .region, makeInteractiveCapture: { _ in controller },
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

@MainActor @Suite(.serialized)
struct TrayCaptureSessionTests {
    private func until(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready())
    }

    @Test func activeCoverFollowsNextModeWithoutChangingPendingShotOrFixedSlots() async throws {
        let f = try CaptureFixture(); try await f.open()
        let slots = f.module.menuOrder
        #expect(slots == [.region, .window, .fullScreen, .defaultMode])
        f.module.capture(.region)
        f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        let request = try #require(f.controller.presentationSnapshot)
        f.module.capture(.fullScreen)
        #expect(f.module.captureSelection == .fullScreen)
        #expect(f.controller.presentationSnapshot?.requestID == request.requestID)
        #expect(f.controller.presentationSnapshot?.confirmedMode == .region)
        #expect(f.controller.presentationSnapshot?.nextMode == .fullScreen)
        #expect(f.module.menuOrder == slots && f.module.expanded)
        try f.output.finish(in: f.root.appendingPathComponent("captures"))
        try await until { !f.module.visibleIDs.isEmpty }
        #expect(f.module.visibleIDs.count == 1 && f.controller.isActive && f.module.expanded)
        f.module.capture(.fullScreen) // The selected physical button is now Exit.
        #expect(!f.controller.isActive && f.module.captureSelection == nil && !f.module.expanded)
        #expect(try await f.store.assets().count == 1)
        await f.close()
    }

    @Test func cancelDiscardsLateOutputWithoutEndingTheNextSession() async throws {
        let f = try CaptureFixture(); try await f.open()
        f.module.capture(.region); f.controller.submitSelection(f.target)
        try await until { f.output.pending != nil }
        let oldID = f.controller.activeSessionID
        f.module.collapseMenu()
        #expect(!f.controller.isActive && f.output.cancellations == 1)
        f.module.toggleMenu(); f.module.capture(.defaultMode)
        #expect(f.controller.currentMode == .region && f.controller.activeSessionID != oldID)
        try f.output.finish(in: f.root.appendingPathComponent("captures"))
        try await Task.sleep(for: .milliseconds(80))
        #expect(try await f.store.assets().isEmpty)
        #expect(f.module.captureSelection == .defaultMode && f.controller.isActive && f.module.expanded)
        // The same callback used by the selection panel's Escape receiver updates the host.
        f.controller.cancel()
        #expect(f.module.captureSelection == nil && !f.module.expanded)
        await f.close()
    }

    @Test func exitDuringCountdownPreventsExposureAndPreservesSavedDefault() async throws {
        let f = try CaptureFixture(); try await f.open()
        f.module.capture(.defaultMode)
        f.controller.updateOptions(.init(delay: 20))
        f.controller.submitSelection(f.target)
        try await until { if case .countdown = f.controller.state { true } else { false } }
        f.module.capture(.defaultMode)
        #expect(f.output.requests.isEmpty && !f.controller.isActive && !f.module.expanded)
        f.module.toggleMenu(); f.module.capture(.window)
        #expect(f.module.defaultCapture == .region && f.controller.currentMode == .window)
        f.module.collapseMenu()
        await f.close()
    }

    @Test func cancelControlIsReachableInTheNativeBoardAndRestoresItsWindowLevel() async throws {
        let f = try CaptureFixture(); try await f.open()
        let size = CGSize(width: 96, height: 72)
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; panel.level = .floating
        let view = NSHostingView(rootView: TrayCaptureControls(module: f.module, cell: size)
            .background { TrayCaptureWindowLevel(active: f.module.captureSelection != nil) }
            .environment(\.accessibilityEnabled, true).environment(\.accessibilityReduceMotion, true))
        panel.contentView = view; panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.close() }
        view.layoutSubtreeIfNeeded()
        f.module.capture(.region)
        try await until { view.layoutSubtreeIfNeeded(); return panel.level == InteractiveScreenshotController.controlsWindowLevel }
        var cancel: NSObject?
        try await until {
            cancel = Self.accessibilityNode("tray-capture-cancel", in: panel)
            return cancel != nil
        }
        let control = try #require(cancel)
        let frame = Self.accessibilityFrame(control)
        #expect(frame.width >= 26 && frame.height >= 26 && panel.frame.contains(frame))
        let local = view.convert(panel.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY)), from: nil)
        #expect(view.hitTest(local) != nil)
        #expect(Self.accessibilityPress(control))
        try await until { view.layoutSubtreeIfNeeded(); return panel.level == .floating }
        #expect(!f.controller.isActive && f.module.captureSelection == nil && !f.module.expanded)
        #expect(!panel.isKeyWindow && !panel.isMainWindow)
        await f.close()
    }

    private static func objectValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }
    private static func accessibilityNode(_ identifier: String, in panel: NSPanel) -> NSObject? {
        var queue: [NSObject] = [panel]
        if let view = panel.contentView { queue.append(view) }
        var seen = Set<ObjectIdentifier>()
        while let object = queue.popLast(), seen.count < 500 {
            guard seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if objectValue(object, "accessibilityIdentifier") as? String == identifier { return object }
            if let view = object as? NSView { queue.append(contentsOf: view.subviews) }
            for name in ["accessibilityChildren", "accessibilityContents", "accessibilityChildrenInNavigationOrder"] {
                queue.append(contentsOf: (objectValue(object, name) as? [NSObject] ?? []).prefix(100))
            }
        }
        return nil
    }
    private static func accessibilityFrame(_ object: NSObject) -> CGRect {
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .null }
        typealias Getter = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(object.method(for: selector), to: Getter.self)(object, selector)
    }
    private static func accessibilityPress(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}
