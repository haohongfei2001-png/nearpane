import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import RiftletCore
import Testing
@testable import NearpaneTray

@MainActor
struct TrayThumbnailTests {
    @Test(arguments: [(20, 340), (340, 20), (200, 100)])
    func screenshotCellKeepsItsWholeNativeTargetOutsideTheFittedImage(width: Int, height: Int) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-cell-hit-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let file = media.appendingPathComponent("original.png")
        let pixels = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        pixels.setFillColor(CGColor(gray: 0.45, alpha: 1))
        pixels.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let image = try #require(pixels.makeImage())
        let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        try #require(CGImageDestinationFinalize(writer))
        let bytes = try Data(contentsOf: file)
        let row = try await store.importAsset(.init(sourceKey: "cell-hit", fileName: "original.png",
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(bytes.count), pixelWidth: width, pixelHeight: height, mediaType: "image/png", origin: .synthetic))
        var targetRequests = 0
        let module = TrayModule(productAttachments: true) { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { targetRequests += 1; return Task { throw CancellationError() } },
                permission: { _, _ in .granted }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        defer { module.stop() }
        let window = NSWindow(contentRect: NSRect(x: 10_000, y: 10_000, width: 240, height: 200),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        let hosting = NSHostingView(rootView: TraySurface(module, left: false, settings: .init(), showsCaptureControls: true)
            .frame(width: 240, height: 200))
        window.contentView = hosting
        window.orderFront(nil)
        func findHit(_ view: NSView) -> ThumbnailHit.HitView? {
            if let hit = view as? ThumbnailHit.HitView, hit.row?.id == row.id { return hit }
            for child in view.subviews { if let hit = findHit(child) { return hit } }
            return nil
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while findHit(hosting) == nil, ContinuousClock.now < deadline {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        hosting.layoutSubtreeIfNeeded()
        let hit = try #require(findHit(hosting))
        #expect(hit.bounds.width >= 100 && hit.bounds.width <= 120)
        #expect(abs(hit.bounds.height - 63) < 0.5)
        #expect(abs(hit.imageFrame.width / hit.imageFrame.height - CGFloat(width) / CGFloat(height)) < 0.001)
        let corner = CGPoint(x: 1, y: 1)
        #expect(!hit.imageFrame.contains(corner))
        let point = hit.convert(corner, to: nil)
        func event(_ type: NSEvent.EventType, at location: CGPoint? = nil) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: location ?? point, modifierFlags: [], timestamp: 1,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0))
        }
        // Exercise the installed hierarchy's event routing, including the
        // transparent padding; calling HitView directly could hide an overlay
        // or ancestor consuming the same physical target in production.
        NSApp.sendEvent(try event(.leftMouseDown))
        #expect(hit.held?.id == row.id && targetRequests == 1)
        NSApp.sendEvent(try event(.leftMouseUp))
        #expect(hit.held == nil && !module.pointer.isHolding)
        // A second gesture begins in the same padding and crosses the real
        // drag threshold through AppKit. Its attachment press must retire.
        // This does not stand in for a system drop accepted by another app.
        NSApp.sendEvent(try event(.leftMouseDown))
        #expect(hit.held?.id == row.id && targetRequests == 2)
        let dragPoint = hit.convert(CGPoint(x: corner.x + 8, y: corner.y + 8), to: nil)
        NSApp.sendEvent(try event(.leftMouseDragged, at: dragPoint))
        #expect(hit.held == nil && !module.pointer.isHolding)
        NSApp.sendEvent(try event(.leftMouseUp, at: dragPoint))
        #expect(hit.downPoint == nil && hit.activeDrag == nil)
        module.stop(); await module.finishStopping()
    }

    @Test func dragBeforeOriginalIsReadyRetiresTheAttachmentPress() throws {
        let view = ThumbnailHit.HitView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        let target = Task<TargetLease, Error> { throw CancellationError() }
        view.held = .init(id: UUID(), revision: 1, epoch: UUID(), feedbackEpoch: UUID(), target: target)
        view.downPoint = .zero
        let drag = try #require(NSEvent.mouseEvent(with: .leftMouseDragged,
            location: CGPoint(x: 16, y: 0), modifierFlags: [], timestamp: 1,
            windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        view.mouseDragged(with: drag)
        #expect(view.dragURL == nil && view.held == nil && target.isCancelled)
        #expect(view.downPoint != nil) // More movement may start the same drag once its file is ready.
        let release = try #require(NSEvent.mouseEvent(with: .leftMouseUp,
            location: CGPoint(x: 16, y: 0), modifierFlags: [], timestamp: 2,
            windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        view.mouseUp(with: release)
        #expect(view.held == nil && view.downPoint == nil)
    }

