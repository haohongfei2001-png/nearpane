import AppKit
import CryptoKit
import SwiftUI
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor @Suite(.serialized)
struct ScreenshotArchiveScrollTests {
    private func capture(_ index: Int, at day: Date, in store: QueueStore, media: URL? = nil) async throws -> AssetRecord {
        let id = UUID()
        let name = media == nil ? "arrival-\(index).png" : id.uuidString.lowercased() + ".png"
        var digest = String(repeating: "a", count: 64)
        var size: Int64 = 3
        if let media {
            let context = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(gray: CGFloat(index) / 5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
            let bitmap = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
            try bytes.write(to: media.appendingPathComponent(name))
            digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            size = Int64(bytes.count)
        }
        return try await store.importAsset(.init(id: id, sourceKey: "arrival-\(index)", fileName: name,
            sha256: digest, byteCount: size, pixelWidth: 40, pixelHeight: 20, mediaType: "image/png",
            capturedAt: day.addingTimeInterval(Double(index)), origin: .synthetic))
    }

    @Test func copyTextFromTheActualDetailKeepsOriginalAndRespectsCancellation() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let bytes = try ScreenshotTextRecognitionTests.fixture(["截图文字 4287", "本机识别 ABC"], font: "PingFangSC-Regular")
        let id = UUID(), name = id.uuidString.lowercased() + ".png"
        try bytes.write(to: media.appendingPathComponent(name))
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let row = try await store.importAsset(.init(id: id, sourceKey: "text", fileName: name, sha256: digest,
            byteCount: Int64(bytes.count), pixelWidth: 1000, pixelHeight: 320, mediaType: "image/png",
            capturedAt: .now, origin: .synthetic))
        let ticket = try await store.beginTraySelection(assetID: row.id, expectedRevision: row.visibilityRevision, fromHistory: false)
        await store.endTraySelection(ticket)
        let original = try Data(contentsOf: media.appendingPathComponent(row.image.fileName))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start()
        await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        navigation.selectedID = id
        let window = NSPanel(contentRect: CGRect(x: 10_000, y: 10_000, width: 680, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        var archive = ScreenshotArchiveView(module: module, navigation: navigation)
        archive.copyPasteboard = board
        window.contentView = NSHostingView(rootView: archive.frame(width: 680, height: 450)
            .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop(); module.closeArchive() }
        let copy = "screenshot-library-copy-text"
        try await until("text action", diagnostics: { "missing detail action" }) { node(copy, in: window) != nil }
        let action = try #require(node(copy, in: window))
        let originalAction = try #require(node("screenshot-library-copy", in: window))
        #expect(!frame(action).intersects(frame(originalAction)))
        try #require(board.setString("before", forType: .string))
        func notice() -> String {
            guard let value = node("screenshot-archive-copy-notice", in: window) else { return "" }
            return ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"]
                .compactMap { property(value, $0) as? String }.first { !$0.isEmpty } ?? ""
        }
        // A silent clipboard can also mean no text or a rejected copy. Wait
        // for real completion, including when a newer external copy must win.
        func finish(_ expected: String, externalCopy: Bool = false) async throws -> Duration {
            let button = try #require(node(copy, in: window))
            let start = ContinuousClock.now
            try #require(press(button))
            if externalCopy {
                board.clearContents()
                try #require(board.setString("later", forType: .string))
            }
            var message = ""
            repeat {
                try await Task.sleep(for: .milliseconds(25))
                message = notice()
            } while (message.isEmpty || message == "正在识别文字…") && ContinuousClock.now < start.advanced(by: .seconds(12))
            let elapsed = start.duration(to: .now)
            try #require(message == expected, "OCR feedback after \(elapsed)")
            #expect(elapsed < .seconds(12))
            return elapsed
        }
        try #require(press(action))
        window.contentView?.layoutSubtreeIfNeeded()
        let cancel = try #require(node(copy, in: window))
        try #require(notice() == "正在识别文字…")
        try #require(press(cancel))
        try await until("cancel text recognition", diagnostics: notice) { notice() == "已取消文字识别" }
        #expect(board.string(forType: .string) == "before")
        let elapsed = try await finish("已复制图片中的文字")
        print("SCREENSHOT_DETAIL_LOCAL_TEXT \(elapsed)")
        let text = try #require(board.string(forType: .string))
        #expect(text.contains("截图文字") && text.contains("4287") && text.contains("本机识别") && text.contains("ABC"))
        _ = try await finish("剪贴板已更新，本次未复制。", externalCopy: true)
        #expect(board.string(forType: .string) == "later")
        #expect(try Data(contentsOf: media.appendingPathComponent(name)) == original)
        #expect(navigation.selectedID == row.id)
    }

    @Test func gridAndListActOnOriginalWithoutOpeningOrSelectingIt() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let row = try await capture(1, at: .now, in: store, media: media)
        let ticket = try await store.beginTraySelection(assetID: row.id, expectedRevision: row.visibilityRevision, fromHistory: false)
        await store.endTraySelection(ticket)
        let original = try Data(contentsOf: media.appendingPathComponent(row.image.fileName))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start()
        await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        let window = NSPanel(contentRect: CGRect(x: 10_000, y: 10_000, width: 680, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        var archive = ScreenshotArchiveView(module: module, navigation: navigation)
        archive.copyPasteboard = board
        window.contentView = NSHostingView(rootView: archive.frame(width: 680, height: 450)
            .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop(); module.closeArchive() }
        func action(_ name: String) -> NSObject? {
            node("screenshot-inline-\(name)-\(row.id.uuidString)", in: window)
        }
        func diagnostics() -> String {
            "list=\(navigation.listMode), selected=\(String(describing: navigation.selectedID)), issue=\(String(describing: module.issue))"
        }
        let tile = "archive-capture-" + row.id.uuidString
        try await until("grid actions", diagnostics: diagnostics) {
            action("copy") != nil && action("export") != nil && action("restore") != nil && node(tile, in: window) != nil
        }
        let grid = frame(try #require(node(tile, in: window)))
        try #require(press(try #require(action("copy"))))
        try await until("original PNG copied", diagnostics: diagnostics) { board.data(forType: .png) == original }
        #expect(navigation.selectedID == nil && navigation.selection.ids.isEmpty)

        navigation.listMode = true
        try await until("list actions", diagnostics: diagnostics) {
            guard let cell = node(tile, in: window) else { return false }
            return frame(cell).width > grid.width && action("copy") != nil && action("export") != nil && action("restore") != nil
        }
        let stale = try #require(action("restore"))
        navigation.selecting = true
        _ = press(stale)
        try await until("batch mode hides single actions", diagnostics: diagnostics) {
            action("copy") == nil && action("restore") == nil && action("export") == nil
        }
        #expect(try await store.asset(id: row.id)?.visibility != .visible)
        navigation.finishSelection()
        try await until("restore available", diagnostics: diagnostics) { action("restore") != nil }
        try #require(press(try #require(action("restore"))))
        try await until("restored in list", diagnostics: diagnostics) {
            action("restore") == nil && action("copy") != nil
        }
        #expect(try await store.asset(id: row.id)?.visibility == .visible)
        #expect(navigation.listMode && navigation.selectedID == nil && navigation.selection.ids.isEmpty)
    }

    @Test func openDetailRetractsExpiredRestoreWithoutChangingSelectionOrHistory() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = root.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let row = try await capture(1, at: .now, in: store, media: media)
        let ticket = try await store.beginTraySelection(assetID: row.id, expectedRevision: row.visibilityRevision, fromHistory: false)
        await store.endTraySelection(ticket)
        let saved = try #require(try await store.asset(id: row.id))
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        var now = row.image.importedAt.addingTimeInterval(45)
        module.visibilityNow = { now }
        try module.start()
        await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        navigation.selectedID = row.id
        let window = NSPanel(contentRect: CGRect(x: 10_000, y: 10_000, width: 680, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentView = NSHostingView(rootView: ScreenshotArchiveView(module: module, navigation: navigation)
            .frame(width: 680, height: 450).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop(); module.closeArchive() }
        func offered() -> Bool { node("screenshot-library-restore", in: window) != nil }
        func diagnostics() -> String { "selected=\(String(describing: navigation.selectedID)), now=\(now)" }
        try await until("unexpired detail", diagnostics: diagnostics) { offered() }
        module.setScreenshotDisplaySeconds(30)
        try await until("shorter duration retires restoration", diagnostics: diagnostics) { !offered() }
        now = row.image.importedAt.addingTimeInterval(59.25)
        module.setScreenshotDisplaySeconds(60)
        try await until("longer duration permits restoration", diagnostics: diagnostics) { offered() }
        now = row.image.importedAt.addingTimeInterval(60)
        try await until("open detail reaches deadline", diagnostics: diagnostics) { !offered() }
        #expect(navigation.selectedID == row.id)
        #expect(node("screenshot-library-copy", in: window) != nil)
        #expect(try await store.asset(id: row.id)?.visibilityRevision == saved.visibilityRevision)
        #expect(try await store.asset(id: row.id)?.image == saved.image)
    }

    @Test func changingQueryRetiresOldSelectionAndOperationsBeforeNewResultsArrive() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        let trash = root.appendingPathComponent("test-trash", isDirectory: true)
        for directory in [media, trash] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let day = Date()
        let first = try await capture(1, at: day, in: store, media: media)
        let second = try await capture(2, at: day, in: store, media: media)
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        module.moveArchiveFileToTrash = { source in
            try FileManager.default.moveItem(at: source, to: trash.appendingPathComponent(source.lastPathComponent))
        }
        try module.start()
        await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 680, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentView = NSHostingView(rootView: ScreenshotArchiveView(module: module, navigation: navigation)
            .frame(width: 680, height: 450).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        window.center()
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop(); module.closeArchive() }
        func tile(_ row: AssetRecord) -> String { "archive-capture-" + row.id.uuidString }
        func present(_ id: String) -> Bool { node(id, in: window) != nil }
        let all = "screenshot-archive-select-all"
        let delete = "screenshot-archive-delete-selected"
        func diagnostics() -> String { "query=\(navigation.query), selected=\(navigation.selection.ids)" }
        try await until("initial two rows", diagnostics: diagnostics) { present(tile(first)) && present(tile(second)) }
        let before = frame(try #require(node(tile(first), in: window)))
        try #require(press(try #require(node("screenshot-archive-select", in: window))))
        try await until("select all visible", diagnostics: diagnostics) { present(all) }
        let after = frame(try #require(node(tile(first), in: window)))
        #expect(abs(before.height - after.height) <= 1 && abs(before.midY - after.midY) <= 1)
        try #require(press(try #require(node(all, in: window))))
        try await until("initial selection", diagnostics: diagnostics) { navigation.selection.ids == [first.id, second.id] && present(delete) }
        let obsoleteAll = try #require(node(all, in: window))
        let obsoleteDelete = try #require(node(delete, in: window))

        // Change query before any new database response, and try the obsolete
        // actions even if SwiftUI has not yet removed their native controls.
        let originalGeneration = navigation.queryGeneration
        navigation.query = second.id.uuidString
        #expect(navigation.queryGeneration != originalGeneration)
        #expect(navigation.selection.ids.isEmpty)
        _ = press(obsoleteAll)
        _ = press(obsoleteDelete)
        #expect(navigation.selection.ids.isEmpty)
        #expect(try await store.assets(includeUsed: true).count == 2)

        // Returning rapidly to a previous text must not revive its old
        // generation or let any earlier response publish a mismatched set.
        let secondGeneration = navigation.queryGeneration
        navigation.query = first.id.uuidString
        navigation.query = second.id.uuidString
        #expect(navigation.queryGeneration != secondGeneration)
        try await until("only the current query is actionable", diagnostics: diagnostics) {
            !present(tile(first)) && present(tile(second)) && present(all)
        }
        try #require(press(try #require(node(all, in: window))))
        try await until("only current match selected", diagnostics: diagnostics) {
            navigation.selection.ids == [second.id] && present(delete)
        }
        try #require(press(try #require(node(delete, in: window))))
        let confirm = "screenshot-delete-confirm"
        try await until("review visible matches only", diagnostics: diagnostics) { present(confirm) }
        #expect(navigation.parked == [first.id])
        #expect(navigation.selection.ids == [second.id])
        try #require(press(try #require(node(confirm, in: window))))
        try await until("selected match removed", diagnostics: diagnostics) { !present(tile(second)) && navigation.selection.ids.isEmpty }
        #expect(FileManager.default.fileExists(atPath: media.appendingPathComponent(first.image.fileName).path))
        #expect(!FileManager.default.fileExists(atPath: media.appendingPathComponent(second.image.fileName).path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == [second.image.fileName])
        #expect(try await store.asset(id: first.id) != nil)

        // The surviving image is still selected outside this filter. Finish
        // from the empty result set, without having to clear the query first.
        let done = "screenshot-archive-selection-done"
        try await until("finish remains reachable", diagnostics: diagnostics) {
            guard let action = self.node(done, in: window) else { return false }
            return self.isAXEnabled(action) != false
        }
        try #require(press(try #require(node(done, in: window))))
        try await until("hidden choices cleared", diagnostics: diagnostics) {
            !navigation.selecting && navigation.parked.isEmpty && !present(all)
        }
        #expect(navigation.query == second.id.uuidString)
        navigation.query = ""
        try await until("return to unselected grid", diagnostics: diagnostics) {
            present(tile(first)) && !present(all) && navigation.selection.ids.isEmpty
        }
        #expect(try await store.asset(id: first.id) != nil)
    }

    enum DeletionPath: CaseIterable, Sendable { case mixed, retry, retryAfterSelectAll, retryAfterReturn, detail, detailRetry, readOnly }

    @Test(arguments: DeletionPath.allCases)
    func archiveTrashReviewsOnlyTheCurrentSelection(path: DeletionPath) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        let trash = root.appendingPathComponent("test-trash", isDirectory: true)
        for directory in [media, trash] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        let owned = try await capture(1, at: day, in: store, media: media)
        let missing = try await capture(2, at: day, in: store, media: media)
        let replaced = try await capture(3, at: day, in: store, media: media)
        let last = try await capture(4, at: day, in: store, media: media)
        let rows = [owned, missing, replaced, last]
        func original(_ row: AssetRecord) -> URL { media.appendingPathComponent(row.image.fileName) }
        let replacement = Data("unrelated replacement".utf8)
        try replacement.write(to: original(replaced))
        try FileManager.default.removeItem(at: original(missing))
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        let move: @Sendable (URL) throws -> Void = { source in
            guard source.deletingLastPathComponent().path == media.path else { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: source, to: trash.appendingPathComponent(source.lastPathComponent))
        }
        let blocked = last.image.fileName
        module.moveArchiveFileToTrash = { source in
            if (path == .retry || path == .retryAfterSelectAll || path == .retryAfterReturn || path == .detailRetry) && source.lastPathComponent == blocked { throw CocoaError(.fileWriteNoPermission) }
            try move(source)
        }
        let navigation = ScreenshotArchiveNavigationState()
        if path != .readOnly { try module.start(); await module.connect() }
        let archive = path == .readOnly ? AnyView(RetainedScreenshotHistory(module: module))
            : AnyView(ScreenshotArchiveView(module: module, navigation: navigation))
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 680, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        func mountPage() {
            window.contentView = NSHostingView(rootView: archive.frame(width: 680, height: 450)
                .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        }
        mountPage()
        window.center()
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop(); module.closeArchive() }

        let batch = "screenshot-archive-delete-selected", detail = "screenshot-library-delete"
        let notice = "screenshot-archive-deletion-notice"
        func tile(_ row: AssetRecord) -> String { "archive-capture-" + row.id.uuidString }
        func present(_ id: String) -> Bool { node(id, in: window) != nil }
        func diagnostics() -> String {
            "path=\(path), rows=\(module.warehouseRows.map { ($0.id, $0.visibilityRevision) }), retry=\(present(notice)), selected=\(navigation.selection.ids), issue=\(String(describing: module.issue))"
        }
        func pressOnce(_ id: String) async throws {
            // A remounted archive deliberately exposes disabled controls
            // before its query is current. Require the actual action to become
            // available, then press that exact element once, without retries.
            var ready: NSObject?
            try await until("enabled " + id, diagnostics: diagnostics) {
                guard let action = self.node(id, in: window), self.isAXEnabled(action) != false else { return false }
                ready = action
                return true
            }
            let control = try #require(ready)
            if id == batch || id == detail {
                let role = property(control, "accessibilityRole") as? String ?? legacyProperty(control, "AXRole") as? String
                try #require(role == NSAccessibility.Role.button.rawValue)
            }
            // Only the fixture's accessibility object receives this action.
            try #require(press(control), "one press of \(id) in \(path)")
            if id == batch || id == detail {
                let confirm = "screenshot-delete-confirm"
                try await until("review before removal", diagnostics: diagnostics) { present(confirm) }
                try #require(press(try #require(node(confirm, in: window))))
            }
        }
        try await until("all four thumbnails", diagnostics: diagnostics) { rows.allSatisfy { present(tile($0)) } }
        if path == .detailRetry {
            try await pressOnce(tile(last))
            try await pressOnce(detail)
            try await until("failed detail keeps both its image and its action", diagnostics: diagnostics) {
                navigation.selectedID == last.id && present(notice) && present(detail) && !present(batch)
            }
            #expect(FileManager.default.fileExists(atPath: original(last).path))
            let rollback = try #require(try await store.asset(id: last.id))
            #expect(rollback.visibilityRevision > last.visibilityRevision)
            module.moveArchiveFileToTrash = move
            try await pressOnce(detail)
            try await until("one retry closes only the successfully removed detail", diagnostics: diagnostics) {
                navigation.selectedID == nil && !present(detail) && !present(tile(last)) && !present(notice) &&
                    [owned, missing, replaced].allSatisfy { present(tile($0)) }
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == [last.image.fileName])
            #expect(try await store.isRetiredMedia(last.id))
        } else if path == .retryAfterSelectAll || path == .retryAfterReturn {
            try await pressOnce("screenshot-archive-select")
            try await pressOnce(tile(missing))
            try await pressOnce(tile(last))
            try await until("initial two targets", diagnostics: diagnostics) {
                navigation.selection.ids == [missing.id, last.id] && present(batch)
            }
            if path == .retryAfterReturn {
                let session = try #require(module.archiveSession)
                let use = try #require(module.beginNativeDrag(last, session: session))
                defer { module.releaseDragOriginal(use) }
                try await pressOnce(batch)
                try await until("first move committed while drag still holds second", diagnostics: diagnostics) {
                    navigation.selection.ids == [last.id] && !present(tile(missing))
                }
                mountPage()
                try await until("new archive waits for the in-flight move", diagnostics: diagnostics) {
                    present("screenshot-archive-query-loading") && !present(tile(last))
                }
            } else {
                try await pressOnce(batch)
            }
            try await until("only blocked deletion remains", diagnostics: diagnostics) {
                navigation.selection.ids == [last.id] && present(notice) && !present(tile(missing))
            }
            try await pressOnce("screenshot-archive-select-all")
            try await until("select all includes unrelated originals", diagnostics: diagnostics) {
                navigation.selection.ids == [owned.id, replaced.id, last.id] && present(notice)
            }
            if path == .retryAfterReturn {
                // Keep the main window's navigation and recreate the archive page.
                window.contentView = NSView()
                await Task.yield()
                mountPage()
                try await until("restored multi-selection", diagnostics: diagnostics) {
                    present(tile(last)) && present(tile(owned)) && present(batch)
                }
                #expect(present(notice))
                #expect(navigation.selection.ids == [owned.id, replaced.id, last.id])
            }
            module.moveArchiveFileToTrash = move
            try await pressOnce(batch)
            try await until("retry does not consume new selections", diagnostics: diagnostics) {
                navigation.selection.ids == [owned.id, replaced.id] && !present(notice) &&
                    !present(tile(last)) && present(tile(owned)) && present(tile(replaced))
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path) == [last.image.fileName])
            #expect(FileManager.default.fileExists(atPath: original(owned).path))
            #expect(try await Set(store.assets(includeUsed: true).map(\.id)) == [owned.id, replaced.id])
        } else if path == .readOnly || path == .detail {
            try await pressOnce(tile(path == .readOnly ? owned : missing))
            try await until("opened detail", diagnostics: diagnostics) { present("screenshot-library-copy") }
            #expect(!present(batch))
            if path == .readOnly {
                #expect(!present(detail))
                try await pressOnce("screenshot-archive-select")
                try await pressOnce("screenshot-archive-select-all")
                #expect(!present(batch) && !present(detail))
                #expect(!module.active && !module.connected)
                #expect(try await store.assets(includeUsed: true).count == rows.count)
            } else {
                try await pressOnce(detail)
                try await until("only missing image removed and detail closed", diagnostics: diagnostics) {
                    navigation.selectedID == nil && !present(detail) && !present(tile(missing)) &&
                        [owned, replaced, last].allSatisfy { present(tile($0)) }
                }
                #expect(try await store.isRetiredMedia(missing.id))
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty)
        } else {
            if path == .mixed {
                try await pressOnce(tile(owned))
                try await until("only the detail trash is visible", diagnostics: diagnostics) {
                    present(detail) && !present(batch)
                }
            }
            try await pressOnce("screenshot-archive-select")
            if path == .mixed {
                try await until("entering selection retains the current image", diagnostics: diagnostics) {
                    navigation.selectedID == nil && navigation.selection.ids == [owned.id] &&
                        present(batch) && !present(detail)
                }
            }
            try await pressOnce("screenshot-archive-select-all")
            try #require(navigation.selection.ids == Set(rows.map(\.id)))
            try await pressOnce(batch)
            if path == .retry {
                try await until("only failed row remains selected", diagnostics: diagnostics) {
                    navigation.selection.ids == [last.id] && present(notice) && present(tile(last)) &&
                        [owned, missing, replaced].allSatisfy { !present(tile($0)) }
                }
                let message = try #require(node(notice, in: window))
                let text = [property(message, "accessibilityLabel"), property(message, "accessibilityValue"),
                            legacyProperty(message, "AXValue")].compactMap { $0 as? String }.joined()
                #expect(text.contains("未能删除") && text.contains("重试") && !text.contains("移除失效记录"))
                #expect(FileManager.default.fileExists(atPath: original(last).path))
                module.moveArchiveFileToTrash = move
                try await pressOnce(batch)
            }
            try await until("successful selection gone", diagnostics: diagnostics) {
                !navigation.selecting && navigation.selection.ids.isEmpty && !present(batch) &&
                    present("screenshot-archive-select") && rows.allSatisfy { !present(tile($0)) }
            }
            #expect(try await store.assets(includeUsed: true).isEmpty)
            let moved = try FileManager.default.contentsOfDirectory(atPath: trash.path)
            #expect(Set(moved) == [owned.image.fileName, last.image.fileName])
        }
        #expect(!present(notice))
        #expect(try Data(contentsOf: original(replaced)) == replacement)
        module.stop()
        await module.finishStopping()
    }

    @Test func emptyAndNewestViewsFollowCapturesWithoutMovingAnActiveArchive() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        func capture(_ index: Int) async throws -> AssetRecord {
            try await self.capture(index, at: now, in: store)
        }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 680, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        let hosting = NSHostingView(rootView: ScreenshotArchiveView(module: module, navigation: navigation)
            .frame(width: 680, height: 450).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: 680, height: 450)
        window.contentView = hosting
        window.center()
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop() }
        let pending = "screenshot-archive-new-captures"
        func tile(_ row: AssetRecord) -> NSObject? { node("archive-capture-" + row.id.uuidString, in: window) }
        func diagnostics() -> String {
            let clip = nativeViews(hosting).compactMap { $0 as? NSScrollView }.first?.contentView.bounds
            return "ceiling=\(String(describing: navigation.throughSequence)), newest=\(navigation.atNewest), selection=\(navigation.selection.ids), "
                + "clip=\(String(describing: clip)), anchor=\(String(describing: navigation.scrollID)), session=\(String(describing: module.archiveSession))"
        }
        try await until("opened the empty archive", diagnostics: diagnostics) {
            navigation.throughSequence != nil && node("screenshot-archive-select", in: window) != nil
        }
        let first = try await capture(1)
        await module.refresh()
        try await until("first capture visible without a click", diagnostics: diagnostics) { tile(first) != nil }
        let second = try await capture(2)
        let third = try await capture(3)
        await module.refresh()
        try await until("all three visible without a click", diagnostics: diagnostics) {
            tile(third) != nil && tile(second) != nil && tile(first) != nil
        }
        #expect(node(pending, in: window) == nil)

        // Drive the protection state independently from any particular
        // external drag destination. Only the archive's response is tested.
        navigation.dragging = true
        let fourth = try await capture(4)
        await module.refresh()
        try await until("drag pins the visible set", diagnostics: diagnostics) { node(pending, in: window) != nil }
        #expect(tile(fourth) == nil)
        navigation.selection.ids = [second.id, third.id]
        navigation.dragging = false
        let fifth = try await capture(5)
        await module.refresh()
        #expect(press(try #require(node(pending, in: window))))
        try await until("explicit reveal keeps selection", diagnostics: diagnostics) { tile(fifth) != nil }
        #expect(navigation.selection.ids == [second.id, third.id])

        navigation.selection = .init()
        for index in 6...24 { _ = try await capture(index) }
        let newest = try await capture(25)
        await module.refresh()
        try await until("newest visible when previous row would leave the viewport", diagnostics: diagnostics) {
            tile(newest) != nil && navigation.atNewest
        }
        let scroll = try #require(nativeViews(hosting).compactMap { $0 as? NSScrollView }.first)
        #expect(scroll.contentView.bounds.minY <= 1, "\(diagnostics())")
        try await scrollVertically(scroll, in: window, pixels: -120)
        try await until("reading below newest", diagnostics: diagnostics) {
            !navigation.atNewest && scroll.contentView.bounds.minY > 100
        }
        let offset = scroll.contentView.bounds.minY
        let before = diagnostics()
        let historyCeiling = navigation.throughSequence
        let arrival = try await capture(26)
        await module.refresh()
        try await until("history offers explicit reveal", diagnostics: diagnostics) { node(pending, in: window) != nil }
        #expect(abs(scroll.contentView.bounds.minY - offset) < 1, "before: \(before), after: \(diagnostics())")
        #expect(navigation.throughSequence == historyCeiling && !navigation.atNewest)
        #expect(tile(arrival) == nil)
        // A second revision must not reapply an old automatic reveal or turn
        // this partially visible row into a top-aligned scroll destination.
        await module.refresh()
        try await Task.sleep(for: .milliseconds(120))
        hosting.layoutSubtreeIfNeeded()
        #expect(abs(scroll.contentView.bounds.minY - offset) < 1, "before: \(before), repeated: \(diagnostics())")
        #expect(navigation.throughSequence == historyCeiling && !navigation.atNewest)
        #expect(press(try #require(node(pending, in: window))))
        try await until("reveal returns to first row", diagnostics: diagnostics) {
            navigation.atNewest && scroll.contentView.bounds.minY <= 1 && tile(arrival) != nil
        }

        navigation.selecting = true
        navigation.selection.ids = [arrival.id]
        let priorQuery = navigation.queryGeneration
        navigation.query = "arrival-27.png"
        #expect(navigation.queryGeneration != priorQuery && navigation.selection.ids.isEmpty)
        #expect(navigation.throughSequence == nil && navigation.scrollID == nil)
        navigation.query = ""
        #expect(navigation.queryGeneration != priorQuery)
        navigation.query = "arrival-27.png"
        let sameQuery = navigation.queryGeneration
        navigation.query = "arrival-27.png"
        #expect(navigation.queryGeneration == sameQuery)
        navigation.query = "arrival-28.png"
        try await until("search detaches the previous grid and disables destructive actions", diagnostics: {
            let delete = node("screenshot-archive-delete-selected", in: window)
            return diagnostics() + ", oldTile=\(tile(arrival) != nil), deleteEnabled=\(String(describing: delete.flatMap(isAXEnabled)))"
        }) {
            guard tile(arrival) == nil else { return false }
            // Batch mode now survives empty results. Its trash control can
            // remain visible, but it must not act on the retired snapshot.
            guard let delete = node("screenshot-archive-delete-selected", in: window) else { return true }
            return isAXEnabled(delete) == false
        }
        if let all = node("screenshot-archive-select-all", in: window) { _ = press(all) }
        #expect(navigation.selection.ids.isEmpty)
        navigation.selecting = false
        try await until("no matches in the current snapshot", diagnostics: diagnostics) {
            navigation.throughSequence != nil && tile(arrival) == nil
        }
        let other = try await capture(27)
        let match = try await capture(28)
        await module.refresh()
        try await until("new match enters an empty search result", diagnostics: diagnostics) { tile(match) != nil }
        #expect(navigation.query == "arrival-28.png" && tile(other) == nil)
    }

    @Test func returningDetailProtectionIsScopedToActualHistoryIntent() {
        let navigation = ScreenshotArchiveNavigationState()
        let id = UUID(), other = UUID()
        func returned(_ pending: Bool = true) {
            navigation.archiveTopChanged(true)
            navigation.selectedID = id
            navigation.selection.ids = [id]
            navigation.returnFromDetail(id, arrivalsMayBePending: pending)
        }
        returned()
        #expect(navigation.selectedID == nil && navigation.selection.ids.isEmpty)
        #expect(navigation.returnedDetailAnchor == id && navigation.scrollID == id && !navigation.followsArrivals)
        // A resize/reflow may report top without a real user scroll.
        navigation.archiveTopChanged(true)
        #expect(navigation.returnedDetailAnchor == id && !navigation.followsArrivals)
        // A gesture starting at top must not trigger a newest jump before
        // the user actually scrolls down.
        navigation.archiveScrollInteracting()
        #expect(navigation.returnedDetailAnchor == id)
        navigation.archiveTopChanged(false)
        #expect(navigation.returnedDetailAnchor == nil && !navigation.followsArrivals)
        navigation.archiveTopChanged(true)
        #expect(navigation.followsArrivals)

        returned()
        navigation.archiveTopChanged(false)
        #expect(navigation.returnedDetailAnchor == id)
        navigation.archiveScrollInteracting()
        navigation.archiveTopChanged(true)
        #expect(navigation.followsArrivals)
        returned()
        navigation.query = "different"
        #expect(navigation.returnedDetailAnchor == nil)
        returned()
        navigation.forget(id)
        #expect(navigation.returnedDetailAnchor == nil && navigation.followsArrivals)
        returned()
        navigation.selectedID = other
        #expect(navigation.returnedDetailAnchor == nil && !navigation.followsArrivals)
        returned(false)
        #expect(navigation.returnedDetailAnchor == nil && navigation.followsArrivals)
    }

    @Test(arguments: [CGFloat(680), CGFloat(920)])
    func returningFromNewestDetailDuringBurstKeepsTheSameImageUntilReveal(width: CGFloat) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-archive-return-burst-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        func capture(_ index: Int) async throws -> AssetRecord { try await self.capture(index, at: now, in: store) }
        _ = try await capture(1)
        let viewed = try await capture(2)
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: width, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false
        let hosting = NSHostingView(rootView: ScreenshotArchiveView(module: module, navigation: navigation)
            .frame(width: width, height: 450).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        hosting.sizingOptions = []; hosting.frame = CGRect(x: 0, y: 0, width: width, height: 450)
        window.contentView = hosting; window.center(); window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop() }
        let pending = "screenshot-archive-new-captures"
        func tile(_ row: AssetRecord) -> NSObject? { node("archive-capture-" + row.id.uuidString, in: window) }
        func visible(_ row: AssetRecord) -> Bool {
            hosting.layoutSubtreeIfNeeded()
            guard let item = tile(row), let scroll = nativeViews(hosting).compactMap({ $0 as? NSScrollView }).first else { return false }
            let clip = window.convertToScreen(scroll.contentView.convert(scroll.contentView.bounds, to: nil))
            let rect = frame(item)
            return rect.width > 0 && rect.height > 0 && clip.insetBy(dx: -1, dy: -1).contains(rect)
        }
        func diagnostics() -> String {
            let clip = nativeViews(hosting).compactMap { $0 as? NSScrollView }.first?.contentView.bounds
            return "ceiling=\(String(describing: navigation.throughSequence)), newest=\(navigation.atNewest), "
                + "pin=\(String(describing: navigation.returnedDetailAnchor)), "
                + "selected=\(String(describing: navigation.selectedID)), clip=\(String(describing: clip))"
        }
        try await until("initial newest screenshot visible", diagnostics: diagnostics) {
            navigation.atNewest && visible(viewed)
        }
        let ceiling = try #require(navigation.throughSequence)
        #expect(press(try #require(tile(viewed))))
        try await until("newest detail is shown", diagnostics: diagnostics) {
            navigation.selectedID == viewed.id && node("screenshot-library-back", in: window) != nil
        }
        // Enough actual stored arrivals to push the previous first row well
        // outside either the compact or wider grid's initial viewport.
        for index in 3...31 { _ = try await capture(index) }
        let latest = try await capture(32)
        await module.refresh()
        try await until("burst is pending while reading the same detail", diagnostics: diagnostics) {
            navigation.selectedID == viewed.id && node(pending, in: window) != nil
        }
        #expect(navigation.throughSequence == ceiling)
        #expect(press(try #require(node("screenshot-library-back", in: window))))
        try await until("return reveals that exact former first image", diagnostics: diagnostics) {
            navigation.selectedID == nil && navigation.returnedDetailAnchor == viewed.id && visible(viewed)
        }
        await module.refresh()
        try await Task.sleep(for: .milliseconds(160))
        #expect(navigation.throughSequence == ceiling && !navigation.followsArrivals)
        #expect(visible(viewed) && tile(latest) == nil)
        #expect(press(try #require(node(pending, in: window))))
        try await until("explicitly viewing new captures restores live newest", diagnostics: diagnostics) {
            navigation.returnedDetailAnchor == nil && navigation.atNewest && visible(latest)
        }
        let further = try await capture(33)
        await module.refresh()
        try await until("ordinary newest follows again without a click", diagnostics: diagnostics) { visible(further) }

        // The same returned-detail policy also releases on real user scroll
        // away from and back to the top. Exercise native wheel delivery once;
        // the other width already verifies explicit reveal and automatic follow.
        if width >= 900 {
            #expect(press(try #require(tile(further))))
            try await until("another newest detail is visible", diagnostics: diagnostics) {
                navigation.selectedID == further.id && node("screenshot-library-back", in: window) != nil
            }
            for index in 34...52 { _ = try await capture(index) }
            let later = try await capture(53)
            await module.refresh()
            try await until("another burst remains pending", diagnostics: diagnostics) { node(pending, in: window) != nil }
            #expect(press(try #require(node("screenshot-library-back", in: window))))
            try await until("second detail return keeps the prior image", diagnostics: diagnostics) {
                navigation.returnedDetailAnchor == further.id && visible(further)
            }
            let scroll = try #require(nativeViews(hosting).compactMap { $0 as? NSScrollView }.first)
            try await scrollVertically(scroll, in: window, pixels: -120)
            try await until("real downward scroll retires return-only protection", diagnostics: diagnostics) {
                !navigation.atNewest && navigation.returnedDetailAnchor == nil
            }
            try await scrollVertically(scroll, in: window, pixels: 600)
            try await until("real return to top follows pending arrivals", diagnostics: diagnostics) {
                navigation.atNewest && navigation.followsArrivals && visible(later)
            }
        }
        module.stop(); await module.finishStopping()
    }

    @Test(arguments: [CGFloat(680), CGFloat(920)])
    func selectedImageStaysVisibleThroughDetailReflowAndSettingsReturn(width: CGFloat) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-archive-scroll-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var records: [AssetRecord] = []
        let now = Date()
        for index in 0..<5 {
            records.append(try await store.importAsset(.init(sourceKey: "scroll-\(index)", fileName: "scroll-\(index).png",
                sha256: String(repeating: "a", count: 64), byteCount: 3, pixelWidth: 40, pixelHeight: 20,
                mediaType: "image/png", capturedAt: now.addingTimeInterval(Double(index)), origin: .synthetic)))
        }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let navigation = ScreenshotArchiveNavigationState()
        let target = try #require(records.first).id // Fifth item in newest-first order.
        let identifier = "archive-capture-" + target.uuidString
        // The native accessibility press must resolve in a visible window,
        // not in a synthetic panel beyond the actual WindowServer desktop.
        let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: width, height: 450),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        func archiveContent() -> AnyView {
            AnyView(ScreenshotArchiveView(module: module, navigation: navigation)
                .frame(width: width, height: 450)
                .environment(\.accessibilityEnabled, true)
                .transaction { $0.disablesAnimations = true })
        }
        let hosting = NSHostingView(rootView: archiveContent())
        hosting.sizingOptions = []
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: 450)
        window.contentView = hosting
        window.center()
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close(); module.stop() }
        let screen = try #require(window.screen)
        try #require(screen.visibleFrame.contains(window.frame) && window.isVisible)

        func visible() -> Bool {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            let scrolls = nativeViews(hosting).compactMap { $0 as? NSScrollView }
            guard let tile = node(identifier, in: window), scrolls.count == 1, let scroll = scrolls.first else { return false }
            // SwiftUI does not publish the outer scroll identifier on every
            // macOS build. The native clip is the actual visible boundary.
            let tileFrame = frame(tile)
            let gridFrame = window.convertToScreen(scroll.contentView.convert(scroll.contentView.bounds, to: nil))
            return tileFrame.width > 100 && tileFrame.height > 100
                && gridFrame.insetBy(dx: -1, dy: -1).contains(tileFrame)
        }
        func diagnostics() -> String {
            let tile = node(identifier, in: window), grid = node("screenshot-archive-grid", in: window)
            let scrolls = nativeViews(hosting).compactMap { $0 as? NSScrollView }.map {
                "scroll=\($0.frame), clip=\($0.contentView.bounds), document=\(String(describing: $0.documentView?.frame))"
            }
            var imagePath = "not exported"
            if let directory = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"],
               let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                let destination = URL(fileURLWithPath: directory).appendingPathComponent("screenshot-archive-scroll-failure.png")
                if let bytes = bitmap.representation(using: .png, properties: [:]) {
                    try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    do { try bytes.write(to: destination); imagePath = destination.path } catch { imagePath = String(describing: error) }
                }
            }
            return "window=\(window.frame), hosting=\(hosting.frame), tileExists=\(tile != nil), tile=\(String(describing: tile.map(frame))), "
                + "gridExists=\(grid != nil), grid=\(String(describing: grid.map(frame))), scrolls=\(scrolls), "
                + "selectedID=\(String(describing: navigation.selectedID)), selection=\(navigation.selection.ids), selecting=\(navigation.selecting), modifierFlags=\(NSEvent.modifierFlags.rawValue), session=\(String(describing: module.archiveSession)), issue=\(String(describing: module.issue)), image=\(imagePath)"
        }
        try await until("initial fifth screenshot is visible", diagnostics: diagnostics, condition: visible)
        // At three columns the thumbnails can be virtually the same width
        // as the single detail column. Measure the real AppKit viewport.
        func gridWidth() -> CGFloat {
            nativeViews(hosting).compactMap { $0 as? NSScrollView }.first?.contentView.bounds.width ?? 0
        }
        let initialWidth = gridWidth()
        #expect(initialWidth > 600)
        #expect(press(try #require(node(identifier, in: window))))
        #expect(navigation.selectedID == target && navigation.selection.ids == [target])
        func detailVisible() -> Bool {
            guard navigation.selectedID == target, node("screenshot-library-back", in: window) != nil else { return false }
            if width < 900 { return node(identifier, in: window) == nil && abs(gridWidth() - initialWidth) < 2 }
            guard let tile = node(identifier, in: window) else { return false }
            return gridWidth() < initialWidth * 0.5 && frame(tile).width >= gridWidth() - 12 && visible()
        }
        try await until("detail retains the grid at its intended size", diagnostics: diagnostics, condition: detailVisible)
        #expect(node("screenshot-library-export", in: window) != nil)
        #expect(press(try #require(node("screenshot-library-previous", in: window))))
        try await until("step to the preceding image", diagnostics: diagnostics) {
            navigation.selectedID == records[1].id && navigation.selection.ids == [records[1].id]
        }
        #expect(press(try #require(node("screenshot-library-next", in: window))))
        try await until("next returns to the same image", diagnostics: diagnostics, condition: detailVisible)
        #expect(press(try #require(node("screenshot-library-back", in: window))))
        try await until("return to the wider grid keeps the former detail visible", diagnostics: diagnostics) {
            navigation.selectedID == nil && navigation.selection.ids.isEmpty && abs(gridWidth() - initialWidth) < 2 && visible()
        }
        #expect(press(try #require(node(identifier, in: window))))
        try await until("reopened detail is visible", diagnostics: diagnostics) {
            detailVisible()
        }
        hosting.rootView = AnyView(Color.clear)
        try await until("archive has left the main window", diagnostics: diagnostics) { node(identifier, in: window) == nil }
        hosting.rootView = archiveContent()
        try await until("Settings return restores the selected image", diagnostics: diagnostics, condition: detailVisible)
        if width < 900 {
            #expect(press(try #require(node("screenshot-library-back", in: window))))
            try await until("the original grid returns", diagnostics: diagnostics, condition: visible)
            module.stop(); await module.finishStopping()
            return
        }

        // A user can scroll away from the image while its detail remains open.
        // An ordinary archive refresh must not pull that browsing position back.
        let scroll = try #require(nativeViews(hosting).compactMap { $0 as? NSScrollView }.first)
        let beforeScroll = scroll.contentView.bounds.minY
        try await scrollVertically(scroll, in: window, pixels: 80)
        try await until("native user scrolling publishes the new position", diagnostics: diagnostics) {
            scroll.contentView.bounds.minY < beforeScroll - 30 && navigation.scrollID != nil && navigation.scrollID != target
        }
        // Do not measure a rubber-band/settling animation as a refresh jump.
        // Require the real user position to stabilize before triggering refresh.
        var settled = scroll.contentView.bounds.minY
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(40))
            let current = scroll.contentView.bounds.minY
            if current >= 0 && abs(current - settled) < 0.1 { break }
            settled = current
        }
        try #require(scroll.contentView.bounds.minY >= 0)
        let position = scroll.contentView.bounds.origin
        let originalClipSize = scroll.contentView.bounds.size
        let anchor = navigation.scrollID
        await module.refresh()
        try await Task.sleep(for: .milliseconds(120))
        hosting.layoutSubtreeIfNeeded()
        #expect(abs(scroll.contentView.bounds.minY - position.y) < 1,
            "before refresh: \(position.y), after: \(scroll.contentView.bounds.minY), anchor: \(String(describing: anchor)), current: \(String(describing: navigation.scrollID))")
        #expect(navigation.scrollID == anchor)
        #expect(navigation.selectedID == target)

        _ = try await store.importAsset(.init(sourceKey: "arriving", fileName: "arriving.png",
            sha256: String(repeating: "b", count: 64), byteCount: 3, pixelWidth: 40, pixelHeight: 20,
            mediaType: "image/png", capturedAt: now.addingTimeInterval(30), origin: .synthetic))
        await module.refresh()
        try await until("arrival does not displace open detail", diagnostics: diagnostics) {
            node("screenshot-archive-new-captures", in: window) != nil && node("screenshot-library-back", in: window) != nil
        }
        #expect(navigation.selectedID == target && navigation.selection.ids == [target])
        #expect(abs(scroll.contentView.bounds.minY - position.y) < 1,
            "before arrival: \(position), clip size: \(originalClipSize), after: \(scroll.contentView.bounds)")
        #expect(navigation.scrollID == anchor)
        module.stop(); await module.finishStopping()
    }

    /// Drive the same AppKit scroll responder used by a user. Directly
    /// assigning NSClipView.bounds can leave SwiftUI's scrollID stale.
    private func scrollVertically(_ scroll: NSScrollView, in window: NSWindow, pixels: Int32) async throws {
        let content = try #require(window.contentView)
        for index in 0...2 {
            content.layoutSubtreeIfNeeded()
            let clip = scroll.contentView
            let point = clip.convert(CGPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil)
            let hit = try #require(content.hitTest(content.superview?.convert(point, from: nil) ?? point))
            var ancestor: NSView? = hit
            while let view = ancestor, view !== scroll { ancestor = view.superview }
            try #require(ancestor === scroll && hit.window === window)
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: index < 2 ? pixels : 0, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: index == 0 ? 1 : index < 2 ? 2 : 4)
            let screen = window.convertPoint(toScreen: point)
            cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
            let event = try #require(NSEvent(cgEvent: cg))
            let phase: NSEvent.Phase = index == 0 ? .began : index < 2 ? .changed : .ended
            #expect(event.type == .scrollWheel && event.hasPreciseScrollingDeltas && event.phase.contains(phase))
            hit.scrollWheel(with: event)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func until(_ description: String, diagnostics: () -> String, condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        let succeeded = condition()
        if !succeeded { try #require(succeeded, "\(description): \(diagnostics())") }
    }

    private func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }

    func node(_ identifier: String, in window: NSWindow) -> NSObject? {
        window.contentView?.layoutSubtreeIfNeeded()
        window.contentView?.displayIfNeeded()
        var pending: [AnyObject] = [window]
        if let content = window.contentView {
            pending.append(contentsOf: nativeViews(content))
            // SwiftUI rendered all five cards in the failing fixture, but its
            // lazy grid omitted them from AXChildren. Discover its actual
            // semantic nodes through the same public hit-test path used by
            // the other native rendering tests. This sends no mouse input.
            for view in nativeViews(content) where view === content || view.accessibilityRole() == .group {
                let visible = view.visibleRect.intersection(view.bounds)
                for y in stride(from: visible.minY + 12, to: visible.maxY, by: 24) {
                    for x in stride(from: visible.minX + 12, to: visible.maxX, by: 24) {
                        let point = window.convertPoint(toScreen: view.convert(CGPoint(x: x, y: y), to: nil))
                        if let hit = view.accessibilityHitTest(point) { pending.append(hit as AnyObject) }
                    }
                }
            }
        }
        let namedButton = [
            "screenshot-archive-select-all": ["全选已载入"],
            "screenshot-archive-selection-done": ["取消选择", "完成"],
            "screenshot-archive-delete-selected": ["删除所选截图", "正在删除"]
        ][identifier] ?? []
        var matchingButtons: [String: NSObject] = [:]
        var visited = Set<ObjectIdentifier>()
        while let object = pending.popLast(), visited.count < 1000 {
            guard !(object is NSApplication), visited.insert(ObjectIdentifier(object)).inserted,
                  let value = object as? NSObject else { continue }
            if let other = value as? NSWindow, other !== window { continue }
            if (property(value, "accessibilityIdentifier") as? String
                ?? legacyProperty(value, "AXIdentifier") as? String) == identifier { return value }
            if !namedButton.isEmpty,
               (property(value, "accessibilityRole") as? String ?? legacyProperty(value, "AXRole") as? String) == "AXButton" {
                let names = [property(value, "accessibilityLabel"), property(value, "accessibilityTitle"),
                             property(value, "accessibilityValue")].compactMap { $0 as? String }
                let bounds = frame(value)
                if names.contains(where: namedButton.contains), !bounds.isEmpty, window.frame.contains(bounds) {
                    matchingButtons[NSStringFromRect(bounds)] = value
                }
            }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                ("accessibilityVisibleChildren", "AXVisibleChildren"),
                ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                if let children = property(value, name) as? [AnyObject]
                    ?? legacyProperty(value, attribute) as? [AnyObject] { pending.append(contentsOf: children) }
            }
        }
        return matchingButtons.count == 1 ? matchingButtons.values.first : nil
    }

    private func property(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }

    private func legacyProperty(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        return object.responds(to: selector) ? object.perform(selector, with: name)?.takeUnretainedValue() : nil
    }

    func frame(_ object: NSObject) -> CGRect {
        if let accessible = object as? any NSAccessibilityProtocol { return accessible.accessibilityFrame() }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .zero }
        typealias Frame = @convention(c) (AnyObject, Selector) -> CGRect
        return unsafeBitCast(object.method(for: selector), to: Frame.self)(object, selector)
    }

    private func isAXEnabled(_ object: NSObject) -> Bool? {
        if let enabled = legacyProperty(object, "AXEnabled") as? NSNumber { return enabled.boolValue }
        let selector = NSSelectorFromString("isAccessibilityEnabled")
        guard object.responds(to: selector) else { return nil }
        typealias Enabled = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Enabled.self)(object, selector)
    }

    private func press(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}
