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
        let sharing: Int?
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
            let sharing = SpaceInventory.integer(row[kCGWindowSharingState as String]).flatMap { Int($0.stringValue) }
            result.append(.init(number: number, pid: pid, layer: layer, alpha: alpha.doubleValue, frame: frame, sharing: sharing))
        }
        surfaces = result
    }

    func emptyDisplays(comparedTo later: Self?, displays: [DisplayObservation],
                       parentPID: Int32, toolWindows: Set<UInt32>,
                       screenshotOwner: ScreenshotPresentationOwner? = nil,
                       dockOwner: DockPresentationOwner? = nil) -> [String] {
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
                if isNoninteractiveScreenshot(surface, displays: displays, owner: screenshotOwner) { return false }
                if isOrdinaryDockCanvas(surface, displays: displays, owner: dockOwner) { return false }
                // A full-size nonstandard/high-level surface also blocks an empty
                // claim. Geometry vetoes; it never positively identifies fullscreen.
                guard let covered = surface.frame.intersection(area) else { return false }
                return covered.componentError(from: area) <= 2
            }
            return occupied ? nil : display.id
        }
    }

    private func isNoninteractiveScreenshot(_ surface: Surface, displays: [DisplayObservation],
                                            owner: ScreenshotPresentationOwner?) -> Bool {
        guard let owner, surface.pid == owner.image.pid, surface.alpha == 1,
              surface.sharing == 1, // kCGWindowSharingReadOnly; missing/protected states are not this observed plane.
              surface.layer == Int(CGWindowLevelForKey(.mainMenuWindow)) else { return false }
        let intersected = displays.filter { surface.frame.intersection($0.frame.geometry) != nil }
        // One physical, nonmirrored display only; an ordinary window, region
        // selector, spanning overlay, or unknown level keeps the original veto.
        return intersected.count == 1 && intersected[0].frame.geometry == surface.frame
    }

    private func isOrdinaryDockCanvas(_ surface: Surface, displays: [DisplayObservation],
                                     owner: DockPresentationOwner?) -> Bool {
        guard let owner, surface.pid == owner.image.pid, surface.alpha == 1, surface.sharing == 1,
              surface.layer == Int(CGWindowLevelForKey(.dockWindow)) else { return false }
        let intersected = displays.filter { surface.frame.intersection($0.frame.geometry) != nil }
        return intersected.count == 1 && intersected[0].frame.geometry == surface.frame
    }
}

