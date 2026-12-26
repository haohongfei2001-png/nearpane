import AppKit
import CryptoKit
import ImageIO
import Testing
import UniformTypeIdentifiers
import RiftletCore
@testable import NearpaneTray

struct ScreenshotArchivePreviewTests {
    @Test func detailUsesAvailableWidthAndCompactPresentationKeepsTheHistorySized() {
        // The reported 920 pt main window has a 184 pt sidebar and 28 pt
        // margins. Its image must not remain a fixed 252 pt thumbnail.
        let width: CGFloat = 920 - 184 - 56
        let normal = ScreenshotArchiveLayout(width: width, showingDetail: true)
        #expect(!normal.showsLibrary && !normal.showsDivider)
        #expect(normal.detailWidth == width && normal.libraryWidth == width)
        let wide = ScreenshotArchiveLayout(width: 1200, showingDetail: true)
        #expect(wide.showsLibrary && wide.showsDivider && wide.libraryWidth >= 148)
        #expect(wide.detailWidth >= 800)
        #expect(wide.libraryWidth + ScreenshotArchiveLayout.splitSpacing + wide.detailWidth == 1200)

        let compact = ScreenshotArchiveLayout(width: 520, showingDetail: true)
        #expect(!compact.showsLibrary && !compact.showsDivider)
        #expect(compact.libraryWidth == 520 && compact.detailWidth == 520)
        let returned = ScreenshotArchiveLayout(width: 520, showingDetail: false)
        #expect(returned.showsLibrary && !returned.showsDivider)
        #expect(returned.libraryWidth == compact.libraryWidth && returned.detailWidth == 0)
    }

    @Test(arguments: [true, false])
    func zoomUsesActualImageEdgesAndIgnoresBlankMargins(landscape: Bool) throws {
        let image = ImportedAsset(sourceKey: "strip", fileName: "strip.png",
            sha256: String(repeating: "a", count: 64), byteCount: 3,
            pixelWidth: landscape ? 4000 : 400, pixelHeight: landscape ? 400 : 4000,
            mediaType: "image/png", origin: .synthetic)
        let fitted = ScreenshotArchivePreview(for: image, in: CGSize(width: 520, height: 520))
        let first = landscape ? CGPoint(x: 12, y: 245) : CGPoint(x: 245, y: 12)
        let blank = landscape ? CGPoint(x: 260, y: 30) : CGPoint(x: 30, y: 260)
        #expect(fitted.zoomOffset(at: blank) == nil)
        #expect(fitted.zoomOffset(at: CGPoint(x: 260, y: 260)) == .zero)
        let offset = try #require(fitted.zoomOffset(at: first))
        #expect(offset == (landscape ? CGSize(width: 240, height: 0) : CGSize(width: 0, height: 240)))
        let far = fitted.offset(offset, translatedBy: CGSize(width: -900, height: -900))
        #expect(far == (landscape ? CGSize(width: -240, height: 0) : CGSize(width: 0, height: -240)))
        let resized = ScreenshotArchivePreview(for: image, in: CGSize(width: 320, height: 320))
        let back = resized.offset(offset, translatedBy: CGSize(width: -5, height: -5))
        #expect(back == (landscape ? CGSize(width: 135, height: 0) : CGSize(width: 0, height: 135)))
    }

    @Test(arguments: [(3200, 1600), (1600, 3200)])
    func fittedRetinaPreviewIsSharpWithoutDecodingBeyondTheOriginal(width: Int, height: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-preview-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let original = media.appendingPathComponent("capture.png")
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let destination = try #require(CGImageDestinationCreateWithURL(original as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        let bytes = try Data(contentsOf: original)
        let asset = ImportedAsset(sourceKey: "original-preview", fileName: original.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), byteCount: Int64(bytes.count),
            pixelWidth: width, pixelHeight: height, mediaType: "image/png", origin: .synthetic)
        let bounds = width > height ? CGSize(width: 1020, height: 520) : CGSize(width: 520, height: 1020)
        let pixels = ScreenshotArchivePreview.pixels(for: asset, in: bounds, displayScale: 2)
        #expect(pixels >= 2000 && pixels <= 2512)
        #expect(ScreenshotArchivePreview.pixels(for: asset, in: CGSize(width: 4000, height: 4000), displayScale: 2) == 3200)
        #expect(ScreenshotArchivePreview.pixels(for: asset, in: .zero, displayScale: 2) == 0)
        let reader = ScreenshotArchiveMedia()
        let preview = try #require(await reader.preview(asset, root: root, pixels: pixels))
        #expect(max(preview.width, preview.height) == pixels)
        #expect(preview.width * height == preview.height * width)
        #expect(try Data(contentsOf: original) == bytes)
        #expect(await reader.originalBytes(asset, root: root) == bytes)
    }
}

private actor PreviewReadGate {
    private var first: CheckedContinuation<Void, Never>?
    private var opened = false
    private(set) var files: [String] = []

    func read(_ asset: ImportedAsset, root: URL) async -> Data? {
        files.append(asset.fileName)
        if files.count == 1 && !opened {
            await withCheckedContinuation { first = $0 }
        }
        return try? Data(contentsOf: root.appendingPathComponent("media").appendingPathComponent(asset.fileName))
    }

    func release() {
        opened = true
        first?.resume()
        first = nil
    }
}

extension ScreenshotArchivePreviewTests {
    @Test func cancelledThumbnailsLeaveRoomForTheCurrentDetailAndSharedRequests() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-queue-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let original = media.appendingPathComponent("source.png")
        let output = try #require(CGImageDestinationCreateWithURL(original as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(output))
        let bytes = try Data(contentsOf: original)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let images = try (0...51).map { index in
            let file = "\(index).png"
            try bytes.write(to: media.appendingPathComponent(file))
            return ImportedAsset(sourceKey: file, fileName: file, sha256: hash, byteCount: Int64(bytes.count),
                                 pixelWidth: 64, pixelHeight: 64, mediaType: "image/png", origin: .synthetic)
        }
        let gate = PreviewReadGate()
        let reader = ScreenshotArchiveMedia(readPreview: { image, root in await gate.read(image, root: root) })
        func request(_ index: Int, detail: Bool = false) -> Task<Bool, Never> {
            Task { await reader.preview(images[index], root: root, pixels: detail ? 64 : 32, detail: detail) != nil }
        }
        func waitForCount(_ count: Int) async throws {
            for _ in 0..<500 {
                if await reader.previewWaiterCount == count { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            await gate.release()
            throw CocoaError(.fileReadUnknown)
        }
        let first = request(0)
        try await waitForCount(1)
        let thumbnails = (1...50).map { request($0) }
        try await waitForCount(51)
        let detail = request(51, detail: true)
        let shared = request(50)
        try await waitForCount(53)
        for task in thumbnails { task.cancel() }
        try await waitForCount(3)
        await gate.release()
        #expect(await first.value)
        #expect(await detail.value)
        #expect(await shared.value)
        for task in thumbnails { #expect(await task.value == false) }
        #expect(await gate.files == ["0.png", "51.png", "50.png"])
        #expect(await reader.previewWaiterCount == 0)
    }
}
