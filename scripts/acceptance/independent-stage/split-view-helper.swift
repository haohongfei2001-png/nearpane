// A scoped adapter around the existing native menu and signed picker readers.
// Each request targets one original system operation. The hosted menu path may open
// its two ancestors before the single tile selection. Physical readbacks prove the result.
import AppKit
import ApplicationServices
import Foundation
import Security

typealias Object = [String: Any]

// Compatibility surface for the existing split-picker.swift. Only metadata for
// the requested fixture or signed system picker is inspected; no image is read.
enum PreviewCensus {
    static func windowRows(_ number: UInt32) -> [Object]? {
        guard let ids = CFArrayCreateMutable(nil, 1, nil),
              let raw = UnsafeRawPointer(bitPattern: UInt(number)) else { return nil }
        CFArrayAppendValue(ids, raw)
        return CGWindowListCreateDescriptionFromArray(ids) as? [Object]
    }
    static func apple(_ pid: pid_t) -> String? {
        switch OverviewProcess.name(of: pid) {
        case OverviewAgent.dock.rawValue: return "appleDock"
        case OverviewAgent.manager.rawValue: return "appleWindowManager"
        case OverviewAgent.launcher.rawValue: return "appleMissionControl"
        default: return nil
        }
    }
}

func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? { attr(element, name) }
func splitFrame(_ node: AXUIElement) -> CGRect? {
    guard let p = value(node, kAXPositionAttribute), let s = value(node, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    let rect = CGRect(origin: point, size: size)
    return SplitPickerGeometry.valid(rect) ? rect : nil
}
func numericRect(_ frame: CGRect) -> [Double] { [frame.minX, frame.minY, frame.width, frame.height] }
func keyPoint(_ element: AXUIElement) -> AXUIElement? {
    guard let parent = value(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
    return (parent as! AXUIElement)
}
func hasAncestor(_ child: AXUIElement, _ target: AXUIElement, owner: pid_t) -> Bool {
    var element: AXUIElement? = child
    for _ in 0..<24 {
        var pid: pid_t = 0
        guard let current = element, AXUIElementGetPid(current, &pid) == .success, pid == owner else { return false }
        if CFEqual(current, target) { return true }
        element = keyPoint(current)
    }
    return false
}
func supportedPress(_ element: AXUIElement) -> Bool {
    var actions: CFArray?
    return AXUIElementCopyActionNames(element, &actions) == .success &&
        (actions as? [String])?.contains(kAXPressAction) == true
}

private struct SplitRequest: Decodable {
    let operation: String
    let fixturePID: pid_t, fixtureBirth: UInt64, fixtureExecutable: String
    let nonce: UUID, numbers: [UInt32], home: UInt64
    struct Tile: Decodable {
        let nonce: UUID, fixturePID: pid_t, fixtureBirth: UInt64, numbers: [UInt32], home: UInt64
        let began: Double, input: [UInt32], display: UUID, homeUUID: UUID
    }
    let originalTile: Tile?, fixtureDirectory: String?
    let originalSpaces: [UInt64]?
    let nativeSpace: UInt64?, originalInput: [UInt32]?
    let hostPhase: String?, marker: Int64?, desktopPoint: [Double]?, sourceCenter: [Double]?
}

private func realPath(_ text: String) -> String? {
    guard let resolved = realpath(text, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}
private func processPath(_ pid: pid_t) -> String? {
    var bytes = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
    return realPath(String(cString: bytes))
}
private func inputCounters() -> [UInt32] {
    [CGEventType.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .flagsChanged,
     .scrollWheel, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged].map {
        CGEventSource.counterForEventType(.hidSystemState, eventType: $0)
    }
}
private func title(_ r: SplitRequest, index: Int) -> String {
    "Nearpane Fixture " + r.nonce.uuidString.lowercased() +
        " com.holdsnow.stage-engine-fixture-a " + String(index)
}
private func fixtureIsCurrent(_ r: SplitRequest) -> Bool {
    guard r.fixturePID > 1, r.fixturePID != getpid(),
          OverviewProcess.kernelBirth(r.fixturePID) == r.fixtureBirth,
          let helper = processPath(getpid()), let requested = realPath(r.fixtureExecutable),
          processPath(r.fixturePID) == requested else { return false }
    let adjacent = URL(fileURLWithPath: helper).deletingLastPathComponent()
        .appendingPathComponent("FixtureA.app/Contents/MacOS/FixtureA").path
    var expectedCDHash: String?
    guard let parent = processPath(getppid()) else { return false }
    let parentBundle = Bundle(url:URL(fileURLWithPath:parent).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
    if parentBundle?.bundleIdentifier == "com.holdsnow.nearpane.alpha" {
        var verified: NSDictionary?
        guard let phase = r.hostPhase, let birth = OverviewProcess.kernelBirth(getppid()),
              NPVerifiedR4HostDetails(getppid(), birth, phase, r.nonce.uuidString, &verified),
              let grant = verified as? Object, grant["phase"] as? String == "product",
              grant["home"] as? UInt64 == r.home, let fixtures = grant["fixtures"] as? [Object],
              let a = fixtures.first(where: { $0["role"] as? String == "A" }),
              a["pid"] as? pid_t == r.fixturePID, a["birth"] as? UInt64 == r.fixtureBirth,
              a["executable"] as? String == requested, let windows = a["windows"] as? [Object],
              windows.compactMap({ $0["number"] as? UInt32 }) == r.numbers,
              let digest = a["cdhash"] as? String, digest.count == 40 else { return false }
        if let folder = r.fixtureDirectory, a["directory"] as? String != folder { return false }
        expectedCDHash = digest
    } else {
        guard requested == realPath(adjacent) else { return false }
        if let folder = r.fixtureDirectory {
            let expected = URL(fileURLWithPath: helper).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("FixtureA").path
            guard let canonical = realPath(folder), canonical == realPath(expected) else { return false }
        }
        if r.operation.hasPrefix("wallpaper") || r.fixtureDirectory != nil {
            guard let executable = processPath(getppid()),
                  let bundle = Bundle(url: URL(fileURLWithPath: executable).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()),
                  bundle.bundleIdentifier == "com.holdsnow.nearpane.independent-stage-candidate",
                  bundle.object(forInfoDictionaryKey: "NearpaneIndependentStageAcceptance") as? Int == 1,
                  bundle.executableURL?.resolvingSymlinksInPath().path == executable else { return false }
            var code: SecCode?, requirement: SecRequirement?
            let rule = "identifier \"com.holdsnow.nearpane.independent-stage-candidate\""
            guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
                  SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: NSNumber(value: getppid())] as CFDictionary, [], &code) == errSecSuccess,
                  let code, SecCodeCheckValidity(code, .init(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else { return false }
        }
    }
    var code: SecCode?, requirement: SecRequirement?
    let rule = "identifier \"com.holdsnow.stage-engine-fixture-a\""
    guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
          SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: NSNumber(value: r.fixturePID)] as CFDictionary, [], &code) == errSecSuccess,
          let code, SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return false }
    if let expectedCDHash {
        var info: CFDictionary?, running: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &running) == errSecSuccess, let running,
              SecCodeCopySigningInformation(running, .init(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let digest = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data,
              digest.map({ String(format: "%02x", $0) }).joined() == expectedCDHash else { return false }
    }
    return OverviewProcess.kernelBirth(r.fixturePID) == r.fixtureBirth
}
private func nativeStageEnabled() -> Bool? {
    // Match production StageManagerPreference.read: an effective CFBoolean wins;
    // factory-off requires an absent, unforced key in both host domains and an
    // immediately repeated absent effective value. This helper never sets it.
    let domain = "com.apple.WindowManager" as CFString, key = "GloballyEnabled" as CFString
    if let effective = CFPreferencesCopyAppValue(key, domain) {
        return CFGetTypeID(effective) == CFBooleanGetTypeID() ? effective as? Bool : nil
    }
    guard !CFPreferencesAppValueIsForced(key, domain) else { return nil }
    let requested = [key] as CFArray
    guard [kCFPreferencesCurrentHost, kCFPreferencesAnyHost].allSatisfy({ host in
        CFDictionaryGetCount(CFPreferencesCopyMultiple(requested, domain, kCFPreferencesCurrentUser, host)) == 0
    }), CFPreferencesCopyAppValue(key, domain) == nil else { return nil }
    return false
}
private func nativeContext() -> Bool {
    let session = CGSessionCopyCurrentDictionary() as? Object
    return AXIsProcessTrusted() && session?[kCGSessionOnConsoleKey as String] as? Bool == true &&
        session?[kCGSessionUserIDKey as String] as? NSNumber == NSNumber(value: getuid()) &&
        session?["CGSSessionScreenIsLocked"] as? Bool != true &&
        nativeStageEnabled() == false
}
private struct Catalog {
    let current: UInt64
    let kinds: [UInt64: Int]
    let displayUUID: UUID?
    let ordinaryUUID: UUID?
    @MainActor static func read() -> Self? {
        guard let display = try? CISnapshot.catalogRow(), let current = display["Current Space"] as? Object,
              let currentID = current["id64"] as? UInt64,
              let spaces = display["Spaces"] as? [Object], !spaces.isEmpty else { return nil }
        var kinds = [UInt64: Int]()
        for space in spaces {
            guard let id = space["id64"] as? UInt64, id > 0,
                  let kind = space["type"] as? Int, kinds[id] == nil else { return nil }
            kinds[id] = kind
        }
        guard kinds[currentID] != nil else { return nil }
        let row = spaces.first { $0["id64"] as? UInt64 == currentID }
        return .init(current: currentID, kinds: kinds,
                     displayUUID: (display["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)),
                     ordinaryUUID: WallpaperInputProbe.ordinaryDesktopUUID(current: current, record: row))
    }
}
private func membership(_ number: UInt32, _ space: UInt64) -> Bool {
    (NPReadWindowSpaces(number) as? [UInt64]) == [space] &&
        (NPReadCatalogSpaceWindowNumbers(space) as? [UInt32])?.contains(number) == true
}
private func originalWindowAttributes(_ found: AXUIElement, request r: SplitRequest, index: Int) -> Bool {
    var pid: pid_t = 0
    return AXUIElementGetPid(found, &pid) == .success && pid == r.fixturePID &&
        value(found, kAXRoleAttribute) as? String == kAXWindowRole &&
        value(found, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole &&
        value(found, kAXMinimizedAttribute) as? Bool == false &&
        value(found, kAXTitleAttribute) as? String == title(r, index: index)
}
private func window(_ r: SplitRequest, index: Int, root: AXUIElement) -> AXUIElement? {
    guard let windows = value(root, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
    let matches = windows.filter { NPReadAXWindowNumber($0) == r.numbers[index] }
    guard matches.count == 1, let found = matches.first,
          originalWindowAttributes(found, request: r, index: index) else { return nil }
    return found
}
private func sourceFocused(_ r: SplitRequest, root: AXUIElement, source: AXUIElement,
                           record: ((String, Any) -> Void)? = nil) -> Bool {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    record?("frontPIDBefore", front as Any? ?? NSNull())
    guard front == r.fixturePID else { return false }
    let active = value(root, kAXFrontmostAttribute) as? Bool
    record?("sourceAXFrontmost", active as Any? ?? NSNull())
    guard active == true else { return false }
    var focus: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &focus)
    record?("focusedWindowError", error.rawValue)
    guard error == .success, let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() else { return false }
    let same = CFEqual(focus, source)
    record?("focusIsOriginalAX", same)
    guard same || record != nil else { return false }
    let number = NPReadAXWindowNumber(focus)
    record?("focusedWindowNumber", number)
    guard same, number == r.numbers[0] else { return false }
    let closing = NSWorkspace.shared.frontmostApplication?.processIdentifier
    record?("frontPIDAfter", closing as Any? ?? NSNull())
    return closing == r.fixturePID && fixtureIsCurrent(r)
}
private func liveFrame(_ r: SplitRequest, index: Int) -> CGRect? {
    guard let rows = PreviewCensus.windowRows(r.numbers[index]), rows.count == 1, let row = rows.first,
          row[kCGWindowOwnerPID as String] as? pid_t == r.fixturePID,
          row[kCGWindowNumber as String] as? UInt32 == r.numbers[index],
          row[kCGWindowLayer as String] as? Int == 0, row[kCGWindowIsOnscreen as String] as? Bool == true,
          let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0,
          let bounds = row[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds), SplitPickerGeometry.valid(rect) else { return nil }
    return rect
}

// Capture the exact foreign receivers while the OS is choosing the other half.
// Keep the observations on stderr so the Host can read the single action receipt
// without filling its result pipe, even on a long catalogue.
@MainActor private func traceTileBoundary(_ r: SplitRequest, root: AXUIElement, source: AXUIElement, stage: String) {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let catalog = Catalog.read()
    var facts: Object = ["event": "splitTileBoundary", "stage": stage, "uptime": ProcessInfo.processInfo.systemUptime,
        "originalPID": r.fixturePID, "originalBirth": r.fixtureBirth, "kernelBirth": OverviewProcess.kernelBirth(r.fixturePID) as Any? ?? NSNull(),
        "frontPID": front as Any? ?? NSNull(), "current": catalog?.current as Any? ?? NSNull(),
        "catalog": catalog?.kinds.sorted { $0.key < $1.key }.map { entry -> Object in ["id": entry.key, "type": entry.value] } as Any? ?? NSNull()]
    func attribute(_ receiver: AXUIElement, _ name: String, windowNumber: Bool = false) -> Object {
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(receiver, name as CFString, &raw)
        var result: Object = ["status": status.rawValue]
        if status == .success, let raw {
            if windowNumber, CFGetTypeID(raw) == AXUIElementGetTypeID() { result["number"] = NPReadAXWindowNumber(raw) }
            if CFGetTypeID(raw) == CFBooleanGetTypeID() { result["value"] = raw as? Bool }
        }
        return result
    }
    facts["fixtureFocus"] = attribute(root, kAXFocusedWindowAttribute, windowNumber: true)
    facts["sourceAXFullScreen"] = attribute(source, "AXFullScreen")
    facts["sourceAXMinimized"] = attribute(source, kAXMinimizedAttribute)
    facts["windows"] = r.numbers.enumerated().map { index, number -> Object in
        let spaces = NPReadWindowSpacesIncludingHidden(number) as? [UInt64]
        let spaceSet = Set(spaces ?? []).union([r.home])
        let reverse: [Object] = spaceSet.sorted().map { space in
            let count = (NPReadCatalogSpaceWindowNumbers(space) as? [UInt32])?.filter { $0 == number }.count
            return ["space": space, "count": count as Any? ?? NSNull()]
        }
        let retained = window(r, index: index, root: root)
        return ["number": number, "forward": spaces as Any? ?? NSNull(), "reverse": reverse,
                "fixtureAXConfirmed": retained != nil, "sameOriginalAXSource": index == 0 && retained.map { CFEqual($0, source) } == true,
                "visibleCGFrame": liveFrame(r, index: index).map(numericRect) as Any? ?? NSNull()]
    }
    if let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Object] {
        facts["visibleHostNumbers"] = visible.filter { $0[kCGWindowOwnerPID as String] as? pid_t == getppid() }.compactMap { $0[kCGWindowNumber as String] as? UInt32 }
    }
    if let data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys]) {
        FileHandle.standardError.write(data + Data([10]))
    }
}

@MainActor private func visitOriginalSplitSibling(_ r: SplitRequest, root: AXUIElement, source: AXUIElement,
                                                  screen: CGRect, initial: Object) async -> Object {
    var result = initial
    result["route"] = "systemMissionControlOriginalFullscreenTileAXPress"
    result["nonce"] = r.nonce.uuidString.lowercased()
    result["fixturePID"] = r.fixturePID; result["fixtureBirth"] = r.fixtureBirth
    result["numbers"] = r.numbers; result["home"] = r.home
    guard let native = r.nativeSpace, native > 0, native != r.home, let baseline = r.originalSpaces,
          baseline.contains(r.home), !baseline.contains(native), let input = r.originalInput, input.count == 5
    else { result["reason"] = "invalidOriginalVisitScope"; return result }
    result["nativeSpace"] = native
    func currentInput() -> [UInt32] {
        [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel].map {
            CGEventSource.counterForEventType(.hidSystemState, eventType: $0)
        }
    }
    func unchanged() -> Bool {
        nativeContext() && fixtureIsCurrent(r) && currentInput() == input && NSEvent.pressedMouseButtons == 0
    }
    func placements() -> Bool {
        guard (NPReadWindowSpacesIncludingHidden(r.numbers[0]) as? [UInt64]) == [r.home],
              (NPReadWindowSpacesIncludingHidden(r.numbers[1]) as? [UInt64]) == [native],
              let home = NPReadCatalogSpaceWindowNumbers(r.home) as? [UInt32], let full = NPReadCatalogSpaceWindowNumbers(native) as? [UInt32],
              home.filter({ $0 == r.numbers[0] }).count == 1, !home.contains(r.numbers[1]),
              full.filter({ $0 == r.numbers[1] }).count == 1, !full.contains(r.numbers[0]) else { return false }
        return NPReadCatalogSpaceType(native) == 4
    }
    func rootOfOverview(_ dock: OverviewProcess) throws -> AXUIElement? {
        try dock.verify()
        let app = AXUIElementCreateApplication(dock.pid)
        guard AXUIElementSetMessagingTimeout(app, 0.25) == .success else { throw Refusal("unreadableDockTimeout") }
        let roots = try children(app, named: "mc")
        guard roots.count <= 1, roots.allSatisfy(dock.owns) else { throw Refusal("ambiguousSignedOverview") }
        return roots.first
    }
    var ownedOverview: AXUIElement?
    do {
        let dock = try SystemDock.identity(), before = try CISnapshot.read()
        guard before.current == r.home, before.active?.type == 0, before.active?.hasUUID == true,
              before.records.filter({ $0.type == 4 && !baseline.contains($0.id) }).map(\.id) == [native],
              let index = before.records.firstIndex(where: { $0.id == native && $0.type == 4 }),
              let original = window(r,index: 0,root: root), CFEqual(original,source),
              value(source,"AXFullScreen") as? Bool == false,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == r.fixturePID,
              placements(), unchanged(), try rootOfOverview(dock) == nil else { throw Refusal("originalVisitAdmissionUnconfirmed") }
        result["orderedManagedSpaces"] = before.records.map { ["id": $0.id, "type": $0.type] as Object }
        try await Task.sleep(for: .milliseconds(80))
        guard before.sameScope(try CISnapshot.read()), placements(), unchanged(), try rootOfOverview(dock) == nil else {
            throw Refusal("originalVisitAdmissionChanged")
        }
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-g","-a","/System/Applications/Mission Control.app"]
        launcher.standardOutput = FileHandle.nullDevice; launcher.standardError = FileHandle.nullDevice
        try launcher.run()
        let launchEnd = ProcessInfo.processInfo.systemUptime + 2
        while launcher.isRunning && ProcessInfo.processInfo.systemUptime < launchEnd { try await Task.sleep(for: .milliseconds(40)) }
        guard !launcher.isRunning else { launcher.terminate(); throw Refusal("overviewLaunchTimedOut") }
        guard launcher.terminationStatus == 0 else { throw Refusal("overviewLaunchFailed") }
        result["overviewLaunched"] = true
        var previous: CITiles?, retained: CITiles?
        let openEnd = ProcessInfo.processInfo.systemUptime + 3
        repeat {
            guard unchanged(), before.sameScope(try CISnapshot.read()), placements() else { throw Refusal("originalVisitScopeChangedInOverview") }
            if let overview = try rootOfOverview(dock) {
                if let observed = ownedOverview, !CFEqual(observed,overview) { throw Refusal("ownedOverviewReplaced") }
                ownedOverview = overview
                if let tiles = try? CITiles(before), tiles.bar.dock == dock {
                    if let old = previous, old.sameObjects(tiles) { retained = tiles; break }
                    previous = tiles
                } else { previous = nil }
            }
            try await Task.sleep(for: .milliseconds(80))
        } while ProcessInfo.processInfo.systemUptime < openEnd
        guard let retained, let overview = ownedOverview, let now = try rootOfOverview(dock), CFEqual(now,overview),
              before.sameScope(try CISnapshot.read()), retained.sameObjects(try CITiles(before)),
              placements(), unchanged() else { throw Refusal("exactFullscreenTileUnconfirmed") }
        let tile = retained.elements[index]
        try retained.bar.verify(tile)
        guard supportedPress(tile), value(tile,kAXEnabledAttribute) as? Bool == true else { throw Refusal("originalFullscreenTilePressUnavailable") }
        result["tileIndex"] = index; result["dockPID"] = dock.pid; result["dockBirth"] = dock.birth
        result["tileOwnerPID"] = retained.bar.owner.pid; result["tileOwnerBirth"] = retained.bar.owner.birth
        let error = AXUIElementPerformAction(tile,kAXPressAction as CFString)
        result["issued"] = true; result["axError"] = error.rawValue
        guard error == .success else { throw Refusal("originalFullscreenTilePressRejected") }
        var reads = [Object]()
        let until = ProcessInfo.processInfo.systemUptime + 4
        repeat {
            guard unchanged() else { throw Refusal("inputOrOriginalOwnerChangedAfterTilePress") }
            let snap = try CISnapshot.read()
            guard before.display == snap.display, before.records == snap.records else { throw Refusal("originalVisitSpaceRosterChanged") }
            let overviewClosed = try rootOfOverview(dock) == nil
            let exactAX = window(r,index: 1,root: root)
            let actual = liveFrame(r,index: 1)
            let full = exactAX.flatMap { value($0,"AXFullScreen") as? Bool } == true
            let whole = actual.map { SplitPickerGeometry.near($0,screen) } == true
            let visible = snap.current == native && snap.active?.type == 4 && placements() && whole && full && overviewClosed &&
                NSWorkspace.shared.frontmostApplication?.processIdentifier == r.fixturePID
            let row: Object = ["uptime":ProcessInfo.processInfo.systemUptime,"current":snap.current,"sibling":r.numbers[1],
                               "windowFullscreen":full,"wholeVisibleFrame":whole,"overviewClosed":overviewClosed,"verified":visible]
            result["last"] = row
            if visible { reads.append(row) } else { reads.removeAll() }
            if reads.count == 2 {
                result["arrived"] = true; result["status"] = "OBSERVED"
                result["verifiedInputAfter"] = input; result["readbacks"] = reads
                return result
            }
            try await Task.sleep(for: .milliseconds(80))
        } while ProcessInfo.processInfo.systemUptime < until
        throw Refusal("originalFullscreenTileDidNotReturnTwiceAsCurrentAndVisible")
    } catch {
        result["reason"] = (error as? Refusal)?.reason ?? String(describing:error)
        // Close only this call's own observed overview on the same original
        // scope. A replacement or any external input must remain untouched.
        if let ownedOverview, unchanged(), placements(), let dock = try? SystemDock.identity(),
           let current = try? rootOfOverview(dock), CFEqual(current,ownedOverview) {
            var actions: CFArray?
            if AXUIElementCopyActionNames(current,&actions) == .success, (actions as? [String])?.contains(kAXCancelAction) == true {
                result["ownedOverviewCancelError"] = AXUIElementPerformAction(current,kAXCancelAction as CFString).rawValue
            }
        }
        return result
    }
}

private struct PickerDividerObservation {
    let number: UInt32, sample: Double, frame: CGRect, layer: Int
    let rows: [Object], evidence: Object
}

// This is a read of the fixture's actual framework-created window and its
// WindowServer surface. It does not authorize an action on either document.
private func physicalDivider(_ r: SplitRequest, source: AXUIElement, screen: CGRect, checking: (String) -> Void)
    -> PickerDividerObservation? {
    checking("scopedFixtureState")
    guard let directory = r.fixtureDirectory, let tile = r.originalTile,
          let path = realPath(directory) else { return nil }
    let descriptor=open(path+"/state.json", O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
    guard descriptor >= 0 else {return nil}
    let fd=FileHandle(fileDescriptor:descriptor,closeOnDealloc:false)
    defer { try? fd.close() }
    var file = stat()
    guard fstat(fd.fileDescriptor, &file) == 0, file.st_mode & S_IFMT == S_IFREG, file.st_uid == getuid(),
          (1...65536).contains(file.st_size), let bytes = try? fd.read(upToCount: Int(file.st_size)),
          bytes.count == file.st_size, let state = try? JSONDecoder().decode(SplitDividerState.self, from: bytes) else { return nil }
    checking("freshOriginalFixtureAndUnobstructedDivider")
    guard let divider = state.original(nonce:r.nonce,pid:r.fixturePID,birth:r.fixtureBirth,numbers:r.numbers,
                                       since:tile.began,now:ProcessInfo.processInfo.systemUptime) else {return nil}
    checking("actualDividerAndSourceGeometry")
    guard let ax = splitFrame(source), let left = liveFrame(r, index: 0),
          let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly,kCGNullWindowID) as? [Object],
          let row = rows.first(where: { $0[kCGWindowNumber as String] as? UInt32 == divider.number }),
          row[kCGWindowOwnerPID as String] as? pid_t == r.fixturePID, let layer = row[kCGWindowLayer as String] as? Int,
          row[kCGWindowIsOnscreen as String] as? Bool == true, row[kCGWindowAlpha as String] as? Double == 1,
          let bounds = row[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation:bounds) else { return nil }
    let appKit = CGRect(x:divider.frame[0],y:divider.frame[1],width:divider.frame[2],height:divider.frame[3])
    guard SplitPickerGeometry.originalDivider(screen:screen,leftAX:ax,leftCG:left,appKitFrame:appKit,cgFrame:frame) else {return nil}
    let evidence: Object = ["pid":state.pid,"birth":state.birth,"source":r.numbers[0],"sibling":r.numbers[1],
        "nonce":state.nonce.uuidString,"divider":divider.number,"appKitDividerFrame":divider.frame,
        "cgDividerFrame":numericRect(frame),"layer":layer,"sourceAXFrame":numericRect(ax),"sourceCGFrame":numericRect(left),
        "unobstructedFixture":state.nativeSplitPicker.unobstructed,"sampleUptime":state.uptime,"readEnd":ProcessInfo.processInfo.systemUptime]
    return .init(number:divider.number,sample:state.uptime,frame:frame,layer:layer,rows:rows,evidence:evidence)
}

// Escape additionally needs the original chooser to own both the physical
// hit and the AX receiver. Seeing its divider alone is insufficient.
private func originalDivider(_ r: SplitRequest, root: AXUIElement, source: AXUIElement, screen: CGRect, checking: (String) -> Void)
    -> (number: UInt32, sample: Double, cancel: AXUIElement?, evidence: Object)? {
    guard let divider = physicalDivider(r, source:source, screen:screen, checking:checking), divider.layer == 0 else { return nil }
    let frame = divider.frame, rows = divider.rows
    checking("topVisibleDivider")
    let center = CGPoint(x:frame.midX,y:frame.midY)
    // Unknown entries or occlusion at the actual native divider fail closed.
    for surface in rows {
        guard let alpha = surface[kCGWindowAlpha as String] as? Double, alpha.isFinite else {return nil}
        if alpha == 0 {continue}
        guard let bounds = surface[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation:bounds) else {return nil}
        if !rect.contains(center) {continue}
        guard surface[kCGWindowNumber as String] as? UInt32 == divider.number else {return nil}
        break
    }
    checking("originalFocusedDocument")
    guard sourceFocused(r,root:root,source:source), let focused = value(root,kAXFocusedUIElementAttribute),
          CFGetTypeID(focused) == AXUIElementGetTypeID(), hasAncestor(focused as! AXUIElement, source, owner:r.fixturePID) else {return nil}
    checking("dividerAXHit")
    var hit: AXUIElement?
    let system=AXUIElementCreateSystemWide()
    guard AXUIElementSetMessagingTimeout(system,0.12) == .success,
          AXUIElementCopyElementAtPosition(system,Float(center.x),Float(center.y),&hit) == .success, let hit else {return nil}
    // Prefer a cancel action on the original divider. No action is sent to
    // the document, its fields, or an unidentified signed system surface.
    var node: AXUIElement? = hit, cancel: AXUIElement?, boundHit=false
    for _ in 0..<16 {
        guard let current=node else {break}
        var owner:pid_t=0
        guard AXUIElementGetPid(current,&owner) == .success, owner == r.fixturePID,
              let role=value(current,kAXRoleAttribute) as? String else {return nil}
        if [kAXMenuRole,kAXMenuItemRole,kAXMenuBarRole,kAXSheetRole,"AXPopover"].contains(role) ||
            value(current,kAXSubroleAttribute) as? String == kAXDialogSubrole {return nil}
        if [kAXWindowRole,kAXSplitterRole].contains(role), NPReadAXWindowNumber(current) == divider.number {
            boundHit=true
            var actions:CFArray?
            guard AXUIElementCopyActionNames(current,&actions) == .success, let names=actions as? [String] else {return nil}
            if names.contains(kAXCancelAction) {cancel=current}
            break
        }
        // AX may report the document behind the divider. Its actions say
        // nothing about the chooser and cannot authorize a fallback key.
        if CFEqual(current, source) {return nil}
        node=keyPoint(current)
    }
    guard boundHit else {return nil}
    var evidence = divider.evidence
    evidence["dividerOwnsCGHit"] = true
    evidence["focusedOriginalDocument"] = true
    evidence["boundAXCancelAvailable"] = cancel != nil
    return (divider.number,divider.sample,cancel,evidence)
}

/// Observe the original Host panel while its main actor is waiting for this input helper.
/// This sampler neither supplies a picker hit nor authorizes or delays input to obtain more samples.
private final class OriginalPanelObservation: @unchecked Sendable {
    private let pid: pid_t, birth: UInt64, number: UInt32, display: CGDirectDisplayID
    private let nonce: UUID, operation: String, source: UInt32, native: UInt64?
    private let queue = DispatchQueue(label: "nearpane.acceptance.original-panel")
    private let timer: DispatchSourceTimer

    private static func object(_ url: URL) -> Object? {
        guard let data = try? Data(contentsOf: url), let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return json as? Object
    }

    @MainActor init?(_ r: SplitRequest, display: CGDirectDisplayID) {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let displayUUID = UUID(uuidString: CFUUIDCreateString(nil, uuid) as String),
              let executable = processPath(getppid()), let born = OverviewProcess.kernelBirth(getppid()) else { return nil }
        if r.operation == "tile" {
            guard r.originalSpaces?.contains(r.home) == true, Catalog.read()?.displayUUID == displayUUID else { return nil }
        } else {
            guard ["pair", "cancelPicker"].contains(r.operation), let tile = r.originalTile, tile.nonce == r.nonce,
                  tile.fixturePID == r.fixturePID, tile.fixtureBirth == r.fixtureBirth, tile.numbers == r.numbers,
                  tile.home == r.home, tile.display == displayUUID, let native = r.nativeSpace, native > 0 else { return nil }
        }
        let phase = r.hostPhase.map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: executable)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let config = Self.object(phase.appendingPathComponent("config.json")),
              (config["nonce"] as? String).flatMap(UUID.init(uuidString:)) == r.nonce,
              let files = try? FileManager.default.contentsOfDirectory(at: phase, includingPropertiesForKeys: nil) else { return nil }
        let original = Set(files.compactMap { requestURL -> UInt32? in
            let name = requestURL.lastPathComponent
            guard name.hasPrefix("r4-press-"), name.hasSuffix(".request.json"), let request = Self.object(requestURL),
                  (request["nonce"] as? String).flatMap(UUID.init(uuidString:)) == r.nonce,
                  let host = request["host"] as? Object, host["birth"] as? UInt64 == born, host["pid"] as? pid_t == getppid(),
                  let path = host["executable"] as? String, realPath(path) == executable,
                  let panel = host["number"] as? UInt32, panel > 0 else { return nil }
            let resultURL = phase.appendingPathComponent(String(name.dropLast(".request.json".count)) + ".result.json")
            guard let press = Self.object(resultURL), (press["nonce"] as? String).flatMap(UUID.init(uuidString:)) == r.nonce,
                  press["issued"] as? Bool == true, press["axError"] as? Int == 0,
                  let proof = press["discoveredPanelIdentity"] as? Object,
                  proof["source"] as? String == "AXWindowsCanonicalDiscovery", proof["ownerMatches"] as? Bool == true,
                  proof["canonicalNumber"] as? UInt32 == panel, proof["expectedNumber"] as? UInt32 == panel,
                  proof["canonicalNumberRead"] as? Int == 0, proof["ownerRead"] as? Int == 0,
                  let discovered = proof["uptime"] as? Double, discovered.isFinite, discovered > 0,
                  let input = press["inputUptime"] as? Double, input.isFinite, discovered <= input,
                  let button = press["prePress"] as? Object,
                  ["sameOriginalElement", "sameRetainedPanel", "windowMatches", "ownerMatches", "insidePanel"]
                    .allSatisfy({ button[$0] as? Bool == true }),
                  let context = press["prePressContext"] as? Object,
                  ["configurationBytes", "parentSignatureAndIdentity", "onScreenCGPanel"]
                    .allSatisfy({ context[$0] as? Bool == true }) else { return nil }
            return panel
        })
        guard original.count == 1, let panel = original.first else { return nil }
        self.pid = getppid(); self.birth = born; self.number = panel; self.display = display
        self.nonce = r.nonce; self.operation = r.operation; self.source = r.numbers[0]; self.native = r.nativeSpace
        self.timer = DispatchSource.makeTimerSource(queue: queue)
    }

    func start() {
        queue.sync { sample("opening") }
        timer.setEventHandler { [weak self] in self?.sample("duringHelper") }
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.resume()
    }

    func finish() {
        timer.cancel()
        queue.sync { sample("closing") }
    }

    private func sample(_ phase: String) {
        let began = ProcessInfo.processInfo.systemUptime
        var panel = number
        let visible = NPReadVisibleWindowDescriptions(&panel, 1) as? [Object]
        let all = PreviewCensus.windowRows(number)
        let screen = CGDisplayBounds(display)
        let forward = NPReadWindowSpacesIncludingHidden(source) as? [UInt64]
        let back = native.flatMap { NPReadCatalogSpaceWindowNumbers($0) as? [UInt32] }
        var row: Object = ["event": "originalPickerPanelRead", "phase": phase, "operation": operation,
            "nonce": nonce.uuidString, "hostPID": pid, "hostBirth": birth, "originalPanel": number,
            "displayID": display, "screenFrame": numericRect(screen), "started": began,
            "source": source, "nativeSpace": native as Any? ?? NSNull(), "sourceForward": forward as Any? ?? NSNull(),
            "reverseSourceCount": back?.filter { $0 == source }.count as Any? ?? NSNull(),
            "panelCGVisibleCount": visible?.count as Any? ?? NSNull(), "panelCGDescriptionCount": all?.count as Any? ?? NSNull()]
        // Keep the full, read-only inventory on both sides of each native operation.
        // An empty type-3 Space has no implied owner or deletion authority.
        if phase == "opening" || phase == "closing" {
            let before = NPReadAllSpaceNumbers() as? [UInt64]
            let kinds = before?.map { id -> Object in ["id": id, "type": Int(NPReadCatalogSpaceType(id))] }
            let after = NPReadAllSpaceNumbers() as? [UInt64]
            row["allSpacesBefore"] = before as Any? ?? NSNull()
            row["allSpaceTypes"] = kinds as Any? ?? NSNull()
            row["allSpacesAfter"] = after as Any? ?? NSNull()
        }
        let live = getppid() == pid && OverviewProcess.kernelBirth(pid) == birth && CGDisplayIsActive(display) != 0 && !screen.isEmpty
        var classification = "UNKNOWN"
        if let original = all?.first, all?.count == 1, original[kCGWindowNumber as String] as? UInt32 == number,
           original[kCGWindowOwnerPID as String] as? pid_t == pid {
            row["panelCGPID"] = pid
            row["panelCGOnscreen"] = original[kCGWindowIsOnscreen as String] ?? NSNull()
            row["panelCGAlpha"] = original[kCGWindowAlpha as String] ?? NSNull()
            row["panelCGLayer"] = original[kCGWindowLayer as String] ?? NSNull()
            if let bounds = original[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) {
                let intersection = screen.intersection(rect)
                row["panelCGFrame"] = numericRect(rect)
                row["frameIntersectionWithDisplay"] = intersection.isEmpty ? [] : numericRect(intersection)
                if live, let v = visible?.first, visible?.count == 1, v[kCGWindowOwnerPID as String] as? pid_t == pid,
                   v[kCGWindowNumber as String] as? UInt32 == number, let vb = v[kCGWindowBounds as String] as? NSDictionary,
                   CGRect(dictionaryRepresentation: vb) == rect, let alpha = v[kCGWindowAlpha as String] as? Double,
                   alpha == original[kCGWindowAlpha as String] as? Double, original[kCGWindowIsOnscreen as String] as? Bool == true {
                    classification = alpha > 0 && !intersection.isEmpty ? "intersectsDisplay" : "clear"
                }
            }
            if live, visible?.isEmpty == true, (original[kCGWindowIsOnscreen as String] as? Bool) != true { classification = "clear" }
        } else if live, all?.isEmpty == true, visible?.isEmpty == true { classification = "clear" }
        row["physicalCoverage"] = classification
        row["ended"] = ProcessInfo.processInfo.systemUptime
        if var bytes = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
            bytes.append(10)
            FileHandle.standardError.write(bytes)
        }
    }
}

