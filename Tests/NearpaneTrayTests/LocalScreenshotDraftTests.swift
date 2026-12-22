import AppKit
import CryptoKit
import RiftletCore
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneTray

struct LocalScreenshotDraftTests {
    @Test func draggedRailKeepsItsKeysOutsideTheDraft() {
        let area = CGRect(x: -1280, y: -170, width: 1280, height: 720)
        for edge in SurfaceEdge.allCases {
            for x in [area.minX, area.midX, area.maxX - 68] {
                for y in [area.minY, area.midY, area.maxY - 248] {
                    let rail = CGRect(x: x, y: y, width: 68, height: 248)
                    let draft = DraftPlacement.frame(in: area, beside: rail, edge: edge)
                    #expect(area.contains(draft))
                    #expect(draft.size == CGSize(width: 350, height: 248))
                    #expect(draft.intersection(rail.insetBy(dx: -10, dy: -10)).isEmpty)
                }
            }
        }
    }

    @Test func draftKeepsTheDockSideWhenItFitsAndStaysInsideSmallScreens() {
        let area = CGRect(x: 30, y: 20, width: 1440, height: 900)
        let panel = CGRect(x: 620, y: 400, width: 240, height: 160)
        for edge in SurfaceEdge.allCases {
            let rect = DraftPlacement.frame(in: area, beside: panel, edge: edge)
            switch edge {
            case .top: #expect(rect.maxY == panel.minY - 10)
            case .bottom: #expect(rect.minY == panel.maxY + 10)
            case .left: #expect(rect.minX == panel.maxX + 10)
            case .right: #expect(rect.maxX == panel.minX - 10)
            }
            let small = CGRect(x: -430, y: -62, width: 312, height: 214)
            #expect(DraftPlacement.frame(in: small, beside: small, edge: edge) == small)
        }
    }

    @Test func duplicatesDoNotConsumeUndoAndRemovalRestoresOrder() {
        var history = ScreenshotSelectionHistory()
        let a = UUID(), b = UUID(), c = UUID()
        for id in [a, b, c] { history.insert(id) }
        history.remove(b)
        let duplicate = history.insert(a)
        #expect(!duplicate)
        history.undo()
        #expect(history.ids == [a, b, c])
        history.undo()
        #expect(history.ids == [a, b])
    }

    @Test func purgedScreenshotsCannotReappearViaUndo() {
        var history = ScreenshotSelectionHistory()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        for id in [a, b, c, d] { history.insert(id) }
        history.remove(b)
        history.remove(c)
        history.invalidate([a, c])
        history.undo()
        #expect(history.ids == [b, d])
        while history.canUndo {
            history.undo()
            #expect(!history.ids.contains(a) && !history.ids.contains(c))
        }
        #expect(history.ids.isEmpty)
    }

    @MainActor @Test func draftReconnectChecksOriginalsAndLibraryBeforeReusingUndo() async throws {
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
        let draft = module.localDraft
        @MainActor func start() async throws {
            try module.start()
            await module.connect()
            try #require(module.archiveSession != nil)
            for _ in 0..<200 where draft.checking { try await Task.sleep(for: .milliseconds(10)) }
            try #require(!draft.checking)
        }
        try await start()
        defer { module.stop() }
        draft.text = "unsent"
        for row in rows { draft.insert(row) }
        draft.remove(rows[0].id)
        module.stop()
        try await start()
        // An unavailable media directory is not proof that any particular
        // attachment disappeared. Keep even the reference needed only by Undo.
        @MainActor func recheck() async throws {
            module.retryLocalDraft()
            for _ in 0..<200 where draft.checking { try await Task.sleep(for: .milliseconds(10)) }
            try #require(!draft.checking)
        }
        let parked = root.appendingPathComponent("unavailable-media")
        try FileManager.default.moveItem(at: media, to: parked)
        try Data("not a directory".utf8).write(to: media)
        try await recheck()
        #expect(!draft.checking && draft.needsRetry && draft.warning != nil)
        #expect(draft.items.count == 2 && draft.selection.ids == [rows[1].id] && draft.selection.canUndo)
        #expect(draft.text == "unsent")
        try FileManager.default.removeItem(at: media)
        // A missing parent also reports ENOENT. Only a missing leaf is conclusive.
        try await recheck()
        #expect(!draft.checking && draft.needsRetry && draft.items.count == 2)
        try FileManager.default.moveItem(at: parked, to: media)
        try await recheck()
        try #require(!draft.checking && !draft.needsRetry && draft.warning == nil)
        draft.undo()
        #expect(draft.text == "unsent" && draft.selection.ids == rows.map(\.id))
        module.stop()
        try FileManager.default.removeItem(at: media.appendingPathComponent("test-1.png"))
        try await start()
        #expect(draft.selection.ids == [rows[1].id] && draft.warning != nil)
        #expect(draft.items[rows[0].id] == nil)
        let leaf = media.appendingPathComponent("test-2.png")
        let original = root.appendingPathComponent("moved.png")
        try FileManager.default.moveItem(at: leaf, to: original)
        try FileManager.default.createSymbolicLink(at: leaf, withDestinationURL: original)
        try await recheck()
        #expect(!draft.checking && !draft.needsRetry && draft.selection.ids.isEmpty)
        #expect(draft.text == "unsent" && FileManager.default.fileExists(atPath: original.path))
        try FileManager.default.removeItem(at: leaf)
        try FileManager.default.moveItem(at: original, to: leaf)
        draft.insert(rows[1])
        try await recheck()
        try #require(draft.selection.ids == [rows[1].id] && draft.selection.canUndo)
        let other = TrayOwner(store: store, root: root.appendingPathComponent("other"),
                              adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                              pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: {}, report: { _ in })
        draft.bind(other)
        #expect(draft.text.isEmpty && draft.selection.ids.isEmpty && !draft.selection.canUndo)
        other.close()
    }
}
