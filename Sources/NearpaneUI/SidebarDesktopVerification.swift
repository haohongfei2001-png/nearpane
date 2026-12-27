#if DEBUG
import AppKit
import Foundation
import NearpaneCore

/// Read-only native visual evidence. The separately signed document process owns
/// every admitted window; pixels use the unmodified production gallery/SCStream.
/// This neither grants capture permission nor authorizes a window dispatch.
@MainActor public final class SidebarDesktopVerification {
    private struct DocumentWindow: Decodable {
        let number: UInt32
        let frame: SurfaceRect
        let frontToBack: Int?
        let dark: Bool
        let contentSHA256: String
        let requestedFrame: SurfaceRect
        let appKitFrame: SurfaceRect
        let geometryMatchesRequest: Bool
    }
    private struct Documents: Decodable {
        struct Command: Codable, Equatable {
            let layout: String?
            let edge: String?
            let dark: Bool?
            let count: Int?
            let groupSizes: [Int]?
        }
        let pid: Int32
        let executable: String
        let windows: [DocumentWindow]
        let geometryReadback: [DocumentWindow]
        let ready: Bool
        let expectedWindowCount: Int
        let command: Command
    }
    private struct PhysicalWindow: Equatable {
        let number: UInt32
        let frame: SurfaceRect
    }
    private struct CaptureState: Equatable {
        let windows: [PhysicalWindow]
        let frontToBack: [UInt32]
        let pixelInputs: [UInt32: PixelInput]
    }
    private struct PixelInput: Equatable {
        let number: UInt32
        let pid: Int32
        let birth: UInt64
        let width, height: Double
        let dark: Bool
        let contentSHA256: String
        var json: [String: Any] {
            ["number": number, "pid": pid, "birth": birth, "width": width, "height": height,
             "dark": dark, "contentSHA256": contentSHA256,
             "contentScope": "Read-only SHA-256 of the real fixture NSTextView text; typography is immutable for each window lifetime"]
        }
    }
    private struct FrameRequirement {
        let input: PixelInput
        let receivedFloor: TimeInterval
        let reusedUnchangedPixelState: Bool
    }
    @MainActor private final class Source {
        let url: URL
        let pid: Int32
        let birth: UInt64
        let executable: URL
        let screen: ScreenGeometry
        var maximumCount = 0
        var documentLayout = "natural"
        private(set) var documentHandshake: [String: Any] = [:]
        private(set) var requestedCommand: Documents.Command?

        init(url: URL, screen: ScreenGeometry) throws {
            self.url = url; self.screen = screen
            let documents = try JSONDecoder().decode(Documents.self, from: Data(contentsOf: url))
            let process = try OrdinaryProcessImage.read(documents.pid)
            guard process.executable.path == documents.executable,
                  NSRunningApplication(processIdentifier: documents.pid)?.bundleIdentifier == "com.holdsnow.visualdocuments",
                  (try? OrdinaryProcessImage.signingDigest(documents.pid)) != nil else {
                throw CocoaError(.fileReadNoPermission)
            }
            pid = documents.pid; birth = process.launch; executable = process.executable
        }

        /// A new AppKit window can be allocated before WindowServer publishes
        /// it. Wait for the exact requested command and ready owned cohort;
        /// neither a fixed delay nor a previous same-layout manifest is evidence.
        func waitForDocuments(_ command: Documents.Command) async throws -> Documents {
            let requested = try JSONSerialization.jsonObject(with: JSONEncoder().encode(command))
            let began = ContinuousClock.now
            let deadline = began.advanced(by: .seconds(6))
            var attempts = 0
            var last: [String: Any] = [:]
            repeat {
                try Task.checkCancellation()
                let live = try OrdinaryProcessImage.read(pid)
                guard live.launch == birth, live.executable == executable,
                      NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.holdsnow.visualdocuments" else {
                    throw NSError(domain: "Nearpane.DesktopVisual", code: 4, userInfo: [NSLocalizedDescriptionKey:
                        "Document handshake rejected: the original PID, process birth, executable or fixture bundle changed."])
                }
                attempts += 1
                do {
                    let documents = try JSONDecoder().decode(Documents.self, from: Data(contentsOf: url))
                    let commandReadback = try JSONSerialization.jsonObject(with: JSONEncoder().encode(documents.command))
                    let sameOwner = documents.pid == pid && documents.executable == executable.path
                    let geometry = readyGeometry(documents.ready ? documents.windows : documents.geometryReadback)
                    last = ["ready": documents.ready, "expectedWindowCount": documents.expectedWindowCount,
                        "publishedWindowCount": documents.windows.count, "command": commandReadback,
                        "ownerMatches": sameOwner, "windowNumbers": documents.windows.map(\.number),
                        "geometryReadback": geometry]
                    guard sameOwner else {
                        throw NSError(domain: "Nearpane.DesktopVisual", code: 4, userInfo: [NSLocalizedDescriptionKey:
                            "Document handshake rejected: published cohort owner differs from the original attributed process."])
                    }
                    if documents.command == command, documents.ready,
                       documents.expectedWindowCount == command.count,
                       documents.windows.count == command.count,
                       geometry.count == documents.windows.count,
                       geometry.allSatisfy({ $0["passed"] as? Bool == true }),
                       Set(documents.windows.map(\.number)).count == documents.windows.count,
                       documents.windows.allSatisfy({ $0.number > 0 && $0.frame.geometry.isValid
                           && $0.geometryMatchesRequest && $0.frame == $0.requestedFrame && $0.appKitFrame == $0.requestedFrame
                           && $0.dark == command.dark && $0.contentSHA256.count == 64
                           && $0.contentSHA256.allSatisfy({ $0.isHexDigit }) }) {
                        requestedCommand = command
                        documentHandshake = ["passed": true, "attempts": attempts, "requested": requested,
                            "observed": last, "fixedDelayUsed": false,
                            "geometryMatchesRequestedFrames": true,
                            "scope": "Exact ready document command, requested AppKit bounds and independently re-read WindowServer geometry before pixel inputs are frozen; original frame time floor is retained"]
                        return documents
                    }
                } catch let error as NSError where error.domain == "Nearpane.DesktopVisual" { throw error }
                catch { last = ["readError": error.localizedDescription] }
                try await Task.sleep(for: .milliseconds(50))
            } while ContinuousClock.now < deadline
            documentHandshake = ["passed": false, "attempts": attempts, "requested": requested,
                "observed": last, "fixedDelayUsed": false]
            throw NSError(domain: "Nearpane.DesktopVisual", code: 5, userInfo: [NSLocalizedDescriptionKey:
                "Document handshake timed out after 6 seconds. Requested: \(requested). Last observed: \(last)."])
        }

