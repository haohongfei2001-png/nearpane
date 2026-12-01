import CryptoKit
import Foundation
import Testing
import RiftletCapture
import RiftletCore
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct ScreenshotArchiveDeletionTests {
    @MainActor private final class Fixture {
        let root: URL
        let external: URL
        let media: URL
        let trash: URL
        let bytes = Data("original capture bytes; external source must stay unchanged".utf8)
        let store: QueueStore
        let image: ImportedAsset
        let module: TrayModule

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-delete-" + UUID().uuidString)
            let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
            self.store = store
            let id = UUID()
            external = root.appendingPathComponent("external-original.png")
            media = root.appendingPathComponent("media", isDirectory: true).appendingPathComponent(id.uuidString.lowercased() + ".png")
            trash = root.appendingPathComponent("test-trash", isDirectory: true)
            try FileManager.default.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try bytes.write(to: external); try bytes.write(to: media)
            image = ImportedAsset(id: id, sourceKey: "explicit-delete-" + id.uuidString, fileName: media.lastPathComponent,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 20, mediaType: "image/png", origin: .synthetic)
            let root = self.root
            module = TrayModule { changed, report in
                TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                    pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
            }
            let trash = self.trash
            module.moveArchiveFileToTrash = { source in
                try FileManager.default.moveItem(at: source, to: trash.appendingPathComponent(source.lastPathComponent))
            }
        }
        func open() async throws -> AssetRecord {
            let row = try await store.importAsset(image)
            try module.start(); await module.connect()
            return row
        }
        func close() async {
            module.stop(); await module.finishStopping()
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test func explicitDeleteMovesOnlyOwnedBytesAndRetiresBothTrayAndWarehouse() async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        #expect(await fixture.module.deleteArchiveImage(row, session: session))
        #expect(!FileManager.default.fileExists(atPath: fixture.media.path))
        #expect(try Data(contentsOf: fixture.trash.appendingPathComponent(fixture.media.lastPathComponent)) == fixture.bytes)
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
        #expect(fixture.module.visibleIDs.isEmpty && fixture.module.warehouseRows.isEmpty)
        #expect(try await fixture.module.archivePage(offset: 0, session: session).entries.isEmpty)
        #expect(try await fixture.store.assets().isEmpty)
        #expect(try await fixture.store.assets(includeUsed: true).isEmpty)
        #expect(try await fixture.store.isRetiredMedia(row.id))
        #expect(try await fixture.store.asset(id: row.id)?.image == row.image)
        // A stale mouse press and an old archive Restore button cannot revive it.
        await #expect(throws: (any Error).self) { try await fixture.store.reserveSelection(row.id) }
        #expect(try await !fixture.store.canRestoreToQueue(row.id))
        await fixture.close()
    }

    @Test func failedTrashMoveRestoresTheOriginalVisibilityWithoutLosingBytes() async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        fixture.module.moveArchiveFileToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
        #expect(await !fixture.module.deleteArchiveImage(row, session: session))
        #expect(try Data(contentsOf: fixture.media) == fixture.bytes)
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        let restored = try #require(try await fixture.store.asset(id: row.id))
        #expect(restored.visibility == row.visibility && restored.visibilityRevision > row.visibilityRevision)
        #expect(restored.image.importedAt == row.image.importedAt)
        #expect(fixture.module.visibleIDs == [row.id])
        await fixture.close()
    }

    @Test func admittedSelectionAndStaleArchiveSessionCannotDeleteAnImage() async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        try await fixture.store.reserveSelection(row.id, visibilityRevision: row.visibilityRevision)
        #expect(await !fixture.module.deleteArchiveImage(row, session: session))
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        await fixture.store.releaseSelection(row.id)
        #expect(await !fixture.module.deleteArchiveImage(row, session: UUID()))
        #expect(try Data(contentsOf: fixture.media) == fixture.bytes)
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
        #expect(await fixture.module.deleteArchiveImage(row, session: session))
        await fixture.close()
    }

    @Test func interruptedDeleteReinstatesVerifiedMediaWithoutResettingItsDeadline() async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        try await fixture.store.retireUserSelectedMedia(row.id, revision: row.visibilityRevision, batch: UUID())
        #expect(try await fixture.store.assets().isEmpty)
        // Reproduce interruption after the durable marker, before the file move.
        let importer = PrivateAssetImporter(privateRoot: fixture.root, store: fixture.store)
        try await importer.reconcileInterruptedMoves()
        await fixture.module.refresh()
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        #expect(fixture.module.visibleIDs == [row.id])
        #expect(try await fixture.store.asset(id: row.id)?.image.importedAt == row.image.importedAt)
        #expect(try Data(contentsOf: fixture.media) == fixture.bytes)
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
        await fixture.close()
    }

    @Test func changedOrLinkedMediaCannotDeleteAnExternalFile() async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        try Data("different bytes".utf8).write(to: fixture.media)
        #expect(await !fixture.module.deleteArchiveImage(row, session: session))
        try FileManager.default.removeItem(at: fixture.media)
        try FileManager.default.createSymbolicLink(at: fixture.media, withDestinationURL: fixture.external)
        #expect(await !fixture.module.deleteArchiveImage(row, session: session))
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        await fixture.close()
    }

    @Test func disabledModuleArchiveRecoversAnInterruptedDeleteWithoutStartingBusiness() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Nearpane-disabled-delete-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ExistingLibrary.open(root, createIfMissing: true)
        let id = UUID(), bytes = Data("saved original during an interrupted explicit delete".utf8)
        let media = root.appendingPathComponent("media", isDirectory: true)
            .appendingPathComponent(id.uuidString.lowercased() + ".png")
        try FileManager.default.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: media)
        let image = ImportedAsset(id: id, sourceKey: "disabled-delete-" + id.uuidString, fileName: media.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 20, mediaType: "image/png", origin: .synthetic)
        let row = try await library.store.importAsset(image)
        try await library.store.retireUserSelectedMedia(row.id, revision: row.visibilityRevision, batch: UUID())
        library.lock.close()

        let module = TrayModule(existingRoot: root, productAttachments: true)
        await module.openArchive()
        let session = try #require(module.archiveSession)
        let page = try await module.archivePage(offset: 0, session: session)
        #expect(page.entries.map(\.id) == [row.id])
        #expect(page.entries.first?.record.image.importedAt == row.image.importedAt)
        #expect(try Data(contentsOf: media) == bytes)
        #expect(!module.active && !module.connected && !module.collectionEnabled && !module.mayAttach)
        module.closeArchive(); await module.finishStopping()
    }
}
