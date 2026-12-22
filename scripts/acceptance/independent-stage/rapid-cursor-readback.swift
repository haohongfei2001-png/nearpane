// The original controller has finished its strict home/worker read. Inspect the
// two already identified cursor-layer occupants without changing any Space or input.
import CoreGraphics
import Foundation

enum RapidCursorReadback {
    struct Request: Decodable {
        let nonce: UUID
        let home, extra: UInt64
        let original: [UInt64]
        let windows: [UInt32]
        let pid: pid_t
    }

    private static func read(_ request: Request) -> [String: Any] {
        let opened = ProcessInfo.processInfo.systemUptime
        let opening = NPReadAllSpaceNumbers() as? [UInt64]
        let reverse = NPReadCatalogSpaceWindowNumbers(request.extra) as? [UInt32]
        let generation = PairSystemCursor.generation(request.pid)
        let managed = NPReadInventory() as? [[String: Any]]
        let current = managed?.count == 1 ? managed?.first?["Current Space"] as? [String: Any] : nil
        let ordinary = current?["type"] as? Int == 0 && current?["id64"] as? UInt64 == request.home
        let cursorLevel = CGWindowLevelForKey(.cursorWindow)
        var rows = [[String: Any]]()
        for number in request.windows {
            let path = NPReadWindowSpacesIncludingHidden(number) as? [UInt64]
            let pointer = CGEvent(source: nil)?.location
            let descriptions = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]]
            let row = descriptions?.count == 1 ? descriptions?.first : nil
            let bounds = (row?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            let cursor = CGEvent(source: nil)?.location
            let matches = row?[kCGWindowNumber as String] as? UInt32 == number
                && row?[kCGWindowOwnerPID as String] as? Int32 == request.pid
                && row?[kCGWindowLayer as String] as? Int32 == cursorLevel
            let physical = row?[kCGWindowIsOnscreen as String] as? Bool
            let footprint = bounds.flatMap { b in pointer.map { PairSystemCursor.footprint(b, cursor: cursor, candidate: $0) } }
            rows.append(["number": number, "cgCount": descriptions?.count as Any? ?? NSNull(),
                "cgPID": row?[kCGWindowOwnerPID as String] ?? NSNull(), "cgLayer": row?[kCGWindowLayer as String] ?? NSNull(),
                "width": bounds?.width as Any? ?? NSNull(), "height": bounds?.height as Any? ?? NSNull(),
                "onScreen": physical as Any? ?? NSNull(), "pointerInSmallFootprint": footprint as Any? ?? NSNull(),
                "forward": path as Any? ?? NSNull(),
                "confirmed": matches && physical == true && footprint == true && path == [request.extra]])
        }
        let closingReverse = NPReadCatalogSpaceWindowNumbers(request.extra) as? [UInt32]
        let closing = NPReadAllSpaceNumbers() as? [UInt64]
        let ended = PairSystemCursor.generation(request.pid)
        let managedEnd = NPReadInventory() as? [[String: Any]]
        let currentEnd = managedEnd?.count == 1 ? managedEnd?.first?["Current Space"] as? [String: Any] : nil
        let ordinaryEnd = currentEnd?["type"] as? Int == 0 && currentEnd?["id64"] as? UInt64 == request.home
        let expected = (request.original + [request.extra]).sorted()
        let confirmed = ordinary && ordinaryEnd && opening?.sorted() == expected && closing?.sorted() == expected
            && generation != nil && ended == generation && reverse?.sorted() == request.windows.sorted()
            && closingReverse?.sorted() == request.windows.sorted() && rows.allSatisfy { $0["confirmed"] as? Bool == true }
        return ["start": opened, "end": ProcessInfo.processInfo.systemUptime, "opening": opening as Any? ?? NSNull(),
            "closing": closing as Any? ?? NSNull(), "homeCurrent": ordinary, "homeStillCurrent": ordinaryEnd,
            "openingReverse": reverse as Any? ?? NSNull(), "closingReverse": closingReverse as Any? ?? NSNull(),
            "cursorLevel": cursorLevel, "openingWindowServerBirth": generation as Any? ?? NSNull(),
            "closingWindowServerBirth": ended as Any? ?? NSNull(), "windows": rows, "confirmed": confirmed]
    }

    static func inspect(_ path: String) -> [String: Any] {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
              env["GITHUB_REPOSITORY"] == "haohongfei2001-png/nearpane", NPReadOnlySpacesOpen() == 1,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)), data.count <= 32768,
              let r = try? JSONDecoder().decode(Request.self, from: data), r.pid > 1, r.extra > 0, r.home > 0,
              r.windows.count == 2, Set(r.windows).count == 2, !r.windows.contains(0),
              r.original.count <= 2048, r.original.contains(r.home), !r.original.contains(r.extra) else {
            return ["status": "BLOCKED", "qualificationGranted": false]
        }
        let first = read(r)
        Thread.sleep(forTimeInterval: 0.05)
        let second = read(r)
        let same = (first["openingWindowServerBirth"] as? UInt64).map { $0 == second["closingWindowServerBirth"] as? UInt64 } == true
        let proved = first["confirmed"] as? Bool == true && second["confirmed"] as? Bool == true && same
        return ["status": proved ? "CURSOR_OCCUPANTS_OBSERVED" : "UNKNOWN", "nonce": r.nonce.uuidString.lowercased(),
            "home": r.home, "extra": r.extra, "pid": r.pid, "samples": [first, second], "rawInventoryRestored": false,
            "creator": "UNKNOWN", "windowWrites": 0, "qualificationGranted": false]
    }
}
