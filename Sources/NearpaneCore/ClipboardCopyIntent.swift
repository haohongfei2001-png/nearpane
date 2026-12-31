import Foundation

/// All asynchronous writers in the process share the order of user gestures.
/// A failed or cancelled newer request still invalidates earlier requests.
public struct ClipboardCopyIntent: Sendable {
    @MainActor private static var latest: [String: UUID] = [:]
    public let id = UUID()
    private let name: String
    private let initialChange: Int

    @MainActor public init(board: String, changeCount: Int) {
        name = board
        initialChange = changeCount
        Self.latest[name] = id
    }

    @MainActor public var isCurrent: Bool { Self.latest[name] == id }

    @MainActor public func cancel() {
        if isCurrent { Self.latest[name] = nil }
    }
}

#if canImport(AppKit)
import AppKit

extension ClipboardCopyIntent {
    public enum Delivery: Equatable { case copied, superseded, unavailable, failed }

    /// A synchronous copy is also a new gesture, even if preparation fails.
    @MainActor public static func writeText(_ text: String, to board: NSPasteboard) -> Bool {
        Self(board: board.name.rawValue, changeCount: board.changeCount)
            .finish(text: text, to: board) == .copied
    }

    @MainActor public func finish(text: String?, to board: NSPasteboard) -> Delivery {
        guard let text, !text.isEmpty else { return finish(writing: nil, to: board) }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { cancel(); return .failed }
        return finish(writing: item, to: board)
    }

    /// Compare against the board at the original click, after all preparation.
    /// Never read, retain or replay the previous user's data.
    @MainActor public func finish(writing writer: (any NSPasteboardWriting)?, to board: NSPasteboard) -> Delivery {
        defer { cancel() }
        guard canDeliver(to: board) else { return .superseded }
        guard let writer else { return .unavailable }
        // writableTypes advertises formats, not completed data. AppKit can
        // report writeObjects as successful even when a promised property
        // list is nil, after taking ownership of the user's previous board.
        // Materialize the new payload only, including image fallbacks, first.
        let item = NSPasteboardItem()
        for type in writer.writableTypes(for: board) {
            guard let value = writer.pasteboardPropertyList(forType: type) else { continue }
            if let bytes = value as? Data {
                _ = item.setData(bytes, forType: type)
            } else if let text = value as? String {
                _ = item.setString(text, forType: type)
            } else {
                _ = item.setPropertyList(value, forType: type)
            }
        }
        guard canDeliver(to: board) else { return .superseded }
        guard !item.types.isEmpty else { return .failed }
        let ownership = board.clearContents()
        guard board.changeCount == ownership else { return .superseded }
        return board.writeObjects([item]) ? .copied : .failed
    }

    @MainActor private func canDeliver(to board: NSPasteboard) -> Bool {
        isCurrent && !Task.isCancelled && board.name.rawValue == name && board.changeCount == initialChange
    }
}
#endif
