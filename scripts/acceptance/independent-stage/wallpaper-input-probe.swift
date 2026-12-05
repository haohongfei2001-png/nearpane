// Read-only observations for the two marked, fixture-scoped wallpaper inputs.
import AppKit
import ApplicationServices

@MainActor enum WallpaperInputProbe {
    private static func owner(_ pid: pid_t, fixturePID: pid_t) -> String {
        if pid == fixturePID { return "fixtureA" }
        guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return "other" }
        switch bundle {
        case "com.apple.finder", "com.apple.dock", "com.apple.WindowManager", "com.apple.wallpaper.agent":
            return bundle
        default: return "other"
        }
    }

    static func window(_ number: Int, fixturePID: pid_t) -> [String: Any] {
        guard number > 0, let id = CGWindowID(exactly: number),
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              rows.count == 1, let row = rows.first, row[kCGWindowNumber as String] as? Int == number,
              let pid = row[kCGWindowOwnerPID as String] as? pid_t else { return ["read": false] }
        return ["read": true, "number": number, "pid": pid, "owner": owner(pid, fixturePID: fixturePID),
                "layer": row[kCGWindowLayer as String] ?? NSNull(),
                "onscreen": row[kCGWindowIsOnscreen as String] ?? NSNull()]
    }

    static func sample(at point: CGPoint, physical: Int, fixturePID: pid_t) -> [String: Any] {
        var data: [String: Any] = ["began": ProcessInfo.processInfo.systemUptime,
            "pointerAtPoint": CGEvent(source: nil)?.location == point,
            "physicalWindow": window(physical, fixturePID: fixturePID),
            "verifiedBlank": WallpaperRevealMonitor.isBlankDesktop(at: point, windowNumber: physical)]
        var element: AXUIElement?, pid: pid_t = 0, raw: CFTypeRef?
        let error = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element)
        data["axHitError"] = error.rawValue
        if error == .success, let element, AXUIElementGetPid(element, &pid) == .success {
            data["axOwner"] = owner(pid, fixturePID: fixturePID)
            let roleError = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &raw)
            data["axRoleError"] = roleError.rawValue
            if roleError == .success, let role = raw as? String {
                // Keep the category only. AX names, values and document paths never enter the receipt.
                let known = [kAXGroupRole, kAXWindowRole, kAXApplicationRole, kAXScrollAreaRole,
                             kAXListRole, kAXButtonRole, kAXImageRole, kAXDockItemRole, kAXRowRole]
                data["axRole"] = known.contains(role) ? role : "other"
            }
        }
        data["ended"] = ProcessInfo.processInfo.systemUptime
        return data
    }

    static func stableTarget(before: Int, observed: Int, sample: [String: Any]) -> Bool {
        before > 0 && observed == before && sample["pointerAtPoint"] as? Bool == true && sample["verifiedBlank"] as? Bool == true
    }

    nonisolated static func ordinaryDesktopUUID(current: [String: Any], record: [String: Any]?) -> UUID? {
        guard let record, let id = current["id64"] as? UInt64, id > 0, record["id64"] as? UInt64 == id,
              current["type"] as? Int == 0, record["type"] as? Int == 0,
              let uuid = (current["uuid"] as? String).flatMap(UUID.init(uuidString:)),
              uuid == (record["uuid"] as? String).flatMap(UUID.init(uuidString:)),
              uuid.uuidString != "00000000-0000-0000-0000-000000000000" else { return nil }
        return uuid
    }

    struct Surface: Equatable {
        let number: Int, pid: pid_t, birth: UInt64, layer: Int

        init?(_ description: [String: Any]?, birth: UInt64?) {
            guard let description, description["read"] as? Bool == true, description["onscreen"] as? Bool == true,
                  let number = description["number"] as? Int, number > 0,
                  let pid = description["pid"] as? pid_t, pid > 1, let birth, birth > 0,
                  let layer = description["layer"] as? Int, layer <= CGWindowLevelForKey(.desktopIconWindow) else { return nil }
            self.number = number
            self.pid = pid
            self.birth = birth
            self.layer = layer
        }
    }
}
