import AppKit
import Foundation
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct TrayWarehouseTests {
    private func image(_ index: Int, at date: Date) -> ImportedAsset {
        .init(sourceKey: "warehouse-\(index)", fileName: "warehouse-\(index).png",
              sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 20,
              mediaType: "image/png", firstSeenAt: date, importedAt: date, origin: .synthetic)
    }
    private func module(_ root: URL, store: QueueStore, files: (any TrayFileStorage)? = nil) -> TrayModule {
        TrayModule(fileStore: files) { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      pin: { throw LibraryError.incompatible }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
    }

    @Test func deadlinesArePerImportAndSettingsRestartWakeDoNotDeleteOrResetThem() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-warehouse-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        let old = image(0, at: now.addingTimeInterval(-121)), recent = image(1, at: now.addingTimeInterval(-60))
        _ = try await store.importAsset(old); _ = try await store.importAsset(recent)
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        #expect(tray.visibleIDs == [recent.id] && tray.warehouseRows.count == 2)
        #expect(tray.slots.filter { $0 == .camera }.count == 1)
        #expect(tray.slots.last == .shot(old.id))
        tray.setScreenshotDisplaySeconds(30)
        #expect(tray.visibleIDs.isEmpty && tray.warehouseRows.count == 2 && tray.rowCount == 1)
        #expect(try await store.assets().count == 2) // Expiry is presentation, not a database mutation.
        tray.setScreenshotDisplaySeconds(300)
        #expect(tray.visibleIDs == [recent.id, old.id])
        let camera = try #require(tray.latestSlots.firstIndex(of: .camera))
        #expect(tray.latestSlots[camera - 1] == .shot(recent.id))
        tray.stop(); await tray.finishStopping()

        let reopened = module(root, store: store)
        reopened.visibilityNow = { now }
        try reopened.start(); await reopened.connect()
        #expect(reopened.screenshotDisplaySeconds == 300 && reopened.visibleIDs == [recent.id, old.id])
        reopened.visibilityNow = { now.addingTimeInterval(3600) }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        for _ in 0..<50 where !reopened.visibleIDs.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(reopened.visibleIDs.isEmpty && reopened.warehouseRows.count == 2)
        #expect(try await store.asset(id: old.id)?.image.importedAt == old.importedAt)
        #expect(try await store.assets(includeUsed: true).count == 2)
        reopened.stop(); await reopened.finishStopping()
    }

    @Test func newestIsAdjacentToCameraAndEveryScreenshotExistsExactlyOnceForZeroThroughForty() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-warehouse-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        #expect(tray.slots == [.camera, .folder] && tray.rowCount == 1)
        var newest: UUID?
        for index in 0..<40 {
            let added = image(index, at: Date())
            newest = added.id; _ = try await store.importAsset(added); await tray.refresh()
            let shots = tray.slots.compactMap { if case .shot(let id) = $0 { return id }; return nil }
            #expect(shots.count == index + 1 && Set(shots).count == shots.count)
            #expect(tray.slots.filter { $0 == .camera }.count == 1)
            let camera = try #require(tray.latestSlots.firstIndex(of: .camera))
            #expect(tray.latestSlots[camera - 1] == .shot(added.id))
            if index >= 2 { #expect(camera == 3) }
        }
        #expect(tray.visibleIDs.first == newest)
        tray.stop(); await tray.finishStopping()
    }

    @Test func pixelAnchorSurvivesNewArrivalsAndExpiredLatestBlockWithoutPaging() throws {
        let ids = (0..<30).map { _ in UUID() }
        let original = TrayWarehouseScrollGeometry(slots: [.shot(ids[1]), .shot(ids[0]), .camera, .folder] + ids.dropFirst(2).map(TrayContentSlot.shot),
            cell: .init(width: 111, height: 63), gap: 6, padding: 6)
        let offset: CGFloat = 314.25
        let anchor = try #require(original.anchor(at: offset))
        let withArrival = TrayWarehouseScrollGeometry(slots: [.shot(UUID()), .shot(ids[1]), .shot(ids[0]), .camera] + ids.dropFirst(2).map(TrayContentSlot.shot),
            cell: original.cell, gap: 6, padding: 6)
        let afterArrival = try #require(withArrival.offset(for: anchor))
        #expect(withArrival.anchor(at: afterArrival)?.slot == anchor.slot)
        #expect(abs((withArrival.anchor(at: afterArrival)?.offsetWithinRow ?? 0) - anchor.offsetWithinRow) < 0.001)
        let expired = TrayWarehouseScrollGeometry(slots: [.camera, .folder] + ids.map(TrayContentSlot.shot),
            cell: original.cell, gap: 6, padding: 6)
        #expect(expired.anchor(at: try #require(expired.offset(for: anchor)))?.slot == anchor.slot)
        #expect(original.anchor(at: 0) == nil && original.anchor(at: 8.25) != original.anchor(at: 16.5))
    }

    @Test func singleHistoricalImageKeepsItsSizeAndScrollPositionWhenTheEmptyBoardExpands() throws {
        let shot = TrayContentSlot.shot(UUID())
        let geometry = TrayWarehouseScrollGeometry(slots: [.camera, .folder, shot],
            cell: .init(width: 111, height: 63), gap: 6, padding: 6, compactEntryHeight: 40)
        let scrolled: CGFloat = 12.5
        let anchor = try #require(geometry.anchor(at: scrolled))
        let expandedHeight = geometry.documentHeight(viewport: 144, hasOverflow: true)
        #expect(expandedHeight - 144 >= scrolled)
        #expect(geometry.offset(for: anchor) == scrolled)
        #expect(geometry.size(at: 0).height == 40 && geometry.size(at: 2).height == 63)
        let historyOffset = expandedHeight - 144
        #expect(geometry.rowTop(1) - historyOffset == 6)
        #expect(geometry.rowTop(0) + geometry.firstRowHeight <= historyOffset)
        // With no history, the compact board has no phantom extra page.
        let empty = TrayWarehouseScrollGeometry(slots: [.camera, .folder], cell: geometry.cell,
            gap: 6, padding: 6, compactEntryHeight: 40)
        #expect(empty.documentHeight(viewport: 52, hasOverflow: false) == 52)
    }

    @Test func activeCaptureShowsTheWholeCancelCellWhenOnlyOneContentRowFits() throws {
        let slots = (0..<3).map { _ in TrayContentSlot.shot(UUID()) } + [.camera]
        let geometry = TrayWarehouseScrollGeometry(slots: slots, cell: .init(width: 111, height: 63), gap: 6, padding: 6)
        let offset = geometry.captureOffset(viewport: 76)
        #expect(offset > 0)
        #expect(geometry.rowTop(1) - offset >= 0)
        #expect(geometry.rowTop(1) - offset + geometry.size(at: 3).height <= 76)
        let clip = TrayWarehouseScroll.CaptureAwareClipView(frame: CGRect(x: 0, y: 0, width: 240, height: 76))
        clip.captureOffset = offset
        let attemptedHistoryScroll = clip.constrainBoundsRect(CGRect(x: 0, y: 600, width: 240, height: 76))
        #expect(attemptedHistoryScroll.minY == offset)
        clip.captureOffset = nil
    }

    @Test func moreThanThreeFilesRemainReachableWithoutAdoptingScreenshotExpiry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-file-overflow-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let files = TrayFileStore(root: root.appendingPathComponent("files"))
        let tray = module(root, store: store, files: files)
        try tray.start(); await tray.connect()
        let originals = (0..<7).map { root.appendingPathComponent("item-\($0).txt") }
        for file in originals { try Data(file.lastPathComponent.utf8).write(to: file) }
        await tray.importFiles(originals)
        #expect(tray.files.count == 7)
        let reachable = tray.slots.compactMap { if case .file(let id) = $0 { return id }; return nil }
        #expect(reachable.count == 7 && Set(reachable).count == 7)
        #expect(tray.hasScrollableOverflow)
        let now = Date().addingTimeInterval(90)
        tray.visibilityNow = { now }
        tray.setScreenshotDisplaySeconds(30)
        #expect(tray.files.count == 7)
        tray.setFileDisplaySeconds(60)
        for _ in 0..<50 where !tray.files.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(tray.files.isEmpty)
        let preserved = try await files.recent(now: now)
        #expect(preserved.count == 7)
        for file in preserved { #expect(try Data(contentsOf: file.url) == Data(file.url.lastPathComponent.utf8)) }
        tray.stop(); await tray.finishStopping()
    }

    @Test func nativeWarehouseCellDoesNotActivateThePanelBeforePinningTheBrowserDraft() {
        let item = TrayWarehouseScroll.WarehouseItem()
        #expect(!item.view.needsPanelToBecomeKey && item.view.acceptsFirstMouse(for: nil))
    }

    @Test func systemScrollerPreferenceCannotConsumeTheSecondColumn() {
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 52))
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 500))
        // Reproduce both a late AppKit preference update and rebuilding the
        // scroller when capture ends, with genuine scrollable native content.
        for hasScroller in [true, false, true] {
            scroll.hasVerticalScroller = hasScroller
            scroll.scrollerStyle = .legacy
            scroll.tile()
            #expect(scroll.scrollerStyle == .overlay)
            #expect(abs(scroll.contentView.bounds.width - 240) <= 0.5)
        }
    }

    @Test func savedDurationsAndExplicitOffSurviveWithoutOverwritingLegacyOrUnreadableSettings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-warehouse-settings-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("lifecycle-settings.json")
        let bytes = Data(#"{"archiveAfterSeconds":90}"#.utf8)
        try bytes.write(to: legacy)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == 90)
        try TrayDisplayPreferences(screenshotSeconds: nil).save(in: root)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == nil)
        #expect(try Data(contentsOf: legacy) == bytes)
        let bad = Data(#"{"version":99,"screenshotSeconds":120}"#.utf8)
        let canonical = root.appendingPathComponent(TrayDisplayPreferences.filename)
        try bad.write(to: canonical)
        #expect(throws: (any Error).self) { try TrayDisplayPreferences.load(in: root) }
        #expect(try Data(contentsOf: canonical) == bad)
        #expect(throws: (any Error).self) { try TrayDisplayPreferences(screenshotSeconds: -1).save(in: root) }
        #expect(try Data(contentsOf: canonical) == bad)
    }
}
