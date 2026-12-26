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

        var pressureReader: [String: Any] = [:]
        func observedPressureRead(_ snapshot: DesktopSnapshot) {
            let current = snapshot.scopes.filter { $0.displayID == screen.id }.flatMap(\.records).filter(\.isCurrent)
            pressureReader = ["reply": true, "revision": snapshot.revision, "screenPresent": snapshot.displays.contains { $0.id == screen.id },
                "currentRecords": current.count, "currentOrdinaryUUIDs": current.compactMap(\.ordinaryUUID).map(\.uuidString),
                "windowCount": snapshot.windows.count, "originalOwnerWindowCount": snapshot.windows.filter { $0.metadata?.pid == pid }.count]
            if let native = snapshot.native {
                pressureReader["population"] = native.population.rawValue
                pressureReader["accessibility"] = native.accessibility.rawValue
                pressureReader["spaces"] = native.spaces.rawValue
                pressureReader["beganUptime"] = native.beganUptime
                pressureReader["endedUptime"] = native.endedUptime
                pressureReader["windowLimitReached"] = native.windowLimitReached
                pressureReader["catalogComplete"] = native.catalogComplete.map { $0 as Any } ?? NSNull()
                pressureReader["catalogIssueCount"] = native.catalogIssues?.count ?? 0
                pressureReader["stageManagerEnabled"] = native.stageManagerEnabled.map { $0 as Any } ?? NSNull()
            }
        }
        func failedPressureRead(_ error: Error) {
            pressureReader = ["reply": false, "domain": (error as NSError).domain, "code": (error as NSError).code]
        }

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
            guard live.launch == birth, live.executable == executable,
                  documents.pid == pid, documents.executable == executable.path,
                  NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.holdsnow.visualdocuments",
                  documents.ready, documents.command == requestedCommand,
                  documents.expectedWindowCount == requestedCommand?.count,
                  documents.windows.count == documents.expectedWindowCount,
                  documents.windows.allSatisfy({ $0.dark == requestedCommand?.dark }) else {
                throw NSError(domain: "Nearpane.DesktopVisual", code: 6, userInfo: [NSLocalizedDescriptionKey:
                    "The final physical cohort no longer matches its ready command, attributed owner or window appearance."])
            }
            guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]],
                  let publicWindows = NSWindow.windowNumbers(options: .allApplications) else { throw CocoaError(.fileReadUnknown) }
            if documents.windows.isEmpty, rows.contains(where: {
                $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
            }) { throw CocoaError(.fileReadCorruptFile) }
            let publicIDs = Set(publicWindows.map(\.uint32Value))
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

    private var pressureFeedReadback: [String: Any] = [:]
    public private(set) var pressureWindowReadback: [String: Any] = [:]
    public private(set) var pressureLayout: SurfaceLayout?
    public let controller: EdgeWindowController
    private let source: Source
    private let pointer = WorkspacePointerRegistry()
    private let previews: WindowContentPreview
    private let screen: ScreenGeometry
    private let host: HostSession
    private let modules: EmbeddedModules
    private var expectedPanelFrame: NSRect?
    private var expectedCardSize: CGSize?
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
                cohort: URL, support: URL) throws {
        guard Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.alpha",
              CommandLine.arguments.contains("--native-settings-readback"),
              ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_DESKTOP_VISUAL"] != nil else {
            throw CocoaError(.fileReadNoPermission)
        }
        self.host = host; self.modules = modules; self.screen = screen
        let source = try Source(url: cohort, screen: screen)
        self.source = source
        let read: NativeDesktopProvider.Read
        if ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] == ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_DESKTOP_VISUAL"] {
            guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
                  let packaged = NativeDesktopProvider.packagedReader(overview: true) else { throw CocoaError(.featureUnsupported) }
            read = { request in
                do {
                    let snapshot = try await packaged(request)
                    await source.observedPressureRead(snapshot)
                    return snapshot
                } catch {
                    await source.failedPressureRead(error)
                    throw error
                }
            }
        } else { read = { request in try await source.read(request) } }
        previews = WindowContentPreview(readOverview: read,
            stageGroupProfile: support, permitsGalleryWindow: { key in key.pid == source.pid && key.birth == source.birth })
        controller = EdgeWindowController(host: host, modules: modules)
        pointer.windowPreviews = previews
        controller.usePointer(pointer)
        // Visual inspection cannot issue a fixture or foreign window action.
        controller.window?.ignoresMouseEvents = true
        if ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] != nil {
            controller.observeRenderedLayout { [weak self] layout in self?.pressureLayout = layout }
        }
    }

    /// The independent document app changes its own windows. Each group below
    /// comes from the ordinary product observation and persisted group directory.
    public func presentPressure(edge: SurfaceEdge, count: Int) async throws -> [UInt32: UUID] {
        let command = Documents.Command(layout: "natural", edge: edge.rawValue, dark: false, count: count, groupSizes: nil)
        try JSONEncoder().encode(command).write(to: source.url.deletingLastPathComponent().appendingPathComponent("command.json"), options: .atomic)
        _ = try await source.waitForDocuments(command)
        guard previews.desktopVisualGroups == nil, let feed = previews.currentDesktop else { throw CocoaError(.coderInvalidValue) }
        var settings = DisplaySettings()
        settings.edge = edge
        settings.measures[.panelWidth] = .init(360, .points)
        await host.setDisplaySettings(settings, id: screen.id)
        await host.setWindowThumbnails(true)
        modules.domainSelection.selectManually(BuiltinCatalog.desktop,
            favoriteIDs: Set(DualSurfacePolicy.favorites(host.registry.preferences).map(\.id)))
        modules.domainSelection.collapseOverflow()
        previews.setVisible(true, on: screen.id)
        controller.place(on: screen, primary: screen.id, content: .full)
        controller.presentIfNeeded()
        let start = ProcessInfo.processInfo.systemUptime, deadline = ContinuousClock.now.advanced(by: .seconds(12))
        var last = "no newly published ordinary desktop"
        // The panel consumes the observer's publication. A competing management
        // read can advance its revision before that observer publishes the UI.
        feed.changed()
        repeat {
            let next = feed.snapshot
            pressureFeedReadback = ["observer": feed.verificationObserverState,
                "panelVisible": controller.window?.isVisible == true, "displaySnapshotPresent": next != nil,
                "displayRevision": next.map { $0.revision as Any } ?? NSNull(),
                "displayFresh": next?.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime) ?? false,
                "minimumBeganUptime": start,
                "panelGroupCount": controller.renderedGroupCount.map { $0 as Any } ?? NSNull(),
                "renderedLayout": pressureLayout != nil, "heldGroups": feed.stageEngine.heldGroups.count,
                "departure": feed.departingPictures != nil, "requestedCount": count]
            if let snapshot = next, let native = snapshot.native,
               native.beganUptime >= start, snapshot.nativeIsFresh(now: .now, uptime: ProcessInfo.processInfo.systemUptime),
               native.accessibility == .available, native.spaces == .observed, native.catalogComplete == true,
               native.catalogIssues?.isEmpty != false, !native.windowLimitReached,
               native.stageManagerEnabled == false, let display = snapshot.displays.first(where: { $0.id == screen.id }),
               snapshot.scopes.filter({ $0.displayID == screen.id }).flatMap(\.records).filter({ $0.isCurrent && $0.ordinaryUUID != nil }).count == 1 {
                let exact = try source.physicalCohort()
                let groups = feed.visibleGroups(in: snapshot, on: display)
                let own = groups.filter { $0.key.pid == source.pid && $0.key.birth == source.birth }
                let numbers = Set(exact.windows.map(\.number))
                pressureFeedReadback["groupMembers"] = groups.count
                pressureFeedReadback["originalOwnerGroupMembers"] = own.count
                pressureFeedReadback["originalWindowCount"] = numbers.count
                last = "observed \(groups.count) group members, owned \(own.count), rendered \(controller.renderedGroupCount.map(String.init) ?? "unknown"), requested \(count)"
                if controller.renderedGroupCount == count, pressureLayout?.isHorizontal == edge.isHorizontal,
                   own.count == count, groups.count == own.count, Set(own.keys.map(\.number)) == numbers,
                   Set(own.values.map(\.id)).count == count, own.values.allSatisfy({ $0.members.count == 1 }),
                   feed.stageEngine.heldGroups.isEmpty, feed.departingPictures == nil,
                   Set(snapshot.activeSpaceWindows(on: screen.id, now: .now, uptime: ProcessInfo.processInfo.systemUptime).compactMap { $0.metadata?.number }) == numbers {
                    pressureWindowReadback = ["pid": source.pid, "birth": source.birth,
                        "snapshotRevision": snapshot.revision, "sampledUptime": native.endedUptime,
                        "screenWidth": screen.frame.width, "screenHeight": screen.frame.height,
                        "windowServerFrontToBack": exact.frontToBack, "windows": exact.windows.map { window in
                            ["number": window.number, "frame": ["x": window.frame.x, "y": window.frame.y,
                                "width": window.frame.width, "height": window.frame.height]] as [String: Any]
                        }]
                    return Dictionary(uniqueKeysWithValues: own.map { ($0.key.number, $0.value.id) })
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        throw NSError(domain: "Nearpane.SidebarPressure", code: 1, userInfo: [NSLocalizedDescriptionKey: last])
    }

    public var pressureReaderEvidence: [String: Any] { ["packagedReader": source.pressureReader, "sidebarFeed": pressureFeedReadback] }
    public var pressureScrollObservation: [String: Any] {
        guard let feed = previews.currentDesktop else { return ["feed": false] }
        let now = ProcessInfo.processInfo.systemUptime, current = feed.snapshot
        return ["observer": feed.verificationObserverState, "uptime": now,
            "panelVisible": controller.window?.isVisible == true,
            "renderedGroups": controller.renderedGroupCount.map { $0 as Any } ?? NSNull(),
            "revision": current.map { $0.revision as Any } ?? NSNull(),
            "sourceCount": current?.windows.count ?? 0,
            "fresh": current?.nativeIsFresh(now: .now, uptime: now) ?? false]
    }
    public var pressureFixturePID: Int32 { source.pid }
    public var pressureNotesIdle: Bool { !modules.notebook.isUsingBoard && !modules.notebook.hasUnsavedChanges }

    @discardableResult public func seedNotes(includingTasks: Bool = false) -> Bool {
        guard NativeVerificationAccessibility.isEnabled else { return false }
        let now = Date()
        return modules.notebook.edit { contents in
            // This constructor is available only to the executable-bound
            // disposable desktop fixture, never a normal profile.
            contents.days.removeAll()
            contents.undatedBlocks.removeAll()
            contents.taskRecords.removeAll()
            contents.appendForSidebar(.init(body: "让工作留一点呼吸的空间。", createdAt: now, updatedAt: now), at: now)
            if includingTasks {
                contents.appendForSidebar(.init(body: "整理今天的观察", kind: .task, createdAt: now, updatedAt: now), at: now)
            }
        }
    }

    public func present(edge: SurfaceEdge, spaceCount: Int, dark: Bool, documentLayout: String = "natural",
                        groupMemberCounts: [Int]? = nil, documentCount: Int? = nil,
                        commandUptime: TimeInterval, horizontalHeight: Double? = nil,
                        activeModuleID: String? = nil, documentGroupMemberCounts: [Int]? = nil) async throws {
        sceneRequestUptime = commandUptime
        acceptedCaptureState = nil
        renderReadiness = [:]
        packagedReaderOrder = [:]
        let windowCount = groupMemberCounts?.reduce(0, +) ?? spaceCount
        // Selecting another domain can leave the same real document cohort in
        // place. Its physical grouping is independent of the visible cards.
        let documentGroups = groupMemberCounts ?? documentGroupMemberCounts
        let expectedDocumentCount = documentGroups.map { max(1, $0.reduce(0, +)) } ?? documentCount ?? max(3, spaceCount)
        if let counts = groupMemberCounts {
            guard counts.count == spaceCount, counts.allSatisfy({ $0 > 0 }) else { throw CocoaError(.coderInvalidValue) }
        }
        if let counts = documentGroupMemberCounts {
            // The zero-group tool scenes retain their original one-window
            // document cohort and its explicit empty grouping command.
            guard counts.allSatisfy({ $0 > 0 }) else { throw CocoaError(.coderInvalidValue) }
        }
        let command = Documents.Command(layout: documentLayout, edge: edge.rawValue,
            dark: dark, count: expectedDocumentCount, groupSizes: documentGroups)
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
        if let horizontalHeight {
            guard edge.isHorizontal, (160...280).contains(horizontalHeight) else { throw CocoaError(.coderInvalidValue) }
            settings.measures[.panelHeight] = .init(horizontalHeight, .points)
        }
        await host.setDisplaySettings(settings, id: screen.id)
        await host.setWindowThumbnails(true)
        let active = activeModuleID ?? (spaceCount > 0 ? BuiltinCatalog.desktop : BuiltinCatalog.lyrics)
        let preferences = DualSurfacePolicy.enabled(host.registry.preferences, content: .full)
            .filter { preference in host.registry.manifests.contains { $0.id == preference.id } }
        let favorites = DualSurfacePolicy.favorites(preferences)
        guard preferences.contains(where: { $0.id == active }), spaceCount == 0 || active == BuiltinCatalog.desktop else {
            throw CocoaError(.coderInvalidValue)
        }
        modules.domainSelection.selectManually(active, favoriteIDs: Set(favorites.map(\.id)))
        modules.domainSelection.collapseOverflow()
        previews.setVisible(spaceCount > 0, on: screen.id)
        previews.currentDesktop?.changed()
        controller.place(on: screen, primary: screen.id, content: .full)
        controller.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        controller.presentIfNeeded()
        // Source publication, native layout and capture delivery are independent.
        // The final barrier below checks all three against this command before
        // admitting a screenshot; a same-count prior snapshot cannot pass it.
        let resolved = host.panelPresentationSettings(on: screen.id)
        #if canImport(NearpaneTray)
        let captureActive = modules.tray.captureSessionActive
        #else
        let captureActive = false
        #endif
        guard let expected = PanelSizeLayout(settings: resolved, screen: screen, edge: edge,
            content: .full,
            voice: active == BuiltinCatalog.voice, tray: active == BuiltinCatalog.screenshots, floating: false,
            toolOrder: preferences.map(\.id), voiceCompact: modules.voiceCompact,
            trayRows: modules.trayRowCount, trayFeedbackHeight: modules.trayFeedbackHeight,
            lyricsHeight: modules.lyricsHeight,
            voiceMinimumHeight: modules.voiceMinimumHeight,
            spaceCount: spaceCount,
            displayAspectRatio: screen.frame.width / max(1, screen.frame.height), activeModuleID: active,
            trayImageCount: active == BuiltinCatalog.screenshots ? modules.trayImageCount : 0,
            favoriteButtonCount: favorites.count, enabledButtonCount: preferences.count,
            showsActiveOverflowButton: DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: active) != nil,
            buttonBoardExpanded: false, captureSessionActive: captureActive,
            usesDualSurface: true) else {
            throw CocoaError(.coderInvalidValue)
        }
        expectedPanelFrame = NSRect(x: expected.frame.x, y: expected.frame.y,
                                   width: expected.frame.width, height: expected.frame.height)
        let card = WorkbenchVisualPolicy.spaceCardSize(
            thickness: edge.isHorizontal ? expected.frame.height : expected.frame.width,
            displayAspectRatio: screen.frame.width / max(1, screen.frame.height), horizontal: edge.isHorizontal)
        expectedCardSize = CGSize(width: card.width, height: card.height)
        // A delivered window image is not proof that the NSPanel refitted after
        // new Spaces arrived. Observe the real frame across native UI turns;
        // never place or resize it here to manufacture a passing screenshot.
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        var stableSamples = 0
        repeat {
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            controller.window?.displayIfNeeded()
            stableSamples = panelFitsExpectedFrame && groupCardsFitExpectedSize ? stableSamples + 1 : 0
            if stableSamples >= 3 { break }
            try await Task.sleep(for: .milliseconds(50))
        } while ContinuousClock.now < deadline
        guard stableSamples >= 3 else {
            throw NSError(domain: "Nearpane.DesktopVisual", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "The native panel did not settle at its intrinsic content extent: \(layoutMetrics)."])
        }
        try await waitForCaptureReadiness()
        acceptedDocumentCommand = command
        acceptedPixelStates = frameRequirements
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
        guard controller.window?.isVisible == true, panelFitsExpectedFrame,
              groupCardsFitExpectedSize, frames.count == source.maximumCount else {
            try reject("Native panel/card geometry or the complete current-frame cohort is not ready.")
        }
        facts["passed"] = true
        facts["currentFrames"] = frames
        facts["scope"] = "Current real SCStream frames: changed window identity, dimensions, appearance or document text requires post-request pixels; unchanged pixel inputs retain their previously verified real-frame floor. Geometry/order and displayed snapshot are independently current; no previous-image fallback"
        return (physical, facts)
    }

    private func waitForCaptureReadiness() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        let began = ProcessInfo.processInfo.systemUptime
        var observations: [[String: Any]] = []
        func recordObservation(_ iterationBegan: TimeInterval) {
            let now = ProcessInfo.processInfo.systemUptime
            let diagnostic = renderReadiness["frameDiagnostic"] as? [String: Any]
            observations.append(["uptime": now, "elapsedSeconds": now - began,
                "iterationSeconds": now - iterationBegan,
                "passed": renderReadiness["passed"] as? Bool ?? false,
                "window": renderReadiness["window"] ?? NSNull(),
                "reason": diagnostic?["rejection"] ?? renderReadiness["error"] ?? "ready",
                "activeStreams": previews.gallery.activeStreamCount,
                "stream": diagnostic?["stream"] ?? NSNull(),
                "captureGate": StagePreviewCaptureGate.shared.desktopVisualState])
            if observations.count > 64 { observations.removeFirst() }
            renderReadiness["waitStartedUptime"] = began
            renderReadiness["waitElapsedSeconds"] = now - began
            renderReadiness["waitDeadlineSeconds"] = 12
            renderReadiness["waitSamples"] = observations
        }
        var stable = 0
        var previous: CaptureState?
        repeat {
            let iterationBegan = ProcessInfo.processInfo.systemUptime
            // A partial set can never satisfy the capture condition. Repeated
            // synchronous proof of the first seven cards can itself occupy the
            // actor needed by the last publisher. Wait on local receipts only.
            if stable == 0, !frameRequirements.isEmpty {
                let missing = frameRequirements.keys.filter { number in
                    !previews.gallery.hasPublishedDesktopFrame(for:
                        DesktopWindowKey(pid: source.pid, birth: source.birth, number: number))
                }
                if !missing.isEmpty {
                    renderReadiness = ["passed": false, "pendingOriginals": missing.sorted(),
                        "activeStreamCount": previews.gallery.activeStreamCount,
                        "error": "Waiting for original stream publication"]
                    try await Task.sleep(for: .milliseconds(50))
                    continue
                }
            }
            previews.currentDesktop?.changed()
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            controller.window?.displayIfNeeded()
            do {
                let (state, facts) = try captureObservation()
                stable = state == previous ? stable + 1 : 1
                previous = state
                renderReadiness = facts
                renderReadiness["stableSamples"] = stable
                recordObservation(iterationBegan)
                if stable >= 3, ContinuousClock.now < deadline {
                    acceptedCaptureState = state
                    return
                }
            } catch {
                stable = 0; previous = nil
                renderReadiness = (error as NSError).userInfo["captureReadiness"] as? [String: Any] ??
                    ["passed": false, "sceneRequestUptime": sceneRequestUptime,
                    "documentVisualChangeUptime": documentVisualChangeUptime,
                    "documentCommandUnchanged": documentCommandUnchanged]
                renderReadiness["error"] = error.localizedDescription
                renderReadiness["stableSamples"] = 0
                recordObservation(iterationBegan)
            }
            try await Task.sleep(for: .milliseconds(150))
        } while ContinuousClock.now < deadline
        renderReadiness["waitEndedUptime"] = ProcessInfo.processInfo.systemUptime
        if let pending = renderReadiness["pendingOriginals"] {
            // Diagnostic only. Even a complete late observation cannot pass.
            do {
                _ = try captureObservation()
                renderReadiness["lateObservation"] = "afterDeadline"
            } catch {
                var failure = (error as NSError).userInfo["captureReadiness"] as? [String: Any] ?? [:]
                failure["error"] = error.localizedDescription
                failure["passed"] = false
                failure["pendingOriginals"] = pending
                failure["waitEndedUptime"] = renderReadiness["waitEndedUptime"]
                renderReadiness = failure
            }
        }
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

    private var groupCardsFitExpectedSize: Bool {
        guard let fixture = previews.desktopVisualGroups else { return true }
        guard let expected = expectedCardSize else { return false }
        let frames = fixture.frames
        return frames.count == fixture.groups.count && frames.values.allSatisfy {
            abs($0.width - expected.width) <= 1 && abs($0.height - expected.height) <= 1
        }
    }

    private var nativeGroupScrollMetrics: [String: Any] {
        guard let fixture = previews.desktopVisualGroups, let first = fixture.groups.first,
              let probe = fixture.view(for: first.id), let panel = controller.window else { return [:] }
        var ancestor = probe.superview
        while let view = ancestor, !(view is NSScrollView) { ancestor = view.superview }
        guard let scroll = ancestor as? NSScrollView, scroll.window === panel,
              let document = scroll.documentView else { return [:] }
        let clip = scroll.contentView, bounds = clip.bounds, extent = clip.documentRect
        func rect(_ value: NSRect) -> [String: Double] {
            ["x": Double(value.minX), "y": Double(value.minY), "width": Double(value.width), "height": Double(value.height)]
        }
        let maximum = NSPoint(x: max(extent.minX, extent.maxX - bounds.width),
                              y: max(extent.minY, extent.maxY - bounds.height))
        var cards = [String: [String: Double]](), visibility = [[String: Any]]()
        for group in fixture.groups {
            guard let view = fixture.view(for: group.id), view.window === panel else { continue }
            cards[group.id] = rect(view.convert(view.bounds, to: document))
            let frame = view.convert(view.bounds, to: clip), visible = frame.intersection(bounds)
            let fraction = visible.isEmpty || visible.isNull ? 0 : min(1, max(0,
                visible.width * visible.height / max(1, frame.width * frame.height)))
            visibility.append(["id": group.id, "selectedForPresentation": group.selected,
                "visibleFraction": Double(fraction), "frameInViewportCoordinates": rect(frame)])
        }
        return ["viewportBounds": rect(bounds), "viewportFrameInWindow": rect(clip.convert(bounds, to: nil)),
            "documentBounds": rect(document.bounds), "documentRect": rect(extent),
            "documentIsFlipped": document.isFlipped,
            "origin": ["x": Double(bounds.minX), "y": Double(bounds.minY)],
            "originRange": ["minX": Double(extent.minX), "minY": Double(extent.minY),
                            "maxX": Double(maximum.x), "maxY": Double(maximum.y)],
            "originInBounds": bounds.minX >= extent.minX && bounds.minY >= extent.minY &&
                bounds.minX <= maximum.x && bounds.minY <= maximum.y,
            "cardFramesInDocument": cards, "groupVisibility": visibility,
            "selectedGroups": fixture.groups.filter(\.selected).map(\.id), "directScrollOffsetWrite": false]
    }

    public var layoutMetrics: [String: Any] {
        func values(_ rect: NSRect?) -> Any {
            guard let rect else { return NSNull() }
            return ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
        }
        return ["expectedPanelFrame": values(expectedPanelFrame), "actualPanelFrame": values(controller.window?.frame),
                "requestedPanelFrame": values(controller.requestedFrame), "panelFitPassed": panelFitsExpectedFrame,
                "groupCardSizePassed": groupCardsFitExpectedSize,
                "expectedCardSize": expectedCardSize.map { ["width": $0.width, "height": $0.height] } ?? [:],
                "nativeGroupScroll": nativeGroupScrollMetrics,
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
        let beforeScroll = nativeGroupScrollMetrics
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
        for _ in 0..<4 {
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
        guard moved, panel.frame == beforePanel, sameSizes, groupCardsFitExpectedSize else {
            throw NSError(domain: "Nearpane.DesktopVisual", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "Native Spaces wheel input did not preserve card geometry while moving its real viewport."])
        }
        return ["passed": true, "beforeOrigin": NSStringFromPoint(beforeOrigin),
            "afterOrigin": NSStringFromPoint(clip.bounds.origin), "windowFrame": NSStringFromRect(panel.frame),
            "fixedCardSizes": sameSizes, "panelFrameUnchanged": panel.frame == beforePanel,
            "nativeBefore": beforeScroll, "nativeAfter": nativeGroupScrollMetrics,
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
