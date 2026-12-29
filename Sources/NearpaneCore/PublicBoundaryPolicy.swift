import Foundation
import WindowGeometryCore

/// Host-only edge reservation. It does not create groups, tile siblings, switch
/// Spaces, resize fullscreen windows, or depend on a visible module card.
public struct PublicBoundaryReservation: Equatable, Sendable {
    public let displayID: String
    public let screen: SurfaceRect
    public let usable: SurfaceRect
    public let ordinary: SurfaceRect

    /// Native compact rail in Quartz points, independent of the fixed strip.
    public let displacedRail: SurfaceRect?

    public init(displayID: String, screen: SurfaceRect, usable: SurfaceRect, ordinary: SurfaceRect,
                displacedRail: SurfaceRect? = nil) {
        self.displacedRail = displacedRail
        self.displayID = displayID; self.screen = screen; self.usable = usable; self.ordinary = ordinary
    }

    public func overlapsReservedStrip(_ frame: SurfaceRect) -> Bool {
        (ordinary != usable && frame.geometry.intersection(strip.geometry) != nil) ||
            railClearance.map { frame.geometry.intersection($0.geometry) != nil } == true
    }

    fileprivate var railClearance: SurfaceRect? {
        displacedRail.map { SpaceManagementLayout.clearance(around: $0) }
    }

    public var edge: SurfaceEdge {
        if ordinary.x > usable.x + 1 { return .left }
        if ordinary.geometry.maxX < usable.geometry.maxX - 1 { return .right }
        if ordinary.y > usable.y + 1 { return .top }
        return .bottom
    }

    fileprivate var strip: SurfaceRect {
        if ordinary.x > usable.x + 1 {
            return .init(x: usable.x, y: usable.y, width: ordinary.x - usable.x, height: usable.height)
        } else if ordinary.x + ordinary.width < usable.x + usable.width - 1 {
            return .init(x: ordinary.x + ordinary.width, y: usable.y,
                          width: usable.x + usable.width - ordinary.x - ordinary.width, height: usable.height)
        } else if ordinary.y > usable.y + 1 {
            return .init(x: usable.x, y: usable.y, width: usable.width, height: ordinary.y - usable.y)
        } else {
            return .init(x: usable.x, y: ordinary.y + ordinary.height,
                          width: usable.width, height: usable.y + usable.height - ordinary.y - ordinary.height)
        }
    }
}

/// A temporary cross-axis budget, in points, beside ordinary windows.
/// Independent of the current reservation: a successful fit must not
/// immediately expand the workbench and recreate the same conflict.
public struct PublicBoundaryThicknessConstraint: Equatable, Sendable {
    public let displayID: String
    public let screen: SurfaceRect
    public let usable: SurfaceRect
    public let edge: SurfaceEdge
    public fileprivate(set) var maximumThickness: Double

    public init?(reservation: PublicBoundaryReservation, minimumWindowThickness: Double) {
        guard reservation.ordinary != reservation.usable,
              minimumWindowThickness.isFinite, minimumWindowThickness > 1 else { return nil }
        displayID = reservation.displayID; screen = reservation.screen; usable = reservation.usable
        edge = reservation.edge
        let available = edge.isHorizontal ? usable.height : usable.width
        maximumThickness = max(0, floor(available - minimumWindowThickness - DesktopWorkArea.avoidanceClearance))
    }

    public func matches(_ reservation: PublicBoundaryReservation) -> Bool {
        displayID == reservation.displayID && screen == reservation.screen && usable == reservation.usable && edge == reservation.edge
    }
}

/// Live minimum-size evidence, never a recovery record or saved preference.
/// Learn both axes independently from explicit minima or identity-verified
/// readback of an attempted size reduction, never from a failed translation.
public struct PublicBoundaryWindowMinimum: Sendable {
    public private(set) var frame: SurfaceRect

    private struct Floor: Sendable {
        var declared: Double?
        var refused: Double?
        var minimum: Double { max(declared ?? 1, refused ?? 1) }

        mutating func observe(_ size: Double, declared: Double?) {
            if let declared, declared.isFinite, declared >= 0 {
                // Explicitly lifting a declared limit does not invalidate a
                // separately observed refusal. Missing readings retain both.
                self.declared = declared > 0 ? min(size, declared) : nil
            }
            if let value = self.declared { self.declared = min(value, size) }
            if let value = refused { refused = min(value, size) }
        }

