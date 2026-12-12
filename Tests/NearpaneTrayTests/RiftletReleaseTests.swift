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
        let stopped = TrayModule(existingRoot: root, productAttachments: true)
        #expect(!(await stopped.hasRetainedScreenshots()))
        #expect(!FileManager.default.fileExists(atPath: root.path))
        let library = try ExistingLibrary.open(root, createIfMissing: true)
        #expect(await library.store.mode == .production)
        #expect(try await library.store.assets(includeUsed: true).isEmpty)
        try await library.store.saveCheckpoint(Data("saved-setting".utf8), for: "test-setting")
        library.lock.close()
        #expect(!(await stopped.hasRetainedScreenshots()))
        #expect(!stopped.active && !stopped.connected && stopped.archiveSession == nil)
        let reopened = try ExistingLibrary.open(root)
        #expect(try await reopened.store.checkpoint(for: "test-setting") == Data("saved-setting".utf8))
        #expect(RiftletLibraryFormat.supported.contains(7))
        reopened.lock.close()
    }

    @Test(arguments: ["media/original.png", "captures/pending.png", "queue.sqlite-wal",
                      "queue.sqlite-shm", "queue.sqlite-journal"])
    func missingScreenshotIndexPreservesRecoveryMaterialAndNeverCreatesAnEmptyReplacement(relative: String) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent(relative)
        let original = Data("retained synthetic material".utf8)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: file)
        let database = root.appendingPathComponent("queue.sqlite")
        let stopped = TrayModule(existingRoot: root, productAttachments: true)
        #expect(ExistingLibrary.savedImages(at: root) == .unavailable)
        #expect(await stopped.hasRetainedScreenshots())
        await stopped.openArchive()
        #expect(stopped.archiveSession == nil && !stopped.active && !stopped.connected)
        #expect(stopped.issue?.contains("原有截图已保留") == true)
        #expect(throws: LibraryError.missingIndex) { try ExistingLibrary.open(root, createIfMissing: true) }
        #expect(!FileManager.default.fileExists(atPath: database.path))
        #expect(try Data(contentsOf: file) == original)
        // A second attempt must not be blocked by a lock left by the first.
        #expect(throws: LibraryError.missingIndex) { try ExistingLibrary.open(root, createIfMissing: true) }
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func emptyCaptureDirectoriesAndInstanceLockAreNotLostData() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["media", "captures"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data().write(to: root.appendingPathComponent("instance.lock"))
        #expect(ExistingLibrary.savedImages(at: root) == .empty)
        let opened = try ExistingLibrary.open(root, createIfMissing: true)
        #expect(try await opened.store.assets(includeUsed: true).isEmpty)
        opened.lock.close()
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

    @Test func failedClickRetainsOriginalVisibilityAndRepeatedHistoryWorksBeyondTwenty() async throws {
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
            #expect(tray.issue?.contains("未能附加") == true)
            #expect(tray.visibleIDs.contains(image.id))
            let failed = try #require(try await store.asset(id: image.id))
            #expect(failed.visibility == .visible && failed.visibilityReason == row.visibilityReason)
            #expect(failed.image == row.image && failed.activeOperationID == nil)
            selected.append(image.id)
        }
        #expect(tray.warehouseRows.count == 22)
        #expect(tray.slots.filter { if case .shot = $0 { true } else { false } }.count == 22)
        #expect(tray.slots.filter { $0 == .camera }.count == 1)
        let retained = try #require(tray.warehouseRows.first { $0.id == selected[0] })
        let again = try #require(tray.beginPress(retained))
        await tray.finishPress(again)
        #expect(!tray.visibleIDs.contains(retained.id))
        let oldest = try #require(try await store.asset(id: selected[0]))
        let session = try #require(tray.archiveSession)
        #expect(oldest.visibility == .visible && oldest.image == retained.image)
        #expect(await tray.archiveRestoration(oldest, session: session) == nil)
        #expect(tray.visibleIDs == Array(selected.suffix(4)))
        tray.stop(); await tray.finishStopping()
        #expect(!tray.active && !tray.connected && !tray.collectionEnabled)
        #expect(try await store.assets(includeUsed: true).count == 22)
        try tray.start(); await tray.connect()
        #expect(tray.visibleIDs == Array(selected.suffix(4)) && tray.warehouseRows.count == 22)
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

    @Test func archiveRestoreUsesTheSavedDeadlineAndRechecksItBeforeExecution() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var now = base.addingTimeInterval(20)
        var selected: [AssetRecord] = []
        for index in 0..<3 {
            let imported = index == 0 ? base.addingTimeInterval(-20) : base
            let image = ImportedAsset(sourceKey: "restore-\(index)", fileName: "restore-\(index).png",
                sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 10, pixelHeight: 10,
                mediaType: "image/png", firstSeenAt: imported, importedAt: imported, origin: .synthetic)
            let row = try await store.importAsset(image)
            let ticket = try await store.beginTraySelection(assetID: row.id, expectedRevision: row.visibilityRevision, fromHistory: false)
            await store.endTraySelection(ticket)
            selected.append(try #require(try await store.asset(id: row.id)))
        }
        try TrayDisplayPreferences(screenshotSeconds: 30).save(in: root)
        func makeModule() -> TrayModule {
            let module = TrayModule { change, report in
                TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                    pin: { Issue.record("Archive restoration attempted target input"); throw LibraryError.incompatible },
                    permission: { _, _ in .denied }, notify: change, report: report)
            }
            module.visibilityNow = { now }
            return module
        }
        let expired = selected[0], recent = selected[1], expiring = selected[2]
        let passive = makeModule()
        await passive.openArchive()
        let archiveSession = try #require(passive.archiveSession)
        #expect(!passive.active && !passive.connected && !passive.collectionEnabled)
        // This image is older than the saved 30s period, but younger than the
        // default 120s. A fresh archive-only owner must read the saved setting.
        #expect(await passive.archiveRestoration(expired, session: archiveSession) == nil)
        #expect(!(await passive.restoreArchiveImage(expired, session: archiveSession, confirmedRecovery: false)))
        #expect(try await store.asset(id: expired.id)?.visibilityRevision == expired.visibilityRevision)
        #expect(await passive.archiveRestoration(recent, session: archiveSession) == "恢复到托盘")
        passive.closeArchive(); await passive.finishStopping()

        let active = makeModule()
        try active.start(); await active.connect()
        defer { active.stop() }
        let session = try #require(active.archiveSession)
        #expect(await active.restoreArchiveImage(recent, session: session, confirmedRecovery: false))
        #expect(active.visibleIDs == [recent.id])
        #expect(try await store.asset(id: recent.id)?.image.importedAt == recent.image.importedAt)
        #expect(await active.archiveRestoration(expiring, session: session) == "恢复到托盘")
        now = base.addingTimeInterval(30)
        // The old detail can still hold an offered action when the deadline
        // passes. Executing it must neither mutate visibility nor claim success.
        #expect(!(await active.restoreArchiveImage(expiring, session: session, confirmedRecovery: false)))
        #expect(await active.archiveRestoration(expiring, session: session) == nil)
        #expect(try await store.asset(id: expiring.id)?.visibilityRevision == expiring.visibilityRevision)
        active.recomputeVisibleScreenshots()
        #expect(active.visibleIDs.isEmpty && active.warehouseRows.count == 3)
        let after = try await store.assets(includeUsed: true)
        #expect(after.map(\.sequence) == selected.map(\.sequence))
        #expect(after.map(\.image.importedAt) == selected.map(\.image.importedAt))
        active.stop(); await active.finishStopping()

        let malformed = Data("invalid-settings".utf8)
        let settings = root.appendingPathComponent(TrayDisplayPreferences.filename)
        try malformed.write(to: settings)
        let readable = makeModule()
        await readable.openArchive()
        let readableSession = try #require(readable.archiveSession)
        #expect(try await readable.archivePage(offset: 0, session: readableSession).entries.count == 3)
        #expect(!readable.active && !readable.connected && !readable.collectionEnabled)
        #expect(try Data(contentsOf: settings) == malformed)
        readable.closeArchive(); await readable.finishStopping()
    }
}
