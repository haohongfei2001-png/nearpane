import AppKit
import Foundation
import UniformTypeIdentifiers
import Testing
@testable import NearpaneTray

struct FileArchiveManagementTests {
    @Test @MainActor func staleCopyRecoveryDoesNotClearANewerFilesNotice() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let firstSource = root.appendingPathComponent("First.txt")
        let laterSource = root.appendingPathComponent("Later.txt")
        try Data("first".utf8).write(to: firstSource)
        try Data("later".utf8).write(to: laterSource)
        let first = try await store.save(firstSource)
        let later = try await store.save(laterSource)
        let gated = RecoveryInventoryGate(store: store)
        let module = FileTrayModule(store: gated)
        try fm.removeItem(at: first.url)
        try fm.removeItem(at: later.url)

        let missingFirst = module.usableCopy(first)
        #expect(missingFirst == nil)
        await gated.waitForRead(1)
        let recovery = Task { await module.recoverMovedCopies() }
        await gated.waitForRead(2)
        let missingLater = module.usableCopy(later)
        #expect(missingLater == nil)
        await gated.waitForRead(3)

        await gated.release(2)
        await recovery.value
        #expect(module.needsFileRefresh)
        #expect(module.feedback?.contains("Later.txt") == true)
        await gated.release(1)
        await gated.release(3)
    }

    @Test @MainActor func fileMenuScopesTargetsToTheClickedRowAndVisibleSelection() {
        let navigation = FileArchiveNavigationState()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        navigation.selectAll(in: [a, b, c])
        #expect(navigation.removalTargets(for: b, in: [a, b, c, d]) == [a, b, c])
        #expect(navigation.removalTargets(for: d, in: [a, b, c, d]) == [d])
        #expect(navigation.removalTargets(for: b, in: [b, c, d]) == [b, c])
        #expect(navigation.removalTargets(for: b, in: [d]).isEmpty)
        navigation.query = "filtered"
        #expect(navigation.removalTargets(for: b, in: [b, c]) == [b])
    }

    @Test @MainActor func boardDragRejectsMovedCopiesAndCanRecoverWithoutARestart() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("ABC.txt")
        try Data("payload".utf8).write(to: source)
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("saved"))
        try module.start()
        defer { module.stop() }
        await module.importFiles([source])
        let file = try #require(module.archivedFiles.first)
        let provider = module.dragProvider(for: file)
        let type = UTType.fileURL.identifier
        #expect(provider.hasItemConformingToTypeIdentifier(type))
        let outside = root.appendingPathComponent("outside.txt")
        try fm.moveItem(at: file.url, to: outside)
        let result: Data? = await withCheckedContinuation { reply in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in reply.resume(returning: data) }
        }
        #expect(result == nil)
        let stale = module.dragProvider(for: file)
        #expect(!stale.hasItemConformingToTypeIdentifier(type) && module.needsFileRefresh)
        #expect(module.feedback?.contains("ABC.txt") == true)
        try fm.moveItem(at: outside, to: file.url)
        await module.recoverMovedCopies()
        #expect(module.dragProvider(for: file).hasItemConformingToTypeIdentifier(type))
        #expect(module.usableCopy(file) == file.url && !module.needsFileRefresh)
    }

    @Test func aSiblingCannotTakeOverARenamedOrTrashedRecordEvenWithIdenticalBytes() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Alpha.txt"), bytes = Data("real Alpha".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let original = try await store.save(source)
        let folder = original.url.deletingLastPathComponent()
        let backup = folder.appendingPathComponent("Backup.bak")
        try Data("independent".utf8).write(to: backup)
        let ownDrop = try await store.saveDroppedCopy(original.url)
        #expect(ownDrop == nil)
        let result = try await store.saveDroppedCopy(backup)
        let independent = try #require(result)
        #expect(independent.id != original.id && independent.importedFrom == backup)
        let renamed = folder.appendingPathComponent("Renamed.txt")
        let originalNode = try TrayFileFingerprint.read(original.url).identity
        try fm.moveItem(at: original.url, to: renamed)
        let before = try await store.inventory()
        let active = try #require(before.files.first { $0.id == original.id })
        #expect(active.url == renamed)
        #expect(active.savedAt == original.savedAt)
        #expect(try TrayFileFingerprint.read(active.url).identity == originalNode)
        #expect(try Data(contentsOf: active.url) == bytes)
        let moved = root.appendingPathComponent("Trash")
        try await store.trash(active) { try FileManager.default.moveItem(at: $0, to: moved) }
        let reopened = TrayFileStore(root: store.root)
        let missing = try await reopened.inventory()
        #expect(!missing.incomplete && missing.files.map(\.id) == [independent.id])
        try fm.copyItem(at: moved, to: renamed)
        let identical = try await reopened.retainedInventory()
        #expect(identical.files.map(\.id) == [independent.id])
        try fm.removeItem(at: renamed)
        try fm.moveItem(at: moved, to: renamed)
        let restored = try await TrayFileStore(root: store.root).inventory()
        let found = try await FileArchiveIndex().snapshot(files: restored.files, revision: 1, query: "Renamed")
        #expect(found.files == [active])
        let url = try FileQuickLookSession.ownedURL(active, root: store.root)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(try Data(contentsOf: backup) == Data("independent".utf8))
    }

    @Test @MainActor func mostRecentFailureNamesItsTargetWithoutDiscardingTheEarlierImportFailure() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Alpha.txt")
        try Data("A".utf8).write(to: source)
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        try module.start()
        defer { module.stop() }
        await module.importFiles([source])
        let file = try #require(module.archivedFiles.first)
        module.attach(file)
        #expect(module.attachmentFeedback?.contains("Alpha.txt") == true)
        await module.importFiles([root.appendingPathComponent("Missing.txt")])
        #expect(module.feedback?.contains("Missing.txt") == true && module.attachmentFeedback == nil)
        let renamed = await module.renameFile(file, to: "../invalid")
        #expect(!renamed && module.feedback?.contains("Alpha.txt") == true)
        #expect(module.feedback?.contains("重命名") == true)
        module.moveSavedFileToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
        let removed = await module.removeFiles([file.id])
        #expect(removed.isEmpty && module.feedback?.contains("废纸篓") == true)
        #expect(module.importIssue?.contains("Missing.txt") == true)
    }

    @Test @MainActor func stoppedHistoryReadsPutBackWithoutRepairOrPublication() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("kept.txt")
        try Data("retained bytes".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let module = FileTrayModule(store: store)
        #expect(!(await module.hasRetainedFiles()))
        let file = try await store.save(source)
        let moved = root.appendingPathComponent("moved.txt")
        try await store.trash(file) { try FileManager.default.moveItem(at: $0, to: moved) }
        #expect(!(await module.hasRetainedFiles()))
        try FileManager.default.moveItem(at: moved, to: file.url)
        let sidecar = store.root.appendingPathComponent(".nearpane-record-" + file.id.uuidString + ".json")
        let before = try Data(contentsOf: sidecar)
        #expect(await module.hasRetainedFiles())
        let inventory = try await module.retainedInventory()
        #expect(inventory.files.map(\.id) == [file.id])
        let saved = try #require(inventory.files.first)
        #expect(try Data(contentsOf: FileQuickLookSession.ownedURL(saved, root: store.root)) == Data("retained bytes".utf8))
        #expect(try Data(contentsOf: sidecar) == before)
        #expect(!module.active && !module.downloadsAreObserved && module.visibleIDs.isEmpty)
        #expect(module.archivedFiles.isEmpty && module.archiveRevision == 0 && module.importedFilesRevision == 0)
        // An ordinary inventory still performs the previously supported repair.
        _ = try await store.inventory()
        #expect(try Data(contentsOf: sidecar) != before)
    }

    @Test @MainActor func filteredBulkDeletionKeepsPreviouslySelectedHiddenFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let sources = ["Alpha.txt", "Beta.txt", "Keep.txt"].map { root.appendingPathComponent($0) }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        try module.start()
        await module.importFiles(sources)
        let all = try await module.archiveSnapshot(matching: "")
        let alpha = try #require(all.files.first { $0.url.lastPathComponent == "Alpha.txt" })
        let beta = try #require(all.files.first { $0.url.lastPathComponent == "Beta.txt" })
        let state = FileArchiveNavigationState()
        state.selecting = true
        state.selection.select(alpha.id, in: all.order, extending: false, toggling: false)
        state.query = "Beta"
        #expect(state.selection.ids.isEmpty && state.selection.anchor == nil)
        let matching = try await module.archiveSnapshot(matching: state.query)
        state.selectAll(in: matching.order)
        #expect(state.selection.ids == [beta.id])
        let trash = root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        module.moveSavedFileToTrash = { url in
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
        }
        #expect(await module.removeFiles(state.selection.ids) == [beta.id])
        state.query = ""
        #expect(state.selection.ids.isEmpty)
        await module.refresh()
        #expect(Set(module.archivedFiles.map { $0.url.lastPathComponent }) == ["Alpha.txt", "Keep.txt"])
        let reopened = TrayFileStore(root: root.appendingPathComponent("files"))
        #expect(Set(try await reopened.recent().map { $0.url.lastPathComponent }) == ["Alpha.txt", "Keep.txt"])
        for source in sources { #expect(try Data(contentsOf: source) == Data(source.lastPathComponent.utf8)) }
        module.stop(); await module.finishStopping()
    }

    @Test @MainActor func selectAllReplacesItsScopeAndSameQueryPreservesTheCurrentSelection() {
        let ids = (0..<3).map { _ in UUID() }
        let state = FileArchiveNavigationState()
        state.query = "Beta"
        state.selection.select(ids[0], in: ids, extending: false, toggling: false)
        state.selectAll(in: [ids[1]])
        #expect(state.selection.ids == [ids[1]] && state.selection.anchor == ids[1])
        state.query = "Beta"
        #expect(state.selection.ids == [ids[1]])
        state.query = "No match"
        state.selectAll(in: [])
        #expect(state.selection.ids.isEmpty && state.selection.anchor == nil)
    }

    @Test func concreteAndProtocolStorageCallsUseTheSameMutationsAndPartialInventory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.txt")
        try Data("source bytes".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let storage: any TrayFileStorage = store
        let snapshot = try TrayFileFingerprint.read(source)
        let first = try await store.saveDownload(source, matching: snapshot)
        let second = try await storage.saveDownload(source, matching: snapshot)
        let renamedFirst = try await store.rename(first, to: "first.txt")
        let renamedSecond = try await storage.rename(second, to: "second.txt")
        let malformed = store.root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: malformed, withIntermediateDirectories: false)
        let concrete = try await store.inventory(now: .now)
        let erased = try await storage.inventory(now: .now)
        #expect(concrete.incomplete && erased.incomplete)
        #expect(Set(concrete.files.map(\.id)) == Set([first.id, second.id]))
        #expect(concrete.files == erased.files)
        let trash = root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        let move: @Sendable (URL) throws -> Void = { directory in
            try FileManager.default.moveItem(at: directory, to: trash.appendingPathComponent(directory.lastPathComponent))
        }
        try await store.trash(renamedFirst, using: move)
        try await storage.trash(renamedSecond, using: move)
        #expect(try await store.recent().isEmpty)
        #expect(try await storage.recent(now: .now).isEmpty)
        #expect(try Data(contentsOf: source) == Data("source bytes".utf8))
        #expect(try Data(contentsOf: trash.appendingPathComponent("first.txt")) == Data("source bytes".utf8))
        #expect(try Data(contentsOf: trash.appendingPathComponent("second.txt")) == Data("source bytes".utf8))
    }

    @Test func rangeAndToggleSelectionKeepStableIdentitiesAcrossReorderAndRemoval() {
        let order = (0..<8).map { _ in UUID() }
        var selection = ArchiveSelection()
        selection.select(order[1], in: order, extending: false, toggling: false)
        selection.select(order[4], in: order, extending: true, toggling: false)
        #expect(selection.ids == Set(order[1...4]))
        selection.select(order[2], in: order, extending: false, toggling: true)
        #expect(!selection.ids.contains(order[2]))
        selection.select(order[6], in: order, extending: false, toggling: true)
        selection.retain(Set(order.reversed().filter { $0 != order[1] }))
        #expect(selection.ids == Set([order[3], order[4], order[6]]))
    }

    @Test func trashKeepsTheFileNameAndRestorationKeepsItsIdentityDateAndSource() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("same.txt"), bytes = Data("external original".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let first = try await store.save(source), second = try await store.save(source)
        let trash = root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        try Data("Finder metadata".utf8).write(to: first.url.deletingLastPathComponent().appendingPathComponent(".DS_Store"))
        try await store.trash(first) { file in
            #expect(file == first.url && file.lastPathComponent == "same.txt")
            try FileManager.default.moveItem(at: file, to: trash.appendingPathComponent(file.lastPathComponent))
        }
        #expect(try await store.recent().map(\.id) == [second.id])
        #expect(try Data(contentsOf: source) == bytes)
        #expect(try Data(contentsOf: second.url) == bytes)
        #expect(try Data(contentsOf: trash.appendingPathComponent("same.txt")) == bytes)
        #expect(try await store.inventory().incomplete == false)
        #expect(FileManager.default.fileExists(atPath: first.url.deletingLastPathComponent().path))
        let reopened = TrayFileStore(root: store.root)
        #expect(try await reopened.inventory().incomplete == false)
        #expect(try await reopened.recent().map(\.id) == [second.id])
        // Finder's Put Back restores the named file to the retained directory.
        try FileManager.default.moveItem(at: trash.appendingPathComponent("same.txt"), to: first.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: store.root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.root.path) }
        let readableWithFailedRepair = try await reopened.inventory()
        let readable = try #require(readableWithFailedRepair.files.first { $0.id == first.id })
        #expect(readable.id == first.id && readable.savedAt == first.savedAt && readable.importedFrom == first.importedFrom)
        #expect(readable.url.resolvingSymlinksInPath() == first.url.resolvingSymlinksInPath())
        #expect(readableWithFailedRepair.incomplete)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.root.path)
        let restored = try #require(try await reopened.recent().first { $0.id == first.id })
        #expect(restored.id == first.id && restored.savedAt == first.savedAt && restored.importedFrom == first.importedFrom)
        #expect(restored.url.resolvingSymlinksInPath() == first.url.resolvingSymlinksInPath())
        #expect(try Data(contentsOf: restored.url) == bytes)
        #expect(try await reopened.inventory().incomplete == false)
        try FileManager.default.removeItem(at: restored.url)
        #expect(try await reopened.inventory().incomplete)
    }

    @Test func failedTrashPreservesTheRecordAndMissingActivePayloadStillReportsFailure() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("Keep.txt"), bytes = Data("keep original".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source)
        let metadata = store.root.appendingPathComponent(".nearpane-record-" + saved.id.uuidString + ".json")
        let originalMetadata = try Data(contentsOf: metadata)
        await #expect(throws: (any Error).self) {
            try await store.trash(saved) { _ in throw CocoaError(.fileWriteNoPermission) }
        }
        #expect(try Data(contentsOf: metadata) == originalMetadata)
        let current = try await store.recent()
        #expect(current.count == 1)
        let unchanged = try #require(current.first)
        #expect(unchanged.id == saved.id && unchanged.savedAt == saved.savedAt && unchanged.importedFrom == saved.importedFrom)
        #expect(unchanged.url.resolvingSymlinksInPath() == saved.url.resolvingSymlinksInPath())
        #expect(try await store.inventory().incomplete == false)
        try FileManager.default.removeItem(at: saved.url)
        #expect(try await store.inventory().incomplete == true)
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test func renameKeepsImportDateAndIdentityAcrossRestartWithoutChangingTheSource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("原文件.txt"), bytes = Data("原内容".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source)
        let renamed = try await store.rename(saved, to: "新名称.txt")
        #expect(renamed.id == saved.id && renamed.savedAt == saved.savedAt)
        #expect(renamed.url.lastPathComponent == "新名称.txt")
        let reopened = TrayFileStore(root: root.appendingPathComponent("files"))
        let records = try await reopened.recent()
        #expect(records.count == 1 && records[0].id == saved.id && records[0].savedAt == saved.savedAt)
        #expect(records[0].url.lastPathComponent == "新名称.txt")
        #expect(try Data(contentsOf: records[0].url) == bytes)
        #expect(try Data(contentsOf: source) == bytes)
        await #expect(throws: (any Error).self) { try await reopened.rename(records[0], to: "../outside.txt") }
    }

    @Test func rejectedExternalOrLinkedRecordNeverInvokesTrash() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("external.txt"), bytes = Data("untouched".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source)
        let forged = SavedTrayFile(id: saved.id, url: source, savedAt: saved.savedAt)
        await #expect(throws: (any Error).self) {
            try await store.trash(forged) { _ in Issue.record("External file reached trash callback") }
        }
        try FileManager.default.removeItem(at: saved.url)
        try FileManager.default.createSymbolicLink(at: saved.url, withDestinationURL: source)
        await #expect(throws: (any Error).self) {
            try await store.trash(saved) { _ in Issue.record("Linked file reached trash callback") }
        }
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test @MainActor func partialBulkFailureKeepsTheFailedCopyAndHealthyRowsStayUsable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("data.txt"), bytes = Data("keep external".utf8)
        try bytes.write(to: source)
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        try module.start()
        await module.importFiles([source, source, source])
        let records = module.archivedFiles
        #expect(records.count == 3)
        let rejected = records[1].id
        let trash = root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        module.moveSavedFileToTrash = { file in
            let id = file.deletingLastPathComponent().lastPathComponent
            if id == rejected.uuidString { throw CocoaError(.fileWriteNoPermission) }
            let destination = trash.appendingPathComponent(id)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            try FileManager.default.moveItem(at: file, to: destination.appendingPathComponent(file.lastPathComponent))
        }
        let removed = await module.removeFiles(Set(records.map(\.id)))
        #expect(removed == Set([records[0].id, records[2].id]))
        #expect(module.archivedFiles.map(\.id) == [rejected] && module.visibleIDs == [rejected])
        #expect(module.issue != nil && !module.isBusy)
        #expect(try Data(contentsOf: records[1].url) == bytes)
        #expect(try Data(contentsOf: source) == bytes)
        module.stop(); await module.finishStopping()
    }

    @Test @MainActor func importFailuresAreVisibleAndDoNotExposeTemporaryPaths() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        try module.start()
        await module.importFiles([root])
        #expect(module.issue?.contains("仅支持普通文件") == true)
        #expect(module.feedbackHeight > 0 && module.visibleIDs.isEmpty)
        #expect(module.issue?.contains(root.path) == false)
        let noSpace = NSError(domain: NSCocoaErrorDomain, code: CocoaError.Code.fileWriteOutOfSpace.rawValue,
            userInfo: [NSFilePathErrorKey: "/private/internal/.UUID"])
        let message = FileTrayModule.importMessage(noSpace, name: "example.pdf")
        #expect(message.contains("磁盘空间不足") && !message.contains("UUID"))
        module.stop(); await module.finishStopping()
    }

    @Test @MainActor func successfulArchiveMutationDoesNotDismissAnUnrelatedFailedImport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("valid.txt")
        try Data("saved".utf8).write(to: source)
        let module = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        try module.start()
        await module.importFiles([source])
        let saved = try #require(module.archivedFiles.first)
        await module.importFiles([root.appendingPathComponent("missing.txt")])
        let warning = try #require(module.importIssue)
        #expect(await module.renameFile(saved, to: "renamed.txt"))
        #expect(module.importIssue == warning && module.issue == warning && module.mutationIssue == nil)
        module.stop(); await module.finishStopping()
    }
}

