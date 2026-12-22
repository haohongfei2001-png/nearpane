import AppKit
import ApplicationServices
import CReadOnlySpaces
import NearpaneCore
import Security

/// Read-only, scoped to the two pre-enrolled sibling receivers in the independent acceptance Host.
/// AX rectangles and titles are compared locally. Only fixed facts and fixture window numbers are emitted.
final class NaturalYellowSibling: @unchecked Sendable {
    typealias Row = [String: Any]
    let pid: pid_t, birth: UInt64, first: UInt32, second: UInt32, home: UInt64
    private let ownerImage: OrdinaryProcessImage
    private let ownerBundle: URL
    private let firstFrame, secondFrame: CGRect
    private let app: AXUIElement, a0: AXUIElement, a1: AXUIElement, stateFile: URL, nonce: UUID, expectedTitle: String

    init?(pid: pid_t, birth: UInt64, first: UInt32, second: UInt32, index: Int, executable: String, home: UInt64, firstFrame: CGRect, secondFrame: CGRect, directory: String, nonce: UUID) {
        self.pid = pid; self.birth = birth; self.first = first; self.second = second; self.home = home
        self.firstFrame = firstFrame; self.secondFrame = secondFrame
        self.stateFile = URL(fileURLWithPath: directory).appendingPathComponent("state.json"); self.nonce = nonce
        guard let owner = NSRunningApplication(processIdentifier: pid),
              owner.bundleIdentifier == "com.holdsnow.stage-engine-fixture-a", let ownerBundle = owner.bundleURL,
              let image = try? OrdinaryProcessImage.read(pid), image.launch == birth,
              image.executable.resolvingSymlinksInPath() == URL(fileURLWithPath: executable).resolvingSymlinksInPath() else { return nil }
        ownerImage = image; self.ownerBundle = ownerBundle.resolvingSymlinksInPath()
        expectedTitle = "Nearpane Fixture \(nonce.uuidString.lowercased()) com.holdsnow.stage-engine-fixture-a \(index)"
        let application = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(application, 0.05) == .success,
              let windows = Self.read(application, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        func binding(_ n: UInt32) -> AXUIElement? {
            let bound = windows.filter { Self.owner($0) == pid && NPReadAXWindowNumber($0) == n }
            return bound.count == 1 && AXUIElementSetMessagingTimeout(bound[0], 0.05) == .success ? bound[0] : nil
        }
        guard let firstAX = binding(first), let secondAX = binding(second) else { return nil }
        app = application; a0 = firstAX; a1 = secondAX
    }
    private static func read(_ object: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(object, key as CFString, &value) == .success ? value : nil
    }
    private static func owner(_ object: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(object, &pid) == .success ? pid : nil
    }
    private func focus() -> UInt32? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              (try? OrdinaryProcessImage.read(pid)) == ownerImage,
              let focused = Self.read(app, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let window = focused as! AXUIElement
        guard Self.owner(window) == pid else { return nil }
        let number = NPReadAXWindowNumber(window)
        if number == first && CFEqual(window, a0) || number == second && CFEqual(window, a1) { return number }
        return nil
    }
    private struct DockRead {
        let standalone: Int, ownerApplicationItems: Int, dockBirth: UInt64, explicitApplicationMode: Bool
    }
    private func dockTiles() -> DockRead? {
        func applicationMode() -> Bool {
            guard let value = CFPreferencesCopyAppValue("minimize-to-application" as CFString, "com.apple.dock" as CFString),
                  CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
            return CFBooleanGetValue(value as! CFBoolean)
        }
        let configured = applicationMode()

        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        guard apps.count == 1, let dock = apps.first, let signed = try? OrdinaryProcessImage.read(dock.processIdentifier),
              signed.executable.path == "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock" else { return nil }
        var code: SecCode?, requirement: SecRequirement?
        let attributes = [kSecGuestAttributePid as String: dock.processIdentifier] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple and identifier \"com.apple.dock\"" as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return nil }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        guard AXUIElementSetMessagingTimeout(root, 0.045) == .success,
              let children = Self.read(root, kAXChildrenAttribute) as? [AXUIElement], !children.isEmpty, children.count <= 64 else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.20
        var lists = 0, appsSeen = 0, matches = 0, ownerItems = 0
        for element in children {
            guard ProcessInfo.processInfo.systemUptime < deadline, Self.owner(element) == dock.processIdentifier,
                  let role = Self.read(element, kAXRoleAttribute) as? String else { return nil }
            guard role == kAXListRole else { continue }
            lists += 1
            guard let items = Self.read(element, kAXChildrenAttribute) as? [AXUIElement], !items.isEmpty, items.count <= 256 else { return nil }
            for item in items {
                guard ProcessInfo.processInfo.systemUptime < deadline, Self.owner(item) == dock.processIdentifier,
                      let subrole = Self.read(item, kAXSubroleAttribute) as? String else { return nil }
                if subrole == kAXApplicationDockItemSubrole {
                    appsSeen += 1
                    if configured, let url = Self.read(item, kAXURLAttribute) as? URL,
                       url.isFileURL, url.resolvingSymlinksInPath() == ownerBundle { ownerItems += 1 }
                }
                if subrole == kAXMinimizedWindowDockItemSubrole {
                    guard let name = Self.read(item, kAXTitleAttribute) as? String else { return nil }
                    if name == expectedTitle { matches += 1 }
                }
            }
        }
        guard lists == 1, appsSeen > 0, applicationMode() == configured,
              (try? OrdinaryProcessImage.read(dock.processIdentifier)) == signed else { return nil }
        return .init(standalone: matches, ownerApplicationItems: ownerItems,
                     dockBirth: signed.launch, explicitApplicationMode: configured)
    }
    private func surface(_ number: UInt32, _ expected: CGRect, _ ax: AXUIElement, _ space: UInt64?, nativeMini: Bool = false) -> Row {
        var number = number
        guard let space, Self.owner(ax) == pid, NPReadAXWindowNumber(ax) == number,
              let p = Self.read(ax, kAXPositionAttribute), let s = Self.read(ax, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
              let publicRows = NPReadVisibleWindowDescriptions(&number, 1) as? [Row], publicRows.count <= 1,
              publicRows.allSatisfy({ $0[kCGWindowNumber as String] as? UInt32 == number && $0[kCGWindowOwnerPID as String] as? pid_t == pid }),
              let reverse = NPReadCatalogSpaceWindowNumbers(space) as? [UInt32] else { return ["confirmed": false] }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return ["confirmed": false] }
        func matches(_ frame: CGRect) -> Bool {
            abs(frame.minX - expected.minX) <= 1 && abs(frame.minY - expected.minY) <= 1 &&
            abs(frame.width - expected.width) <= 1 && abs(frame.height - expected.height) <= 1
        }
        let presence = NPReadWindowNumberPresence(number)
        let surface: String
        if presence == 1, let cg = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [Row], cg.count == 1,
           cg[0][kCGWindowNumber as String] as? UInt32 == number, cg[0][kCGWindowOwnerPID as String] as? pid_t == pid,
           cg[0][kCGWindowLayer as String] as? Int == 0, let box = cg[0][kCGWindowBounds as String] as? NSDictionary,
           let frame = CGRect(dictionaryRepresentation: box), matches(frame) {
            surface = "originalCGFrame"
        } else if presence == 0, nativeMini, publicRows.isEmpty {
            surface = "originalNumberAbsentDuringNativeMinimize"
        } else { return ["confirmed": false, "cgPresence": presence] }
        let reverseMatches = reverse.filter { $0 == number }.count, originalAXFrame = matches(CGRect(origin: point, size: size))
        return ["confirmed": originalAXFrame && reverseMatches == 1, "originalAXFrame": originalAXFrame,
                "cgSurface": surface, "onscreen": publicRows.count == 1, "reverseMatches": reverseMatches]
    }
    private func homeCurrent() -> Bool {
        guard let inventory = NPReadInventory() as? [Row], inventory.count == 1, let active = inventory[0]["Current Space"] as? Row else { return false }
        return active["id64"] as? UInt64 == home && active["type"] as? Int == 0
    }

