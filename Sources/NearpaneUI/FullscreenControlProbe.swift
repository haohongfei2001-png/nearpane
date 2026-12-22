import AppKit
import ApplicationServices
import NearpaneCore

/// Accessibility uses the upper left of the menu-bar display as its origin.
/// Work in logical points throughout, including on mixed-scale desktops.
struct FullscreenControlProbe: Equatable, Sendable {
    let display: String
    let generation: UUID
    let pid: pid_t
    let desktopTop: CGFloat
    let side: SurfaceEdge

    /// Split View's presentation witness is deliberately stable by window
    /// number. The app underneath an edge may be the other half of the split.
    /// Resolve its PID for this read only, never for focus or window actions.
    static func edgeOwner(in windows: [WindowObservation], display: String, left: Bool,
                          witness: ManagedWindowID) -> pid_t {
        var matched = false
        var best: (distance: Double, order: Int, pid: pid_t)?
        for window in windows {
            guard window.displayID == display,
                  window.confidence == .geometryOnly || window.confidence == .corroboratedMetadata,
                  let item = window.metadata, item.fullScreen == true, item.minimized == false,
                  item.onActiveDesktop != false, item.presentation == .confirmed,
                  item.axStandardWindowNumber == item.number, item.pid > 0,
                  let launch = item.launchMicroseconds, launch > 0, let element = item.element else { continue }
            if item.number == witness.number && item.pid == witness.pid &&
                launch == witness.launch && element == witness.element { matched = true }
            let distance = left ? item.globalFrame.x : -(item.globalFrame.x + item.globalFrame.width)
            if let best, (best.distance, best.order) <= (distance, item.frontToBack) { continue }
            best = (distance, item.frontToBack, item.pid)
        }
        return matched ? (best?.pid ?? witness.pid) : witness.pid
    }

    /// Look only under the rail and close to its preferred position. Retaining
    /// that original footprint avoids forgetting a control as soon as we move.
    func samples(anchor: CGRect, rail: CGRect) -> [CGPoint] {
        var result = [CGPoint]()
        for area in [rail, anchor] where !area.isEmpty {
            guard area.minX.isFinite, area.maxX.isFinite, area.minY.isFinite,
                  area.maxY.isFinite, desktopTop.isFinite else { continue }
            // Up to four 60 pt steps plus the outer rim. Keep both axes
            // below 20 pt between samples, including on a 248 pt rail.
            // Three columns x thirteen rows stays within the 40-hit budget.
            let rows = Int(min(13, max(1, ceil(area.height / 19.5))))
            for row in 0..<rows {
                let y = desktopTop - area.maxY + (CGFloat(row) + 0.5) * area.height / CGFloat(rows)
                for ratio: CGFloat in [0.5, 0.22, 0.78] {
                    let p = CGPoint(x: area.minX + ratio * area.width, y: y)
                    if !result.contains(where: { abs($0.x - p.x) < 2 && abs($0.y - p.y) < 8 }) {
                        result.append(p)
                        if result.count == 40 { return result }
                    }
                }
            }
        }
        return result
    }

    /// A generic window, web area, list row or scroll container is not a
    /// button. Broad backgrounds must not cause the rail to chase its tail.
    func obstruction(role: String, frame: CGRect, at point: CGPoint) -> SurfaceRect? {
        switch role {
        case "AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton",
             "AXComboBox", "AXSwitch", "AXSlider", "AXLink", kAXToolbarRole, "AXTextField",
             "AXIncrementor", "AXDisclosureTriangle", "AXColorWell", "AXTab", "AXSearchField":
            break
        default: return nil
        }
        guard frame.minX.isFinite, frame.maxX.isFinite, frame.minY.isFinite,
              frame.maxY.isFinite, frame.width >= 4, frame.height >= 4,
              frame.height <= 120, frame.contains(point) else { return nil }
        let padded = frame.insetBy(dx: -6, dy: -6).integral
        return .init(x: padded.minX, y: desktopTop - padded.maxY,
                     width: padded.width, height: padded.height)
    }

