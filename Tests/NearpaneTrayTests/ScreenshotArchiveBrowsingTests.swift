import AppKit
import CryptoKit
import SwiftUI
import NearpaneCore
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor
func restorationFixture(root: URL, key: String, imported: Date) throws -> ImportedAsset {
    let media = root.appendingPathComponent("media", isDirectory: true)
    try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
    let context = try #require(CGContext(data: nil, width: 40, height: 17, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let bitmap = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
    let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
    let fileName = key + ".png"
    try bytes.write(to: media.appendingPathComponent(fileName))
    return ImportedAsset(sourceKey: key, fileName: fileName,
        sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
        byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 17, mediaType: "image/png",
        firstSeenAt: imported, importedAt: imported, origin: .synthetic)
}

@MainActor struct ScreenshotArchiveBrowsingTests {
    @Test func searchAndDetailCannotBroadenABatchRetry() {
        let page = ScreenshotArchiveNavigationState()
        let a = UUID(), b = UUID(), c = UUID()
        page.selecting = true
        page.selection.ids = [a, b]
        page.forget(a)
        page.recordFailedDeletion([b])
        page.selection.ids.insert(c)
        #expect(page.batchDeletionIDs == [b])
        page.query = "C"
        page.reconcile([c], hasOlder: false)
        #expect(page.batchDeletionIDs.isEmpty)
        page.selectedID = c
        page.selectedID = nil
        page.query = ""
        page.reconcile([b, c], hasOlder: false)
        #expect(page.selection.ids == [b, c] && page.batchDeletionIDs == [b])
        page.finishSelection()
        page.selection.ids = [c]
        #expect(page.batchDeletionIDs == [c])
    }

    @Test func successfulPageRetryClearsOnlyItsOwnFailure() {
        var feedback: ArchiveBrowserFeedback? = .pageFailure
        feedback = .pageFailure
        #expect(feedback?.afterPageSuccess == nil)
        for text in ["已导出图片", "已复制原图", "原图暂时不可用"] {
            feedback = .action(text)
            #expect(feedback?.afterPageSuccess?.message == text)
        }
    }


