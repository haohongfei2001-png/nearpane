import CoreTransferable
import AppKit
import Foundation
import RiftletCore
import UniformTypeIdentifiers

extension ArchiveSelection {
    /// SwiftUI requests the whole selection for a selected source, or just the
    /// source ID otherwise. Give it the filtered display order, never Set order.
    func dragIDs(in order: [UUID]) -> [UUID] {
        ids.isEmpty ? [] : order.filter(ids.contains)
    }

    /// Resolve once when the drag begins. Refreshing or reordering the archive
    /// must not change the URLs or originals later requested by a receiver.
    static func dragItems<Item: Identifiable>(_ requested: [UUID], in results: [Item]) -> [Item]
    where Item.ID == UUID {
        let wanted = Set(requested)
        let matches = results.filter { wanted.contains($0.id) }
        return matches.count == wanted.count ? matches : []
    }
}

struct ArchiveFileExport: Identifiable, Transferable {
    let file: SavedTrayFile
    let root: URL
    var id: UUID { file.id }

    func provider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.register(self)
        return provider
    }

    // SwiftUI can materialize a public file URL as a temporary copy. A
    // return to this process needs the original record URL so its owner
    // can reject a self-drop without suppressing same-named external files.
    static let localRecordType = UTType(tag: "application/vnd.holdsnow.nearpane.saved-file-url",
                                        tagClass: .mimeType, conformingTo: .data)
        ?? UTType(exportedAs: "com.holdsnow.nearpane.saved-file-url", conformingTo: .data)

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .fileURL) { (item: Self) in
            // Keep the saved copy's native file URL, including its UUID parent
            // for duplicate names. Never substitute the original import path.
            try FileQuickLookSession.ownedURL(item.file, root: item.root).dataRepresentation
        }
        .suggestedFileName { $0.file.url.lastPathComponent }
        DataRepresentation(exportedContentType: Self.localRecordType) { (item: Self) in
            try FileQuickLookSession.ownedURL(item.file, root: item.root).dataRepresentation
        }
        .visibility(.ownProcess)
    }
}

/// A receiver may ask for an admitted image even after the UI has gone
/// away. Until demand this is just a manifest and root, without a task, file
/// handle, decoded image, or deletion lock.
@MainActor final class ArchiveDragPayload {
    let image: ImportedAsset
    let root: URL
    private let key = UUID()
    private let reader: ScreenshotArchiveMedia.DragReader
    private var held: FileHandle?

    init(_ image: ImportedAsset, root: URL, reader: ScreenshotArchiveMedia.DragReader) {
        self.image = image
        self.root = root
        self.reader = reader
    }

    func preserve(_ descriptor: FileHandle) { held = descriptor }

    var value: Data? {
        get async {
            let previous = held
            let result = await reader.read(image, root: root, key: key, held: previous)
            // Deletion may have won the race while our first read was queued.
            if result == nil, previous == nil, let held, !Task.isCancelled {
                return await reader.read(image, root: root, key: key, held: held)
            }
            return result
        }
    }
}

struct ArchiveImageExport: Identifiable, Transferable {
    let id: UUID
    private let name: String
    private let type: UTType
    private let payload: ArchiveDragPayload

    @MainActor static func group(_ images: [ImportedAsset], module: TrayModule, session: UUID) -> [Self] {
        let payloads = module.prepareArchiveDragData(images, session: session)
        guard payloads.count == images.count else { return [] }
        return zip(images, payloads).map { Self($0.0, payload: $0.1) }
    }

    private init(_ image: ImportedAsset, payload: ArchiveDragPayload) {
        self.id = image.id
        self.name = URL(fileURLWithPath: image.fileName).lastPathComponent
        self.type = UTType(mimeType: image.mediaType) ?? .image
        self.payload = payload
    }

    private func original() async throws -> Data {
        guard let data = await payload.value else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { (item: Self) in try await item.original() }
            .exportingCondition { $0.type == .png }
            .suggestedFileName { $0.name }
        DataRepresentation(exportedContentType: .jpeg) { (item: Self) in try await item.original() }
            .exportingCondition { $0.type == .jpeg }
            .suggestedFileName { $0.name }
        DataRepresentation(exportedContentType: .image) { (item: Self) in try await item.original() }
            .exportingCondition { $0.type != .png && $0.type != .jpeg }
            .suggestedFileName { $0.name }
    }
}
