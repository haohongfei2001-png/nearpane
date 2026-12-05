import Foundation

/// Every completed physical press is a new intent. Only its matching mouse-up
/// can finish it; a drag, cancellation or duplicate mouse-up cannot attach.
struct TrayPointerSelection {
    private var heldID: UUID?
    var isHolding: Bool { heldID != nil }

    mutating func begin(assetID: UUID) -> Bool {
        guard heldID == nil else { return false }
        heldID = assetID
        return true
    }

    mutating func end(inside: Bool) -> UUID? {
        defer { heldID = nil }
        return inside ? heldID : nil
    }

    mutating func cancel() { heldID = nil }
}
