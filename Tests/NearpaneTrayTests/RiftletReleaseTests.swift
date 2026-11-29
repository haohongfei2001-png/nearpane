import AppKit
import Foundation
import Testing
import RiftletCore
@testable import NearpaneTray

/// Domain/lifecycle regression evidence; these tests do not claim live browser acceptance.
@MainActor struct RiftletReleaseTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("nearpane-riftlet-release-" + UUID().uuidString, isDirectory: true)
    }

    @Test func newHostLibraryIsIndependentAndReopensWithoutStandaloneRiftlet() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!FileManager.default.fileExists(atPath: root.path))
        let library = try ExistingLibrary.open(root, createIfMissing: true)
        #expect(await library.store.mode == .production)
        #expect(try await library.store.assets(includeUsed: true).isEmpty)
        try await library.store.saveCheckpoint(Data("saved-setting".utf8), for: "test-setting")
        library.lock.close()
        let reopened = try ExistingLibrary.open(root)
        #expect(try await reopened.store.checkpoint(for: "test-setting") == Data("saved-setting".utf8))
        #expect(RiftletLibraryFormat.supported.contains(7))
        reopened.lock.close()
    }

    @Test func failedClickStaysInRecentHistoryAndCanReturnAfterHistoryEviction() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let tray = TrayModule(productAttachments: true) { change, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw LibraryError.incompatible }, permission: { _, _ in .granted }, notify: change, report: report)
        }
        try tray.start(); await tray.connect(); await tray.authorizeAttachments()
        var selected: [UUID] = []
        for i in 0..<22 {
            let image = ImportedAsset(sourceKey: "capture-\(i)", fileName: "capture-\(i).png",
                sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 10, pixelHeight: 10,
                mediaType: "image/png", origin: .synthetic)
            _ = try await store.importAsset(image)
            await tray.refresh()
            let row = try #require(tray.rows.first(where: { $0.id == image.id }))
            let press = try #require(tray.beginPress(row))
            await tray.finishPress(press)
            #expect(tray.issue?.contains("前台打开") == true)
            #expect(!tray.visibleIDs.contains(image.id))
            #expect(try await store.asset(id: image.id)?.visibilityReason == .traySelection)
            #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
            selected.append(image.id)
        }
        #expect(tray.recentRows.count == 20 && !tray.recentRows.contains { $0.id == selected[0] })
        tray.showRecentHistory(true)
        #expect(tray.showingRecentHistory && tray.slots.count == 4)
        tray.navigate(up: true)
        #expect(tray.pageIndex == 1)
        tray.navigate(up: false); tray.navigate(up: false)
        #expect(!tray.showingRecentHistory && tray.pageIndex == 0)
        let oldest = try #require(try await store.asset(id: selected[0]))
        let session = try #require(tray.archiveSession)
        #expect(await tray.archiveRestoration(oldest, session: session) == "恢复到托盘")
        #expect(await tray.restoreArchiveImage(oldest, session: session, confirmedRecovery: false))
        #expect(tray.visibleIDs == [oldest.id])
        tray.stop(); await tray.finishStopping()
        #expect(!tray.active && !tray.connected && !tray.collectionEnabled)
        #expect(try await store.assets(includeUsed: true).count == 22)
        try tray.start(); await tray.connect()
        #expect(tray.visibleIDs == [oldest.id] && tray.recentRows.count == 20)
        tray.stop(); await tray.finishStopping()
    }

    @Test func savedLibraryRemainsReadableAfterModuleDeletionWithoutStartingBusiness() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = try ExistingLibrary.open(root, createIfMissing: true)
        try await saved.store.saveCheckpoint(Data("personal-history".utf8), for: "retained-content")
        saved.lock.close()
        let unavailableResources = root.appendingPathComponent("not-installed/Contents/Resources")
        let tray = TrayModule(existingRoot: root, productAttachments: true, moduleResources: unavailableResources)
        await tray.openArchive()
        let session = try #require(tray.archiveSession)
        #expect(try await tray.archivePage(offset: 0, session: session).entries.isEmpty)
        #expect(!tray.active && !tray.connected && !tray.collectionEnabled && !tray.mayAttach)
        #expect(!FileManager.default.fileExists(atPath: unavailableResources.path))
        #expect(try await saved.store.checkpoint(for: "retained-content") == Data("personal-history".utf8))
        tray.closeArchive(); await tray.finishStopping()
    }
}
