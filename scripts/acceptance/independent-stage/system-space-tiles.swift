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
    let protectedTopologyJSON: String?
    @MainActor private static var binding: (display: UUID, home: UInt64, homeUUID: UUID, topology: String)?
    var active: CIRecord? { records.first { $0.id == current } }
    func sameScope(_ other: Self) -> Bool {
        display == other.display && current == other.current && records == other.records &&
            protectedTopologyJSON == other.protectedTopologyJSON
    }
    @MainActor static func bind(home: UInt64, display: UUID?) throws -> UUID {
        guard binding == nil, home > 0 else { throw Refusal("originalDisplayAlreadyBound") }
        let snapshot = try scopedDisplay(home: home, display: display)
        guard let text = snapshot.row["Display Identifier"] as? String, let id = UUID(uuidString: text),
              let rows = snapshot.row["Spaces"] as? [[String: Any]], let record = rows.first(where: { $0["id64"] as? UInt64 == home }),
              let homeUUID = (record["uuid"] as? String).flatMap(UUID.init(uuidString:)) else {
            throw Refusal("originalDisplayTopologyUnavailable")
        }
        binding = (id, home, homeUUID, snapshot.topology)
        return id
    }
    @MainActor static func unbind() { binding = nil }
    @MainActor static func catalogRow() throws -> [String: Any] { try scopedDisplay().row }
    @MainActor static func protectedDisplay(for snapshot: Self) throws -> CGDirectDisplayID? {
        guard let binding else { return nil }
        guard UUID(uuidString: snapshot.display) == binding.display, snapshot.protectedTopologyJSON == binding.topology,
              try scopedDisplay().topology == binding.topology else { throw Refusal("protectedDisplayTopologyChanged") }
        let ids = NSScreen.screens.compactMap { screen -> CGDirectDisplayID? in
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                  UUID(uuidString: CFUUIDCreateString(nil, uuid) as String) == binding.display else { return nil }
            return id
        }
        guard ids.count == 1 else { throw Refusal("originalPhysicalDisplayUnavailable") }
        return ids[0]
    }
    @MainActor private static func scopedDisplay(home: UInt64? = nil, display expected: UUID? = nil) throws
        -> (inventory: [[String: Any]], row: [String: Any], topology: String) {
        guard NPReadOnlySpacesOpen() == 1, let raw = NPReadInventory() as? [[String: Any]], !raw.isEmpty else {
            throw Refusal("rawDisplayInventoryUnavailable")
        }
        let liveScreens = NSScreen.screens
        let physical = liveScreens.compactMap { screen -> [String: Any]? in
            guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
            let box = CGDisplayBounds(number), scale = screen.backingScaleFactor, rotation = CGDisplayRotation(number)
            guard [box.minX, box.minY, box.width, box.height].allSatisfy(\.isFinite),
                  box.width > 0, box.height > 0, scale.isFinite, scale > 0, rotation.isFinite else { return nil }
            return ["display": CFUUIDCreateString(nil, uuid) as String, "bounds": [box.minX, box.minY, box.width, box.height],
                    "scale": scale, "rotation": rotation]
        }.sorted { ($0["display"] as! String) < ($1["display"] as! String) }
        let displayIDs = raw.compactMap { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) }
        let screenIDs = physical.compactMap { ($0["display"] as? String).flatMap(UUID.init(uuidString:)) }
        guard physical.count == liveScreens.count, displayIDs.count == raw.count,
              Set(displayIDs).count == displayIDs.count, Set(screenIDs).count == screenIDs.count,
              Set(displayIDs) == Set(screenIDs) else { throw Refusal("originalPhysicalDisplaysUnavailable") }
        let selected = raw.filter { row in
            if let home {
                return (row["Spaces"] as? [[String: Any]])?.filter {
                    $0["id64"] as? UInt64 == home && $0["type"] as? Int == 0
                }.count == 1
            }
            if let bound = binding?.display { return (row["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) == bound }
            return raw.count == 1 // The disposable CI workspace has no operator-bound home.
        }
        guard selected.count == 1, let row = selected.first,
              let display = row["Display Identifier"] as? String, let displayUUID = UUID(uuidString: display),
              expected == nil || expected == displayUUID, binding == nil || binding?.display == displayUUID,
              let current = row["Current Space"] as? [String: Any], let id = current["id64"] as? UInt64, id > 0,
              let rows = row["Spaces"] as? [[String: Any]], !rows.isEmpty,
              rows.allSatisfy({ ($0["id64"] as? UInt64).map { $0 > 0 } == true && ($0["type"] as? Int).map { $0 >= 0 } == true }),
              Set(rows.compactMap { $0["id64"] as? UInt64 }).count == rows.count,
              let record = rows.first(where: { $0["id64"] as? UInt64 == id }),
              current["type"] == nil || current["type"] as? Int == record["type"] as? Int,
              current["uuid"] == nil || (current["uuid"] as? String).map({ $0 == record["uuid"] as? String }) == true,
              binding.map({ original in rows.contains { item in
                  item["id64"] as? UInt64 == original.home && item["type"] as? Int == 0 &&
                      (item["uuid"] as? String).flatMap(UUID.init(uuidString:)) == original.homeUUID
              } }) != false else {
            throw Refusal("originalDisplayAndHomeUnavailable")
        }
        let others = raw.filter { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) != displayUUID }.compactMap { row -> [String: Any]? in
            guard let id = row["Display Identifier"] as? String, let current = row["Current Space"] as? [String: Any],
                  let active = current["id64"] as? UInt64, active > 0,
                  let spaces = row["Spaces"] as? [[String: Any]], !spaces.isEmpty,
                  spaces.allSatisfy({ ($0["id64"] as? UInt64).map { $0 > 0 } == true &&
                      ($0["type"] as? Int).map { $0 >= 0 } == true }),
                  Set(spaces.compactMap { $0["id64"] as? UInt64 }).count == spaces.count,
                  let record = spaces.first(where: { $0["id64"] as? UInt64 == active }),
                  current["type"] == nil || current["type"] as? Int == record["type"] as? Int,
                  current["uuid"] == nil || (current["uuid"] as? String).map({ $0 == record["uuid"] as? String }) == true else { return nil }
            return ["display": id, "current": current.filter { ["id64", "uuid", "type"].contains($0.key) },
                    "spaces": spaces.map { $0.filter { ["id64", "uuid", "type"].contains($0.key) } }]
        }.sorted { ($0["display"] as! String) < ($1["display"] as! String) }
        guard others.count == raw.count - 1 else { throw Refusal("otherDisplayTopologyUnavailable") }
        let topology = String(decoding: try JSONSerialization.data(withJSONObject: ["screens": physical, "otherDisplays": others],
                                                                   options: [.sortedKeys]), as: UTF8.self)
        guard binding == nil || binding?.topology == topology else { throw Refusal("protectedDisplayTopologyChanged") }
        return (raw, row, topology)
    }
    @MainActor static func read() throws -> Self {
        let scope = try scopedDisplay()
        guard let display = scope.row["Display Identifier"] as? String,
              let current = scope.row["Current Space"] as? [String: Any], let id = current["id64"] as? UInt64,
              let rows = scope.row["Spaces"] as? [[String: Any]], rows.count <= 32 else {
            throw Refusal("rawSpaceRecordShapeUnavailable")
        }
        let records = try rows.map { row -> CIRecord in
            guard let number = row["id64"] as? UInt64, number > 0, let kind = row["type"] as? Int,
                  let uuid = row["uuid"] as? String else { throw Refusal("rawSpaceRecordShapeUnavailable") }
            return .init(id: number, type: kind, uuid: uuid)
        }
        guard Set(records.map(\.id)).count == records.count,
              let active = records.first(where: { $0.id == id }),
              current["type"] == nil || current["type"] as? Int == active.type,
              current["uuid"] == nil || current["uuid"] as? String == active.uuid else {
            throw Refusal("currentRecordDisagreesWithRawInventory")
        }
        let data = try JSONSerialization.data(withJSONObject: scope.inventory, options: [.sortedKeys])
        return .init(display: display, current: id, records: records, rawInventoryJSON: String(decoding: data, as: UTF8.self),
                     protectedTopologyJSON: scope.topology)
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
    @MainActor init(_ snapshot: CISnapshot) throws {
        let protectedDisplay = try CISnapshot.protectedDisplay(for: snapshot)
        guard let display = UUID(uuidString: snapshot.display),
              let bar = try secondarySpacesBar(display, currentDisplay: true, protectedDisplay: protectedDisplay),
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