        private func readyGeometry(_ windows: [DocumentWindow]) -> [[String: Any]] {
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
            let publicIDs = Set(NSWindow.windowNumbers(options: .allApplications)?.map(\.uint32Value) ?? [])
            func values(_ frame: SurfaceRect) -> [String: Double] {
                ["x": frame.x, "y": frame.y, "width": frame.width, "height": frame.height]
            }
            return windows.map { window in
                let matches = rows.filter { ($0[kCGWindowNumber as String] as? UInt32) == window.number }
                let row = matches.first
                let actual = (row?[kCGWindowBounds as String] as? NSDictionary)
                    .flatMap { CGRect(dictionaryRepresentation: $0) }
                    .map { SurfaceRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
                let owned = matches.count == 1 && row?[kCGWindowOwnerPID as String] as? Int32 == pid
                    && row?[kCGWindowLayer as String] as? Int == 0
                    && row?[kCGWindowIsOnscreen as String] as? Bool == true && publicIDs.contains(window.number)
                let matchesRequest = owned && window.geometryMatchesRequest && window.frame == window.requestedFrame
                    && window.appKitFrame == window.requestedFrame && actual == window.requestedFrame
                return ["number": window.number, "passed": matchesRequest,
                    "ownedOrdinaryOnscreenWindow": owned, "requestedFrame": values(window.requestedFrame),
                    "appKitFrame": values(window.appKitFrame), "publishedWindowServerFrame": values(window.frame),
                    "currentWindowServerFrame": actual.map { values($0) as Any } ?? NSNull()]
            }
        }

        func pixelInputs(_ documents: Documents) -> [UInt32: PixelInput] {
            Dictionary(uniqueKeysWithValues: documents.windows.map { window in
                (window.number, PixelInput(number: window.number, pid: pid, birth: birth,
                    width: window.frame.width, height: window.frame.height, dark: window.dark,
                    contentSHA256: window.contentSHA256))
            })
        }

        /// Independent WindowServer read at the screenshot boundary. Only the
        /// onscreen list promises front-to-back order; the all-window inventory
        /// is not a stacking witness. Compare the owned windows' relative order
        /// so intervening system overlays do not affect the result.
        func physicalCohort() throws -> CaptureState {
            let live = try OrdinaryProcessImage.read(pid)
            let documents = try JSONDecoder().decode(Documents.self, from: Data(contentsOf: url))
            // The fixture publishes new snapshots while the packaged reader
            // runs. Preserve the rejected sample, not a later windows.json.
            let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            var failures = [String]()
            if live.launch != birth { failures.append("process birth") }
            if live.executable != executable { failures.append("process executable") }
            if documents.pid != pid { failures.append("published PID") }
            if documents.executable != executable.path { failures.append("published executable") }
            if bundle != "com.holdsnow.visualdocuments" { failures.append("fixture bundle") }
            if !documents.ready { failures.append("fixture not ready") }
            if documents.command != requestedCommand { failures.append("command") }
            if documents.expectedWindowCount != requestedCommand?.count { failures.append("requested count") }
            if documents.windows.count != documents.expectedWindowCount { failures.append("published count") }
            if !documents.windows.allSatisfy({ $0.dark == requestedCommand?.dark }) { failures.append("appearance") }
            guard failures.isEmpty else {
                let sample = documents.geometryReadback.map { window in
                    "id=\(window.number) geometry=\(window.geometryMatchesRequest) dark=\(window.dark)"
                }
                throw NSError(domain: "Nearpane.DesktopVisual", code: 6, userInfo: [NSLocalizedDescriptionKey:
                    "Rejected physical cohort (\(failures.joined(separator: ", "))). " +
                    "Published \(documents.windows.count)/\(documents.expectedWindowCount). Sample \(sample)."])
            }
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
            let publicIDs = Set(NSWindow.windowNumbers(options: .allApplications)?.map(\.uint32Value) ?? [])
            var actual: [PhysicalWindow] = []
            for document in documents.windows {
                let matches = rows.filter { ($0[kCGWindowNumber as String] as? UInt32) == document.number }
                guard matches.count == 1, let row = matches.first,
                      row[kCGWindowOwnerPID as String] as? Int32 == pid,
                      row[kCGWindowLayer as String] as? Int == 0,
                      row[kCGWindowIsOnscreen as String] as? Bool == true,
                      publicIDs.contains(document.number),
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds) else {
                    throw NSError(domain: "Nearpane.DesktopVisual", code: 6, userInfo: [NSLocalizedDescriptionKey:
                        "The final independent WindowServer read cannot confirm ordinary owned window \(document.number)."])
                }
                let observed = SurfaceRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
                guard observed == document.frame else {
                    throw NSError(domain: "Nearpane.DesktopVisual", code: 6, userInfo: [NSLocalizedDescriptionKey:
                        "Window \(document.number) moved or resized after document publication: manifest \(document.frame), current CG \(observed)."])
                }
                actual.append(.init(number: document.number, frame: observed))
            }
            let ids = Set(actual.map(\.number))
            guard ids.count == actual.count else { throw CocoaError(.fileReadCorruptFile) }
            let order = rows.compactMap { row -> UInt32? in
                guard let number = row[kCGWindowNumber as String] as? UInt32, ids.contains(number) else { return nil }
                return number
            }
            return CaptureState(windows: actual, frontToBack: order, pixelInputs: pixelInputs(documents))
        }

