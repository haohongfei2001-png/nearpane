import AppKit
import CryptoKit
import Foundation
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor struct TrayOriginalPreparationTests {
    private func image(_ index: Int) -> ImportedAsset {
        .init(sourceKey: "original-preparation-\(index)", fileName: "original-\(index).png",
              sha256: String(repeating: "a", count: 64), byteCount: 10,
              pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
    }

    private final class ObservedDrag: ThumbnailHit.HitView {
        var starts = 0
        override func startDragging(_ item: NSDraggingItem, event: NSEvent) { starts += 1 }
    }

    @Test func nativeDragPreviewRemainsRenderableThroughThinCapturesAndRefits() {
        _ = NSApplication.shared
        let view = ObservedDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        for size in [CGSize(width: 0.01, height: 59), CGSize(width: 99, height: 0.01), .zero] {
            view.imageSize = size
            let frame = view.dragPreviewFrame
            #expect(frame.width >= 1 && frame.height >= 1)
            #expect(frame.midX == view.bounds.midX && frame.midY == view.bounds.midY)
            #expect(view.imageFrame.size == size)
        }
        view.imageSize = CGSize(width: 81.75, height: 47.5)
        #expect(view.dragPreviewFrame == view.imageFrame)
    }

    @Test func delayedOriginalCannotBorrowANewPressOutsideTheTray() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let bytes = Data("verified synthetic original".utf8)
        let file = media.appendingPathComponent("original.png")
        try bytes.write(to: file)
        let row = try await store.importAsset(.init(sourceKey: "held-original", fileName: file.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), byteCount: Int64(bytes.count),
            pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic))
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start()
        await module.connect()
        defer { module.stop() }
        let sessionID = try #require(module.archiveSession)
        let earlier = UUID()
        module.reportDragPreparationIssue("原图不可用", assetID: earlier, session: sessionID)
        module.reportDragPreparationIssue(nil, assetID: row.id, session: sessionID)
        #expect(module.dragBadge(for: earlier) == "拖出失败")
        #expect(module.dragNotice(for: row.id) == nil)
        let window = NSWindow(contentRect: NSRect(x: 10_000, y: 10_000, width: 100, height: 60),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        let view = ObservedDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        window.contentView = view
        window.orderFront(nil)
        view.configure(row: row, module: module)
        var releases: UInt32? = 17
        view.mouseButtonIsDown = { true }
        view.mouseReleaseCount = { releases }
        func crossThreshold() throws {
            let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 10, y: 10),
                modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            let drag = try #require(NSEvent.mouseEvent(with: .leftMouseDragged, location: CGPoint(x: 24, y: 10),
                modifierFlags: [], timestamp: 2, windowNumber: window.windowNumber, context: nil,
                eventNumber: 2, clickCount: 1, pressure: 1))
            view.mouseDown(with: down)
            view.mouseDragged(with: drag)
        }
        try crossThreshold()
        let read = try #require(view.dragLoad)
        // Neither the click nor the native drag owns the handoff yet.
        #expect(!module.pointer.isHolding && !module.dragOriginalInUse(row.id))
        #expect(view.isPreparingHeldDrag)
        #expect(module.blocksAutomaticBoardPresentation)
        #expect(await module.updateRequiresTrayToFinish())
        // Before the queued verification returns, a release bypasses the
        // source and a new press elsewhere leaves the left button down.
        releases = 18
        #expect(!view.isPreparingHeldDrag)
        #expect(!module.blocksAutomaticBoardPresentation)
        await read.value
        try #require(view.dragURL?.lastPathComponent == file.lastPathComponent)
        #expect(view.starts == 0 && view.activeDrag == nil && view.downPoint == nil)
        #expect(!module.dragOriginalInUse(row.id))
        #expect(await !module.updateRequiresTrayToFinish())

        try crossThreshold()
        #expect(view.starts == 1 && module.dragOriginalInUse(row.id))
        #expect(module.dragNotice(for: earlier) == nil)
        _ = view.finishDrag([])
        #expect(!module.dragOriginalInUse(row.id))

        // A missing counter alone cannot suppress an ordinary gesture.
        releases = nil
        try crossThreshold()
        #expect(view.starts == 2 && module.dragOriginalInUse(row.id))
        ThumbnailHit.dismantleNSView(view, coordinator: ())
        #expect(module.dragOriginalInUse(row.id))
        _ = view.finishDrag([])
        #expect(!module.dragOriginalInUse(row.id))
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func browsingOnlyLoadsThumbnailsAndLeavingCancelsHoverPreparationButNotAHeldPress() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-original-intent-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var rows = [AssetRecord]()
        for index in 0..<12 { rows.append(try await store.importAsset(image(index))) }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let view = ThumbnailHit.HitView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        for row in rows {
            view.configure(row: row, module: module)
            #expect(view.dragLoad == nil && view.dragURL == nil)
        }
        let entered = try #require(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
            timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, trackingNumber: 1, userData: nil))
        let exited = try #require(NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [],
            timestamp: 2, windowNumber: 0, context: nil, eventNumber: 2, trackingNumber: 1, userData: nil))
        view.mouseEntered(with: entered)
        let hover = try #require(view.dragLoad)
        #expect(!view.isPreparingHeldDrag)
        view.mouseExited(with: exited)
        #expect(hover.isCancelled && view.dragLoad == nil)

        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .init(x: 10, y: 20), modifierFlags: [],
            timestamp: 3, windowNumber: 0, context: nil, eventNumber: 3, clickCount: 1, pressure: 1))
        view.mouseDown(with: down)
        let heldRead = try #require(view.dragLoad)
        view.mouseExited(with: exited)
        #expect(!heldRead.isCancelled && view.dragLoad != nil && view.downPoint != nil)
        ThumbnailHit.dismantleNSView(view, coordinator: ())
        #expect(heldRead.isCancelled && view.dragLoad == nil && view.downPoint == nil)
        await hover.value; await heldRead.value
        module.stop(); await module.finishStopping()
    }

    @Test func streamingAdmissionPreservesOriginalIdentityAndRejectsSameSizeReplacement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let file = media.appendingPathComponent("streamed.png")
        var bytes = Data(repeating: 0x29, count: ScreenshotFileDigest.chunkBytes * 3 + 17)
        try bytes.write(to: file)
        let asset = ImportedAsset(sourceKey: "streamed-original", fileName: file.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 17,
            mediaType: "image/png", origin: .synthetic)
        let reader = ScreenshotArchiveMedia()
        let first = try #require(try await reader.checkedOriginal(asset, root: root))
        #expect(first.isCurrent)
        let restore = try await ScreenshotArchiveMedia.RestoreVerifier.shared.source(asset, root: root)
        #expect(restore.verified == first.verified)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file)
        #expect(!first.isCurrent)
        #expect(try await reader.checkedOriginal(asset, root: root) == nil)
        do {
            _ = try await ScreenshotArchiveMedia.RestoreVerifier.shared.source(asset, root: root)
            Issue.record("Same-size changed original must not be restored")
        } catch let error as ScreenshotArchiveMedia.RestoreFailure {
            #expect(error == .replaced)
        }
    }

    @Test func cancellingPreparationReachesTheIndependentOriginalReader() async throws {
        let events = AsyncStream<Bool>.makeStream()
        let finishRead = DispatchSemaphore(value: 0)
        let reader = ScreenshotArchiveMedia(readOriginal: { _, _ in
            #expect(!Thread.isMainThread)
            events.continuation.yield(false)
            _ = finishRead.wait(timeout: .now() + 5)
            events.continuation.yield(Task.isCancelled)
            events.continuation.finish()
            return Data([1, 2, 3])
        })
        let asset = image(1)
        let request = Task { await reader.originalBytes(asset, root: FileManager.default.temporaryDirectory) }
        var event = events.stream.makeAsyncIterator()
        #expect(await event.next() == false)
        request.cancel()
        finishRead.signal()
        #expect(await event.next() == true)
        #expect(await request.value == nil)
    }
}
