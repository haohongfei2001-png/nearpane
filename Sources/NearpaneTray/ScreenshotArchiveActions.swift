import AppKit
import ImageIO
import NearpaneCore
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
    private let intent: ClipboardCopyIntent
    var id: UUID { intent.id }
    let board: NSPasteboard
    private(set) var superseded = false
    private(set) var deliveryFailed = false

    init(_ board: NSPasteboard) {
        self.board = board
        intent = ClipboardCopyIntent(board: board.name.rawValue, changeCount: board.changeCount)
    }

    func commit(_ bytes: Data?) -> Bool {
        let image = bytes.flatMap { NSImage(data: $0) }
        superseded = !intent.finish(changeCount: board.changeCount)
        guard !superseded, let image, let bytes else { return false }
        let writer: NSPasteboardWriting = ArchiveImageWriter(image: image, original: bytes) ?? image
        deliveryFailed = !ClipboardCopyIntent.publish(writer, to: board, expected: board.changeCount)
        return !deliveryFailed
    }

    /// Share the existing copy intent order with image, voice and notebook
    /// copies. Recognition failure, cancellation and a missing result never
    /// clear the clipboard.
    func commitText(_ text: String?) -> Bool {
        superseded = !intent.finish(changeCount: board.changeCount)
        guard !superseded, let text, !text.isEmpty else { return false }
        deliveryFailed = !ClipboardCopyIntent.writeText(text, to: board)
        return !deliveryFailed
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