        func read(_ request: DesktopReadRequest) throws -> DesktopSnapshot {
            let began = Date(), up = ProcessInfo.processInfo.systemUptime
            let mainTop = Double(NSScreen.screens.first?.frame.maxY ?? CGFloat(screen.frame.height))
            let displayOrigin = (x: screen.frame.x, y: mainTop - screen.frame.y - screen.frame.height)
            let live = try OrdinaryProcessImage.read(pid)
            guard live.launch == birth, live.executable == executable,
                  NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.holdsnow.visualdocuments" else {
                throw CocoaError(.fileReadNoPermission)
            }
            let documents = try JSONDecoder().decode(Documents.self, from: Data(contentsOf: url))
            guard documents.pid == pid, documents.executable == executable.path,
                  documents.ready, documents.windows.count == documents.expectedWindowCount,
                  documents.windows.count >= maximumCount, documents.command == requestedCommand,
                  (documents.command.layout ?? "natural") == documentLayout else { throw CocoaError(.fileReadCorruptFile) }
            let active = Set(NSWindow.windowNumbers(options: .allApplications)?.map(\.uint32Value) ?? [])
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
            var observations: [WindowObservation] = []
            for (index, document) in documents.windows.prefix(maximumCount).enumerated() {
                let matches = rows.filter { ($0[kCGWindowNumber as String] as? UInt32) == document.number }
                guard matches.count == 1, let row = matches.first,
                      row[kCGWindowOwnerPID as String] as? Int32 == pid,
                      row[kCGWindowLayer as String] as? Int == 0,
                      row[kCGWindowIsOnscreen as String] as? Bool == true,
                      let dictionary = row[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: dictionary),
                      active.contains(document.number) else { throw CocoaError(.fileReadCorruptFile) }
                let observed = SurfaceRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
                guard observed == document.frame else { throw CocoaError(.fileReadCorruptFile) }
                observations.append(WindowObservation(id: "owned-document-\(document.number)", displayID: screen.id,
                    bounds: .init(x: observed.x - displayOrigin.x, y: observed.y - displayOrigin.y,
                                  width: observed.width, height: observed.height),
                    membership: .unknown, confidence: .unknown,
                    metadata: .init(number: document.number, pid: pid, launchMicroseconds: birth, element: nil,
                        globalFrame: observed, frontToBack: rows.firstIndex { ($0[kCGWindowNumber as String] as? UInt32) == document.number } ?? index, minimized: false, fullScreen: false,
                        isOnscreen: true, onActiveDesktop: true, hasCatalogGeometry: true, catalogLogicalFrame: observed,
                        overviewIsPresented: true, overviewOrdinaryRole: true)))
            }
            let display = DisplayObservation(id: screen.id,
                frame: .init(x: displayOrigin.x, y: displayOrigin.y,
                             width: screen.frame.width, height: screen.frame.height),
                rotationDegrees: Int(screen.rotationDegrees), backingScale: screen.backingScale,
                usable: .init(x: screen.visibleFrame.x - screen.frame.x,
                              y: screen.frame.height - (screen.visibleFrame.y - screen.frame.y) - screen.visibleFrame.height,
                              width: screen.visibleFrame.width, height: screen.visibleFrame.height))
            return DesktopSnapshot.observed(request, from: began, to: Date(),
                build: ProcessInfo.processInfo.operatingSystemVersionString, topology: screen.id,
                consistent: true, separateSpaces: NSScreen.screensHaveSeparateSpaces,
                displays: [display], scopes: [], windows: observations,
                // These are real ordinary windows in the separate document app.
                // This allowlist is deliberately not a complete system catalogue
                // and makes no native-Space or foreign-AX observation claim.
                evidence: .init(population: .workWindows, accessibility: .partial, spaces: .disabled,
                    rows: [], windowLimitReached: false, beganUptime: up,
                    endedUptime: ProcessInfo.processInfo.systemUptime, stageManagerEnabled: false, catalogComplete: false))
        }
    }

    public let controller: EdgeWindowController
    private let source: Source
    private let pointer = WorkspacePointerRegistry()
    private let previews: WindowContentPreview
    private let screen: ScreenGeometry
    private let host: HostSession
    private let modules: EmbeddedModules
    private let press: @MainActor (String, NSWindow) async throws -> Bool
    private var expectedDomain: String?
    private var expectedPanelFrame: NSRect?
    private var expectedCardSize: CGSize?
    private var expectedCompact = false
    private var expectedEdge: SurfaceEdge?
    private var sceneRequestUptime: TimeInterval = 0
    private var documentVisualChangeUptime: TimeInterval = 0
    private var documentCommandUnchanged = false
    private var acceptedDocumentCommand: Documents.Command?
    private var acceptedPixelStates = [UInt32: FrameRequirement]()
    private var frameRequirements = [UInt32: FrameRequirement]()
    private var acceptedCaptureState: CaptureState?
    private var renderReadiness: [String: Any] = [:]
    private var packagedReaderOrder: [String: Any] = [:]

    public init(host: HostSession, modules: EmbeddedModules, screen: ScreenGeometry,
                cohort: URL, support: URL, press: @escaping @MainActor (String, NSWindow) async throws -> Bool) throws {
        guard Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.alpha",
              CommandLine.arguments.contains("--native-settings-readback"),
              ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_DESKTOP_VISUAL"] != nil else {
            throw CocoaError(.fileReadNoPermission)
        }
        self.host = host; self.modules = modules; self.screen = screen
        self.press = press
        let source = try Source(url: cohort, screen: screen)
        self.source = source
        previews = WindowContentPreview(readOverview: { request in try await source.read(request) },
            stageGroupProfile: support, permitsGalleryWindow: { key in key.pid == source.pid && key.birth == source.birth })
        controller = EdgeWindowController(host: host, modules: modules)
        pointer.windowPreviews = previews
        controller.usePointer(pointer)
        // Visual inspection cannot issue a fixture or foreign window action.
        controller.window?.ignoresMouseEvents = true
    }

    @discardableResult public func seedNotes(includingTasks: Bool = false,
                                           body: String = "让工作留一点呼吸的空间。") -> Bool {
        guard NativeVerificationAccessibility.isEnabled else { return false }
        let now = Date()
        return modules.notebook.edit { contents in
            // This constructor is available only to the executable-bound
            // disposable desktop fixture, never a normal profile.
            contents.days.removeAll()
            contents.undatedBlocks.removeAll()
            contents.taskRecords.removeAll()
            contents.appendForSidebar(.init(body: body, createdAt: now, updatedAt: now), at: now)
            if includingTasks {
                contents.appendForSidebar(.init(body: "整理今天的观察", kind: .task, createdAt: now, updatedAt: now), at: now)
            }
        }
    }

    public func present(edge: SurfaceEdge, spaceCount: Int, domain: String, dark: Bool, documentLayout: String = "natural",
                        groupMemberCounts: [Int]? = nil, documentCount: Int? = nil,
                        commandUptime: TimeInterval) async throws {
        sceneRequestUptime = commandUptime
        acceptedCaptureState = nil
        renderReadiness = [:]
        packagedReaderOrder = [:]
        let windowCount = groupMemberCounts?.reduce(0, +) ?? spaceCount
        let expectedDocumentCount = groupMemberCounts.map { max(1, $0.reduce(0, +)) } ?? documentCount ?? max(3, spaceCount)
        if let counts = groupMemberCounts {
            guard counts.count == spaceCount, counts.allSatisfy({ $0 > 0 }) else { throw CocoaError(.coderInvalidValue) }
        }
        let command = Documents.Command(layout: documentLayout, edge: edge.rawValue,
            dark: dark, count: expectedDocumentCount, groupSizes: groupMemberCounts)
        documentCommandUnchanged = acceptedDocumentCommand == command
        // Record full-command transitions separately from per-window pixels.
        // A group-count change can retain an unchanged first document; only a
        // changed actual pixel input requires a newly received SCStream frame.
        if !documentCommandUnchanged { documentVisualChangeUptime = commandUptime }
        let documents = try await source.waitForDocuments(command)
        let inputs = source.pixelInputs(documents)
        frameRequirements = Dictionary(uniqueKeysWithValues: documents.windows.prefix(windowCount).map { window in
            let input = inputs[window.number]!
            let prior = acceptedPixelStates[window.number]
            let unchanged = prior?.input == input
            return (window.number, FrameRequirement(input: input,
                receivedFloor: unchanged ? prior!.receivedFloor : commandUptime,
                reusedUnchangedPixelState: unchanged))
        })
        source.maximumCount = windowCount
        source.documentLayout = documentLayout
        if let counts = groupMemberCounts {
            var offset = 0
            let numbers = counts.map { count -> [UInt32] in
                defer { offset += count }
                return documents.windows[offset..<(offset + count)].map(\.number)
            }
            guard Set(numbers.flatMap { $0 }).count == windowCount else { throw CocoaError(.fileReadCorruptFile) }
            previews.desktopVisualGroups = SidebarDesktopVisualGroups(memberNumbers: numbers)
        } else { previews.desktopVisualGroups = nil }
        var settings = DisplaySettings()
        settings.edge = edge
        await host.setDisplaySettings(settings, id: screen.id)
        await host.setWindowThumbnails(true)
        controller.place(on: screen, primary: screen.id, content: spaceCount > 0 ? .full : .toolsOnly)
        controller.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        controller.presentIfNeeded()
        guard (domain == BuiltinCatalog.desktop) == (spaceCount > 0) else { throw CocoaError(.coderInvalidValue) }
        try await selectWorkspace(domain, edge: edge, spaceCount: spaceCount)
        try await waitForCaptureReadiness()
        acceptedDocumentCommand = command
        acceptedPixelStates = frameRequirements
    }

    /// Route through the shipping buttons. Keep the panel mouse-transparent
    /// so no click can be forwarded to an underlying document window.
    private func selectWorkspace(_ domain: String, edge: SurfaceEdge, spaceCount: Int) async throws {
        let content: PanelContent = spaceCount > 0 ? .full : .toolsOnly
        let preferences = DualSurfacePolicy.enabled(host.registry.preferences, content: content)
            .filter { pref in host.registry.manifests.contains { $0.id == pref.id } }
        guard let panel = controller.window, panel.isVisible, preferences.contains(where: { $0.id == domain }) else {
            throw CocoaError(.coderInvalidValue)
        }
        let selection = controller.domainSelection
        expectedDomain = domain
        func activate(_ identifier: String) async throws {
            guard try await press(identifier, panel) else {
                throw NSError(domain: "Nearpane.DesktopVisual", code: 10, userInfo: [NSLocalizedDescriptionKey:
                    "Could not activate the native control \(identifier)."])
            }
        }
        if domain == BuiltinCatalog.lyrics {
            // Music has no control. Close the foreground tool and let the
            // live playback state decide whether the workspace is occupied.
            if let active = selection.activeModuleID {
                try await activate(active == BuiltinCatalog.screenshots ? "tray-collapse-workspace" : "nearpane-domain-" + active)
            }
        } else if selection.activeModuleID != domain {
            try await activate("nearpane-domain-" + domain)
        }
        guard selectedWorkspaceIsVisible else { throw CocoaError(.coderInvalidValue) }
        // Exposure follows EdgeSurfaceView. Never start the preview source
        // independently while another domain owns the visible workspace.
        if domain == BuiltinCatalog.desktop { previews.currentDesktop?.changed() }
        // Source publication, native layout and capture delivery are independent.
        // The final barrier below checks all three against this command before
        // admitting a screenshot; a same-count prior snapshot cannot pass it.
        let resolved = host.panelPresentationSettings(on: screen.id)
        // Predict from the requested fixture and its physical screen, without
        // taking the controller's requested frame or fitted viewport as truth.
        let fixture = SurfaceDisplay()
        fixture.content = content
        fixture.spaceCount = spaceCount
        fixture.spaceCountResolved = true
        fixture.displayAspectRatio = screen.frame.width / max(1, screen.frame.height)
        let composition = WorkbenchComposition(host: host, modules: modules, display: fixture,
            selection: DualSurfaceSelection(activeModuleID: domain == BuiltinCatalog.lyrics ? nil : domain))
        guard composition.activeID == expectedWorkspaceID,
              let expected = WorkbenchPlacement(screen: screen, settings: resolved, edge: edge,
                source: composition, obstacles: [], wasCompact: expectedEdge == edge && expectedCompact,
                floating: false) else {
            throw CocoaError(.coderInvalidValue)
        }
        expectedPanelFrame = expected.frame
        expectedEdge = edge
        expectedCompact = expected.autoCompact
        expectedCardSize = Self.expectedGroupCard(in: expected.layout,
            displayAspectRatio: screen.frame.width / max(1, screen.frame.height))
        // A delivered window image is not proof that the NSPanel refitted after
        // new Spaces arrived. Observe the real frame across native UI turns;
        // never place or resize it here to manufacture a passing screenshot.
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        var stableSamples = 0
        repeat {
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            controller.window?.displayIfNeeded()
            stableSamples = selectedWorkspaceIsVisible && panelFitsExpectedFrame && groupCardsFitExpectedSize ? stableSamples + 1 : 0
            if stableSamples >= 3 { break }
            try await Task.sleep(for: .milliseconds(50))
        } while ContinuousClock.now < deadline
        guard stableSamples >= 3 else {
            throw NSError(domain: "Nearpane.DesktopVisual", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "The native panel did not settle at its intrinsic content extent: \(layoutMetrics)."])
        }
    }

    private var expectedWorkspaceID: String? {
        guard expectedDomain == BuiltinCatalog.lyrics else { return expectedDomain }
        return modules.lyricsHeight > 0 ? BuiltinCatalog.lyrics : nil
    }

    private var selectedWorkspaceIsVisible: Bool {
        let selection = controller.domainSelection
        guard let expectedDomain, controller.window?.isVisible == true else { return false }
        if expectedDomain == BuiltinCatalog.lyrics {
            return selection.activeModuleID == nil &&
                WorkbenchComposition(host: host, modules: modules, display: nil, selection: selection).activeID == expectedWorkspaceID
        }
        return selection.activeModuleID == expectedDomain
    }

    /// Each tool temporarily replaces the desktop. The original documents,
    /// group geometry, scroll positions and frame requirements must survive.
    public func visitTool(_ domain: String, edge: SurfaceEdge, spaceCount: Int,
                          action: @MainActor (NSWindow) async throws -> [String: Any]) async throws -> [String: Any] {
        guard spaceCount > 0, expectedDomain == BuiltinCatalog.desktop,
              let panel = controller.window, let original = acceptedCaptureState else { throw CocoaError(.coderInvalidValue) }
        let before = try validateCaptureState()
        let frame = panel.frame, cards = previews.desktopVisualGroups?.frames
        let settings = host.panelPresentationSettings(on: screen.id)
        // With one domain visible the vertical reader gets all 192 pt.
        // Exercise the adaptive reader at the 160 pt horizontal setting.
        let narrowReader = domain == BuiltinCatalog.lyrics
        if narrowReader {
            var horizontal = settings
            horizontal.edge = .bottom
            horizontal.measures[.panelHeight] = .init(160)
            await host.setDisplaySettings(horizontal, id: screen.id)
            controller.place(on: screen, primary: screen.id, content: .full)
        }
        try await selectWorkspace(domain, edge: narrowReader ? .bottom : edge, spaceCount: spaceCount)
        var result = try await action(panel)
        guard selectedWorkspaceIsVisible, panelFitsExpectedFrame, try source.physicalCohort() == original else {
            throw CocoaError(.coderInvalidValue)
        }
        result["toolLayout"] = layoutMetrics
        if narrowReader {
            await host.setDisplaySettings(settings, id: screen.id)
            controller.place(on: screen, primary: screen.id, content: .full)
        }
        try await selectWorkspace(BuiltinCatalog.desktop, edge: edge, spaceCount: spaceCount)
        try await waitForCaptureReadiness()
        guard controller.window === panel, panel.frame == frame, acceptedCaptureState == original,
              previews.desktopVisualGroups?.frames == cards else {
            throw NSError(domain: "Nearpane.DesktopVisual", code: 11, userInfo: [NSLocalizedDescriptionKey:
                "Returning from \(domain) changed the desktop panel, cards or original document cohort."])
        }
        result["captureBoundary"] = ["passed": true, "before": before, "after": try validateCaptureState()]
        return result
    }

    private func captureObservation() throws -> (CaptureState, [String: Any]) {
        let physical = try source.physicalCohort()
        let expected = Array(physical.windows.prefix(source.maximumCount))
        let expectedIDs = Set(expected.map(\.number))
        var facts: [String: Any] = ["sceneRequestUptime": sceneRequestUptime,
            "documentVisualChangeUptime": documentVisualChangeUptime,
            "documentCommandUnchanged": documentCommandUnchanged,
            "windowOrderSource": "CGWindowListCopyWindowInfo optionOnScreenOnly; documented front-to-back order",
            "physicalFrontToBack": physical.frontToBack.filter { expectedIDs.contains($0) },
            "physicalWindows": expected.map { window in
                ["number": window.number,
                 "frame": ["x": window.frame.x, "y": window.frame.y,
                           "width": window.frame.width, "height": window.frame.height]] as [String: Any]
            },
            "documentWindowCount": physical.windows.count,
            "expectedWindowCount": source.maximumCount, "physicalOwnerPID": source.pid,
            "physicalOwnerBirth": source.birth, "physicalGeometryMatched": true,
            "panelVisible": controller.window?.isVisible == true,
            "panelFitPassed": panelFitsExpectedFrame, "groupCardSizePassed": groupCardsFitExpectedSize]
        var frames: [[String: Any]] = []
        func reject(_ message: String, details: [String: Any] = [:]) throws -> Never {
            facts.merge(details) { _, observed in observed }
            facts["passed"] = false
            facts["currentFrames"] = frames
            throw NSError(domain: "Nearpane.DesktopVisual", code: 6,
                userInfo: [NSLocalizedDescriptionKey: message, "captureReadiness": facts])
        }
        if source.maximumCount > 0 {
            facts["displayedWindowCount"] = previews.currentDesktop?.snapshot?.windows.count ?? 0
            facts["displayedSnapshotBeganUptime"] = previews.currentDesktop?.snapshot?.native?.beganUptime ?? 0
            guard let snapshot = previews.currentDesktop?.snapshot, let native = snapshot.native,
                  native.beganUptime >= sceneRequestUptime, snapshot.windows.count == source.maximumCount else {
                try reject("Current displayed snapshot is absent, belongs to an earlier command or has the wrong window count.")
            }
            let sampled = snapshot.windows.compactMap { window -> PhysicalWindow? in
                guard let metadata = window.metadata, metadata.pid == source.pid,
                      metadata.launchMicroseconds == source.birth else { return nil }
                return .init(number: metadata.number, frame: metadata.globalFrame)
            }
            guard sampled == expected else {
                try reject("Displayed snapshot does not match the independently read current owned window geometry.")
            }
            let sampledOrder = snapshot.windows.sorted {
                ($0.metadata?.frontToBack ?? .max) < ($1.metadata?.frontToBack ?? .max)
            }.compactMap { $0.metadata?.number }
            let actualOrder = physical.frontToBack.filter { expectedIDs.contains($0) }
            guard sampledOrder == actualOrder else {
                try reject("Displayed relative window order \(sampledOrder) differs from current WindowServer order \(actualOrder).")
            }
            facts["snapshotBeganUptime"] = native.beganUptime
            facts["snapshotRevision"] = snapshot.revision
            facts["snapshotFrontToBack"] = sampledOrder
            for window in snapshot.windows {
                guard let number = window.metadata?.number, let requirement = frameRequirements[number] else {
                    try reject("The displayed window has no attributed per-window pixel requirement.")
                }
                guard physical.pixelInputs[number] == requirement.input else {
                    try reject("The actual pixel inputs changed after the ready document command for window \(number).",
                        details: ["window": number, "expectedPixelState": requirement.input.json,
                            "physicalPixelState": physical.pixelInputs[number]?.json ?? [:]])
                }
                guard let target = DesktopWindowTarget.preview(window, in: snapshot) else {
                    try reject("The displayed window \(number) has no eligible production preview target.")
                }
                let requirementFacts: [String: Any] = ["window": number,
                    "requiredReceivedUptime": requirement.receivedFloor,
                    "reusedUnchangedPixelState": requirement.reusedUnchangedPixelState,
                    "expectedPixelState": requirement.input.json]
                guard var frame = previews.gallery.desktopVisualFrameReceipt(for: target) else {
                    var details = requirementFacts
                    let diagnostic = previews.gallery.desktopVisualFrameDiagnostic(for: target)
                    details["frameDiagnostic"] = diagnostic
                    try reject("Current frame provenance rejected owned window \(number): \(diagnostic["rejection"] ?? "unknown").",
                        details: details)
                }
                guard let received = frame["receivedUptime"] as? TimeInterval, received >= requirement.receivedFloor else {
                    var details = requirementFacts
                    details["actualCurrentFrame"] = frame
                    details["frameDiagnostic"] = previews.gallery.desktopVisualFrameDiagnostic(for: target)
                    try reject("The current real frame for window \(number) precedes its required pixel-state change: actual \(frame["receivedUptime"] ?? "missing"), required \(requirement.receivedFloor).",
                        details: details)
                }
                frame["pixelState"] = requirement.input.json
                frame["requiredReceivedUptime"] = requirement.receivedFloor
                frame["reusedUnchangedPixelState"] = requirement.reusedUnchangedPixelState
                frame["receivedAfterSceneRequest"] = received >= sceneRequestUptime
                frames.append(frame)
            }
        }
        guard selectedWorkspaceIsVisible, panelFitsExpectedFrame,
              groupCardsFitExpectedSize, frames.count == source.maximumCount else {
            try reject("Native panel/card geometry or the complete current-frame cohort is not ready.")
        }
        facts["passed"] = true
        facts["currentFrames"] = frames
        facts["scope"] = "Current real SCStream frames: changed window identity, dimensions, appearance or document text requires post-request pixels; unchanged pixel inputs retain their previously verified real-frame floor. Geometry/order and displayed snapshot are independently current; no previous-image fallback"
        return (physical, facts)
    }

    private func waitForCaptureReadiness() async throws {
        let started = ContinuousClock.now
        let deadline = started.advanced(by: .seconds(12))
        let beganUptime = ProcessInfo.processInfo.systemUptime
        var stable = 0
        var previous: CaptureState?
        var attempts = 0
        var cohortReadyUptime: TimeInterval?
        repeat {
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            controller.window?.displayIfNeeded()
            // Only a complete cohort sampled within the acquisition window may
            // continue into confirmation. Never start a new series after it.
            let confirming = ContinuousClock.now >= deadline
            if confirming && stable == 0 { break }
            attempts += 1
            do {
                let (state, facts) = try captureObservation()
                renderReadiness = facts
                if state == previous {
                    stable += 1
                } else {
                    stable = confirming ? 0 : 1
                    cohortReadyUptime = confirming ? nil : ProcessInfo.processInfo.systemUptime
                    previous = state
                }
            } catch {
                stable = 0; previous = nil; cohortReadyUptime = nil
                renderReadiness = (error as NSError).userInfo["captureReadiness"] as? [String: Any] ??
                    ["passed": false, "sceneRequestUptime": sceneRequestUptime,
                     "documentVisualChangeUptime": documentVisualChangeUptime,
                     "documentCommandUnchanged": documentCommandUnchanged]
                renderReadiness["error"] = error.localizedDescription
                // selectWorkspace already requested the current inventory. Once
                // its geometry and order match, let SCStream deliver frames
                // without forcing a new desktop revision every 150 ms.
                if !confirming, source.maximumCount > 0, renderReadiness["snapshotFrontToBack"] == nil {
                    previews.currentDesktop?.changed()
                }
            }
            renderReadiness["stableSamples"] = stable
            renderReadiness["sampleCount"] = attempts
            renderReadiness["confirmationPastDeadline"] = confirming
            renderReadiness["elapsedSeconds"] = ProcessInfo.processInfo.systemUptime - beganUptime
            if let cohortReadyUptime { renderReadiness["cohortReadySeconds"] = cohortReadyUptime - beganUptime }
            if stable >= 3, let previous {
                acceptedCaptureState = previous
                return
            }
            if stable == 0 && ContinuousClock.now >= deadline { break }
            try await Task.sleep(for: .milliseconds(150))
        } while stable > 0 || ContinuousClock.now < deadline
        renderReadiness["passed"] = false
        throw NSError(domain: "Nearpane.DesktopVisual", code: 7, userInfo: [NSLocalizedDescriptionKey:
            "Native screenshot readiness timed out: \(renderReadiness)."])
    }

    /// Synchronous checks bracket the actual WindowServer capture. A mutation
    /// between readiness and capture fails evidence instead of relabelling a
    /// previous frame or changing the window composition to make it look ready.
    public func validateCaptureState() throws -> [String: Any] {
        let (state, facts) = try captureObservation()
        guard let acceptedCaptureState, state == acceptedCaptureState else {
            throw NSError(domain: "Nearpane.DesktopVisual", code: 8, userInfo: [NSLocalizedDescriptionKey:
                "The physical document cohort changed across the native screenshot boundary."])
        }
        return facts
    }

    /// Exercise the same signed packaged overview reader used by the product.
    /// This does not substitute the DEBUG snapshot, enrol native membership or
    /// dispatch a window. Match the owned cohort by physical identity and global
    /// geometry; the fixture's display identifier is deliberately not required.
    public func verifyPackagedReaderOrder() async throws -> [String: Any] {
        packagedReaderOrder = ["passed": false, "entryPoint": "NativeDesktopProvider.packagedReader(overview: true)",
            "readAttempts": 0, "dispatchInvoked": false, "windowMutationInvoked": false,
            "displayUUIDEqualityRequired": false, "membershipQualification": false]
        var stage = "entry"
        do {
            guard source.documentLayout == "group-overlap", source.maximumCount == 2,
                  let read = NativeDesktopProvider.packagedReader(overview: true),
                  let digest = Bundle.main.object(forInfoDictionaryKey: "NearpaneDesktopReaderSHA256") as? String else {
                throw NSError(domain: "Nearpane.DesktopVisual", code: 9, userInfo: [NSLocalizedDescriptionKey:
                    "The signed packaged overview reader or the scoped overlapping cohort is unavailable."])
            }
            let before = try source.physicalCohort()
            let ids = Set(before.windows.map(\.number))
            guard ids.count == 2 else { throw CocoaError(.coderInvalidValue) }
            func windows(_ state: CaptureState) -> [[String: Any]] {
                state.windows.map { window in
                    ["number": window.number, "pid": source.pid, "birth": source.birth,
                     "frame": ["x": window.frame.x, "y": window.frame.y,
                               "width": window.frame.width, "height": window.frame.height]] as [String: Any]
                }
            }
            let request = DesktopReadRequest(session: UUID(), revision: 1, parentPID: getpid(),
                fixtureWindows: nil, anchors: [], experimentalSpaces: false)
            packagedReaderOrder["helperSHA256"] = digest
            packagedReaderOrder["request"] = ["parentPID": request.parentPID, "fixtureWindowsUsed": false,
                "anchorCount": 0, "experimentalSpaces": false, "sidebarAuditWindowsUsed": false] as [String: Any]
            packagedReaderOrder["beforeWindows"] = windows(before)
            packagedReaderOrder["beforeFrontToBack"] = before.frontToBack
            packagedReaderOrder["windowOrderSource"] = "CGWindowListCopyWindowInfo optionOnScreenOnly; documented front-to-back order"
            packagedReaderOrder["requestUptime"] = ProcessInfo.processInfo.systemUptime
            packagedReaderOrder["readAttempts"] = 1
            stage = "packaged-reader"
            let snapshot = try await read(request)
            let returned = ProcessInfo.processInfo.systemUptime
            packagedReaderOrder["returnedUptime"] = returned
            packagedReaderOrder["returnedWindowCount"] = snapshot.windows.count
            packagedReaderOrder["snapshotSource"] = snapshot.source
            packagedReaderOrder["snapshotStructurallyValid"] = snapshot.isStructurallyValid
            packagedReaderOrder["snapshotFresh"] = snapshot.nativeIsFresh(now: .now, uptime: returned)
            if let native = snapshot.native {
                packagedReaderOrder["native"] = ["beganUptime": native.beganUptime, "endedUptime": native.endedUptime,
                    "population": native.population.rawValue, "accessibility": native.accessibility.rawValue,
                    "spaces": native.spaces.rawValue, "catalogComplete": native.catalogComplete.map { $0 as Any } ?? NSNull(),
                    "windowLimitReached": native.windowLimitReached,
                    "catalogIssues": (native.catalogIssues ?? []).filter { !$0.contains("pid=") || $0.contains("pid=\(source.pid),") }] as [String: Any]
            }
            let owned = snapshot.windows.filter { window in
                window.metadata.map { $0.pid == source.pid && ids.contains($0.number) } == true
            }
            packagedReaderOrder["ownedWindows"] = owned.compactMap { window -> [String: Any]? in
                guard let metadata = window.metadata else { return nil }
                let frame = metadata.globalFrame
                return ["number": metadata.number, "pid": metadata.pid,
                    "birth": metadata.launchMicroseconds.map { $0 as Any } ?? NSNull(),
                    "frontToBack": metadata.frontToBack, "productionDisplayID": window.displayID,
                    "frame": ["x": frame.x, "y": frame.y, "width": frame.width, "height": frame.height],
                    "isOnscreen": metadata.isOnscreen.map { $0 as Any } ?? NSNull(),
                    "onActiveDesktop": metadata.onActiveDesktop.map { $0 as Any } ?? NSNull(),
                    "overviewIsPresented": metadata.overviewIsPresented.map { $0 as Any } ?? NSNull(),
                    "overviewOrdinaryRole": metadata.overviewOrdinaryRole.map { $0 as Any } ?? NSNull()]
            }
            stage = "owned-identities-and-geometry"
            guard snapshot.sessionID == request.session, snapshot.revision == request.revision,
                  snapshot.isStructurallyValid, snapshot.nativeIsFresh(now: .now, uptime: returned),
                  owned.count == ids.count, Set(owned.compactMap { $0.metadata?.number }) == ids,
                  owned.allSatisfy({ window in
                      guard let metadata = window.metadata,
                            let physical = before.windows.first(where: { $0.number == metadata.number }) else { return false }
                      return metadata.pid == source.pid && metadata.launchMicroseconds == source.birth
                          && metadata.globalFrame == physical.frame && metadata.frontToBack >= 0
                  }) else {
                throw NSError(domain: "Nearpane.DesktopVisual", code: 9, userInfo: [NSLocalizedDescriptionKey:
                    "The production overview did not return both current owned windows with their original PID/birth, IDs and actual global geometry."])
            }
            let order = owned.sorted { $0.metadata!.frontToBack < $1.metadata!.frontToBack }.map { $0.metadata!.number }
            stage = "post-reader-physical-cohort"
            let after = try source.physicalCohort()
            packagedReaderOrder["afterWindows"] = windows(after)
            packagedReaderOrder["afterFrontToBack"] = after.frontToBack
            packagedReaderOrder["productionFrontToBack"] = order
            stage = "native-relative-order"
            guard before == after, Set(owned.compactMap { $0.metadata?.frontToBack }).count == ids.count,
                  order == before.frontToBack else {
                throw NSError(domain: "Nearpane.DesktopVisual", code: 9, userInfo: [NSLocalizedDescriptionKey:
                    "The production overview order \(order) differs from the stable independent onscreen order \(before.frontToBack)."])
            }
            packagedReaderOrder["passed"] = true
            packagedReaderOrder["physicalCohortUnchanged"] = true
            packagedReaderOrder["scope"] = "One real packaged production overview read; owned PID/birth/window IDs, actual geometry and native relative order only; no dispatch or hidden-group qualification"
            return packagedReaderOrder
        } catch {
            packagedReaderOrder["stage"] = stage
            packagedReaderOrder["error"] = String(reflecting: error)
            throw error
        }
    }

    private var panelFitsExpectedFrame: Bool {
        guard let expected = expectedPanelFrame, let actual = controller.window?.frame else { return false }
        return abs(actual.minX - expected.minX) <= 1 && abs(actual.minY - expected.minY) <= 1
            && abs(actual.width - expected.width) <= 1 && abs(actual.height - expected.height) <= 1
    }

    // Dual boards keep a fixed workspace. The docking edge changes the
    // scroll axis, never the scale of a group. Calculate from the predicted
    // workspace, independently of the rendered cards and their native frames.
    static func expectedGroupCard(in layout: DualSurfaceLayout, displayAspectRatio: Double) -> CGSize? {
        guard let workspace = layout.workspaceViewport, workspace.width > 0 else { return nil }
        let inset = min(WorkbenchVisualPolicy.spaceCanvasInset, workspace.width / 2)
        guard displayAspectRatio.isFinite, displayAspectRatio > 0 else { return nil }
        return CGSize(width: workspace.width,
                      height: (workspace.width - 2 * inset) / displayAspectRatio + 2 * inset)
    }

    private var groupCardsFitExpectedSize: Bool {
        guard let fixture = previews.desktopVisualGroups else { return true }
        if expectedDomain != BuiltinCatalog.desktop { return fixture.frames.isEmpty }
        guard let expected = expectedCardSize else { return false }
        let frames = fixture.frames
        return frames.count == fixture.groups.count && frames.values.allSatisfy {
            abs($0.width - expected.width) <= 1 && abs($0.height - expected.height) <= 1
        }
    }

    public var layoutMetrics: [String: Any] {
        func values(_ rect: NSRect?) -> Any {
            guard let rect else { return NSNull() }
            return ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
        }
        let selected = WorkbenchComposition(host: host, modules: modules, display: nil, selection: controller.domainSelection)
        return ["expectedDomain": expectedWorkspaceID ?? "", "selectedDomain": selected.activeID ?? "",
                "manualDomain": controller.domainSelection.activeModuleID ?? "",
                "workspaceExposed": selectedWorkspaceIsVisible,
                "expectedPanelFrame": values(expectedPanelFrame), "actualPanelFrame": values(controller.window?.frame),
                "requestedPanelFrame": values(controller.requestedFrame), "panelFitPassed": panelFitsExpectedFrame,
                "groupCardSizePassed": groupCardsFitExpectedSize,
                "expectedCardSize": expectedCardSize.map { ["width": $0.width, "height": $0.height] } ?? [:],
                "nativeGroupCardFrames": previews.desktopVisualGroups?.frames.mapValues {
                    ["x": Double($0.minX), "y": Double($0.minY), "width": Double($0.width), "height": Double($0.height)]
                } ?? [:]]
    }

    private var renderedImageCount: Int {
        guard let snapshot = previews.currentDesktop?.snapshot else { return 0 }
        return snapshot.windows.compactMap { DesktopWindowTarget.preview($0, in: snapshot) }
            .filter { previews.gallery.image(for: $0, permitted: true) != nil }.count
    }

    public var metrics: [String: Any] {
        ["observedWindowCount": previews.currentDesktop?.snapshot?.windows.count ?? 0,
         "renderedImageCount": renderedImageCount,
         "captureRequests": previews.gallery.captureRequests,
         "liveStreams": previews.gallery.activeStreamCount,
         "deliveredFrames": previews.gallery.deliveredFrameCount,
         "documentLayout": source.documentLayout,
         "windowOrderSource": "CGWindowListCopyWindowInfo optionOnScreenOnly; documented front-to-back order",
         "documentHandshake": source.documentHandshake,
         "renderReadiness": renderReadiness,
         "productionReaderOrder": packagedReaderOrder,
         "windows": previews.currentDesktop?.snapshot?.windows.compactMap { window -> [String: Any]? in
             guard let metadata = window.metadata else { return nil }
             let frame = metadata.globalFrame
             return ["number": metadata.number, "pid": metadata.pid,
                     "launchMicroseconds": metadata.launchMicroseconds ?? 0, "frontToBack": metadata.frontToBack,
                     "frame": ["x": frame.x, "y": frame.y, "width": frame.width, "height": frame.height]]
         } ?? [],
         "grouping": previews.desktopVisualGroups == nil
            ? "Standalone previews; no native Space membership or multi-window group is asserted"
            : "Explicit DEBUG visual groups; actual window identities/pixels; production group canvas; no native membership or dispatch assertion",
         "visualGroups": previews.desktopVisualGroups?.groups.map {
             ["id": $0.id, "windowNumbers": $0.numbers, "selectedForPresentation": $0.selected] as [String: Any]
         } ?? [],
         "nativeMembership": "unknown", "nativeSpaces": "disabled", "nativeCatalogueComplete": false,
         "scope": "Actual attributed native document windows; unchanged gallery capture; no dispatch qualification"]
    }

    /// Public AppKit responder input to the existing Spaces scroller. No direct
    /// content offset, frame override, fixture action or WindowServer write.
    public func exerciseGroupScroll() async throws -> [String: Any] {
        guard let fixture = previews.desktopVisualGroups, fixture.groups.count >= 8,
              let first = fixture.groups.first, let probe = fixture.view(for: first.id),
              let panel = controller.window, let content = panel.contentView else {
            throw CocoaError(.coderInvalidValue)
        }
        var ancestor = probe.superview
        while let view = ancestor, !(view is NSScrollView) { ancestor = view.superview }
        guard let scroll = ancestor as? NSScrollView, scroll.window === panel else { throw CocoaError(.coderInvalidValue) }
        let clip = scroll.contentView
        let visible = clip.bounds
        let beforeOrigin = clip.bounds.origin, beforePanel = panel.frame, beforeCards = fixture.frames
        var hit: NSView?
        var point = NSPoint.zero
        // Search real points in this retained viewport, requiring the nearest
        // scroll ancestor to be the group strip, rather than a tool's reader.
        for y in [visible.minY + 12, visible.midY, visible.maxY - 12] {
            point = clip.convert(NSPoint(x: visible.midX, y: y), to: nil)
            let candidate = content.hitTest(content.convert(point, from: nil))
            var ancestor = candidate
            while let view = ancestor, !(view is NSScrollView) { ancestor = view.superview }
            if ancestor === scroll { hit = candidate; break }
        }
        guard let hit, hit.window === panel else { throw CocoaError(.coderInvalidValue) }
        let screenPoint = panel.convertPoint(toScreen: point)
        var dispatched: [[String: Any]] = []
        // The next scene retains three cards. On a portrait screen those
        // cards can still scroll beyond 640 pt. Exercise a genuinely lost origin.
        let retained = fixture.groups.prefix(3).compactMap { beforeCards[$0.id] }
        guard retained.count == 3 else { throw CocoaError(.coderInvalidValue) }
        let span = retained.reduce(CGRect.null) { $0.union($1) }.height
        let retainedLimit = max(0, span - visible.height)
        let wheelCount = max(4, Int(ceil((retainedLimit + 2) / 160)))
        for _ in 0..<wheelCount {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                wheelCount: 1, wheel1: -160, wheel2: 0, wheel3: 0) else { throw CocoaError(.coderInvalidValue) }
            event.location = CGPoint(x: screenPoint.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenPoint.y)
            guard let wheel = NSEvent(cgEvent: event), wheel.type == .scrollWheel,
                  wheel.scrollingDeltaY < 0 else { throw CocoaError(.coderInvalidValue) }
            dispatched.append(["deltaY": wheel.scrollingDeltaY,
                "responder": String(reflecting: Swift.type(of: hit)), "windowNumber": panel.windowNumber])
            hit.scrollWheel(with: wheel)
            try await Task.sleep(for: .milliseconds(180))
            content.layoutSubtreeIfNeeded()
        }
        let afterCards = fixture.frames
        let sameSizes = beforeCards.count == fixture.groups.count && afterCards.count == beforeCards.count &&
            beforeCards.allSatisfy { id, frame in
                afterCards[id].map { abs($0.width - frame.width) <= 1 && abs($0.height - frame.height) <= 1 } == true
            }
        let moved = abs(clip.bounds.origin.y - beforeOrigin.y) > 1
        guard moved, clip.bounds.origin.y > retainedLimit + 1,
              panel.frame == beforePanel, sameSizes, groupCardsFitExpectedSize else {
            throw NSError(domain: "Nearpane.DesktopVisual", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "Native Spaces wheel input did not preserve card geometry while moving its real viewport."])
        }
        return ["passed": true, "beforeOrigin": NSStringFromPoint(beforeOrigin),
            "afterOrigin": NSStringFromPoint(clip.bounds.origin), "windowFrame": NSStringFromRect(panel.frame),
            "threeCardScrollLimit": retainedLimit, "fixedCardSizes": sameSizes,
            "panelFrameUnchanged": panel.frame == beforePanel,
            "nativeWheelDispatches": dispatched, "systemHIDInjection": false, "directScrollOffsetWrite": false,
            "selectedState": "First visual group is selected explicitly by fixture, not by a native engine observation",
            "scope": "In-process public AppKit wheel dispatch at the hit-tested production group scroller"]
    }

    public func stop() {
        controller.hide()
        previews.setVisible(false, on: screen.id)
        previews.clear()
        previews.desktopVisualGroups = nil
        pointer.windowPreviews = nil
        controller.close()
    }
}
#endif
