import Foundation
import CoreFoundation
import CReadOnlySpaces
import NearpaneCore
import WindowGeometryCore

// P1-B Parsing.swift, with exact integers and a one-to-one scope/display UUID check.
struct SpaceInventory: Equatable {
    let scopes: [ManagedDisplayScope]
    let rawTypes: [String: Int64]
    /// Only numeric, display-local evidence from the live managed Space dictionary is retained.
    struct Tile: Equatable {
        let pid: Int32
        let number: UInt32
        let frame: Rect
    }
    let activeTiles: [String: [Tile]]

    static func tiles(_ space: [String: Any]) -> [Tile]? {
        guard let raw = space["TileLayoutManager"] else { return nil }
        guard let manager = raw as? [String: Any], let rows = manager["TileSpaces"] as? [[String: Any]],
              rows.count == 2 else { return [] }
        var result = [Tile]()
        for row in rows {
            guard let pidNumber = integer(row["pid"]), let pid = Int32(pidNumber.stringValue), pid > 0,
                  let window = integer(row["TileWindowID"]), let number = UInt32(window.stringValue), number > 0,
                  let values = row["TileRect"] as? [String: Any] else { return [] }
            let parts = ["X","Y","Width","Height"].compactMap { key -> Double? in
                guard let n = values[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
                return n.doubleValue
            }
            guard parts.count == 4 else { return [] }
            let frame = Rect(parts[0],parts[1],parts[2],parts[3])
            guard frame.isValid, !result.contains(where: { $0.number == number }) else { return [] }
            result.append(Tile(pid: pid, number: number, frame: frame))
        }
        return result.sorted { $0.number < $1.number }
    }
    var ids: Set<String> { Set(rawTypes.keys) }
    /// A raw ordinary record is eligible for calibration, not proof of a desktop or membership.
    var ordinaryRecordsByDisplay: [String: [String]] {
        Dictionary(uniqueKeysWithValues: scopes.map { scope in
            (scope.displayID, scope.records.map(\.id).filter { rawTypes[$0] == 0 })
        })
    }

    static func integer(_ raw: Any?) -> NSNumber? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        // NSNumber's integer encodings are one byte (c,s,i,l,q and their
        // unsigned counterparts). Do not allocate a String per window per pass.
        let encoding = number.objCType
        guard encoding[0] != 0, encoding[1] == 0 else { return nil }
        switch encoding[0] {
        case 99, 115, 105, 108, 113, 67, 83, 73, 76, 81: return number
        default: return nil
        }
    }

    static func windowNumber(_ raw: NSNumber) -> UInt32? {
        // Signed negatives and the upper half of UInt64 both fail exact
        // conversion. Never truncate a reused or out-of-range window ID.
        guard let n = integer(raw) else { return nil }
        return UInt32(exactly: n.int64Value)
    }

    static func recordID(_ raw: Any?) -> String? {
        guard let n = integer(raw), let id = UInt64(n.stringValue), id > 0 else { return nil }
        return String(id)
    }

    init?(_ raw: Any?, displays: [DisplayObservation]) {
        guard let rows = raw as? [[String: Any]], !rows.isEmpty, rows.count <= 32 else { return nil }
        var scopes: [ManagedDisplayScope] = [], types: [String: Int64] = [:], seen = Set<String>()
        var tilesBySpace = [String: [Tile]]()
        for row in rows {
            guard let key = row["Display Identifier"] as? String, let uuid = UUID(uuidString: key),
                  let display = displays.first(where: { UUID(uuidString: $0.id) == uuid }), seen.insert(display.id).inserted,
                  let currentRecord = row["Current Space"] as? [String: Any],
                  let current = Self.recordID(currentRecord["id64"]),
                  let values = row["Spaces"] as? [[String: Any]], !values.isEmpty, values.count <= 256 else { return nil }
            var records: [SpaceRecord] = []
            for item in values {
                guard let id = Self.recordID(item["id64"]), types[id] == nil, let n = Self.integer(item["type"]),
                      let type = Int64(n.stringValue) else { return nil }
                types[id] = type
                let uuid = (item["uuid"] as? String).flatMap(UUID.init(uuidString:))
                if id == current {
                    if let declared = currentRecord["type"], Self.integer(declared)?.int64Value != type { return nil }
                    if let value = currentRecord["uuid"] {
                        guard let raw = value as? String, let live = UUID(uuidString: raw), live == uuid else { return nil }
                    }
                    if type == 4 {
                        let a = Self.tiles(item), b = Self.tiles(currentRecord)
                        tilesBySpace[id] = a != nil && b != nil && a != b ? [] : a ?? b
                    }
                }
                records.append(SpaceRecord(id: id, isCurrent: id == current, ordinaryUUID: type == 0 ? uuid : nil,
                    fullscreenUUID: type == 4 ? uuid : nil, observedNativeType: uuid == nil ? type : nil))
            }
            guard records.contains(where: \.isCurrent) else { return nil }
            scopes.append(.init(id: "scope-" + display.id, displayID: display.id, records: records))
        }
        guard seen == Set(displays.map(\.id)) else { return nil }
        self.scopes = scopes; rawTypes = types; activeTiles = tilesBySpace
    }

