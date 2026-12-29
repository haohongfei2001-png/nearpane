import AppKit
import Foundation
import SwiftUI
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct TrayWarehouseTests {
    @Test func aShortTrayReservesTheFullImageRowBeforeItsNotice() {
        #expect(TrayLayout.noticeAtSide(height: 92, padding: 6, notice: 40))
        #expect(TrayLayout.noticeAtSide(height: 114, padding: 6, notice: 40))
        #expect(!TrayLayout.noticeAtSide(height: 115, padding: 6, notice: 40))
        #expect(!TrayLayout.noticeAtSide(height: 68, padding: 6, notice: 0))
        #expect(TrayLayout.noticeAtSide(height: 144, padding: 6, notice: 40, rows: 2))
        #expect(!TrayLayout.noticeAtSide(height: 184, padding: 6, notice: 40, rows: 2))
        #expect(TrayLayout.noticeAtSide(height: 184, padding: 6, notice: 40, rows: 2, gap: 8))
    }

    @Test(arguments: [124.0, 144.0])
    func feedbackCannotCropTheFirstPairOrMoveTheHeldImage(height: CGFloat) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        for index in 1...4 { _ = try await store.importAsset(image(index, at: .now)) }
        let tray = module(root, store: store, productAttachments: true)
        try tray.start()
        await tray.connect()
        defer { tray.stop() }
        let session = try #require(tray.archiveSession)
        let id = try #require(tray.visibleIDs.first)
        let notice = "原图未拖出，请重试"
        tray.reportDragPreparationIssue(notice, assetID: id, session: session)
        let window = NSWindow(contentRect: NSRect(x: 10_000, y: 10_000, width: 240, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        let host = NSHostingView(rootView: TraySurface(tray, left: false, settings: .init(), imagesOnly: true)
            .frame(width: 240, height: height))
        window.contentView = host
        window.orderFront(nil)
        func cells(_ view: NSView) -> [ThumbnailHit.HitView] {
            if let hit = view as? ThumbnailHit.HitView, !hit.visibleRect.isEmpty { return [hit] }
            return view.subviews.flatMap { cells($0) }
        }
        try #require(serviceNativeScroll(until: {
            host.layoutSubtreeIfNeeded()
            return cells(host).count == 4
        }))
        let all = cells(host)
        for cell in all {
            #expect(cell.visibleRect.height >= cell.bounds.height - 0.5)
            #expect(cell.bounds.height == (height == 124 ? 53 : 63))
        }
        let hit = try #require(all.first { $0.row?.id == id })
        let original = hit.convert(hit.bounds, to: nil)
        let point = CGPoint(x: original.midX, y: original.midY)
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        hit.originalPrepared(root.appendingPathComponent("synthetic.png"))
        #expect(tray.boardFeedback == notice, "Hover is not a successful drop")
        hit.mouseDown(with: down)
        defer { hit.abort() }
        tray.reportDragPreparationIssue(nil, assetID: id, session: session)
        #expect(tray.boardFeedback == nil)
        #expect(tray.trayNotice.message == notice)
        #expect(tray.trayNotice.summary == "详情")
        host.layoutSubtreeIfNeeded()
        #expect(hit.convert(hit.bounds, to: nil) == original)
        hit.abort()
        #expect(tray.trayNotice.message == nil)
        try #require(serviceNativeScroll(until: {
            host.layoutSubtreeIfNeeded()
            return cells(host).count == 4 && cells(host).allSatisfy { $0.bounds.width > original.width }
        }))
        for cell in cells(host) {
            #expect(cell.visibleRect.height >= cell.bounds.height - 0.5)
            #expect(cell.bounds.height == (height == 124 ? 53 : 63))
        }
    }

    private func image(_ index: Int, at date: Date, capturedAt: Date? = nil, importedAt: Date? = nil) -> ImportedAsset {
        .init(sourceKey: "warehouse-\(index)", fileName: "warehouse-\(index).png",
              sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 20,
              mediaType: "image/png", capturedAt: capturedAt, firstSeenAt: date,
              importedAt: importedAt ?? date, origin: .synthetic)
    }
    private func module(_ root: URL, store: QueueStore,
                        productAttachments: Bool = false) -> TrayModule {
        TrayModule(productAttachments: productAttachments) { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      pin: { throw LibraryError.incompatible }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
    }

    private func serviceNativeScroll(for seconds: TimeInterval) {
        // NSScrollView animation and the coordinator's Timer need a live RunLoop;
        // a single nested run may return with common-mode timers still overdue.
        // Give AppKit successive turns for the whole monotonic observation period.
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    private func serviceNativeScroll(until condition: () -> Bool, timeout: TimeInterval = 1) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !condition(), ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return condition()
    }

    @Test func nativeColumnsFollowTheBoardDirectionAndKeepTheCameraVisible() throws {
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
        for columns in [1, 2] {
        for scale: CGFloat in [1, 2] {
            for width: CGFloat in [240, 205 + 1.0 / 3, 204 + 2.0 / 3, 216, 220, 420] {
                let cell = CGSize(width: TrayLayout.warehouseCellWidth(viewport: width, padding: 6, gap: 6,
                                                                      displayScale: scale, columns: columns), height: 63)
                coordinator.update(TrayWarehouseScroll(module: tray, slots: slots, viewport: NSSize(width: width, height: 144),
                    cell: cell, columnGap: 6, rowGap: 6, padding: 6, compactEntryHeight: nil,
                    hasOverflow: false, captureActive: false, columns: columns) { _, size in
                        AnyView(Color.clear.frame(width: size.width, height: size.height))
                    }, in: scroll)
                collection.layoutSubtreeIfNeeded(); scroll.layoutSubtreeIfNeeded()
                let frames = try (0..<4).map {
                    try #require(layout.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))).frame
                }
                if columns == 2 {
                    #expect(frames[0].minY == frames[1].minY && frames[2].minY == frames[3].minY)
                    #expect(frames[1].minX > frames[0].minX && frames[3].minX > frames[2].minX)
                } else {
                    #expect(frames.allSatisfy { $0.minX == frames[0].minX && $0.height == 63 })
                    #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxY < $1.minY })
                }
                #expect(scroll.contentView.bounds.contains(frames[3]))
            }
        }
        }
    }

    @Test func nativeDragRegistrationKeepsTheCollectionStableAndAppliesTheLatestLayout() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-drag-layout-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let tray = module(root, store: try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation))
        let native = NativeWarehouse(tray)
        defer { native.close() }
        native.update(height: 144, columns: 2)
        #expect(native.scroll.frame.width == 240)

        // Drive actual collection updates from inside the same registration
        // boundary used by the thumbnail. We do not post desktop mouse events.
        native.coordinator.registerNativeDrag {
            native.update(height: 76, columns: 1)
            #expect(native.scroll.frame.size == CGSize(width: 240, height: 144))
            native.update(height: 90, columns: 1)
            #expect(native.scroll.frame.size == CGSize(width: 240, height: 144))
        }
        let expected = CGSize(width: 126, height: 90)
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        // The deferred projection is on the main dispatch queue. Suspend this
        // MainActor fixture so that queue can actually run its next turn.
        while native.scroll.frame.size != expected && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(native.scroll.frame.size == expected)
    }

    @Test func changingColumnCountPreservesTheHistoricalImageAnchor() throws {
        let shots = (0..<7).map { _ in TrayContentSlot.shot(UUID()) } + [.camera]
        let pair = TrayWarehouseScrollGeometry(slots: shots, cell: .init(width: 114, height: 63),
            gap: 6, padding: 6)
        let single = TrayWarehouseScrollGeometry(slots: shots, cell: .init(width: 114, height: 63),
            gap: 6, padding: 6, columns: 1)
        let anchor = try #require(pair.anchor(at: 85))
        #expect(anchor.slot == shots[2])
        let offset = try #require(single.offset(for: anchor))
        #expect(single.anchor(at: offset) == anchor)
        #expect(single.captureOffset(viewport: 144) == 414)
        #expect(single.size(at: 7) == .init(width: 114, height: 63))
    }


    /// The production collection and bounds notifications in a never-shown native
    /// window. Wheel events are delivered only to this view, never the desktop.
    @MainActor private final class NativeWarehouse {
        let tray: TrayModule
        let imagesOnly: Bool
        let thumbnailInteractions: Bool
        let coordinator = TrayWarehouseScroll.Coordinator()
        let scroll = TrayWarehouseScroll.CaptureAwareScrollView()
        let collection = NSCollectionView()
        let layout = NSCollectionViewFlowLayout()
        let window: NSWindow
        init(_ tray: TrayModule, imagesOnly: Bool = false, thumbnailInteractions: Bool = false) {
            self.tray = tray; self.imagesOnly = imagesOnly; self.thumbnailInteractions = thumbnailInteractions
            scroll.drawsBackground = false; scroll.borderType = .noBorder
            scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = false
            scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
            scroll.horizontalScrollElasticity = .none; scroll.verticalScrollElasticity = .none
            scroll.contentView = TrayWarehouseScroll.CaptureAwareClipView()
            scroll.contentView.drawsBackground = false
            scroll.contentView.postsBoundsChangedNotifications = true
            collection.backgroundColors = [.clear]; collection.isSelectable = false
            collection.collectionViewLayout = layout
            collection.register(TrayWarehouseScroll.WarehouseItem.self,
                forItemWithIdentifier: TrayWarehouseScroll.WarehouseItem.identifier)
            collection.dataSource = coordinator; collection.delegate = coordinator
            scroll.documentView = collection; coordinator.scroll = scroll
            scroll.coordinator = coordinator
            let observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                object: scroll.contentView, queue: .main) { [weak coordinator] _ in
                    MainActor.assumeIsolated {
                        guard let coordinator, let scroll = coordinator.scroll else { return }
                        coordinator.userScrolled(in: scroll)
                    }
                }
            coordinator.observers.append(observer)
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 144),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(scroll)
        }
        func close() {
            TrayWarehouseScroll.dismantleNSView(scroll, coordinator: coordinator)
            window.close()
        }
        func update(height: CGFloat? = nil, captureActive: Bool? = nil, columns: Int = 2) {
            let tray = self.tray, thumbnailInteractions = self.thumbnailInteractions
            let rows = imagesOnly ? tray.imageRowCount : tray.rowCount
            let height = height ?? (imagesOnly ? (rows == 0 ? 0 : rows == 1 ? 76 : 144)
                : (rows == 0 ? 52 : rows == 1 ? 75 : 144))
            coordinator.update(TrayWarehouseScroll(module: tray, slots: imagesOnly ? tray.imageSlots : tray.slots,
                viewport: NSSize(width: columns == 1 ? 126 : 240, height: height),
                cell: NSSize(width: columns == 1 ? 114 : 111, height: 63),
                columnGap: 6, rowGap: 6, padding: 6,
                compactEntryHeight: !imagesOnly && tray.hasCompactLatestRow ? 40 : nil,
                hasOverflow: tray.hasScrollableOverflow, captureActive: captureActive ?? tray.captureSessionActive,
                columns: columns) { slot, size in
                    if thumbnailInteractions, case let .shot(id) = slot,
                       let row = tray.warehouseRows.first(where: { $0.id == id }) {
                        return AnyView(ThumbnailHit(row: row, module: tray, arrivalID: nil, left: false)
                            .frame(width: size.width, height: size.height))
                    }
                    return AnyView(Text(String(describing: slot)).lineLimit(1).frame(width: size.width, height: size.height))
                }, in: scroll)
            scroll.layoutSubtreeIfNeeded(); collection.layoutSubtreeIfNeeded()
        }
        func wheel(_ delta: Int32, touch: Int64 = 0, momentum: Int64 = 0) throws {
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                          wheel1: delta, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: touch)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            let event = try #require(NSEvent(cgEvent: cg))
            #expect(event.hasPreciseScrollingDeltas)
            scroll.scrollWheel(with: event)
        }
        func sample(_ y: CGFloat) {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            coordinator.userScrolled(in: scroll)
        }
        var latestOffset: CGFloat { max(0, collection.frame.height - scroll.contentView.bounds.height) }
        func relativeY(_ id: UUID) throws -> CGFloat {
            let index = try #require(tray.slots.firstIndex(of: .shot(id)))
            let frame = try #require(layout.layoutAttributesForItem(at: IndexPath(item: index, section: 0))).frame
            return frame.minY - scroll.contentView.bounds.minY
        }
        func visibleItems() -> Set<String> {
            collection.layoutSubtreeIfNeeded()
            let viewport = collection.convert(scroll.contentView.bounds, from: scroll.contentView)
            return Set(collection.indexPathsForVisibleItems().compactMap { index -> String? in
                guard let item = collection.item(at: index), !item.view.isHiddenOrHasHiddenAncestor,
                      item.view.alphaValue > 0, let identity = item.representedObject as? String else { return nil }
                let shown = collection.convert(item.view.bounds, from: item.view).intersection(viewport)
                return !shown.isNull && shown.width > 0.5 && shown.height > 0.5 ? identity : nil
            })
        }
    }

    @Test func emptyAndExpiredWarehousesDoNotPollAndTheNextImportRearmsExpiry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let tray = module(root, store: store)
        var now = Date()
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        #expect(!tray.hasScheduledScreenshotExpiry)
        let first = image(0, at: now)
        _ = try await store.importAsset(first)
        await tray.refresh()
        #expect(tray.hasScheduledScreenshotExpiry && tray.visibleIDs == [first.id])
        now = now.addingTimeInterval(3600)
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        for _ in 0..<50 where !tray.visibleIDs.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!tray.hasScheduledScreenshotExpiry && tray.visibleIDs.isEmpty && tray.warehouseRows.count == 1)
        let next = image(1, at: now)
        _ = try await store.importAsset(next)
        await tray.refresh()
        #expect(tray.hasScheduledScreenshotExpiry && tray.visibleIDs == [next.id])
        tray.setScreenshotDisplaySeconds(nil)
        #expect(!tray.hasScheduledScreenshotExpiry && tray.visibleIDs == [first.id, next.id])
        tray.stop(); await tray.finishStopping()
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
        let full: [TrayContentSlot] = [.shot(old.id), .shot(recent.id), .camera]
        #expect(tray.visibleIDs == [recent.id] && tray.slots == full)
        tray.setScreenshotDisplaySeconds(30)
        #expect(tray.visibleIDs.isEmpty && tray.warehouseRows.count == 2 && tray.rowCount == 0)
        #expect(tray.slots == full && tray.latestSlots == [.camera])
        #expect(try await store.assets().count == 2)
        tray.setScreenshotDisplaySeconds(300)
        #expect(tray.visibleIDs == [old.id, recent.id] && tray.latestSlots == full)
        tray.stop(); await tray.finishStopping()

        let reopened = module(root, store: store)
        reopened.visibilityNow = { now }
        try reopened.start(); await reopened.connect()
        #expect(reopened.screenshotDisplaySeconds == 300 && reopened.visibleIDs == [old.id, recent.id])
        reopened.visibilityNow = { now.addingTimeInterval(3600) }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        for _ in 0..<50 where !reopened.visibleIDs.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(reopened.visibleIDs.isEmpty && reopened.slots == full)
        #expect(try await store.asset(id: old.id)?.image == old)
        #expect(try await store.assets(includeUsed: true).count == 2)
        reopened.stop(); await reopened.finishStopping()
    }

    @Test func zeroThroughFortyScreenshotsKeepChronologyAndExactlyOneFinalCamera() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-warehouse-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let tray = module(root, store: store)
        let now = Date()
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        #expect(tray.slots == [.camera] && tray.latestSlots == [.camera] && tray.rowCount == 0)
        var acquired: [UUID] = []
        for index in 0..<40 {
            let added = image(index, at: now.addingTimeInterval(Double(index)))
            acquired.append(added.id); _ = try await store.importAsset(added); await tray.refresh()
            #expect(tray.slots == acquired.map(TrayContentSlot.shot) + [.camera])
            #expect(tray.latestSlots == acquired.suffix(4).map(TrayContentSlot.shot) + [.camera])
            #expect(tray.visibleIDs == Array(acquired.suffix(4)))
            #expect(tray.latestImageSlots.count == min(4, index + 1))
            #expect(tray.latestImageSlots.allSatisfy { if case .shot = $0 { true } else { false } })
            #expect(tray.slots.filter { $0 == .camera }.count == 1)
            #expect(tray.rowCount == (index == 0 ? 1 : 2))
            #expect(tray.imageRowCount == min(2, (index + 2) / 2))
        }
        tray.stop(); await tray.finishStopping()
    }

    @Test func lateImportKeepsOriginalCaptureTimeOrderWhenTheDefaultEndExpires() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-capture-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let base = Date(timeIntervalSince1970: 1_800_000_000), imported = base.addingTimeInterval(100)
        let newest = image(0, at: base.addingTimeInterval(95), capturedAt: base.addingTimeInterval(90), importedAt: imported)
        let firstTie = image(1, at: base.addingTimeInterval(99), capturedAt: base.addingTimeInterval(80), importedAt: imported)
        let fallback = image(2, at: base.addingTimeInterval(70), importedAt: imported)
        let laterTie = image(3, at: base.addingTimeInterval(98), capturedAt: base.addingTimeInterval(80), importedAt: imported)
        let delayed = image(4, at: imported, capturedAt: base.addingTimeInterval(10), importedAt: imported)
        for value in [newest, firstTie, fallback, laterTie, delayed] { _ = try await store.importAsset(value) }
        let before = try await store.assets(includeUsed: true)
        let chronological = [delayed.id, fallback.id, firstTie.id, laterTie.id, newest.id]
        #expect(before.map(\.id) == chronological && before.first?.sequence == 5 && before.last?.sequence == 1)
        let tray = module(root, store: store)
        var now = imported
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        tray.setScreenshotDisplaySeconds(60)
        #expect(tray.warehouseRows.map(\.id) == Array(chronological.reversed()))
        #expect(tray.visibleIDs == Array(chronological.suffix(4)))
        let full = chronological.map(TrayContentSlot.shot) + [.camera]
        #expect(tray.slots == full)
        now = imported.addingTimeInterval(61); tray.recomputeVisibleScreenshots()
        #expect(tray.visibleIDs.isEmpty && tray.latestSlots == [.camera] && tray.slots == full)
        let after = try await store.assets(includeUsed: true)
        #expect(after.map(\.image) == before.map(\.image) && after.map(\.sequence) == before.map(\.sequence))
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [2, 3, 4], [false, true])
    func ownerExamplesTemporarilyMoveOneThenRestoreOnUseOrExpiryOfTwo(defaultCount: Int, expires: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-owner-sequence-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let media = root.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var byNumber: [Int: ImportedAsset] = [:]
        for number in (1...5).reversed() {
            let age: TimeInterval = number == 2 ? 110 : number <= defaultCount ? 30 : 300
            let value = image(number, at: base.addingTimeInterval(-Double(number) * 10),
                capturedAt: base.addingTimeInterval(-Double(number) * 10), importedAt: base.addingTimeInterval(-age))
            byNumber[number] = value
            try Data("unchanged-original-\(number)".utf8).write(to: media.appendingPathComponent(value.fileName))
            _ = try await store.importAsset(value)
        }
        let before = try await store.assets(includeUsed: true)
        let tray = module(root, store: store)
        var now = base
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        func slots(_ numbers: [Int]) -> [TrayContentSlot] { numbers.map { .shot(byNumber[$0]!.id) } + [.camera] }
        func use(_ number: Int) async throws {
            let id = try #require(byNumber[number]?.id)
            let row = try #require(try await store.asset(id: id))
            // Durable selection visibility; this unit test does not claim a
            // browser received an attachment or manufacture an upload receipt.
            let ticket = try await store.beginTraySelection(assetID: id,
                expectedRevision: row.visibilityRevision, fromHistory: false)
            await store.endTraySelection(ticket)
            await tray.refresh()
        }
        #expect(tray.slots == slots([5, 4, 3, 2, 1]))
        #expect(tray.latestSlots == slots(defaultCount == 4 ? [4, 3, 2, 1] : (defaultCount == 3 ? [3, 2, 1] : [2, 1])))
        try await use(1)
        #expect(tray.slots == slots(defaultCount == 4 ? [5, 1, 4, 3, 2] : (defaultCount == 3 ? [5, 4, 1, 3, 2] : [5, 4, 3, 1, 2])))
        #expect(tray.latestSlots == slots(defaultCount == 4 ? [4, 3, 2] : (defaultCount == 3 ? [3, 2] : [2])))
        if expires { now = base.addingTimeInterval(11); tray.recomputeVisibleScreenshots() }
        else { try await use(2) }
        #expect(tray.slots == slots([5, 4, 3, 2, 1]))
        #expect(tray.latestSlots == slots(defaultCount == 4 ? [4, 3] : (defaultCount == 3 ? [3] : [])))
        #expect(tray.slots.last == .camera && tray.slots.filter { $0 == .camera }.count == 1)
        let after = try await store.assets(includeUsed: true)
        #expect(after.map(\.id) == before.map(\.id) && after.map(\.image) == before.map(\.image))
        #expect(after.map(\.sequence) == before.map(\.sequence))
        for number in 1...5 {
            let value = try #require(byNumber[number])
            #expect(try Data(contentsOf: media.appendingPathComponent(value.fileName)) == Data("unchanged-original-\(number)".utf8))
        }
        tray.stop(); await tray.finishStopping()
    }

    @Test func rowGapAnchorsTheFirstVisibleImageWithItsNegativeInset() throws {
        let first = UUID(), next = UUID()
        let geometry = TrayWarehouseScrollGeometry(slots: [.shot(first), .shot(UUID()), .shot(next), .camera],
            cell: .init(width: 111, height: 63), gap: 6, padding: 6)
        let bottom = geometry.rowTop(0) + geometry.size(at: 0).height
        #expect(geometry.anchor(at: bottom - 0.25)?.slot == .shot(first))
        for offset in [bottom, bottom + 2, bottom + 5.75, bottom + 6] {
            let anchor = try #require(geometry.anchor(at: offset))
            #expect(anchor.slot == .shot(next) && anchor.offsetWithinRow == offset - geometry.rowTop(1))
            #expect(geometry.offset(for: anchor) == offset)
        }
        #expect(geometry.anchor(at: 0)?.offsetWithinRow == -6)
    }

    @Test func pixelAnchorSurvivesArrivalsAtEitherEndOfTheSameSequence() throws {
        let ids = (0..<30).map { _ in UUID() }
        let original = TrayWarehouseScrollGeometry(slots: ids.map(TrayContentSlot.shot) + [.camera],
            cell: .init(width: 111, height: 63), gap: 6, padding: 6)
        let anchor = try #require(original.anchor(at: 314.25))
        for sequence in [[UUID()] + ids, ids + [UUID()], [UUID()] + ids + [UUID()]] {
            let updated = TrayWarehouseScrollGeometry(slots: sequence.map(TrayContentSlot.shot) + [.camera],
                cell: original.cell, gap: 6, padding: 6)
            let offset = try #require(updated.offset(for: anchor))
            // An item may move to column two. Compare its actual row position,
            // not the arbitrary first-column identity at that same pixel.
            let index = try #require(updated.slots.firstIndex(of: anchor.slot))
            #expect(abs(offset - updated.rowTop(index / 2) - anchor.offsetWithinRow) < 0.001)
            #expect(updated.slots.last == .camera)
        }
        #expect(original.anchor(at: 8.25) != original.anchor(at: 16.5))
    }

    @Test(arguments: [true, false])
    func firstHistoryMovementSurvivesDelayedViewportGrowth(imagesOnly: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-first-scroll-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        for index in 0..<10 { _ = try await store.importAsset(image(index, at: .now.addingTimeInterval(Double(index) - 300))) }
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray, imagesOnly: imagesOnly)
        defer { native.close(); tray.stop() }
        native.update(height: imagesOnly ? 76 : 52)
        // AppKit delivered the first movement before SwiftUI enlarged the board.
        native.coordinator.startedLiveScroll()
        native.sample(native.latestOffset - 35)
        let before = native.latestOffset - native.scroll.contentView.bounds.minY
        #expect(abs(before - 35) <= 0.5)
        native.update(height: 144)
        #expect(tray.browsingWarehouse)
        #expect(abs(native.latestOffset - native.scroll.contentView.bounds.minY - before) <= 0.5)
        native.update(height: 144)
        #expect(abs(native.latestOffset - native.scroll.contentView.bounds.minY - before) <= 0.5)
    }

    @Test func nativeGestureKeepsHistoryExpandedDuringTrackingAndSettlesOnlyAtTheCameraEnd() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-gesture-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        for index in 0..<10 { _ = try await store.importAsset(image(index, at: .now.addingTimeInterval(Double(index) - 300))) }
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray)
        defer { native.close(); tray.stop() }
        native.update()
        #expect(tray.rowCount == 0 && native.scroll.contentView.bounds.height == 52)
        try native.wheel(-3, touch: 1)
        #expect(!tray.browsingWarehouse)
        try native.wheel(3, touch: 2)
        native.update()
        native.sample(native.latestOffset - 35)
        #expect(tray.browsingWarehouse && tray.rowCount == 2)
        serviceNativeScroll(for: 0.3)
        #expect(tray.browsingWarehouse) // A stationary finger remains in its gesture.
        try native.wheel(-3, touch: 2)
        native.sample(native.latestOffset)
        serviceNativeScroll(for: 0.3)
        #expect(tray.browsingWarehouse) // Reaching the camera does not fold during tracking.
        try native.wheel(0, touch: 4)
        try native.wheel(-2, momentum: 1)
        native.sample(native.latestOffset)
        #expect(tray.browsingWarehouse)
        try native.wheel(-1, momentum: 2)
        native.sample(native.latestOffset)
        serviceNativeScroll(for: 0.3) // A quiet gap during inertia is not the end phase.
        #expect(tray.browsingWarehouse)
        try native.wheel(0, momentum: 3)
        #expect(serviceNativeScroll(until: {
            !tray.browsingWarehouse && tray.warehouseScrollAnchor == nil
        }))
        native.update()
        #expect(!tray.browsingWarehouse && tray.rowCount == 0 && tray.warehouseScrollAnchor == nil)
        #expect(native.scroll.contentView.bounds.height == 52 && native.visibleItems() == ["camera"])
        // Unphased mouse-wheel bursts use the same direction and the same end.
        // Let AppKit deliver the wheel movement; changing clip bounds here can
        // race a native scroll animation that has not executed yet.
        try native.wheel(35); native.update()
        #expect(serviceNativeScroll(until: {
            native.scroll.contentView.bounds.minY < native.latestOffset - 0.5
        }))
        serviceNativeScroll(for: 0.3)
        #expect(tray.browsingWarehouse && native.scroll.contentView.bounds.minY < native.latestOffset - 0.5)
        try native.wheel(-Int32(ceil(native.latestOffset + 1)))
        #expect(tray.browsingWarehouse)
        #expect(serviceNativeScroll(until: {
            !tray.browsingWarehouse && tray.warehouseScrollAnchor == nil
        }))
        native.update()
        #expect(!tray.browsingWarehouse && tray.warehouseScrollAnchor == nil)
        #expect(tray.rowCount == 0 && native.scroll.contentView.bounds.height == 52)
        #expect(native.scroll.contentView.bounds.minY == native.latestOffset && native.visibleItems() == ["camera"])
    }

    @Test func oneHistoricalImageAndCameraShareOneNormalRowWithoutAPhantomPage() {
        let geometry = TrayWarehouseScrollGeometry(slots: [.shot(UUID()), .camera],
            cell: .init(width: 111, height: 63), gap: 6, padding: 6)
        #expect(geometry.rowCount == 1 && geometry.contentHeight == 75)
        #expect(geometry.documentHeight(viewport: 75, hasOverflow: true) == 75)
        #expect(geometry.size(at: 0).height == 63 && geometry.size(at: 1).height == 63)
        #expect(geometry.captureOffset(viewport: 75) == 0)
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
        tray.setScreenshotDisplaySeconds(10)
        now = now.addingTimeInterval(11); tray.recomputeVisibleScreenshots()
        let native = NativeWarehouse(tray)
        defer { native.close(); tray.stop() }
        native.update(); serviceNativeScroll(for: 0.04)
        let shot = String(describing: TrayContentSlot.shot(original.id))
        #expect(native.visibleItems() == ["camera"])
        for index in 0..<8 {
            try native.wheel(80, touch: phased ? (index == 0 ? 1 : 2) : 0)
            native.update(); serviceNativeScroll(for: 0.03)
        }
        if phased { try native.wheel(0, touch: 4) }
        serviceNativeScroll(for: 0.3); native.update()
        #expect(tray.browsingWarehouse && tray.rowCount == 1 && native.scroll.contentView.bounds.height == 75)
        #expect(native.visibleItems() == [shot, "camera"])
        #expect(native.collection.frame.height == 75 && native.scroll.contentView.bounds.minY == 0)
        try native.wheel(-80, touch: phased ? 1 : 0)
        if phased { try native.wheel(0, touch: 4) }
        #expect(serviceNativeScroll(until: {
            !tray.browsingWarehouse && tray.warehouseScrollAnchor == nil
        }))
        native.update()
        #expect(!tray.browsingWarehouse && tray.rowCount == 0 && native.scroll.contentView.bounds.height == 52)
        #expect(native.visibleItems() == ["camera"])
        #expect(tray.slots == [.shot(original.id), .camera] && tray.visibleIDs.isEmpty)
        #expect(try await store.asset(id: original.id)?.image == original)
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [1, 2])
    func fifthImageScrollsIntoTheSameGridWithoutSwappingVisibleColumns(columns: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        var shots: [TrayContentSlot] = []
        for index in 0..<5 {
            let asset = image(index, at: now.addingTimeInterval(Double(index) - 5))
            _ = try await store.importAsset(asset)
            shots.append(.shot(asset.id))
        }
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray, imagesOnly: true)
        defer { native.close(); tray.stop() }
        let height: CGFloat = columns == 1 ? 282 : 144
        native.update(height: height, columns: columns)
        #expect(tray.latestImageSlots == Array(shots.suffix(4)))
        #expect(native.visibleItems() == Set(shots.suffix(4).map { String(describing: $0) }))
        native.coordinator.startedLiveScroll()
        native.update(height: height, columns: columns)
        #expect(native.visibleItems() == Set(shots.suffix(4).map { String(describing: $0) }))
        try native.wheel(90)
        #expect(serviceNativeScroll(until: { native.visibleItems().contains(String(describing: shots[0])) }))
        #expect(tray.imageSlots == shots && tray.browsingWarehouse)
    }

    @Test(arguments: [1, 2])
    func emptyCurrentTrayOffersHistoryWithoutReactivatingExpiredShots(columns: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-reveal-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let asset = image(0, at: Date().addingTimeInterval(-600))
        _ = try await store.importAsset(asset)
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray, imagesOnly: true)
        defer { native.close(); tray.stop() }
        native.update(columns: columns)
        let button = native.scroll.historyButton
        #expect(!button.isHidden && button.frame.height >= 32)
        #expect(button.accessibilityIdentifier() == "tray-reveal-history")
        native.update(captureActive: true, columns: columns)
        #expect(button.isHidden && button.superview == nil)
        native.update(captureActive: false, columns: columns)
        #expect(button.superview === native.scroll)
        button.performClick(nil)
        native.update(columns: columns)
        #expect(button.superview == nil)
        #expect(button.isHidden && tray.browsingWarehouse && tray.visibleIDs.isEmpty)
        #expect(native.visibleItems() == [String(describing: TrayContentSlot.shot(asset.id))])
        try native.wheel(-30)
        #expect(serviceNativeScroll(until: { !tray.browsingWarehouse && !button.isHidden }))
    }

    @Test(arguments: [1, 2])
    func imageOnlyDomainKeepsExpiredHistoryReachableThroughNativeScrolling(columns: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-image-domain-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var now = Date()
        let original = image(0, at: now)
        _ = try await store.importAsset(original)
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        tray.setScreenshotDisplaySeconds(10)
        now = now.addingTimeInterval(11); tray.recomputeVisibleScreenshots()
        let native = NativeWarehouse(tray, imagesOnly: true)
        defer { native.close(); tray.stop() }
        native.update(columns: columns)
        #expect(tray.latestImageSlots.isEmpty && tray.imageViewportCount == 1 && tray.imageRowCount == 1)
        #expect(native.scroll.contentView.bounds.height == 76 && native.visibleItems().isEmpty)
        try native.wheel(80, touch: 1)
        try native.wheel(0, touch: 4)
        native.update(columns: columns)
        serviceNativeScroll(for: 0.3)
        let shot = String(describing: TrayContentSlot.shot(original.id))
        #expect(tray.browsingWarehouse && native.visibleItems() == [shot])
        let saved = try #require(tray.warehouseScrollAnchor)
        native.update(captureActive: true, columns: columns)
        #expect(native.visibleItems().isEmpty && !tray.browsingWarehouse)
        native.update(captureActive: false, columns: columns)
        #expect(tray.browsingWarehouse && tray.warehouseScrollAnchor == saved)
        #expect(native.visibleItems() == [shot])
        try native.wheel(-80)
        #expect(serviceNativeScroll(until: { !tray.browsingWarehouse }))
        native.update(columns: columns)
        #expect(native.visibleItems().isEmpty && native.scroll.contentView.bounds.height == 76)
        #expect(tray.imageSlots == [.shot(original.id)] && tray.latestImageSlots.isEmpty)
        #expect(try await store.asset(id: original.id)?.image == original)
        tray.stop(); await tray.finishStopping()
    }

    @Test func imageOnlyDomainRestoresHistoryAnchorAfterRemountAndCaptureCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-image-anchor-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        for index in 0..<12 { _ = try await store.importAsset(image(index, at: now.addingTimeInterval(Double(index) - 15))) }
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        let first = NativeWarehouse(tray, imagesOnly: true)
        first.update(); first.coordinator.startedLiveScroll(); first.update(); first.sample(91.5)
        let saved = try #require(tray.warehouseScrollAnchor)
        let offset = first.scroll.contentView.bounds.minY
        first.close()
        let second = NativeWarehouse(tray, imagesOnly: true)
        defer { second.close(); tray.stop() }
        second.update(height: 120)
        #expect(abs(second.scroll.contentView.bounds.minY - offset) <= 0.5 && tray.warehouseScrollAnchor == saved)
        second.update(height: 76, captureActive: true)
        #expect(!tray.browsingWarehouse && !second.visibleItems().contains("camera"))
        second.update(height: 120, captureActive: false)
        #expect(tray.browsingWarehouse && abs(second.scroll.contentView.bounds.minY - offset) <= 0.5)
        #expect(tray.warehouseScrollAnchor == saved && !second.visibleItems().contains("camera"))
        tray.stop(); await tray.finishStopping()
    }

    @Test func historyAnchorKeepsItsColumnThroughOutOfOrderImportsAndRemount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        let shots = (0..<10).map { image($0, at: now.addingTimeInterval(Double($0) - 12)) }
        for shot in shots { _ = try await store.importAsset(shot) }
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        let first = NativeWarehouse(tray, imagesOnly: true)
        first.update()
        first.coordinator.startedLiveScroll()
        first.update()
        first.sample(144)
        let saved = try #require(tray.warehouseScrollAnchor)
        #expect(saved.slot == .shot(shots[4].id) && saved.column == 0)
        let delayed = image(20, at: now, capturedAt: now.addingTimeInterval(-120))
        _ = try await store.importAsset(delayed)
        await tray.refresh()
        first.update()
        #expect(tray.warehouseScrollAnchor == saved)
        #expect(tray.displayedRow(shots[4].id)?.image == shots[4])
        #expect(tray.displayedRow(delayed.id)?.image == delayed)
        _ = try await store.importAsset(image(21, at: now.addingTimeInterval(1)))
        await tray.refresh()
        first.update()
        #expect(tray.warehouseScrollAnchor == saved)
        first.close()
        let remounted = NativeWarehouse(tray, imagesOnly: true)
        defer { remounted.close(); tray.stop() }
        remounted.update()
        #expect(tray.warehouseScrollAnchor == saved)
        remounted.update(captureActive: true)
        remounted.update(captureActive: false)
        #expect(tray.warehouseScrollAnchor == saved)
        #expect(remounted.visibleItems().contains(String(describing: saved.slot)))
        tray.stop()
        await tray.finishStopping()
        #expect(tray.displayedRow(shots[4].id) == nil)
    }

    @Test func arrivalsExpiryAndHeightChangesPreserveTheActualHistoricalImageOffset() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-anchor-sequence-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var now = Date()
        var ids: [UUID] = []
        for index in 0..<16 {
            let value = image(index, at: now.addingTimeInterval(Double(index) - 20))
            ids.append(value.id); _ = try await store.importAsset(value)
        }
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray)
        defer { native.close(); tray.stop() }
        native.update(); native.coordinator.startedLiveScroll(); native.update()
        native.sample(138) // First row wholly offscreen; row two begins six points below the clip.
        let anchor = try #require(tray.warehouseScrollAnchor)
        #expect(anchor.slot == .shot(ids[4]) && anchor.offsetWithinRow == -6)
        let before = try native.relativeY(ids[4])
        native.update()
        #expect(native.scroll.contentView.bounds.minY == 138)
        native.update(height: 120)
        #expect(abs(try native.relativeY(ids[4]) - before) <= 0.5)
        // The native clip can advance ahead of a deferred SwiftUI height update.
        native.scroll.contentView.scroll(to: NSPoint(x: 0, y: 235))
        native.update(height: 144)
        #expect(native.scroll.contentView.bounds.minY == 235)
        native.sample(138)
        let delayed = image(50, at: now, capturedAt: now.addingTimeInterval(-100), importedAt: now)
        let newest = image(51, at: now.addingTimeInterval(1))
        _ = try await store.importAsset(delayed); _ = try await store.importAsset(newest); await tray.refresh()
        native.update()
        #expect(abs(try native.relativeY(ids[4]) - before) <= 0.5)
        native.update()
        #expect(abs(try native.relativeY(ids[4]) - before) <= 0.5)
        now = now.addingTimeInterval(300); tray.recomputeVisibleScreenshots(); native.update()
        #expect(tray.visibleIDs.isEmpty && tray.browsingWarehouse && tray.rowCount == 2)
        #expect(abs(try native.relativeY(ids[4]) - before) <= 0.5)
        #expect(tray.slots.last == .camera)
        try native.wheel(-3, touch: 2); native.sample(native.latestOffset)
        try native.wheel(0, touch: 4)
        // Native scroll completion can schedule another settle timer; observe
        // the same bounded completion condition as the single-image case.
        #expect(serviceNativeScroll(until: {
            !tray.browsingWarehouse && tray.warehouseScrollAnchor == nil
        }))
        native.update()
        #expect(!tray.browsingWarehouse && tray.warehouseScrollAnchor == nil)
        #expect(native.visibleItems() == ["camera"])
        tray.stop(); await tray.finishStopping()
    }

    // Exercise the real delayed image and child panel without ordering the
    // synthetic source window onto the desktop or moving the user's pointer.
    private final class HoverWindow: NSWindow {
        override var isVisible: Bool { true }
        override var occlusionState: NSWindow.OcclusionState { .visible }
        override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: 20, y: 20) }
    }

    @Test func nativeThumbnailPreviewRequiresOptInAndClosesWhenDisabledOrHidden() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let asset = try restorationFixture(root: root, key: "hover", imported: .now)
        let row = try await store.importAsset(asset)
        let tray = module(root, store: store)
        try tray.start(); await tray.connect()
        defer { tray.stop() }
        let work = try #require(NSScreen.main).visibleFrame
        let window = HoverWindow(contentRect: CGRect(x: work.midX, y: work.midY, width: 114, height: 63),
                                 styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hit = ThumbnailHit.HitView(frame: NSRect(x: 0, y: 0, width: 114, height: 63))
        window.contentView = hit
        defer { ThumbnailHit.dismantleNSView(hit, coordinator: ()); window.close() }
        hit.configure(row: row, module: tray)
        hit.mouseButtonIsDown = { false }
        let entered = try #require(NSEvent.enterExitEvent(with: .mouseEntered, location: window.mouseLocationOutsideOfEventStream,
            modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, trackingNumber: 1, userData: nil))
        hit.mouseEntered(with: entered)
        #expect(tray.previewThumbnail == nil)
        let original = try #require(hit.dragLoad)
        await original.value
        #expect(hit.dragURL != nil && window.childWindows?.first == nil)

        tray.setScreenshotHoverPreview(true)
        hit.mouseEntered(with: entered)
        try #require(tray.previewThumbnail === hit)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while window.childWindows?.first == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let panel = try #require(window.childWindows?.first as? NSPanel)
        #expect(panel.ignoresMouseEvents && panel.styleMask.contains(.nonactivatingPanel))
        #expect((panel.contentView as? NSImageView)?.image != nil)
        tray.setScreenshotHoverPreview(false)
        #expect(window.childWindows?.first == nil && panel.contentView == nil)
        #expect(tray.previewThumbnail == nil && hit.dragURL != nil)

        tray.setScreenshotHoverPreview(true)
        hit.mouseEntered(with: entered)
        tray.surfaceHidden(true)
        #expect(tray.previewThumbnail == nil)
        tray.surfaceHidden(false)
        hit.mouseEntered(with: entered)
        tray.setPresentationPause(active: true, privacy: false)
        hit.mouseEntered(with: entered)
        #expect(tray.previewThumbnail == nil && tray.screenshotHoverPreview)
        try await Task.sleep(for: .milliseconds(450))
        #expect(window.childWindows?.first == nil)
    }

    @Test func foldedCaptureRolloverKeepsRetainedNativeThumbnailsMounted() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        let images = (0..<6).map { image($0, at: now.addingTimeInterval(Double($0) - 6)) }
        for asset in images.prefix(4) { _ = try await store.importAsset(asset) }
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray, imagesOnly: true, thumbnailInteractions: true)
        defer { native.close(); tray.stop() }
        native.window.setFrameOrigin(NSPoint(x: 10_000, y: 10_000))
        native.window.orderFront(nil)
        native.update()

        func hit(in view: NSView) -> ThumbnailHit.HitView? {
            if let thumbnail = view as? ThumbnailHit.HitView { return thumbnail }
            return view.subviews.lazy.compactMap { hit(in: $0) }.first
        }
        func visible() -> [ThumbnailHit.HitView] {
            (0..<4).compactMap { index in
                guard let item = native.collection.item(at: IndexPath(item: index, section: 0)) else { return nil }
                item.view.layoutSubtreeIfNeeded()
                return hit(in: item.view)
            }
        }
        func rendered(_ ids: [UUID]) -> Bool { visible().compactMap { $0.row?.id } == ids }

        let first = Array(images.prefix(4).map(\.id))
        try #require(serviceNativeScroll(until: { rendered(first) }))
        var retained = visible()
        let origin = native.scroll.contentView.bounds.origin
        for index in 4..<6 {
            _ = try await store.importAsset(images[index])
            await tray.refresh(); native.update()
            let expected = Array(images[(index - 3)...index].map(\.id))
            try #require(serviceNativeScroll(until: { rendered(expected) }))
            let next = visible()
            try #require(next.count == 4 && retained.count == 4)
            for offset in 0..<3 { #expect(next[offset] === retained[offset + 1]) }
            #expect(!next.contains { $0.row?.id == images[index - 4].id })
            #expect(native.scroll.contentView.bounds.origin == origin)
            retained = next
        }
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [0, 1, 2])
    func foldedArrivalKeepsTheActualPressedCellUntilRelease(_ index: Int) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        let images = (0..<6).map { image($0, at: now.addingTimeInterval(Double($0) - 6)) }
        for asset in images.prefix(4) { _ = try await store.importAsset(asset) }
        let tray = module(root, store: store, productAttachments: index == 2)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray, imagesOnly: true, thumbnailInteractions: true)
        defer { native.close(); tray.stop() }
        native.window.setFrameOrigin(NSPoint(x: 10_000, y: 10_000))
        native.window.orderFront(nil)
        native.update()
        func descendant(_ view: NSView) -> ThumbnailHit.HitView? {
            if let hit = view as? ThumbnailHit.HitView { return hit }
            for child in view.subviews { if let hit = descendant(child) { return hit } }
            return nil
        }
        func current() -> ThumbnailHit.HitView? {
            guard let item = native.collection.item(at: IndexPath(item: index, section: 0)) else { return nil }
            item.view.needsLayout = true
            item.view.layoutSubtreeIfNeeded()
            return descendant(item.view)
        }
        func waitForCell(_ id: UUID, sourceLocation: SourceLocation = #_sourceLocation) async throws {
            // pressEnded defers the actual reload onto DispatchQueue.main.
            // A nested RunLoop inside this MainActor turn can starve it.
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while current()?.row?.id != id, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
                native.collection.layoutSubtreeIfNeeded()
            }
            let shown = current()?.row?.id
            try #require(shown == id,
                "Cell \(index), visible=\(native.visibleItems()), latest=\(tray.latestImageSlots)",
                sourceLocation: sourceLocation)
        }
        try await waitForCell(images[index].id)
        let hit = try #require(current())
        hit.mouseButtonIsDown = { true }
        hit.mouseReleaseCount = { 15 }
        let point = hit.convert(NSPoint(x: hit.bounds.midX, y: hit.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType, dx: CGFloat = 0) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x + dx, y: point.y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: native.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        hit.mouseDown(with: try event(.leftMouseDown))
        // Keep the original unavailable across both refreshes without racing
        // a filesystem read or dispatching a real desktop drag.
        hit.cancelOriginalPreparation()
        hit.dragURL = nil
        if index == 1 { hit.mouseDragged(with: try event(.leftMouseDragged, dx: 12)) }
        try #require(hit.hasLivePress && hit.activeDrag == nil)
        for asset in images.suffix(2) {
            _ = try await store.importAsset(asset)
            await tray.refresh(); native.update()
            #expect(tray.latestImageSlots.last == .shot(asset.id))
            #expect(current() === hit && hit.row?.id == images[index].id && hit.hasLivePress)
        }
        switch index {
        case 0: hit.abort()
        case 1: hit.mouseUp(with: try event(.leftMouseUp, dx: 12))
        default:
            // The screenshot remains mounted, but the release is delivered
            // to another window. No further click or inventory change occurs.
            try #require(hit.held != nil && tray.pointer.isHolding)
            #expect(await tray.updateRequiresTrayToFinish())
            let other = NSWindow(contentRect: NSRect(x: 10_500, y: 10_500, width: 60, height: 60),
                                 styleMask: .borderless, backing: .buffered, defer: false)
            other.isReleasedWhenClosed = false
            other.orderFront(nil)
            defer { other.orderOut(nil); other.close() }
            let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: 15, y: 15),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: other.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
            NSApplication.shared.sendEvent(up)
        }
        try await waitForCell(images[index + 2].id)
        let expected = images.suffix(4).map { TrayContentSlot.shot($0.id) }
        #expect(tray.latestImageSlots == expected)
        #expect(native.visibleItems() == Set(expected.map { String(describing: $0) }))
        #expect(tray.pressedThumbnail == nil && !tray.pointer.isHolding && hit.activeDrag == nil)
        if index == 2 {
            #expect(hit.held == nil && hit.downPoint == nil)
            #expect(await !tray.updateRequiresTrayToFinish())
        }
        #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil })
    }

    @Test func newCapturesPreserveTheActualHistoricalThumbnailAndItsHeldMouseDown() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-held-history-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        var ids = [UUID]()
        for index in 0..<16 {
            let value = image(index, at: now.addingTimeInterval(Double(index) - 20))
            ids.append(value.id); _ = try await store.importAsset(value)
        }
        let tray = TrayModule(productAttachments: true) { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw LibraryError.incompatible }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray, imagesOnly: true, thumbnailInteractions: true)
        defer { native.close(); tray.stop() }
        native.update(); native.coordinator.startedLiveScroll(); native.update(); native.sample(138)
        native.update()
        let selectedID = ids[4]
        func descendant(_ view: NSView) -> ThumbnailHit.HitView? {
            if let hit = view as? ThumbnailHit.HitView { return hit }
            for child in view.subviews { if let hit = descendant(child) { return hit } }
            return nil
        }
        func currentHit() -> ThumbnailHit.HitView? {
            guard let index = tray.imageSlots.firstIndex(of: .shot(selectedID)),
                  let item = native.collection.item(at: IndexPath(item: index, section: 0)) else { return nil }
            // This never-shown window has no display pass. Flush the reused
            // hosting view's new root before interacting with its actual row.
            item.view.needsLayout = true
            item.view.layoutSubtreeIfNeeded()
            return descendant(item.view)
        }
        try #require(serviceNativeScroll(until: { currentHit()?.row?.id == selectedID }))
        let hit = try #require(currentHit())
        let point = hit.convert(NSPoint(x: hit.bounds.midX, y: hit.bounds.midY), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: native.window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        hit.mouseDown(with: event)
        let held = try #require(hit.held)
        #expect(held.id == selectedID)
        let offset = try native.relativeY(selectedID)
        for index in 100..<103 {
            _ = try await store.importAsset(image(index, at: now.addingTimeInterval(Double(index))))
            await tray.refresh(); native.update()
            serviceNativeScroll(for: 0.03)
            #expect(currentHit() === hit)
            #expect(hit.held?.id == held.id && hit.held?.revision == held.revision && hit.downPoint != nil)
            #expect(abs(try native.relativeY(selectedID) - offset) <= 0.5)
        }
        // No permission request or attachment is dispatched by this held press.
        hit.abort()
        #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil })
        tray.stop(); await tray.finishStopping()
    }

    @Test func recentSingleColumnImagesKeepTheirNativeAnchorWithoutOlderHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-recent-single-column-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        var ids: [UUID] = []
        for index in 0..<3 {
            let value = image(index, at: now.addingTimeInterval(Double(index) - 3))
            ids.append(value.id); _ = try await store.importAsset(value)
        }
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        let native = NativeWarehouse(tray)
        defer { native.close(); tray.stop() }
        native.update(height: 144, columns: 1)
        #expect(!tray.hasScrollableOverflow && tray.slots == tray.latestSlots && tray.slots.count == 4)
        #expect(native.collection.frame.height == 282 && native.latestOffset == 138)
        #expect(!tray.browsingWarehouse && tray.warehouseScrollAnchor == nil)

        native.coordinator.startedLiveScroll()
        native.sample(34.5)
        let saved = try #require(tray.warehouseScrollAnchor)
        #expect(tray.browsingWarehouse && saved.slot == .shot(ids[0]))
        let relative = try native.relativeY(ids[0])
        for (height, columns): (CGFloat, Int) in [(120, 1), (76, 2), (144, 1)] {
            native.update(height: height, columns: columns)
            #expect(abs(try native.relativeY(ids[0]) - relative) <= 0.5)
            #expect(tray.warehouseScrollAnchor == saved)
            #expect(native.coordinator.collectionView(native.collection, numberOfItemsInSection: 0) == 4)
        }

        native.update(height: 144, captureActive: true, columns: 1)
        #expect(!tray.browsingWarehouse && native.scroll.contentView.bounds.minY == native.latestOffset)
        let camera = try #require(native.layout.layoutAttributesForItem(at: IndexPath(item: 3, section: 0))).frame
        #expect(native.scroll.contentView.bounds.contains(camera))
        let fixed = native.scroll.contentView.bounds.minY
        try native.wheel(80)
        #expect(native.scroll.contentView.bounds.minY == fixed)
        native.update(height: 120, captureActive: false, columns: 1)
        #expect(tray.browsingWarehouse && tray.warehouseScrollAnchor == saved)
        #expect(abs(try native.relativeY(ids[0]) - relative) <= 0.5)

        // Clearing the collection while capture owns the viewport must retire
        // the suspended anchor instead of reopening an empty 63 pt browsing row.
        native.update(height: 144, captureActive: true, columns: 1)
        tray.disconnect()
        native.update(height: 52, captureActive: false, columns: 1)
        #expect(tray.slots == [.camera] && !tray.browsingWarehouse && tray.warehouseScrollAnchor == nil)
        #expect(native.collection.frame.height == 52 && native.scroll.contentView.bounds.minY == 0)
        #expect(native.visibleItems() == ["camera"])
        tray.stop(); await tray.finishStopping()
    }

    @Test func activeCaptureShowsTheWholeCancelCellWhenOnlyOneContentRowFits() throws {
        let slots = (0..<3).map { _ in TrayContentSlot.shot(UUID()) } + [.camera]
        let geometry = TrayWarehouseScrollGeometry(slots: slots, cell: .init(width: 111, height: 63), gap: 6, padding: 6)
        let offset = geometry.captureOffset(viewport: 76)
        #expect(offset > 0 && geometry.rowTop(1) - offset >= 0)
        #expect(geometry.rowTop(1) - offset + geometry.size(at: 3).height <= 76)
        let clip = TrayWarehouseScroll.CaptureAwareClipView(frame: CGRect(x: 0, y: 0, width: 240, height: 76))
        clip.captureOffset = offset
        #expect(clip.constrainBoundsRect(CGRect(x: 0, y: 600, width: 240, height: 76)).minY == offset)
        clip.captureOffset = nil
    }

    @Test func remountAndCaptureCancellationRestoreTheSameHistoryImageAndOffset() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-remount-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        for index in 0..<20 { _ = try await store.importAsset(image(index, at: now.addingTimeInterval(Double(index) - 30))) }
        let tray = module(root, store: store)
        tray.visibilityNow = { now }
        try tray.start(); await tray.connect()
        let first = NativeWarehouse(tray)
        first.update(); first.coordinator.startedLiveScroll(); first.update(); first.sample(161.5)
        let saved = try #require(tray.warehouseScrollAnchor)
        let offset = first.scroll.contentView.bounds.minY
        first.close()
        let second = NativeWarehouse(tray)
        second.update(height: 120)
        #expect(abs(second.scroll.contentView.bounds.minY - offset) <= 0.5 && tray.warehouseScrollAnchor == saved)
        second.update(height: 76, captureActive: true)
        #expect(!tray.browsingWarehouse)
        let camera = try #require(second.layout.layoutAttributesForItem(at: IndexPath(item: tray.latestSlots.count - 1, section: 0))).frame
        #expect(second.scroll.contentView.bounds.contains(camera))
        let fixed = second.scroll.contentView.bounds.minY
        try second.wheel(80)
        #expect(second.scroll.contentView.bounds.minY == fixed)
        second.update(height: 120, captureActive: false)
        #expect(tray.browsingWarehouse && abs(second.scroll.contentView.bounds.minY - offset) <= 0.5)
        #expect(tray.warehouseScrollAnchor == saved)
        // Use a real display-backed window for the native scroll animation.
        // The user may need successive wheel ticks; no programmatic jump may
        // substitute for reaching the camera end under actual AppKit scrolling.
        second.window.center()
        second.window.orderFront(nil)
        let screen = try #require(second.window.screen)
        try #require(screen.visibleFrame.contains(second.window.frame) && second.window.isVisible)
        #expect(tray.browsingWarehouse && tray.warehouseScrollAnchor == saved)
        let beforeReturn = second.scroll.contentView.bounds.minY
        for _ in 0..<20 where tray.browsingWarehouse &&
            second.scroll.contentView.bounds.minY < second.latestOffset - 0.5 {
            try second.wheel(-120)
            serviceNativeScroll(for: 0.05)
        }
        #expect(second.scroll.contentView.bounds.minY > beforeReturn || !tray.browsingWarehouse)
        #expect(serviceNativeScroll(until: {
            !tray.browsingWarehouse && tray.warehouseScrollAnchor == nil
        }))
        #expect(!tray.browsingWarehouse && tray.warehouseScrollAnchor == nil)
        second.close()
        let third = NativeWarehouse(tray)
        third.update()
        #expect(third.coordinator.collectionView(third.collection, numberOfItemsInSection: 0) == tray.latestSlots.count)
        #expect(third.visibleItems().contains("camera"))
        third.close(); tray.stop(); await tray.finishStopping()
    }

    @Test func screenshotStartupPreservesDormantFilesAndTheirLegacySettings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-file-separation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let oldCopy = directory.appendingPathComponent("old-copy.txt")
        let bytes = Data("legacy file contents".utf8)
        try bytes.write(to: oldCopy)
        try TrayDisplayPreferences(screenshotSeconds: 60, fileSeconds: 1800, collectDownloads: true).save(in: root)
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let tray = module(root, store: store)
        try tray.start()
        await tray.connect()
        #expect(tray.active && tray.connected && tray.slots == [.camera] && tray.visibleIDs.isEmpty)
        tray.setScreenshotDisplaySeconds(30)
        tray.stop()
        await tray.finishStopping()
        let preferences = try TrayDisplayPreferences.load(in: root)
        #expect(preferences.fileSeconds == 1800 && preferences.collectDownloads && preferences.screenshotSeconds == 30)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["old-copy.txt"])
        #expect(try Data(contentsOf: oldCopy) == bytes)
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
        let unrelated = root.appendingPathComponent("file-settings.json")
        for value in ["480", "null"] {
            try Data("{\"archiveAfterSeconds\":\(value)}".utf8).write(to: unrelated)
            #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == 90)
        }
        try Data(#"{"lifecycle":{"archiveAfterSeconds":null}}"#.utf8).write(to: legacy)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == nil)
        try FileManager.default.removeItem(at: legacy)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == TrayDisplayPreferences().screenshotSeconds)
        try bytes.write(to: legacy)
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