        mutating func observeRefusal(previous: Double, target: Double, actual: Double) {
            if target < previous - 1, actual > target + 1, actual <= previous + 1 {
                refused = max(refused ?? 1, actual)
            }
        }
    }

    private var width = Floor()
    private var height = Floor()

    public init(frame: SurfaceRect, declared: SurfaceRect? = nil) {
        self.frame = frame
        observe(frame: frame, declared: declared)
    }

    public var minimum: SurfaceRect { .init(width: width.minimum, height: height.minimum) }

    public func minimumThickness(for edge: SurfaceEdge) -> Double {
        edge.isHorizontal ? height.minimum : width.minimum
    }

    public mutating func observe(frame: SurfaceRect, declared: SurfaceRect?) {
        self.frame = frame
        width.observe(frame.width, declared: declared?.width)
        height.observe(frame.height, declared: declared?.height)
    }

    public mutating func observeRefusal(target: SurfaceRect, actual: SurfaceRect) {
        guard actual.geometry.isValid else { return }
        width.observeRefusal(previous: frame.width, target: target.width, actual: actual.width)
        height.observeRefusal(previous: frame.height, target: target.height, actual: actual.height)
        observe(frame: actual, declared: nil)
    }

    public mutating func retry() { width.refused = nil; height.refused = nil }
}

public enum PublicBoundaryPolicy {
    /// Old compatibility management wrote mode=off on a first ordinary quit as
    /// well as on explicit disable. Only a previous display/session establishes
    /// that an off value followed an actual management choice.
    public static func legacyEnabled(from data: Data) throws -> Bool? {
        guard data.count <= 64 * 1024,
              let values = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let mode = values["mode"] as? String, ["off", "active", "paused"].contains(mode) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if values["pendingStop"] as? String == "disable" { return false }
        if mode == "paused" { return false }
        if mode == "active" { return true }
        if values["display"] as? String != nil || values["session"] as? String != nil { return false }
        return nil
    }

