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
        return ["read": true, "owner": owner(pid, fixturePID: fixturePID),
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
}