#if DEBUG
extension EmptyDesktopPresentationInventory {
    /// Inspects the exact lists already read by the production path. No additional
    /// WindowServer read, window content, or diagnostic fact participates in proof.
    static func diagnoseRead(_ read: String, rows: [[String: Any]], inventory: Self?,
                             into diagnostic: inout EmptyDesktopReadDiagnostic) {
        diagnostic.reasons[read + ".rowCount"] = String(rows.count)
        guard inventory == nil else { diagnostic.reasons[read + ".status"] = "complete"; return }
        if rows.count > 16_384 { diagnostic.reasons[read + ".status"] = "rawRowLimit"; return }
        var seen = Set<UInt32>()
        for (index, row) in rows.enumerated() {
            let number = SpaceInventory.integer(row[kCGWindowNumber as String]).flatMap { UInt32($0.stringValue) }
            let invalid = Self(rows: [row]) == nil
            let duplicate = number.map { !seen.insert($0).inserted } ?? false
            guard invalid || duplicate else { continue }
            let reason = duplicate ? "duplicateWindowNumber" : "invalidRequiredWindowMetadata"
            diagnostic.reasons[read + ".status"] = reason
            diagnostic.reasons[read + ".invalidIndex"] = String(index)
            let keys = [kCGWindowNumber, kCGWindowOwnerPID, kCGWindowLayer, kCGWindowAlpha, kCGWindowBounds, kCGWindowIsOnscreen]
            for key in keys {
                let name = key as String
                if let raw = row[name] {
                    diagnostic.reasons[read + ".invalidType." + name] = String(CFGetTypeID(raw as CFTypeRef))
                } else { diagnostic.reasons[read + ".invalidType." + name] = "missing" }
            }
            let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue
            let rect = (row[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            let finiteFrame = rect.flatMap { rect -> SurfaceRect? in
                guard [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) else { return nil }
                return .init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
            }
            diagnostic.append(.init(read: read, reason: reason, index: index, number: number,
                pid: SpaceInventory.integer(row[kCGWindowOwnerPID as String]).flatMap { Int32($0.stringValue) },
                layer: SpaceInventory.integer(row[kCGWindowLayer as String]).flatMap { Int($0.stringValue) },
                alpha: alpha?.isFinite == true ? alpha : nil, frame: finiteFrame))
            return
        }
        diagnostic.reasons[read + ".status"] = "excludedOrUnavailableInventory"
    }

    func diagnoseComparison(comparedTo later: Self?, displays: [DisplayObservation], parentPID: Int32,
                            toolWindows: Set<UInt32>, screenshotOwner: ScreenshotPresentationOwner? = nil,
                            dockOwner: DockPresentationOwner? = nil,
                            into diagnostic: inout EmptyDesktopReadDiagnostic) {
        guard let later else { diagnostic.reasons["comparison"] = "secondInventoryUnavailable"; return }
        func record(_ surface: Surface, read: String, reason: String, index: Int, display: String? = nil) {
            diagnostic.append(.init(read: read, reason: reason, displayID: display, index: index,
                number: surface.number, pid: surface.pid, layer: surface.layer, alpha: surface.alpha,
                frame: .init(surface.frame), sharing: surface.sharing))
        }
        guard self == later else {
            diagnostic.reasons["comparison"] = "rawInventoriesDiffer"
            for index in 0..<max(surfaces.count, later.surfaces.count) {
                let a = surfaces.indices.contains(index) ? surfaces[index] : nil
                let b = later.surfaces.indices.contains(index) ? later.surfaces[index] : nil
                guard a != b else { continue }
                if let a { record(a, read: "first", reason: "changedRawRow", index: index) }
                if let b { record(b, read: "second", reason: "changedRawRow", index: index) }
            }
            return
        }
        diagnostic.reasons["comparison"] = "rawInventoriesMatch"
        var blockers = 0
        for display in displays {
            guard display.frame.geometry.isValid, let usable = display.usable, usable.geometry.isValid else {
                diagnostic.reasons["display." + display.id] = "invalidUsableGeometry"; continue
            }
            let area = Rect(display.frame.x + usable.x, display.frame.y + usable.y, usable.width, usable.height)
            for (index, surface) in surfaces.enumerated() where surface.alpha > 0 {
                let reason: String
                if surface.layer == 0 {
                    guard surface.frame.intersection(display.frame.geometry) != nil else { continue }
                    reason = "intersectingLayerZero"
                } else {
                    if surface.layer > 0, surface.pid == parentPID, toolWindows.contains(surface.number) { continue }
                    if isNoninteractiveScreenshot(surface, displays: displays, owner: screenshotOwner) {
                        if surface.frame == display.frame.geometry {
                            record(surface, read: "both", reason: "verifiedNoninteractiveAppleScreenshot", index: index, display: display.id)
                        }
                        continue
                    }
                    if isOrdinaryDockCanvas(surface, displays: displays, owner: dockOwner) {
                        if surface.frame == display.frame.geometry {
                            record(surface, read: "both", reason: "verifiedOrdinaryAppleDockCanvas", index: index, display: display.id)
                        }
                        continue
                    }
                    guard let covered = surface.frame.intersection(area), covered.componentError(from: area) <= 2 else { continue }
                    reason = "coveringNonzeroLayer"
                }
                blockers += 1
                record(surface, read: "both", reason: reason, index: index, display: display.id)
            }
        }
        diagnostic.reasons["blockingSurfaceCount"] = String(blockers)
    }
}
#endif
