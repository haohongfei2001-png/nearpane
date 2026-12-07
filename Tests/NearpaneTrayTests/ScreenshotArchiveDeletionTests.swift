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

    private func awaitDeleteAdmission(_ id: UUID, module: TrayModule) async throws {
        for _ in 0..<200 {
            if module.archiveDeletionIsPending(id) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(module.archiveDeletionIsPending(id))
    }

    @Test(arguments: [false, true])
    func nativeDragKeepsItsOriginalAndDeleteFinishesAfterAcceptOrCancel(accepted: Bool) async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        let otherFile = fixture.media.deletingLastPathComponent().appendingPathComponent("other.png")
        try fixture.bytes.write(to: otherFile)
        let other = try await fixture.store.importAsset(ImportedAsset(sourceKey: "unrelated-drag", fileName: otherFile.lastPathComponent,
            sha256: fixture.image.sha256, byteCount: fixture.image.byteCount, pixelWidth: 40, pixelHeight: 20,
            mediaType: "image/png", origin: .synthetic))
        await fixture.module.refresh()
        let use = try #require(fixture.module.beginNativeDrag(row, session: session))
        let deletion = Task { await fixture.module.deleteArchiveImage(row, session: session) }
        defer { fixture.module.releaseDragOriginal(use); deletion.cancel() }
        try await awaitDeleteAdmission(row.id, module: fixture.module)
        #expect(try Data(contentsOf: fixture.media) == fixture.bytes)
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        #expect(fixture.module.beginNativeDrag(row, session: session) == nil)
        let otherUse = try #require(fixture.module.beginNativeDrag(other, session: session))
        fixture.module.releaseDragOriginal(otherUse)
        if accepted {
            await fixture.module.finishDrag(row, session: session)
            #expect(try await fixture.store.asset(id: row.id)?.visibility == .swallowed)
        }
        fixture.module.releaseDragOriginal(use)
        #expect(await deletion.value)
        #expect(!fixture.module.archiveDeletionIsPending(row.id))
        #expect(!FileManager.default.fileExists(atPath: fixture.media.path))
        #expect(try Data(contentsOf: fixture.trash.appendingPathComponent(fixture.media.lastPathComponent)) == fixture.bytes)
        #expect(try Data(contentsOf: otherFile) == fixture.bytes)
        #expect(fixture.module.beginNativeDrag(row, session: session) == nil)
        await fixture.close()
    }

    @Test func cancellingAWaitingDeleteLeavesTheDragAndOriginalUsable() async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        let use = try #require(fixture.module.beginNativeDrag(row, session: session))
        let deletion = Task { await fixture.module.deleteArchiveImage(row, session: session) }
        defer { fixture.module.releaseDragOriginal(use); deletion.cancel() }
        try await awaitDeleteAdmission(row.id, module: fixture.module)
        deletion.cancel()
        #expect(await !deletion.value)
        #expect(!fixture.module.archiveDeletionIsPending(row.id))
        #expect(try Data(contentsOf: fixture.media) == fixture.bytes)
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        fixture.module.releaseDragOriginal(use)
        #expect(await fixture.module.deleteArchiveImage(row, session: session))
        await fixture.close()
    }

    private func unresolvedInput(_ fixture: Fixture) async throws -> (TransferOperation, UUID, UUID, TransferReceipt) {
        let target = TargetLease(adapterID: "simulation", surface: .simulation, applicationID: "fixture",
            sessionID: "fixture", windowID: "window", documentID: "document", composerID: "composer", draftGeneration: "draft")
        let operation = try await fixture.store.prepare(assetID: fixture.image.id, target: target)
        let owner = UUID()
        let invocation = try await fixture.store.markIndependentFileInputIntent(operation.id, ownerID: owner)
        let receipt = TransferReceipt(operationID: operation.id, assetID: fixture.image.id, attempt: operation.attempt,
            assetSHA256: fixture.image.sha256, target: target, outcome: .inputTriggered, profileID: "simulation-v1",
            belongsToOriginalDraft: true, reason: "Input observed; conclusive completion is unavailable")
        _ = try await fixture.store.apply(receipt)
        try await fixture.store.markUnknown(operation.id, reason: receipt.reason)
        return (operation, invocation, owner, receipt)
    }

    @Test(arguments: [false, true])
    func explicitDeleteWaitsForActualInputButNotForUnknownRemoteOutcome(appendReturned: Bool) async throws {
        let fixture = try Fixture()
        _ = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        let (operation, invocation, owner, receipt) = try await unresolvedInput(fixture)
        let current = try #require(try await fixture.store.asset(id: fixture.image.id))
        // UNKNOWN can coexist with the native call still executing. Its live
        // reservation, not its receipt label, protects the file during that call.
        #expect(try await fixture.store.inputExecutionIsActive(for: operation.id))
        #expect(await !fixture.module.deleteArchiveImage(current, session: session))
        #expect(try Data(contentsOf: fixture.media) == fixture.bytes)
        if appendReturned {
            try await fixture.store.recordAppendReturned(receipt, invocationID: invocation, ownerID: owner)
        } else {
            try await fixture.store.recordInputExecutionReturned(operationID: operation.id, invocationID: invocation, ownerID: owner)
        }
        let before = try await fixture.store.operation(id: operation.id)
        let callKey = "transfer-dispatch-call-v1:" + operation.id.uuidString
        let call = try await fixture.store.checkpoint(for: callKey)
        #expect(before?.phase == .unknown)
        #expect(try await fixture.store.uploadStartReceipt(for: operation.id) == nil)
        #expect(await fixture.module.deleteArchiveImage(current, session: session))
        #expect(try await fixture.store.operation(id: operation.id) == before)
        #expect(try await fixture.store.receipt(for: operation.id) == receipt)
        #expect(try await fixture.store.checkpoint(for: callKey) == call)
        #expect(try await fixture.store.isRetiredMedia(current.id))
        #expect(try await fixture.store.asset(id: current.id)?.image == current.image)
        #expect(try Data(contentsOf: fixture.trash.appendingPathComponent(fixture.media.lastPathComponent)) == fixture.bytes)
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
        await fixture.close()
    }

    @Test func aRestartedUnknownDoesNotKeepADeadInputLeaseOrRewriteItsAudit() async throws {
        let fixture = try Fixture()
        _ = try await fixture.open()
        let (operation, _, _, receipt) = try await unresolvedInput(fixture)
        fixture.module.stop(); await fixture.module.finishStopping()
        // This fixture issued no transport call. A fresh store models opening
        // the profile after the original process crashed without a return record.
        let reopened = try QueueStore(databaseURL: fixture.root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let current = try #require(try await reopened.asset(id: fixture.image.id))
        let before = try await reopened.operation(id: operation.id)
        let callKey = "transfer-dispatch-call-v1:" + operation.id.uuidString
        let call = try await reopened.checkpoint(for: callKey)
        #expect(try await reopened.inputExecutionIsActive(for: operation.id))
        try await reopened.retireUserSelectedMedia(current.id, revision: current.visibilityRevision, batch: UUID())
        #expect(try await reopened.isRetiredMedia(current.id))
        #expect(try await reopened.operation(id: operation.id) == before)
        #expect(try await reopened.receipt(for: operation.id) == receipt)
        #expect(try await reopened.checkpoint(for: callKey) == call)
        #expect(try await reopened.inputExecutionIsActive(for: operation.id))
        let trash = fixture.trash
        try await ScreenshotArchiveMedia.shared.trashOriginal(fixture.image, root: fixture.root, using: { source in
            try FileManager.default.moveItem(at: source, to: trash.appendingPathComponent(source.lastPathComponent))
        })
        #expect(try Data(contentsOf: fixture.trash.appendingPathComponent(fixture.media.lastPathComponent)) == fixture.bytes)
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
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
        let target = TargetLease(adapterID: "simulation", surface: .simulation, applicationID: "fixture",
            sessionID: "fixture", windowID: "window", documentID: "document", composerID: "composer", draftGeneration: "draft")
        let prepared = try await fixture.store.prepare(assetID: row.id, target: target)
        #expect(await fixture.module.deleteArchiveImage(row, session: session))
        // A later drain of this old prepared slot cannot dispatch retired media.
        await #expect(throws: (any Error).self) {
            try await fixture.store.markIndependentFileInputIntent(prepared.id, ownerID: UUID())
        }
        #expect(try await fixture.store.operation(id: prepared.id)?.phase == .prepared)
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

    @Test(arguments: ["missing", "changed", "linked"])
    func explicitInvalidRecordCleanupRetiresTheRecordAndNeverTouchesFiles(kind: String) async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        if kind == "changed" {
            try Data("changed saved bytes".utf8).write(to: fixture.media)
        } else {
            try FileManager.default.removeItem(at: fixture.media)
            if kind == "linked" {
                try FileManager.default.createSymbolicLink(at: fixture.media, withDestinationURL: fixture.external)
            }
        }
        fixture.module.moveArchiveFileToTrash = { _ in Issue.record("Invalid-record cleanup moved a file") }
        #expect(await fixture.module.archiveRecordIsInvalid(row.image, session: session))
        let removed = await fixture.module.deleteArchiveImages([row], session: session, invalidRecordsOnly: true)
        #expect(removed == [row.id])
        #expect(try await fixture.store.isRetiredMedia(row.id))
        #expect(try await fixture.module.archivePage(offset: 0, session: session).entries.isEmpty)
        #expect(try Data(contentsOf: fixture.external) == fixture.bytes)
        if kind == "changed" { #expect(try Data(contentsOf: fixture.media) == Data("changed saved bytes".utf8)) }
        if kind == "linked" { #expect(try FileManager.default.destinationOfSymbolicLink(atPath: fixture.media.path) == fixture.external.path) }
        await fixture.close()
    }

    @Test func invalidRecordActionDoesNotRemoveAHealthyOrActivelySelectedCapture() async throws {
        let fixture = try Fixture()
        let row = try await fixture.open()
        let session = try #require(fixture.module.archiveSession)
        #expect(await fixture.module.deleteArchiveImages([row], session: session, invalidRecordsOnly: true).isEmpty)
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        try await fixture.store.reserveSelection(row.id, visibilityRevision: row.visibilityRevision)
        try FileManager.default.removeItem(at: fixture.media)
        #expect(await fixture.module.deleteArchiveImages([row], session: session, invalidRecordsOnly: true).isEmpty)
        #expect(try await !fixture.store.isRetiredMedia(row.id))
        await fixture.store.releaseSelection(row.id)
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
