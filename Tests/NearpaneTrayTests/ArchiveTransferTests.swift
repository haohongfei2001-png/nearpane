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
