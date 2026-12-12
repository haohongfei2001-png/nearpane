import AppKit
import CoreTransferable
import Testing
import UniformTypeIdentifiers
@testable import NearpaneTray

@MainActor struct ArchiveTransferTests {
    private func receive(_ item: ArchiveFileExport) async -> URL? {
        let provider = NSItemProvider()
        provider.register(item)
        return await withCheckedContinuation { reply in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { bytes, _ in
                reply.resume(returning: bytes.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
            }
        }
    }

    @Test func finderRenameAndSameNameReplacementCannotRedirectAnExistingRow() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("report.txt")
        try Data("first".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let item = try await store.save(source)
        let metadata = store.root.appendingPathComponent(".nearpane-record-" + item.id.uuidString + ".json")
        let before = try Data(contentsOf: metadata)
        let session = FileQuickLookSession(file: item, root: store.root)
        session.start()
        defer { session.stop() }
        let drag = ArchiveFileExport(file: item, root: store.root)
        let renamed = item.url.deletingLastPathComponent().appendingPathComponent("moved.txt")
        try fm.moveItem(at: item.url, to: renamed)
        try Data("other".utf8).write(to: item.url)
        #expect(session.currentURL() == nil)
        #expect(await receive(drag) == nil)
        #expect(throws: TrayFileSourceChanged.self) {
            _ = try SavedFileAttachmentReader(file: item, root: store.root)
        }
        await #expect(throws: TrayFileSourceChanged.self) {
            try await store.trash(item) { _ in Issue.record("The wrong file reached the Trash operation") }
        }
        await #expect(throws: TrayFileSourceChanged.self) { try await store.rename(item, to: "wrong.txt") }
        #expect(try Data(contentsOf: metadata) == before)
        let independent = try await store.saveDroppedCopy(item.url)
        #expect(independent != nil && independent?.id != item.id)
        let inventory = try await store.inventory()
        let current = try #require(inventory.files.first { $0.id == item.id })
        #expect(current.id == item.id && current.url == renamed)
        #expect(await receive(ArchiveFileExport(file: current, root: store.root)) == renamed)
        #expect(await receive(drag) == nil)
        #expect(try Data(contentsOf: item.url) == Data("other".utf8))
        #expect(try Data(contentsOf: renamed) == Data("first".utf8))
        #expect(try Data(contentsOf: source) == Data("first".utf8))
    }

    @Test func atomicSaveRefreshesTheLivePreviewButCannotChangeAnAlreadyPromisedFile() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("edited.txt")
        try Data("first".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let saved = try await store.save(source)
        let old = ArchiveFileExport(file: saved, root: store.root)
        let preview = FileQuickLookSession(file: saved, root: store.root)
        preview.start()
        defer { preview.stop() }
        try Data("later".utf8).write(to: saved.url, options: .atomic)
        preview.refresh()
        let fresh = try #require(preview.previewedCopy)
        #expect(fresh.id == saved.id && fresh.identity != saved.identity)
        #expect(await receive(old) == nil)
        #expect(await receive(ArchiveFileExport(file: fresh, root: store.root)) == saved.url)
        // The live preview already saw the new inode. Its own drag must not
        // duplicate the saved copy while the sidecar still describes the old one.
        let returned = try await store.saveDroppedCopy(fresh.url)
        #expect(returned == nil)
        let inventory = try await store.inventory()
        #expect(inventory.files == [fresh] && !inventory.incomplete)
        #expect(try Data(contentsOf: saved.url) == Data("later".utf8))
    }

    @Test func returningAStagedDragUsesItsRecordAndKeepsLegitimateExternalCopies() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = root.appendingPathComponent("report.txt")
        try Data("first".utf8).write(to: original)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let saved = try await store.save(original)
        let module = FileTrayModule(store: store)
        try module.start()
        defer { module.stop() }
        await module.refresh()
        let export = ArchiveFileExport(file: saved, root: store.root)
        let localType = ArchiveFileExport.localRecordType.identifier
        #expect(export.provider().hasItemConformingToTypeIdentifier(localType))
        #expect(await receive(export) == saved.url)

        // The public representation may already point at a system copy by
        // the time the same window receives the drag. No path heuristics.
        let staged = root.appendingPathComponent("staging").appendingPathComponent("report.txt")
        try fm.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: saved.url, to: staged)
        func returnedProvider() -> NSItemProvider {
            let provider = NSItemProvider(object: staged as NSURL)
            provider.registerDataRepresentation(forTypeIdentifier: localType, visibility: .ownProcess) { reply in
                reply(saved.url.dataRepresentation, nil)
                return nil
            }
            return provider
        }
        #expect(module.importDroppedFiles([returnedProvider()]))
        await module.finishStopping()
        #expect(module.archivedFiles == [saved] && module.importedFilesRevision == 0 && module.issue == nil)
        // An independent file with the same name and bytes still counts,
        // even in a batch with a returned drag and even at that same path.
        #expect(module.importDroppedFiles([returnedProvider(), NSItemProvider(object: staged as NSURL)]))
        await module.finishStopping()
        #expect(module.archivedFiles.count == 2 && module.lastImportedFileIDs.count == 1)
        let invalid = NSItemProvider(object: staged as NSURL)
        invalid.registerDataRepresentation(forTypeIdentifier: localType, visibility: .ownProcess) { reply in
            reply(nil, CocoaError(.fileReadNoSuchFile))
            return nil
        }
        #expect(module.importDroppedFiles([invalid]))
        await module.finishStopping()
        #expect(module.archivedFiles.count == 2 && module.importIssue != nil)
        #expect(try Data(contentsOf: saved.url) == Data("first".utf8))
        #expect(try Data(contentsOf: original) == Data("first".utf8))
    }

    @Test func archiveCanEnterMultipleSelectionAfterOneOrdinaryRowClick() {
        let state = FileArchiveNavigationState()
        let order = [UUID(), UUID(), UUID()]
        #expect(state.selectionEntryTitle == "选择")
        state.select(order[2], in: order, flags: [])
        #expect(state.selectionEntryTitle == "多选")
        state.selecting = true
        #expect(state.selectionEntryTitle == nil)
        state.select(order[1], in: order, flags: [])
        #expect(state.selection.dragIDs(in: order) == [order[1], order[2]])
        state.select(order[2], in: order, flags: [])
        #expect(state.selection.ids == [order[1]])
        state.selecting = false
        state.select(order[0], in: order, flags: [])
        #expect(state.selection.ids == [order[0]])
        state.select(order[2], in: order, flags: [.command])
        #expect(state.selection.dragIDs(in: order) == [order[0], order[2]])
    }

    @Test func archiveSelfDropIgnoresOnlyThisStoresCopiesInMixedBatches() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Nearpane-returned-files-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let source = root.appendingPathComponent("sample.txt")
        try Data("first".utf8).write(to: source)
        let first = try await store.save(source)
        try Data("second".utf8).write(to: source)
        let second = try await store.save(source)
        let module = FileTrayModule(store: store)
        try module.start()
        defer { module.stop() }
        await module.refresh()
        func exported(_ file: SavedTrayFile) -> NSItemProvider {
            let provider = NSItemProvider()
            let item = ArchiveFileExport(file: file, root: store.root)
            provider.register(item)
            return provider
        }
        #expect(module.importDroppedFiles([exported(first), exported(second)]))
        await module.finishStopping()
        #expect(module.archivedFiles.count == 2 && module.importedFilesRevision == 0 && module.issue == nil)
        // Same UUID and leaf name in a different directory are legitimate.
        let folder = root.appendingPathComponent("other").appendingPathComponent(first.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let foreign = folder.appendingPathComponent("sample.txt")
        try Data("outside".utf8).write(to: foreign)
        let alias = root.appendingPathComponent("saved-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: first.url.deletingLastPathComponent())
        let viaAlias = alias.appendingPathComponent("sample.txt")
        #expect(module.importDroppedFiles([exported(first), NSItemProvider(object: foreign as NSURL),
            NSItemProvider(object: viaAlias as NSURL), exported(second), NSItemProvider(object: source as NSURL)]))
        await module.finishStopping()
        #expect(module.archivedFiles.count == 4 && module.importedFilesRevision == 1 && module.issue == nil)
        #expect(module.lastImportedFileIDs.count == 2)
        let additions = module.archivedFiles.filter { module.lastImportedFileIDs.contains($0.id) }
        let data = try Set(additions.map { try Data(contentsOf: $0.url) })
        #expect(data == Set([Data("outside".utf8), Data("second".utf8)]))
        #expect(try Data(contentsOf: first.url) == Data("first".utf8))

        // Stale or redirected URLs are errors, never silently accepted copies.
        try FileManager.default.removeItem(at: first.url)
        await #expect(throws: (any Error).self) { try await store.saveDroppedCopy(first.url) }
        try FileManager.default.createSymbolicLink(at: first.url, withDestinationURL: foreign)
        await #expect(throws: (any Error).self) { try await store.saveDroppedCopy(first.url) }
        let directory = second.url.deletingLastPathComponent()
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: folder)
        await #expect(throws: (any Error).self) { try await store.saveDroppedCopy(second.url) }
        #expect(try Data(contentsOf: foreign) == Data("outside".utf8))
    }

    @Test func selectedCopiesKeepResultOrderAndDistinctBytesAcrossFilterAndRetry() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Nearpane-archive-transfer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let source = root.appendingPathComponent("同名 样本.txt")
        var files: [SavedTrayFile] = []
        for index in 0..<4 {
            try Data("content \(index)".utf8).write(to: source)
            files.append(try await store.save(source))
        }
        try FileManager.default.removeItem(at: source)
        let order = [files[2], files[0], files[1]]
        var selection = ArchiveSelection(ids: Set(files.map(\.id)))
        let ids = selection.dragIDs(in: order.map(\.id))
        #expect(ids == order.map(\.id))
        let exports = ArchiveSelection.dragItems(Array(ids.reversed()), in: order)
            .map { ArchiveFileExport(file: $0, root: store.root) }
        selection = .init()
        #expect(selection.dragIDs(in: files.map(\.id)).isEmpty)
        #expect(exports.map(\.id) == order.map(\.id))
        for _ in 0..<2 {
            var received: [Data] = []
            for export in exports {
                let result = await receive(export)
                let url = try #require(result)
                #expect(url == export.file.url)
                received.append(try Data(contentsOf: url))
            }
            #expect(received == [2, 0, 1].map { Data("content \($0)".utf8) })
        }
        // A dragged unselected row produces a single ID in SwiftUI. Retiring
        // one requested row cannot silently turn a batch into a partial copy.
        #expect(ArchiveSelection.dragItems([files[3].id], in: files) == [files[3]])
        #expect(ArchiveSelection.dragItems(ids, in: [files[0], files[1]]).isEmpty)
        try FileManager.default.removeItem(at: exports[0].file.url)
        #expect(await receive(exports[0]) == nil)
    }
}