    // Only query the original fixture's AX object. An unrelated foreground
    // application contributes just its process identity, including Finder.
    private func ownerContext() -> Row {
        let front = NSWorkspace.shared.frontmostApplication
        let image = front.flatMap { try? OrdinaryProcessImage.read($0.processIdentifier) }
        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &raw)
        var number: UInt32?, sameReceiver: Bool?
        if error == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let window = raw as! AXUIElement
            if Self.owner(window) == pid {
                number = NPReadAXWindowNumber(window)
                sameReceiver = CFEqual(window, a0) || CFEqual(window, a1)
            }
        }
        return ["frontPID": front?.processIdentifier as Any? ?? NSNull(), "frontBirth": image?.launch as Any? ?? NSNull(),
                "frontIsFinder": front.map { $0.bundleIdentifier == "com.apple.finder" } as Any? ?? NSNull(),
                "ownerPID": pid, "ownerBirth": birth, "ownerFocusAXError": error.rawValue,
                "ownerFocusWindow": number as Any? ?? NSNull(), "originalReceiver": sameReceiver as Any? ?? NSNull()]
    }

    func sample(ownerFocus: Bool = false) -> Row {
        let began = ProcessInfo.processInfo.systemUptime
        let context = ownerFocus ? ownerContext() : nil
        let beforeHome = homeCurrent()
        let opening = focus(), minimized = Self.read(a0, kAXMinimizedAttribute) as? Bool
        let siblingMin = Self.read(a1, kAXMinimizedAttribute) as? Bool
        let raw = (try? Data(contentsOf: stateFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? Row
        let fixture = raw.flatMap { row -> Row? in
            guard row["pid"] as? pid_t == pid, row["birth"] as? UInt64 == birth,
                  (row["nonce"] as? String).flatMap(UUID.init(uuidString:)) == nonce,
                  let windows = row["windows"] as? [Row], windows.count == 2,
                  let a = windows.first(where: { $0["number"] as? UInt32 == first }),
                  let b = windows.first(where: { $0["number"] as? UInt32 == second }),
                  let active = row["applicationActive"] as? Bool, let time = row["uptime"] as? Double,
                  let firstKey = a["key"] as? Bool, let firstMain = a["main"] as? Bool,
                  let secondKey = b["key"] as? Bool, let secondMain = b["main"] as? Bool,
                  let firstMin = a["miniaturized"] as? Bool, let secondMin = b["miniaturized"] as? Bool,
                  let command = row["commandSequence"] as? Int, let marker = row["probeEventMarker"] as? Int64,
                  let appCount = row["probeAppKeyDownCount"] as? Int, let loose = row["probeUnassignedKeyDownCount"] as? Int,
                  let a0Count = a["probeKeyDownCount"] as? Int, let a1Count = b["probeKeyDownCount"] as? Int else { return nil }
            return ["uptime": time, "active": active, "a0Key": firstKey, "a0Main": firstMain, "a0Mini": firstMin,
                    "a1Key": secondKey, "a1Main": secondMain, "a1Mini": secondMin, "command": command,
                    "appCount": appCount, "unassignedCount": loose, "a0Count": a0Count, "a1Count": a1Count, "marker": marker]
        }
        let dock = dockTiles(), tile = dock?.standalone
        let originalSpaces = NPReadWindowSpacesIncludingHidden(first) as? [UInt64]
        let receiverSpaces = NPReadWindowSpacesIncludingHidden(second) as? [UInt64]
        let homeMembers = NPReadCatalogSpaceWindowNumbers(home) as? [UInt32]
        let firstSurface = surface(first, firstFrame, a0, originalSpaces?.count == 1 ? originalSpaces?.first : nil, nativeMini: minimized == true)
        let otherSurface = surface(second, secondFrame, a1, receiverSpaces?.count == 1 ? receiverSpaces?.first : nil)
        let closing = focus(), sameHome = beforeHome && homeCurrent()
        let us = ProcessInfo.processInfo.systemUptime
        let same = (try? OrdinaryProcessImage.read(pid)) == ownerImage &&
            Self.owner(a0) == pid && NPReadAXWindowNumber(a0) == first && Self.owner(a1) == pid && NPReadAXWindowNumber(a1) == second
        let sibling = same && sameHome && firstSurface["confirmed"] as? Bool == true && otherSurface["confirmed"] as? Bool == true &&
            otherSurface["onscreen"] as? Bool == true && opening == second && closing == second && siblingMin == false &&
            receiverSpaces == [home] && homeMembers?.filter { $0 == second }.count == 1 &&
            fixture?["active"] as? Bool == true && fixture?["a0Key"] as? Bool == false && fixture?["a0Main"] as? Bool == false &&
            fixture?["a1Key"] as? Bool == true && fixture?["a1Main"] as? Bool == true && fixture?["a1Mini"] as? Bool == false
        var result: Row = ["start": began, "end": us, "originalReceivers": same, "frontOpen": opening as Any? ?? NSNull(),
                "frontClose": closing as Any? ?? NSNull(), "a0AXMin": minimized as Any? ?? NSNull(), "a1AXMin": siblingMin as Any? ?? NSNull(),
                "fixture": fixture ?? [:], "pid": pid, "birth": birth, "a0Spaces": originalSpaces as Any? ?? NSNull(), "a1Spaces": receiverSpaces as Any? ?? NSNull(),
                "a0HomeListed": homeMembers.map { $0.contains(first) } as Any? ?? NSNull(), "originalDockTileCount": tile as Any? ?? NSNull(),
                "a0Surface": firstSurface, "a1Surface": otherSurface, "homeCurrent": sameHome,
                "dockBirth": dock?.dockBirth as Any? ?? NSNull(), "dockApplicationMode": dock?.explicitApplicationMode as Any? ?? NSNull(),
                "originalApplicationDockItems": dock?.ownerApplicationItems as Any? ?? NSNull(),
                "siblingFocused": sibling, "naturalNative": sibling && firstSurface["onscreen"] as? Bool == false && minimized == true && fixture?["a0Mini"] as? Bool == true &&
                    originalSpaces == [home] && homeMembers?.filter { $0 == first }.count == 1,
                "removedFromDock": sibling && firstSurface["onscreen"] as? Bool == false && minimized == false && fixture?["a0Mini"] as? Bool == false && tile == 0 &&
                    originalSpaces?.count == 1 && originalSpaces?.first != home && homeMembers?.contains(first) == false]
        if let context {
            result["ownerContextOpen"] = context
            result["ownerContextClose"] = ownerContext()
            result["end"] = ProcessInfo.processInfo.systemUptime
        }
        return result
    }

    struct Readings: @unchecked Sendable { let rows: [Row] }

    /// The worker's production ticket remains untouched. Keep independent observations even on failure.
    func observeTransition(after input: Double, seconds: Double, ownerFocus: Bool = false) async -> Readings {
        await Task.detached(priority: .userInitiated) {
            var rows = [Row]()
            while ProcessInfo.processInfo.systemUptime < input + seconds && !Task.isCancelled {
                let row = self.sample(ownerFocus: ownerFocus)
                rows.append(row)
                try? await Task.sleep(for: .milliseconds(40))
            }
            return Readings(rows: rows)
        }.value
    }

    @MainActor func testSiblingInput(cohort: SignedStageProductCohort? = nil) async -> Row {
        let before = sample()
        let permitted: Bool
        if let cohort {
            permitted = cohort.grant.request.nonce == nonce && [(first, a0), (second, a1)].allSatisfy { number, ax in
                let member = NativeSpaceWindow(pid: pid, birth: birth, number: number)
                return cohort.grant.permits(window: member, in: cohort.grant.request.scope) &&
                    cohort.original(member).map { CFEqual($0, ax) } == true
            }
        } else {
            permitted = IndependentStagePolicy.candidateRequested && IndependentStagePolicy.candidatePIDs.contains(pid)
        }
        guard permitted,
              before["removedFromDock"] as? Bool == true, let counts = before["fixture"] as? Row,
              let marker = counts["marker"] as? Int64, let suffix = Int64(nonce.uuidString.prefix(8), radix: 16),
              marker == (0x4E50000000000000 | suffix), CGPreflightPostEventAccess(),
              let source = CGEventSource(stateID: .privateState), let down = CGEvent(keyboardEventSource: source, virtualKey: 79, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 79, keyDown: false), focus() == second else {
            return ["confirmed": false, "sent": false, "before": before]
        }
        let posted = ProcessInfo.processInfo.systemUptime
        for event in [down, up] {
            event.flags = []; event.setIntegerValueField(.eventSourceUserData, value: marker); event.post(tap: .cgSessionEventTap)
        }
        try? await Task.sleep(for: .milliseconds(350))
        let after = sample()
        guard let next = after["fixture"] as? Row else { return ["confirmed": false, "sent": true, "after": after] }
        let expected = ["appCount": 1, "unassignedCount": 0, "a0Count": 0, "a1Count": 1, "command": 0]
        let exact = expected.allSatisfy { key, delta in
            guard let a = counts[key] as? Int, let b = next[key] as? Int else { return false }
            return b - a == delta
        }
        return ["sent": true, "confirmed": exact && after["removedFromDock"] as? Bool == true && (next["uptime"] as? Double ?? 0) > posted,
                "posted": posted, "before": before, "after": after]
    }
}
