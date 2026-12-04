import Foundation
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor struct TrayRetainedScreenshotTests {
    @Test func explicitReuseKeepsTimeOrderAndCameraWithoutRenewingOriginalDeadlines() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-retained-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let start = Date()
        let images = (0..<4).map { index in
            ImportedAsset(sourceKey: "retained-\(index)", fileName: "retained-\(index).png",
                sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 20,
                mediaType: "image/png", firstSeenAt: start.addingTimeInterval(Double(index) * 5),
                importedAt: start.addingTimeInterval(Double(index) * 5), origin: .synthetic)
        }
        for image in images { _ = try await store.importAsset(image) }
        var now = start.addingTimeInterval(16)
        func makeModule() -> TrayModule {
            let module = TrayModule(productAttachments: true) { changed, report in
                TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                    pin: { throw LibraryError.incompatible }, permission: { _, _ in .granted },
                    notify: changed, report: report)
            }
            module.visibilityNow = { now }
            return module
        }
        let tray = makeModule()
        try tray.start(); await tray.connect(); await tray.authorizeAttachments()
        tray.setScreenshotDisplaySeconds(60)
        let order = Array(images.reversed().map(\.id))
        let latest = tray.latestSlots
        #expect(latest == [.shot(order[0]), .shot(order[1]), .shot(order[2]), .camera])
        func click(_ id: UUID, in module: TrayModule) async throws {
            let row = try #require(module.warehouseRows.first { $0.id == id })
            let press = try #require(module.beginPress(row))
            await module.finishPress(press)
        }
        // A failed target lookup still completes durable tray selection. Repeated
        // explicit clicks must preserve layout and use fresh visibility revisions.
        for id in [images[3].id, images[1].id, images[3].id] {
            try await click(id, in: tray)
            #expect(tray.visibleIDs == order && tray.latestSlots == latest)
            #expect(tray.slots.compactMap { if case .shot(let id) = $0 { id } else { nil } } == order)
            let row = try #require(try await store.asset(id: id))
            #expect(row.visibility == .swallowed && row.visibilityReason == .traySelection)
            #expect(row.activeOperationID == nil)
        }
        tray.stop(); await tray.finishStopping()
        let reopened = makeModule()
        try reopened.start(); await reopened.connect(); await reopened.authorizeAttachments()
        #expect(reopened.visibleIDs == order && reopened.latestSlots == latest)
        #expect(reopened.screenshotDisplaySeconds == 60)

        now = start.addingTimeInterval(61)
        reopened.recomputeVisibleScreenshots()
        #expect(reopened.visibleIDs == Array(order.prefix(3)))
        #expect(reopened.slots.compactMap { if case .shot(let id) = $0 { id } else { nil } } == order)
        now = start.addingTimeInterval(74)
        reopened.recomputeVisibleScreenshots()
        #expect(reopened.visibleIDs == [images[3].id])
        try await click(images[3].id, in: reopened)
        #expect(reopened.latestSlots == [.shot(images[3].id), .camera])
        now = start.addingTimeInterval(76)
        reopened.recomputeVisibleScreenshots()
        #expect(reopened.visibleIDs.isEmpty && reopened.latestSlots == [.camera] && reopened.rowCount == 1)
        #expect(reopened.warehouseRows.count == 4)
        #expect(reopened.slots.compactMap { if case .shot(let id) = $0 { id } else { nil } } == order)
        let expired = try #require(try await store.asset(id: images[3].id))
        let session = try #require(reopened.archiveSession)
        // The old store operation is possible but would not change the original
        // deadline. Do not expose a "restore" action that leaves the tile expired.
        #expect(try await store.canRestoreToQueue(expired.id))
        #expect(await reopened.archiveRestoration(expired, session: session) == nil)
        #expect(!(await reopened.restoreArchiveImage(expired, session: session, confirmedRecovery: false)))
        // The ordinary history selection remains directly available. This fixture
        // deliberately fails target lookup; it does not prove real draft appending.
        try await click(expired.id, in: reopened)
        #expect(reopened.visibleIDs.isEmpty)
        let reselected = try #require(try await store.asset(id: expired.id))
        #expect(reselected.visibilityRevision > expired.visibilityRevision && reselected.activeOperationID == nil)
        let retained = try await store.assets(includeUsed: true)
        #expect(retained.count == 4)
        for image in images {
            #expect(retained.first { $0.id == image.id }?.image.importedAt == image.importedAt)
        }
        reopened.stop(); await reopened.finishStopping()
    }
}
