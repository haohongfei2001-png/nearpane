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

    /// Call exactly once, including on failure. The actual write must occur
    /// in the same synchronous MainActor turn, without yielding after this.
    @discardableResult @MainActor public func finish(changeCount: Int) -> Bool {
        guard isCurrent else { return false }
        Self.latest[name] = nil
        return initialChange == changeCount && !Task.isCancelled
    }
}

#if canImport(AppKit)
import AppKit

extension ClipboardCopyIntent {
    /// Materialize the new representation before taking ownership. Never fetch,
    /// retain or replay the previous user's data to simulate a rollback.
    @MainActor public static func writeText(_ text: String, to board: NSPasteboard) -> Bool {
        guard !text.isEmpty else { return false }
        let expected = board.changeCount
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return false }
        return publish(item, to: board, expected: expected)
    }

    @MainActor public static func publish(_ writer: any NSPasteboardWriting, to board: NSPasteboard,
                                          expected: Int) -> Bool {
        guard !writer.writableTypes(for: board).isEmpty, !Task.isCancelled,
              board.changeCount == expected else { return false }
        let ownership = board.clearContents()
        guard board.changeCount == ownership else { return false }
        return board.writeObjects([writer])
    }
}
#endif
