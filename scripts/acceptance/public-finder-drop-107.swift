// Original signed 0.0.2 (107): one real Finder two-file drag into the observed tray.
// No launch, activation, selection change, pasteboard, item provider or product call.
// Build: xcrun swiftc -parse-as-library public-finder-drop-107.swift -o public-finder-drop-107
// prepare /private/tmp/nearpane-v002-finder-drop-UUID creates ONLY authored inputs.
// /absolute/request.json is preflight; --perform /absolute/request.json posts one drag.
// See docs/release/0.0.2/FINDER-DROP-107.md. EVENTS_POSTED is not a business PASS.
import AppKit
import ApplicationServices
import CryptoKit
import Darwin
import Security

private struct Refusal: Error { let reason: String; init(_ reason: String) { self.reason = reason } }

@main @MainActor struct FinderDrop107 {
    static let hostID = "com.holdsnow.nearpane.alpha"
    static let finderID = "com.apple.finder"
    static let names = ["Nearpane-107-Owned-A.txt", "Nearpane-107-Owned-B.csv"]
    static let prefix = "nearpane-v002-finder-drop-"
    static let fm = FileManager.default

    struct Pin: Codable {
        let pid: Int32
        let birthSeconds, birthMicros: UInt64
        let bundleID, bundlePath, liveCDHash: String
    }
    struct WindowPin: Codable {
        let number: UInt32
        let bounds: [Double]
    }
    struct Endpoint: Codable { let target: Pin; let window: WindowPin }
    struct Request: Codable {
        let schema: Int
        let expiresUptime: Double
        let fixtureRoot, nonce, revision, binarySHA256, infoSHA256: String
        let finder, host: Endpoint
        let trayBounds: [Double]
    }
    struct FileRecord: Codable, Equatable {
        let name, sha256: String
        let bytes: Int
        let device, inode: UInt64
        let modifiedSeconds, modifiedNanos: Int64
    }
    struct Fixture: Codable {
        let schema: Int
        let nonce, root: String
        let device, inode: UInt64
        let files: [FileRecord]
    }
    struct Node {
        let element: AXUIElement
        let bounds: CGRect
        var point: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    }
    struct Observation {
        let source, tray: Node
        let selected: [String]
        let finderRoot, hostRoot: AXUIElement
    }

