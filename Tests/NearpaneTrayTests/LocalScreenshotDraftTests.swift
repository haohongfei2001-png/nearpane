import AppKit
import CryptoKit
import RiftletCore
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneTray

struct LocalScreenshotDraftTests {
    // The retired editor held only references in process memory. The queue
    // remains the owner of all files and pre-existing recovery information.
    @MainActor @Test func retiringTheSecondaryEditorDoesNotMoveOrReplayOriginals() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let media = root.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var rows: [AssetRecord] = []
        for i in 1...2 {
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: i+16, pixelsHigh: 16,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
            memset(try #require(bitmap.bitmapData), 54, bitmap.bytesPerRow * 16)
            let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
            let name = "test-\(i).png"
            try bytes.write(to: media.appendingPathComponent(name))
            let image = ImportedAsset(sourceKey: name, fileName: name,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                byteCount: Int64(bytes.count), pixelWidth: i+16, pixelHeight: 16, mediaType: "image/png",
                capturedAt: Date(), origin: .synthetic)
            rows.append(try await store.importAsset(image))
        }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        let before = try await store.assets(includeUsed: true)
        let original = try rows.map { try Data(contentsOf: media.appendingPathComponent($0.image.fileName)) }
        for _ in 0..<2 {
            try module.start()
            await module.connect()
            let session = try #require(module.archiveSession)
            let page = try await module.archivePage(offset: 0, session: session)
            #expect(Set(page.entries.map(\.id)) == Set(rows.map(\.id)))
            for (index, record) in rows.enumerated() {
                let source = await module.archiveDragOriginal(record.image, session: session)
                #expect(source?.isCurrent == true)
                #expect(try Data(contentsOf: media.appendingPathComponent(record.image.fileName)) == original[index])
            }
            #expect(try await store.assets(includeUsed: true) == before)
            #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil })
            module.stop()
            await module.finishStopping()
            #expect(await module.archiveDragOriginal(rows[0].image, session: session) == nil)
        }
    }
}
