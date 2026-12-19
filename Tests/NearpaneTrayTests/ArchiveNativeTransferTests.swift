import AppKit
import CryptoKit
import Darwin
import RiftletCore
import SwiftUI
import Testing
@testable import NearpaneTray

/// In a dedicated macOS test desktop only. The source is the production
/// archive. A second process receives the actual pasteboard items and hashes
/// the bytes. No direct performDragOperation or hand-built receive callback.
@MainActor @Suite(.serialized)
struct ArchiveNativeTransferTests {
    @MainActor private final class ControlSource: NSView, NSDraggingSource {
        var urls: [URL] = []
        private var down: NSEvent?
        override func mouseDown(with event: NSEvent) { down = event }
        override func mouseDragged(with event: NSEvent) {
            guard let down else { return }
            self.down = nil
            let point = convert(event.locationInWindow, from: nil)
            let items = urls.map { url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                item.setDraggingFrame(CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20),
                    contents: NSWorkspace.shared.icon(forFile: url.path))
                return item
            }
            beginDraggingSession(with: items, event: down, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }

    private func wait(_ stage: String, ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
        let completed = ready()
        try #require(completed, "Archive drag: \(stage)")
    }

    private func json(_ file: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // NSDraggingSession runs its own event tracking loop. Post the entire
    // gesture from outside that loop, including mouse-up on cancellation.
    private nonisolated static func drag(from start: CGPoint, to target: CGPoint, state: URL, run: String, round: Int,
        beforeThreshold: (@MainActor @Sendable () async throws -> Void)?) async throws {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: source, mouseType: type,
                mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, start)
        try await Task.sleep(for: .milliseconds(80))
        post(.leftMouseDown, start)
        var release = start
        defer { post(.leftMouseUp, release) }
        try await Task.sleep(for: .milliseconds(120))
        if let beforeThreshold {
            // Keep this one press below the 4 pt drag threshold until the
            // real collection shows the inserted image, before CoreDrag starts.
            release.x += 2
            post(.leftMouseDragged, release)
            try await beforeThreshold()
        }
        for index in 1...30 {
            let t = CGFloat(index) / 30
            release = CGPoint(x: start.x + t * (target.x - start.x), y: start.y + t * (target.y - start.y))
            post(.leftMouseDragged, release)
            try await Task.sleep(for: .milliseconds(23))
        }
        release = target
        // Keep mouse-up independent of the source's tracking loop. A cold
        // original may start CoreDrag several events into this gesture.
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if let data = try? Data(contentsOf: state),
               let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               info["run"] as? String == run, info["rounds"] as? Int == round {
                try await Task.sleep(for: .milliseconds(120))
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Independent receiver did not observe the held drag")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_ARCHIVE_DRAG_FIXTURE"] != nil &&
                   CGPreflightPostEventAccess(), "Requires the isolated AppKit drag fixture and event posting access"))
    func realArchiveDragsToIndependentAppKitReceiver() async throws {
        let environment = ProcessInfo.processInfo.environment
        let screen = try #require(NSScreen.screens.first, "Archive drag fixture needs a desktop")
        try #require(NSEvent.pressedMouseButtons == 0)
        let savedPointer = CGEvent(source: nil)?.location
        defer { if let savedPointer { CGWarpMouseCursorPosition(savedPointer) } }
        let fixture = try #require(environment["NEARPANE_ARCHIVE_DRAG_FIXTURE"])
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Nearpane-archive-desktop-" + UUID().uuidString)
        let media = root.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("receiver")
        let receiver = Process()
        receiver.executableURL = URL(fileURLWithPath: fixture)
        receiver.arguments = [output.path]
        receiver.environment = environment.merging(["NEARPANE_ARCHIVE_TEST_RECEIVER": "1"]) { _, updated in updated }
        try receiver.run()
        defer { if receiver.isRunning { receiver.terminate() } }
        let state = output.appendingPathComponent("state.json")
        try await wait("independent receiver visible") { self.json(state) != nil }
        let details = try #require(json(state))
        let run = try #require(details["run"] as? String)
        let number = try #require(details["windowNumber"] as? Int)
        let ownerPID = try #require(details["pid"] as? Int32)
        try #require(ownerPID == receiver.processIdentifier && ownerPID != getpid())
        @MainActor func liveDropArea() -> CGRect? {
            guard let info = json(state), info["run"] as? String == run,
                  info["pid"] as? Int32 == ownerPID, info["windowNumber"] as? Int == number,
                  info["acceptingDrops"] as? Bool == true,
                  let view = info["receiver"] as? [String: Any], let bounds = view["appKit"] as? [String: NSNumber],
                  let x = bounds["x"], let y = bounds["y"], let w = bounds["width"], let h = bounds["height"] else { return nil }
            return CGRect(x: x.doubleValue, y: y.doubleValue, width: w.doubleValue, height: h.doubleValue)
                .insetBy(dx: 16, dy: 16).intersection(screen.visibleFrame)
        }
        let rect = CGRect(x: screen.visibleFrame.minX + max(12, (screen.visibleFrame.width / 2 - 560) / 2), y: screen.visibleFrame.midY - 190, width: 560, height: 380)
        let receiverFrame = try #require(details["windowAppKit"] as? [String: NSNumber])
        let receiverLeft = try #require(receiverFrame["x"]).doubleValue
        try #require(screen.visibleFrame.contains(rect) && rect.maxX < receiverLeft,
                     "Independent receiver must not cover any source row")
        let policy = NSApp.activationPolicy()
        if policy == .prohibited { NSApp.setActivationPolicy(.accessory) }
        defer { if policy == .prohibited { NSApp.setActivationPolicy(policy) } }
        let window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        defer { window.orderOut(nil); window.close() }
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("saved"))
        try files.start()
        defer { files.stop() }
        var sources: [URL] = []
        for index in 1...3 {
            let url = root.appendingPathComponent("sample-\(index).txt")
            try Data("synthetic archive control \(index)".utf8).write(to: url)
            sources.append(url)
        }
        await files.importFiles(sources)
        let records = files.archivedFiles
        try #require(records.count == 3)
        let fileHashes = try records.map { hash(try Data(contentsOf: $0.url)) }
        let control = ControlSource(frame: CGRect(origin: .zero, size: rect.size))
        control.urls = records.map(\.url)
        window.contentView = control
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        // Stage Manager can reposition a newly keyed window. Resolve its
        // live center only after the window server agrees on the target.
        var stableFrame = window.frame
        var stableSince = ContinuousClock.now
        try await wait("control active") {
            let frame = window.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            guard window.isKeyWindow, frame == stableFrame,
                  NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) == window.windowNumber else {
                stableFrame = frame
                stableSince = .now
                return false
            }
            return stableSince.duration(to: .now) >= .milliseconds(250)
        }
        var round = 0
        @MainActor func trial(_ label: String, from point: CGPoint, expected: [String],
            verifySource: (@MainActor () -> Bool)? = nil,
            beforeThreshold: (@MainActor @Sendable () async throws -> Void)? = nil) async throws {
            try await Task.sleep(for: .milliseconds(160))
            // state.json establishes geometry, not z-order. The positive
            // control and every following round need both endpoints exposed
            // before mouse-down. Never replay a gesture after dispatch.
            var dropPoint: CGPoint?
            var reported = Set<Int>()
            try await wait("uncovered native endpoints for " + label) {
                guard receiver.isRunning, let box = liveDropArea(), !box.isEmpty else { return false }
                let sourceNumber = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
                if sourceNumber != window.windowNumber {
                    if reported.insert(sourceNumber).inserted {
                        print("ARCHIVE_ENDPOINT source=\(point) expected=\(window.windowNumber) hit=\(sourceNumber)")
                    }
                    return false
                }
                // Stay inside the visible drop view. A sheet over its center
                // cannot be mistaken for a rejected transfer to the receiver.
                for x: CGFloat in [0.5, 0.9, 0.1, 0.7, 0.3] {
                    for y: CGFloat in [0.5, 0.1, 0.9, 0.3, 0.7] {
                        let p = CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
                        guard !window.frame.contains(p) else { continue }
                        let hit = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
                        if hit == number { dropPoint = p; return true }
                        if reported.insert(hit).inserted {
                            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]]
                            let row = rows?.first { $0[kCGWindowNumber as String] as? Int == hit }
                            let level = row?[kCGWindowLayer as String] as? Int ?? -1
                            let owner = row?[kCGWindowOwnerPID as String] as? Int32 ?? -1
                            print("ARCHIVE_ENDPOINT receiver=\(number) box=\(box) point=\(p) hit=\(hit) pid=\(owner) layer=\(level)")
                        }
                    }
                }
                return false
            }
            let target = try #require(dropPoint)
            try #require(liveDropArea()?.contains(target) == true)
            print("ARCHIVE_ENDPOINT \(label) source=\(point) verifiedDropPoint=\(target) receiver=\(number)")
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]]
            let owned = windows?.contains {
                ($0[kCGWindowNumber as String] as? Int) == number && ($0[kCGWindowOwnerPID as String] as? Int32) == ownerPID
            }
            try #require(owned == true)
            try #require(NSEvent.pressedMouseButtons == 0)
            try #require(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber)
            try #require(NSWindow.windowNumber(at: target, belowWindowWithWindowNumber: 0) == number)
            let sourceIsCurrent = verifySource?() ?? true
            try #require(sourceIsCurrent, "The original thumbnail must still be under the pointer")
            let top = screen.frame.maxY
            // Keep the testing task's issue recorder across the actor hop.
            // The nonisolated sender runs outside AppKit's tracking loop.
            try await Self.drag(from: CGPoint(x: point.x, y: top - point.y),
                to: CGPoint(x: target.x, y: top - target.y), state: state, run: run, round: round + 1, beforeThreshold: beforeThreshold)
            round += 1
            let receipt = output.appendingPathComponent(String(format: "drop-%@-%04d.json", run, round))
            try await wait("receiver round \(round) \(label) from \(point) to \(target)") {
                guard let value = self.json(receipt)?["verification"] as? String else { return false }
                return value != "pending"
            }
            let result = try #require(json(receipt))
            let items = try #require(result["files"] as? [[String: Any]])
            let actual = items.compactMap { $0["sha256"] as? String }
            print("ARCHIVE_NATIVE_DRAG \(label) items=\(items.count) types=\(items.compactMap { $0["receivedType"] as? String }) hashes=\(actual) expected=\(expected)")
            try #require(result["verification"] as? String == "complete")
            #expect(items.count == expected.count && actual == expected)
        }
        try await trial("AppKit-control", from: CGPoint(x: window.frame.midX, y: window.frame.midY), expected: fileHashes)

        @MainActor func show<Content: View>(_ view: Content) {
            let host = NSHostingView(rootView: view
                .frame(width: rect.width, height: rect.height)
                .environment(\.accessibilityEnabled, true)
                .transaction { $0.disablesAnimations = true })
            host.sizingOptions = []
            host.frame = CGRect(origin: .zero, size: rect.size)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
        }
        let finder = ScreenshotArchiveScrollTests()
        @MainActor func center(_ identifier: String) async throws -> CGPoint {
            try await wait("visible source \(identifier)") {
                guard let node = finder.node(identifier, in: window) else { return false }
                let frame = finder.frame(node)
                return !frame.isEmpty && window.frame.contains(frame)
            }
            let frame = finder.frame(try #require(finder.node(identifier, in: window)))
            return CGPoint(x: frame.midX, y: frame.midY)
        }

        let fileNavigation = FileArchiveNavigationState()
        fileNavigation.selectAll(in: records.map(\.id))
        show(FileArchiveView(module: files, navigation: fileNavigation))
        for (index, file) in records.enumerated() {
            let point = try await center("file-archive-item-" + file.id.uuidString)
            try await trial("file-group-\(index)", from: point, expected: fileHashes)
        }
        fileNavigation.selection.ids.remove(records[1].id)
        let single = try await center("file-archive-item-" + records[1].id.uuidString)
        try await trial("unselected-file", from: single, expected: [fileHashes[1]])

        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var images: [AssetRecord] = []
        let day = Calendar.current.startOfDay(for: .now).addingTimeInterval(3600)
        @MainActor func importImage(_ index: Int) async throws -> AssetRecord {
            let name = "synthetic-\(index).png"
            let bytes: Data
            let width: Int
            let height: Int
            if index == 2 && environment["NEARPANE_ARCHIVE_REAL_SCREENSHOT"] == "1" {
                // Capture only the separately controlled source test window.
                // The runner must return real WindowServer bytes or fail.
                let original = root.appendingPathComponent("windowserver-original.png")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l", String(window.windowNumber), "-t", "png", original.path]
                try #require(window.isVisible && window.isOnActiveSpace)
                try process.run()
                process.waitUntilExit()
                try #require(process.terminationStatus == 0 && FileManager.default.fileExists(atPath: original.path))
                bytes = try Data(contentsOf: original)
                let bitmap = try #require(NSBitmapImageRep(data: bytes))
                width = bitmap.pixelsWide
                height = bitmap.pixelsHigh
                try #require(width >= 300 && height >= 200)
                print("ARCHIVE_NATIVE_SCREENSHOT index=\(index) pixelWidth=\(width) pixelHeight=\(height) sha256=\(hash(bytes))")
            } else {
                let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 480 + index, pixelsHigh: 300,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 0))
                let pixels = try #require(bitmap.bitmapData)
                memset(pixels, Int32(index * 44), bitmap.bytesPerRow * bitmap.pixelsHigh)
                bytes = try #require(bitmap.representation(using: .png, properties: [:]))
                width = bitmap.pixelsWide
                height = bitmap.pixelsHigh
            }
            try bytes.write(to: media.appendingPathComponent(name))
            let image = ImportedAsset(sourceKey: name, fileName: name, sha256: hash(bytes), byteCount: Int64(bytes.count),
                pixelWidth: width, pixelHeight: height, mediaType: "image/png",
                capturedAt: day.addingTimeInterval(Double(index)), origin: .synthetic)
            return try await store.importAsset(image)
        }
        for index in 1...3 { images.insert(try await importImage(index), at: 0) }
        let tray = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start()
        defer { tray.stop() }
        await tray.connect()
        let navigation = ScreenshotArchiveNavigationState()
        navigation.selecting = true
        show(ScreenshotArchiveView(module: tray, navigation: navigation))
        let ids = images.map(\.id)
        let hashes = images.map(\.image.sha256)
        let first = "archive-capture-" + ids[0].uuidString
        _ = try await center(first)
        navigation.selection.ids = Set(ids)
        for (index, image) in images.enumerated() {
            let point = try await center("archive-capture-" + image.id.uuidString)
            try await trial("image-group-\(index)", from: point, expected: hashes)
        }
        try await wait("image drag released") { !navigation.dragging }
        #expect(navigation.selection.ids == Set(ids))

        // Repeat the original-file handoff through the sidebar's AppKit
        // source, not the archive's SwiftUI Transferable. Reuse both windows.
        for index in 4...6 { _ = try await importImage(index) }
        await tray.refresh()
        let held = images[1]
        try #require(tray.warehouseRows.count == 6 && tray.warehouseRows[4].id == held.id)
        tray.recordScrollOffset(1, browsing: true)
        show(TraySurface(tray, left: true, settings: .init(), showsCaptureControls: true)
            .frame(width: 240, height: 340))
        // Return only coordinates, so the test itself never keeps a recycled
        // NSView alive across a refresh or a native dragging session.
        @MainActor func visiblePoint(_ id: UUID, in view: NSView?) -> CGPoint? {
            guard let view, !view.isHiddenOrHasHiddenAncestor else { return nil }
            if let hit = view as? ThumbnailHit.HitView, hit.row?.id == id,
               hit.window === window, let content = window.contentView {
                // On unclipped AppKit hosts visibleRect can cover the entire
                // scroll viewport in each cell's coordinates, even after
                // layout. Only the intersection belongs to this thumbnail.
                let visible = hit.bounds.intersection(hit.visibleRect)
                guard visible.width > 32, visible.height > 32 else { return nil }
                let local = NSPoint(x: visible.midX, y: visible.midY)
                let point = hit.convert(local, to: nil)
                let parentPoint = content.superview?.convert(point, from: nil) ?? point
                guard content.hitTest(parentPoint) === hit else { return nil }
                return window.convertPoint(toScreen: point)
            }
            for child in view.subviews {
                if let point = visiblePoint(id, in: child) { return point }
            }
            return nil
        }
        try await wait("fifth screenshot mounted in its own column") {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            guard let point = visiblePoint(held.id, in: window.contentView) else { return false }
            return abs(point.x - window.frame.midX) > 32
        }
        let point = try #require(visiblePoint(held.id, in: window.contentView))
        let original = media.appendingPathComponent(held.image.fileName)
        let bytes = try Data(contentsOf: original)
        try await trial("sidebar-held-refresh", from: point, expected: [held.image.sha256],
                        verifySource: { visiblePoint(held.id, in: window.contentView) == point },
                        beforeThreshold: {
            print("SIDEBAR_PRESS expected=\(held.sequence) observed=\(tray.pressedThumbnail?.row?.sequence.description ?? "none") mouse=\(NSEvent.pressedMouseButtons) ready=\(tray.pressedThumbnail?.dragURL != nil)")
            try await self.wait("fifth screenshot owns the held press") { tray.pressedThumbnail?.row?.id == held.id }
            try await self.wait("held original verified before refresh") { tray.pressedThumbnail?.dragURL != nil }
            let source = try #require(tray.pressedThumbnail.map { ObjectIdentifier($0) })
            // Restore the same bytes with a new inode. The cached descriptor
            // stamp must be revalidated as the held gesture crosses 4 pt.
            try bytes.write(to: original, options: .atomic)
            let added = try await importImage(7)
            await tray.refresh()
            try await self.wait("new native cell before drag starts") {
                visiblePoint(added.id, in: window.contentView) != nil
            }
            try #require(NSEvent.pressedMouseButtons & 1 != 0)
            try #require(tray.pressedThumbnail.map { ObjectIdentifier($0) } == source)
            try #require(tray.pressedThumbnail?.row?.id == held.id && tray.pressedThumbnail?.downPoint != nil)
            try #require(tray.pressedThumbnail?.activeDrag == nil && !tray.dragOriginalInUse(held.id))
        })
        try await wait("accepted sidebar copy released") {
            !tray.dragOriginalInUse(held.id) && tray.warehouseRows.first { $0.id == held.id }?.visibility == .swallowed
        }
        let retained = try #require(try await store.asset(id: held.id))
        #expect(retained.visibilityReason == .traySelection && retained.activeOperationID == nil)
        #expect(try Data(contentsOf: original) == bytes)
        #expect(await !tray.updateRequiresTrayToFinish())
    }
}
