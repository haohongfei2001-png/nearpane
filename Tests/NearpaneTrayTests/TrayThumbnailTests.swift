import AppKit
import ImageIO
import UniformTypeIdentifiers
import RiftletCore
import Testing
@testable import NearpaneTray

@MainActor
struct TrayThumbnailTests {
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
        presentation.load(.init(asset: asset("new"), pixels: 96)) { $0(image) }
        oldCompletion?(nil)
        #expect(presentation.image?.width == 40)
        var pendingCompletion: ((CGImage?) -> Void)?
        presentation.load(.init(asset: asset("pending"), pixels: 96)) { pendingCompletion = $0 }
        #expect(presentation.image == nil)
        presentation.cancel()
        pendingCompletion?(image)
        #expect(presentation.image == nil)
    }
}
