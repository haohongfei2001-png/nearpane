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
