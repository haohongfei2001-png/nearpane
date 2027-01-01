#if DEBUG && canImport(RiftletCore) && canImport(NearpaneLyricsModule)
import AppKit
import ApplicationServices
import Foundation
import NearpaneCore
import NearpaneUI

/// An actual installed browser with a new profile and a local, nonce-titled page.
/// The production boundary service first avoids its ordinary window at all four
/// edges. The desktop reader then classifies real native fullscreen transitions;
/// this fixture never supplies a fullscreen observation to the product.
@MainActor enum BrowserFullscreenAcceptance {
    // This right-edge fixture starts flush left. Each committed reservation
    // constrains the preceding expected frame, never the original browser size.
    static func expectedRightFrame(previous: CGRect, area: CGRect) -> CGRect {
        let height = min(previous.height, area.height)
        return CGRect(x: area.minX, y: min(max(previous.minY, area.minY), area.maxY - height),
                      width: min(previous.width, area.width), height: height)
    }

    private struct Target: Decodable {
        let nonce, bundleIdentifier, bundlePath, executablePath, pageTitle, sourceCommit: String
        let pid: Int32
    }
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = attribute(element, kAXPositionAttribute), let s = attribute(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              [point.x, point.y, size.width, size.height].allSatisfy(\.isFinite), size.width > 1, size.height > 1 else { return nil }
        return CGRect(origin: point, size: size)
    }
    private static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.width - b.width), abs(a.height - b.height)) <= 2
    }
    private static func actionNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    static func run(session: NativeAcceptanceSession, host: HostSession, modules: EmbeddedModules,
                    mainWindow: NSWindow) async throws {
        let nonce = session.directory.lastPathComponent
        guard ProcessInfo.processInfo.environment["NEARPANE_BROWSER_FULLSCREEN"] == nonce else {
            throw Failure("Browser fullscreen session is not bound to this executable")
        }
        let output = session.directory.appendingPathComponent("browser-fullscreen")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var checks: [[String: Any]] = [], states: [[String: Any]] = [], menuRequests: [[String: Any]] = []
        var receipt: [String: Any] = ["schema": 1, "status": "RUNNING", "nonce": nonce,
            "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
            "scope": "Actual installed browser ordinary four-edge avoidance and preservation on disable, followed by native fullscreen; production boundary worker, reader, panel geometry, live control input and same-window lifecycle",
            "profile": "Executable-bound disposable Host profile and separate temporary browser profile",
            "classificationInjected": false, "browserContent": "Nonce-titled local page without external resources",
            "systemScope": "One real connected display; no fabricated hotplug, gesture, paired Split View or browser upload claim",
            "captureScope": "Geometry and live input; optional failure-only WindowServer image when existing capture access is available",
            "fullscreenInput": "One AXPress on the observed current native View menu command per transition; no AXFullScreen setter or fallback toggle"]
        func save(_ status: String, reason: String? = nil) {
            receipt["status"] = status; receipt["checks"] = checks; receipt["states"] = states
            receipt["nativeMenuRequests"] = menuRequests
            if let reason { receipt["reason"] = reason }
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys, .prettyPrinted]) {
                try? data.write(to: output.appendingPathComponent("receipt.json"), options: .atomic)
            }
        }
        let console = CGSessionCopyCurrentDictionary() as? [String: Any]
        let permissions: [String: Bool] = ["accessibility": AXIsProcessTrusted(), "postEvent": CGPreflightPostEventAccess(),
            "unlockedConsole": console?[kCGSessionOnConsoleKey as String] as? Bool == true &&
                console?["CGSSessionScreenIsLocked"] as? Bool != true]
        receipt["preflight"] = permissions
        guard permissions.values.allSatisfy({ $0 }) else {
            save("NOT_RUN", reason: "Existing Accessibility, PostEvent and an unlocked console are required; no permission was requested or changed")
            return
        }
        let target = try JSONDecoder().decode(Target.self,
            from: Data(contentsOf: session.directory.appendingPathComponent("browser-target.json")))
        let browserURL = URL(fileURLWithPath: target.bundlePath).resolvingSymlinksInPath()
        guard target.nonce == nonce, target.sourceCommit == receipt["sourceCommit"] as? String,
              ["com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac"].contains(target.bundleIdentifier),
              target.pageTitle == "Nearpane Browser " + nonce, target.pid > 1,
              let browser = NSRunningApplication(processIdentifier: target.pid), !browser.isTerminated,
              browser.bundleIdentifier == target.bundleIdentifier, browser.activationPolicy == .regular,
              browser.bundleURL?.resolvingSymlinksInPath() == browserURL,
              browser.executableURL?.resolvingSymlinksInPath().path == target.executablePath,
              Bundle(url: browserURL)?.executableURL?.resolvingSymlinksInPath().path == target.executablePath else {
            save("NOT_RUN", reason: "The runner's independent browser process could not be identified")
            return
        }
        receipt["browser"] = ["pid": target.pid, "bundleIdentifier": target.bundleIdentifier,
            "version": Bundle(url: browserURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"]
        let root = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(root, 0.2)
        var opening: (element: AXUIElement, frame: CGRect, number: CGWindowID)?
        var openingRead: [String: Any] = [:]
        let openingDeadline = ContinuousClock.now.advanced(by: .seconds(15))
        while ContinuousClock.now < openingDeadline, !browser.isTerminated {
            let candidates = (attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter {
                (attribute($0, kAXTitleAttribute) as? String)?.contains(target.pageTitle) == true &&
                    attribute($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
            }
            if candidates.count == 1 {
                let candidate = candidates[0]
                AXUIElementSetMessagingTimeout(candidate, 0.2)
                var fullscreenValue: CFTypeRef?
                let read = AXUIElementCopyAttributeValue(candidate, "AXFullScreen" as CFString, &fullscreenValue)
                let ordinaryFrame = frame(candidate)
                openingRead = ["fullscreenAXError": read.rawValue,
                    "fullscreenBoolean": (fullscreenValue as? Bool).map { $0 as Any } ?? NSNull(),
                    "fullscreenValueType": fullscreenValue.map { CFGetTypeID($0) } ?? 0,
                    "frameReadable": ordinaryFrame != nil]
                if read == .success, fullscreenValue as? Bool == false, let ordinaryFrame {
                    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                        kCGNullWindowID) as? [[String: Any]]
                    let matches = (rows ?? []).filter { row in
                        guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.pid,
                              (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                              let raw = row[kCGWindowBounds as String] as? NSDictionary,
                              let cg = CGRect(dictionaryRepresentation: raw) else { return false }
                        return near(cg, ordinaryFrame)
                    }
                    openingRead["ordinaryFrame"] = NSStringFromRect(ordinaryFrame)
                    openingRead["windowServerReadAvailable"] = rows != nil
                    openingRead["matchingWindowCount"] = matches.count
                    if matches.count == 1,
                       let number = (matches[0][kCGWindowNumber as String] as? NSNumber)?.uint32Value {
                        opening = (candidate, ordinaryFrame, number)
                        break
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        receipt["openingRead"] = openingRead
        guard let opening else {
            save("NOT_RUN", reason: "The owned browser local page did not expose matching ordinary AX and WindowServer geometry within the opening interval")
            return
        }
        // Use the matching opening observation. An unused AXFullScreen setter
        // capability query followed by an immediate duplicate frame read could
        // time out during browser startup after a valid frame was already read.
        // The live state waits below continue to require fresh AX/CG agreement.
        let element = opening.element, original = opening.frame, number = opening.number
        AXUIElementSetMessagingTimeout(element, 0.2)
        guard let display = NSScreen.screens.first(where: { screen in
                  guard let n = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
                  return CGDisplayBounds(n.uint32Value).contains(original)
              }), let displayNumber = display.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(displayNumber.uint32Value)?.takeRetainedValue() else {
            save("NOT_RUN", reason: "The owned browser has no unique window on one actual display"); return
        }
        let displayID = CFUUIDCreateString(nil, uuid) as String
        receipt["window"] = number; receipt["display"] = displayID
        let boundarySupport = output.appendingPathComponent("ordinary-boundary", isDirectory: true)
        let boundary = PublicBoundaryAvoidance(support: boundarySupport)
        let primary = EdgeWindowController(host: host, modules: modules)
        let panels = DisplayPanels(host: host, primary: primary, domains: modules, boundary: boundary)
        let priorRefresh = host.presentationChanged, pointer = NSEvent.mouseLocation
        func refresh() { panels.update(screens: SystemScreens.geometry(), presentingOnly: displayID) }
        func panel() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "np.fullscreen.panel" } }
        func observation() -> DesktopFullscreenObservation {
            host.bus.desktop?.fullscreenObservation(for: displayID, now: Date(), uptime: ProcessInfo.processInfo.systemUptime) ?? .unknown
        }
        func ownsNativePresentation() -> Bool {
            guard case let .native(window) = observation() else { return false }
            return window.pid == target.pid && window.number == number
        }
        func windowServerFrame() -> CGRect? {
            guard let live = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
                  live.count == 1, (live[0][kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.pid,
                  live[0][kCGWindowIsOnscreen as String] as? Bool == true,
                  let raw = live[0][kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: raw)
        }
        func browserState() -> (fullscreen: Bool, frame: CGRect)? {
            guard !browser.isTerminated, browser.executableURL?.resolvingSymlinksInPath().path == target.executablePath,
                  (attribute(element, kAXTitleAttribute) as? String)?.contains(target.pageTitle) == true,
                  let fullscreen = attribute(element, "AXFullScreen") as? Bool, let ax = frame(element),
                  let cg = windowServerFrame(), near(ax, cg) else { return nil }
            return (fullscreen, cg)
        }
        func evidence(_ name: String) {
            var row: [String: Any] = ["name": name, "frontPID": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,
                "hostActive": NSApp.isActive, "hostKey": NSApp.keyWindow != nil, "ordinaryVisible": primary.window?.isVisible ?? false,
                "observation": String(describing: observation()), "windowCount": NSApp.windows.filter {
                    $0.isVisible && $0.identifier?.rawValue == "np.fullscreen.panel" }.count]
            if let current = browserState() { row["nativeFullscreen"] = current.fullscreen; row["browserFrame"] = NSStringFromRect(current.frame) }
            if let current = panel() { row["panelNumber"] = current.windowNumber; row["panelFrame"] = NSStringFromRect(current.frame) }
            if let snapshot = host.bus.desktop {
                row["reader"] = ["revision": snapshot.revision, "freshness": snapshot.freshness.rawValue,
                    "structurallyValid": snapshot.isStructurallyValid, "topologyConsistent": snapshot.topologyConsistent,
                    "accessibility": snapshot.native?.accessibility.rawValue ?? "missing"]
            }
            states.append(row)
        }
        func require(_ name: String, _ condition: Bool) throws {
            checks.append(["name": name, "passed": condition]); evidence(name)
            if !condition { throw Failure(name) }
        }
        func wait(_ name: String, _ predicate: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(18))
            while ContinuousClock.now < deadline {
                await host.refreshDesktop(); refresh()
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(180))
            }
            evidence("timeout-" + name); throw Failure("Native browser state did not complete: " + name)
        }
        func focusRetained() -> Bool {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid && !NSApp.isActive && NSApp.keyWindow == nil
        }
        func requestNativeFullscreen(_ fullscreen: Bool) async throws {
            let expectedTitle = fullscreen ? "Enter Full Screen" : "Exit Full Screen"
            var request: [String: Any] = ["desiredFullscreen": fullscreen, "expectedMenuTitle": expectedTitle,
                "fullscreenPressCount": 0]
            defer {
                menuRequests.append(request)
                save("RUNNING")
            }
            guard browserState()?.fullscreen == !fullscreen, focusRetained(),
                  let rawMenuBar = attribute(root, kAXMenuBarAttribute),
                  CFGetTypeID(rawMenuBar) == AXUIElementGetTypeID() else {
                throw Failure("The owned browser is not in the expected state for its native menu command")
            }
            let menuBar = rawMenuBar as! AXUIElement
            let topItems = attribute(menuBar, kAXChildrenAttribute) as? [AXUIElement] ?? []
            request["menuBarTitles"] = topItems.compactMap { attribute($0, kAXTitleAttribute) as? String }
            let viewItems = topItems.filter { attribute($0, kAXTitleAttribute) as? String == "View" }
            guard viewItems.count == 1 else { throw Failure("The running browser has no unique native View menu") }
            let viewMenu = viewItems[0]
            AXUIElementSetMessagingTimeout(viewMenu, 0.5)
            request["openViewMenuAXError"] = AXUIElementPerformAction(viewMenu, kAXPressAction as CFString).rawValue
            var selected: AXUIElement?
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while ContinuousClock.now < deadline {
                let children = attribute(viewMenu, kAXChildrenAttribute) as? [AXUIElement] ?? []
                let items = children.flatMap { child -> [AXUIElement] in
                    attribute(child, kAXRoleAttribute) as? String == kAXMenuRole
                        ? (attribute(child, kAXChildrenAttribute) as? [AXUIElement] ?? []) : [child]
                }
                request["viewMenuTitles"] = items.compactMap { attribute($0, kAXTitleAttribute) as? String }
                let matches = items.filter { attribute($0, kAXTitleAttribute) as? String == expectedTitle }
                var unique: [AXUIElement] = []
                for item in matches where !unique.contains(where: { CFEqual($0, item) }) { unique.append(item) }
                request["duplicateElementReferences"] = matches.count - unique.count
                let candidates = unique.map { item -> (element: AXUIElement, evidence: [String: Any], available: Bool, standardShortcut: Bool) in
                    let actions = actionNames(item)
                    let enabled = attribute(item, kAXEnabledAttribute) as? Bool
                    let hidden = attribute(item, "AXHidden") as? Bool
                    let visible = attribute(item, "AXVisible") as? Bool
                    let key = attribute(item, kAXMenuItemCmdCharAttribute) as? String
                    let modifiers = (attribute(item, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue
                    let basicModifiers = modifiers.map { $0 & 0x0F }
                    var row: [String: Any] = ["title": expectedTitle, "actions": actions]
                    row["role"] = attribute(item, kAXRoleAttribute) as? String
                    row["enabled"] = enabled; row["hidden"] = hidden; row["visible"] = visible
                    row["commandCharacter"] = key; row["commandModifiers"] = modifiers
                    row["basicCommandModifiers"] = basicModifiers
                    row["additionalModifierBits"] = modifiers.map { $0 & ~0x0F }
                    row["commandVirtualKey"] = attribute(item, kAXMenuItemCmdVirtualKeyAttribute) as? NSNumber
                    row["commandGlyph"] = attribute(item, kAXMenuItemCmdGlyphAttribute) as? NSNumber
                    if let rect = frame(item) { row["frame"] = NSStringFromRect(rect) }
                    if let rawParent = attribute(item, kAXParentAttribute), CFGetTypeID(rawParent) == AXUIElementGetTypeID() {
                        let parent = rawParent as! AXUIElement
                        row["parentRole"] = attribute(parent, kAXRoleAttribute) as? String
                        row["parentTitle"] = attribute(parent, kAXTitleAttribute) as? String
                    }
                    // The four standard AX modifier bits are Shift, Option,
                    // Control and NoCommand. Newer macOS also reports additional
                    // bits (the observed commands were 0x14 and 0x18). Preserve
                    // those raw flags while selecting Control with Command,
                    // rather than mistaking extra bits for a different shortcut.
                    return (item, row, enabled == true && hidden != true && visible != false && actions.contains(kAXPressAction),
                            key?.lowercased() == "f" && basicModifiers == 4)
                }
                request["fullscreenCandidates"] = candidates.map { $0.evidence }
                let available = candidates.filter { $0.available }
                let nativeShortcut = available.filter { $0.standardShortcut }
                if nativeShortcut.count == 1 {
                    selected = nativeShortcut[0].element
                    request["selectionReason"] = "Unique available native Control+Command+F command"
                    break
                }
                if available.count == 1 {
                    selected = available[0].element
                    request["selectionReason"] = "Only available fullscreen command after AX identity and visibility filtering"
                    break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let selected else { throw Failure("The running browser did not expose a unique available native " + expectedTitle + " menu command") }
            request["observedMenuTitle"] = attribute(selected, kAXTitleAttribute) as? String
            request["observedActions"] = actionNames(selected)
            if let rect = frame(selected) { request["menuItemFrame"] = NSStringFromRect(rect) }
            AXUIElementSetMessagingTimeout(selected, 0.5)
            // An AX action may time out after starting the native animation. Do
            // not repeat or toggle it based on the synchronous return code: the
            // existing AX + WindowServer + production-reader waits decide whether
            // this one observed command actually reached the requested state.
            let result = AXUIElementPerformAction(selected, kAXPressAction as CFString)
            request["fullscreenPressCount"] = 1
            request["pressAXError"] = result.rawValue
            request["pressReturnedSuccess"] = result == .success
        }
        let notebookKey = "nearpane-domain-" + BuiltinCatalog.memo
        var boundaryFinished = false
        var ordinaryStates: [[String: Any]] = []
        func observeOrdinaryEdges() async throws {
            // Use the same starting frame for each independent edge trial.
            // Verify preservation after disabling before seeding the next edge.
            let visible = display.visibleFrame
            let desktopTop = NSScreen.screens.first?.frame.maxY ?? display.frame.maxY
            let clearance = CGFloat(DesktopWorkArea.avoidanceClearance)
            let seeded = CGRect(x: visible.minX, y: desktopTop - visible.maxY,
                                width: visible.width, height: visible.height)
            var position = seeded.origin, size = seeded.size
            guard let positionValue = AXValueCreate(.cgPoint, &position), let sizeValue = AXValueCreate(.cgSize, &size) else {
                throw Failure("Unable to prepare the owned browser's initial ordinary geometry")
            }
            // Move first: AppKit constrains a size request to the space left
            // at the window's current origin. Resizing at the old inset origin
            // would clip the requested work-area size before the move.
            let positionResult = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
            let sizeResult = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            receipt["ordinaryInitialPlacement"] = ["requested": NSStringFromRect(seeded),
                "sizeAXError": sizeResult.rawValue, "positionAXError": positionResult.rawValue,
                "purpose": "Seed the owned fixture before each independent edge trial"]
            try await wait("ordinary-initial-placement") {
                browserState().map { !$0.fullscreen && near($0.frame, seeded) } == true
            }
            guard let baseline = browserState()?.frame else { throw Failure("Owned browser baseline is unavailable") }
            boundary.setEnabled(false)
            boundary.start(host: host)
            refresh()
            // The isolated worker receives geometry through the production
            // DisplayPanels callbacks. The fixture only reads that committed
            // result; it must not turn a resize preview into a reservation.
            func readWorkArea() throws -> CGRect {
                guard primary.window?.isVisible == true,
                      let area = boundary.committedWorkArea(on: displayID) else {
                    throw Failure("No ordinary reservation for the mounted sidebar")
                }
                return CGRect(x: area.x, y: area.y, width: area.width, height: area.height)
            }
            for edge in [SurfaceEdge.left, .top, .bottom, .right] {
                // Each edge starts from the same independent fixture. Never
                // ask the product to restore an earlier experiment's placement.
                if edge != .left {
                    try require("seed-" + edge.rawValue,
                        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue) == .success &&
                        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue) == .success)
                    try await wait("seed-" + edge.rawValue) { browserState().map { near($0.frame, baseline) } == true }
                }
                var next = host.panelPresentationSettings(on: displayID)
                next.edge = edge
                await host.setDisplaySettings(next, id: displayID)
                refresh()
                let allowed = try readWorkArea()
                boundary.setEnabled(true)
                try await wait("ordinary-avoid-" + edge.rawValue) {
                    boundary.enabled && browserState().map {
                        !$0.fullscreen && !near($0.frame, baseline) && allowed.insetBy(dx: -2, dy: -2).contains($0.frame)
                    } == true
                }
                guard let applied = browserState()?.frame else { throw Failure("Owned browser adjusted frame is unavailable") }
                let journalURL = boundarySupport.appendingPathComponent("PublicBoundary/recovery.json")
                try require("real-browser-ordinary-" + edge.rawValue + "-avoids-reserved-edge",
                    !near(applied, baseline) && allowed.insetBy(dx: -2, dy: -2).contains(applied)
                    && !FileManager.default.fileExists(atPath: journalURL.path))
                guard let panelFrame = primary.window?.frame else { throw Failure("Missing ordinary panel frame") }
                let measuredClearance: CGFloat
                switch edge {
                case .left: measuredClearance = allowed.minX - panelFrame.maxX
                case .right: measuredClearance = panelFrame.minX - allowed.maxX
                case .top: measuredClearance = allowed.minY - (desktopTop - panelFrame.minY)
                case .bottom: measuredClearance = desktopTop - panelFrame.maxY - allowed.maxY
                }
                try require("ordinary-" + edge.rawValue + "-reservation-keeps-inner-clearance",
                    abs(measuredClearance - clearance) <= 1)
                ordinaryStates.append(["edge": edge.rawValue, "original": NSStringFromRect(baseline),
                    "ordinaryWorkArea": NSStringFromRect(allowed), "applied": NSStringFromRect(applied),
                    "panelFrame": NSStringFromRect(panelFrame), "clearance": measuredClearance,
                    "expectedClearance": clearance,
                    "writesRecoveryJournal": false])
                receipt["ordinaryBoundary"] = ordinaryStates
                if edge == .right, let sidebar = primary.window {
                    // Keep the same managed window throughout. A fixed full-width
                    // reservation, cumulative shrink or a stale release all fail.
                    // The Dock can release vertical space after initial placement.
                    // This fixture fills the width, but avoidance must not grow
                    // the browser's original height to fill a taller work area.
                    // Derive the expected frame independently of the AX worker.
                    var targets = [String: [String: String]]()
                    func expectedBrowser(from previous: CGRect, in area: CGRect, phase: String) -> CGRect {
                        let expected = expectedRightFrame(previous: previous, area: area)
                        targets[phase] = ["workArea": NSStringFromRect(area),
                                          "expectedBrowser": NSStringFromRect(expected)]
                        receipt["ordinaryRightTargets"] = targets
                        return expected
                    }
                    await panels.toggleSidebarMinimization()
                    try await wait("ordinary-notebook-minimized") {
                        host.configuration.surfaceMinimized && panels.isSidebarMinimized &&
                            ExperienceV24Acceptance.hasColumn([notebookKey], in: sidebar, folded: true)
                    }
                    let folded = try readWorkArea()
                    let foldedBrowser = expectedBrowser(from: applied, in: folded, phase: "folded")
                    try await wait("ordinary-browser-keeps-current-width") {
                        browserState().map { !$0.fullscreen && near($0.frame, foldedBrowser) } == true
                    }
                    try require("ordinary-folded-reservation-matches-column",
                        folded.width > allowed.width && abs(sidebar.frame.minX - folded.maxX - clearance) <= 1)
                    try await ExperienceV24Acceptance.click(notebookKey, in: sidebar)
                    try await wait("ordinary-notebook-expanded") {
                        UnifiedWorkbenchAcceptance.visibleDomainIDs(in: sidebar) == [BuiltinCatalog.memo] &&
                            ExperienceV24Acceptance.hasColumn([notebookKey], in: sidebar, folded: false)
                    }
                    let expanded = try readWorkArea()
                    let expandedBrowser = expectedBrowser(from: foldedBrowser, in: expanded, phase: "expanded")
                    try await wait("ordinary-browser-avoids-expanded-notebook") {
                        browserState().map { !$0.fullscreen && near($0.frame, expandedBrowser) } == true
                    }
                    try require("ordinary-expanded-reservation-matches-workspace",
                        expanded.width < folded.width && abs(sidebar.frame.minX - expanded.maxX - clearance) <= 1)
                    try await ExperienceV24Acceptance.click(notebookKey, in: sidebar)
                    try await wait("ordinary-notebook-refolded") {
                        panels.isSidebarMinimized && ExperienceV24Acceptance.hasColumn([notebookKey], in: sidebar, folded: true)
                    }
                    try require("ordinary-refold-reservation-unchanged", try readWorkArea() == folded)
                    try await wait("ordinary-browser-stays-on-refold") {
                        browserState().map { !$0.fullscreen && near($0.frame, expandedBrowser) } == true
                    }
                    await panels.toggleSidebarMinimization()
                    try await wait("ordinary-notebook-restored") {
                        !host.configuration.surfaceMinimized && abs(sidebar.frame.minX - allowed.maxX - clearance) <= 1
                    }
                    try require("ordinary-restore-reservation-unchanged", try readWorkArea() == allowed)
                    try await wait("ordinary-browser-keeps-expanded-width") {
                        browserState().map { !$0.fullscreen && near($0.frame, expandedBrowser) } == true
                    }
                    let original = sidebar.frame
                    let grip = CGPoint(x: original.minX + 2, y: original.midY)
                    // Cross the released strip by the first complete key step.
                    let slack = max(0, allowed.width - expandedBrowser.width)
                    let step = CGFloat(WorkbenchButtonGrid.railPitch)
                    let delta = (floor(slack / step) + 1) * step
                    let wider = CGPoint(x: grip.x - delta, y: grip.y)
                    try await ExperienceV23Acceptance.drag(in: sidebar, from: grip, to: wider, trackingPanel: true) {
                        var samples = [[String: String]]()
                        // Exercise repeated real presentation refreshes while
                        // the native mouse gesture is still held. Neither the
                        // committed area nor the browser may follow the preview.
                        for _ in 0..<3 {
                            await host.refreshDesktop(); refresh()
                            let area = try readWorkArea()
                            let current = browserState()
                            samples.append(["preview": NSStringFromRect(sidebar.frame),
                                "workArea": NSStringFromRect(area),
                                "browser": current.map { NSStringFromRect($0.frame) } ?? "absent"])
                            try require("ordinary-resize-preview-keeps-committed-work-area-\(samples.count)",
                                CGEventSource.buttonState(.combinedSessionState, button: .left) &&
                                abs(original.maxX - sidebar.frame.maxX) <= 1 &&
                                abs(sidebar.frame.width - original.width - delta) <= 1 && near(area, allowed) &&
                                current.map { !$0.fullscreen && near($0.frame, expandedBrowser) } == true && focusRetained())
                        }
                        receipt["heldResize"] = ["initial": NSStringFromRect(original),
                            "held": NSStringFromRect(sidebar.frame), "samples": samples]
                    }
                    try await wait("ordinary-resize-committed") {
                        guard let area = try? readWorkArea() else { return false }
                        let target = expectedBrowser(from: expandedBrowser, in: area, phase: "released")
                        return abs(target.width - expandedBrowser.width + delta - slack) <= 1 &&
                            abs(sidebar.frame.width - original.width - delta) <= 1 &&
                            abs(allowed.width - area.width - delta) <= 1 &&
                            browserState().map { !$0.fullscreen && near($0.frame, target) } == true
                    }
                    receipt["releasedResize"] = ["panel": NSStringFromRect(sidebar.frame),
                        "workArea": NSStringFromRect(try readWorkArea()),
                        "browser": browserState().map { NSStringFromRect($0.frame) } ?? "absent"]
                    try require("ordinary-browser-resizes-after-mouse-up", !CGEventSource.buttonState(.combinedSessionState, button: .left) && focusRetained())
                    let releasedFrame = try readWorkArea()
                    let releasedTarget = expectedBrowser(from: expandedBrowser, in: releasedFrame, phase: "retained")
                    try await ExperienceV23Acceptance.drag(in: sidebar, from: wider, to: grip, trackingPanel: true)
                    try await wait("ordinary-grip-restored") { near(sidebar.frame, original) }
                    let reset = try readWorkArea()
                    try await wait("ordinary-browser-keeps-current-width-after-drag") {
                        browserState().map { near($0.frame, releasedTarget) } == true
                    }
                    try require("ordinary-resize-does-not-compound", near(reset, allowed) && focusRetained())
                }
                guard let current = browserState()?.frame else { throw Failure("Missing ordinary browser frame") }
                boundary.setEnabled(false)
                // Observe the whole retention interval. A single delayed AX read
                // cannot distinguish missing metadata from an actual window move.
                var samples: [String] = []
                var retained = true
                for _ in 0..<3 {
                    try await Task.sleep(for: .milliseconds(150))
                    let rect = windowServerFrame()
                    samples.append(rect.map { NSStringFromRect($0) } ?? "unavailable")
                    guard let rect, near(rect, current) else { retained = false; break }
                }
                let final = browserState()
                let journal = FileManager.default.fileExists(atPath: journalURL.path)
                ordinaryStates[ordinaryStates.count - 1]["disabled"] = [
                    "before": NSStringFromRect(current), "windowServer": samples,
                    "verifiedBrowser": final.map { NSStringFromRect($0.frame) } ?? "unavailable",
                    "enabled": boundary.enabled, "managed": boundary.managedCount, "journal": journal
                ] as [String: Any]
                receipt["ordinaryBoundary"] = ordinaryStates
                try require("real-browser-ordinary-" + edge.rawValue + "-disable-preserves-current",
                    !boundary.enabled && boundary.managedCount == 0 && !journal && retained
                    && final.map { !$0.fullscreen && near($0.frame, current) } == true)
            }
            boundaryFinished = await boundary.finish()
            try require("ordinary-avoidance-stopped-before-native-fullscreen", boundaryFinished)
            receipt["ordinaryBoundaryManualRestoration"] = false
        }
        host.presentationChanged = refresh; panels.refresh = refresh
        defer {
            // The runner closes its own disposable browser process on failure;
            // do not send a second fullscreen command during an uncertain transition.
            panels.stop(); primary.close(); host.presentationChanged = priorRefresh
            CGWarpMouseCursorPosition(CGPoint(x: pointer.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - pointer.y))
        }
        do {
            // Only the built-in Stable notebook participates. No R4 engine,
            // player, microphone, external attachment or module download starts.
            for preference in host.registry.preferences { _ = await host.handle(.setEnabled(preference.id, preference.id == BuiltinCatalog.memo)) }
            var settings = host.panelPresentationSettings(on: displayID)
            settings.edge = .right; settings.fullscreenTools.enabled = true; settings.fullscreenTools.corner = .topRight
            settings.fullscreenTools.verticalFraction = nil
            await host.setDisplaySettings(settings, id: displayID)
            mainWindow.orderOut(nil)
            _ = browser.activate(options: .activateIgnoringOtherApps)
            try await wait("ordinary") { if case .ordinary = observation() { return browserState()?.fullscreen == false && primary.window?.isVisible == true && focusRetained() }; return false }
            let ordinaryNumber = primary.window?.windowNumber
            try require("real-browser-ordinary-before-entry", panels.fixtureFullscreen == nil && panel() == nil)
            try await observeOrdinaryEdges()
            try await requestNativeFullscreen(true)
            try await wait("compact-rail") { ownsNativePresentation() && browserState()?.fullscreen == true && panel().map {
                panels.isSidebarMinimized && $0.isOnActiveSpace &&
                    ExperienceV24Acceptance.hasColumn([notebookKey], in: $0, folded: true) } == true }
            try require("browser-reached-native-fullscreen", ownsNativePresentation() && browserState()?.fullscreen == true)
            guard let surface = panel(), let initialFull = browserState()?.frame else { throw Failure("No live browser rail") }
            let railNumber = surface.windowNumber
            let initialRail = surface.frame
            try require("68pt-column-with-full-size-notebook-button", panels.isSidebarMinimized &&
                ExperienceV24Acceptance.hasColumn([notebookKey], in: surface, folded: true))
            try require("rail-is-actually-onscreen-and-keeps-browser-focus", surface.isOnActiveSpace && focusRetained() &&
                primary.window?.isVisible != true && NSApp.windows.filter { $0.isVisible && $0.identifier?.rawValue == "np.fullscreen.panel" }.count == 1)
            let grip = CGPoint(x: initialRail.maxX - 3, y: initialRail.midY)
            let lowered = CGPoint(x: grip.x, y: grip.y - 86)
            try await ExperienceV23Acceptance.drag(in: surface, from: grip, to: lowered, trackingPanel: true)
            try await wait("fullscreen-position-stored") {
                host.panelPresentationSettings(on: displayID).fullscreenTools.verticalFraction != nil &&
                    abs(initialRail.maxY - surface.frame.maxY - 86) <= 1
            }
            let rail = surface.frame
            guard let loweredFraction = host.panelPresentationSettings(on: displayID).fullscreenTools.verticalFraction
            else { throw Failure("The browser rail drag was not persisted") }
            receipt["draggedColumn"] = ["initial": NSStringFromRect(initialRail), "moved": NSStringFromRect(rail)]
            try require("real-fullscreen-drag-keeps-side-and-focus",
                panel() === surface && surface.windowNumber == railNumber && focusRetained() &&
                abs(initialRail.maxX - rail.maxX) <= 1 && browserState().map { near($0.frame, initialFull) } == true)
            // One physical press 21 pt off centre, inside the draggable
            // padding of the real notebook key. Closing still uses the centre.
            try await ExperienceV24Acceptance.click(notebookKey, in: surface, inKeyPadding: true, requireTopmost: true)
            try await wait("expanded") {
                panel() === surface && !panels.isSidebarMinimized &&
                    surface.isOnActiveSpace && UnifiedWorkbenchAcceptance.visibleDomainIDs(in: surface) == [BuiltinCatalog.memo] &&
                    ExperienceV24Acceptance.hasColumn([notebookKey], in: surface, folded: false)
            }
            try require("real-rail-padding-tap-expands-the-same-surface", surface.windowNumber == railNumber && focusRetained() &&
                abs(surface.frame.maxX - rail.maxX) <= 0.5 && abs(surface.frame.maxY - rail.maxY) <= 0.5 &&
                browserState().map { $0.fullscreen && near($0.frame, initialFull) } == true)
            func notebookViewportReachable() -> Bool {
                guard let editor = UnifiedWorkbenchAcceptance.nativeTextEditor("quick-notes-editor", in: surface),
                      let viewport = editor.enclosingScrollView, viewport.window === surface,
                      !viewport.isHiddenOrHasHiddenAncestor else { return false }
                let frame = surface.convertToScreen(viewport.convert(viewport.bounds, to: nil))
                return frame.width > 20 && frame.height > 20 && frame.maxX <= rail.minX &&
                    surface.frame.insetBy(dx: -0.5, dy: -0.5).contains(frame)
            }
            // Observe the embedded editor after the queued native refit. This
            // does not refresh the provider or force panel placement.
            let notebookDeadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !notebookViewportReachable(), ContinuousClock.now < notebookDeadline {
                try await Task.sleep(for: .milliseconds(40))
            }
            try require("real-notebook-button-selects-the-only-domain",
                UnifiedWorkbenchAcceptance.visibleDomainIDs(in: surface) == [BuiltinCatalog.memo] &&
                notebookViewportReachable() && focusRetained())
            func restoredColumn() -> Bool {
                panel() === surface && panels.isSidebarMinimized && surface.frame == rail &&
                    surface.isOnActiveSpace &&
                    ExperienceV24Acceptance.hasColumn([notebookKey], in: surface, folded: true)
            }
            try await ExperienceV24Acceptance.click(notebookKey, in: surface)
            try await wait("collapsed", restoredColumn)
            try require("real-close-input-restores-the-same-rail", surface.windowNumber == railNumber && panels.isSidebarMinimized && focusRetained())
            await panels.toggleSidebarMinimization()
            try await wait("menu-expanded") { panel() === surface && !panels.isSidebarMinimized && notebookViewportReachable() }
            await panels.toggleSidebarMinimization()
            try await wait("menu-collapsed", restoredColumn)
            try require("menu-actions-reuse-panel-without-resizing-browser", surface.windowNumber == railNumber && focusRetained() &&
                browserState().map { $0.fullscreen && near($0.frame, initialFull) } == true)
            try await ExperienceV23Acceptance.drag(in: surface, from: lowered, to: grip, trackingPanel: true)
            try await wait("fullscreen-drag-back") {
                // Automatic placement leaves room for browser chrome. Dragging
                // back restores the observed origin, which need not be the top.
                guard let saved = host.panelPresentationSettings(on: displayID).fullscreenTools.verticalFraction
                else { return false }
                return saved >= 0 && saved < loweredFraction && near(surface.frame, initialRail)
            }
            try require("real-drag-back-keeps-the-browser-fullscreen", panel() === surface && focusRetained() &&
                browserState().map { $0.fullscreen && near($0.frame, initialFull) } == true)
            try await requestNativeFullscreen(false)
            try await wait("ordinary-return") { if case .ordinary = observation() { return browserState()?.fullscreen == false && panel() == nil && primary.window?.isVisible == true }; return false }
            try require("browser-reached-native-exit", browserState()?.fullscreen == false && panel() == nil)
            try require("native-exit-restores-original-sidebar-and-browser-focus", primary.window?.windowNumber == ordinaryNumber && focusRetained())
            receipt["normalNativeExitObserved"] = true
            save("PASS")
        } catch {
            if let surface = panel() {
                receipt["failurePanel"] = [
                    "number": surface.windowNumber, "frame": NSStringFromRect(surface.frame),
                    "visibleDomainIDs": UnifiedWorkbenchAcceptance.visibleDomainIDs(in: surface).sorted(),
                    "nodes": UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: surface)]
            }
            if !boundaryFinished {
                boundaryFinished = await boundary.finish()
                receipt["ordinaryBoundaryFailureRecoveryCompleted"] = boundaryFinished
            }
            let reason = error.localizedDescription
            save("FAIL", reason: reason)
            if ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true", CGPreflightScreenCaptureAccess() {
                do {
                    receipt["failureScreenshot"] = try SidebarDesktopAcceptance.captureDisplay(displayNumber.uint32Value,
                        name: "failure-desktop", to: output)
                } catch let captureError {
                    receipt["failureScreenshot"] = ["status": "UNAVAILABLE", "reason": captureError.localizedDescription]
                }
            } else {
                receipt["failureScreenshot"] = ["status": "UNAVAILABLE",
                    "reason": "A disposable CI desktop and existing screen-capture access are required; no permission was requested"]
            }
            save("FAIL", reason: reason)
            throw error
        }
    }
}
#endif
