import Foundation
import AppKit
import UniformTypeIdentifiers
import Testing
@testable import NearpaneTray

private actor PausedFileStore: TrayFileStorage {
    nonisolated let root: URL
    private let backing: TrayFileStore
    let entered: AsyncStream<Void>.Continuation
    private var waiting: CheckedContinuation<Void, Never>?
    private var first = true

    init(root: URL, entered: AsyncStream<Void>.Continuation) {
        self.root = root
        self.entered = entered
        backing = TrayFileStore(root: root)
    }

    func save(_ source: URL) async throws -> SavedTrayFile {
        if first {
            first = false
            await withCheckedContinuation { waiting = $0; entered.yield() }
        }
        return try await backing.save(source)
    }

    func recent(now: Date) async throws -> [SavedTrayFile] { try await backing.recent(now: now) }
    func release() { waiting?.resume(); waiting = nil }
}

struct FileTrayTests {
    @Test @MainActor func fileAndScreenshotBoardsHaveIndependentLifecyclesAndSlots() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("independent.txt")
        try Data("retained original".utf8).write(to: source)
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        let screenshots = TrayModule(open: { _, _ in throw CancellationError() })
        #expect(files.rowCount == 0)
        try files.start()
        await files.importFiles([source])
        #expect(files.active && !screenshots.active)
        #expect(files.visibleIDs.count == 1 && files.rowCount == 1)
        #expect(screenshots.latestSlots == [.camera])
        #expect(screenshots.slots == [.camera])
        let id = try #require(files.visibleIDs.first)
        files.stop()
        try screenshots.start()
        #expect(!files.active && screenshots.active)
        #expect(files.visibleIDs.isEmpty && screenshots.visibleIDs.isEmpty)
        try files.start()
        await files.refresh()
        screenshots.stop()
        #expect(files.active && files.visibleIDs == [id])
        #expect(try Data(contentsOf: source) == Data("retained original".utf8))
        files.stop()
        await screenshots.finishStopping()
        await files.finishStopping()
    }

    @Test @MainActor func retainedFileLibraryIsReadableWithoutEnablingEitherBoard() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("legacy.txt")
        try Data("existing file bytes".utf8).write(to: source)
        let storage = TrayFileStore(root: root.appendingPathComponent("files"))
        let old = try await storage.save(source)
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        await files.refresh()
        #expect(!files.active && files.visibleIDs.isEmpty)
        #expect(files.archivedFiles.count == 1)
        let reopened = try #require(files.archivedFiles.first)
        #expect(reopened.id == old.id && reopened.savedAt == old.savedAt)
        #expect(reopened.url.resolvingSymlinksInPath() == old.url.resolvingSymlinksInPath())
        #expect(try Data(contentsOf: files.archivedFiles[0].url) == Data("existing file bytes".utf8))
    }

    @Test @MainActor func changingFileDurationPreservesScreenshotPreference() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try TrayDisplayPreferences(screenshotSeconds: 30, fileSeconds: 600).save(in: root)
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        #expect(files.fileDisplaySeconds == 600)
        files.setFileDisplaySeconds(300)
        let saved = try TrayDisplayPreferences.load(in: root)
        #expect(saved.screenshotSeconds == 30 && saved.fileSeconds == 300)
        #expect(FileTrayModule(existingRoot: root.appendingPathComponent("files")).fileDisplaySeconds == 300)
    }

    @Test @MainActor func firstFileSettingsSaveWorksBeforeTheScreenshotModuleExists() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        #expect(files.fileDisplaySeconds == nil)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        files.setFileDisplaySeconds(60)
        #expect(files.issue == nil)
        #expect(try TrayDisplayPreferences.load(in: root).fileSeconds == 60)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == 120)
        #expect(FileTrayModule(existingRoot: root.appendingPathComponent("files")).fileDisplaySeconds == 60)
    }

    @Test @MainActor func invalidDroppedProviderRetainsItsActualFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            completion(nil, CocoaError(.fileReadUnknown))
            return nil
        }
        try files.start()
        #expect(files.importDroppedFiles([provider]))
        await files.finishStopping()
        #expect(files.issue == "未能读取拖入的文件，请重新拖入。")
        #expect(files.visibleIDs.isEmpty && files.archivedFiles.isEmpty)
        files.stop()
    }

    @Test func storedFilesDoNotExpireAndSameNamedImportsKeepTheirOwnBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let original = root.appendingPathComponent("draft.txt")
        try Data("one".utf8).write(to: original)
        let first = try await store.save(original)
        try Data("two".utf8).write(to: original)
        let second = try await store.save(original)
        #expect(first.id != second.id && first.url.lastPathComponent == second.url.lastPathComponent)
        #expect(try await store.recent(now: first.savedAt.addingTimeInterval(58)).count == 2)
        #expect(try await store.recent(now: second.savedAt.addingTimeInterval(62)).count == 2)
        #expect(try Data(contentsOf: first.url) == Data("one".utf8))
        #expect(try Data(contentsOf: second.url) == Data("two".utf8))
    }

    @Test @MainActor func shutdownWaitsForWholeAdmittedFileDropAndReopenReadsItsOriginalContents() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let originals = ["A", "B", "C"].map { root.appendingPathComponent($0) }
        for f in originals { try Data(f.lastPathComponent.utf8).write(to: f) }
        let started = AsyncStream<Void>.makeStream()
        let store = PausedFileStore(root: root.appendingPathComponent("saved"), entered: started.continuation)
        let module = FileTrayModule(store: store)
        try module.start()
        let importing = Task { await module.importFiles(Array(originals.prefix(2))) }
        var signal = started.stream.makeAsyncIterator()
        _ = await signal.next()
        #expect(module.sidebarInUse && !module.sidebarHasContent)
        #expect(module.isBusy)
        module.stop()
        await module.importFiles([originals[2]])
        var ended = 0
        let entered = AsyncStream<Void>.makeStream()
        let stops = (0..<2).map { _ in
            Task { entered.continuation.yield(); await module.finishStopping(); ended += 1 }
        }
        var arrivals = entered.stream.makeAsyncIterator()
        _ = await arrivals.next(); _ = await arrivals.next()
        #expect(ended == 0)
        await store.release()
        await importing.value
        for task in stops { await task.value }
        #expect(ended == 2 && module.imports == 0 && module.files.isEmpty)
        let fresh = TrayFileStore(root: store.root)
        let items = try await fresh.recent()
        #expect(Set(items.map { $0.url.lastPathComponent }) == Set(["A", "B"]))
        for file in items {
            #expect(try Data(contentsOf: file.url) == Data(file.url.lastPathComponent.utf8))
        }
    }

    @Test @MainActor func acceptedDropOwnsSlowProvidersBeforeShutdownAndPreservesEveryOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let originals = ["slow.txt", "second.txt"].map { root.appendingPathComponent($0) }
        for url in originals { try Data(url.lastPathComponent.utf8).write(to: url) }
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let module = FileTrayModule(store: store)
        let signal = AsyncStream<Void>.makeStream()
        let delayed = DeferredDropProvider(entered: signal.continuation)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            delayed.hold(completion)
            return nil
        }
        try module.start()
        #expect(module.importDroppedFiles([provider, NSItemProvider(object: originals[1] as NSURL)]))
        // Acceptance itself reserves the complete batch, before a URL exists.
        #expect(module.isBusy)
        var entered = signal.stream.makeAsyncIterator()
        _ = await entered.next()
        module.stop()
        #expect(!module.importDroppedFiles([NSItemProvider(object: originals[0] as NSURL)]))
        var stopped = false
        let stopping = Task { await module.finishStopping(); stopped = true }
        await Task.yield()
        #expect(!stopped)
        delayed.finish(with: originals[0].dataRepresentation)
        await stopping.value
        #expect(stopped && module.imports == 0 && module.files.isEmpty)
        let saved = try await store.recent()
        #expect(Set(saved.map { $0.url.lastPathComponent }) == Set(originals.map(\.lastPathComponent)))
        for url in originals { #expect(try Data(contentsOf: url) == Data(url.lastPathComponent.utf8)) }
        for file in saved { #expect(try Data(contentsOf: file.url) == Data(file.url.lastPathComponent.utf8)) }
    }
}

private final class DeferredDropProvider: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: ((Data?, (any Error)?) -> Void)?
    let entered: AsyncStream<Void>.Continuation
    init(entered: AsyncStream<Void>.Continuation) { self.entered = entered }
    func hold(_ value: @escaping (Data?, (any Error)?) -> Void) {
        lock.lock(); completion = value; lock.unlock()
        entered.yield()
    }
    func finish(with data: Data) {
        lock.lock(); let value = completion; completion = nil; lock.unlock()
        value?(data, nil)
    }
}
