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
        #expect(normal.showsLibrary && normal.showsDivider)
        #expect(normal.detailWidth > 400 && normal.libraryWidth >= 148)
        #expect(normal.libraryWidth + ScreenshotArchiveLayout.splitSpacing + normal.detailWidth == width)
        let wide = ScreenshotArchiveLayout(width: 1200, showingDetail: true)
        #expect(wide.detailWidth > normal.detailWidth + 400)
        #expect(wide.libraryWidth + ScreenshotArchiveLayout.splitSpacing + wide.detailWidth == 1200)

        let compact = ScreenshotArchiveLayout(width: 520, showingDetail: true)
        #expect(!compact.showsLibrary && !compact.showsDivider)
        #expect(compact.libraryWidth == 520 && compact.detailWidth == 520)
        let returned = ScreenshotArchiveLayout(width: 520, showingDetail: false)
        #expect(returned.showsLibrary && !returned.showsDivider)
        #expect(returned.libraryWidth == compact.libraryWidth && returned.detailWidth == 0)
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
