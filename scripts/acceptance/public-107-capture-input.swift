// Acceptance-only external input for an original-signed Nearpane 107, frozen 109 or source-pinned 110/111/112/113/114/115/116.
// Build: xcrun swiftc -parse-as-library public-107-capture-input.swift -o /private/tmp/public-107-capture-input
// Usage: public-107-capture-input preflight|perform /private/tmp/nearpane-<BUILD>-input-<UUID>/request.json
// Existing requests without release remain 0.0.2 (107). For 109 specify
// "release":{"version":"0.0.3","build":"109"} and the frozen a6f19bde... source.
// For 110/111/112/113/114/115/116 specify "release":{"version":"0.0.3","build":"116"} and the exact
// 40-character sourceRevision; sealedHost verifies it against the signed candidate.
// This changes only the acceptance tool's admitted identity, never the signed Host.
// It never launches/activates applications, changes permissions, modifies the Host,
// reads profile contents, invokes capture internals, or labels posted input PASS.
// Copy process/window pins from live session/window observations. Each perform
// request is claimed once; create a fresh request after independently observing
// the result. Request fields are documented by the Decodable structs below.
// Window/region/full-display captures require an opaque task-owned target covering
// every captured pixel. Scroll is explicitly SIMULATED_PIXEL_PHASE_MOMENTUM,
// not a physical trackpad gesture or subjective trackpad-experience qualification.
import AppKit
import ApplicationServices
import Darwin
import Dispatch
import Security
import CryptoKit
private struct Refusal: Error { let reason: String; init(_ value: String) { reason = value } }
@main @MainActor struct Public107CaptureInput {
    private static var lastInputState: [String: Any] = [:]

    struct Identity {
        let pid: pid_t
        let birthSeconds, birthMicros: UInt64
        let bundleID, bundlePath, executablePath, liveCDHash: String
        let app: NSRunningApplication

        var receipt: [String: Any] {
            ["pid": pid, "uid": getuid(), "birthSeconds": birthSeconds, "birthMicros": birthMicros,
             "bundleID": bundleID, "bundlePath": bundlePath, "executablePath": executablePath,
             "liveCDHash": liveCDHash, "liveSignatureValid": true]
        }
    }

