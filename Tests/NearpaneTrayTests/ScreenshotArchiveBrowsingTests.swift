import Foundation
import Testing
import RiftletCore
@testable import NearpaneTray

@MainActor struct ScreenshotArchiveBrowsingTests {
    @Test func failedDeletionRemainsVisibleWithoutRetargetingRetry() {
        let first = UUID(), second = UUID(), newSelection = UUID()
        let failed: Set<UUID> = [first, second]
        #expect(ScreenshotArchiveDeletionFeedback.resolve(
            failed: failed, current: failed, sameQuery: true) == .retry(failed))
        #expect(ScreenshotArchiveDeletionFeedback.resolve(
            failed: failed, current: failed, sameQuery: false) == .previousOperation(2))
        #expect(ScreenshotArchiveDeletionFeedback.resolve(
            failed: failed, current: [first, newSelection], sameQuery: true) == .previousOperation(2))
        #expect(ScreenshotArchiveDeletionFeedback.resolve(
            failed: [], current: [newSelection], sameQuery: false) == .none)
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
        let expectedPacific = ScreenshotArchiveDay.sections(all, calendar: pacific)
        #expect(paged.sections(calendar: pacific).map(\.date) == expectedPacific.map(\.date))
        #expect(paged.sections(calendar: pacific).map(\.entries) == expectedPacific.map(\.entries))
        #expect(paged.sections(calendar: utc).flatMap(\.entries) == all)
        let remaining = all.filter { $0.id != selected.id }
        let afterRemoval = ScreenshotArchiveGridSnapshot(remaining, calendar: utc)
        #expect(afterRemoval.sections(calendar: utc).flatMap(\.entries) == remaining)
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
