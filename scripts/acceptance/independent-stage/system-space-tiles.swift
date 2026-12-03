// Read-only bindings shared by the disposable workspace driver and the Split View controller.
import AppKit
import ApplicationServices

struct CIRecord: Codable, Equatable {
    let id: UInt64, type: Int, uuid: String
    var hasUUID: Bool {
        guard let value = UUID(uuidString: uuid) else { return false }
        return value.uuidString != "00000000-0000-0000-0000-000000000000"
    }
}
struct CISnapshot: Codable {
    let display: String, current: UInt64, records: [CIRecord], rawInventoryJSON: String
    var active: CIRecord? { records.first { $0.id == current } }
    func sameScope(_ other: Self) -> Bool {
        display == other.display && current == other.current && records == other.records
    }
    @MainActor static func read() throws -> Self {
        guard NPReadOnlySpacesOpen() == 1, let raw = NPReadInventory() as? [[String: Any]], raw.count == 1,
              let display = raw[0]["Display Identifier"] as? String, UUID(uuidString: display) != nil,
              let current = raw[0]["Current Space"] as? [String: Any], let id = current["id64"] as? UInt64,
              let rows = raw[0]["Spaces"] as? [[String: Any]], !rows.isEmpty, rows.count <= 32,
              NSScreen.screens.count == 1, let screen = NSScreen.screens.first,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
              let screenUUID = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              UUID(uuidString: CFUUIDCreateString(nil, screenUUID) as String) == UUID(uuidString: display)
        else { throw Refusal("singleDisplayRawInventoryUnavailable") }
        let records = try rows.map { row -> CIRecord in
            guard let number = row["id64"] as? UInt64, number > 0, let kind = row["type"] as? Int,
                  let uuid = row["uuid"] as? String else { throw Refusal("rawSpaceRecordShapeUnavailable") }
            return .init(id: number, type: kind, uuid: uuid)
        }
        guard Set(records.map(\.id)).count == records.count,
              let active = records.first(where: { $0.id == id }), current["type"] as? Int == active.type,
              current["uuid"] as? String == active.uuid else { throw Refusal("currentRecordDisagreesWithRawInventory") }
        let data = try JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])
        return .init(display: display, current: id, records: records, rawInventoryJSON: String(decoding: data, as: UTF8.self))
    }
}
private func controlFrame(_ element: AXUIElement) -> CGRect? {
    guard let p = attr(element, kAXPositionAttribute), let s = attr(element, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
          [point.x, point.y, size.width, size.height].allSatisfy(\.isFinite), size.width > 0, size.height > 0 else { return nil }
    return CGRect(origin: point, size: size)
}
private func belongs(_ child: AXUIElement, to parent: AXUIElement, owner: pid_t) -> Bool {
    var next: AXUIElement? = child
    for _ in 0..<12 {
        var pid: pid_t = 0
        guard let element = next, AXUIElementGetPid(element, &pid) == .success, pid == owner else { return false }
        if CFEqual(element, parent) { return true }
        guard let raw = attr(element, kAXParentAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return false }
        next = (raw as! AXUIElement)
    }
    return false
}
func controlHit(_ point: CGPoint, tile: AXUIElement, owner: pid_t, body: Bool) -> Bool {
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
          let hit, belongs(hit, to: tile, owner: owner) else { return false }
    if !body { return true }
    let role = attr(hit, kAXRoleAttribute) as? String
    return (CFEqual(hit, tile) && role == kAXButtonRole) ||
        (role == kAXImageRole && attr(hit, kAXParentAttribute).map { CFEqual($0, tile) } == true)
}
struct CITiles {
    let bar: SecondarySpacesBar, elements: [AXUIElement], frame: CGRect
    init(_ snapshot: CISnapshot) throws {
        guard let display = UUID(uuidString: snapshot.display),
              let bar = try secondarySpacesBar(display, currentDisplay: true),
              let list = try children(bar.spaces, named: "mc.spaces.list").only,
              let items = attr(list, kAXChildrenAttribute) as? [AXUIElement], items.count == snapshot.records.count,
              let frame = controlFrame(list), CGDisplayBounds(bar.side).contains(frame), Set(items).count == items.count,
              items.allSatisfy({ belongs($0, to: list, owner: bar.owner.pid) && attr($0, kAXRoleAttribute) as? String == kAXButtonRole })
        else { throw Refusal("systemTilesDoNotMatchRawInventoryOrder") }
        try bar.verify(list)
        let frames = items.compactMap(controlFrame)
        // Collapsed Mission Control can keep expanded logical thumbnail frames
        // outside its short list. They cannot invalidate a semantic Add press.
        // Compare visual order only when every reported frame is actually within
        // the list; pointer selection below still requires an exact retained hit.
        if frames.count == items.count && frames.allSatisfy(frame.contains) {
            guard zip(frames, frames.dropFirst()).allSatisfy({ $0.midX < $1.midX }) else {
                throw Refusal("systemTileGeometryOrderChanged")
            }
        }
        self.bar = bar; elements = items; self.frame = frame
    }
    func sameObjects(_ other: Self) -> Bool {
        bar.dock == other.bar.dock && bar.owner == other.bar.owner && CFEqual(bar.add, other.bar.add) &&
            elements.count == other.elements.count && zip(elements, other.elements).allSatisfy { CFEqual($0, $1) }
    }
    func point(_ index: Int, body: Bool) -> CGPoint? {
        let tile = elements[index], owner = bar.owner.pid
        if body && frame.height < 48 { return nil }
        if let bounds = controlFrame(tile), frame.contains(bounds) {
            for fraction: CGFloat in [0.53, 0.61, 0.45] {
                let point = CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * fraction)
                if controlHit(point, tile: tile, owner: owner, body: body) { return point }
            }
        }
        // Read-only hit probes are confined to the actual signed strip. A point
        // is never clicked unless it resolves this exact retained button/image.
        let until = ProcessInfo.processInfo.systemUptime + 0.45
        for x in stride(from: frame.minX + 3, through: frame.maxX - 3, by: 6) {
            guard ProcessInfo.processInfo.systemUptime < until else { break }
            let point = CGPoint(x: x, y: frame.midY)
            if controlHit(point, tile: tile, owner: owner, body: body) { return point }
        }
        return nil
    }
}
extension Array { var only: Element? { count == 1 ? first : nil } }