    /// Resolve every display that actually has a docked Host surface. The preferred
    /// display owns the primary panel. Without a presenter, return the configured
    /// docked areas. With live presentation data a secondary needs a real panel;
    /// its default .docked preference alone must not manufacture a blank strip.
    public static func reservations(configuration: HostConfiguration, screens: [ScreenGeometry],
                                    presentationFrames: [String: SurfaceRect]? = nil,
                                    fullscreenDisplays: Set<String> = [],
                                    unavailableDisplays: Set<String> = [],
                                    displacedRails: [String: SurfaceRect] = [:],
                                    splitOnly: Bool = false) throws -> [PublicBoundaryReservation] {
        // Explicit withdrawal is different from a missing transient frame
        // during a capture or Space transition.
        guard !configuration.surfaceHidden, let first = screens.first else { return [] }
        let primaryID = screens.first(where: { $0.id == configuration.preferredDisplayID })?.id ?? first.id
        func quartz(_ rect: SurfaceRect) -> SurfaceRect {
            .init(x: rect.x, y: first.frame.y + first.frame.height - rect.y - rect.height,
                  width: rect.width, height: rect.height)
        }
        // Explicit optional element type keeps the throwing compactMap result unambiguous.
        let resolved: [PublicBoundaryReservation] = try screens.compactMap { selected -> PublicBoundaryReservation? in
            guard !fullscreenDisplays.contains(selected.id), !unavailableDisplays.contains(selected.id) else { return nil }
            let screen = quartz(selected.frame), usable = quartz(selected.visibleFrame)
            let settings = (configuration.displays[selected.id] ?? .init()).applyingWorkbenchVisualPolicy()
            let primary = selected.id == primaryID
            guard primary || settings.placement == .docked else { return nil }
            let edge = settings.edge ?? configuration.edge
            guard screen.geometry.isValid, usable.geometry.isValid,
                  screen.geometry.intersection(usable.geometry) == usable.geometry else { throw WorkspaceFailure.display }
            // A layout-only module has no edge surface. Keep the primary
            // work area for splitting without manufacturing a launch strip.
            if splitOnly {
                guard primary else { return nil }
                return PublicBoundaryReservation(displayID: selected.id, screen: screen, usable: usable, ordinary: usable)
            }
            // Use the inner edge AppKit actually accepted, including any outer
            // inset. The saved normal thickness is only a launch fallback.
            // Changes *along* the edge (scrolling, content height) are immaterial.
            var ordinary = usable
            if let presented = presentationFrames?[selected.id], presented.geometry.isValid,
               let overlap = quartz(presented).geometry.intersection(usable.geometry) {
                let clearance = DesktopWorkArea.avoidanceClearance
                switch edge {
                case .left:
                    ordinary.x = overlap.maxX + clearance
                    ordinary.width = usable.geometry.maxX - ordinary.x
                case .right:
                    ordinary.width = overlap.x - usable.x - clearance
                case .top:
                    ordinary.y = overlap.maxY + clearance
                    ordinary.height = usable.geometry.maxY - ordinary.y
                case .bottom:
                    ordinary.height = overlap.y - usable.y - clearance
                }
            } else if !primary && presentationFrames != nil {
                return nil
            } else if primary && configuration.surfaceMinimized && !edge.isHorizontal {
                // The first AX pass can run before the restored panel is on
                // screen. Avoid reserving a full width then immediately shrinking.
                let depth = WorkbenchViewport.columnWidth + settings.edgeInset(in: usable.width)
                    + DesktopWorkArea.avoidanceClearance
                if edge == .left { ordinary.x += depth }
                ordinary.width -= depth
            } else {
                ordinary = try DesktopWorkArea(display: selected.id, screen: screen, usable: usable,
                    primary: primary, settings: settings, fallbackEdge: configuration.edge).ordinary
            }
            let reserved = ordinary.integralInterior
            guard reserved.geometry.isValid else { throw WorkspaceFailure.minimumSize }
            let rail = displacedRails[selected.id].flatMap { frame -> SurfaceRect? in
                guard edge.isHorizontal, presentationFrames?[selected.id] != nil, frame.geometry.isValid,
                      quartz(frame).geometry.intersection(usable.geometry) != nil else { return nil }
                return quartz(frame)
            }
            return PublicBoundaryReservation(displayID: selected.id, screen: screen, usable: usable,
                                              ordinary: reserved, displacedRail: rail)
        }
        // Screen enumeration order is not a reservation identity. Keep the
        // worker's change comparison deterministic across display reordering.
        return resolved.sorted { $0.displayID < $1.displayID }
    }

    /// Compatibility accessor for callers that need only the preferred display.
    public static func reservation(configuration: HostConfiguration, screens: [ScreenGeometry]) throws -> PublicBoundaryReservation? {
        let firstID = screens.first?.id
        let primaryID = screens.first(where: { $0.id == configuration.preferredDisplayID })?.id ?? firstID
        let values = try reservations(configuration: configuration, screens: screens)
        return values.first(where: { $0.displayID == primaryID }) ?? values.first
    }