    @Test func recycledThumbnailCannotContinueAnOldImagesDrag() {
        let view = ThumbnailHit.HitView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        view.downPoint = CGPoint(x: 2, y: 2)
        view.abort() // The representable calls this before replacing identity/revision.
        #expect(view.downPoint == nil && view.held == nil)
    }

    @Test func detachedThumbnailRetiresHeldGestureBeforeItCanMoveToAnotherWindow() throws {
        let first = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
                             styleMask: .borderless, backing: .buffered, defer: false)
        let second = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
                              styleMask: .borderless, backing: .buffered, defer: false)
        first.isReleasedWhenClosed = false; second.isReleasedWhenClosed = false
        defer { first.close(); second.close() }
        let view = ThumbnailHit.HitView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        first.contentView?.addSubview(view)
        try #require(view.window === first)
        let target = Task<TargetLease, Error> { throw CancellationError() }
        view.held = .init(id: UUID(), revision: 1, epoch: UUID(), feedbackEpoch: UUID(), target: target)
        view.downPoint = .init(x: 10, y: 10)
        view.removeFromSuperview()
        second.contentView?.addSubview(view)
        try #require(view.window === second)
        #expect(target.isCancelled && view.held == nil && view.downPoint == nil)
        #expect(view.activeDrag == nil && view.dragLoad == nil)
    }

    @Test func lateSmallDecodeCannotReplaceRestoredCachedFullSize() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-thumb-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("document.png")
        let context = try #require(CGContext(data: nil, width: 320, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
        let image = try #require(context.makeImage())
        let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        try #require(CGImageDestinationFinalize(writer))
        let asset = ImportedAsset(sourceKey: "owned-thumbnail-fixture", fileName: file.lastPathComponent,
            sha256: String(repeating: "a", count: 64), byteCount: Int64(try Data(contentsOf: file).count),
            pixelWidth: 320, pixelHeight: 160, mediaType: "image/png", firstSeenAt: .now, origin: .synthetic)
        let cache = ThumbnailCache(directory: root)
        let cached: CGImage? = await withCheckedContinuation { continuation in
            cache.image(for: asset, maxPixelSize: 160) { continuation.resume(returning: $0) }
        }
        #expect(cached?.width == 160)
        let presentation = TrayThumbnailPresentation()
        let small = TrayThumbnailPresentation.Request(asset: asset, pixels: 16)
        let full = TrayThumbnailPresentation.Request(asset: asset, pixels: 160)
        // A layout transient requests an uncached tiny image. Returning to the
        // full panel hits the real upstream cache synchronously before it ends.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            presentation.load(small) { completion in
                cache.image(for: asset, maxPixelSize: small.pixels) { result in
                    #expect(result?.width == 16)
                    completion(result)
                    continuation.resume()
                }
            }
            presentation.load(full) { completion in
                cache.image(for: asset, maxPixelSize: full.pixels, completion: completion)
            }
            #expect(presentation.image?.width == 160)
        }
        #expect(presentation.image?.width == 160)
    }

    @Test func reusedOrWithdrawnThumbnailDoesNotPublishOldContent() throws {
        func asset(_ name: String) -> ImportedAsset {
            .init(sourceKey: name, fileName: name + ".png", sha256: name,
                  byteCount: 0, pixelWidth: 40, pixelHeight: 20, mediaType: "image/png", firstSeenAt: .now, origin: .synthetic)
        }
        let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let presentation = TrayThumbnailPresentation()
        var oldCompletion: ((CGImage?) -> Void)?
        presentation.load(.init(asset: asset("old"), pixels: 96)) { oldCompletion = $0 }
        let current = asset("new")
        presentation.load(.init(asset: current, pixels: 96)) { $0(image) }
        oldCompletion?(nil)
        #expect(presentation.image?.width == 40)
        presentation.load(.init(asset: current, pixels: 192)) { $0(nil) }
        #expect(presentation.image?.width == 40, "A failed refit keeps the same original visible")
        var pendingCompletion: ((CGImage?) -> Void)?
        presentation.load(.init(asset: asset("pending"), pixels: 96)) { pendingCompletion = $0 }
        #expect(presentation.image == nil)
        presentation.cancel()
        pendingCompletion?(image)
        #expect(presentation.image == nil)
    }
}
