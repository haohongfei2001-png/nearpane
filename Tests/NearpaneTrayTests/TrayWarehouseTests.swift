import AppKit
import Foundation
import SwiftUI
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct TrayWarehouseTests {
    private func image(_ index: Int, at date: Date, capturedAt: Date? = nil, importedAt: Date? = nil) -> ImportedAsset {
        .init(sourceKey: "warehouse-\(index)", fileName: "warehouse-\(index).png",
              sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 20,
              mediaType: "image/png", capturedAt: capturedAt, firstSeenAt: date,
              importedAt: importedAt ?? date, origin: .synthetic)
    }
    private func module(_ root: URL, store: QueueStore, files: (any TrayFileStorage)? = nil) -> TrayModule {
        TrayModule(fileStore: files) { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      pin: { throw LibraryError.incompatible }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
    }

    private func serviceNativeScroll(for seconds: TimeInterval) {
        // NSScrollView animation and the coordinator's Timer need a live RunLoop;
        // suspending the Swift task alone does not service them at their deadlines.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    @Test func fractionalBoardWidthsKeepTwoNativeColumnsAndTheCameraVisible() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-fractional-columns-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tray = module(root, store: try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation))
        let coordinator = TrayWarehouseScroll.Coordinator()
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 144))
        scroll.borderType = .noBorder; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
        let collection = NSCollectionView(), layout = NSCollectionViewFlowLayout()
        collection.collectionViewLayout = layout
        collection.register(TrayWarehouseScroll.WarehouseItem.self, forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
        collection.dataSource = coordinator; collection.delegate = coordinator
        scroll.documentView = collection; coordinator.scroll = scroll
        // A never-shown native window supplies the real backing-pixel grid.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 144),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(scroll)
        defer { window.close() }
        let slots: [TrayContentSlot] = [.shot(UUID()), .shot(UUID()), .shot(UUID()), .camera]
        for scale: CGFloat in [1, 2] {
            for width: CGFloat in [240, 205 + 1.0 / 3, 204 + 2.0 / 3, 216, 220, 420] {
                let cell = CGSize(width: TrayLayout.warehouseCellWidth(viewport: width, padding: 6, gap: 6,
                                                                      displayScale: scale), height: 63)
                coordinator.update(TrayWarehouseScroll(module: tray, slots: slots, viewport: NSSize(width: width, height: 144),
                    cell: cell, columnGap: 6, rowGap: 6, padding: 6, compactEntryHeight: nil,
                    hasOverflow: false, captureActive: false) { _, size in
                        AnyView(Color.clear.frame(width: size.width, height: size.height))
                    }, in: scroll)
                collection.layoutSubtreeIfNeeded(); scroll.layoutSubtreeIfNeeded()
                let frames = try (0..<4).map {
                    try #require(layout.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))).frame
                }
                #expect(frames[0].minY == frames[1].minY && frames[2].minY == frames[3].minY)
                #expect(frames[1].minX > frames[0].minX && frames[3].minX > frames[2].minX)
                #expect(scroll.contentView.bounds.contains(frames[3]))
            }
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
        #expect(tray.latestSlots == [.shot(recent.id), .shot(old.id), .camera])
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

    @Test func newestIsFirstAndEveryScreenshotRemainsInAcquisitionOrderForZeroThroughForty() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-warehouse-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        #expect(tray.slots == [.camera] && tray.rowCount == 1)
        var acquired: [UUID] = []
        for index in 0..<40 {
            let added = image(index, at: Date())
            acquired.append(added.id); _ = try await store.importAsset(added); await tray.refresh()
            let shots = tray.slots.compactMap { if case .shot(let id) = $0 { return id }; return nil }
            #expect(shots == Array(acquired.reversed()))
            #expect(tray.slots.filter { $0 == .camera }.count == 1)
            let camera = try #require(tray.latestSlots.firstIndex(of: .camera))
            #expect(tray.latestSlots.first == .shot(added.id))
            if index >= 2 { #expect(camera == 3) }
        }
        #expect(tray.visibleIDs.first == acquired.last)
        tray.stop(); await tray.finishStopping()
    }

    @Test func lateImportKeepsCaptureTimeOrderInTheCurrentTrayAndExpiredHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-capture-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let base = Date(timeIntervalSince1970: 1_800_000_000), imported = base.addingTimeInterval(100)
        let newest = image(0, at: base.addingTimeInterval(95), capturedAt: base.addingTimeInterval(90), importedAt: imported)
        let firstTie = image(1, at: base.addingTimeInterval(99), capturedAt: base.addingTimeInterval(80), importedAt: imported)
        let fallback = image(2, at: base.addingTimeInterval(70), importedAt: imported)
        let laterTie = image(3, at: base.addingTimeInterval(98), capturedAt: base.addingTimeInterval(80), importedAt: imported)
        let delayed = image(4, at: imported, capturedAt: base.addingTimeInterval(10), importedAt: imported)
        // These are real SQLite imports: the oldest capture completes last and
        // receives the highest sequence. Equal capture times use that stable tie.
        for value in [newest, firstTie, fallback, laterTie, delayed] { _ = try await store.importAsset(value) }
        let before = try await store.assets(includeUsed: true)
        let expected = [newest.id, laterTie.id, firstTie.id, fallback.id, delayed.id]
        #expect(before.map(\.id) == Array(expected.reversed()))
        #expect(before.first?.sequence == 5 && before.last?.sequence == 1)
        let tray = module(root, store: store)
        var now = imported
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        defer { tray.stop() }
        tray.setScreenshotDisplaySeconds(60)
        #expect(tray.warehouseRows.map(\.id) == expected)
        #expect(tray.visibleIDs == expected)
        #expect(tray.latestSlots == expected.prefix(3).map(TrayContentSlot.shot) + [.camera])
        now = imported.addingTimeInterval(61); tray.recomputeVisibleScreenshots()
        #expect(tray.visibleIDs.isEmpty && tray.latestSlots == [.camera])
        #expect(tray.slots == [.camera, .spacer] + expected.map(TrayContentSlot.shot))
        let after = try await store.assets(includeUsed: true)
        #expect(after.map(\.id) == before.map(\.id) && after.map(\.sequence) == before.map(\.sequence))
        #expect(after.map(\.image.capturedAt) == before.map(\.image.capturedAt))
        #expect(after.map(\.image.firstSeenAt) == before.map(\.image.firstSeenAt))
        #expect(after.map(\.image.importedAt) == before.map(\.image.importedAt))
        tray.stop(); await tray.finishStopping()
    }

    @Test func usedAndExpiredImagesReturnToTheirOriginalOrderWithoutMovingTheVisibleGapAnchor() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-promotion-return-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let old = (0..<7).map { image($0, at: base.addingTimeInterval(Double($0) - 300)) }
        let current = (7..<11).map { image($0, at: base.addingTimeInterval(Double($0 - 7) * 10)) }
        let one = current[0], two = current[1], three = current[2], four = current[3]
        for value in old + current { _ = try await store.importAsset(value) }
        let before = try await store.assets(includeUsed: true)
        let motherOrder = Array(before.map(\.id).reversed())
        let olderSlots = old.reversed().map { TrayContentSlot.shot($0.id) }
        let tray = module(root, store: store)
        var now = base.addingTimeInterval(35)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        defer { tray.stop() }
        tray.setScreenshotDisplaySeconds(60)

        let coordinator = TrayWarehouseScroll.Coordinator()
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 144))
        scroll.borderType = .noBorder; scroll.hasHorizontalScroller = false
        scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
        let collection = NSCollectionView(), layout = NSCollectionViewFlowLayout()
        collection.collectionViewLayout = layout
        collection.register(TrayWarehouseScroll.WarehouseItem.self, forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
        collection.dataSource = coordinator; collection.delegate = coordinator
        scroll.documentView = collection; coordinator.scroll = scroll
        func update() {
            coordinator.update(TrayWarehouseScroll(module: tray, slots: tray.slots, viewport: NSSize(width: 240, height: 144),
                cell: NSSize(width: 111, height: 63), columnGap: 6, rowGap: 6, padding: 6,
                compactEntryHeight: tray.hasCompactLatestRow ? 40 : nil,
                hasOverflow: true, captureActive: false) { _, _ in AnyView(EmptyView()) }, in: scroll)
        }
        func relativeY(of id: UUID) throws -> CGFloat {
            let index = try #require(tray.slots.firstIndex(of: .shot(id)))
            let frame = try #require(layout.layoutAttributesForItem(at: IndexPath(item: index, section: 0))).frame
            return frame.minY - scroll.contentView.bounds.minY
        }
        func expectProjection(_ slots: [TrayContentSlot]) {
            #expect(tray.slots == slots)
            #expect(tray.warehouseRows.map(\.id) == motherOrder)
            #expect(tray.slots.filter { $0 == .camera }.count == 1)
            let shots = tray.slots.compactMap { if case .shot(let id) = $0 { return id }; return nil }
            #expect(shots.count == motherOrder.count && Set(shots) == Set(motherOrder))
        }
        func select(_ image: ImportedAsset) async throws {
            // Exercise durable selection visibility, without claiming a browser
            // received an attachment or manufacturing an upload-start receipt.
            let row = try #require(try await store.asset(id: image.id))
            let ticket = try await store.beginTraySelection(assetID: image.id,
                expectedRevision: row.visibilityRevision, fromHistory: false)
            await store.endTraySelection(ticket)
            await tray.refresh()
        }
        expectProjection([.shot(four.id), .shot(three.id), .shot(two.id), .camera, .shot(one.id)] + olderSlots)
        update()
        // Row one ends at 138. At this boundary it is entirely offscreen;
        // the first visible image is `one`, six points below the viewport top.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 138)); coordinator.userScrolled(in: scroll)
        let anchor = try #require(tray.warehouseScrollAnchor)
        let visibleY = try relativeY(of: one.id)
        #expect(anchor.slot == .shot(one.id) && anchor.offsetWithinRow == -6 && visibleY == 6)
        try await select(two)
        expectProjection([.shot(four.id), .shot(three.id), .shot(one.id), .camera, .shot(two.id)] + olderSlots)
        update()
        #expect(tray.warehouseScrollAnchor == anchor)
        #expect(abs(try relativeY(of: one.id) - visibleY) <= 0.5)
        #expect(scroll.contentView.bounds.minY == 69)

        try await select(four)
        expectProjection([.shot(three.id), .shot(one.id), .camera, .spacer, .shot(four.id), .shot(two.id)] + olderSlots)
        now = base.addingTimeInterval(61); tray.recomputeVisibleScreenshots()
        expectProjection([.shot(three.id), .camera, .shot(four.id), .shot(two.id), .shot(one.id)] + olderSlots)
        try await select(three)
        expectProjection([.camera, .spacer] + motherOrder.map(TrayContentSlot.shot))
        let after = try await store.assets(includeUsed: true)
        #expect(after.map(\.id) == before.map(\.id) && after.map(\.sequence) == before.map(\.sequence))
        #expect(after.map(\.image.importedAt) == before.map(\.image.importedAt))
        #expect(after.map(\.image.firstSeenAt) == before.map(\.image.firstSeenAt))
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [false, true])
    func rowGapAnchorsTheFirstVisibleImageWithItsNegativeInset(compact: Bool) throws {
        let first = UUID()
        let geometry = TrayWarehouseScrollGeometry(slots: [.camera, .spacer, .shot(first), .shot(UUID())],
            cell: .init(width: 111, height: 63), gap: 6, padding: 6, compactEntryHeight: compact ? 40 : nil)
        let bottom = geometry.rowTop(0) + geometry.size(at: 0).height
        #expect(geometry.anchor(at: bottom - 0.25)?.slot == .camera)
        for offset in [bottom, bottom + 2, bottom + 5.75, bottom + 6] {
            let anchor = try #require(geometry.anchor(at: offset))
            #expect(anchor.slot == .shot(first))
            #expect(anchor.offsetWithinRow == offset - geometry.rowTop(1))
            #expect(geometry.offset(for: anchor) == offset)
        }
    }

    @Test func pixelAnchorSurvivesNewArrivalsAndExpiredLatestBlockWithoutPaging() throws {
        let ids = (0..<30).map { _ in UUID() }
        let original = TrayWarehouseScrollGeometry(slots: [.shot(ids[1]), .shot(ids[0]), .camera, .spacer] + ids.dropFirst(2).map(TrayContentSlot.shot),
            cell: .init(width: 111, height: 63), gap: 6, padding: 6)
        let offset: CGFloat = 314.25
        let anchor = try #require(original.anchor(at: offset))
        let withArrival = TrayWarehouseScrollGeometry(slots: [.shot(UUID()), .shot(ids[1]), .shot(ids[0]), .camera] + ids.dropFirst(2).map(TrayContentSlot.shot),
            cell: original.cell, gap: 6, padding: 6)
        let afterArrival = try #require(withArrival.offset(for: anchor))
        #expect(withArrival.anchor(at: afterArrival)?.slot == anchor.slot)
        #expect(abs((withArrival.anchor(at: afterArrival)?.offsetWithinRow ?? 0) - anchor.offsetWithinRow) < 0.001)
        let expired = TrayWarehouseScrollGeometry(slots: [.camera, .spacer] + ids.map(TrayContentSlot.shot),
            cell: original.cell, gap: 6, padding: 6)
        #expect(expired.anchor(at: try #require(expired.offset(for: anchor)))?.slot == anchor.slot)
        #expect(original.anchor(at: 0) == nil && original.anchor(at: 8.25) != original.anchor(at: 16.5))
    }

    @Test func nativeGestureKeepsHistoryExpandedUntilScrollingHasSettled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-gesture-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        for index in 0..<10 { _ = try await store.importAsset(image(index, at: .now.addingTimeInterval(-300))) }
        let tray = module(root, store: store)
        try tray.start()
        await tray.connect()
        defer { tray.stop() }
        let coordinator = TrayWarehouseScroll.Coordinator()
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 52))
        scroll.borderType = .noBorder
        scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
        let collection = NSCollectionView()
        collection.collectionViewLayout = NSCollectionViewFlowLayout()
        collection.register(TrayWarehouseScroll.WarehouseItem.self, forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
        collection.dataSource = coordinator
        collection.delegate = coordinator
        scroll.documentView = collection
        coordinator.scroll = scroll
        func layout(height: CGFloat) {
            coordinator.update(TrayWarehouseScroll(module: tray, slots: tray.slots, viewport: NSSize(width: 240, height: height),
                cell: NSSize(width: 111, height: 63), columnGap: 6, rowGap: 6, padding: 6, compactEntryHeight: 40,
                hasOverflow: tray.hasScrollableOverflow, captureActive: false) { _, _ in AnyView(EmptyView()) }, in: scroll)
        }
        // Deliver only to this unshown NSScrollView. CoreGraphics uses 1/2/4 for touch
        // began/changed/ended and 1/2/3 for the corresponding momentum phases.
        func wheel(_ delta: Int32, touch: Int64 = 0, momentum: Int64 = 0) throws {
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                          wheel1: delta, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: touch)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            let event = try #require(NSEvent(cgEvent: cg))
            scroll.scrollWheel(with: event)
        }
        func sample(_ y: CGFloat) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            coordinator.userScrolled(in: scroll)
        }

        layout(height: 52)
        #expect(tray.rowCount == 1)
        try wheel(2, touch: 1)
        sample(0.8) // A latest-directed touch can rebound slightly into the document.
        #expect(tray.rowCount == 1)
        try wheel(-3, touch: 2)
        sample(12)
        #expect(tray.rowCount == 2)
        layout(height: 144)
        try wheel(3, touch: 2)
        sample(0)
        // The native clip can advance before the live notification on a height-only relayout.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 8))
        layout(height: 135)
        #expect(scroll.contentView.bounds.minY == 8)
        sample(0)
        #expect(tray.rowCount == 2) // Momentary contact with latest during a live reversal.
        serviceNativeScroll(for: 0.3)
        #expect(tray.rowCount == 2) // A finger held stationary is still tracking.
        try wheel(-3, touch: 2)
        sample(35)
        #expect(tray.rowCount == 2 && scroll.contentView.bounds.minY == 35)
        try wheel(0, touch: 4)
        try wheel(1, momentum: 1)
        try wheel(2, momentum: 2)
        sample(0)
        #expect(tray.rowCount == 2) // Inertia at the latest boundary still owns the viewport.
        try wheel(0, momentum: 3)
        serviceNativeScroll(for: 0.3)
        #expect(tray.rowCount == 1 && tray.warehouseScrollAnchor == nil,
                "After momentum end: clipY=\(scroll.contentView.bounds.minY), browsing=\(tray.browsingWarehouse), anchor=\(String(describing: tray.warehouseScrollAnchor))")

        layout(height: 52)
        try wheel(-3)
        sample(12)
        #expect(tray.rowCount == 2)
        try wheel(3)
        sample(0)
        #expect(tray.rowCount == 2) // Unphased mouse wheels form a burst.
        serviceNativeScroll(for: 0.3)
        #expect(tray.rowCount == 1)
        // A prospective touch has no scroll lifecycle and must not consume a later
        // direct accessibility action. A tracked scroller has an explicit end.
        try wheel(0, touch: 128)
        sample(15)
        #expect(tray.rowCount == 2)
        sample(0)
        #expect(tray.rowCount == 1)
        coordinator.startedLiveScroll()
        sample(16)
        sample(0)
        #expect(tray.rowCount == 2)
        coordinator.endedLiveScroll()
        serviceNativeScroll(for: 0.3)
        #expect(tray.rowCount == 1)
        // If the momentum end is delivered to another window, settle after inertia
        // stops. There is deliberately no such timeout for a stationary finger.
        try wheel(-3, touch: 1)
        sample(20)
        try wheel(0, touch: 4)
        try wheel(2, momentum: 1)
        sample(0)
        #expect(tray.rowCount == 2)
        serviceNativeScroll(for: 0.4)
        #expect(tray.rowCount == 1)
        TrayWarehouseScroll.dismantleNSView(scroll, coordinator: coordinator)
    }

    @Test func singleHistoricalImageKeepsItsSizeAndScrollPositionWhenTheEmptyBoardExpands() throws {
        let shot = TrayContentSlot.shot(UUID())
        let geometry = TrayWarehouseScrollGeometry(slots: [.camera, .spacer, shot],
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
        let empty = TrayWarehouseScrollGeometry(slots: [.camera], cell: geometry.cell,
            gap: 6, padding: 6, compactEntryHeight: 40)
        #expect(empty.documentHeight(viewport: 52, hasOverflow: false) == 52)
    }

    @Test(arguments: [false, true])
    func singleExpiredImageRemainsReachableAfterANativeWheelBurst(phased: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-single-image-scroll-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var now = Date()
        let original = image(0, at: now)
        _ = try await store.importAsset(original)
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        defer { tray.stop() }
        try #require(tray.visibleIDs == [original.id])
        tray.setScreenshotDisplaySeconds(10)
        now = now.addingTimeInterval(11)
        tray.recomputeVisibleScreenshots()
        try #require(tray.visibleIDs.isEmpty && tray.warehouseRows.count == 1 && tray.rowCount == 1)

        let coordinator = TrayWarehouseScroll.Coordinator()
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 52))
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none; scroll.verticalScrollElasticity = .automatic
        scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
        scroll.contentView.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        let collection = NSCollectionView()
        collection.backgroundColors = [.clear]; collection.isSelectable = false
        collection.collectionViewLayout = NSCollectionViewFlowLayout()
        collection.register(TrayWarehouseScroll.WarehouseItem.self, forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
        collection.dataSource = coordinator; collection.delegate = coordinator
        scroll.documentView = collection; coordinator.scroll = scroll
        // Match production notifications, including movement AppKit applies after
        // scrollWheel returns. No event is posted to the desktop or user window.
        for name in [NSScrollView.willStartLiveScrollNotification, NSScrollView.didLiveScrollNotification,
                     NSScrollView.didEndLiveScrollNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: scroll, queue: .main) { [weak coordinator] note in
                let name = note.name
                MainActor.assumeIsolated {
                    guard let coordinator, let scroll = coordinator.scroll else { return }
                    switch name {
                    case NSScrollView.willStartLiveScrollNotification: coordinator.startedLiveScroll()
                    case NSScrollView.didEndLiveScrollNotification: coordinator.endedLiveScroll()
                    default: coordinator.userScrolled(in: scroll)
                    }
                }
            }
            coordinator.observers.append(observer)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 144),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(scroll) // The window is never ordered or activated.
        defer { TrayWarehouseScroll.dismantleNSView(scroll, coordinator: coordinator); window.close() }
        var height: CGFloat = 0
        func layoutIfNeeded() {
            let next: CGFloat = tray.rowCount == 1 ? 52 : 144
            if height != next {
                height = next
                coordinator.update(TrayWarehouseScroll(module: tray, slots: tray.slots,
                    viewport: NSSize(width: 240, height: height), cell: NSSize(width: 111, height: 63),
                    columnGap: 6, rowGap: 6, padding: 6, compactEntryHeight: 40,
                    hasOverflow: tray.hasScrollableOverflow, captureActive: tray.captureSessionActive) { slot, size in
                        AnyView(Text(String(describing: slot)).lineLimit(1).frame(width: size.width, height: size.height))
                    }, in: scroll)
            }
            scroll.layoutSubtreeIfNeeded(); collection.layoutSubtreeIfNeeded()
        }
        func visibleItems() -> Set<String> {
            layoutIfNeeded()
            let viewport = collection.convert(scroll.contentView.bounds, from: scroll.contentView)
            return Set(collection.indexPathsForVisibleItems().compactMap { index -> String? in
                guard let item = collection.item(at: index), !item.view.isHiddenOrHasHiddenAncestor,
                      item.view.alphaValue > 0, let identity = item.representedObject as? String else { return nil }
                let shown = collection.convert(item.view.bounds, from: item.view).intersection(viewport)
                return !shown.isNull && shown.width > 0.5 && shown.height > 0.5 ? identity : nil
            })
        }
        func wheel(_ delta: Int32, phase: Int64 = 0) throws {
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                          wheel1: delta, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            let event = try #require(NSEvent(cgEvent: cg))
            let expectedPhase: NSEvent.Phase = phase == 1 ? .began : phase == 2 ? .changed : phase == 4 ? .ended : []
            #expect(event.phase == expectedPhase && event.momentumPhase.isEmpty && event.hasPreciseScrollingDeltas)
            scroll.scrollWheel(with: event)
            layoutIfNeeded()
        }
        let shot = String(describing: TrayContentSlot.shot(original.id))
        layoutIfNeeded()
        serviceNativeScroll(for: 0.04)
        try #require(visibleItems().contains("camera") && !visibleItems().contains(shot))
        // Reproduce the legacy acceptance burst: one expired image, 52 → 144 pt,
        // 32 continuous events. The phased case preserves native rebound behavior.
        for index in 0..<32 {
            try wheel(-160, phase: phased ? (index == 0 ? 1 : index == 31 ? 4 : 2) : 0)
            serviceNativeScroll(for: 0.06)
            layoutIfNeeded()
        }
        serviceNativeScroll(for: 0.5)
        let history = visibleItems()
        #expect(tray.rowCount == 2 && scroll.contentView.bounds.height == 144)
        #expect(history.contains(shot) && !history.contains("camera"))
        #expect(scroll.contentView.bounds.minY <= collection.frame.height - scroll.contentView.bounds.height + 0.5)
        if phased { try wheel(0, phase: 1); serviceNativeScroll(for: 0.06) }
        for _ in 0..<32 {
            try wheel(160, phase: phased ? 2 : 0)
            serviceNativeScroll(for: 0.06)
            if visibleItems().contains("camera"), scroll.contentView.bounds.minY <= 0.5 { break }
        }
        if phased { try wheel(0, phase: 4) }
        serviceNativeScroll(for: 0.5)
        let latest = visibleItems()
        #expect(latest.contains("camera") && !latest.contains(shot))
        #expect(tray.rowCount == 1 && scroll.contentView.bounds.height == 52)
        #expect(tray.warehouseRows.count == 1 && tray.visibleIDs.isEmpty)
        #expect(try await store.assets(includeUsed: true).count == 1)
        tray.stop(); await tray.finishStopping()
    }

    @Test func arrivalExpiryAndFeedbackPressureKeepTheHistoricalAnchorUntilTheUserScrolls() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-anchor-sequence-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tray = module(root, store: try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation))
        let coordinator = TrayWarehouseScroll.Coordinator()
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 144))
        scroll.borderType = .noBorder; scroll.hasHorizontalScroller = false
        scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
        let collection = NSCollectionView(), layout = NSCollectionViewFlowLayout()
        collection.collectionViewLayout = layout
        collection.register(TrayWarehouseScroll.WarehouseItem.self, forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
        collection.dataSource = coordinator; collection.delegate = coordinator
        scroll.documentView = collection; coordinator.scroll = scroll
        let ids = (0..<16).map { _ in UUID() }, incoming = UUID()
        let original: [TrayContentSlot] = [.shot(ids[2]), .shot(ids[1]), .shot(ids[0]), .camera] + ids.dropFirst(3).map(TrayContentSlot.shot)
        let arrival: [TrayContentSlot] = [.shot(ids[1]), .shot(ids[0]), .shot(incoming), .camera] + ids.dropFirst(2).map(TrayContentSlot.shot)
        let expired: [TrayContentSlot] = [.camera, .spacer, .shot(incoming)] + ids.map(TrayContentSlot.shot)
        func update(_ slots: [TrayContentSlot], compact: CGFloat? = nil, height: CGFloat = 144) {
            coordinator.update(TrayWarehouseScroll(module: tray, slots: slots, viewport: NSSize(width: 240, height: height),
                cell: NSSize(width: 111, height: 63), columnGap: 6, rowGap: 6, padding: 6,
                compactEntryHeight: compact, hasOverflow: true, captureActive: false) { _, _ in AnyView(EmptyView()) }, in: scroll)
        }
        func relativeY(_ slots: [TrayContentSlot]) throws -> CGFloat {
            let index = try #require(slots.firstIndex(of: .shot(ids[3])))
            let frame = try #require(layout.layoutAttributesForItem(at: IndexPath(item: index, section: 0))).frame
            return frame.minY - scroll.contentView.bounds.minY
        }
        update(original)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 160)); coordinator.userScrolled(in: scroll)
        let anchor = try #require(tray.warehouseScrollAnchor)
        let before = try relativeY(original)
        let browsingRows = tray.rowCount
        update(original) // A no-op update must not write to the live scroll view.
        #expect(scroll.contentView.bounds.minY == 160 && tray.rowCount == browsingRows)
        update(original, height: 120) // A 40pt footer in a 160pt horizontal board.
        #expect(abs(try relativeY(original) - before) <= 0.5)
        // AppKit may advance the native clip between the last notified anchor
        // and a height-only update. Resizing must not rewind that newer offset.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 235))
        update(original, height: 144)
        #expect(scroll.contentView.bounds.minY == 235)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 160)); coordinator.userScrolled(in: scroll)
        update(arrival) // The retained image moves from the first to the second column.
        try await Task.sleep(for: .milliseconds(20))
        #expect(tray.warehouseScrollAnchor == anchor)
        #expect(abs(try relativeY(arrival) - before) <= 0.5)
        update(arrival) // Redraws must keep that same image, even in column two.
        #expect(tray.warehouseScrollAnchor == anchor)
        update(expired, compact: 40) // It moves back to the first column on the following row.
        try await Task.sleep(for: .milliseconds(20))
        #expect(tray.warehouseScrollAnchor == anchor)
        #expect(abs(try relativeY(expired) - before) <= 0.5)
        scroll.contentView.scroll(to: .zero); coordinator.userScrolled(in: scroll)
        update(arrival, height: 120)
        try await Task.sleep(for: .milliseconds(20))
        let cameraIndex = try #require(arrival.firstIndex(of: .camera))
        let camera = try #require(layout.layoutAttributesForItem(at: IndexPath(item: cameraIndex, section: 0))).frame
        #expect(scroll.contentView.bounds.contains(camera)) // Pressure cannot cover the latest entry.
        try await Task.sleep(for: .milliseconds(10))
        #expect(!tray.browsingWarehouse && tray.historyScrollOffset == 0)
        update(arrival)
        #expect(scroll.contentView.bounds.minY == 0) // A real return to latest clears the retained anchor.
    }

    @Test func horizontalPressureKeepsCancelVisibleAndRestoresBothHistoryAxes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-horizontal-history-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tray = module(root, store: try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation))
        let coordinator = TrayWarehouseScroll.Coordinator()
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 120, height: 144))
        scroll.borderType = .noBorder; scroll.scrollerStyle = .overlay
        scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
        let collection = NSCollectionView(), layout = NSCollectionViewFlowLayout()
        collection.collectionViewLayout = layout
        collection.register(TrayWarehouseScroll.WarehouseItem.self, forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
        collection.dataSource = coordinator; collection.delegate = coordinator
        scroll.documentView = collection; coordinator.scroll = scroll
        defer { TrayWarehouseScroll.dismantleNSView(scroll, coordinator: coordinator) }
        let slots: [TrayContentSlot] = (0..<3).map { _ in .shot(UUID()) } + [.camera]
            + (0..<12).map { _ in .shot(UUID()) }
        func update(captureActive: Bool, width: CGFloat = 120) {
            coordinator.update(TrayWarehouseScroll(module: tray, slots: slots, viewport: NSSize(width: width, height: 144),
                cell: NSSize(width: 111, height: 63), columnGap: 6, rowGap: 6, padding: 6,
                compactEntryHeight: nil, hasOverflow: true, captureActive: captureActive) { _, _ in AnyView(EmptyView()) }, in: scroll)
        }
        update(captureActive: false)
        #expect(collection.frame.width == 240 && scroll.hasHorizontalScroller)
        scroll.contentView.scroll(to: NSPoint(x: 50, y: 160)); coordinator.userScrolled(in: scroll)
        let anchor = tray.warehouseScrollAnchor
        update(captureActive: true)
        let camera = try #require(collection.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: 3, section: 0))).frame
        #expect(camera == NSRect(x: 123, y: 75, width: 111, height: 63))
        #expect(scroll.contentView.bounds.contains(camera))
        #expect(!scroll.hasHorizontalScroller)
        update(captureActive: false)
        #expect(scroll.contentView.bounds.minX == 50 && scroll.contentView.bounds.minY == 160)
        #expect(tray.warehouseScrollAnchor == anchor && scroll.hasHorizontalScroller)
        scroll.contentView.scroll(to: NSPoint(x: 60, y: 160)); coordinator.userScrolled(in: scroll)
        update(captureActive: false)
        #expect(scroll.contentView.bounds.minX == 60) // A redraw must not rewind native horizontal input.
        update(captureActive: false, width: 240)
        let expandedCamera = try #require(collection.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: 3, section: 0))).frame
        #expect(expandedCamera == camera) // Returning to the full-width board must preserve both columns.
        #expect(scroll.contentView.bounds.minY == 160 && !scroll.hasHorizontalScroller)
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

    @Test func remountAfterFullscreenCollapseRestoresTheSameHistoryImageAndOffset() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-remount-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tray = module(root, store: try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation))
        let ids = (0..<20).map { _ in UUID() }
        let slots: [TrayContentSlot] = [.shot(ids[2]), .shot(ids[1]), .shot(ids[0]), .camera]
            + ids.dropFirst(3).map(TrayContentSlot.shot)
        func mounted(height: CGFloat) -> (TrayWarehouseScroll.Coordinator, TrayWarehouseScroll.CaptureAwareScrollView) {
            let coordinator = TrayWarehouseScroll.Coordinator()
            let scroll = TrayWarehouseScroll.CaptureAwareScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: height))
            scroll.borderType = .noBorder; scroll.hasHorizontalScroller = false
            scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
            let collection = NSCollectionView()
            collection.collectionViewLayout = NSCollectionViewFlowLayout()
            collection.register(TrayWarehouseScroll.WarehouseItem.self, forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
            collection.dataSource = coordinator; collection.delegate = coordinator
            scroll.documentView = collection; coordinator.scroll = scroll
            coordinator.update(TrayWarehouseScroll(module: tray, slots: slots, viewport: NSSize(width: 240, height: height),
                cell: NSSize(width: 111, height: 63), columnGap: 6, rowGap: 6, padding: 6,
                compactEntryHeight: nil, hasOverflow: true, captureActive: false) { _, _ in AnyView(EmptyView()) }, in: scroll)
            return (coordinator, scroll)
        }
        let (first, original) = mounted(height: 144)
        original.contentView.scroll(to: NSPoint(x: 0, y: 161.5)); first.userScrolled(in: original)
        let saved = try #require(tray.warehouseScrollAnchor)
        let offset = original.contentView.bounds.minY
        TrayWarehouseScroll.dismantleNSView(original, coordinator: first)
        let (second, restored) = mounted(height: 120)
        #expect(abs(restored.contentView.bounds.minY - offset) <= 0.5)
        #expect(tray.warehouseScrollAnchor == saved)
        restored.contentView.scroll(to: .zero); second.userScrolled(in: restored)
        #expect(tray.warehouseScrollAnchor == nil)
        TrayWarehouseScroll.dismantleNSView(restored, coordinator: second)
        let (third, latest) = mounted(height: 144)
        #expect(latest.contentView.bounds.minY == 0)
        TrayWarehouseScroll.dismantleNSView(latest, coordinator: third)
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
        #expect(reachable == tray.files.map(\.id) && reachable.count == 7 && Set(reachable).count == 7)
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