    @Test func archiveCompositionPreservesSelectionAndAnchorUntilCommit() async throws {
        _ = NSApplication.shared
        @Bindable var nav = ScreenshotArchiveNavigationState()
        let id = UUID()
        nav.selecting = true
        nav.selection.ids = [id]
        nav.scrollID = id
        let original = nav.queryGeneration
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000)
            : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: .init(width: 250, height: 45)),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let host = NSHostingView(rootView: LibrarySearchField(text: $nav.query, prompt: "搜索截图",
                                                             identifier: "screenshot-archive-search"))
        panel.contentView = host
        panel.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField { return field }
            for child in view.subviews { if let field = find(child) { return field } }
            return nil
        }
        let field = try #require(find(host))
        #expect(field.accessibilityIdentifier() == "screenshot-archive-search" && field.accessibilityLabel() == "搜索截图")
        try #require(panel.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setMarkedText("tu", selectedRange: .init(location: 2, length: 0), replacementRange: .init(location: 0, length: 0))
        try #require(editor.hasMarkedText())
        field.delegate?.controlTextDidChange?(.init(name: NSControl.textDidChangeNotification, object: field))
        #expect(nav.queryGeneration == original && nav.query.isEmpty)
        #expect(nav.selectedID == nil && nav.scrollID == id && nav.selection.ids == [id])
        editor.insertText("图", replacementRange: editor.markedRange())
        #expect(nav.query == "图" && nav.queryGeneration != original)
        #expect(nav.selection.ids.isEmpty && nav.parked == [id])
        func refresh() {
            host.rootView = LibrarySearchField(text: $nav.query, prompt: "搜索截图",
                                               identifier: "screenshot-archive-search")
            host.layoutSubtreeIfNeeded()
        }
        refresh()
        editor.setMarkedText("pian", selectedRange: .init(location: 4, length: 0),
                             replacementRange: .init(location: 1, length: 0))
        refresh()
        try #require(editor.hasMarkedText() && nav.query == "图")
        // The clear button, or “查看全部”, changes the model while a
        // candidate is still in the field editor. It must cancel that candidate.
        nav.query = ""
        refresh()
        nav.reconcile([id], hasOlder: false)
        #expect(nav.scrollID == id && nav.selection.ids == [id] && !panel.isKeyWindow)
        #expect(!editor.hasMarkedText() && editor.string.isEmpty && field.stringValue.isEmpty)
        #expect(field.currentEditor() === editor && editor.selectedRange().location == 0)
        editor.insertText("新", replacementRange: editor.selectedRange())
        #expect(nav.query == "新" && editor.string == "新")

        // Some input methods finalize the marked span in place without a
        // replacement insert. Leaving the search field accepts that value.
        editor.setMarkedText("图", selectedRange: .init(location: 1, length: 0),
                             replacementRange: .init(location: 1, length: 0))
        try #require(editor.hasMarkedText() && nav.query == "新")
        editor.unmarkText()
        try #require(!editor.hasMarkedText() && editor.string == "新图")
        try #require(panel.makeFirstResponder(nil))
        try #require(field.stringValue == "新图")
        #expect(nav.query == "新图")
        refresh()
        #expect(field.stringValue == "新图" && nav.query == "新图")

        // The model can be cleared before SwiftUI updates the field editor.
        // Ending the old composition in that interval must not reopen search.
        try #require(panel.makeFirstResponder(field))
        let last = try #require(field.currentEditor() as? NSTextView)
        last.setMarkedText("pian", selectedRange: .init(location: 4, length: 0),
                           replacementRange: .init(location: 2, length: 0))
        try #require(last.hasMarkedText() && nav.query == "新图")
        nav.query = ""
        let cleared = nav.queryGeneration
        last.unmarkText()
        try #require(panel.makeFirstResponder(nil))
        refresh()
        #expect(nav.query.isEmpty && field.stringValue.isEmpty)
        #expect(nav.queryGeneration == cleared)
    }

    @Test func finishingSelectionAlsoClearsHiddenMatchesWithoutLeavingSearch() {
        let nav = ScreenshotArchiveNavigationState()
        let a = UUID(), b = UUID()
        nav.selecting = true
        nav.selection.ids = [a, b]
        nav.selection.anchor = a
        nav.query = "桌面"
        nav.reconcile([b], hasOlder: true)
        #expect(nav.parked == [a] && nav.selection.ids == [b])
        nav.finishSelection()
        #expect(!nav.selecting && nav.selection.anchor == nil && nav.query == "桌面")
        nav.query = ""
        nav.reconcile([a, b], hasOlder: false)
        #expect(nav.selection.ids.isEmpty && nav.parked.isEmpty && nav.followsArrivals)
    }

    @Test func previewFitsInsideEachWorkAreaAndNeverBlocksTheBoard() throws {
        let work = CGRect(x: -1400, y: 50, width: 1300, height: 820)
        for source in [CGRect(x: -1400, y: 50, width: 240, height: 820),
                       CGRect(x: -340, y: 50, width: 240, height: 820),
                       CGRect(x: -1400, y: 50, width: 1300, height: 240),
                       CGRect(x: -1400, y: 630, width: 1300, height: 240)] {
            let rect = try #require(TrayPreviewGeometry.frame(source: source, anchor: source,
                work: work, pixels: CGSize(width: 300, height: 200)))
            #expect(work.contains(rect) && !rect.intersects(source))
            #expect(abs(rect.width / rect.height - 1.5) < 0.001)
        }
    }

    @Test func filteredSelectionAndAnchorSurviveRoundTripWithoutExpandingDeleteScope() {
        let nav = ScreenshotArchiveNavigationState()
        let a = UUID(), b = UUID(), c = UUID()
        nav.selecting = true
        nav.selection.ids = [a, b]
        nav.scrollID = b
        nav.throughSequence = 900
        nav.atNewest = false
        nav.loadedCount = 600
        nav.query = "昨天"
        #expect(nav.selection.ids.isEmpty)
        nav.reconcile([b, c], hasOlder: false)
        #expect(nav.selection.ids == [b] && nav.parked == [a])
        nav.selection.ids = [c]
        nav.query = ""
        nav.reconcile([a, b, c], hasOlder: false)
        #expect(nav.selection.ids == [a, c] && nav.parked.isEmpty)
        #expect(nav.scrollID == b && !nav.atNewest && nav.loadedCount == 600)
        #expect(nav.throughSequence == 900 && nav.query.isEmpty)
    }

    @Test func originalIntegrityAndPendingDeletionSurviveRemovalOfOrdinaryRestoration() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = try restorationFixture(root: root, key: "pending-delete", imported: Date())
        let row = try await store.importAsset(image)
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let session = try #require(module.archiveSession)
        await module.finishDrag(row, session: session)
        let shelved = try #require(module.displayedRow(row.id))
        let offer = await module.archiveRestoration(shelved, session: session)
        #expect(offer == nil && module.visibleIDs == [row.id])
        func verificationFailure() async -> ScreenshotArchiveMedia.RestoreFailure? {
            do {
                _ = try await ScreenshotArchiveMedia.RestoreVerifier.shared.source(image, root: root)
                return nil
            } catch {
                return error as? ScreenshotArchiveMedia.RestoreFailure
            }
        }

        let media = root.appendingPathComponent("media", isDirectory: true)
        let file = media.appendingPathComponent(image.fileName)
        let original = try Data(contentsOf: file)
        let saved = root.appendingPathComponent("original.png")
        try FileManager.default.moveItem(at: file, to: saved)
        #expect(await module.archiveRestoration(shelved, session: session) == nil)
        #expect(await verificationFailure() == .missing)
        #expect(!(await module.restoreArchiveImage(shelved, session: session, confirmedRecovery: false)))
        try Data(repeating: 0, count: original.count).write(to: file)
        #expect(await verificationFailure() == .replaced)
        #expect(!(await module.restoreArchiveImage(shelved, session: session, confirmedRecovery: true)))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: saved, to: file)
        let hidden = root.appendingPathComponent("unmounted", isDirectory: true)
        try FileManager.default.moveItem(at: media, to: hidden)
        #expect(await verificationFailure() == .unreadable)
        #expect(!(await module.restoreArchiveImage(shelved, session: session, confirmedRecovery: false)))
        #expect(try await store.asset(id: row.id)?.visibilityRevision == shelved.visibilityRevision)
        try FileManager.default.moveItem(at: hidden, to: media)
        #expect(await verificationFailure() == nil)

        // Hold the original so that deletion has reserved the ID without
        // retiring the store row. Both entry points must reject a stale tap.
        let use = try #require(module.beginNativeDrag(shelved, session: session))
        let deletion = Task { @MainActor in await module.deleteArchiveImage(shelved, session: session) }
        for _ in 0..<100 where !module.archiveDeletionIsPending(row.id) { await Task.yield() }
        #expect(module.archiveDeletionIsPending(row.id))
        for reviewed in [false, true] {
            let restored = await module.restoreArchiveImage(shelved, session: session, confirmedRecovery: reviewed)
            #expect(!restored)
        }
        deletion.cancel()
        module.releaseDragOriginal(use)
        let removed = await deletion.value
        #expect(!removed)
        #expect(!module.archiveDeletionIsPending(row.id))
        let restored = await module.restoreArchiveImage(shelved, session: session, confirmedRecovery: false)
        #expect(!restored && module.visibleIDs == [row.id])
        #expect(module.displayedRow(row.id)?.visibility == .visible)
        module.stop(); await module.finishStopping()
    }

    @Test func oneBatchKeepsFailuresAndAdvancesToNextSurvivingAnchor() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        for index in 0..<1600 {
            let image = ImportedAsset(sourceKey: "batch-\(index)", fileName: "sample-\(index).png",
                sha256: String(repeating: "a", count: 64), byteCount: 3, pixelWidth: 40, pixelHeight: 20,
                mediaType: "image/png", capturedAt: now.addingTimeInterval(Double(index - 1600) * 3600),
                firstSeenAt: now, origin: .synthetic)
            _ = try await store.importAsset(image)
        }
        var all = [ScreenshotArchiveEntry]()
        for offset in stride(from: 0, to: 1600, by: 200) {
            let page = try await store.historySnapshot(limit: 200, offset: offset)
            all += page.map { ScreenshotArchiveEntry($0, policy: .init(), mode: .simulation) }
        }
        try #require(all.count == 1600)
        for count in [400, 800, 1600] {
            var grid = ScreenshotArchiveGridSnapshot(Array(all.prefix(count)))
            let ids = grid.orderedIDs
            let kept = [ids[1], ids[4], ids[count - 2]]
            let removed = Set(ids).subtracting(kept)
            let nav = ScreenshotArchiveNavigationState()
            nav.selection.ids = Set(ids)
            nav.selection.anchor = ids[3]
            let start = ContinuousClock.now
            nav.forget(removed)
            let next = grid.removeCommitted(removed, anchor: ids[3])
            print("Archive batch \(count), partial commit and selection: \(start.duration(to: .now))")
            #expect(next == ids[4] && nav.selection.anchor == nil)
            #expect(nav.selection.ids == Set(kept) && grid.orderedIDs == kept)
            #expect(grid.index(of: ids[4]) == 1 && grid.index(of: ids[3]) == nil)
            #expect(grid.sections().flatMap(\.entries) == grid.entries)
            #expect(grid.removeCommitted(removed, anchor: next) == next)
            #expect(grid.removeCommitted([ids[count-2]], anchor: ids[count-2]) == ids[4])
            #expect(grid.removeCommitted(Set(kept), anchor: next) == nil)
            #expect(grid.entries.isEmpty && grid.sections().isEmpty)
        }
    }

    @Test func continuousHistoryKeepsItsCursorAndSelectedIdentityWhenNewCapturesArrive() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        var records: [AssetRecord] = []
        for index in 0..<240 {
            let image = ImportedAsset(sourceKey: "continuous-\(index)", fileName: "sample-\(index).png",
                sha256: String(repeating: "a", count: 64), byteCount: 3, pixelWidth: 40, pixelHeight: 20,
                mediaType: "image/png", capturedAt: now.addingTimeInterval(Double(index - 240) * 3600),
                firstSeenAt: now, origin: .synthetic)
            records.append(try await store.importAsset(image))
        }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let session = try #require(module.archiveSession)
        let first = try await module.archiveBatch(query: .init(), offset: 0, throughSequence: nil, session: session)
        #expect(first.entries.count == 200 && first.hasOlder)
        let selected = try #require(first.entries.last)
        let fresh = ImportedAsset(sourceKey: "new-capture", fileName: "new.png", sha256: String(repeating: "b", count: 64),
            byteCount: 3, pixelWidth: 40, pixelHeight: 20, mediaType: "image/png", capturedAt: now, origin: .synthetic)
        _ = try await store.importAsset(fresh)
        let firstAgain = try await module.archiveBatch(query: .init(), offset: 0,
            throughSequence: first.throughSequence, session: session)
        let older = try await module.archiveBatch(query: .init(), offset: first.entries.count,
            throughSequence: first.throughSequence, session: session)
        #expect(firstAgain.entries.map(\.id) == first.entries.map(\.id) && firstAgain.hasNewCaptures)
        #expect(older.entries.count == 40 && !older.hasOlder)
        let all = firstAgain.entries + older.entries
        #expect(Set(all.map(\.id)) == Set(records.map(\.id)))
        #expect(all.count == 240 && !all.contains { $0.id == fresh.id })
        #expect(try await module.archiveEntry(id: selected.id, session: session)?.id == selected.id)
        #expect(ScreenshotArchiveDay.sections(all).count >= 10)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var pacific = utc
        pacific.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let initial = ScreenshotArchiveGridSnapshot(firstAgain.entries, calendar: utc)
        #expect(initial.sections(calendar: utc).flatMap(\.entries) == firstAgain.entries)
        let paged = ScreenshotArchiveGridSnapshot(all, calendar: utc)
        // A reflow can report the next page in arbitrary order, mixed with
        // stale targets. Preserve the leading visible row in display order.
        let tail = Array(all.suffix(4).map(\.id))
        #expect(initial.firstVisible(in: tail) == nil)
        #expect(paged.firstVisible(in: Array(tail.reversed()) + [UUID()]) == tail.first)
        #expect(paged.firstVisible(in: []) == nil)
        #expect(paged.orderedIDs == all.map(\.id))
        #expect(paged.index(of: selected.id) == 199)
        // An overlapping page must merge a split civil day, ignore repeated
        // IDs and preserve offsets already handed to the visible grid.
        let split = try #require(all.indices.dropFirst().first { index in
            utc.isDate(all[index - 1].date, inSameDayAs: all[index].date)
        })
        var incremental = ScreenshotArchiveGridSnapshot(Array(all.prefix(split)), calendar: utc)
        incremental.append(Array(all.dropFirst(split - 1)) + Array(all.suffix(1)), calendar: utc)
        #expect(incremental.entries == all)
        #expect(incremental.orderedIDs == paged.orderedIDs)
        #expect(incremental.index(of: selected.id) == paged.index(of: selected.id))
        #expect(incremental.sections(calendar: utc).map(\.entries) == paged.sections(calendar: utc).map(\.entries))
        var changedZone = initial
        changedZone.append(older.entries, calendar: pacific)
        #expect(changedZone.sections(calendar: pacific).map(\.entries) == paged.sections(calendar: pacific).map(\.entries))
        var reordered = ScreenshotArchiveGridSnapshot(older.entries, calendar: utc)
        reordered.append(firstAgain.entries, calendar: utc)
        #expect(reordered.sections(calendar: utc).map(\.entries) ==
            ScreenshotArchiveDay.sections(older.entries + firstAgain.entries, calendar: utc).map(\.entries))
        let expectedPacific = ScreenshotArchiveDay.sections(all, calendar: pacific)
        #expect(paged.sections(calendar: pacific).map(\.date) == expectedPacific.map(\.date))
        #expect(paged.sections(calendar: pacific).map(\.entries) == expectedPacific.map(\.entries))
        #expect(paged.sections(calendar: utc).flatMap(\.entries) == all)
        let remaining = all.filter { $0.id != selected.id }
        let afterRemoval = ScreenshotArchiveGridSnapshot(remaining, calendar: utc)
        #expect(afterRemoval.sections(calendar: utc).flatMap(\.entries) == remaining)
        #expect(afterRemoval.index(of: selected.id) == nil)
        #expect(afterRemoval.index(of: all[200].id) == 199)
        #expect(afterRemoval.firstVisible(in: [all[200].id, selected.id]) == all[200].id)
        let latest = try await module.archiveBatch(query: .init(), offset: 0, throughSequence: nil, session: session)
        #expect(latest.entries.first?.id == fresh.id)
        module.stop(); await module.finishStopping()
    }

    @Test func searchUsesTheWholeArchiveAndDateGroupingDoesNotCollapseAllOlderDays() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let now = Date()
        for index in 0..<6 {
            let image = ImportedAsset(sourceKey: "dated-\(index)", fileName: "日期-\(index).png",
                sha256: String(repeating: "0", count: 64), byteCount: 3, pixelWidth: 40, pixelHeight: 20,
                mediaType: "image/png", capturedAt: now.addingTimeInterval(Double(-index) * 86400), origin: .synthetic)
            _ = try await store.importAsset(image)
        }
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try module.start(); await module.connect()
        let session = try #require(module.archiveSession)
        let matches = try await module.archiveBatch(query: .init(text: "日期-5"), offset: 0, throughSequence: nil, session: session)
        #expect(matches.entries.count == 1 && matches.entries[0].record.image.fileName == "日期-5.png")
        let all = try await module.archiveBatch(query: .init(), offset: 0, throughSequence: nil, session: session)
        let sections = ScreenshotArchiveDay.sections(all.entries)
        #expect(sections.count == 6 && Set(sections.map(\.id)).count == 6)
        #expect(sections.map(\.date) == sections.map(\.date).sorted(by: >))
        module.stop(); await module.finishStopping()
    }
}