    public static func close(_ a: SurfaceRect, _ b: SurfaceRect, tolerance: Double = 1) -> Bool {
        abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance &&
            abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// A legal cross-display window can leave more space on this edge than
    /// a single-display minimum permits. An owned adjustment uses its original
    /// geometry so success alone cannot release and recreate the same budget.
    public static func thicknessConstraint(for frame: SurfaceRect, record: PublicBoundaryRecord?,
                                           reservation: PublicBoundaryReservation, reservations: [PublicBoundaryReservation],
                                           minimumWindowThickness: Double, visibleAreas: [SurfaceRect]) -> PublicBoundaryThicknessConstraint? {
        guard var result = PublicBoundaryThicknessConstraint(reservation: reservation,
                minimumWindowThickness: minimumWindowThickness) else { return nil }
        var basis = record.flatMap { $0.owns(frame) ? $0.original : nil } ?? frame
        let center = WindowGeometryCore.Point(basis.x + basis.width / 2, basis.y + basis.height / 2)
        guard visibleAreas.contains(where: { !$0.geometry.contains(center) && $0.geometry.intersection(basis.geometry) != nil }) else { return result }
        if reservation.overlapsReservedStrip(basis) {
            // A confirmed full-size span also leaves this edge free after
            // translating. Do not collapse the rail on the following tick
            // merely because the minimum exceeded a single display.
            guard let fit = try? correction(basis, reservations: reservations, visibleAreas: visibleAreas),
                  fit.width == basis.width, fit.height == basis.height,
                  ManagedWindowBoundary.fullyVisible(fit, in: visibleAreas),
                  !reservation.overlapsReservedStrip(fit) else { return result }
            basis = fit
        } else if reservations.contains(where: { $0.overlapsReservedStrip(basis) }) {
            // A neighbour may need a vertical move while the window already
            // leaves enough width here (and vice versa). In particular, the
            // journal keeps that original overlap even after a successful move.
            // Only retain this extra budget when the full correction leaves
            // the measured axis intact.
            guard let fit = try? correction(basis, reservations: reservations, visibleAreas: visibleAreas),
                  fit.width == basis.width, fit.height == basis.height,
                  (reservation.edge.isHorizontal ? fit.y == basis.y : fit.x == basis.x)
            else { return result }
        }
        // Public boundary coordinates use the screen's downward y-axis.
        let free: Double
        switch reservation.edge {
        case .left: free = basis.x - reservation.usable.x
        case .right: free = reservation.usable.geometry.maxX - basis.geometry.maxX
        case .top: free = basis.y - reservation.usable.y
        case .bottom: free = reservation.usable.geometry.maxY - basis.geometry.maxY
        }
        result.maximumThickness = max(result.maximumThickness, floor(free - DesktopWorkArea.avoidanceClearance))
        return result
    }

    public static func correction(_ frame: SurfaceRect, reservation: PublicBoundaryReservation,
                                  minimum: SurfaceRect = .init(width: 1, height: 1)) throws -> SurfaceRect? {
        let cx = frame.x + frame.width / 2, cy = frame.y + frame.height / 2
        let centeredHere = cx >= reservation.screen.x && cx < reservation.screen.x + reservation.screen.width &&
            cy >= reservation.screen.y && cy < reservation.screen.y + reservation.screen.height
        guard reservation.overlapsReservedStrip(frame) else { return nil }
        if centeredHere {
            let proposed = try ManagedWindowBoundary.correction(frame: frame, in: reservation.ordinary, minimum: minimum) ?? frame
            guard let clear = reservation.railClearance, proposed.geometry.intersection(clear.geometry) != nil else { return proposed }
            // Keep the full window if any slot can hold it. When a trim is
            // unavoidable retain the most area, then move as little as possible.
            let candidates = SpaceManagementLayout.freeSlots(in: reservation.ordinary, outside: clear)
                .compactMap { slot -> SurfaceRect? in
                    guard slot.width >= minimum.width, slot.height >= minimum.height else { return nil }
                    return try? ManagedWindowBoundary.correction(frame: frame, in: slot, minimum: minimum)
                }
            guard let best = candidates.max(by: { a, b in
                if a.geometry.area != b.geometry.area { return a.geometry.area < b.geometry.area }
                return abs(a.x - frame.x) + abs(a.y - frame.y) > abs(b.x - frame.x) + abs(b.y - frame.y)
            }) else { throw WorkspaceFailure.minimumSize }
            return best
        }
        let strip = frame.geometry.intersection(reservation.strip.geometry) == nil
            ? (reservation.railClearance ?? reservation.strip) : reservation.strip
        // Pull the crossing edge back toward the display holding the centre.
        // The strip's normal can point off the entire desktop, e.g. a short
        // window crossing horizontally into the next screen's top strip.
        let screen = reservation.screen.geometry
        let x: Double? = cx < screen.x ? strip.x - frame.width : (cx >= screen.maxX ? strip.geometry.maxX : nil)
        let y: Double? = cy < screen.y ? strip.y - frame.height : (cy >= screen.maxY ? strip.geometry.maxY : nil)
        if let x, abs(x - frame.x) <= (y.map { abs($0 - frame.y) } ?? .infinity) {
            return .init(x: x, y: frame.y, width: frame.width, height: frame.height)
        }
        guard let y else { throw WorkspaceFailure.invalidLayout }
        return .init(x: frame.x, y: y, width: frame.width, height: frame.height)
    }

    /// Apply all display reservations in sequence. A window spanning displays may
    /// need more than one correction; each move is re-evaluated against the next
    /// display without ever assigning it to a different monitor.
    public static func correction(_ frame: SurfaceRect, reservations: [PublicBoundaryReservation],
                                  minimum: SurfaceRect = .init(width: 1, height: 1),
                                  visibleAreas: [SurfaceRect] = []) throws -> SurfaceRect? {
        let centerX = frame.x + frame.width / 2, centerY = frame.y + frame.height / 2
        func containsCenter(_ reservation: PublicBoundaryReservation) -> Bool {
            centerX >= reservation.screen.x && centerX < reservation.screen.x + reservation.screen.width &&
                centerY >= reservation.screen.y && centerY < reservation.screen.y + reservation.screen.height
        }
        func distanceSquared(_ reservation: PublicBoundaryReservation) -> Double {
            let dx = centerX - (reservation.screen.x + reservation.screen.width / 2)
            let dy = centerY - (reservation.screen.y + reservation.screen.height / 2)
            return dx * dx + dy * dy
        }
        // Process the window's owning display first, then nearby displays whose
        // reserved strips it may span. This makes results independent of screen order.
        let ordered = reservations.sorted { lhs, rhs in
            let leftOwns = containsCenter(lhs), rightOwns = containsCenter(rhs)
            if leftOwns != rightOwns { return leftOwns }
            let leftDistance = distanceSquared(lhs), rightDistance = distanceSquared(rhs)
            if leftDistance != rightDistance { return leftDistance < rightDistance }
            return lhs.displayID < rhs.displayID
        }
        func homeArea() -> SurfaceRect? {
            if let owner = ordered.first(where: containsCenter) { return owner.ordinary }
            if let owner = visibleAreas.first(where: {
                centerX >= $0.x && centerX < $0.geometry.maxX && centerY >= $0.y && centerY < $0.geometry.maxY
            }) {
                return owner
            }
            // The centre can fall in a gap or on a disconnected screen while
            // the title bar still overlaps the reserved edge. Pushing toward
            // that centre would send the last reachable part off the desktop.
            // Use the largest remaining intersection, independent of screen order.
            let survivors = visibleAreas.compactMap { area -> (area: SurfaceRect, overlap: Double)? in
                guard let overlap = area.geometry.intersection(frame.geometry) else { return nil }
                return (area, overlap.area)
            }
            guard let home = survivors.max(by: { a, b in
                if a.overlap != b.overlap { return a.overlap < b.overlap }
                return a.area.x == b.area.x ? a.area.y > b.area.y : a.area.x > b.area.x
            })?.area else { return nil }
            return ordered.first(where: { $0.usable == home })?.ordinary ?? home
        }
        var result = frame
        for reservation in ordered {
            guard reservation.overlapsReservedStrip(result) else { continue }
            // A strip on the owning display is just as local as a strip on
            // its neighbour. Try the smallest translation on the affected
            // axis first, leaving a legitimate cross-screen span untouched.
            let spansDisplays = (ordered.map(\.usable) + visibleAreas).contains { area in
                !area.geometry.contains(.init(centerX, centerY)) &&
                    area.geometry.intersection(frame.geometry) != nil
            }
            if (!containsCenter(reservation) || spansDisplays), let home = homeArea() {
                guard minimum.width.isFinite, minimum.height.isFinite,
                      minimum.width > 0, minimum.height > 0,
                      frame.width >= minimum.width, frame.height >= minimum.height
                else { throw WorkspaceFailure.minimumSize }
                let areas = visibleAreas.isEmpty ? ordered.map(\.usable) : visibleAreas
                // The nearest legal translation is bounded by a strip, an
                // exposed display edge, or the unchanged coordinate. A
                // staggered neighbour may require shifting both axes.
                var xs: Set<Double> = [frame.x], ys: Set<Double> = [frame.y]
                for area in areas where area.geometry.isValid {
                    xs.formUnion([area.x, area.geometry.maxX - frame.width])
                    ys.formUnion([area.y, area.geometry.maxY - frame.height])
                }
                for boundary in ordered {
                    for strip in [boundary.ordinary == boundary.usable ? nil : boundary.strip, boundary.railClearance].compactMap({ $0 }) {
                        xs.formUnion([strip.x - frame.width, strip.geometry.maxX])
                        ys.formUnion([strip.y - frame.height, strip.geometry.maxY])
                    }
                }
                var best: SurfaceRect?
                var distance = Double.infinity
                let rows = ys.sorted()
                for x in xs.sorted() {
                    for y in rows {
                        let shift = abs(x - frame.x) + abs(y - frame.y)
                        guard shift < distance, home.geometry.contains(.init(x + frame.width / 2, y + frame.height / 2))
                        else { continue }
                        let moved = SurfaceRect(x: x, y: y, width: frame.width, height: frame.height)
                        guard ordered.allSatisfy({ !$0.overlapsReservedStrip(moved) }),
                              titleIsReachable(moved, in: areas),
                              ManagedWindowBoundary.fullyVisible(moved, in: areas) else { continue }
                        best = moved
                        distance = shift
                    }
                }
                // The input has positive strip overlap. AX readback
                // tolerance must not discard a valid one-point correction.
                if let best { return best }
                let fit = try ManagedWindowBoundary.correction(frame: frame, in: home, minimum: minimum) ?? frame
                if let owner = ordered.first(where: { $0.ordinary == home && $0.overlapsReservedStrip(fit) }) {
                    return try correction(fit, reservation: owner, minimum: minimum)
                }
                return fit == frame ? nil : fit
            }
            if let next = try correction(result, reservation: reservation, minimum: minimum) {
                result = next
            }
        }
        return result == frame ? nil : result
    }

    private static func titleIsReachable(_ original: SurfaceRect, in usable: [SurfaceRect]) -> Bool {
        // Quartz coordinates start at the top. A visible patch of the bottom
        // of a window on a removed upper monitor is not a reachable title bar.
        // Keep legitimate spans whenever the leading edge remains accessible.
        usable.contains { area in
            guard let common = area.geometry.intersection(original.geometry) else { return false }
            return common.y <= original.y + 1 &&
                common.width >= min(64, original.width) && common.height >= min(48, original.height)
        }
    }

    public static func recoveryTarget(_ original: SurfaceRect, visibleAreas: [SurfaceRect]) -> SurfaceRect? {
        guard original.geometry.isValid else { return nil }
        let usable = visibleAreas.filter { $0.geometry.isValid }
        if titleIsReachable(original, in: usable) { return original }
        // Choose the smallest rescue move on the surviving desktop rather
        // than jumping to the first enumerated display. Prefer fitting the
        // user's full window, especially across different display scales.
        func distance(_ frame: SurfaceRect) -> Double {
            abs(frame.x - original.x) + abs(frame.y - original.y)
        }
        return usable.map { area -> SurfaceRect in
            let width = min(original.width, area.width), height = min(original.height, area.height)
            return .init(x: min(max(original.x, area.x), area.geometry.maxX - width),
                         y: min(max(original.y, area.y), area.geometry.maxY - height), width: width, height: height)
        }.min { a, b in
            if a.geometry.area != b.geometry.area { return a.geometry.area > b.geometry.area }
            if distance(a) != distance(b) { return distance(a) < distance(b) }
            return a.x == b.x ? a.y < b.y : a.x < b.x
        }
    }

    /// Reflow from the user's last layout, never from a previous constrained
    /// width. An owned window can gain space even if its current frame no longer
    /// intersects the strip. A later user edit immediately becomes the input
    /// instead; the AX worker still verifies stability before replacing a record.
    public static func adjustment(_ frame: SurfaceRect, record: PublicBoundaryRecord?,
                                  reservations: [PublicBoundaryReservation], minimum: SurfaceRect,
                                  visibleAreas: [SurfaceRect]) throws -> SurfaceRect? {
        // When the resident display changes, the new one may be fullscreen.
        // An empty reservation set still releases the old ordinary display.
        guard let record, record.owns(frame) else {
            return try correction(frame, reservations: reservations, minimum: minimum, visibleAreas: visibleAreas)
        }
        guard let original = recoveryTarget(record.original, visibleAreas: visibleAreas) else {
            throw WorkspaceFailure.display
        }
        let target = try correction(original, reservations: reservations, minimum: minimum,
                                    visibleAreas: visibleAreas) ?? original
        return close(frame, target) && !reservations.contains { $0.overlapsReservedStrip(frame) } ? nil : target
    }

    /// Reclaiming a left or top strip can grow a window past the far edge
    /// if AX sets its size at the old origin. Move the growing axes first.
    /// The journal must describe exactly the same intermediate frames as AX.
    public static func writePlan(from current: SurfaceRect, to target: SurfaceRect)
        -> (beforeSize: SurfaceRect, frames: [SurfaceRect]) {
        var beforeSize = current
        if target.width > current.width { beforeSize.x = min(current.x, target.x) }
        if target.height > current.height { beforeSize.y = min(current.y, target.y) }
        let afterSize = SurfaceRect(x: beforeSize.x, y: beforeSize.y, width: target.width, height: target.height)
        var frames = [current]
        if beforeSize != current { frames.append(beforeSize) }
        if afterSize != beforeSize { frames.append(afterSize) }
        if target != afterSize { frames.append(target) }
        return (beforeSize, frames)
    }

    /// A completed restoration needs no AX write. The caller must positively
    /// confirm the original AX element is currently an unminimized ordinary window, obtain
    /// each sample from one exact, unique WindowServer row and verify the recorded
    /// application's code identity between the two fresh reads. Unknown fullscreen
    /// state is insufficient: its temporary frame may equal the original geometry.
    public static func recoveryAlreadyCompleted(_ record: PublicBoundaryRecord,
                                               before: PublicBoundaryRecoverySample?, after: PublicBoundaryRecoverySample?,
                                               visibleAreas: [SurfaceRect], ordinaryConfirmed: Bool,
                                               readableAXFrame: SurfaceRect? = nil) -> Bool {
        guard record.valid, ordinaryConfirmed, let before, let after,
              before.pid == record.pid, after.pid == record.pid,
              before.launch == record.launch, after.launch == record.launch,
              before.window == record.window, after.window == record.window,
              before.frame.geometry.isValid, after.frame.geometry.isValid,
              before.frame == after.frame,
              let target = recoveryTarget(record.original, visibleAreas: visibleAreas) else { return false }
        guard close(before.frame, target) else { return false }
        return readableAXFrame.map { $0.geometry.isValid && close($0, target) } ?? true
    }
}

public struct PublicBoundaryRecoverySample: Equatable, Sendable {
    public let pid: Int32
    public let launch: UInt64
    public let window: UInt32
    public let frame: SurfaceRect

