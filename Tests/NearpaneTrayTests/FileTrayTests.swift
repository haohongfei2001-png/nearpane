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

private actor PausedInitialFileRead: TrayFileStorage {
    nonisolated let root: URL
    private let backing: TrayFileStore
    private let entered: AsyncStream<Void>.Continuation
    private var waiting: CheckedContinuation<Void, Never>?
    private var first = true

    init(root: URL, entered: AsyncStream<Void>.Continuation) {
        self.root = root; self.entered = entered; backing = TrayFileStore(root: root)
    }
    func save(_ source: URL) async throws -> SavedTrayFile { try await backing.save(source) }
    func recent(now: Date) async throws -> [SavedTrayFile] {
        let snapshot = try await backing.recent(now: now)
        if first {
            first = false
            await withCheckedContinuation { waiting = $0; entered.yield() }
        }
        return snapshot
    }
    func release() { waiting?.resume(); waiting = nil }
}

struct FileTrayTests {
    @Test @MainActor func savedCopyOpenReportsRejectedHandoffAndRetriesWithoutTouchingEitherFile() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("outline.custom")
        let original = Data("original document".utf8)
        try original.write(to: source)
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("files")))
        try module.start()
        await module.importFiles([source])
        let imported = try #require(module.visibleFiles.first)
        let archive = try await module.archiveSnapshot(matching: "outline")
        let displayed = try #require(archive.files.first)
        #expect(displayed.id == imported.id)

        var dispatched: [URL] = []
        #expect(!module.openSavedCopy(displayed) { dispatched.append($0); return false })
        #expect(dispatched == [displayed.url])
        #expect(module.feedback?.contains("outline.custom") == true)
        #expect(module.feedback?.contains("Finder") == true)
        #expect(!module.needsFileRefresh)

        #expect(module.openSavedCopy(displayed) { dispatched.append($0); return true })
        #expect(dispatched == [displayed.url, displayed.url])
        #expect(module.feedback == nil)
        #expect(try Data(contentsOf: source) == original)
        #expect(try Data(contentsOf: displayed.url) == original)
        #expect(await module.removeFiles([UUID()], from: [displayed]).isEmpty)

        try fm.removeItem(at: displayed.url)
        #expect(!module.openSavedCopy(displayed) { dispatched.append($0); return true })
        #expect(dispatched.count == 2)
        #expect(module.needsFileRefresh)
        #expect(try Data(contentsOf: source) == original)
        await module.refresh()
        module.stop()
    }

    @Test @MainActor func firstArchiveSnapshotPreservesOnlyRequestedVisibleRows() {
        let state = FileArchiveNavigationState()
        let files = ["one", "two", "three"].map {
            SavedTrayFile(id: UUID(), url: URL(fileURLWithPath: "/fixture/" + $0), savedAt: Date())
        }
        let order = files.map(\.id)
        state.selectAll(in: order + [UUID()])
        state.retainSelection(from: nil, in: files)
        #expect(state.selection.ids == Set(order) && state.selection.anchor == order.first)
        state.retainSelection(from: files, in: [])
        #expect(state.selection.ids.isEmpty && state.selection.anchor == nil)
        state.retainSelection(from: [], in: files)
        #expect(state.selection.ids.isEmpty)
    }

    @Test @MainActor func archiveDeletionUsesTheDisplayedCopiesEvenIfRefreshWinsTheTaskHop() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let first = root.appendingPathComponent("first.txt")
        let second = root.appendingPathComponent("second.txt")
        let destination = root.appendingPathComponent("trash", isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        try Data("first".utf8).write(to: first)
        try Data("other".utf8).write(to: second)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let module = FileTrayModule(store: store)
        module.moveSavedFileToTrash = { url in
            try FileManager.default.moveItem(at: url, to: destination.appendingPathComponent(url.lastPathComponent))
        }
        let saved = try await store.save(first)
        let other = try await store.save(second)
        await module.refresh()
        let displayed = try await module.archiveSnapshot(matching: "")
        let state = FileArchiveNavigationState()
        state.selectAll(in: displayed.order)
        state.selection.anchor = saved.id

        // An atomic editor save keeps the UUID and name, but creates a new
        // file. The old rows remain interactive until the next index arrives.
        try Data("newer".utf8).write(to: saved.url, options: .atomic)
        await module.refresh()
        let replacement = try #require(module.archivedFiles.first { $0.id == saved.id })
        #expect(replacement.identity != saved.identity)
        let removed = await module.removeFiles(state.selection.ids, from: displayed.files)
        #expect(removed == [other.id])
        #expect(module.mutationIssue?.contains("first.txt") == true)
        #expect(module.mutationIssue?.contains("重新选择") == true)
        #expect(try Data(contentsOf: saved.url) == Data("newer".utf8))
        #expect(try Data(contentsOf: destination.appendingPathComponent("second.txt")) == Data("other".utf8))
        #expect(try Data(contentsOf: first) == Data("first".utf8))
        #expect(try Data(contentsOf: second) == Data("other".utf8))

        // Publishing the replacement cannot arm a later delete or range drag.
        state.retainSelection(from: displayed.files, in: module.archivedFiles)
        #expect(state.selection.ids.isEmpty && state.selection.anchor == nil)
        #expect(module.archivedFiles == [replacement])
        let retried = await module.removeFiles([replacement.id], from: module.archivedFiles)
        #expect(retried == [replacement.id] && module.mutationIssue == nil)
        #expect(try Data(contentsOf: destination.appendingPathComponent("first.txt")) == Data("newer".utf8))
    }

    @Test(arguments: [true, false])
    @MainActor func renamedCopySurvivesWhenItsOldNameBecomesAFolderOrLink(link: Bool) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("report.txt")
        try Data("payload".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source)
        let moved = saved.url.deletingLastPathComponent().appendingPathComponent("renamed.txt")
        try fm.moveItem(at: saved.url, to: moved)
        if link {
            try fm.createSymbolicLink(at: saved.url, withDestinationURL: source)
        } else {
            try fm.createDirectory(at: saved.url, withIntermediateDirectories: false)
        }
        let stopped = try await store.retainedInventory()
        let live = try await store.inventory()
        let reopened = try await TrayFileStore(root: store.root).inventory()
        #expect(!stopped.incomplete && !live.incomplete && !reopened.incomplete)
        #expect(stopped.files == live.files && live.files == reopened.files)
        let current = try #require(reopened.files.first)
        #expect(reopened.files.count == 1 && current.id == saved.id && current.identity == saved.identity)
        #expect(current.url == moved && current.savedAt == saved.savedAt)
        let state = FileArchiveNavigationState()
        state.selectAll(in: [saved.id])
        state.retainSelection(from: [saved], in: reopened.files)
        #expect(state.selection.ids == [saved.id] && state.selection.anchor == saved.id)
        #expect(try Data(contentsOf: moved) == Data("payload".utf8))
    }

    @Test @MainActor func queuedDirectImportsCannotAdoptAReplacementWhileSavingTheFirstItem() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let first = root.appendingPathComponent("first.txt"), queued = root.appendingPathComponent("queued.txt")
        try Data("first".utf8).write(to: first)
        try Data("alpha".utf8).write(to: queued)
        let signal = AsyncStream<Void>.makeStream()
        let store = PausedFileStore(root: root.appendingPathComponent("files"), entered: signal.continuation)
        let module = FileTrayModule(store: store)
        try module.start()
        defer { module.stop() }
        let importing = Task { await module.importFiles([first, queued]) }
        var entered = signal.stream.makeAsyncIterator()
        _ = await entered.next()
        try Data("bravo".utf8).write(to: queued, options: .atomic)
        await store.release()
        await importing.value
        #expect(module.archivedFiles.map { $0.url.lastPathComponent } == ["first.txt"])
        #expect(module.importIssue?.contains("queued.txt") == true)
        #expect(try Data(contentsOf: queued) == Data("bravo".utf8))
        await module.importFiles([queued])
        #expect(module.archivedFiles.count == 2 && module.importIssue == nil)
    }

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

    @Test @MainActor func sidebarRestsOnTheLatestFourWithTheFifthInTheSameScrollSequence() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        try files.start()
        await files.refresh() // Establish the initial inventory; old files are not arrivals.
        #expect(files.importedFilesRevision == 0 && files.lastImportedFileIDs.isEmpty)
        for index in 0..<5 {
            let source = root.appendingPathComponent("recent-\(index).txt")
            try Data("file-\(index)".utf8).write(to: source)
            await files.importFiles([source])
        }
        #expect(files.archivedFiles.count == 5)
        #expect(files.visibleFiles.map(\.id) == Array(files.archivedFiles.prefix(4)).map(\.id))
        #expect(files.visibleFiles.count == 4 && files.rowCount == 2)
        #expect(files.leadingHalfRow && files.scrollFiles.count == 5)
        #expect(Array(files.scrollFiles.suffix(4)) == Array(files.visibleFiles.reversed()))
        #expect(files.scrollFiles.first?.url.lastPathComponent == "recent-0.txt")
        #expect(files.scrollFiles.last?.url.lastPathComponent == "recent-4.txt")
        #expect(files.importedFilesRevision == 5 && files.lastImportedFileIDs.count == 1)
        let lastImport = files.lastImportedFileIDs
        await files.refresh()
        #expect(files.importedFilesRevision == 5 && files.lastImportedFileIDs == lastImport)
        await files.importFiles([root.appendingPathComponent("missing.txt")])
        #expect(files.importedFilesRevision == 5 && files.lastImportedFileIDs == lastImport)
        files.stop()
        await files.finishStopping()
    }

    @Test @MainActor func expiryChangesOnlyTheRestingViewportAndKeepsOlderFilesScrollable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("test.txt")
        try Data("saved".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        for index in 0..<5 {
            _ = try await store.save(source, admittedAt: Date().addingTimeInterval(Double(index) - 300), matching: nil)
        }
        let module = FileTrayModule(store: store)
        module.setFileDisplaySeconds(60)
        try module.start()
        await module.refresh()
        #expect(module.visibleIDs.isEmpty && module.hasOnlyHistory && module.rowCount == 1)
        #expect(module.scrollFiles.count == 5 && module.leadingHalfRow)
        await module.importFiles([source])
        #expect(module.visibleFiles.count == 1 && !module.hasOnlyHistory)
        #expect(module.scrollFiles.count == 6 && module.leadingHalfRow)
        #expect(module.scrollFiles.last?.id == module.visibleFiles.first?.id)
        module.stop()
        #expect(module.scrollFiles.isEmpty && module.rowCount == 0)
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
        #expect(files.importedFilesRevision == 0 && files.lastImportedFileIDs.isEmpty)
        #expect(files.archivedFiles.count == 1)
        let reopened = try #require(files.archivedFiles.first)
        #expect(reopened.id == old.id && reopened.savedAt == old.savedAt)
        #expect(reopened.url.resolvingSymlinksInPath() == old.url.resolvingSymlinksInPath())
        #expect(try Data(contentsOf: files.archivedFiles[0].url) == Data("existing file bytes".utf8))
    }

    @Test @MainActor func completedImportSurvivesAnOlderInitialReadWithoutReplayingHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = root.appendingPathComponent("old.txt"), newURL = root.appendingPathComponent("new.txt")
        try Data("old".utf8).write(to: oldURL); try Data("new".utf8).write(to: newURL)
        let signal = AsyncStream<Void>.makeStream()
        let store = PausedInitialFileRead(root: root.appendingPathComponent("files"), entered: signal.continuation)
        let old = try await store.save(oldURL)
        let module = FileTrayModule(store: store)
        let initialRead = Task { await module.refresh() }
        var entered = signal.stream.makeAsyncIterator()
        _ = await entered.next()
        try module.start()
        await module.importFiles([newURL])
        #expect(module.importedFilesRevision == 1 && module.lastImportedFileIDs.count == 1)
        #expect(!module.lastImportedFileIDs.contains(old.id))
        await store.release(); await initialRead.value
        #expect(module.archivedFiles.count == 2 && module.visibleFiles.count == 2)
        #expect(module.importedFilesRevision == 1)
        module.stop(); try module.start(); await module.refresh()
        #expect(module.importedFilesRevision == 1 && module.visibleFiles.count == 2)
        module.stop(); await module.finishStopping()
    }

    @Test @MainActor func importFinishingAfterRestartDoesNotPresentAnArrivalFromThePreviousLifetime() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("admitted.txt")
        try Data("retained".utf8).write(to: source)
        let signal = AsyncStream<Void>.makeStream()
        let store = PausedFileStore(root: root.appendingPathComponent("files"), entered: signal.continuation)
        let module = FileTrayModule(store: store)
        try module.start()
        let importing = Task { await module.importFiles([source]) }
        var entered = signal.stream.makeAsyncIterator()
        _ = await entered.next()
        module.stop(); try module.start()
        await store.release(); await importing.value
        #expect(module.visibleFiles.count == 1 && module.archivedFiles.count == 1)
        #expect(module.importedFilesRevision == 0 && module.lastImportedFileIDs.isEmpty)
        module.stop(); await module.finishStopping()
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

    @Test func committedFileSurvivesFinderMetadataHiddenFolderAndRename() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent(".legitimate-hidden-file")
        let bytes = Data("original payload".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source)
        var folder = saved.url.deletingLastPathComponent()
        var flags = URLResourceValues()
        flags.isHidden = true
        try folder.setResourceValues(flags)
        try Data("Finder metadata".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        let renamed = folder.appendingPathComponent("renamed.txt")
        try fm.moveItem(at: saved.url, to: renamed)
        try fm.setAttributes([.modificationDate: saved.savedAt.addingTimeInterval(120)],
            ofItemAtPath: folder.path)
        let reopened = try await TrayFileStore(root: store.root).inventory()
        #expect(!reopened.incomplete)
        let record = try #require(reopened.files.first)
        #expect(reopened.files.count == 1 && record.id == saved.id && record.savedAt == saved.savedAt)
        #expect(record.url.lastPathComponent == "renamed.txt")
        #expect(try Data(contentsOf: record.url) == bytes)
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test func legacyUUIDFolderRemainsReadableAndDoesNotRestartItsDisplayTime() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let payload = folder.appendingPathComponent(".hidden.txt")
        try Data("legacy".utf8).write(to: payload)
        let store = TrayFileStore(root: root)
        let before = try #require(try await store.recent().first)
        try Data("metadata".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        try fm.setAttributes([.modificationDate: before.savedAt.addingTimeInterval(100)],
            ofItemAtPath: folder.path)
        let inventory = try await store.inventory()
        #expect(!inventory.incomplete && inventory.files == [before])
    }

    @Test func genuineMetadataNamedImportIsNotConfusedWithAnotherFile() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent(".DS_Store")
        try Data("chosen source".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source)
        try Data("unrelated file".utf8).write(to: saved.url.deletingLastPathComponent().appendingPathComponent("other.txt"))
        let inventory = try await store.inventory()
        #expect(!inventory.incomplete && inventory.files.count == 1)
        let reopened = try #require(inventory.files.first)
        #expect(reopened.id == saved.id && reopened.savedAt == saved.savedAt)
        #expect(reopened.url.resolvingSymlinksInPath() == saved.url.resolvingSymlinksInPath())
        #expect(try Data(contentsOf: reopened.url) == Data("chosen source".utf8))
    }

    @Test @MainActor func oneMalformedRecordDoesNotEraseHealthyRecordsAndRecoveryClearsOnlyReadIssue() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("healthy.txt")
        try Data("healthy".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let healthy = try await store.save(source)
        let damaged = store.root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: damaged, withIntermediateDirectories: false)
        let one = damaged.appendingPathComponent("one.txt"), two = damaged.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: one); try Data("two".utf8).write(to: two)
        let module = FileTrayModule(store: store)
        await module.refresh()
        #expect(module.archivedFiles.map(\.id) == [healthy.id] && module.readIssue != nil)
        let retained = try #require(module.archivedFiles.first)
        #expect(retained.savedAt == healthy.savedAt)
        #expect(retained.url.resolvingSymlinksInPath() == healthy.url.resolvingSymlinksInPath())
        #expect(try Data(contentsOf: retained.url) == Data("healthy".utf8))
        try module.start()
        await module.importFiles([root.appendingPathComponent("nonexistent.txt")])
        #expect(module.importIssue != nil && module.readIssue != nil)
        try fm.removeItem(at: two)
        await module.refresh()
        #expect(module.archivedFiles.count == 2 && module.readIssue == nil)
        #expect(module.importIssue != nil)
        module.stop()
        await module.finishStopping()
    }

    @Test func oneUnreadableCommittedFolderDoesNotBlockHealthyFiles() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        let bytes = Data("preserved".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let healthy = try await store.save(source)
        let unreadable = try await store.save(source)
        let folder = unreadable.url.deletingLastPathComponent()
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        let partial = try await store.inventory()
        #expect(partial.incomplete)
        #expect(partial.files.map(\.id) == [healthy.id])
        #expect(try Data(contentsOf: healthy.url) == bytes)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let restored = try await store.inventory()
        #expect(!restored.incomplete)
        #expect(Set(restored.files.map(\.id)) == Set([healthy.id, unreadable.id]))
        #expect(try Data(contentsOf: unreadable.url) == bytes)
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
        #expect(module.importedFilesRevision == 0 && module.lastImportedFileIDs.isEmpty)
        let fresh = TrayFileStore(root: store.root)
        let items = try await fresh.recent()
        #expect(Set(items.map { $0.url.lastPathComponent }) == Set(["A", "B"]))
        for file in items {
            #expect(try Data(contentsOf: file.url) == Data(file.url.lastPathComponent.utf8))
        }
    }

    @Test func queuedVersionIsPinnedAtProviderReplyBeforeProcessingAnotherMember() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let queued = root.appendingPathComponent("B.txt"), healthy = root.appendingPathComponent("C.txt")
        try Data("alpha".utf8).write(to: queued)
        try Data("other".utf8).write(to: healthy)
        let first = DroppedFileURLs.Reply.file(queued)
        let second = DroppedFileURLs.Reply.file(healthy)
        try Data("bravo".utf8).write(to: queued, options: .atomic)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let expected = try #require(first.fingerprint)
        await #expect(throws: TrayFileSourceChanged.self) {
            try await store.saveDroppedCopy(queued, matching: expected)
        }
        let saved = try await store.saveDroppedCopy(healthy, matching: second.fingerprint)
        #expect(saved?.url.lastPathComponent == "C.txt")
        #expect(try await store.recent().count == 1)
        #expect(try Data(contentsOf: queued) == Data("bravo".utf8))
    }

    @Test @MainActor func alreadyPresentedDropOnlyUpdatesContentAndNextIndependentBatchStillAnnounces() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("good.txt")
        try Data("saved".utf8).write(to: url)
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("saved"))
        try module.start()
        defer { module.stop() }
        #expect(module.importDroppedFiles([NSItemProvider(object: url as NSURL), NSItemProvider(object: root as NSURL)],
                                         alreadyPresented: true))
        await module.finishStopping()
        #expect(module.archivedFiles.count == 1 && module.importedFilesRevision == 0 && module.importIssue != nil)
        #expect(module.importDroppedFiles([NSItemProvider(object: url as NSURL)]))
        await module.finishStopping()
        #expect(module.archivedFiles.count == 2 && module.importedFilesRevision == 1 && module.importIssue == nil)
    }

    @Test @MainActor func targetedRevealWaitsForTheFirstDurableCopyAndNeverAnnouncesARejectedDrop() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("one.txt")
        let second = root.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)
        let failed = FileTrayModule(existingRoot: root.appendingPathComponent("failed"))
        try failed.start()
        defer { failed.stop() }
        var reveals = 0
        #expect(failed.importDroppedFiles([NSItemProvider(object: root as NSURL)], onFirstSaved: { reveals += 1 }))
        await failed.finishStopping()
        #expect(reveals == 0 && failed.archivedFiles.isEmpty && failed.importIssue != nil)

        let signal = AsyncStream<Void>.makeStream()
        let store = PausedFileStore(root: root.appendingPathComponent("saved"), entered: signal.continuation)
        let module = FileTrayModule(store: store)
        try module.start()
        defer { module.stop() }
        #expect(module.importDroppedFiles([first, second].map { NSItemProvider(object: $0 as NSURL) },
                                         onFirstSaved: { reveals += 1 }))
        var iterator = signal.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(reveals == 0 && module.archivedFiles.isEmpty)
        await store.release()
        await module.finishStopping()
        #expect(reveals == 1 && module.archivedFiles.count == 2)
        #expect(module.importedFilesRevision == 0) // No second reveal on another display.
    }

    @Test @MainActor func anOlderLateImportErrorDoesNotReplaceANewerFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let signal = AsyncStream<Void>.makeStream()
        let store = PausedFileStore(root: root.appendingPathComponent("saved"), entered: signal.continuation)
        let module = FileTrayModule(store: store)
        try module.start()
        defer { module.stop() }
        let older = Task { await module.importFiles([root.appendingPathComponent("earlier.txt")]) }
        var entered = signal.stream.makeAsyncIterator()
        _ = await entered.next()
        await module.importFiles([root.appendingPathComponent("latest.txt")])
        #expect(module.feedback?.contains("latest.txt") == true && !module.showingImportProgress)
        await store.release()
        await older.value
        #expect(module.feedback?.contains("latest.txt") == true && !module.isBusy)
    }

    @Test @MainActor func aHeldFirstProviderDoesNotBlockTheNextOrChangeDurableDragOrder() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let first = root.appendingPathComponent("first.txt"), second = root.appendingPathComponent("second.txt")
        try Data("first".utf8).write(to: first)
        try Data("second".utf8).write(to: second)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let module = FileTrayModule(store: store)
        let signal = AsyncStream<Void>.makeStream()
        let held = DeferredDropProvider(entered: signal.continuation)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            held.hold(completion)
            return nil
        }
        try module.start()
        defer { module.stop() }
        #expect(module.importDroppedFiles([provider, NSItemProvider(object: second as NSURL)]))
        var entered = signal.stream.makeAsyncIterator()
        _ = await entered.next()
        let deadline = ContinuousClock.now + .seconds(3)
        while module.archivedFiles.isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(module.isBusy && module.archivedFiles.map { $0.url.lastPathComponent } == ["second.txt"])
        held.finish(with: first.dataRepresentation)
        await module.finishStopping()
        let reopened = try await TrayFileStore(root: store.root).recent()
        #expect(reopened.map { $0.url.lastPathComponent } == ["second.txt", "first.txt"])
        #expect(module.importedFilesRevision == 1 && module.lastImportedFileIDs.count == 2)
    }

    @Test @MainActor func eachResolvedProviderAppearsBeforeASlowLaterProviderAndBatchDoesNotReopenTheBoard() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first.txt"), second = root.appendingPathComponent("second.txt")
        try Data("first".utf8).write(to: first); try Data("second".utf8).write(to: second)
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("saved"))
        let signal = AsyncStream<Void>.makeStream()
        let delayed = DeferredDropProvider(entered: signal.continuation)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            delayed.hold(completion)
            return nil
        }
        try module.start()
        #expect(module.importDroppedFiles([NSItemProvider(object: first as NSURL), provider]))
        var entered = signal.stream.makeAsyncIterator()
        _ = await entered.next()
        // Both URL requests now start at admission. Observe the actual first
        // publication while the second provider is still deliberately held.
        while module.archivedFiles.isEmpty && module.isBusy {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(module.archivedFiles.count == 1 && module.archivedFiles[0].url.lastPathComponent == "first.txt")
        #expect(module.isBusy && module.feedbackHeight > 0)
        #expect(module.importedFilesRevision == 1)
        delayed.finish(with: second.dataRepresentation)
        await module.finishStopping()
        #expect(module.archivedFiles.count == 2 && module.lastImportedFileIDs.count == 2)
        #expect(module.importedFilesRevision == 1 && !module.isBusy)
        module.stop()
    }

    @Test @MainActor func partialDropDescribesEveryFailedSourceInOriginalOrder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = ["a.txt", "missing-b.txt", "c.txt", "missing-d.txt", "e.txt"].map { root.appendingPathComponent($0) }
        for index in [0, 2, 4] { try Data([UInt8(index)]).write(to: urls[index]) }
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("saved"))
        try module.start()
        defer { module.stop() }
        #expect(module.importDroppedFiles(urls.map { NSItemProvider(object: $0 as NSURL) }))
        await module.finishStopping()
        let report = try #require(module.feedback)
        #expect(report.hasPrefix("已收录 3 份，2 份未收录。"))
        let b = try #require(report.range(of: "missing-b.txt"))
        let d = try #require(report.range(of: "missing-d.txt"))
        #expect(b.lowerBound < d.lowerBound)
        #expect(module.archivedFiles.map(\.url.lastPathComponent) == ["e.txt", "c.txt", "a.txt"])
        for file in module.archivedFiles {
            let original = root.appendingPathComponent(file.url.lastPathComponent)
            #expect(try Data(contentsOf: file.url) == Data(contentsOf: original))
        }
        await module.importFiles([urls[1], urls[3]])
        #expect(module.feedback?.contains("2 份未收录") == true)
        await module.importFiles([urls[0]])
        #expect(module.importIssue == nil)
    }

    @Test @MainActor func missingDropCallbacksShareOneDeadlineAndLateURLsCannotSaveTwice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("valid.txt")
        try Data("saved once".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let module = FileTrayModule(store: store, dropURLTimeout: .seconds(1))
        let signal = AsyncStream<Void>.makeStream()
        let held = (0..<5).map { _ in DeferredDropProvider(entered: signal.continuation) }
        let providers = held.map { delayed in
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
                delayed.hold(completion)
                return nil
            }
            return provider
        }
        try module.start()
        #expect(DroppedFileURLs.timeout < .seconds(15))
        #expect(module.importDroppedFiles(providers + [NSItemProvider(object: source as NSURL)]))
        #expect(module.isBusy)
        // A broken implementation must fail the test rather than hang the suite.
        let rescue = Task {
            try await Task.sleep(for: .seconds(4))
            Issue.record("The batch did not drain after its shared deadline.")
            for provider in held { provider.finish(with: source.dataRepresentation) }
        }
        await module.finishStopping()
        rescue.cancel()
        #expect(!module.isBusy && module.imports == 0)
        #expect(module.importIssue?.contains("未及时") == true)
        #expect(module.visibleIDs.count == 1 && module.lastImportedFileIDs == module.visibleIDs)
        let saved = try #require(module.archivedFiles.first)
        #expect(try Data(contentsOf: saved.url) == Data("saved once".utf8))
        module.stop()
        try module.start()
        for provider in held { provider.finish(with: source.dataRepresentation) }
        await module.finishStopping()
        await module.refresh()
        #expect(module.archivedFiles.map(\.id) == [saved.id])
        #expect(module.importedFilesRevision == 1)
        module.stop()
    }

    @Test @MainActor func aSlowDiskCannotExpireDeliveredURLsOrReleaseShutdownEarly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let originals = ["first", "last"].map { root.appendingPathComponent($0) }
        for url in originals { try Data(url.lastPathComponent.utf8).write(to: url) }
        let started = AsyncStream<Void>.makeStream()
        let store = PausedFileStore(root: root.appendingPathComponent("saved"), entered: started.continuation)
        let module = FileTrayModule(store: store, dropURLTimeout: .seconds(1))
        let missing = DeferredDropProvider(entered: AsyncStream<Void>.makeStream().continuation)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            missing.hold(completion)
            return nil
        }
        try module.start()
        #expect(module.importDroppedFiles([NSItemProvider(object: originals[0] as NSURL), provider,
                                          NSItemProvider(object: originals[1] as NSURL)]))
        var writes = started.stream.makeAsyncIterator()
        _ = await writes.next()
        module.stop()
        var stopped = false
        let stopping = Task { await module.finishStopping(); stopped = true }
        try await Task.sleep(for: .milliseconds(1200))
        #expect(module.isBusy && !stopped)
        missing.finish(with: originals[1].dataRepresentation)
        await store.release()
        await stopping.value
        #expect(stopped && !module.isBusy && module.files.isEmpty)
        let saved = try await store.recent(now: .now)
        #expect(saved.count == originals.count)
        #expect(Set(saved.map { $0.url.lastPathComponent }) == Set(originals.map(\.lastPathComponent)))
        for file in saved { #expect(try Data(contentsOf: file.url) == Data(file.url.lastPathComponent.utf8)) }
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
        #expect(module.importedFilesRevision == 0 && module.lastImportedFileIDs.isEmpty)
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
