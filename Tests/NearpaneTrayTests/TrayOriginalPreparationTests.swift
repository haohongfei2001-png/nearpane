import AppKit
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
