import Foundation
import CoreFoundation
import CoreGraphics
import NearpaneCore
import WindowGeometryCore

/// Presentation-only completeness of the original public on-screen enumeration.
/// It runs before the work-window owner/AX filters and never reads a window title.
struct EmptyDesktopPresentationInventory: Equatable {
    private struct Surface: Equatable {
        let number: UInt32
        let pid: Int32
        let layer: Int
        let alpha: Double
        let frame: Rect
    }
    private let surfaces: [Surface]

    init?(rows: [[String: Any]]) {
        guard rows.count <= 16_384 else { return nil }
        var result = [Surface](), seen = Set<UInt32>()
        for row in rows {
            guard let numberValue = SpaceInventory.integer(row[kCGWindowNumber as String]),
                  let number = UInt32(numberValue.stringValue), number > 0, seen.insert(number).inserted,
                  let pidValue = SpaceInventory.integer(row[kCGWindowOwnerPID as String]),
                  let pid = Int32(pidValue.stringValue), pid > 0,
                  let layerValue = SpaceInventory.integer(row[kCGWindowLayer as String]),
                  let layer = Int(layerValue.stringValue),
                  let alpha = row[kCGWindowAlpha as String] as? NSNumber,
                  CFGetTypeID(alpha) != CFBooleanGetTypeID(), alpha.doubleValue.isFinite,
                  (0...1).contains(alpha.doubleValue),
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            let frame = Rect(rect.minX, rect.minY, rect.width, rect.height)
            guard frame.isValid else { return nil }
            // The query itself is .optionOnScreenOnly. This optional dictionary
            // key may be absent, but a contradictory/ill-typed value is not proof.
            if let value = row[kCGWindowIsOnscreen as String] {
                guard CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(),
                      (value as? NSNumber)?.boolValue == true else { return nil }
            }
            result.append(.init(number: number, pid: pid, layer: layer, alpha: alpha.doubleValue, frame: frame))
        }
        surfaces = result
    }

    func emptyDisplays(comparedTo later: Self?, displays: [DisplayObservation],
                       parentPID: Int32, toolWindows: Set<UInt32>) -> [String] {
        guard let later, self == later else { return [] }
        return displays.compactMap { display in
            guard display.frame.geometry.isValid, let usable = display.usable, usable.geometry.isValid else { return nil }
            let area = Rect(display.frame.x + usable.x, display.frame.y + usable.y, usable.width, usable.height)
            let occupied = surfaces.contains { surface in
                guard surface.alpha > 0 else { return false }
                if surface.layer == 0 {
                    // Includes accessory/unknown apps and this Host's management
                    // window. AX=nil and an omitted bundle ID cannot erase a candidate.
                    return surface.frame.intersection(display.frame.geometry) != nil
                }
                // Only exact auxiliary panels supplied by the same live parent
                // may be removed. A number from another owner never matches.
                if surface.layer > 0, surface.pid == parentPID, toolWindows.contains(surface.number) { return false }
                // A full-size nonstandard/high-level surface also blocks an empty
                // claim. Geometry vetoes; it never positively identifies fullscreen.
                guard let covered = surface.frame.intersection(area) else { return false }
                return covered.componentError(from: area) <= 2
            }
            return occupied ? nil : display.id
        }
    }
}