private actor RecoveryInventoryGate: TrayFileStorage {
    nonisolated let root: URL
    let store: TrayFileStore
    private var reads = 0
    private var blocked: [Int: CheckedContinuation<TrayFileInventory, any Error>] = [:]
    private var observers: [Int: CheckedContinuation<Void, Never>] = [:]

    init(store: TrayFileStore) {
        self.store = store
        root = store.root
    }

    func inventory(now: Date) async throws -> TrayFileInventory {
        reads += 1
        let index = reads
        return try await withCheckedThrowingContinuation { continuation in
            blocked[index] = continuation
            observers.removeValue(forKey: index)?.resume()
        }
    }

    func waitForRead(_ index: Int) async {
        guard reads < index else { return }
        await withCheckedContinuation { observers[index] = $0 }
    }

    func release(_ index: Int) {
        blocked.removeValue(forKey: index)?.resume(returning: TrayFileInventory(files: [], incomplete: false))
    }

    func save(_ source: URL) async throws -> SavedTrayFile { try await store.save(source) }
    func save(_ source: URL, admittedAt: Date, matching expected: TrayFileFingerprint?) async throws -> SavedTrayFile {
        try await store.save(source, admittedAt: admittedAt, matching: expected)
    }
    func saveDownload(_ source: URL, matching expected: TrayFileFingerprint) async throws -> SavedTrayFile {
        try await store.saveDownload(source, matching: expected)
    }
    func recent(now: Date) async throws -> [SavedTrayFile] { try await store.recent(now: now) }
    func retainedInventory() async throws -> TrayFileInventory { try await store.retainedInventory() }
    func trash(_ file: SavedTrayFile, using move: @Sendable (URL) throws -> Void) async throws {
        try await store.trash(file, using: move)
    }
    func rename(_ file: SavedTrayFile, to name: String) async throws -> SavedTrayFile {
        try await store.rename(file, to: name)
    }
}