    /// A failed query concerns only this display. Another screen's selected Space cannot attest these windows.
    func fullscreenMembers(read: (UInt64) -> [NSNumber]? = { NPReadCatalogSpaceWindowNumbers($0) as? [NSNumber] }) -> [String: Set<UInt32>] {
        var result = [String: Set<UInt32>]()
        for scope in scopes {
            guard let record = scope.records.first(where: { $0.isCurrent && $0.fullscreenUUID != nil }),
                  let id = UInt64(record.id), let raw = read(id), raw.count <= 8192 else { continue }
            let numbers = raw.compactMap { Self.windowNumber($0) }
            if numbers.count == raw.count, Set(numbers).count == numbers.count, !numbers.contains(0) {
                result[record.id] = Set(numbers)
            }
        }
        return result
    }

    func membership(_ raw: Any?) -> WindowMembership {
        guard let values = raw as? [Any], !values.isEmpty, values.count <= 256 else { return .unknown }
        let decoded = values.compactMap(Self.recordID)
        guard decoded.count == values.count, Set(decoded).count == decoded.count,
              decoded.allSatisfy({ rawTypes[$0] != nil }) else { return .unknown }
        return .known(recordIDs: decoded.sorted())
    }

    /// A classic hidden Space is absent from the managed-desktop dictionary. A
    /// separate inclusive query can prove that a surface belongs exclusively
    /// outside this catalogue; it cannot identify a home or authorize a writer.
    func nonManagedMembership(window: UInt32, raw: Any?,
        occupants: (UInt64) -> [Any]? = { NPReadCatalogSpaceWindowNumbers($0) as? [Any] }) -> [String]? {
        nonManagedMembership(window: window, raw: raw, verifiedOccupants: {
            VerifiedSpaceOccupants(occupants($0))
        })
    }

    fileprivate func nonManagedMembership(window: UInt32, raw: Any?,
        verifiedOccupants: (UInt64) -> VerifiedSpaceOccupants?) -> [String]? {
        guard window > 0, let values = raw as? [Any], !values.isEmpty, values.count <= 256 else { return nil }
        let decoded = values.compactMap(Self.recordID)
        guard decoded.count == values.count, Set(decoded).count == decoded.count,
              decoded.allSatisfy({ rawTypes[$0] == nil }) else { return nil }
        for record in decoded {
            guard let space = UInt64(record), let occupants = verifiedOccupants(space),
                  occupants.numbers.contains(window) else { return nil }
        }
        return decoded.sorted()
    }
}

// Only constructed from a complete, validated native list. The cache below
// lives within a single SpaceBoundary collection, never across two witnesses.
fileprivate struct VerifiedSpaceOccupants {
    let numbers: Set<UInt32>

    init?(_ raw: [Any]?) {
        guard let raw, raw.count <= 8192 else { return nil }
        var numbers = Set<UInt32>()
        numbers.reserveCapacity(raw.count)
        for value in raw {
            guard let number = SpaceInventory.integer(value).flatMap({ UInt32($0.stringValue) }),
                  number > 0, numbers.insert(number).inserted else { return nil }
        }
        self.numbers = numbers
    }

}

struct SpaceBoundary: Equatable {
    let inventory: SpaceInventory?
    let membership: [UInt32: WindowMembership]
    var nonManaged: [UInt32: [String]] = [:]
    /// A successful inclusive query returned an actually empty array, not nil.
    var unplaced = Set<UInt32>()

    /// An allocated/unmapped surface is outside this observation's work-window
    /// roster. This says nothing about closure or the lifetime of an owned lease.
    func excludesUnplacedSurface(_ window: UInt32, through last: Self?,
        firstReportedOnscreen: Bool?, lastReportedOnscreen: Bool?,
        firstOnscreen: Set<UInt32>?, lastOnscreen: Set<UInt32>?,
        firstActive: Set<UInt32>?, lastActive: Set<UInt32>?,
        firstOrdered: Set<UInt32>?, lastOrdered: Set<UInt32>?) -> Bool {
        guard window > 0, let inventory, let last, last.inventory == inventory,
              membership[window] == .unknown, last.membership[window] == .unknown,
              unplaced.contains(window), last.unplaced.contains(window),
              firstReportedOnscreen != true, lastReportedOnscreen != true,
              let firstOnscreen, let lastOnscreen, let firstActive, let lastActive,
              let firstOrdered, let lastOrdered,
              !firstOnscreen.contains(window), !lastOnscreen.contains(window),
              !firstActive.contains(window), !lastActive.contains(window),
              !firstOrdered.contains(window), !lastOrdered.contains(window) else { return false }
        return true
    }

