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

    @Test func productEnableCreatesFreshLibraryAndReenableReopensWithoutReconnect() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        // The public profile seeds a lock, but leaves the optional module DB absent.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("instance.lock"), options: .withoutOverwriting)
        let database = root.appendingPathComponent("queue.sqlite")
        let tray = TrayModule(existingRoot: root, productAttachments: true)
        defer { tray.stop() }
        await tray.openArchive()
        #expect(tray.archiveSession == nil && !tray.active && !tray.connected)
        #expect(!FileManager.default.fileExists(atPath: database.path))

        try tray.start()
        let firstDeadline = ContinuousClock.now + .seconds(5)
        while !tray.connected && ContinuousClock.now < firstDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(tray.connected, "Enabling the official product must connect without a separate reconnect action")
        #expect(tray.issue == nil && !tray.collectionEnabled && tray.savedAttachmentConsent)
        let firstSession = try #require(tray.archiveSession)
        #expect(try await tray.archivePage(offset: 0, session: firstSession).entries.isEmpty)
        #expect(FileManager.default.fileExists(atPath: database.path))
        tray.stop(); await tray.finishStopping()
        #expect(!tray.active && !tray.connected && !tray.collectionEnabled && !tray.mayAttach)

        let saved = try ExistingLibrary.open(root)
        try await saved.store.saveCheckpoint(Data("retained-through-disable".utf8), for: "release-lifecycle")
        saved.lock.close()
        try tray.start()
        let secondDeadline = ContinuousClock.now + .seconds(5)
        while !tray.connected && ContinuousClock.now < secondDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(tray.connected, "Re-enabling must reopen the original library without a separate reconnect action")
        #expect(tray.archiveSession != firstSession && tray.issue == nil)
        #expect(!tray.collectionEnabled && tray.savedAttachmentConsent)
        tray.stop(); await tray.finishStopping()
        let restored = try ExistingLibrary.open(root)
        #expect(try await restored.store.checkpoint(for: "release-lifecycle") == Data("retained-through-disable".utf8))
        restored.lock.close()
    }

    @Test func stoppingBeforeScheduledProductStartDoesNotCreateLibrary() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let tray = TrayModule(existingRoot: root, productAttachments: true)
        try tray.start()
        tray.stop()
        await tray.finishStopping()
        await Task.yield()
        #expect(!tray.active && !tray.connected && !tray.collectionEnabled && !tray.mayAttach)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("queue.sqlite").path))
    }

    @Test func failedClickStaysInContinuousWarehouseAndRemainsSelectableBeyondTwenty() async throws {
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
            #expect(tray.visibleIDs.contains(image.id))
            #expect(try await store.asset(id: image.id)?.visibilityReason == .traySelection)
            #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
            selected.append(image.id)
        }
        #expect(tray.warehouseRows.count == 22)
        #expect(tray.slots.filter { if case .shot = $0 { true } else { false } }.count == 22)
        #expect(tray.slots.filter { $0 == .camera }.count == 1)
        let retained = try #require(tray.warehouseRows.first { $0.id == selected[0] })
        let again = try #require(tray.beginPress(retained))
        await tray.finishPress(again)
        #expect(tray.visibleIDs.contains(retained.id))
        let oldest = try #require(try await store.asset(id: selected[0]))
        let session = try #require(tray.archiveSession)
        #expect(await tray.archiveRestoration(oldest, session: session) == nil)
        #expect(oldest.visibility == .swallowed && oldest.activeOperationID == nil)
        #expect(!(await tray.restoreArchiveImage(oldest, session: session, confirmedRecovery: false)))
        #expect(tray.visibleIDs == Array(selected.reversed()))
        tray.stop(); await tray.finishStopping()
        #expect(!tray.active && !tray.connected && !tray.collectionEnabled)
        #expect(try await store.assets(includeUsed: true).count == 22)
        try tray.start(); await tray.connect()
        #expect(tray.visibleIDs == Array(selected.reversed()) && tray.warehouseRows.count == 22)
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
