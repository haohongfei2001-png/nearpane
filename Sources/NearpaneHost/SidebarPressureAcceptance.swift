#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import Foundation
import NearpaneCore
import NearpaneUI
import SaytileKit

/// Reads the production sidebar in a UUID-bound CI profile. Only the separate
/// document fixture creates/closes windows. Nothing is moved between Spaces.
@MainActor enum SidebarPressureAcceptance {
    private struct Rejected: LocalizedError {
        var errorDescription: String? { detail }
        let detail: String
        init(_ detail: String) { self.detail = detail }
    }

    private final class HostedWheelSession {
        let original: CGPoint
        let source: CGEventSource
        private weak var observedPanel: EdgePanel?
        private var localMonitor: Any?
        private var localWindows = [Int64: [Int]]()
        var active: ((NSEvent) -> Void)?
        var missing: Int64?
        private(set) var late: Int64?
        func observe(_ panel: EdgePanel, marker: Int64) throws {
            if observedPanel == nil {
                guard panel.observeVerificationWheel == nil else { throw Rejected("Panel wheel is already observed") }
                observedPanel = panel
                localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    if let self, let key = event.cgEvent?.getIntegerValueField(.eventSourceUserData), localWindows[key] != nil {
                        localWindows[key]?.append(event.windowNumber)
                        if key == missing { late = key }
                    }
                    return event
                }
                panel.observeVerificationWheel = { [weak self] event in
                    guard let self else { return }
                    if let key = event.cgEvent?.getIntegerValueField(.eventSourceUserData), key == missing { late = key }
                    active?(event)
                }
            }
            guard observedPanel === panel, localMonitor != nil, late == nil, localWindows[marker] == nil else {
                throw Rejected("Original panel changed, a marker collided or an earlier undispatched wheel arrived late")
            }
            localWindows[marker] = []
        }
        func windows(for marker: Int64) -> [Int] { localWindows[marker] ?? [] }
        weak var lastClip: NSScrollView?
        var lastPoint: NSPoint?
        init?() {
            guard let original = CGEvent(source: nil)?.location, let source = CGEventSource(stateID: .privateState) else { return nil }
            self.original = original
            self.source = source
        }
        func restore() -> Bool {
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            self.localMonitor = nil
            observedPanel?.observeVerificationWheel = nil
            active = nil
            guard lastPoint != nil else { return true }
            return CGWarpMouseCursorPosition(original) == .success &&
                CGEvent(source: nil).map { abs($0.location.x - original.x) <= 2 && abs($0.location.y - original.y) <= 2 } == true
        }
    }

    static func run(native: SidebarDesktopVerification, session: NativeAcceptanceSession,
                    host: HostSession, modules: EmbeddedModules, output: URL) async throws {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] == session.directory.lastPathComponent,
              NSScreen.screens.count == 1, let panel = native.controller.window, let wheelSession = HostedWheelSession() else { throw Rejected("Isolated panel required") }
        let originalMousePolicy = panel.ignoresMouseEvents
        panel.ignoresMouseEvents = false
        defer { panel.ignoresMouseEvents = originalMousePolicy }
        let edges: [SurfaceEdge]
        let cohort = ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE_DIRECTION"]
        let crowded = cohort == "crowded"
        switch cohort {
        case "right": edges = [.right]
        case "left": edges = [.left]
        case "top": edges = [.top]
        case "bottom": edges = [.bottom]
        case "vertical": edges = [.right, .left]
        case "crowded": edges = [.right]
        case "horizontal": edges = [.top, .bottom]
        default: throw Rejected("Missing pressure display cohort")
        }
        let pasteboard = NSPasteboard(name: .init("com.holdsnow.nearpane.acceptance." + session.directory.lastPathComponent))
        let destination = output.appendingPathComponent("sidebar-pressure.json")
        var scenes = [[String: Any]](), checks = [String: Bool]()
        var step = "setup"
        func save(_ status: String, _ detail: String? = nil) throws {
            var report: [String: Any] = ["schema": 3, "status": status, "step": step, "scenes": scenes,
                "checks": checks, "reader": native.pressureReaderEvidence, "fullDesktopCaptured": false, "systemHID": false,
                "scope": "Debug unified host, sealed inventory reader, actual owned document singleton groups, AppKit controls and marked session wheel delivered over the verified candidate panel on an isolated hosted desktop",
                "remainingPhysicalChecks": ["held groups and member focus", "native three-finger gesture", "final signed configuration"]]
            #if NEARPANE_LEGACY_FILES
            report["fileBoardModuleID"] = BuiltinCatalog.files
            #else
            report["scope"] = "Dual surface desktop domain, real owned singletons, native group scrolling and original panel return. No file-board or microphone qualification."
            #endif
            if let detail { report["error"] = detail }
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]).write(to: destination, options: .atomic)
        }
        try save("RUNNING")
        do {
            #if NEARPANE_LEGACY_FILES
            // On the 720p desktop the additional music board already stows the
            // tray before any group arrives. Keep that six-board arrangement
            // separately to exercise nested scrolling at the original geometry.
            var enabled = Set([BuiltinCatalog.voice, BuiltinCatalog.files, BuiltinCatalog.memo,
                               BuiltinCatalog.clock, BuiltinCatalog.desktop])
            if crowded || edges[0].isHorizontal { enabled.insert(BuiltinCatalog.lyrics) }
            for pref in host.registry.preferences where pref.enabled != enabled.contains(pref.id) {
                guard await host.handle(.setEnabled(pref.id, enabled.contains(pref.id))) == .accepted else {
                    throw Rejected("Host declined module configuration")
                }
            }
            if enabled.contains(BuiltinCatalog.lyrics) { _ = modules.installLyricsVerificationState("playing") }
            guard await modules.setDesktopVisualVoice(active: true) else { throw Rejected("Owned voice fixture was unavailable") }
            step = "file-import"
            let fileRoot = modules.fileTray.savedFilesDirectory
            guard fileRoot.standardizedFileURL.path.hasPrefix(session.support.standardizedFileURL.path + "/") else {
                throw Rejected("File board storage is outside the original fixture profile")
            }
            var urls = [URL]()
            for index in 1...3 {
                let path = session.directory.appendingPathComponent("pressure-\(index).txt")
                try Data("owned fixture \(index)".utf8).write(to: path, options: .atomic)
                urls.append(path)
            }
            let fileIDs = try await importAndConfirm(urls, in: fileRoot, modules: modules)
            #else
            var enabled: Set<String> = [BuiltinCatalog.desktop, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                                        BuiltinCatalog.clock, BuiltinCatalog.voice]
            if crowded || edges[0].isHorizontal { enabled.insert(BuiltinCatalog.lyrics) }
            for pref in host.registry.preferences where pref.enabled != enabled.contains(pref.id) {
                guard await host.handle(.setEnabled(pref.id, enabled.contains(pref.id))) == .accepted else {
                    throw Rejected("Host declined module configuration")
                }
            }
            let fileIDs = Set<String>()
            #endif
            for edge in edges {
                checks["\(edge.rawValue)-groupOverflow"] = false
                #if NEARPANE_LEGACY_FILES
                checks["\(edge.rawValue)-recoveredPanelAndTray"] = false
                #else
                checks["\(edge.rawValue)-recoveredPanel"] = false
                #endif
                var firstFont: NSFont?, firstLayout: SurfaceLayout?, maximumLength: CGFloat = 0
                var idleYieldObserved = false
                var baseline: [String: NSRect]?, initialPanel: NSRect?, initialTray: NSRect?, retained = [UInt32: UUID]()
                var observedRows = [Int](), lastFullCards = 0
                for count in [0, 3, 8, 0] {
                    step = "\(edge.rawValue)-\(count)-\(scenes.count)"
                    let groups = try await native.presentPressure(edge: edge, count: count)
                    // The borderless panel defers its WindowServer allocation
                    // until place/present. Only the actual presented window can
                    // identify the receiver for this phase.
                    guard NSApp.isRunning, panel.isVisible, panel.windowNumber > 0 else {
                        throw Rejected("Presented panel: eventLoop=\(NSApp.isRunning), visible=\(panel.isVisible), window=\(panel.windowNumber)")
                    }
                    if count == 3 { retained = groups }
                    if count == 8, !retained.allSatisfy({ groups[$0.key] == $0.value }) {
                        throw Rejected("New arrivals replaced an existing group identity")
                    }
                    #if NEARPANE_LEGACY_FILES
                    if scenes.isEmpty {
                        guard try await UnifiedWorkbenchAcceptance.press("voice-capture-toggle", in: panel, diagnostics: output) else {
                            throw Rejected("The native pause control was unavailable")
                        }
                        await modules.voice.waitForTransition()
                        _ = pasteboard.clearContents()
                        guard !modules.voice.capture.isRunning else { throw Rejected("Capture is still running after pause") }
                        guard !modules.voice.transcript.isEmpty else { throw Rejected("Paused transcript is empty") }
                        guard try await UnifiedWorkbenchAcceptance.press("voice-copy", in: panel, diagnostics: output) else {
                            throw Rejected("The panel copy button did not accept its AX press")
                        }
                        guard pasteboard.string(forType: .string) == modules.voice.transcript else {
                            throw Rejected("Session pasteboard differs from the paused transcript")
                        }
                        guard modules.voice.sidebarInUse else { throw Rejected("Paused voice reading lost its in-use state") }
                        checks["pausedVoiceCopiedToSessionPasteboard"] = true
                    }
                    #endif
                    let ids = Set(groups.keys.map { "current-desktop-window:\(native.pressureFixturePID):\($0)" })
                    let reading = try await stableFrames(panel, files: fileIDs, cards: ids)
                    let frames = reading.frames
                    #if NEARPANE_LEGACY_FILES
                    guard let layout = native.pressureLayout, let fileLayout = layout.frame(for: BuiltinCatalog.files)
                    else { throw Rejected("Sidebar file board allocation is missing") }
                    guard layout.isHorizontal == edge.isHorizontal else { throw Rejected("Allocation axis differs from the observed edge") }
                    guard let idleNotes = layout.additionalTools[BuiltinCatalog.memo] else { throw Rejected("Idle note allocation is missing") }
                    let notes = ["quick-notes-editor"].filter { frames[$0] != nil }
                    guard native.pressureNotesIdle, notes.contains("quick-notes-editor"),
                          reading.predicates["notebook"] == "emptyEditableOriginal" else {
                        throw Rejected("Idle note state=\(native.pressureNotesIdle), observed note controls=\(notes)")
                    }
                    if firstLayout == nil { firstLayout = layout }
                    func length(_ rect: SurfaceRect) -> Double { edge.isHorizontal ? rect.width : rect.height }
                    let initialNotesLength = firstLayout?.additionalTools[BuiltinCatalog.memo].map(length) ?? 0
                    idleYieldObserved = idleYieldObserved || length(idleNotes) < initialNotesLength - 1
                    guard let copy = frames["voice-copy"], let toggle = frames["voice-capture-toggle"] else {
                        throw Rejected("Voice AX buttons: copy=\(frames["voice-copy"] != nil), capture=\(frames["voice-capture-toggle"] != nil)")
                    }
                    guard let trayClip = reading.tray else { throw Rejected("No native file clip: \(reading.predicates)") }
                    guard !modules.voice.capture.isRunning, modules.voice.sidebarInUse else {
                        throw Rejected("Voice running=\(modules.voice.capture.isRunning), inUse=\(modules.voice.sidebarInUse)")
                    }
                    let tray = trayClip.frame
                    let files = frames.filter { fileIDs.contains($0.key) }
                    guard let cell = files.values.first else { throw Rejected("No confirmed fixture file has an AX frame") }
                    guard modules.tray.visibleIDs.isEmpty, modules.fileTray.sidebarHasContent, modules.fileTray.rowCount == 2 else {
                        throw Rejected("Screenshot count=\(modules.tray.visibleIDs.count), file board hasContent=\(modules.fileTray.sidebarHasContent), preferredRows=\(modules.fileTray.rowCount)")
                    }
                    guard let font = readableVoiceFont(in: panel, transcript: modules.voice.transcript) else {
                        throw Rejected("No visible selectable paused transcript in this panel supplied an NSFont")
                    }
                    if firstFont == nil { firstFont = font }
                    let firstFrame = baseline ?? frames, firstPanel = initialPanel ?? panel.frame
                    baseline = firstFrame; initialPanel = firstPanel
                    if initialTray == nil { initialTray = tray }
                    let oldCell = firstFrame.first { fileIDs.contains($0.key) }?.value
                    let fixed = firstLayout.map { abs(length($0.voice) - length(layout.voice)) <= 1 } == true
                        && sizeMatches(copy, firstFrame["voice-copy"]) && sizeMatches(toggle, firstFrame["voice-capture-toggle"])
                        && font == firstFont && files.values.allSatisfy { sizeMatches($0, oldCell) }
                    let panelLength = edge.isHorizontal ? panel.frame.width : panel.frame.height
                    maximumLength = max(maximumLength, panelLength)
                    let visibleFiles = files.values.filter { tray.contains(NSPoint(x: $0.midX, y: $0.midY)) }
                    let rows = Set(visibleFiles.map { Int($0.midY.rounded()) }).count
                    let visibleCards = frames.filter { ids.contains($0.key) && fullyContains(reading.spaces?.frame, $0.value) }
                    var sample: [String: Any] = ["edge": edge.rawValue, "groupCount": count,
                        "groups": groups.map { ["window": $0.key, "group": $0.value.uuidString] as [String: Any] },
                        "enabledModules": host.registry.preferences.filter(\.enabled).map(\.id),
                        "nativeWindows": native.pressureWindowReadback, "panel": NSStringFromRect(panel.frame), "tray": NSStringFromRect(tray), "visibleFileRows": rows,
                        "fileCell": NSStringFromSize(cell.size), "voiceCopy": NSStringFromSize(copy.size),
                        "voiceToggle": NSStringFromSize(toggle.size), "transcriptFontPoints": font.pointSize,
                        "transcriptFontName": font.fontName, "fixedControlAndCellSizes": fixed,
                        "expectedFiles": fileIDs.sorted(), "fileCells": files.mapValues(NSStringFromRect),
                        "viewportPredicates": reading.predicates, "trayAnchors": trayClip.anchors.sorted(),
                        "groupViewport": reading.spaces.map { NSStringFromRect($0.frame) } ?? "",
                        "groupAnchors": reading.spaces?.anchors.sorted() ?? [], "observedNoteControls": notes,
                        "cardFrames": visibleCards.mapValues(NSStringFromRect),
                        "nativeLayoutVoiceLength": length(layout.voice), "nativeLayoutIdleNotesLength": length(idleNotes),
                        "idleNotesYielded": idleYieldObserved, "nativeLayoutTrayLength": length(fileLayout),
                        "fullCardsVisibleBeforeScroll": visibleCards.count, "heldCount": 0]
                    #else
                    guard let layout = native.pressureLayout, layout.isHorizontal == edge.isHorizontal,
                          groups.count == count, (count == 0 || reading.spaces != nil) else {
                        throw Rejected("Panel orientation or group cards disagree with the live directory")
                    }
                    if initialPanel == nil { initialPanel = panel.frame }
                    let firstPanel = try required(initialPanel)
                    var sample: [String: Any] = ["edge": edge.rawValue, "groupCount": count,
                        "groups": groups.map { ["window": $0.key, "group": $0.value.uuidString] as [String: Any] },
                        "enabledModules": host.registry.preferences.filter(\.enabled).map(\.id),
                        "nativeWindows": native.pressureWindowReadback, "panel": NSStringFromRect(panel.frame),
                        "groupViewport": reading.spaces.map { NSStringFromRect($0.frame) } ?? "",
                        "groupAnchors": reading.spaces?.anchors.sorted() ?? [],
                        "cardFrames": frames.filter { ids.contains($0.key) }.mapValues(NSStringFromRect)]
                    #endif
                    scenes.append(sample)
                    try save("RUNNING")
                    do {
                        if count == 8, var groupClip = reading.spaces {
                            var groupFrames = frames
                            var outerScroll: NSScrollView?, outerOrigin: NSPoint?
                            #if NEARPANE_LEGACY_FILES
                            if crowded {
                                let revealed = try await revealGroupViewport(in: panel, reading: reading, files: fileIDs, cards: ids, wheelSession: wheelSession) { turns in
                                    sample["outerWheel"] = turns
                                    scenes[scenes.count - 1] = sample
                                    try save("RUNNING")
                                }
                                guard let revealedClip = revealed.reading.spaces else { throw Rejected("The original Spaces clip disappeared") }
                                groupClip = revealedClip
                                groupFrames = revealed.reading.frames
                                outerScroll = revealed.outer
                                outerOrigin = revealed.outer.contentView.bounds.origin
                                sample["outerWheel"] = revealed.turns
                                sample["groupViewportAfterOuterWheel"] = NSStringFromRect(groupClip.frame)
                                checks["crowded-outerWheelRevealedWholeCard"] = !revealed.turns.isEmpty
                                scenes[scenes.count - 1] = sample
                                try save("RUNNING")
                            }
                            #else
                            outerScroll = groupClip.scroll.superview?.enclosingScrollView
                            outerOrigin = outerScroll?.contentView.bounds.origin
                            #endif
                            let region = groupClip.frame
                            func reachable(in frames: [String: NSRect]) -> [String: NSRect] {
                                frames.filter { id, frame in
                                    ids.contains(id) && region.contains(NSPoint(x: frame.midX, y: frame.midY))
                                }
                            }
                            var cards = reachable(in: groupFrames), seen = Set(cards.keys), turns: [[String: Any]] = []
                            let clip = groupClip.scroll.contentView
                            let start = clip.bounds.origin
                            var reverse = false, atEnd = false, returnedToStart = false
                            let checkRoundTrip = edge == .left
                            var end = start
                            if checkRoundTrip {
                                guard let document = groupClip.scroll.documentView else { throw Rejected("Original card document missing") }
                                var proposed = clip.bounds
                                proposed.origin.y = document.frame.maxY
                                end = clip.constrainBoundsRect(proposed).origin
                                guard end.y > start.y + 1 else { throw Rejected("No bounded original group scroll range") }
                            }
                            for _ in 0..<(checkRoundTrip ? 64 : 16) {
                                if checkRoundTrip ? returnedToStart : seen == ids { break }
                                // A gap can briefly cross the viewport center. Hit
                                // the same clip in the exposed part of a real card.
                                let partial = groupFrames.filter { ids.contains($0.key) }.values
                                    .map { $0.intersection(region) }.first { !$0.isEmpty }
                                let item = try required(cards.values.first ?? partial)
                                // AppKit can update several previously stationary notches together and skip
                                // intermediate cards. Walk back from the actual endpoint in smaller increments.
                                let moved = try await scroll(panel: panel, session: wheelSession, at: item, viewport: groupClip,
                                    horizontal: edge.isHorizontal, pageLength: reverse ? region.height / 3 : nil,
                                    reverse: reverse, continueAfterUnobserved: checkRoundTrip)
                                let after = UnifiedWorkbenchAcceptance.sidebarReading(in: panel, files: fileIDs, cards: ids)
                                guard after.spaces?.scroll === groupClip.scroll, after.spaces?.frame == region else {
                                    throw Rejected("Wheel readback lost the original group clip")
                                }
                                guard outerScroll?.contentView.bounds.origin == outerOrigin else {
                                    throw Rejected("The card wheel also moved the outer sidebar")
                                }
                                groupFrames = after.frames
                                cards = reachable(in: after.frames)
                                let observedMovement = moved["unconfirmed"] as? Bool != true && moved["stationary"] as? Bool != true
                                if observedMovement {
                                    seen.formUnion(cards.keys)
                                    if checkRoundTrip {
                                        if reverse { returnedToStart = abs(clip.bounds.origin.y - start.y) <= 1 }
                                        else if abs(clip.bounds.origin.y - end.y) <= 1 { atEnd = true; reverse = true }
                                    }
                                }
                                turns.append(["wheel": moved, "cardFrames": cards.mapValues(NSStringFromRect)])
                                sample["groupWheel"] = turns
                                scenes[scenes.count - 1] = sample
                                try save("RUNNING")
                            }
                            sample["groupWheel"] = turns
                            sample["groupsReached"] = seen.sorted()
                            checks["\(edge.rawValue)-groupOverflow"] = seen == ids && !turns.isEmpty
                            if checkRoundTrip {
                                sample["groupRoundTrip"] = ["original": NSStringFromPoint(start), "farEnd": NSStringFromPoint(end),
                                    "returned": NSStringFromPoint(clip.bounds.origin), "farEndObserved": atEnd, "originalObserved": returnedToStart]
                                checks["left-groupRoundTrip"] = atEnd && returnedToStart
                            }
                        }
                        #if NEARPANE_LEGACY_FILES
                        if !edge.isHorizontal && rows == 1 && count > 0 && !(crowded && count == 8) {
                            let visible = Set(files.filter { tray.contains(NSPoint(x: $0.value.midX, y: $0.value.midY)) }.keys)
                            let moved = try await scroll(panel: panel, session: wheelSession, at: try required(visibleFiles.first), viewport: trayClip, horizontal: false)
                            let after = UnifiedWorkbenchAcceptance.sidebarReading(in: panel, files: fileIDs, cards: ids)
                            guard after.tray?.scroll === trayClip.scroll, after.tray?.frame == tray else {
                                throw Rejected("Wheel readback lost the original file clip")
                            }
                            let shown = Set(after.frames.filter { fileIDs.contains($0.key) && tray.contains(NSPoint(x: $0.value.midX, y: $0.value.midY)) }.keys)
                            sample["fileWheel"] = moved
                            checks["fileOverflowReached"] = checks["fileOverflowReached"] == true || !shown.subtracting(visible).isEmpty
                        }
                        #endif
                    } catch let failure as Rejected {
                        // The test owns the document cohort. Preserve the failed
                        // input and still observe its ordinary zero-window return.
                        checks["\(edge.rawValue)-\(count)-scroll"] = false
                        sample["scrollFailure"] = failure.localizedDescription
                        sample["scrollFailureObservation"] = native.pressureScrollObservation
                    }
                    #if NEARPANE_LEGACY_FILES
                    if count == 3 { lastFullCards = visibleCards.count }
                    observedRows.append(rows)
                    checks["\(edge.rawValue)-normalSizes"] = (checks["\(edge.rawValue)-normalSizes"] ?? true) && fixed
                    if count == 0 && observedRows.count == 4 {
                        checks["\(edge.rawValue)-recoveredPanelAndTray"] = sizeMatches(panel.frame, firstPanel)
                            && abs(panel.frame.minX - firstPanel.minX) <= 1 && abs(panel.frame.minY - firstPanel.minY) <= 1
                            && sizeMatches(tray, initialTray) && maximumLength > panelLength + 1
                    }
                    #else
                    if count == 0 && scenes.count.isMultiple(of: 4) {
                        checks["\(edge.rawValue)-recoveredPanel"] = sizeMatches(panel.frame, firstPanel)
                            && abs(panel.frame.minX - firstPanel.minX) <= 1 && abs(panel.frame.minY - firstPanel.minY) <= 1
                            && groups.isEmpty && reading.spaces == nil
                    }
                    #endif
                    scenes[scenes.count - 1] = sample
                    try save("RUNNING")
                }
                #if NEARPANE_LEGACY_FILES
                if !crowded { checks["\(edge.rawValue)-idleNotesYielded"] = idleYieldObserved }
                if crowded {
                    checks["crowded-initiallyStowedFileRow"] = observedRows.first == 1 && observedRows.last == 1
                } else if edge.isHorizontal { checks["\(edge.rawValue)-twoOrThreeVisible"] = (2...3).contains(lastFullCards) }
                else { checks["\(edge.rawValue)-twoOneTwoFileRows"] = [[2, 1, 1, 2], [2, 2, 1, 2]].contains(observedRows) }
                #endif
            }
            #if NEARPANE_LEGACY_FILES
            if !edges[0].isHorizontal, checks["fileOverflowReached"] == nil { checks["fileOverflowReached"] = false }
            #endif
            checks["wheelMarkersRemainedDistinct"] = wheelSession.late == nil
            checks["cursorReturned"] = wheelSession.restore()
            let missing = checks.filter { !$0.value }.keys.sorted()
            guard missing.isEmpty else { throw Rejected("Unobserved native pressure transitions: \(missing)") }
            try save("PASS")
        } catch {
            checks["wheelMarkersRemainedDistinct"] = wheelSession.late == nil
            checks["cursorReturned"] = wheelSession.restore()
            try save("FAIL", error.localizedDescription)
            throw error
        }
    }

    #if NEARPANE_LEGACY_FILES
    private static func importAndConfirm(_ files: [URL], in root: URL, modules: EmbeddedModules) async throws -> Set<String> {
        await modules.fileTray.importFiles(files)
        var ids = Set<String>()
        let dirs = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for source in files {
            let saved = dirs.map { $0.appendingPathComponent(source.lastPathComponent) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard saved.count == 1, try Data(contentsOf: saved[0]) == Data(contentsOf: source),
                  let id = UUID(uuidString: saved[0].deletingLastPathComponent().lastPathComponent),
                  ids.insert("file-board-item-" + id.uuidString).inserted else {
                throw Rejected("A fixture file was not saved with its bytes")
            }
        }
        return ids
    }
    #endif

    /// Only the exact session transcript, rendered by a selectable native text view
    /// inside this panel, can supply the font. No text enters the receipt.
    private static func readableVoiceFont(in panel: NSWindow, transcript: String) -> NSFont? {
        guard !transcript.isEmpty, let content = panel.contentView else { return nil }
        var views = [content]
        while let view = views.popLast() {
            if let text = view as? NSTextView, text.isSelectable, !text.isEditable,
               text.window === panel, !text.isHiddenOrHasHiddenAncestor,
               !text.visibleRect.isEmpty, !text.string.isEmpty, transcript.contains(text.string) { return text.font }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }

    private static func sizeMatches(_ rect: NSRect, _ other: NSRect?) -> Bool {
        guard let other else { return false }
        return abs(rect.width - other.width) <= 1 && abs(rect.height - other.height) <= 1
    }

    private static func fullyContains(_ viewport: NSRect?, _ item: NSRect) -> Bool {
        guard let viewport else { return false }
        return viewport.insetBy(dx: -1, dy: -1).contains(item)
    }

    private static func required(_ rect: NSRect?) throws -> NSRect {
        guard let rect else { throw Rejected("A visible scroll target was missing") }
        return rect
    }

    private static func stableFrames(_ panel: NSWindow, files: Set<String>, cards: Set<String>) async throws
        -> UnifiedWorkbenchAcceptance.SidebarReading {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        var previous: UnifiedWorkbenchAcceptance.SidebarReading?, detail = "no sample"
        repeat {
            panel.contentView?.layoutSubtreeIfNeeded()
            let sample = UnifiedWorkbenchAcceptance.sidebarReading(in: panel, files: files, cards: cards)
            let rendered = Set(sample.frames.keys.filter { $0.hasPrefix("current-desktop-window:") })
            let held = sample.frames.keys.filter { $0.hasPrefix("native-held-group:") }
            let matched = rendered.isSubset(of: cards) && (cards.isEmpty || !rendered.isEmpty)
            let stable = previous?.frames == sample.frames && previous?.tray?.frame == sample.tray?.frame &&
                previous?.spaces?.frame == sample.spaces?.frame && previous?.tray?.scroll === sample.tray?.scroll &&
                previous?.spaces?.scroll === sample.spaces?.scroll
            if stable, (files.isEmpty || sample.tray != nil), (cards.isEmpty || sample.spaces != nil), matched, held.isEmpty { return sample }
            detail = "stable=\(stable), clips=\(sample.predicates), expectedGroups=\(cards.count), observedGroups=\(rendered.sorted()), held=\(held), confirmedFiles=\(files.intersection(sample.frames.keys).count)/\(files.count)"
            previous = sample
            try await Task.sleep(for: .milliseconds(80))
        } while ContinuousClock.now < deadline
        throw Rejected("Native sidebar frames did not settle: " + detail)
    }

    /// A wheel on a gap or non-scrolling tool must travel through the real
    /// common outer scroll before the separately anchored group clip can be used.
    private static func revealGroupViewport(in panel: NSWindow, reading: UnifiedWorkbenchAcceptance.SidebarReading,
        files: Set<String>, cards: Set<String>, wheelSession: HostedWheelSession, record: ([[String: Any]]) throws -> Void) async throws
        -> (reading: UnifiedWorkbenchAcceptance.SidebarReading, outer: NSScrollView, turns: [[String: Any]]) {
        guard let groups = reading.spaces, let tray = reading.tray, let content = panel.contentView,
              let outer = groups.scroll.superview?.enclosingScrollView, outer !== groups.scroll,
              outer === tray.scroll.superview?.enclosingScrollView, outer.window === panel else {
            throw Rejected("No common native outer sidebar scroll")
        }
        let clip = outer.contentView
        let bounds = panel.convertToScreen(clip.convert(clip.visibleRect.intersection(clip.bounds), to: nil))
        let originalInner = groups.scroll.contentView.bounds.origin
        var sample = reading, turns = [[String: Any]]()
        for _ in 0..<24 {
            guard let groupClip = sample.spaces, groupClip.scroll === groups.scroll,
                  groups.scroll.contentView.bounds.origin == originalInner else {
                throw Rejected("Outer scroll lost or moved the original group viewport")
            }
            if sample.frames.contains(where: { cards.contains($0.key) && fullyContains(groupClip.frame, $0.value) }) {
                return (sample, outer, turns)
            }
            var hit: NSRect?
            for y in stride(from: bounds.maxY - 4, through: bounds.minY + 4, by: -4) where hit == nil {
                for x in [bounds.midX, bounds.minX + 8, bounds.maxX - 8] {
                    let point = NSPoint(x: x, y: y)
                    let view = content.hitTest(content.convert(panel.convertPoint(fromScreen: point), from: nil))
                    if wheelReceiver(view) === outer {
                        hit = NSRect(x: x - 0.5, y: y - 0.5, width: 1, height: 1)
                        break
                    }
                }
            }
            let movement = try await scroll(panel: panel, session: wheelSession, at: try required(hit),
                viewport: .init(scroll: outer, frame: bounds, anchors: []), horizontal: false,
                pageLength: bounds.height)
            sample = UnifiedWorkbenchAcceptance.sidebarReading(in: panel, files: files, cards: cards)
            turns.append(["wheel": movement, "visibleGroupRegion": sample.spaces.map { NSStringFromRect($0.frame) } ?? ""])
            try record(turns)
        }
        throw Rejected("Outer sidebar wheel could not expose a whole original group card")
    }

    private static func wheelReceiver(_ view: NSView?) -> NSScrollView? {
        var ancestor = view
        while let item = ancestor {
            if let scroll = item as? NSScrollView { return scroll }
            ancestor = item.superview
        }
        return nil
    }

    private static func scroll(panel: NSWindow, session: HostedWheelSession, at item: NSRect, viewport expected: UnifiedWorkbenchAcceptance.SidebarClip, horizontal: Bool, pageLength: CGFloat? = nil, reverse: Bool = false, continueAfterUnobserved: Bool = false) async throws -> [String: Any] {
        let region = expected.frame
        guard let content = panel.contentView else { throw Rejected("Missing native panel content") }
        var point = NSPoint(x: item.midX, y: item.midY)
        if session.lastClip === expected.scroll, let held = session.lastPoint, region.contains(held) {
            let hit = content.hitTest(content.convert(panel.convertPoint(fromScreen: held), from: nil))
            if wheelReceiver(hit) === expected.scroll { point = held }
        }
        guard region.contains(point), panel.frame.contains(point),
              let view = content.hitTest(content.convert(panel.convertPoint(fromScreen: point), from: nil)) else {
            throw Rejected("Wheel point failed native hit testing")
        }
        guard let scroll = wheelReceiver(view), scroll === expected.scroll, let document = scroll.documentView else { throw Rejected("Wheel did not hit the intended native scroll view") }
        let clip = scroll.contentView
        let visible = clip.visibleRect.intersection(clip.bounds)
        let viewport = panel.convertToScreen(clip.convert(visible, to: nil))
        guard region.insetBy(dx: -3, dy: -3).contains(viewport) else {
            throw Rejected("Wheel hit clip \(viewport) outside original region \(region)")
        }
        let overflow = horizontal ? document.bounds.width - clip.bounds.width : document.bounds.height - clip.bounds.height
        guard overflow > 1 else { throw Rejected("Native scroll overflow is \(overflow) points") }
        let origin = clip.bounds.origin
        // The outer hit is a one-point gap between real controls. Its extent
        // determines where the event lands, not how far a normal page may turn.
        let page = pageLength ?? min(horizontal ? viewport.width : viewport.height, horizontal ? item.width : item.height)
        let targetDistance = max(30, 0.85 * page)
        let line = horizontal ? scroll.horizontalLineScroll : scroll.verticalLineScroll
        let distance = Int32(max(1, min(32, (targetDistance / max(10, line)).rounded(.down))))
        let signedLines = reverse ? distance : -distance
        let marker = Int64.random(in: 1...Int64.max)
        let windowID = Int64(panel.windowNumber)
        guard let event = CGEvent(scrollWheelEvent2Source: session.source, units: .line, wheelCount: 2,
                                  wheel1: horizontal ? 0 : signedLines,
                                  wheel2: horizontal ? signedLines : 0, wheel3: 0),
              let screen = NSScreen.screens.first, NSScreen.screens.count == 1,
              panel.isVisible, !panel.ignoresMouseEvents, panel.windowNumber > 0 else {
            throw Rejected("Could not address the isolated candidate panel")
        }
        event.location = CGPoint(x: point.x, y: screen.frame.maxY - point.y)
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: windowID)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: windowID)
        let topWindow = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
              ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              let edgePanel = panel as? EdgePanel,
              topWindow == panel.windowNumber else {
            throw Rejected("Hosted panel preflight: WindowServer=\(topWindow), original=\(panel.windowNumber)")
        }
        let targetPoint = event.location
        func near(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool { abs(lhs.x - rhs.x) <= 2 && abs(lhs.y - rhs.y) <= 2 }
        // Hold the same real pointer over the native viewport throughout a
        // scroll sequence. Repeatedly warping away after each event changes
        // native hover and wheel routing even while the card is still visible.
        if session.lastPoint != point {
            guard CGWarpMouseCursorPosition(targetPoint) == .success else { throw Rejected("Could not place the hosted pointer") }
        }
        session.lastPoint = point
        session.lastClip = scroll
        try session.observe(edgePanel, marker: marker)
        defer { session.active = nil }
        var systemHit: AXUIElement?, hitPID: pid_t = 0
        let pointerMatched = CGEvent(source: nil).map { near($0.location, targetPoint) } == true
        let axHit = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(targetPoint.x),
                                                    Float(targetPoint.y), &systemHit)
        let axOwner = systemHit.map { AXUIElementGetPid($0, &hitPID) }
        let topAfter = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard pointerMatched, axHit == .success, axOwner == .success, hitPID == getpid(),
              topAfter == panel.windowNumber else {
            throw Rejected("Hosted hit: pointer=\(pointerMatched), AX=\(axHit.rawValue), owner=\(hitPID)/\(getpid()), window=\(topAfter)/\(panel.windowNumber)")
        }
        var routed = 0, originalHit = false, payloadWindow = -1
        session.active = { wheel in
            guard let packet = wheel.cgEvent, packet.getIntegerValueField(.eventSourceUserData) == marker else { return }
            routed += 1
            payloadWindow = wheel.windowNumber
            let windowPoint = edgePanel.convertPoint(fromScreen: NSPoint(x: packet.location.x, y: screen.frame.maxY - packet.location.y))
            let target = content.hitTest(content.convert(windowPoint, from: nil))
            originalHit = near(packet.location, targetPoint) &&
                wheelReceiver(target) === scroll
        }
        // Posting directly to a PID skips WindowServer window attribution.
        // The read-only hook above runs on the actual EdgePanel receiver.
        event.post(tap: .cgSessionEventTap)
        let until = ContinuousClock.now.advanced(by: .milliseconds(750))
        repeat {
            try await Task.sleep(for: .milliseconds(20))
            guard session.late == nil else { throw Rejected("A previous unconfirmed wheel arrived during the new input") }
            let changed = clip.bounds.origin
            let delta = horizontal ? changed.x - origin.x : changed.y - origin.y
            if routed == 1, session.windows(for: marker) == [panel.windowNumber], payloadWindow == panel.windowNumber, originalHit, scroll.window === panel, scroll.contentView === clip,
               scroll.documentView === document,
               (reverse ? -delta : delta) > 1 {
                return ["before": NSStringFromPoint(origin), "after": NSStringFromPoint(changed),
                    "viewport": NSStringFromRect(viewport), "receiverWindow": edgePanel.windowNumber,
                    "eventWindowNumber": payloadWindow, "systemAXOwnerPID": hitPID, "originalWindow": panel.windowNumber,
                    "marker": String(marker), "localWindows": session.windows(for: marker), "routedEvents": routed, "wheelLines": signedLines, "receiverView": String(reflecting: type(of: view))]
            }
            if routed > 0 && !originalHit { break }
        } while ContinuousClock.now < until
        // A delivered notch can leave the content stationary. Keep the exact
        // result in the sequence; only independently exposed cards count as reached.
        if routed == 1, session.windows(for: marker) == [panel.windowNumber],
           payloadWindow == panel.windowNumber, originalHit, scroll.window === panel,
           scroll.contentView === clip, scroll.documentView === document, clip.bounds.origin == origin {
            return ["before": NSStringFromPoint(origin), "after": NSStringFromPoint(clip.bounds.origin),
                "viewport": NSStringFromRect(viewport), "receiverWindow": edgePanel.windowNumber,
                "eventWindowNumber": payloadWindow, "systemAXOwnerPID": hitPID, "originalWindow": panel.windowNumber,
                "marker": String(marker), "localWindows": session.windows(for: marker), "routedEvents": routed, "wheelLines": signedLines, "receiverView": String(reflecting: type(of: view)),
                "stationary": true]
        }
        if continueAfterUnobserved, session.missing == nil, routed == 0, session.windows(for: marker).isEmpty,
           clip.bounds.origin == origin, scroll.window === panel, scroll.documentView === document {
            try await Task.sleep(for: .milliseconds(100))
            let under = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
            let hit = content.hitTest(content.convert(panel.convertPoint(fromScreen: point), from: nil))
            if under == panel.windowNumber, wheelReceiver(hit) === scroll, scroll.contentView === clip, scroll.documentView === document,
               clip.bounds.origin == origin, routed == 0, session.windows(for: marker).isEmpty,
               CGEvent(source: nil).map({ near($0.location, targetPoint) }) == true {
                session.missing = marker
                return ["unconfirmed": true, "marker": String(marker), "localWindows": session.windows(for: marker),
                    "routedEvents": 0, "originalWindow": panel.windowNumber, "before": NSStringFromPoint(origin),
                    "after": NSStringFromPoint(clip.bounds.origin), "viewport": NSStringFromRect(viewport)]
            }
        }
        throw Rejected("Candidate session wheel: routed=\(routed), payloadWindow=\(payloadWindow), originalWindow=\(panel.windowNumber), localWindows=\(session.windows(for: marker)), late=\(String(describing: session.late)), originalHit=\(originalHit), attached=\(scroll.window === panel), originalDocument=\(scroll.documentView === document), responder=\(type(of: view)), offset=\(origin)→\(clip.bounds.origin), clip=\(clip.bounds.size), document=\(document.bounds.size)")
    }
}
#endif