    static func need(_ value: Bool, _ reason: String) throws { if !value { throw Refusal(reason) } }
    static func hex(_ value: String, _ count: Int) -> Bool {
        value.count == count && value.allSatisfy { "0123456789abcdef".contains($0) }
    }
    static func sha(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    static func canonical(_ path: String) -> URL { URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath() }
    static func statAt(_ url: URL) throws -> stat {
        var result = stat()
        try need(lstat(url.path, &result) == 0 && result.st_uid == getuid(), "missingOrForeignOwnedPath")
        return result
    }
    static func write(_ bytes: Data, to url: URL) throws {
        try bytes.write(to: url, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value) + Data("\n".utf8)
    }
    static func payload(_ name: String, nonce: String) -> Data {
        Data((name.hasSuffix(".txt") ? "Nearpane 107 authored Finder input A\nSession: \(nonce)\n" :
              "product,build,session\nNearpane,107,\(nonce)\n").utf8)
    }
    static func rootURL(_ path: String, nonce: String) throws -> URL {
        let root = canonical(path)
        try need(path.hasPrefix("/"), "absoluteFixturePathRequired")
        try need(UUID(uuidString: nonce)?.uuidString.lowercased() == nonce &&
                 root.deletingLastPathComponent().path == "/private/tmp" &&
                 root.lastPathComponent == prefix + nonce, "exactPrivateTaskDirectoryRequired")
        return root
    }
    static func record(_ url: URL, nonce: String, verifyPayload: Bool = true) throws -> FileRecord {
        let first = try statAt(url)
        try need(canonical(url.path) == url && (first.st_mode & S_IFMT) == S_IFREG &&
                 first.st_nlink == 1 && (first.st_mode & 0o777) == 0o600 &&
                 first.st_size > 0 && first.st_size < 4096, "ownedInputMustRemainSmallPrivateRegularFile")
        let bytes = try Data(contentsOf: url), last = try statAt(url)
        try need(names.contains(url.lastPathComponent) && (!verifyPayload || bytes == payload(url.lastPathComponent, nonce: nonce)) &&
                 first.st_dev == last.st_dev && first.st_ino == last.st_ino && first.st_size == last.st_size &&
                 first.st_mtimespec.tv_sec == last.st_mtimespec.tv_sec &&
                 first.st_mtimespec.tv_nsec == last.st_mtimespec.tv_nsec, "authoredInputChanged")
        return .init(name: url.lastPathComponent, sha256: sha(bytes), bytes: bytes.count,
                     device: UInt64(UInt32(bitPattern: first.st_dev)), inode: first.st_ino,
                     modifiedSeconds: Int64(first.st_mtimespec.tv_sec), modifiedNanos: Int64(first.st_mtimespec.tv_nsec))
    }
    static func fixture(_ request: Request) throws -> (URL, [FileRecord]) {
        let root = try rootURL(request.fixtureRoot, nonce: request.nonce), info = try statAt(root)
        try need((info.st_mode & S_IFMT) == S_IFDIR && (info.st_mode & 0o777) == 0o700, "fixtureDirectoryNotPrivate")
        let manifestURL = root.appendingPathComponent("fixture.json"), stat = try statAt(manifestURL)
        try need((stat.st_mode & S_IFMT) == S_IFREG && stat.st_nlink == 1 && stat.st_size < 16_384 &&
                 canonical(manifestURL.path) == manifestURL, "fixtureManifestInvalid")
        let manifest = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: manifestURL))
        try need(manifest.schema == 1 && manifest.root == root.path && manifest.nonce == request.nonce &&
                 manifest.device == UInt64(UInt32(bitPattern: info.st_dev)) && manifest.inode == info.st_ino,
                 "fixtureDirectoryIdentityChanged")
        let files = root.appendingPathComponent("files"), directory = try statAt(files)
        try need((directory.st_mode & S_IFMT) == S_IFDIR && canonical(files.path) == files &&
                 (directory.st_mode & 0o777) == 0o700, "inputDirectoryChanged")
        // Finder may create its own view metadata in this disposable directory.
        // It is never a sample, selected input, hash surrogate, or copied evidence.
        let children = try fm.contentsOfDirectory(atPath: files.path).filter { $0 != ".DS_Store" }.sorted()
        try need(children == names.sorted(), "exactlyTwoAuthoredInputFilesRequired")
        let records = try names.map { try record(files.appendingPathComponent($0), nonce: request.nonce) }
        try need(records == manifest.files, "originalInputIdentityOrBytesChanged")
        return (root, records)
    }
    static func prepare(_ path: String) throws -> [String: Any] {
        let nonce = String(URL(fileURLWithPath: path).lastPathComponent.dropFirst(prefix.count))
        let root = try rootURL(path, nonce: nonce)
        try need(!fm.fileExists(atPath: root.path), "preparationRequiresNewDirectory")
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let files = root.appendingPathComponent("files")
        try fm.createDirectory(at: files, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for name in names { try write(payload(name, nonce: nonce), to: files.appendingPathComponent(name)) }
        let info = try statAt(root), records = try names.map { try record(files.appendingPathComponent($0), nonce: nonce) }
        let manifest = Fixture(schema: 1, nonce: nonce, root: root.path,
            device: UInt64(UInt32(bitPattern: info.st_dev)), inode: info.st_ino, files: records)
        try write(json(manifest), to: root.appendingPathComponent("fixture.json"))
        return ["status": "PREPARED_NO_UI", "fixtureRoot": root.path, "nonce": nonce,
                "filesDirectory": files.path, "files": names, "businessResult": "NOT_OBSERVED"]
    }

    static func birth(_ pid: pid_t) throws -> (UInt64, UInt64) {
        var info = proc_bsdinfo(); let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        try need(pid > 1 && pid != getpid() && proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size &&
                 info.pbi_pid == UInt32(pid) && info.pbi_uid == getuid(), "processOwnerOrBirthUnavailable")
        return (info.pbi_start_tvsec, info.pbi_start_tvusec)
    }
    static func validate(_ pin: Pin, host: Bool) throws {
        try need(pin.birthSeconds > 0 && pin.birthMicros < 1_000_000 &&
                 (hex(pin.liveCDHash, 40) || hex(pin.liveCDHash, 64)), "invalidProcessPin")
        let expected = (pin.birthSeconds, pin.birthMicros), bundle = canonical(pin.bundlePath)
        guard try birth(pin.pid) == expected, bundle.path == pin.bundlePath,
              pin.bundleID == (host ? hostID : finderID),
              let app = NSRunningApplication(processIdentifier: pin.pid), !app.isTerminated,
              app.bundleIdentifier == pin.bundleID, app.bundleURL?.resolvingSymlinksInPath() == bundle,
              let executable = app.executableURL?.resolvingSymlinksInPath(), let disk = Bundle(url: bundle),
              disk.bundleIdentifier == pin.bundleID, disk.executableURL?.resolvingSymlinksInPath() == executable else {
            throw Refusal("pinnedApplicationChanged")
        }
        try need(host || bundle.path == "/System/Library/CoreServices/Finder.app", "systemFinderRequired")
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        try need(proc_pidpath(pin.pid, &bytes, UInt32(bytes.count)) > 0 &&
                 canonical(String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)) == executable,
                 "kernelExecutableMismatch")
        let rule = host ? "anchor apple generic and identifier \"\(hostID)\" and certificate leaf[subject.OU] = \"ZB9D4T66QB\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" :
                          "anchor apple and identifier \"\(finderID)\""
        var requirement: SecRequirement?, live: SecCode?, code: SecStaticCode?, signing: CFDictionary?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pin.pid] as CFDictionary, [], &live) == errSecSuccess,
              let live, SecCodeCheckValidity(live, [], requirement) == errSecSuccess,
              SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data,
              hash.map({ String(format: "%02x", $0) }).joined() == pin.liveCDHash,
              try birth(pin.pid) == expected, !app.isTerminated else { throw Refusal("liveAppleOrDeveloperIDSignatureChanged") }
    }
    static func package(_ r: Request) throws {
        try need(hex(r.revision, 40) && hex(r.binarySHA256, 64) && hex(r.infoSHA256, 64), "frozenReleaseHashesRequired")
        let app = canonical(r.host.target.bundlePath), infoURL = app.appendingPathComponent("Contents/Info.plist")
        let bytes = try Data(contentsOf: infoURL)
        guard sha(bytes) == r.infoSHA256,
              let info = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == hostID, info["CFBundleExecutable"] as? String == "NearpaneHost",
              info["CFBundleShortVersionString"] as? String == "0.0.2", info["CFBundleVersion"] as? String == "107",
              info["NearpaneSourceRevision"] as? String == r.revision, info["NearpaneSourceState"] as? String == "clean",
              info["NearpaneReleasePreset"] as? String == "0.0.2",
              !info.keys.contains(where: { $0.hasPrefix("NearpaneAcceptance") || $0 == "NearpaneNativeAcceptanceSchema" }),
              sha(try Data(contentsOf: app.appendingPathComponent("Contents/MacOS/NearpaneHost"))) == r.binarySHA256 else {
            throw Refusal("exactOriginalPublic107Required")
        }
        let check = Process(); check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        check.arguments = ["--verify", "--deep", "--strict", app.path]
        check.standardOutput = FileHandle.nullDevice; check.standardError = FileHandle.nullDevice
        try check.run(); check.waitUntilExit(); try need(check.terminationStatus == 0, "originalPackageSealInvalid")
    }
    static func inputReady(ownDown: Bool = false) throws {
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskHelp, .maskSecondaryFn]
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              AXIsProcessTrusted(), CGPreflightPostEventAccess(),
              NSEvent.pressedMouseButtons == (ownDown ? 1 : 0),
              CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty else {
            throw Refusal("consolePermissionsOrHeldInput")
        }
        for key in UInt16(0)...UInt16(127) {
            try need(!CGEventSource.keyState(.combinedSessionState, key: key), "keyboardKeyHeld")
        }
        if !ownDown {
            for type: CGEventType in [.keyDown, .keyUp, .mouseMoved, .leftMouseDown, .leftMouseUp,
                                      .leftMouseDragged, .rightMouseDown, .rightMouseUp, .scrollWheel] {
                try need(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type) >= 0.25, "physicalInputRecentlyActive")
            }
        }
    }
    static func attr(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = attr(element, kAXPositionAttribute), let s = attr(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              [point.x, point.y, size.width, size.height].allSatisfy(\.isFinite), size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func rect(_ values: [Double]) throws -> CGRect {
        try need(values.count == 4 && values.allSatisfy(\.isFinite) && values[2] > 0 && values[3] > 0, "invalidObservedFrame")
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
    static func numbers(_ box: CGRect) -> [Double] { [box.minX, box.minY, box.width, box.height].map(Double.init) }
    static func window(_ endpoint: Endpoint) throws -> AXUIElement {
        let box = try rect(endpoint.window.bounds)
        guard endpoint.window.number > 0,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            throw Refusal("WindowServerUnavailable")
        }
        let matches = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == endpoint.window.number }
        guard matches.count == 1, let row = matches.first,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == endpoint.target.pid,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
              let raw = row[kCGWindowBounds as String] as? NSDictionary, CGRect(dictionaryRepresentation: raw) == box else {
            throw Refusal("pinnedWindowHiddenOrChanged")
        }
        let app = AXUIElementCreateApplication(endpoint.target.pid); _ = AXUIElementSetMessagingTimeout(app, 1)
        guard let windows = attr(app, kAXWindowsAttribute) as? [AXUIElement] else { throw Refusal("AXWindowsUnavailable") }
        let numbered = windows.filter { (attr($0, "AXWindowNumber") as? NSNumber)?.uint32Value == endpoint.window.number }
        let roots = numbered.isEmpty ? windows.filter { attr($0, "AXWindowNumber") == nil && frame($0) == box } : numbered
        guard roots.count == 1, let root = roots.first, frame(root) == box,
              attr(root, kAXMinimizedAttribute) as? Bool != true, attr(root, "AXFullScreen") as? Bool != true else {
            throw Refusal("ordinaryAXWindowAmbiguousOrChanged")
        }
        return root
    }
    static func nodes(_ root: AXUIElement, pid: pid_t, limit: Int = 4000) throws -> [AXUIElement] {
        var result: [AXUIElement] = [], seen = Set<AXUIElement>()
        func visit(_ node: AXUIElement, depth: Int) throws {
            guard seen.insert(node).inserted else { return }
            var owner: pid_t = 0
            try need(seen.count <= limit && depth <= 48 && AXUIElementGetPid(node, &owner) == .success && owner == pid,
                     "AXTreeBoundOrOwnerChanged")
            result.append(node)
            for child in attr(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { try visit(child, depth: depth + 1) }
        }
        try visit(root, depth: 0); return result
    }
    static func fileURL(_ node: AXUIElement) -> URL? {
        let value = attr(node, kAXURLAttribute)
        let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
        guard let url, url.isFileURL else { return nil }
        // Do not resolve arbitrary Finder URLs through the filesystem. The only
        // accepted alias below is macOS /tmp for this already-validated /private/tmp corpus.
        return url.standardizedFileURL
    }
    static func finderSelection(_ root: AXUIElement, request r: Request) throws -> (Node, [String]) {
        let app = AXUIElementCreateApplication(r.finder.target.pid)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == r.finder.target.pid,
              let focused = attr(app, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID(),
              CFEqual(focused, root) else { throw Refusal("ownedFinderWindowMustAlreadyBeFocused") }
        let expected = Set(names.map { canonical(r.fixtureRoot).appendingPathComponent("files").appendingPathComponent($0).path })
        var candidates: [(Node, [String])] = []
        for container in try nodes(root, pid: r.finder.target.pid) {
            for key in [kAXSelectedChildrenAttribute, kAXSelectedRowsAttribute] {
                guard let selected = attr(container, key) as? [AXUIElement], selected.count == 2 else { continue }
                var paths: [String] = [], chosen: [Node] = []
                for element in selected {
                    let descendants = try nodes(element, pid: r.finder.target.pid, limit: 128)
                    let urls = Set(descendants.compactMap(fileURL).map { url -> String in
                        let path = url.path
                        return path.hasPrefix("/tmp/") ? "/private" + path : path
                    })
                    guard urls.count == 1, let path = urls.first, expected.contains(path),
                          attr(element, kAXSelectedAttribute) as? Bool != false,
                          let box = frame(element), try rect(r.finder.window.bounds).contains(box) else { break }
                    paths.append(path); chosen.append(.init(element: element, bounds: box))
                }
                if Set(paths) == expected && chosen.count == 2,
                   let index = paths.firstIndex(where: { URL(fileURLWithPath: $0).lastPathComponent == names[0] }) {
                    let candidate = (chosen[index], paths.sorted())
                    if !candidates.contains(where: { CFEqual($0.0.element, candidate.0.element) && $0.1 == candidate.1 }) {
                        candidates.append(candidate)
                    }
                }
            }
        }
        guard candidates.count == 1, let result = candidates.first else {
            throw Refusal("exactFinderTwoFileSelectionURLsAndFramesUnavailableOrAmbiguous")
        }
        return result
    }
    static func hit(_ node: Node, pid: pid_t) throws {
        let system = AXUIElementCreateSystemWide(); _ = AXUIElementSetMessagingTimeout(system, 1)
        var value: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(node.point.x), Float(node.point.y), &value) == .success,
              var current = value else { throw Refusal("actualAXHitUnavailable") }
        var seen = Set<AXUIElement>()
        for _ in 0..<64 {
            var owner: pid_t = 0
            guard seen.insert(current).inserted, AXUIElementGetPid(current, &owner) == .success, owner == pid else { break }
            if CFEqual(current, node.element) { return }
            guard let parent = attr(current, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = parent as! AXUIElement
        }
        throw Refusal("actualHitDoesNotResolveToSelectedEndpoint")
    }
    static func inspect(_ r: Request) throws -> Observation {
        let remaining = r.expiresUptime - ProcessInfo.processInfo.systemUptime
        try need(r.schema == 1 && remaining.isFinite && remaining > 0 && remaining <= 120, "expiredOrUnsupportedRequest")
        try inputReady(); try validate(r.finder.target, host: false); try validate(r.host.target, host: true)
        let finder = try window(r.finder), host = try window(r.host)
        let (source, selected) = try finderSelection(finder, request: r), hostNodes = try nodes(host, pid: r.host.target.pid)
        let ids = hostNodes.compactMap { attr($0, kAXIdentifierAttribute) as? String }
        try need(!ids.contains(where: { $0.hasPrefix("np.fullscreen.") || $0 == "tray-capture-cancel" || $0 == "fullscreen-capture-cancel" }),
                 "ordinaryIdleTrayRequired")
        let matches = hostNodes.filter { attr($0, kAXIdentifierAttribute) as? String == "tray-content" }
        guard matches.count == 1, let element = matches.first, let box = frame(element),
              box == (try rect(r.trayBounds)), try rect(r.host.window.bounds).contains(box),
              attr(element, kAXEnabledAttribute) as? Bool != false else { throw Refusal("observedTrayFrameChangedOrUnavailable") }
        let tray = Node(element: element, bounds: box)
        try hit(source, pid: r.finder.target.pid); try hit(tray, pid: r.host.target.pid)
        return .init(source: source, tray: tray, selected: selected, finderRoot: finder, hostRoot: host)
    }
    static func cursor(_ expected: CGPoint) throws {
        guard let actual = CGEvent(source: nil)?.location,
              abs(actual.x - expected.x) <= 0.5 && abs(actual.y - expected.y) <= 0.5 else { throw Refusal("pointerChangedByAnotherOperator") }
    }
    static func cancellationReceiverStillBound(_ pin: Pin) -> Bool {
        do {
            try inputReady(ownDown: true)
            try need(try birth(pin.pid) == (pin.birthSeconds, pin.birthMicros), "originalFinderNoLongerRunning")
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pin.pid else { return false }
            let system = AXUIElementCreateSystemWide(); _ = AXUIElementSetMessagingTimeout(system, 0.5)
            guard let focused = attr(system, kAXFocusedApplicationAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
            var owner: pid_t = 0
            return AXUIElementGetPid(focused as! AXUIElement, &owner) == .success && owner == pin.pid
        } catch { return false }
    }
    static func drag(_ r: Request, observed: Observation, receipt: inout [String: Any]) async throws {
        let start = observed.source.point, end = observed.tray.point, dx = end.x - start.x, dy = end.y - start.y
        try need(hypot(dx, dy) >= 32, "dragEndpointsTooClose")
        guard let source = CGEventSource(stateID: .combinedSessionState) else { throw Refusal("eventSourceUnavailable") }
        func mouse(_ type: CGEventType, _ point: CGPoint) throws -> CGEvent {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else {
                throw Refusal("eventAllocationFailed")
            }
            event.flags = []; event.setIntegerValueField(.mouseEventClickState, value: 1); return event
        }
        let hover = try mouse(.mouseMoved, start), down = try mouse(.leftMouseDown, start), up = try mouse(.leftMouseUp, end)
        up.setIntegerValueField(.mouseEventNumber, value: down.getIntegerValueField(.mouseEventNumber))
        let points = (1...32).map { CGPoint(x: start.x + dx * CGFloat($0) / 32, y: start.y + dy * CGFloat($0) / 32) }
        let events = try points.map { try mouse(.leftMouseDragged, $0) }
        guard let escapeDown = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true),
              let escapeUp = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false) else { throw Refusal("cancelEventAllocationFailed") }
        escapeDown.flags = []; escapeUp.flags = []
        var posted: [[String: Any]] = [], ownsDown = false
        func post(_ event: CGEvent, _ name: String) {
            event.post(tap: .cghidEventTap)
            posted.append(["type": name, "uptime": ProcessInfo.processInfo.systemUptime,
                           "point": [Double(event.location.x), Double(event.location.y)]])
        }
        defer {
            if ownsDown {
                // Cancel only this unfinished Finder drag before releasing our button;
                // releasing at an unverified foreign surface could move the samples.
                // If its receiver/console changed, never send Escape to a different app.
                let bound = cancellationReceiverStillBound(r.finder.target)
                if bound { post(escapeDown, "escapeDownForOwnedDrag"); post(escapeUp, "escapeUpForOwnedDrag") }
                if let location = CGEvent(source: nil)?.location { up.location = location }
                post(up, bound ? "leftMouseUpAfterCancelRequest" : "leftMouseUpWithoutConfirmedCancelReceiver")
                receipt["ownedDragCancelRequested"] = bound
                receipt["ownedDragCancellationObserved"] = false
                receipt["cancellationReceiverStillBound"] = bound
            }
            receipt["postedEvents"] = posted
        }
        post(hover, "mouseMoved")
        try await Task.sleep(for: .milliseconds(350))
        try cursor(start)
        let final = try inspect(r)
        try need(final.source.bounds == observed.source.bounds && CFEqual(final.source.element, observed.source.element) &&
                 final.selected == observed.selected && final.tray.bounds == observed.tray.bounds && CFEqual(final.tray.element, observed.tray.element),
                 "selectionOrTrayChangedBeforeDown")
        _ = try fixture(r)
        try need(r.expiresUptime - ProcessInfo.processInfo.systemUptime > 4, "insufficientRemainingInputLease")
        try inputReady(); try cursor(start)
        post(down, "leftMouseDown"); ownsDown = true; receipt["gestureStarted"] = true
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        var previous = start
        for (index, event) in events.enumerated() {
            usleep(25_000)
            try inputReady(ownDown: true); try cursor(previous)
            try need(ProcessInfo.processInfo.systemUptime < deadline &&
                     (try birth(r.finder.target.pid)) == (r.finder.target.birthSeconds, r.finder.target.birthMicros) &&
                     (try birth(r.host.target.pid)) == (r.host.target.birthSeconds, r.host.target.birthMicros), "dragLeaseOrProcessChanged")
            _ = try window(r.host)
            try need(frame(observed.tray.element) == observed.tray.bounds, "trayMovedDuringDrag")
            post(event, "leftMouseDragged"); previous = points[index]
        }
        usleep(40_000)
        try inputReady(ownDown: true); try cursor(end); _ = try window(r.host)
        try need(frame(observed.tray.element) == observed.tray.bounds &&
                 attr(observed.tray.element, kAXIdentifierAttribute) as? String == "tray-content" &&
                 ProcessInfo.processInfo.systemUptime < deadline, "dropEndpointChanged")
        try hit(observed.tray, pid: r.host.target.pid)
        post(up, "leftMouseUp"); ownsDown = false
        receipt["gestureCompleted"] = true; receipt["status"] = "EVENTS_POSTED"
    }
    static func run(_ args: [String], receipt: inout [String: Any], output: inout URL?) async throws {
        if args.count == 2 && args[0] == "prepare" { receipt.merge(try prepare(args[1])) { _, new in new }; return }
        let perform = args.first == "--perform"
        try need((perform && args.count == 2) || (!perform && args.count == 1), "argumentsSeeFinderDrop107Documentation")
        let path = canonical(args[perform ? 1 : 0]), stat = try statAt(path)
        try need((stat.st_mode & S_IFMT) == S_IFREG && stat.st_nlink == 1 && stat.st_size > 0 && stat.st_size <= 32_768,
                 "requestMustBeSmallOwnedRegularFile")
        let bytes = try Data(contentsOf: path), r = try JSONDecoder().decode(Request.self, from: bytes)
        let (root, before) = try fixture(r)
        try need(path.deletingLastPathComponent() == root && path.lastPathComponent.hasPrefix("request-") && path.pathExtension == "json",
                 "requestMustLiveInThisTaskDirectory")
        let evidence = root.appendingPathComponent("evidence-" + UUID().uuidString.lowercased())
        try fm.createDirectory(at: evidence, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        output = evidence.appendingPathComponent("receipt.json")
        try write(bytes, to: evidence.appendingPathComponent("request.json"))
        try write(json(before), to: evidence.appendingPathComponent("files-before.json"))
        receipt["evidenceDirectory"] = evidence.path; receipt["requestSHA256"] = sha(bytes)
        receipt["command"] = perform ? "perform" : "preflight"
        defer {
            do {
                var after: [FileRecord] = [], errors: [[String: String]] = []
                for name in names {
                    do { after.append(try record(root.appendingPathComponent("files").appendingPathComponent(name), nonce: r.nonce, verifyPayload: false)) }
                    catch { errors.append(["name": name, "reason": (error as? Refusal)?.reason ?? "inputReadbackFailed"]) }
                }
                let readback: [String: Any] = ["files": try JSONSerialization.jsonObject(with: json(after)), "errors": errors]
                try write(JSONSerialization.data(withJSONObject: readback, options: [.prettyPrinted, .sortedKeys]),
                          to: evidence.appendingPathComponent("files-after.json"))
                receipt["originalFilesUnchanged"] = errors.isEmpty && before == after
            } catch {
                receipt["originalFilesUnchanged"] = false
                receipt["fileReadbackError"] = (error as? Refusal)?.reason ?? "inputReadbackFailed"
                receipt["status"] = "INCOMPLETE"
            }
        }
        try validate(r.finder.target, host: false); try validate(r.host.target, host: true); try package(r)
        let seen = try inspect(r)
        receipt["finderSelectedFiles"] = seen.selected
        receipt["sourceAXBounds"] = numbers(seen.source.bounds); receipt["trayAXBounds"] = numbers(seen.tray.bounds)
        receipt["sourcePoint"] = [Double(seen.source.point.x), Double(seen.source.point.y)]
        receipt["targetPoint"] = [Double(seen.tray.point.x), Double(seen.tray.point.y)]
        receipt["status"] = "READY_NO_EVENTS"
        if perform {
            // A repeated identical request never silently sends a second drag.
            // A refused/partial attempt needs fresh observations and a new lease.
            try write(Data("One requested Finder gesture; see evidence directory \(evidence.lastPathComponent)\n".utf8),
                      to: root.appendingPathComponent("performed-" + sha(bytes) + ".txt"))
            try await drag(r, observed: seen, receipt: &receipt)
        }
        try validate(r.finder.target, host: false); try validate(r.host.target, host: true)
    }
    static func main() async {
        NSApplication.shared.setActivationPolicy(.prohibited)
        var receipt: [String: Any] = ["schema": 1, "status": "REFUSED", "businessResult": "NOT_OBSERVED",
            "gestureStarted": false, "gestureCompleted": false, "postedEvents": [[String: Any]](),
            "scope": "Two authored Finder files to exact original-signed 0.0.2 (107) tray; independent visible/business readback still required"]
        var output: URL?, code: Int32 = 0
        do { try await run(Array(CommandLine.arguments.dropFirst()), receipt: &receipt, output: &output) }
        catch {
            receipt["reason"] = (error as? Refusal)?.reason ?? "requestOrNativeReadFailed"
            receipt["status"] = receipt["gestureStarted"] as? Bool == true ? "INCOMPLETE" : "REFUSED"; code = 2
        }
        if receipt["originalFilesUnchanged"] as? Bool == false { receipt["status"] = "INCOMPLETE"; code = 2 }
        do {
            let bytes = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys]) + Data("\n".utf8)
            if let output { try write(bytes, to: output) }
            FileHandle.standardOutput.write(bytes)
        } catch { FileHandle.standardError.write(Data("Could not persist Finder drag receipt\n".utf8)); code = 3 }
        exit(code)
    }
}
