import AppKit
import CoreTransferable
import CryptoKit
import ImageIO
import Testing
import UniformTypeIdentifiers
import RiftletCore
@testable import NearpaneTray

@MainActor struct ScreenshotArchiveDragLifetimeTests {
    @MainActor private struct Fixture {
        let root: URL
        let original: URL
        let bytes: Data
        let image: ImportedAsset
        let module: TrayModule

        static func writePNG(to url: URL, width: Int, gray: CGFloat) throws -> Data {
            let context = try #require(CGContext(data: nil, width: width, height: 17, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: 17))
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            try #require(CGImageDestinationFinalize(destination))
            return try Data(contentsOf: url)
        }

        init() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-drag-payload-" + UUID().uuidString)
            self.root = root
            let media = root.appendingPathComponent("media", isDirectory: true)
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
            original = media.appendingPathComponent("original.png")
            bytes = try Self.writePNG(to: original, width: 40, gray: 0.4)
            image = ImportedAsset(sourceKey: "drag-lifetime", fileName: original.lastPathComponent,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), byteCount: Int64(bytes.count),
                pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
            let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
            module = TrayModule { changed, report in
                TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                    pin: { Issue.record("Drag payload must not inspect a browser target"); throw CancellationError() },
                    permission: { _, _ in Issue.record("Drag payload must not request browser permission"); return .denied },
                    notify: changed, report: report)
            }
        }
    }

    private func receive(_ provider: NSItemProvider) async -> (Data?, Bool) {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, error in
                continuation.resume(returning: (data, error != nil))
            }
        }
    }

    @Test(arguments: [false, true])
    func admittedPayloadSurvivesArchiveCloseAndModuleStop(active: Bool) async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        if active { try fixture.module.start(); await fixture.module.connect() }
        else { await fixture.module.openArchive() }
        let session = try #require(fixture.module.archiveSession)
        let provider = fixture.module.archiveDragProvider(fixture.image, session: session)
        if active { fixture.module.stop() } else { fixture.module.closeArchive() }
        await fixture.module.finishStopping()
        #expect(fixture.module.archiveSession == nil)
        let first = await receive(provider)
        #expect(first.0 == fixture.bytes && !first.1)
        let bitmap = try #require(first.0.flatMap { NSBitmapImageRep(data: $0) })
        #expect(bitmap.pixelsWide == 40 && bitmap.pixelsHigh == 17)

        // This recipient can request a second representation later. It still
        // owns the captured payload even if the source is explicitly removed.
        try FileManager.default.removeItem(at: fixture.original)
        let repeated = await receive(provider)
        #expect(repeated.0 == fixture.bytes && !repeated.1)
        let stale = fixture.module.archiveDragProvider(fixture.image, session: session)
        let refused = await receive(stale)
        #expect(refused.0 == nil && refused.1)
    }

    @Test(arguments: [false, true])
    func missingOrChangedOriginalFailsWithoutSupplyingAThumbnail(changed: Bool) async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        await fixture.module.openArchive()
        let session = try #require(fixture.module.archiveSession)
        if changed {
            var bytes = fixture.bytes
            bytes[bytes.startIndex] ^= 1
            try bytes.write(to: fixture.original)
        } else { try FileManager.default.removeItem(at: fixture.original) }
        let provider = fixture.module.archiveDragProvider(fixture.image, session: session)
        let received = await receive(provider)
        #expect(received.0 == nil && received.1)
        fixture.module.closeArchive(); await fixture.module.finishStopping()
    }

    @Test func selectedImagesExposeDistinctVerifiedOriginalsAfterArchiveCloses() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        await fixture.module.openArchive()
        let session = try #require(fixture.module.archiveSession)
        var images = [fixture.image]
        var expected = [fixture.bytes]
        for index in 1...2 {
            // Independent bitmaps and distinct PNG dimensions keep the three
            // originals distinguishable even if an encoder caches decoded data.
            let width = 40 + index
            let url = fixture.original.deletingLastPathComponent().appendingPathComponent("capture-\(index).png")
            let bytes = try Fixture.writePNG(to: url, width: width, gray: index == 1 ? 0.2 : 0.8)
            expected.append(bytes)
            images.append(ImportedAsset(sourceKey: "group-\(index)", fileName: url.lastPathComponent,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                byteCount: Int64(bytes.count), pixelWidth: width, pixelHeight: 17, mediaType: "image/png", origin: .synthetic))
        }
        #expect(Set(expected).count == 3)
        let exports = images.compactMap { ArchiveImageExport($0, module: fixture.module, session: session) }
        #expect(exports.map(\.id) == images.map(\.id))
        fixture.module.closeArchive()
        await fixture.module.finishStopping()
        for (index, export) in exports.enumerated() {
            let provider = NSItemProvider()
            provider.register(export)
            let first = await receive(provider)
            #expect(first.0 == expected[index] && !first.1)
            let bitmap = try #require(first.0.flatMap { NSBitmapImageRep(data: $0) })
            #expect(bitmap.pixelsWide == images[index].pixelWidth && bitmap.pixelsHigh == images[index].pixelHeight)
            try FileManager.default.removeItem(at: fixture.original.deletingLastPathComponent()
                .appendingPathComponent(images[index].fileName))
            let repeated = await receive(provider)
            #expect(repeated.0 == expected[index] && !repeated.1)
        }
        #expect(ArchiveImageExport(fixture.image, module: fixture.module, session: session) == nil)
    }
}