    /// Two exact Space observations and two negative surface observations are
    /// needed before an internal Space can be omitted from the ordinary roster.
    func excludesNonManagedWindow(_ window: UInt32, through last: Self?,
                                  firstOnscreen: Bool?, lastOnscreen: Bool?, active: Bool?) -> Bool {
        guard firstOnscreen == false, lastOnscreen == false, active == false,
              let last, let inventory, last.inventory == inventory,
              membership[window] == .unknown, last.membership[window] == .unknown,
              let spaces = nonManaged[window], !spaces.isEmpty,
              spaces == last.nonManaged[window] else { return false }
        return true
    }

    /// Independent active-Space observation plus a unique, stable current membership on the same display.
    /// Neither scope counts nor the raw type alone identify a user desktop.
    func confirmedRows(displays: [DisplayObservation], separateSpaces: Bool, complete: Bool,
                       candidates: [ActiveSpaceAnchor], windows: [CGWindowMetadata], parent: Int32) -> [ObservedSpaceRow] {
        guard complete, displays.count == 1 || separateSpaces, let inventory else { return [] }
        return displays.compactMap { display in
            guard let scope = inventory.scopes.first(where: { $0.displayID == display.id }),
                  let current = scope.records.first(where: \.isCurrent), inventory.rawTypes[current.id] == 0,
                  let anchor = candidates.first(where: { a in
                      a.displayID == display.id && display.frame.geometry.intersection(a.globalFrame.geometry) == a.globalFrame.geometry &&
                      membership[a.number] == .known(recordIDs: [current.id]) &&
                      windows.contains { $0.windowID == a.number && $0.process.hasLifecycleEvidence &&
                          (a.witness == .ownedWindow ? $0.process.pid == parent : $0.process.pid != parent) &&
                          $0.frame.componentError(from: a.globalFrame.geometry) <= 2 }
                  }) else { return nil }
            return ObservedSpaceRow(displayID: display.id, scopeID: scope.id, recordID: current.id, anchor: anchor)
        }
    }
    static func read(displays: [DisplayObservation], windowIDs: [UInt32]) -> Self {
        guard let raw = NPReadInventory(), let inventory = SpaceInventory(raw as [AnyObject], displays: displays) else {
            return Self(inventory: nil, membership: [:])
        }
        return collect(inventory: inventory, windowIDs: windowIDs,
            managed: { NPReadWindowSpaces($0).map { $0 as [AnyObject] } },
            inclusive: { NPReadWindowSpacesIncludingHidden($0).map { $0 as [AnyObject] } },
            occupants: { NPReadCatalogSpaceWindowNumbers($0) as? [Any] })
    }

    /// Native inputs remain independent per window; only validation of the same
    /// forward roster is shared by the windows that refer to it in this boundary.
    static func collect(inventory: SpaceInventory, windowIDs: [UInt32],
        managed: (UInt32) -> [Any]?, inclusive: (UInt32) -> [Any]?,
        occupants: (UInt64) -> [Any]?) -> Self {
        var result: [UInt32: WindowMembership] = [:], nonManaged: [UInt32: [String]] = [:]
        var unplaced = Set<UInt32>()
        var occupantCache: [UInt64: VerifiedSpaceOccupants] = [:], unreadable = Set<UInt64>()
        func verifiedOccupants(_ space: UInt64) -> VerifiedSpaceOccupants? {
            if let cached = occupantCache[space] { return cached }
            guard !unreadable.contains(space), let verified = VerifiedSpaceOccupants(occupants(space)) else {
                unreadable.insert(space); return nil
            }
            occupantCache[space] = verified
            return verified
        }
        for id in Set(windowIDs) {
            result[id] = inventory.membership(managed(id))
            if result[id] == .unknown, let values = inclusive(id) {
                if values.isEmpty { unplaced.insert(id) }
                else if let spaces = inventory.nonManagedMembership(window: id, raw: values,
                                                                    verifiedOccupants: verifiedOccupants) {
                    nonManaged[id] = spaces
                }
            }
        }
        return Self(inventory: inventory, membership: result, nonManaged: nonManaged, unplaced: unplaced)
    }
}