    /// Query the owning application, never the system-wide topmost element
    /// (which would be our own rail). No tree walk, labels, text, images,
    /// actions, permission requests, or retained foreign objects.
    func read(anchor: CGRect, rail: CGRect) -> [SurfaceRect]? {
        guard pid > 0, pid != getpid(), !Task.isCancelled, AXIsProcessTrusted() else { return [] }
        let root = AXUIElementCreateApplication(pid)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.075
        func withinBudget(_ element: AXUIElement) -> Bool {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            return !Task.isCancelled && remaining > 0.001 &&
                AXUIElementSetMessagingTimeout(element, Float(min(0.025, remaining))) == .success
        }
        let keys = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute]
        var seen = [AXUIElement]()
        var result = [SurfaceRect]()
        for point in samples(anchor: anchor, rail: rail) {
            guard withinBudget(root) else { return result.isEmpty ? nil : result }
            var hit: AXUIElement?
            let status = AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit)
            if status == .cannotComplete { return result.isEmpty ? nil : result }
            guard status == .success, let hit, !seen.contains(where: { CFEqual($0, hit) }) else { continue }
            seen.append(hit)
            var owner: pid_t = 0
            var raw: CFArray?
            guard AXUIElementGetPid(hit, &owner) == .success, owner == pid, withinBudget(hit),
                  AXUIElementCopyMultipleAttributeValues(hit, keys as CFArray, [], &raw) == .success,
                  let values = raw as? [AnyObject], values.count == keys.count,
                  let role = values[0] as? String, values[3] as? Bool != false,
                  CFGetTypeID(values[1]) == AXValueGetTypeID(),
                  CFGetTypeID(values[2]) == AXValueGetTypeID() else { continue }
            var position = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(values[1] as! AXValue, .cgPoint, &position),
                  AXValueGetValue(values[2] as! AXValue, .cgSize, &size),
                  let obstacle = obstruction(role: role, frame: CGRect(origin: position, size: size),
                                             at: point), !result.contains(obstacle) else { continue }
            result.append(obstacle)
        }
        return result
    }
}

/// The existing fullscreen lifecycle owns this cache. A late background
/// read is invalid as soon as the owner, display, edge or session changes.
@MainActor final class FullscreenControlMonitor {
    private(set) var probe: FullscreenControlProbe?
    private var anchor: CGRect?
    private var read: Task<[SurfaceRect]?, Never>?
    private var nextRead: TimeInterval = 0
    private var previousMiss = false
    private(set) var controls = [SurfaceRect]()

    func reset(to next: FullscreenControlProbe? = nil) {
        guard probe != next else { return }
        read?.cancel()
        read = nil
        probe = next
        anchor = nil
        controls = []
        nextRead = 0
        previousMiss = false
    }

    @discardableResult
    func sample(rail: CGRect, now: TimeInterval = ProcessInfo.processInfo.systemUptime,
                reader: @escaping @Sendable (FullscreenControlProbe, CGRect, CGRect) -> [SurfaceRect]? = {
                    $0.read(anchor: $1, rail: $2)
                },
                valid: @escaping @MainActor () -> Bool,
                changed: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard let probe, !rail.isEmpty, read == nil, now >= nextRead else { return nil }
        let initialRead = anchor == nil
        if initialRead { anchor = rail }
        let initial = anchor ?? rail
        nextRead = now + 0.95
        let task = Task.detached(priority: .utility) { reader(probe, initial, rail) }
        read = task
        return Task { [weak self] in
            let result = await task.value
            guard let self, !task.isCancelled, self.probe == probe else { return }
            read = nil
            guard valid(), let result else { return }
            if initialRead && result.isEmpty { nextRead = now + 0.20 }
            // A momentary AX gap while changing tabs must not cause a jump.
            if result.isEmpty && !controls.isEmpty && !previousMiss {
                previousMiss = true
                return
            }
            previousMiss = false
            // Moving off a button also moves it outside our sampling grid.
            // During a chain of moves keep earlier, now out-of-view blockers
            // until the current rail is clear. The 40th hit alone cannot
            // cover the old footprint of a four-key rail.
            func underRail(_ control: SurfaceRect) -> Bool {
                let frame = CGRect(x: control.x, y: control.y, width: control.width, height: control.height)
                return !rail.intersection(frame).isEmpty
            }
            var obstacles = result
            if result.contains(where: underRail) {
                for prior in controls where obstacles.count < 40 && !underRail(prior) && !obstacles.contains(prior) {
                    obstacles.append(prior)
                }
            }
            if obstacles != controls { controls = obstacles; changed() }
        }
    }
}
