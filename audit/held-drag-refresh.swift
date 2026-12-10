// A diagnostic app linked to the actual testable NearpaneTray build. It uses
// production TraySurface/HitView/TrayModule and synthetic QueueStore records.
// Run: HeldDragRefresh /absolute/new/evidence/directory
// Drive with held-drag-control and the existing independent drop-fixture.
// Optional: launch this process with NEARPANE_DRAG_PRESESSION=1 and send
// preSession:true to the controller. Use an allocator diagnostic from launch.
// This is a native module fixture, not the signed Host or a malloc root-cause proof.
import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import RiftletCore
@testable import NearpaneTray

@MainActor private final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let output: URL
    private var store: QueueStore!
    private var tray: TrayModule!
    private var owner: TrayOwner!
    private var window: NSWindow!
    private var host: NSHostingView<AnyView>!
    private var timer: Timer?
    private weak var activeSource: ThumbnailHit.HitView?
    private var round = 0
    private var sequence = 0
    private var refreshing = false
    private var awaitingEnd = false
    private let preSession = ProcessInfo.processInfo.environment["NEARPANE_DRAG_PRESESSION"] == "1"
    private var pressedRound = 0

    init(output: URL) { self.output = output; super.init() }
    private func write(_ value: [String: Any], to name: String) throws {
        try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent(name), options: .atomic)
    }
    private func fail(_ error: Error) {
        try? write(["error": error.localizedDescription, "round": round], to: "failure.json")
        NSApp.terminate(nil)
    }
    private func views<T: NSView>(_ root: NSView, as type: T.Type) -> [T] {
        (root as? T).map { [$0] } ?? root.subviews.flatMap { views($0, as: type) }
    }
    private func makeAsset() throws -> ImportedAsset {
        sequence += 1
        let name = "synthetic-\(sequence)-\(UUID().uuidString).png"
        let file = output.appendingPathComponent("library/media").appendingPathComponent(name)
        guard let context = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.setFillColor(CGColor(red: CGFloat(sequence % 3) / 3, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: CGFloat(20 + sequence * 13), height: 20))
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        let bytes = try Data(contentsOf: file)
        return ImportedAsset(sourceKey: name, fileName: name,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), byteCount: Int64(bytes.count),
            pixelWidth: 320, pixelHeight: 180, mediaType: "image/png", origin: .synthetic)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                try FileManager.default.createDirectory(at: output.appendingPathComponent("library/media"), withIntermediateDirectories: true)
                let root = output.appendingPathComponent("library")
                store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
                var initial: [ImportedAsset] = []
                for _ in 0..<6 {
                    let image = try makeAsset()
                    _ = try await store.importAsset(image)
                    initial.append(image)
                }
                let store = self.store!
                tray = TrayModule { [weak self] changed, report in
                    let owner = TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(),
                        captureEntry: false, pin: { throw CancellationError() }, permission: { _, _ in .denied },
                        notify: changed, report: report)
                    self?.owner = owner
                    return owner
                }
                try tray.start(); await tray.connect()
                if preSession {
                    // Recreate the restored-file precondition before any user
                    // input. Touch only our own fresh synthetic media.
                    for image in initial {
                        let url = root.appendingPathComponent("media").appendingPathComponent(image.fileName)
                        let staged = output.appendingPathComponent(image.fileName)
                        try FileManager.default.moveItem(at: url, to: staged)
                        try FileManager.default.moveItem(at: staged, to: url)
                        let bytes = try Data(contentsOf: url)
                        guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == image.sha256
                        else { throw CocoaError(.fileReadCorruptFile) }
                    }
                    owner.thumbnails.clear()
                    await tray.refresh()
                    try write(["restoredBeforeInput": initial.map { $0.id.uuidString }], to: "restored.json")
                }
                tray.recordScrollOffset(1, browsing: true)
                host = NSHostingView(rootView: AnyView(TraySurface(tray, left: true).frame(width: 300, height: 280)))
                // Keep the source and independent receiver available together
                // when native Stage Manager groups ordinary application windows.
                window = NSPanel(contentRect: NSRect(x: 70, y: 300, width: 300, height: 280),
                    styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
                window.level = .floating
                window.collectionBehavior = [.canJoinAllApplications, .fullScreenAuxiliary]
                window.isReleasedWhenClosed = false; window.delegate = self
                window.title = "Nearpane 持拖刷新诊断"; window.identifier = .init("nearpane-drag-refresh-fixture")
                window.contentView = host; window.makeKeyAndOrderFront(nil)
                host.layoutSubtreeIfNeeded()
                let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.sample() }
                }
                self.timer = timer; RunLoop.main.add(timer, forMode: .common)
                NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
                    MainActor.assumeIsolated {
                        if let self, let host = self.host, event.window === self.window {
                            let pt = host.convert(event.locationInWindow, from: nil)
                            var hit: NSView? = host.hitTest(host.convert(pt,to:host.superview))
                            var path:[String] = []
                            var hitID = "none"
                            while let current = hit {
                                path.append(String(describing: type(of: current)))
                                if let v = current as? ThumbnailHit.HitView { hitID = v.row?.id.uuidString ?? "empty" }
                                hit = current.superview
                            }
                            try? self.write(["hitID":hitID,"hitViews":path,"local":NSStringFromPoint(pt),
                                "round":self.round,"pressedRound":self.pressedRound],to:"actual-down-\(self.round+1).json")
                        }
                    }
                    return event
                }
                try publishState()
            } catch { fail(error) }
        }
    }

    private func publishState() throws {
        guard let host, let window, let screen = NSScreen.screens.first else { return }
        let rows: [[String: Any]] = views(host, as: ThumbnailHit.HitView.self).compactMap { view in
            guard let row = view.row, view.window != nil, !view.visibleRect.isEmpty else { return nil }
            let id = "held-drag-source-" + row.id.uuidString
            view.setAccessibilityIdentifier(id)
            let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
            let visible = view.visibleRect.intersection(view.bounds)
            guard visible.width >= 4, visible.height >= 4 else { return nil }
            let localPoint = NSPoint(x: visible.midX, y: visible.midY)
            let screenPoint = window.convertPoint(toScreen: view.convert(localPoint, to:nil))
            let middle = view.convert(localPoint, to:host.superview)
            let native = host.hitTest(middle)
            return ["start":[screenPoint.x,screen.frame.maxY-screenPoint.y], "nativeCenter": native === view || native?.isDescendant(of: view) == true,
                "clip":NSStringFromRect(view.visibleRect),"hit":String(describing:native.map { type(of:$0) }),
                "id": id, "assetID": row.id.uuidString, "sequence": row.sequence,
                "sha256": row.image.sha256, "bytes": row.image.byteCount,
                "frameQuartz": [frame.minX, screen.frame.maxY - frame.maxY, frame.width, frame.height]]
        }
        try write(["pid": ProcessInfo.processInfo.processIdentifier, "bundlePath": Bundle.main.bundleURL.path,
            "scope": "Actual TraySurface in a synthetic native module fixture; not the signed Host",
            "rounds": round, "refreshing": refreshing, "sources": rows,
            "MallocScribble": ProcessInfo.processInfo.environment["MallocScribble"] ?? "unset",
            "MallocStackLogging": ProcessInfo.processInfo.environment["MallocStackLogging"] ?? "unset"], to: "state.json")
    }

    private func sample() {
        guard !refreshing, let host else { return }
        // Observe weakly: retaining the source in this diagnostic would mask
        // the lifetime failure this run is meant to exercise.
        if let source = activeSource, source.activeDrag != nil { return }
        activeSource = nil
        if awaitingEnd {
            awaitingEnd = false
            let finishedRound = round
            Task {
                let deadline = ContinuousClock.now + .seconds(2)
                while await tray.updateRequiresTrayToFinish(), ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(30))
                }
                try? write(["round": finishedRound, "updateStillDeferred": await tray.updateRequiresTrayToFinish()],
                    to: "ended-\(finishedRound).json")
                try? publishState()
            }
        }
        if preSession, pressedRound == round, NSEvent.pressedMouseButtons & 1 != 0,
           let pressed = views(host, as: ThumbnailHit.HitView.self).first(where: {
               $0.downPoint != nil && $0.activeDrag == nil && $0.window != nil
           }), let row = pressed.row {
            pressedRound = round + 1
            refreshBeforeSession(pressed, row: row, in: host)
            return
        }
        guard let source = views(host, as: ThumbnailHit.HitView.self).first(where: { $0.activeDrag != nil }),
              let drag = source.activeDrag else { return }
        let offered = NSPasteboard(name: .drag).string(forType: .fileURL)
        guard NSEvent.pressedMouseButtons & 1 != 0,
              offered.flatMap(URL.init(string:))?.lastPathComponent == drag.row.image.fileName else { return }
        activeSource = source; refreshing = true; awaitingEnd = true; round += 1
        let thisRound = round, sourceID = drag.row.id
        Task { [weak source] in
            do {
                let before = tray.warehouseRows.count
                let originalBytes = try Data(contentsOf: output.appendingPathComponent("library/media").appendingPathComponent(drag.row.image.fileName))
                let added = try await store.importAsset(makeAsset())
                owner.thumbnails.clear()
                await tray.refresh()
                // Let the actual SwiftUI/NSCollectionView layout and background
                // ImageIO callbacks run while the helper keeps the mouse down.
                for row in tray.warehouseRows { tray.thumbnail(row, pixels: 256) { _ in } }
                for _ in 0..<6 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(30)) }
                let sameSource = views(host, as: ThumbnailHit.HitView.self).contains { $0 === source && $0.row?.id == sourceID }
                let collectionCounts = views(host, as: NSCollectionView.self).map { $0.numberOfItems(inSection: 0) }
                let values: [String: Any] = [
                    "round": thisRound, "nativeSourceActive": source?.activeDrag?.row.id == sourceID,
                    "dragPasteboardMatchesOriginal": NSPasteboard(name: .drag).string(forType: .fileURL) == offered,
                    "refreshWhileButtonDown": NSEvent.pressedMouseButtons & 1 != 0,
                    "rowsBefore": before, "rowsAfter": tray.warehouseRows.count,
                    "addedRecordInProjection": tray.warehouseRows.contains { $0.id == added.id },
                    "addedRecordInNativeCollection": collectionCounts.contains(tray.warehouseRows.count),
                    "sameSourceViewStillInHierarchy": sameSource,
                    "nativeCollectionCounts": collectionCounts,
                    "updateDeferredDuringDrag": await tray.updateRequiresTrayToFinish(),
                    "sourceAssetID": sourceID.uuidString, "sourceSHA256": drag.row.image.sha256,
                    "sourceBytesMatch": SHA256.hash(data: originalBytes).map { String(format: "%02x", $0) }.joined() == drag.row.image.sha256]
                try write(values, to: "held-refresh-\(thisRound).json")
                refreshing = false; try publishState()
            } catch { refreshing = false; fail(error) }
        }
    }
    private func refreshBeforeSession(_ pressed: ThumbnailHit.HitView, row: AssetRecord, in host: NSView) {
        refreshing = true
        let index = pressedRound, before = tray.warehouseRows.count
        let count = NSPasteboard(name: .drag).changeCount
        Task { [weak pressed] in
            defer { refreshing = false }
            do {
                let added = try await store.importAsset(makeAsset())
                owner.thumbnails.clear()
                await tray.refresh()
                for record in tray.warehouseRows { tray.thumbnail(record, pixels: 256) { _ in } }
                for _ in 0..<6 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(30)) }
                let retained = views(host, as: ThumbnailHit.HitView.self).contains {
                    $0 === pressed && $0.row?.id == row.id && $0.downPoint != nil && $0.activeDrag == nil
                }
                let counts = views(host, as: NSCollectionView.self).map { $0.numberOfItems(inSection: 0) }
                try write(["round": index, "sourceAssetID": row.id.uuidString, "samePress": retained,
                    "buttonDown": NSEvent.pressedMouseButtons & 1 != 0,
                    "pasteboardUnchanged": NSPasteboard(name: .drag).changeCount == count,
                    "addedRecordInProjection": tray.warehouseRows.contains { $0.id == added.id },
                    "addedRecordInNativeCollection": counts.contains(tray.warehouseRows.count),
                    "rowsBefore": before, "rowsAfter": tray.warehouseRows.count],
                    to: "pressed-refresh-\(index).json")
            } catch { fail(error) }
        }
    }
    func windowDidMove(_ notification: Notification) { try? publishState() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        timer?.invalidate()
        Task {
            tray?.stop(); await tray?.finishStopping()
            try? write(["clean": true, "rounds": round], to: "closed.json")
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main private enum Entry {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        guard !FileManager.default.fileExists(atPath: output.path) else { exit(2) }
        do { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        catch { exit(2) }
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let fixture = Fixture(output: output); app.delegate = fixture
        withExtendedLifetime(fixture) { app.run() }
    }
}
