import AppKit
import ImageIO
import RiftletCore
import UniformTypeIdentifiers

/// NSImage can re-encode PNG and omit JPEG. Offer the verified original
/// first, on the same item as AppKit's native representations.
private final class ArchiveImageWriter: NSObject, NSPasteboardWriting {
    let image: NSImage
    let original: Data
    let type: NSPasteboard.PasteboardType

    init?(image: NSImage, original: Data) {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              identifier == UTType.png.identifier || identifier == UTType.jpeg.identifier else { return nil }
        self.type = .init(identifier)
        self.image = image
        self.original = original
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [type] + image.writableTypes(for: pasteboard).filter { $0 != type }
    }

    func pasteboardPropertyList(forType requested: NSPasteboard.PasteboardType) -> Any? {
        if requested == type { return original }
        return image.pasteboardPropertyList(forType: requested)
    }
}

/// Reserve the user's click before launching any asynchronous work. Another
/// Nearpane copy wins even if it fails. An external copy wins via changeCount.
@MainActor final class ArchiveCopyRequest {
    private static var latest: [NSPasteboard.Name: UUID] = [:]
    let id = UUID()
    let board: NSPasteboard
    private let previousChange: Int
    private(set) var superseded = false

    init(_ board: NSPasteboard) {
        self.board = board
        previousChange = board.changeCount
        Self.latest[board.name] = id
    }

    func commit(_ bytes: Data?) -> Bool {
        let image = bytes.flatMap { NSImage(data: $0) }
        let current = Self.latest[board.name] == id
        if current { Self.latest[board.name] = nil }
        superseded = !current || board.changeCount != previousChange || Task.isCancelled
        guard !superseded, let image, let bytes else { return false }
        let writer: NSPasteboardWriting = ArchiveImageWriter(image: image, original: bytes) ?? image
        board.clearContents()
        return board.writeObjects([writer])
    }
}

extension TrayModule {
    /// Copy and drag always use the full original, never the grid thumbnail.
    @discardableResult func copyArchiveImage(_ asset: ImportedAsset, session: UUID,
                                            pasteboard: NSPasteboard = .general) async -> Bool {
        await copyArchiveImage(asset, session: session, request: ArchiveCopyRequest(pasteboard))
    }

    @discardableResult func copyArchiveImage(_ asset: ImportedAsset, session: UUID,
                                            request: ArchiveCopyRequest) async -> Bool {
        request.commit(await archiveOriginalData(asset, session: session))
    }

    func archiveDragProvider(_ asset: ImportedAsset, session: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = URL(fileURLWithPath: asset.fileName).lastPathComponent
        let type = UTType(mimeType: asset.mediaType) ?? .image
        let payload = prepareArchiveDragData([asset], session: session).first
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            let progress = Progress(totalUnitCount: 1)
            progress.isCancellable = true
            let delivery = Task { @MainActor in
                defer {
                    progress.cancellationHandler = nil
                    progress.completedUnitCount = 1
                }
                let result = await payload?.value
                guard !Task.isCancelled else { completion(nil, CancellationError()); return }
                guard let data = result else {
                    completion(nil, CocoaError(.fileReadCorruptFile)); return
                }
                // The manifest already identifies the original format. Passing it
                // through avoids decoding/re-encoding a large capture on the UI actor.
                completion(data, nil)
            }
            progress.cancellationHandler = { delivery.cancel() }
            return progress
        }
        return provider
    }
}