    public init(pid: Int32, launch: UInt64, window: UInt32, frame: SurfaceRect) {
        self.pid = pid; self.launch = launch; self.window = window; self.frame = frame
    }
}

/// No window titles or document contents are persisted. Process birth and the
/// WindowServer number prevent a recycled PID from inheriting a recovery record.
public enum PublicBoundaryWindowLookup: Equatable, Sendable {
    case unavailable
    case absent
    case present(owner: Int32)
}

public struct PublicBoundaryRecord: Codable, Equatable, Sendable, Identifiable {
    public let pid: Int32
    public let launch: UInt64
    public let window: UInt32
    public let bundle: String
    public var original: SurfaceRect
    public var applied: SurfaceRect
    public var pendingFrames: [SurfaceRect]
    public var id: String { "\(pid):\(launch):\(window)" }

    public init(pid: Int32, launch: UInt64, window: UInt32, bundle: String,
                original: SurfaceRect, applied: SurfaceRect, pendingFrames: [SurfaceRect] = []) {
        self.pid = pid; self.launch = launch; self.window = window; self.bundle = bundle
        self.original = original; self.applied = applied; self.pendingFrames = pendingFrames
    }

    public func owns(_ current: SurfaceRect) -> Bool {
        PublicBoundaryPolicy.close(current, applied) || pendingFrames.contains { PublicBoundaryPolicy.close(current, $0) }
    }

    /// A minimized AppKit window can disappear from WindowServer while its live
    /// AX window still owns the ordinary restore frame. Absence is closure only
    /// when Accessibility also positively reports the original window gone.
    public func isClosed(_ lookup: PublicBoundaryWindowLookup, accessibilityWindowExists: Bool? = nil) -> Bool {
        switch lookup {
        case .unavailable: false
        case .absent: accessibilityWindowExists == false
        case .present(let owner): owner > 0 && owner != pid && accessibilityWindowExists != true
        }
    }

    public mutating func prepareRecovery(from current: SurfaceRect, to target: SurfaceRect) {
        pendingFrames = PublicBoundaryPolicy.writePlan(from: current, to: target).frames
    }

    public var valid: Bool {
        pid > 0 && launch > 0 && window > 0 && !bundle.isEmpty && bundle.count <= 255 &&
        original.geometry.isValid && applied.geometry.isValid && pendingFrames.count <= 4 &&
        pendingFrames.allSatisfy { $0.geometry.isValid }
    }
}
