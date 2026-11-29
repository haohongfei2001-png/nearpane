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
        let ready: Bool
        let expectedWindowCount: Int
        let command: Command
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
                    last = ["ready": documents.ready, "expectedWindowCount": documents.expectedWindowCount,
                        "publishedWindowCount": documents.windows.count, "command": commandReadback,
                        "ownerMatches": sameOwner, "windowNumbers": documents.windows.map(\.number)]
                    guard sameOwner else {
                        throw NSError(domain: "Nearpane.DesktopVisual", code: 4, userInfo: [NSLocalizedDescriptionKey:
                            "Document handshake rejected: published cohort owner differs from the original attributed process."])
                    }
                    if documents.command == command, documents.ready,
                       documents.expectedWindowCount == command.count,
                       documents.windows.count == command.count,
                       Set(documents.windows.map(\.number)).count == documents.windows.count,
                       documents.windows.allSatisfy({ $0.number > 0 && $0.frame.geometry.isValid }) {
                        documentHandshake = ["passed": true, "attempts": attempts, "requested": requested,
                            "observed": last, "fixedDelayUsed": false,
                            "scope": "Exact ready document command and owned process identity; CG geometry is separately re-read by the production capture source"]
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
                  documents.windows.count >= maximumCount,
                  (documents.command.layout ?? "natural") == documentLayout else { throw CocoaError(.fileReadCorruptFile) }
            let active = Set(NSWindow.windowNumbers(options: .allApplications)?.map(\.uint32Value) ?? [])
            let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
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
    private var expectedPanelFrame: NSRect?
    private var expectedCardSize: CGSize?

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
        previews = WindowContentPreview(readOverview: { request in try await source.read(request) },
            stageGroupProfile: support, permitsGalleryWindow: { key in key.pid == source.pid && key.birth == source.birth })
        controller = EdgeWindowController(host: host, modules: modules)
        pointer.windowPreviews = previews
        controller.usePointer(pointer)
        // Visual inspection cannot issue a fixture or foreign window action.
        controller.window?.ignoresMouseEvents = true
    }

    public func seedNotes() {
        if let record = modules.notebook.beginNote() {
            _ = modules.notebook.updateRecord(record, body: "让工作留一点呼吸的空间。")
        }
        _ = modules.notebook.createTask(body: "整理今天的观察")
    }

    public func present(edge: SurfaceEdge, spaceCount: Int, dark: Bool, documentLayout: String = "natural",
                        groupMemberCounts: [Int]? = nil, documentCount: Int? = nil) async throws {
        let windowCount = groupMemberCounts?.reduce(0, +) ?? spaceCount
        let expectedDocumentCount = groupMemberCounts.map { max(1, $0.reduce(0, +)) } ?? documentCount ?? max(3, spaceCount)
        if let counts = groupMemberCounts {
            guard counts.count == spaceCount, counts.allSatisfy({ $0 > 0 }) else { throw CocoaError(.coderInvalidValue) }
        }
        let documents = try await source.waitForDocuments(.init(layout: documentLayout, edge: edge.rawValue,
            dark: dark, count: expectedDocumentCount, groupSizes: groupMemberCounts))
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
        host.setDisplaySettings(settings, id: screen.id)
        host.setWindowThumbnails(true)
        previews.setVisible(spaceCount > 0, on: screen.id)
        previews.currentDesktop?.changed()
        controller.place(on: screen, primary: screen.id, content: spaceCount > 0 ? .full : .toolsOnly)
        controller.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        controller.presentIfNeeded()
        // Every owned document in this small visual cohort must have actual
        // pixels before recording an overflow scene, including off-screen cards.
        let requiredPictures = windowCount
        for _ in 0..<60 {
            if spaceCount == 0 || (previews.currentDesktop?.snapshot?.windows.count == windowCount && renderedImageCount >= requiredPictures) { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        guard controller.window?.isVisible == true,
              spaceCount == 0 || (previews.currentDesktop?.snapshot?.windows.count == windowCount && renderedImageCount >= requiredPictures) else {
            throw NSError(domain: "Nearpane.DesktopVisual", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "The production gallery did not deliver real document pixels: \(metrics)."])
        }
        try await Task.sleep(for: .milliseconds(500))
        let enabled = Set(host.registry.preferences.filter(\.enabled).map(\.id))
        let resolved = host.panelPresentationSettings(on: screen.id)
        let notesWidth = edge.isHorizontal ? 240 : (resolved.panel(on: screen, fallbackEdge: edge)?.width ?? 240)
        guard let expected = PanelSizeLayout(settings: resolved, screen: screen, edge: edge,
            content: spaceCount > 0 ? .full : .toolsOnly,
            voice: enabled.contains(BuiltinCatalog.voice), tray: enabled.contains(BuiltinCatalog.screenshots), floating: false,
            toolOrder: host.registry.preferences.filter(\.enabled).map(\.id), voiceCompact: modules.voiceCompact,
            trayRows: modules.trayRowCount, lyricsHeight: modules.lyricsHeight,
            notesHeight: modules.notebook.sidebarHeight(width: notesWidth),
            notesMinimumHeight: modules.notebook.sidebarMinimumHeight, voiceMinimumHeight: modules.voiceMinimumHeight, pinnedCount: host.registry.pinnedModules.count,
            expanded: host.registry.expandedID != nil, spaceCount: spaceCount,
            displayAspectRatio: screen.frame.width / max(1, screen.frame.height)) else {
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

    public var layoutMetrics: [String: Any] {
        func values(_ rect: NSRect?) -> Any {
            guard let rect else { return NSNull() }
            return ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
        }
        return ["expectedPanelFrame": values(expectedPanelFrame), "actualPanelFrame": values(controller.window?.frame),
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
         "documentHandshake": source.documentHandshake,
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