@MainActor private func perform(_ r: SplitRequest) async -> Object {
    var result: Object = ["schema": 1, "status": "BLOCKED", "issued": false, "operation": r.operation,
                          "qualificationGranted": false, "physicalGestureClaimed": false]
    func blocked(_ reason: String) -> Object { result["reason"] = reason; return result }
    guard ["tile", "pair", "cancelPicker", "visitOriginalSplitSibling", "wallpaperEnter", "wallpaperReturn"].contains(r.operation), r.numbers.count == 2,
          r.numbers.allSatisfy({ $0 > 0 }), Set(r.numbers).count == 2, r.home > 0 else { return blocked("invalidRequest") }
    guard nativeContext(), NPReadOnlySpacesOpen() == 1, fixtureIsCurrent(r) else { return blocked("nativeContextOrFixtureIdentityUnavailable") }
    guard let targetDisplay = try? CISnapshot.bind(home: r.home, display: r.originalTile?.display) else {
        return blocked("originalDisplayHomeUnavailable")
    }
    defer { CISnapshot.unbind() }
    let screens = NSScreen.screens.filter { screen in
        guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
        return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String) == targetDisplay
    }
    guard screens.count == 1, let screen = screens.first,
          let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
          let catalog = Catalog.read(), catalog.displayUUID == targetDisplay, catalog.kinds[r.home] == 0 else {
        return blocked("originalDisplayHomeUnavailable")
    }
    let panelObservation = OriginalPanelObservation(r, display: display)
    panelObservation?.start()
    defer { panelObservation?.finish() }
    if ["tile", "pair", "cancelPicker"].contains(r.operation) { result["originalPanelObserverBound"] = panelObservation != nil }
    let screenFrame = CGDisplayBounds(display), counters = inputCounters()
    let root = AXUIElementCreateApplication(r.fixturePID)
    _ = AXUIElementSetMessagingTimeout(root, 0.12)
    guard let source = window(r, index: 0, root: root) else { return blocked("originalSourceAXWindowUnavailable") }
    if r.operation == "visitOriginalSplitSibling" { return await visitOriginalSplitSibling(r, root: root, source: source, screen: screenFrame, initial: result) }
    func beforeInput() -> Bool {
        nativeContext() && fixtureIsCurrent(r) && inputCounters() == counters && NSEvent.pressedMouseButtons == 0 &&
            Catalog.read()?.displayUUID == targetDisplay
    }
    if r.operation == "wallpaperEnter" || r.operation == "wallpaperReturn" {
        guard let marker = r.marker, marker > 0, CGPreflightPostEventAccess(),
              let xy = r.desktopPoint, xy.count == 2, xy.allSatisfy(\.isFinite),
              let center = r.sourceCenter, center.count == 2, center.allSatisfy(\.isFinite) else { return blocked("invalidWallpaperInput") }
        let point = CGPoint(x: xy[0], y: xy[1]), original = CGPoint(x: center[0], y: center[1])
        func hit(_ point: CGPoint) -> Int {
            NSWindow.windowNumber(at: .init(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).maxY - point.y),
                                  belowWindowWithWindowNumber: 0)
        }
        let beforeHover = hit(point)
        let backdrop = WallpaperInputProbe.window(beforeHover, fixturePID: r.fixturePID)
        guard catalog.current == r.home, let homeUUID = catalog.ordinaryUUID, let displayUUID = catalog.displayUUID,
              let hardwareUUID = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              displayUUID == UUID(uuidString: CFUUIDCreateString(nil, hardwareUUID) as String),
              let surface = WallpaperInputProbe.Surface(backdrop, birth: (backdrop["pid"] as? pid_t).flatMap(OverviewProcess.kernelBirth)),
              surface.number == beforeHover else { return blocked("originalWallpaperIdentityUnavailable") }
        result["originalWallpaper"] = ["home": r.home, "homeUUID": homeUUID.uuidString, "displayUUID": displayUUID.uuidString,
            "window": surface.number, "pid": surface.pid, "birth": surface.birth, "layer": surface.layer, "point": xy, "sourceCenter": center,
            "screenFrame": numericRect(screenFrame), "inputCounters": counters] as Object
        var checks = [Object]()
        func sameDesktop(_ current: Catalog?) -> Bool {
            return current?.displayUUID == displayUUID && current?.current == r.home && current?.ordinaryUUID == homeUUID &&
                CGDisplayBounds(display) == screenFrame
        }
        func matches(_ phase: String, hover: Bool) -> Bool {
            let observed = hit(point)
            let sample = WallpaperInputProbe.sample(at: point, physical: observed, fixturePID: r.fixturePID)
            let physical = sample["physicalWindow"] as? Object
            let pid = physical?["pid"] as? pid_t
            let born = pid.flatMap { OverviewProcess.kernelBirth($0) }
            var row: Object = ["phase": phase, "sample": sample, "physicalHit": observed, "birth": born as Any? ?? NSNull()]
            defer {
                row["ended"] = ProcessInfo.processInfo.systemUptime
                checks.append(row)
                result["wallpaperChecks"] = checks
            }
            func fail(_ reason: String) -> Bool { row["rejected"] = reason; return false }
            guard observed == beforeHover, WallpaperInputProbe.Surface(physical, birth: born) == surface
                else { return fail("originalDesktopSurface") }
            guard sample["verifiedBlank"] as? Bool == true else { return fail("blankDesktopPoint") }
            if hover && !WallpaperInputProbe.stableTarget(before: beforeHover, observed: observed, sample: sample) {
                return fail("pointerAtOriginalPoint")
            }
            guard nativeContext(), fixtureIsCurrent(r) else { return fail("sessionOrFixtureIdentity") }
            let now = inputCounters()
            row["inputCounters"] = now
            let buttons = NSEvent.pressedMouseButtons, plain = NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty
            row["pressedButtons"] = buttons
            row["plainModifiers"] = plain
            guard now == counters, buttons == 0, plain else { return fail("userInput") }
            let current = Catalog.read()
            row["current"] = current?.current as Any? ?? NSNull()
            row["homeUUID"] = current?.ordinaryUUID?.uuidString as Any? ?? NSNull()
            row["displayUUID"] = current?.displayUUID?.uuidString as Any? ?? NSNull()
            guard sameDesktop(current),
                  screenFrame.contains(point), screenFrame.contains(original) else { return fail("originalDisplayOrDesktop") }
            guard membership(r.numbers[0], r.home) else { return fail("sourceHomeMembership") }
            let retained = window(r, index: 0, root: root)
            row["sourceAXFound"] = retained != nil
            guard let retained, CFEqual(retained, source) else { return fail("originalSourceAX") }
            let centerHit = hit(original)
            row["sourceCenterHit"] = centerHit
            if r.operation == "wallpaperEnter" {
                guard sourceFocused(r, root: root, source: retained, record: { row[$0] = $1 }) else { return fail("originalSourceFocus") }
                guard centerHit == Int(r.numbers[0]), liveFrame(r, index: 0)?.contains(original) == true
                    else { return fail("sourceCenterOrFrame") }
            } else {
                guard centerHit != Int(r.numbers[0]), WallpaperRevealMonitor.isBlankDesktop(at: original, windowNumber: centerHit)
                    else { return fail("originalCenterNotRevealed") }
            }
            if hover {
                guard CGEvent(source: nil)?.location == point else { return fail("pointerMovedDuringRead") }
            }
            return true
        }
        guard matches("opening", hover: false), let originalPointer = CGEvent(source: nil)?.location,
              let src = CGEventSource(stateID: .privateState),
              let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
              let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left),
              matches("beforeApproach", hover: false) else { return blocked("wallpaperOrOriginalFixtureChangedBeforeClick") }
        for event in [down, up] {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.eventSourceUserData, value: marker)
        }
        // Pointer movement can uncover a panel or a desktop item. Keep the original HID
        // counters and re-read both the desktop and the retained fixture after hovering.
        guard CGWarpMouseCursorPosition(point) == .success else { return blocked("wallpaperPointerUnavailable") }
        var sent = false
        defer {
            if !sent, sameDesktop(Catalog.read()), NSEvent.pressedMouseButtons == 0, screenFrame.contains(originalPointer),
               inputCounters() == counters, CGEvent(source: nil)?.location == point {
                CGWarpMouseCursorPosition(originalPointer)
            }
        }
        move.post(tap: .cgSessionEventTap)
        for (index, delay) in [40, 60].enumerated() {
            try? await Task.sleep(for: .milliseconds(delay))
            let matched = matches("hover-\(index + 1)", hover: true)
            result["beforeClick"] = checks.suffix(index + 1).compactMap { $0["sample"] }
            guard matched else { return blocked("wallpaperChangedDuringPointerApproach") }
        }
        // The original Host classifies its own event. This separate listener only observes
        // this program's marked input, and never supplies evidence to the Host.
        var observedEvent: Object?
        let listener = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { e in
            guard observedEvent == nil, let cg = e.cgEvent, cg.getIntegerValueField(.eventSourceUserData) == marker,
                  cg.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) else { return }
            let physical = hit(cg.location)
            let reported = Int(cg.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent))
            let underPointer = Int(cg.getIntegerValueField(.mouseEventWindowUnderMousePointer))
            observedEvent = ["received": ProcessInfo.processInfo.systemUptime, "eventUptime": e.timestamp,
                "marker": marker, "senderPID": getpid(), "pointMatchesRequest": cg.location == point,
                "reportedMatchesPhysical": reported > 0 && reported == physical,
                "underPointerMatchesPhysical": underPointer > 0 && underPointer == physical,
                "eventReported": WallpaperInputProbe.window(reported, fixturePID: r.fixturePID),
                "eventUnderPointer": WallpaperInputProbe.window(underPointer, fixturePID: r.fixturePID),
                "physical": WallpaperInputProbe.sample(at: cg.location, physical: physical, fixturePID: r.fixturePID)]
        }
        defer { if let listener { NSEvent.removeMonitor(listener) } }
        guard matches("beforeMouseDown", hover: true) else { return blocked("wallpaperChangedImmediatelyBeforeClick") }
        let finalSession = nativeContext(), finalFixture = fixtureIsCurrent(r), finalDesktop = sameDesktop(Catalog.read())
        let finalHit = hit(point)
        let finalBlank = finalHit == beforeHover && WallpaperRevealMonitor.isBlankDesktop(at: point, windowNumber: finalHit)
        let buttons = NSEvent.pressedMouseButtons
        let plain = NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty
        let finalInput = inputCounters()
        let pointerMatches = CGEvent(source: nil)?.location == point
        result["beforePost"] = ["session": finalSession, "fixture": finalFixture, "desktop": finalDesktop, "pressedButtons": buttons,
            "plainModifiers": plain, "hit": finalHit, "blankAtHit": finalBlank, "inputCounters": finalInput, "pointerAtPoint": pointerMatches] as Object
        guard finalSession, finalFixture, finalDesktop, finalBlank, finalInput == counters, pointerMatches, buttons == 0, plain else {
            return blocked("wallpaperChangedImmediatelyBeforeClick")
        }
        let start = ProcessInfo.processInfo.systemUptime
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        sent = true
        result["status"] = "ISSUED"; result["issued"] = true; result["marker"] = marker
        result["senderPID"] = getpid(); result["began"] = start; result["ended"] = ProcessInfo.processInfo.systemUptime
        var after = [Object]()
        for delay in [0, 100, 250] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            after.append(WallpaperInputProbe.sample(at: point, physical: hit(point), fixturePID: r.fixturePID))
        }
        result["afterClick"] = after
        result["independentMarkedEvent"] = observedEvent as Any? ?? NSNull()
        return result
    }
    if r.operation == "tile" {
        guard catalog.current == r.home, membership(r.numbers[0], r.home),
              sourceFocused(r, root: root, source: source), value(source, "AXFullScreen") as? Bool == false,
              let ax = splitFrame(source), let cg = liveFrame(r, index: 0),
              SplitPickerGeometry.near(ax, cg), screenFrame.contains(cg) else { return blocked("sourceIsNotFocusedOrdinaryWindow") }
        let (choices, _) = lifecycleLeftMenu(root)
        result["menuMatches"] = choices.count
        guard choices.count == 1, let choice = choices.first, supportedPress(choice.0) else { return blocked("uniqueSystemFullscreenLeftMenuUnavailable") }
        let probe = ProcessInfo.processInfo.environment["NEARPANE_SPLIT_BOUNDARY_DIAGNOSTIC"] == "1"
        if probe {
            result["originalSourceCGFrame"] = numericRect(cg)
            traceTileBoundary(r, root: root, source: source, stage: "beforeMenu")
        }
        let (fresh, _) = lifecycleLeftMenu(root)
        var owner: pid_t = 0
        guard fresh.count == 1, let checked = fresh.first, CFEqual(choice.0, checked.0), choice.1 == checked.1,
              AXUIElementGetPid(checked.0, &owner) == .success, owner == r.fixturePID,
              beforeInput(), sourceFocused(r, root: root, source: source),
              Catalog.read()?.current == r.home, membership(r.numbers[0], r.home) else { return blocked("systemMenuChangedBeforeInput") }
        let trackingRequested = ProcessInfo.processInfo.environment["NEARPANE_SPLIT_TRACK_WINDOW_MENU"] == "1"
        var tracking: OriginalSplitMenuTracker?
        var scopeFailures = [Object]()
        func sameMenuScope() -> Bool {
            func reject(_ field: String, _ details: Object = [:]) -> Bool {
                if scopeFailures.count < 12 {
                    var row = details
                    row["field"] = field
                    row["uptime"] = ProcessInfo.processInfo.systemUptime
                    scopeFailures.append(row)
                    result["originalMenuScopeFailures"] = scopeFailures
                }
                return false
            }
            guard beforeInput() else {
                return reject("fixtureSessionOrInput", ["trustedSession": nativeContext(), "originalFixture": fixtureIsCurrent(r),
                    "inputCounters": inputCounters(), "initialCounters": counters, "pressedButtons": NSEvent.pressedMouseButtons])
            }
            guard let displayUUID = catalog.displayUUID, let homeUUID = catalog.ordinaryUUID,
                  let now = Catalog.read(), now.current == r.home, now.kinds[r.home] == 0,
                  now.displayUUID == displayUUID, now.ordinaryUUID == homeUUID else { return reject("originalDesktop") }
            guard membership(r.numbers[0], r.home) else {
                let forward = NPReadWindowSpaces(r.numbers[0]) as? [UInt64]
                let reverse = (NPReadCatalogSpaceWindowNumbers(r.home) as? [UInt32])?.filter { $0 == r.numbers[0] }.count
                return reject("originalMembership", ["recheckForward": forward as Any? ?? NSNull(), "recheckReverseCount": reverse as Any? ?? NSNull()])
            }
            // The source was uniquely enrolled before opening the menu. AppKit
            // can stop servicing whole-app window enumeration during tracking;
            // continue checking the retained original, not a newly discovered proxy.
            let retained = source, number = NPReadAXWindowNumber(source)
            guard number == r.numbers[0], originalWindowAttributes(retained, request: r, index: 0) else {
                return reject("originalWindow", ["originalSourceNumber": number])
            }
            guard value(retained, "AXFullScreen") as? Bool == false else { return reject("ordinaryWindow") }
            guard let physical = liveFrame(r, index: 0), let logical = splitFrame(retained),
                  SplitPickerGeometry.near(physical, cg), SplitPickerGeometry.near(logical, ax) else { return reject("originalFrames") }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == r.fixturePID else { return reject("frontmostOwner") }
            return true
        }
        if trackingRequested {
            guard AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.12) == .success else {
                return blocked("originalMenuReadTimeoutUnavailable")
            }
            var chain: Object = [:]
            tracking = await OriginalSplitMenuTracker.prepare(root: root, source: source, left: checked.0, pid: r.fixturePID,
                                                              birth: r.fixtureBirth, scope: sameMenuScope) { chain = $0 }
            result["originalMenuChain"] = chain
            result["menuOwnerPID"] = r.fixturePID
            result["menuOwnerBirth"] = r.fixtureBirth
            result["menuSource"] = r.numbers[0]
            guard tracking != nil else { return blocked("originalWindowFullscreenSubmenuChainUnavailable") }
        }
        defer { tracking?.watch.stop() }
        if let tracker = tracking {
            let opened = await tracker.enter(scope: sameMenuScope) { level in
                if probe {
                    traceTileBoundary(r, root: root, source: source,
                                      stage: level == 0 ? "originalWindowMenuOpen" : "originalFullScreenSubmenuOpen")
                }
            }
            guard opened else {
                result["menuCleanup"] = await tracker.cancelOwnedMenus(scope: sameMenuScope)
                result["menuTracking"] = tracker.receipt
                return blocked("originalMenuTrackingOrFinalReceiverUnverified")
            }
        }
        let origin: Double, error: AXError
        if let tracking {
            guard let sent = tracking.sendLeft(scope: {
                sourceFocused(r, root: root, source: source) && sameMenuScope()
            }),
                  let dispatch = tracking.lastDispatch, let began = dispatch["began"] as? Double else {
                result["menuCleanup"] = await tracking.cancelOwnedMenus(scope: sameMenuScope)
                result["menuTracking"] = tracking.receipt
                return blocked("originalLeftItemUnavailableImmediatelyBeforePress")
            }
            origin = began
            error = sent
            result["leftPressBegan"] = began
            result["leftPressEnded"] = dispatch["ended"]
            if error != .success { result["menuCleanup"] = await tracking.cancelOwnedMenus(scope: sameMenuScope) }
        } else {
            origin = ProcessInfo.processInfo.systemUptime
            error = AXUIElementPerformAction(checked.0, kAXPressAction as CFString)
        }
        if error == .success, let displayID = catalog.displayUUID, let homeUUID = catalog.ordinaryUUID {
            result["originalTile"] = ["nonce": r.nonce.uuidString, "fixturePID": r.fixturePID, "fixtureBirth": r.fixtureBirth,
                "numbers": r.numbers, "home": r.home, "began": origin, "input": counters,
                "display": displayID.uuidString, "homeUUID": homeUUID.uuidString] as Object
        }
        if probe, error == .success {
            for milliseconds in [0, 150, 500, 1500, 3000] {
                let delay = origin + Double(milliseconds) / 1000 - ProcessInfo.processInfo.systemUptime
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard OverviewProcess.kernelBirth(r.fixturePID) == r.fixtureBirth else { break }
                traceTileBoundary(r, root: root, source: source, stage: "afterMenu" + String(milliseconds))
            }
        }
        if let tracking { result["menuTracking"] = tracking.receipt }
        result["status"] = "ISSUED"; result["issued"] = true; result["axError"] = error.rawValue
        result["route"] = "systemFullscreenLeftMenuAXPress"
        return result
    }
    func originalSourceSplit() -> UInt64? {
        let raw = NPReadWindowSpacesIncludingHidden(r.numbers[0]) as? [UInt64]
        // Older single-membership callers supplied only the original home.
        guard let original = r.originalSpaces ?? (raw?.count == 1 ? [r.home] : nil),
              let catalogue = Catalog.read(), catalogue.kinds[r.home] == 0,
              let retained = window(r, index: 0, root: root), CFEqual(retained, source), liveFrame(r, index: 0) != nil,
              value(source, "AXFullScreen") as? Bool == true else { return nil }
        return NativeSplitMembership.space(window: r.numbers[0], home: r.home, original: original, source: true,
                                          managedKind: { catalogue.kinds[$0] })
    }
    guard let target = window(r, index: 1, root: root), let split = originalSourceSplit()
    else { return blocked("sourceNativeFullscreenSpaceUnavailable") }
    if membership(r.numbers[1], split) {
        result["status"] = "OBSERVED"; result["alreadyTogether"] = true
        result["reason"] = "bothFixtureMembersAlreadyInSameNativeFullscreenSpace"
        return result
    }
    guard [r.home, split].contains(catalog.current), membership(r.numbers[1], r.home) else { return blocked("targetOriginalHomeMembershipUnavailable") }
    let owners: [OverviewProcess]
    do { owners = try OverviewAgent.allCases.compactMap { try OverviewProcess.current($0) } }
    catch { return blocked("signedSystemPickerOwnerUnavailable") }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    guard front == r.fixturePID || owners.contains(where: { $0.pid == front }) else { return blocked("pickerIsNotInForeground") }
    func readPicker(markerOnly: Bool = false) -> SplitPickerMatch {
        readSplitPicker(title: title(r, index: 1), session: r.nonce, screen: screenFrame,
                        fixture: r.fixturePID, numbers: r.numbers, source: source, target: target,
                        presentNativeHalf: Catalog.read()?.current == r.home,
                        owners: owners, markerOnly: markerOnly, requiresMarkerIdentifier: true)
    }
    func pairDivider(_ key: String) -> PickerDividerObservation? {
        guard let tile = r.originalTile, tile.nonce == r.nonce, tile.fixturePID == r.fixturePID,
              tile.fixtureBirth == r.fixtureBirth, tile.numbers == r.numbers, tile.home == r.home,
              tile.input == counters, r.nativeSpace == split, let fresh = Catalog.read(),
              fresh.current == r.home, fresh.displayUUID == tile.display, fresh.ordinaryUUID == tile.homeUUID,
              originalSourceSplit() == split, beforeInput() else { return nil }
        let observation = physicalDivider(r, source:source, screen:screenFrame) { result[key + "Boundary"] = $0 }
        result[key] = observation?.evidence
        return observation
    }
    // A separate disposable cohort asks the original Host to cancel at precisely
    // the point where it would otherwise pair. No picker input has been posted.
    if let cancelNonce = ProcessInfo.processInfo.environment["NEARPANE_SPLIT_CANCEL_FIXTURE"] {
        guard UUID(uuidString: cancelNonce) == r.nonce, let tile = r.originalTile,
              tile.nonce == r.nonce, tile.fixturePID == r.fixturePID, tile.fixtureBirth == r.fixtureBirth,
              tile.numbers == r.numbers, tile.home == r.home, tile.input == counters,
              r.nativeSpace == split, catalog.current == r.home, catalog.ordinaryUUID == tile.homeUUID,
              catalog.displayUUID == tile.display, catalog.kinds[split] == 4, beforeInput()
        else { return blocked("independentCancelOriginalContextUnavailable") }
        result["cancelFixtureNonce"] = r.nonce.uuidString
        result["nativeSpace"] = split
        result["source"] = r.numbers[0]
        if r.operation == "pair" { return blocked("independentFixtureRequestedCancel") }
    }
    let needsDivider = r.operation == "pair" && r.originalTile != nil
    var firstDivider = needsDivider ? pairDivider("openingDivider") : nil
    var match = readPicker()
    if needsDivider, match.reason == "pickerNativeHalfPresentationUnverified", let tile = r.originalTile {
        // Returning the companions and presenting their native picker thumbnails
        // are separate observations. Wait only for this known presentation transition.
        let deadline = tile.began + 7
        func originalPickerContext() -> Bool {
            guard tile.began.isFinite, tile.began <= ProcessInfo.processInfo.systemUptime,
                  tile.nonce == r.nonce, tile.fixturePID == r.fixturePID, tile.fixtureBirth == r.fixtureBirth,
                  tile.numbers == r.numbers, tile.home == r.home, tile.input == counters,
                  r.nativeSpace == split, beforeInput(),
                  CGDisplayBounds(display) == screenFrame,
                  let fresh = Catalog.read(), fresh.current == r.home, fresh.kinds[r.home] == 0,
                  fresh.displayUUID == tile.display, fresh.ordinaryUUID == tile.homeUUID, fresh.kinds[split] == 4,
                  originalSourceSplit() == split, membership(r.numbers[1], r.home),
                  window(r, index: 1, root: root).map({ CFEqual($0, target) }) == true,
                  value(target, "AXFullScreen") as? Bool == false,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
                  owners.allSatisfy({ (try? $0.verify()) != nil }) else { return false }
            return true
        }
        while match.press == nil, match.click == nil, match.reason == "pickerNativeHalfPresentationUnverified",
              ProcessInfo.processInfo.systemUptime < deadline {
            guard originalPickerContext() else { return blocked("originalPickerChangedDuringPresentation") }
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return blocked("originalPickerPresentationWaitCancelled") }
            guard originalPickerContext() else { return blocked("originalPickerChangedDuringPresentation") }
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
            match = readPicker()
        }
        guard originalPickerContext() else { return blocked("originalPickerChangedDuringPresentation") }
        if match.press != nil || match.click != nil {
            // Keep both divider reads and the final picker read around the actual input.
            firstDivider = pairDivider("openingDivider")
            match = readPicker()
        }
    }
    result["route"] = match.route; result["pickerEvidence"] = match.evidence
    result["labelMatches"] = match.labelled
    if r.operation == "cancelPicker", match.reason == "pickerNativeHalfPresentationUnverified",
       let tile=r.originalTile, r.nativeSpace==split {
        // Every refused Host sample retained the left window on this exact
        // new native Space and a companion whose reverse list held only it.
        guard let sourceSpaces=NPReadWindowSpacesIncludingHidden(r.numbers[0]) as? [UInt64],
              sourceSpaces.count==2, sourceSpaces.contains(split) else {return blocked("originalChooserCompanionUnavailable")}
        result["sourceMembership"]=sourceSpaces
        result["currentOriginalHome"]=r.home
        result["nativeSpace"]=split
        func originalContext() -> Bool {
            let now=ProcessInfo.processInfo.systemUptime
            guard tile.nonce==r.nonce, tile.fixturePID==r.fixturePID, tile.fixtureBirth==r.fixtureBirth,
                  tile.numbers==r.numbers, tile.home==r.home, tile.input==counters, (0...12).contains(now-tile.began),
                  beforeInput(), CGDisplayBounds(display)==screenFrame,
                  let fresh=Catalog.read(), fresh.current==r.home, fresh.ordinaryUUID==tile.homeUUID,
                  fresh.displayUUID==tile.display, fresh.kinds[split]==4, originalSourceSplit()==split,
                  (NPReadWindowSpacesIncludingHidden(r.numbers[0]) as? [UInt64])==sourceSpaces,
                  membership(r.numbers[1],r.home), window(r,index:1,root:root).map({CFEqual($0,target)})==true,
                  value(target,"AXFullScreen") as? Bool == false, liveFrame(r,index:1) != nil,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier==r.fixturePID,
                  NSEvent.modifierFlags.intersection([.control,.option,.command,.shift]).isEmpty else {return false}
            return true
        }
        result["firstDividerBoundary"]="originalContext"
        guard originalContext(), let first=originalDivider(r,root:root,source:source,screen:screenFrame,
            checking:{result["firstDividerBoundary"]=$0}) else {
            return blocked("originalNativeChooserUnconfirmed")
        }
        try? await Task.sleep(for:.milliseconds(80))
        result["firstDividerBoundary"]="verified"
        result["dividerReads"]=[first.evidence]
        result["secondDividerBoundary"]="originalContext"
        guard originalContext(), let second=originalDivider(r,root:root,source:source,screen:screenFrame,
            checking:{result["secondDividerBoundary"]=$0}),
              first.number==second.number, first.sample<second.sample, beforeInput(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier==r.fixturePID else {return blocked("originalNativeChooserChanged")}
        result["secondDividerBoundary"]="verified"
        result["divider"] = first.number
        result["dividerReads"]=[first.evidence,second.evidence]
        result["fixtureSamples"] = [first.sample,second.sample]
        func atIssue() -> Bool {
            originalContext() && (0...0.25).contains(ProcessInfo.processInfo.systemUptime-second.sample) &&
                inputCounters()==counters && NSWorkspace.shared.frontmostApplication?.processIdentifier==r.fixturePID
        }
        if let previous=first.cancel, let current=second.cancel, CFEqual(previous,current) {
            guard atIssue() else {return blocked("originalNativeChooserChangedBeforeAXCancel")}
            result["inputStartedUptime"] = ProcessInfo.processInfo.systemUptime
            result["axError"]=AXUIElementPerformAction(current,kAXCancelAction as CFString).rawValue
            result["inputEndedUptime"] = ProcessInfo.processInfo.systemUptime
            result["route"]="originalNativeDividerAXCancel"
        } else {
            guard first.cancel==nil, second.cancel==nil, CGPreflightPostEventAccess(),
                  let down=CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:true),
                  let up=CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:false),
                  atIssue() else {
                return blocked("originalNativeChooserCancellationUnavailable")
            }
            result["inputStartedUptime"] = ProcessInfo.processInfo.systemUptime
            down.post(tap:.cghidEventTap); up.post(tap:.cghidEventTap)
            result["inputEndedUptime"] = ProcessInfo.processInfo.systemUptime
            result["route"]="escapeToOriginalNativeDividerPicker"
        }
        result["status"]="ISSUED";result["issued"]=true
        return result
    }
    guard match.press != nil || match.click != nil else { return blocked(match.reason) }
    if needsDivider {
        guard let firstDivider, let second = pairDivider("closingDivider"),
              firstDivider.number == second.number, firstDivider.frame == second.frame,
              firstDivider.layer == second.layer, firstDivider.sample <= second.sample else {
            return blocked("originalTileDividerUnconfirmed")
        }
        result["originalDividerConfirmed"] = true
    }
    let verified = readPicker(markerOnly: match.byMarker)
    result["recheckEvidence"] = verified.evidence
    guard beforeInput(), NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
          originalSourceSplit() == split, membership(r.numbers[1], r.home),
          window(r, index: 1, root: root).map({ CFEqual($0, target) }) == true,
          Catalog.read()?.kinds[split] == 4, verified.route == match.route,
          verified.authority == match.authority, verified.byMarker == match.byMarker,
          verified.authority.map({ (try? $0.verify()) != nil }) ?? true else { return blocked("pickerChangedBeforeInput") }
    if r.operation == "cancelPicker" {
        let sameButton = match.press.flatMap { first in verified.press.map { CFEqual(first, $0) } } == true
        let samePoint = match.click != nil && match.click == verified.click
        guard sameButton || samePoint, CGPreflightPostEventAccess(), NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false),
              beforeInput(), NSWorkspace.shared.frontmostApplication?.processIdentifier == front else {
            return blocked("originalPickerUnavailableForCancellation")
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        result["input"] = "escapeToVerifiedOriginalPicker"; result["issued"] = true; result["status"] = "ISSUED"
        return result
    }
    if let first = match.press, let current = verified.press, CFEqual(first, current) {
        result["inputStartedUptime"] = ProcessInfo.processInfo.systemUptime
        result["axError"] = AXUIElementPerformAction(current, kAXPressAction as CFString).rawValue
        result["inputEndedUptime"] = ProcessInfo.processInfo.systemUptime
        result["input"] = "systemPickerAXPress"
    } else if let point = match.click, verified.press == nil, verified.click == point,
              CGPreflightPostEventAccess(),
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
        let pointer = CGEvent(source: nil)?.location
        result["inputStartedUptime"] = ProcessInfo.processInfo.systemUptime
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        result["inputEndedUptime"] = ProcessInfo.processInfo.systemUptime
        result["input"] = "syntheticClickOnVerifiedPicker"; result["mouseEvents"] = 2
        let after = inputCounters()
        if let pointer, CGEvent(source: nil)?.location == point,
           after.enumerated().allSatisfy({ $0.element == counters[$0.offset] || ($0.offset == 1 && $0.element == counters[1] &+ 1) }) {
            CGWarpMouseCursorPosition(pointer)
        }
    } else { return blocked("pickerInputUnavailableAfterRecheck") }
    result["status"] = "ISSUED"; result["issued"] = true
    return result
}

@main private struct SplitViewHelper {
    @MainActor static func main() {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let request = try? JSONDecoder().decode(SplitRequest.self, from: data)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        // A true AppKit run loop makes NSWorkspace's foreground snapshot available;
        // this helper never shows a window or activates itself.
        Task { @MainActor in
            let result: Object
            if let request { result = await perform(request) }
            else { result = ["schema": 1, "status": "BLOCKED", "issued": false, "reason": "invalidJSONRequest"] }
            if let encoded = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
                FileHandle.standardOutput.write(encoded); FileHandle.standardOutput.write(Data([10]))
            }
            exit(0)
        }
        app.run()
    }
}