    static func birth(_ pid: pid_t) throws -> (seconds: UInt64, micros: UInt64) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(),
              info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000 else { throw Refusal("processOwnerOrBirth") }
        return (info.pbi_start_tvsec, info.pbi_start_tvusec)
    }

    static func liveHash(_ pid: pid_t) throws -> String {
        var live: SecCode?, code: SecStaticCode?, signing: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary,
                                            [], &live) == errSecSuccess, let live,
              SecCodeCheckValidity(live, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data,
              !hash.isEmpty else { throw Refusal("liveSignatureUnavailableOrInvalid") }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func identity(_ pid: pid_t) throws -> Identity {
        let first = try birth(pid)
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let bundle = app.bundleURL?.resolvingSymlinksInPath(), bundle.path.hasSuffix(".app"),
              let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
              let executable = app.executableURL?.resolvingSymlinksInPath(),
              let disk = Bundle(url: bundle), disk.bundleIdentifier == bundleID,
              disk.executableURL?.resolvingSymlinksInPath().path == executable.path else { throw Refusal("applicationIdentityUnavailable") }
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
              URL(fileURLWithPath: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                .resolvingSymlinksInPath().path == executable.path else { throw Refusal("kernelExecutableMismatch") }
        let hash = try liveHash(pid)
        let last = try birth(pid)
        guard first == last, !app.isTerminated else { throw Refusal("processChangedDuringInspection") }
        return .init(pid: pid, birthSeconds: first.seconds, birthMicros: first.micros,
                     bundleID: bundleID, bundlePath: bundle.path, executablePath: executable.path,
                     liveCDHash: hash, app: app)
    }


    struct Pin: Decodable {
        let pid: Int32, birthSeconds: UInt64, birthMicros: UInt64
        let bundleID: String, bundlePath: String, liveCDHash: String
        @MainActor func validate(host: Bool) throws {
            guard pid > 1, pid != getpid(), birthSeconds > 0, birthMicros < 1_000_000,
                  bundleID == (host ? "com.holdsnow.nearpane.alpha" : "com.holdsnow.nearpane.acceptance.capture107"),
                  bundlePath.hasPrefix("/"), bundlePath.hasSuffix(".app"),
                  liveCDHash.count == 40 || liveCDHash.count == 64,
                  liveCDHash.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw Refusal("taskApplicationScope") }
            let observed = try Public107CaptureInput.identity(pid)
            guard observed.birthSeconds == birthSeconds, observed.birthMicros == birthMicros,
                  observed.bundleID == bundleID, observed.bundlePath == bundlePath,
                  observed.liveCDHash == liveCDHash else { throw Refusal("pinnedProcessChanged") }
        }
    }

    struct WindowPin: Decodable {
        let number: UInt32, bounds: [Double]
        let level: Int
        func rect() throws -> CGRect {
            guard number > 0, bounds.count == 4, bounds.allSatisfy({ $0.isFinite }),
                  bounds[2] > 0, bounds[3] > 0 else { throw Refusal("windowArguments") }
            return CGRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3])
        }
    }
    struct Scroll: Decodable {
        // Pixel deltas, 2...90 direct samples and optional 2...90 momentum samples.
        // Negative delta scrolls toward older entries; each sample is 16...50 ms.
        let deltas: [Int32]
        let momentumDeltas: [Int32]?
        let intervalMilliseconds: UInt32
        let point: [Double]
    }
    struct Release: Decodable {
        let version: String
        let build: String
        var taskPrefix: String { "nearpane-" + build + "-input-" }
    }
    struct Request: Decodable {
        let schema: Int
        let release: Release?
        let action: String // window-click | region-drag | full-click | cancel-click | escape | scroll
        let mode: String   // window | region | fullScreen; "none" only for scroll
        let expiresUptime: Double
        let sourceRevision, binarySHA256, infoSHA256: String
        let host: Pin, board: WindowPin, selection: [WindowPin]
        let fixture: Pin?, fixtureWindows: [WindowPin]?, fixtureExecutableSHA256: String?
        let displayID: UInt32?, targetWindow: UInt32?, captureRect: [Double]?
        let scroll: Scroll?
    }
    static func release(for request: Request) throws -> Release {
        let release = request.release ?? Release(version: "0.0.2", build: "107")
        switch (release.version, release.build) {
        case ("0.0.2", "107"):
            break
        case ("0.0.3", "109"):
            guard request.sourceRevision == "a6f19bde38ef0bbf8550c7adad14d318a1726886" else {
                throw Refusal("frozen109SourceRequired")
            }
        case ("0.0.3", "110"), ("0.0.3", "111"), ("0.0.3", "112"), ("0.0.3", "113"), ("0.0.3", "114"), ("0.0.3", "115"), ("0.0.3", "116"):
            // The final candidate SHA includes this tool change. Pin it in the
            // request and signed Host metadata instead of hard-coding a future SHA.
            guard validSHA(request.sourceRevision, count: 40) else {
                throw Refusal("candidate\(release.build)SourceRequired")
            }
        default:
            throw Refusal("unsupportedReleaseIdentity")
        }
        return release
    }
    static func validSHA(_ value: String, count: Int) -> Bool {
        value.count == count && value.allSatisfy { "0123456789abcdef".contains($0) }
    }
    static func hash(_ file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
    }
    static func sealedHost(_ r: Request) throws {
        let release = try release(for: r)
        try r.host.validate(host: true)
        guard validSHA(r.sourceRevision, count: 40), validSHA(r.binarySHA256, count: 64),
              validSHA(r.infoSHA256, count: 64) else { throw Refusal("invalidCandidateDigest") }
        // Foundation can canonicalize /private/tmp as /tmp; compare both sides
        // through the same API without changing the two exact allowed App locations.
        let sourceLength = release.build == "107" ? 12 : 8
        let candidate = "/private/tmp/nearpane-public-" + release.version + "-" + release.build + "-" +
            String(r.sourceRevision.prefix(sourceLength)) + "/Nearpane.app"
        let expected = URL(fileURLWithPath: candidate).resolvingSymlinksInPath().path
        let installed = URL(fileURLWithPath: "/Applications/Nearpane.app").resolvingSymlinksInPath().path
        guard r.host.bundlePath == expected || r.host.bundlePath == installed else { throw Refusal("candidatePathMismatch") }
        let url = URL(fileURLWithPath: r.host.bundlePath), metadata = url.appendingPathComponent("Contents/Info.plist")
        guard let bundle = Bundle(url: url), let executable = bundle.executableURL,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version,
              bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == release.build,
              bundle.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == release.version,
              bundle.object(forInfoDictionaryKey: "NearpaneSourceRevision") as? String == r.sourceRevision,
              bundle.object(forInfoDictionaryKey: "NearpaneSourceState") as? String == "clean",
              bundle.object(forInfoDictionaryKey: "NearpaneNativeAcceptanceSchema") == nil,
              try hash(executable) == r.binarySHA256, try hash(metadata) == r.infoSHA256 else { throw Refusal("sealedCandidateIdentityMismatch") }
        var code: SecStaticCode?, requirement: SecRequirement?
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"ZB9D4T66QB\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and identifier \"com.holdsnow.nearpane.alpha\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else { throw Refusal("developerIDSealMismatch") }
    }
    static func taskRoot(_ file: URL) throws -> URL {
        let root = file.deletingLastPathComponent()
        let temporaryRoot = URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath().path
        guard root.deletingLastPathComponent().path == temporaryRoot,
              let prefix = ["nearpane-107-input-", "nearpane-109-input-", "nearpane-110-input-", "nearpane-111-input-", "nearpane-112-input-", "nearpane-113-input-", "nearpane-114-input-", "nearpane-115-input-", "nearpane-116-input-"].first(where: { root.lastPathComponent.hasPrefix($0) }),
              UUID(uuidString: String(root.lastPathComponent.dropFirst(prefix.count))) != nil,
              file.pathExtension == "json", file.path == file.resolvingSymlinksInPath().path else { throw Refusal("requestPathOutsideTask") }
        var directory = stat(), request = stat()
        guard lstat(root.path, &directory) == 0, directory.st_uid == getuid(),
              directory.st_mode & S_IFMT == S_IFDIR, directory.st_mode & 0o077 == 0,
              lstat(file.path, &request) == 0, request.st_uid == getuid(),
              request.st_mode & S_IFMT == S_IFREG, request.st_mode & 0o022 == 0,
              request.st_size > 0, request.st_size <= 64 * 1024 else { throw Refusal("requestOwnershipOrPermissions") }
        return root
    }
    static func claim(_ file: URL) throws {
        let fd = open(file.path + ".claimed", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Refusal("requestAlreadyClaimedOrNotWritable") }
        close(fd)
    }
    static func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = attr(element, kAXPositionAttribute), let s = attr(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func rowBounds(_ row: [String: Any]) -> CGRect? {
        guard let raw = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: raw)
    }
    static func window(_ pin: WindowPin, pid: Int32, rows: [[String: Any]], visible: Bool = true,
                       level: Int? = nil, allowingHeightChange: Bool = false) throws -> CGRect {
        let matches = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == pin.number }
        let expected = try pin.rect()
        guard matches.count == 1, let row = matches.first,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid, let actual = rowBounds(row),
              actual == expected || (allowingHeightChange && actual.origin == expected.origin &&
                  actual.width == expected.width && actual.height.isFinite && actual.height > 0),
              (row[kCGWindowLayer as String] as? NSNumber)?.intValue == pin.level,
              level == nil || pin.level == level,
              !visible || ((row[kCGWindowIsOnscreen as String] as? Bool) == true &&
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1) else { throw Refusal("pinnedWindowChangedOrNotVisible") }
        return actual
    }
    static func consoleAndInput(requirePointerIdle: Bool = true) throws {
        // On the observed macOS 27 session the Fn flag remained set while every
        // key, including Fn (63), was up. Retain the actual held-key protection
        // without treating that flag alone as another operator's active input.
        let modifiers: CGEventFlags = [.maskAlphaShift, .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskHelp]
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let heldKeys = (UInt16(0)...UInt16(127)).filter { CGEventSource.keyState(.combinedSessionState, key: $0) }
        let buttons = NSEvent.pressedMouseButtons
        let accessibilityTrusted = AXIsProcessTrusted()
        let eventPostPermitted = CGPreflightPostEventAccess()
        lastInputState = [
            "flagsRaw": flags.rawValue, "blockingModifierFlagsRaw": flags.intersection(modifiers).rawValue,
            "secondaryFnFlag": flags.contains(.maskSecondaryFn), "numericPadFlag": flags.contains(.maskNumericPad),
            "nonCoalescedFlag": flags.contains(.maskNonCoalesced), "fnKeyCode": 63,
            "fnKeyDown": heldKeys.contains(63), "heldKeyCodes": heldKeys.map { Int($0) },
            "mouseButtons": buttons, "expectedMouseButtons": 0,
            "accessibilityTrusted": accessibilityTrusted, "eventPostPermitted": eventPostPermitted
        ]
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              accessibilityTrusted, eventPostPermitted, buttons == 0, flags.intersection(modifiers).isEmpty
        else { throw Refusal("consolePermissionOrHeldInput") }
        guard heldKeys.isEmpty else { throw Refusal("keyboardKeyHeld") }
        for type: CGEventType in [.keyDown, .keyUp, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                  .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel] {
            // Our private-source posts also reset the shared HID timers. The
            // initial preflight requires all inputs quiet; an in-flight scroll
            // excludes only its own event types from that shared-idle test.
            // Key/button history and the held-input/console guards stay active.
            if !requirePointerIdle && (type == .mouseMoved || type == .scrollWheel) { continue }
            guard CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type) >= 0.25 else { throw Refusal("physicalInputRecentlyActive") }
        }
    }
    static func nodes(_ request: Request, board: CGRect) throws -> [AXUIElement] {
        let app = AXUIElementCreateApplication(request.host.pid)
        _ = AXUIElementSetMessagingTimeout(app, 1)
        let roots = (attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter { element in
            if let number = attr(element, "AXWindowNumber") as? NSNumber { return number.uint32Value == request.board.number && frame(element) == board }
            return frame(element) == board
        }
        guard roots.count == 1 else { throw Refusal("boardAXIdentity") }
        var nodes: [AXUIElement] = [], seen = Set<AXUIElement>()
        func visit(_ node: AXUIElement) throws {
            guard seen.insert(node).inserted else { return }
            guard seen.count <= 1200 else { throw Refusal("boardAXLimit") }
            var pid: pid_t = 0
            guard AXUIElementGetPid(node, &pid) == .success, pid == request.host.pid else { throw Refusal("foreignAXElement") }
            nodes.append(node)
            for child in attr(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { try visit(child) }
        }
        try visit(roots[0])
        return nodes
    }
    static func button(_ request: Request, board: CGRect) throws -> AXUIElement {
        let buttons = try nodes(request, board: board).filter { attr($0, kAXRoleAttribute) as? String == kAXButtonRole }
        let modes = ["region", "window", "fullScreen"]
        guard modes.contains(request.mode) else { throw Refusal("modeArgument") }
        for mode in modes {
            let count = buttons.filter { attr($0, kAXIdentifierAttribute) as? String == "tray-capture-mode-" + mode }.count
            guard count == (mode == request.mode ? 0 : 1) else { throw Refusal("activePhysicalModeMismatch") }
        }
        let cancel = buttons.filter { attr($0, kAXIdentifierAttribute) as? String == "tray-capture-cancel" }
        guard cancel.count == 1, let value = cancel.first, attr(value, kAXEnabledAttribute) as? Bool == true,
              let box = frame(value), !box.isEmpty, board.contains(box) else { throw Refusal("uniqueEnabledCancelUnavailable") }
        var actions: CFArray?
        guard AXUIElementCopyActionNames(value, &actions) == .success,
              (actions as? [String])?.contains(kAXPressAction) == true else { throw Refusal("cancelNotActionable") }
        return value
    }
    static func topmost(_ point: CGPoint, rows: [[String: Any]]) -> [String: Any]? {
        rows.first { ($0[kCGWindowIsOnscreen as String] as? Bool) == true &&
            (($0[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0 && rowBounds($0)?.contains(point) == true }
    }
    static func requirePoint(_ point: CGPoint, allowed: Set<UInt32>, request: Request, rows: [[String: Any]],
                             identifier: String? = nil, containingBoard: CGRect? = nil) throws {
        guard let row = topmost(point, rows: rows), (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == request.host.pid,
              let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, allowed.contains(id) else { throw Refusal("inputPointNotOwnedByEnrolledWindow") }
        let system = AXUIElementCreateSystemWide(); _ = AXUIElementSetMessagingTimeout(system, 1)
        var hit: AXUIElement?, owner: pid_t = 0
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit, AXUIElementGetPid(hit, &owner) == .success, owner == request.host.pid else { throw Refusal("inputAXHitOwnerMismatch") }
        if let identifier {
            var node = hit
            for _ in 0..<8 {
                if attr(node, kAXIdentifierAttribute) as? String == identifier {
                    if let containingBoard {
                        guard let bounds = frame(node), containingBoard.contains(bounds),
                              bounds.insetBy(dx: 3, dy: 3).contains(point) else { throw Refusal("scrollPointLeftObservedTray") }
                    }
                    return
                }
                guard let parent = attr(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
                node = parent as! AXUIElement
                guard AXUIElementGetPid(node, &owner) == .success, owner == request.host.pid else { break }
            }
            throw Refusal("cancelHitDoesNotResolveToObservedButton")
        }
    }
    static func subtract(_ rect: CGRect, _ cover: CGRect) -> [CGRect] {
        let overlap = rect.intersection(cover)
        if overlap.isNull || overlap.isEmpty { return [rect] }
        return [CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
                CGRect(x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
                CGRect(x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX, height: overlap.height),
                CGRect(x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX, height: overlap.height)]
            .filter { $0.width > 0 && $0.height > 0 }
    }
    static func fixtureCoverage(_ rect: CGRect, request: Request, rows: [[String: Any]]) throws {
        guard let fixture = request.fixture, let pins = request.fixtureWindows, !pins.isEmpty else { throw Refusal("fixtureRequired") }
        try fixture.validate(host: false)
        for pin in pins {
            guard pin.level >= NSWindow.Level.normal.rawValue && pin.level <= NSWindow.Level.popUpMenu.rawValue else { throw Refusal("fixtureWindowLevel") }
            _ = try window(pin, pid: fixture.pid, rows: rows)
        }
        let allowed = Set(pins.map(\.number)); var uncovered = [rect]
        for row in rows {
            guard row[kCGWindowIsOnscreen as String] as? Bool == true,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
                  (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != request.host.pid,
                  let box = rowBounds(row), uncovered.contains(where: { !$0.intersection(box).isEmpty && !$0.intersection(box).isNull }) else { continue }
            guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == fixture.pid,
                  let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, allowed.contains(id),
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1 else { throw Refusal("captureRectangleNotExclusivelyCoveredByOwnedFixture") }
            uncovered = uncovered.flatMap { subtract($0, box) }
            if uncovered.isEmpty { return }
        }
        throw Refusal("ownedFixtureDoesNotCoverCompleteCaptureRectangle")
    }
    static func validate(_ r: Request, root: URL) throws -> [CGPoint] {
        let release = try release(for: r)
        guard root.lastPathComponent.hasPrefix(release.taskPrefix) else { throw Refusal("requestReleaseDirectoryMismatch") }
        let remaining = r.expiresUptime - ProcessInfo.processInfo.systemUptime
        guard r.schema == 1, remaining > 0, remaining <= 120,
              ["window-click", "region-drag", "full-click", "cancel-click", "escape", "scroll"].contains(r.action)
        else { throw Refusal("expiredOrUnsupportedRequest") }
        try sealedHost(r); try consoleAndInput()
        // optionAll also contains off-screen ordering and is not the current
        // front-to-back composited order. Pointer actions need the visible list.
        let options: CGWindowListOption = r.action == "escape" ? .optionAll : .optionOnScreenOnly
        guard let rows = CGWindowListCopyWindowInfo([options, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { throw Refusal("windowCensusUnavailable") }
        let board = try window(r.board, pid: r.host.pid, rows: rows)
        if r.action == "scroll" {
            guard r.mode == "none", r.selection.isEmpty, let scroll = r.scroll,
                  (16...50).contains(scroll.intervalMilliseconds), (2...90).contains(scroll.deltas.count),
                  scroll.deltas.allSatisfy({ abs(Int64($0)) <= 120 }),
                  scroll.deltas.contains(where: { $0 != 0 }), scroll.point.count == 2,
                  scroll.point.allSatisfy(\.isFinite), remaining >= 8 else { throw Refusal("boundedScrollRequired") }
            let momentum = scroll.momentumDeltas ?? []
            guard momentum.isEmpty || ((2...90).contains(momentum.count) && momentum.allSatisfy({ abs(Int64($0)) <= 120 })),
                  Double(scroll.deltas.count + momentum.count + 4) * Double(scroll.intervalMilliseconds) < 6_000 else { throw Refusal("boundedMomentumRequired") }
            let observed = try nodes(r, board: board)
            guard !observed.contains(where: { attr($0, kAXIdentifierAttribute) as? String == "tray-capture-cancel" ||
                                             attr($0, kAXIdentifierAttribute) as? String == "fullscreen-capture-cancel" }) else { throw Refusal("scrollDuringActiveCapture") }
            let trays = observed.filter { attr($0, kAXIdentifierAttribute) as? String == "tray-content" }
            let point = CGPoint(x: scroll.point[0], y: scroll.point[1])
            guard trays.count == 1, let tray = trays.first, let bounds = frame(tray), board.contains(bounds),
                  bounds.insetBy(dx: 3, dy: 3).contains(point) else { throw Refusal("observedTrayScrollPointRequired") }
            try requirePoint(point, allowed: [r.board.number], request: r, rows: rows, identifier: "tray-content")
            return [point]
        }
        // Nonactivating selection panels intentionally leave the browser as
        // frontmost. Pointer input is bound below to the exact raised Host
        // window by both WindowServer and AX hit testing. Keyboard input still
        // requires the Host frontmost and its focused selection receiver.
        guard r.scroll == nil, r.board.level == NSWindow.Level.popUpMenu.rawValue + 2 else {
            throw Refusal("cancelBoardNotRaised")
        }
        if r.action == "escape", NSWorkspace.shared.frontmostApplication?.processIdentifier != r.host.pid {
            throw Refusal("keyboardHostNotFrontmost")
        }
        let cancel = try button(r, board: board)
        if r.action == "cancel-click" {
            guard let rect = frame(cancel) else { throw Refusal("cancelFrame") }
            let p = CGPoint(x: rect.midX, y: rect.midY)
            // The unique enabled AX cancel supplies this exact point. During
            // a nonactivating capture, macOS AX hit testing can return the
            // selection surface's group instead of the visually frontmost
            // board. WindowServer determines mouse delivery; require that
            // exact board first and retain the independent AX process check.
            try requirePoint(p, allowed: [r.board.number], request: r, rows: rows); return [p]
        }
        guard !r.selection.isEmpty, Set(r.selection.map(\.number)).count == r.selection.count else { throw Refusal("selectionWindowsRequired") }
        var selectionRects: [CGRect] = []
        for pin in r.selection {
            selectionRects.append(try window(pin, pid: r.host.pid, rows: rows, visible: r.action != "escape",
                                              level: NSWindow.Level.popUpMenu.rawValue + 1))
        }
        for rect in selectionRects {
            guard NSScreen.screens.contains(where: { screen in
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return false }
                return CGDisplayBounds(id) == rect
            }) else { throw Refusal("selectionWindowDoesNotMatchDisplay") }
        }
        if r.action == "escape" {
            let app = AXUIElementCreateApplication(r.host.pid); _ = AXUIElementSetMessagingTimeout(app, 1)
            guard let raw = attr(app, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
                  let rect = frame(raw as! AXUIElement), selectionRects.contains(rect) else { throw Refusal("focusedSelectionReceiverUnavailable") }
            if let number = attr(raw as! AXUIElement, "AXWindowNumber") as? NSNumber {
                guard r.selection.contains(where: { $0.number == number.uint32Value && (try? $0.rect()) == rect }) else { throw Refusal("focusedSelectionIdentityMismatch") }
            }
            return []
        }
        guard let fixture = r.fixture, let digest = r.fixtureExecutableSHA256, validSHA(digest, count: 64),
              fixture.bundlePath == root.appendingPathComponent("OwnedCaptureTarget.app").path,
              let executable = Bundle(path: fixture.bundlePath)?.executableURL, try hash(executable) == digest else { throw Refusal("taskOwnedFixtureRequired") }
        let points: [CGPoint], captureRect: CGRect
        if r.action == "region-drag" {
            guard r.mode == "region", let raw = r.captureRect, raw.count == 4, raw.allSatisfy(\.isFinite),
                  raw[2] >= 32, raw[3] >= 32, raw[2] <= 2048, raw[3] <= 2048 else { throw Refusal("boundedRegionRequired") }
            captureRect = CGRect(x: raw[0], y: raw[1], width: raw[2], height: raw[3])
            points = (0...8).map { step in
                let t = Double(step) / 8
                return CGPoint(x: captureRect.minX + captureRect.width * t, y: captureRect.minY + captureRect.height * t)
            }
        } else if r.action == "window-click" {
            guard r.mode == "window", let target = r.targetWindow,
                  let pins = r.fixtureWindows, let pin = pins.first(where: { $0.number == target }) else { throw Refusal("ownedWindowTargetRequired") }
            captureRect = try window(pin, pid: fixture.pid, rows: rows)
            let point = CGPoint(x: captureRect.midX, y: captureRect.midY)
            let external = rows.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != r.host.pid }
            guard let actual = topmost(point, rows: external),
                  (actual[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == fixture.pid,
                  (actual[kCGWindowNumber as String] as? NSNumber)?.uint32Value == target else { throw Refusal("ownedTargetWindowOccluded") }
            points = [point]
        } else {
            guard r.mode == "fullScreen", let display = r.displayID,
                  CGDisplayIsActive(display) != 0, CGDisplayIsAsleep(display) == 0 else { throw Refusal("fullScreenDisplayRequired") }
            captureRect = CGDisplayBounds(display)
            guard selectionRects.contains(captureRect) else { throw Refusal("selectedDisplayNotEnrolled") }
            points = [CGPoint(x: captureRect.midX, y: captureRect.midY)]
        }
        try fixtureCoverage(captureRect, request: r, rows: rows)
        for point in points { try requirePoint(point, allowed: Set(r.selection.map(\.number)), request: r, rows: rows) }
        return points
    }
    static func events(_ r: Request, points: [CGPoint]) throws -> [CGEvent] {
        var result: [CGEvent] = []
        let source = CGEventSource(stateID: .privateState)
        if r.action == "escape" {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false) else { throw Refusal("eventAllocation") }
            result = [down, up]
        } else {
            guard let start = points.first, let end = points.last else { throw Refusal("pointPlan") }
            var plan: [(CGEventType, CGPoint)] = [(.mouseMoved, start), (.leftMouseDown, start)]
            if r.action == "region-drag" { plan += points.dropFirst().map { (.leftMouseDragged, $0) } }
            plan.append((.leftMouseUp, end))
            for (type, point) in plan {
                guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { throw Refusal("eventAllocation") }
                event.setIntegerValueField(.mouseEventClickState, value: 1); result.append(event)
            }
        }
        for event in result { event.flags = [] }
        return result
    }
    static func postGesture(_ prepared: [CGEvent], receipt: inout [String: Any]) throws {
        guard let release = prepared.last,
              release.type == .leftMouseUp || release.type == .keyUp,
              prepared.filter({ $0.type == .leftMouseDown || $0.type == .keyDown }).count == 1,
              prepared.filter({ $0.type == .leftMouseUp || $0.type == .keyUp }).count == 1
        else { throw Refusal("unbalancedPreparedGesture") }
        var releasePending = false
        defer {
            // Only balance this invocation's own down. Never release unrelated keys,
            // click again, restore the pointer, or retry a refused action.
            if releasePending {
                release.timestamp = DispatchTime.now().uptimeNanoseconds
                release.post(tap: .cghidEventTap)
                receipt["ownedReleaseIssuedOnEarlyExit"] = true
                servicePostedInput()
            }
        }
        receipt["issued"] = true
        receipt["ownedReleaseIssuedOnEarlyExit"] = false
        receipt["postedEventCount"] = 0
        receipt["eventIntervalMilliseconds"] = 16
        // Preallocate the entire balanced sequence, then give WindowServer time
        // to consume each sample. A tight post loop followed by process exit
        // was observed to leave the drag's up unconsumed on macOS 27.
        // No new down, target retry, AX work or fallible allocation occurs here.
        for (index, event) in prepared.enumerated() {
            if event.type == .leftMouseDown || event.type == .keyDown { releasePending = true }
            event.timestamp = DispatchTime.now().uptimeNanoseconds
            event.post(tap: .cghidEventTap)
            receipt["postedEventCount"] = (receipt["postedEventCount"] as? Int ?? 0) + 1
            if event.type == .leftMouseUp || event.type == .keyUp { releasePending = false }
            if index < prepared.count - 1 { Thread.sleep(forTimeInterval: 0.016) }
        }
        servicePostedInput()
        receipt["postReleaseServiceMilliseconds"] = 100
        let buttons = NSEvent.pressedMouseButtons
        let escapeDown = CGEventSource.keyState(.combinedSessionState, key: 53)
        receipt["mouseButtonsAfterGesture"] = buttons
        receipt["escapeKeyDownAfterGesture"] = escapeDown
        let releaseAge = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: release.type)
        if releaseAge.isFinite { receipt["releaseTypeAgeSeconds"] = releaseAge }
        // This observes only input state. The selected rectangle, saved image
        // and cancellation outcome still require independent product checks.
        guard release.type == .leftMouseUp ? (buttons & 1) == 0 : !escapeDown else {
            throw Refusal("ownedInputStillDownAfterRelease")
        }
    }
    static func servicePostedInput() {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.10
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.10))
        // A run loop with no ready sources may return early. Keep this event
        // source alive for the same bounded interval while WindowServer drains.
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
    }
    static func scrollEvents(_ r: Request, point: CGPoint) throws -> [CGEvent] {
        guard let scroll = r.scroll else { throw Refusal("scrollRequestMissing") }
        let source = CGEventSource(stateID: .privateState)
        var result: [CGEvent] = []
        func event(_ delta: Int32, phase: CGScrollPhase?, momentum: CGMomentumScrollPhase) throws {
            guard let value = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                                      wheel1: delta, wheel2: 0, wheel3: 0) else { throw Refusal("scrollEventAllocation") }
            value.location = point; value.flags = []
            value.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            value.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
            value.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
            result.append(value)
        }
        for (index, delta) in scroll.deltas.enumerated() { try event(delta, phase: index == 0 ? .began : .changed, momentum: .none) }
        try event(0, phase: .ended, momentum: .none)
        if let momentum = scroll.momentumDeltas, !momentum.isEmpty {
            for (index, delta) in momentum.enumerated() { try event(delta, phase: nil, momentum: index == 0 ? .begin : CGMomentumScrollPhase(rawValue: 2)!) }
            try event(0, phase: nil, momentum: .end)
        }
        return result
    }
    static func postScroll(_ r: Request, point: CGPoint, prepared: [CGEvent], receipt: inout [String: Any]) throws {
        guard let scroll = r.scroll,
              let move = CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: .mouseMoved,
                                 mouseCursorPosition: point, mouseButton: .left) else { throw Refusal("scrollPlanMissing") }
        receipt["inputKind"] = "SIMULATED_PIXEL_PHASE_MOMENTUM"
        receipt["physicalTrackpad"] = false
        receipt["initialQuietPreflight"] = true
        receipt["inFlightSharedIdleExclusions"] = ["mouseMoved", "scrollWheel"]
        receipt["inputObservationLimit"] = "Shared HID timers cannot distinguish concurrent same-position physical scrolling from injected scrolling; pointer movement returning between samples may also be missed. This is simulated input, not physical-trackpad qualification."
        receipt["scrollGestureComplete"] = false
        receipt["issued"] = true; receipt["postedEventCount"] = 0
        move.post(tap: .cghidEventTap)
        receipt["positioningMovePosted"] = true
        Thread.sleep(forTimeInterval: 0.04)
        for event in prepared {
            try r.host.validate(host: true); try consoleAndInput(requirePointerIdle: false)
            guard ProcessInfo.processInfo.systemUptime < r.expiresUptime,
                  CGEvent(source: nil)?.location == point,
                  let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { throw Refusal("scrollInterrupted") }
            // Entering history legitimately grows this same top-anchored board.
            // Its process, window, layer, origin and width remain pinned; the
            // fixed input point must still hit the live tray inside that board.
            let board = try window(r.board, pid: r.host.pid, rows: rows, allowingHeightChange: true)
            try requirePoint(point, allowed: [r.board.number], request: r, rows: rows,
                             identifier: "tray-content", containingBoard: board)
            receipt["lastObservedScrollBoardBounds"] = [board.minX, board.minY, board.width, board.height]
            event.post(tap: .cghidEventTap)
            receipt["postedEventCount"] = (receipt["postedEventCount"] as? Int ?? 0) + 1
            Thread.sleep(forTimeInterval: Double(scroll.intervalMilliseconds) / 1000)
        }
        receipt["scrollGestureComplete"] = true
    }
    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        var receipt: [String: Any] = ["issued": false, "startedAt": ISO8601DateFormatter().string(from: Date())]
        var status: Int32 = 2
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.count == 2, ["preflight", "perform"].contains(args[0]) else { throw Refusal("usage: preflight|perform REQUEST.json") }
            let file = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
            let root = try taskRoot(file)
            let request = try JSONDecoder().decode(Request.self, from: Data(contentsOf: file))
            let release = try release(for: request)
            let points = try validate(request, root: root)
            let prepared = try request.action == "scroll" ? scrollEvents(request, point: points[0]) : events(request, points: points)
            receipt["action"] = request.action; receipt["mode"] = request.mode; receipt["pid"] = request.host.pid
            receipt["processBirth"] = [request.host.birthSeconds, request.host.birthMicros]
            receipt["liveCDHash"] = request.host.liveCDHash; receipt["boardWindow"] = request.board.number
            receipt["sourceRevision"] = request.sourceRevision; receipt["binarySHA256"] = request.binarySHA256
            receipt["releaseVersion"] = release.version; receipt["releaseBuild"] = release.build
            receipt["infoSHA256"] = request.infoSHA256
            receipt["requestSHA256"] = try hash(file)
            receipt["points"] = points.map { [$0.x, $0.y] }; receipt["plannedEventCount"] = prepared.count
            if let prior = CGEvent(source: nil)?.location { receipt["priorCursor"] = [prior.x, prior.y] }
            if args[0] == "perform" {
                let repeated = try validate(request, root: root)
                guard repeated == points else { throw Refusal("gesturePlanChangedBeforeInput") }
                receipt["issuedAt"] = ISO8601DateFormatter().string(from: Date()); receipt["issuedUptime"] = ProcessInfo.processInfo.systemUptime
                // All validation and event allocation precede the first down.
                guard request.expiresUptime - ProcessInfo.processInfo.systemUptime > (request.action == "scroll" ? 8 : 2) else { throw Refusal("requestExpiredDuringFinalValidation") }
                try claim(file)
                if request.action == "scroll" {
                    try postScroll(request, point: points[0], prepared: prepared, receipt: &receipt)
                } else {
                    try postGesture(prepared, receipt: &receipt)
                }
                receipt["outcome"] = "inputIssuedObserveActualResultSeparately"
            } else { receipt["outcome"] = "preflightOnlyNoInput" }
            receipt["ok"] = true; status = 0
        } catch { receipt["ok"] = false; receipt["reason"] = (error as? Refusal)?.reason ?? "decodeOrNativeError" }
        receipt["inputState"] = lastInputState
        receipt["finishedAt"] = ISO8601DateFormatter().string(from: Date())
        if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]) { FileHandle.standardOutput.write(data + Data([10])) }
        exit(status)
    }
}
