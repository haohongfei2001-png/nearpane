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

    static func run(native: SidebarDesktopVerification, session: NativeAcceptanceSession,
                    host: HostSession, modules: EmbeddedModules, output: URL) async throws {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] == session.directory.lastPathComponent,
              NSScreen.screens.count == 1, let panel = native.controller.window else { throw Rejected("Isolated panel required") }
        let edges: [SurfaceEdge]
        switch ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE_DIRECTION"] {
        case "vertical": edges = [.right, .left]
        case "horizontal": edges = [.top, .bottom]
        default: throw Rejected("Missing pressure display cohort")
        }
        let pasteboard = NSPasteboard(name: .init("com.holdsnow.nearpane.acceptance." + session.directory.lastPathComponent))
        let destination = output.appendingPathComponent("sidebar-pressure.json")
        var scenes = [[String: Any]](), checks = [String: Bool]()
        var step = "setup"
        func save(_ status: String, _ detail: String? = nil) throws {
            var report: [String: Any] = ["schema": 1, "status": status, "step": step, "scenes": scenes,
                "checks": checks, "reader": native.pressureReaderEvidence, "fullDesktopCaptured": false, "systemHID": false,
                "scope": "Debug unified host, sealed inventory reader, actual owned document singleton groups, AppKit controls and local wheel events",
                "remainingPhysicalChecks": ["held groups and member focus", "native three-finger gesture", "final signed configuration"]]
            if let detail { report["error"] = detail }
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]).write(to: destination, options: .atomic)
        }
        try save("RUNNING")
        do {
            let enabled = Set([BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                               BuiltinCatalog.lyrics, BuiltinCatalog.clock, BuiltinCatalog.desktop])
            for pref in host.registry.preferences where pref.enabled != enabled.contains(pref.id) {
                guard host.handle(.setEnabled(pref.id, enabled.contains(pref.id))) == .accepted else {
                    throw Rejected("Host declined module configuration")
                }
            }
            _ = modules.installLyricsVerificationState("playing")
            guard await modules.setDesktopVisualVoice(active: true) else { throw Rejected("Owned voice fixture was unavailable") }
            for edge in edges {
                step = edge.rawValue + "-file-import"
                guard let fileRoot = modules.tray.savedFilesDirectory,
                      fileRoot.standardizedFileURL.path.hasPrefix(session.support.standardizedFileURL.path + "/") else {
                    throw Rejected("Tray storage is outside the original fixture profile")
                }
                var urls = [URL]()
                for index in 1...3 {
                    let path = session.directory.appendingPathComponent("pressure-\(edge.rawValue)-\(index).txt")
                    try Data("owned fixture \(index)".utf8).write(to: path, options: .atomic)
                    urls.append(path)
                }
                let fileIDs = try await importAndConfirm(urls, in: fileRoot, modules: modules)
                checks["\(edge.rawValue)-groupOverflow"] = false
                checks["\(edge.rawValue)-recoveredPanelAndTray"] = false
                var firstFont: NSFont?, firstLayout: SurfaceLayout?, maximumLength: CGFloat = 0
                var idleYieldObserved = false
                var baseline: [String: NSRect]?, initialPanel: NSRect?, retained = [UInt32: UUID]()
                var observedRows = [Int](), lastFullCards = 0
                for count in [0, 3, 8, 0] {
                    step = "\(edge.rawValue)-\(count)-\(scenes.count)"
                    let groups = try await native.presentPressure(edge: edge, count: count)
                    if count == 3 { retained = groups }
                    if count == 8, !retained.allSatisfy({ groups[$0.key] == $0.value }) {
                        throw Rejected("New arrivals replaced an existing group identity")
                    }
                    if scenes.isEmpty {
                        guard try await UnifiedWorkbenchAcceptance.press("voice-capture-toggle", in: panel, diagnostics: output) else {
                            throw Rejected("The native pause control was unavailable")
                        }
                        await modules.voice.waitForTransition()
                        _ = pasteboard.clearContents()
                        guard !modules.voice.capture.isRunning, !modules.voice.transcript.isEmpty,
                              try await UnifiedWorkbenchAcceptance.press("voice-copy", in: panel, diagnostics: output),
                              pasteboard.string(forType: .string) == modules.voice.transcript,
                              modules.voice.sidebarInUse else { throw Rejected("Paused voice copy or active readback failed") }
                        checks["pausedVoiceCopiedToSessionPasteboard"] = true
                    }
                    let ids = Set(groups.keys.map { "current-desktop-window:\(native.pressureFixturePID):\($0)" })
                    let frames = try await stableFrames(panel, expecting: ids)
                    guard let layout = native.pressureLayout, layout.isHorizontal == edge.isHorizontal,
                          let idleNotes = layout.additionalTools[BuiltinCatalog.memo], frames["quick-notes-start"] != nil,
                          native.pressureNotesIdle else { throw Rejected("Idle notes and the native layout did not settle") }
                    if firstLayout == nil { firstLayout = layout }
                    func length(_ rect: SurfaceRect) -> Double { edge.isHorizontal ? rect.width : rect.height }
                    let initialNotesLength = firstLayout?.additionalTools[BuiltinCatalog.memo].map(length) ?? 0
                    idleYieldObserved = idleYieldObserved || length(idleNotes) < initialNotesLength - 1
                    guard let copy = frames["voice-copy"], let toggle = frames["voice-capture-toggle"],
                          let tray = frames["tray-content"], !modules.voice.capture.isRunning, modules.voice.sidebarInUse else {
                        throw Rejected("A retained voice control or the file tray disappeared")
                    }
                    let files = frames.filter { fileIDs.contains($0.key) }
                    guard !files.isEmpty, let cell = files.values.first,
                          modules.tray.visibleIDs.isEmpty, modules.tray.sidebarHasContent, modules.tray.rowCount == 2,
                          let font = readableVoiceFont(in: panel, transcript: modules.voice.transcript) else {
                        throw Rejected("The file-only tray or readable paused voice text could not be attributed")
                    }
                    if firstFont == nil { firstFont = font }
                    let firstFrame = baseline ?? frames, firstPanel = initialPanel ?? panel.frame
                    baseline = firstFrame; initialPanel = firstPanel
                    let oldCell = firstFrame.first { fileIDs.contains($0.key) }?.value
                    let fixed = firstLayout.map { abs(length($0.voice) - length(layout.voice)) <= 1 } == true
                        && sizeMatches(copy, firstFrame["voice-copy"]) && sizeMatches(toggle, firstFrame["voice-capture-toggle"])
                        && font == firstFont && files.values.allSatisfy { sizeMatches($0, oldCell) }
                    let panelLength = edge.isHorizontal ? panel.frame.width : panel.frame.height
                    maximumLength = max(maximumLength, panelLength)
                    let visibleFiles = files.values.filter { tray.contains(NSPoint(x: $0.midX, y: $0.midY)) }
                    let rows = Set(visibleFiles.map { Int($0.midY.rounded()) }).count
                    let visibleCards = frames.filter { ids.contains($0.key) && fullyContains(frames["desktop-reserved-region"], $0.value) }
                    var sample: [String: Any] = ["edge": edge.rawValue, "groupCount": count,
                        "groups": groups.map { ["window": $0.key, "group": $0.value.uuidString] as [String: Any] },
                        "nativeWindows": native.pressureWindowReadback, "panel": NSStringFromRect(panel.frame), "tray": NSStringFromRect(tray), "visibleFileRows": rows,
                        "fileCell": NSStringFromSize(cell.size), "voiceCopy": NSStringFromSize(copy.size),
                        "voiceToggle": NSStringFromSize(toggle.size), "transcriptFontPoints": font.pointSize,
                        "transcriptFontName": font.fontName, "fixedControlAndCellSizes": fixed,
                        "expectedFiles": fileIDs.sorted(), "fileCells": files.mapValues(NSStringFromRect),
                        "cardFrames": visibleCards.mapValues(NSStringFromRect),
                        "nativeLayoutVoiceLength": length(layout.voice), "nativeLayoutIdleNotesLength": length(idleNotes),
                        "idleNotesYielded": idleYieldObserved, "nativeLayoutTrayLength": length(layout.screenshots),
                        "fullCardsVisibleBeforeScroll": visibleCards.count, "heldCount": 0]
                    scenes.append(sample)
                    try save("RUNNING")
                    if count == 8, let region = frames["desktop-reserved-region"] {
                        func reachable(in frames: [String: NSRect]) -> [String: NSRect] {
                            frames.filter { id, frame in
                                ids.contains(id) && region.contains(NSPoint(x: frame.midX, y: frame.midY))
                            }
                        }
                        var cards = reachable(in: frames), seen = Set(cards.keys), turns: [[String: Any]] = []
                        for _ in 0..<16 where seen != ids {
                            let item = try required(cards.values.first)
                            let moved = try await scroll(panel: panel, at: item, region: region, horizontal: edge.isHorizontal)
                            let after = UnifiedWorkbenchAcceptance.sidebarFrames(in: panel)
                            cards = reachable(in: after)
                            seen.formUnion(cards.keys)
                            turns.append(["wheel": moved, "cardFrames": cards.mapValues(NSStringFromRect)])
                            scenes[scenes.count - 1]["groupWheel"] = turns
                            try save("RUNNING")
                        }
                        sample["groupWheel"] = turns
                        sample["groupsReached"] = seen.sorted()
                        checks["\(edge.rawValue)-groupOverflow"] = seen == ids && !turns.isEmpty
                    }
                    if !edge.isHorizontal && rows == 1 && count > 0 {
                        let visible = Set(files.filter { tray.contains(NSPoint(x: $0.value.midX, y: $0.value.midY)) }.keys)
                        let moved = try await scroll(panel: panel, at: try required(visibleFiles.first), region: tray, horizontal: false)
                        let after = UnifiedWorkbenchAcceptance.sidebarFrames(in: panel)
                        let shown = Set(after.filter { fileIDs.contains($0.key) && tray.contains(NSPoint(x: $0.value.midX, y: $0.value.midY)) }.keys)
                        sample["fileWheel"] = moved
                        checks["fileOverflowReached"] = checks["fileOverflowReached"] == true || !shown.subtracting(visible).isEmpty
                    }
                    if count == 3 { lastFullCards = visibleCards.count }
                    observedRows.append(rows)
                    checks["\(edge.rawValue)-normalSizes"] = (checks["\(edge.rawValue)-normalSizes"] ?? true) && fixed
                    if count == 0 && observedRows.count == 4 {
                        checks["\(edge.rawValue)-recoveredPanelAndTray"] = sizeMatches(panel.frame, firstPanel)
                            && abs(panel.frame.minX - firstPanel.minX) <= 1 && abs(panel.frame.minY - firstPanel.minY) <= 1
                            && sizeMatches(tray, firstFrame["tray-content"]) && maximumLength > panelLength + 1
                    }
                    scenes[scenes.count - 1] = sample
                    try save("RUNNING")
                }
                checks["\(edge.rawValue)-idleNotesYielded"] = idleYieldObserved
                if edge.isHorizontal { checks["\(edge.rawValue)-twoOrThreeVisible"] = (2...3).contains(lastFullCards) }
                else { checks["\(edge.rawValue)-twoOneTwoFileRows"] = [[2, 1, 1, 2], [2, 2, 1, 2]].contains(observedRows) }
            }
            guard (edges[0].isHorizontal || checks["fileOverflowReached"] == true),
                  checks.values.allSatisfy({ $0 }) else { throw Rejected("One or more native pressure transitions were not observed") }
            try save("PASS")
        } catch {
            try save("FAIL", error.localizedDescription)
            throw error
        }
    }

    private static func importAndConfirm(_ files: [URL], in root: URL, modules: EmbeddedModules) async throws -> Set<String> {
        await modules.tray.importFiles(files)
        var ids = Set<String>()
        let dirs = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for source in files {
            let saved = dirs.map { $0.appendingPathComponent(source.lastPathComponent) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard saved.count == 1, try Data(contentsOf: saved[0]) == Data(contentsOf: source),
                  let id = UUID(uuidString: saved[0].deletingLastPathComponent().lastPathComponent),
                  ids.insert("tray-saved-file-" + id.uuidString).inserted else {
                throw Rejected("A fixture file was not saved with its bytes")
            }
        }
        return ids
    }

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

    private static func stableFrames(_ panel: NSWindow, expecting ids: Set<String>) async throws -> [String: NSRect] {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        var previous: [String: NSRect] = [:]
        repeat {
            panel.contentView?.layoutSubtreeIfNeeded()
            let frames = UnifiedWorkbenchAcceptance.sidebarFrames(in: panel)
            let rendered = Set(frames.keys.filter { $0.hasPrefix("current-desktop-window:") })
            if !frames.isEmpty, frames == previous, frames["tray-content"] != nil,
               rendered.isSubset(of: ids), (ids.isEmpty || !rendered.isEmpty),
               !frames.keys.contains(where: { $0.hasPrefix("native-held-group:") }) { return frames }
            previous = frames
            try await Task.sleep(for: .milliseconds(80))
        } while ContinuousClock.now < deadline
        throw Rejected("Owned sidebar controls and group frames did not settle")
    }

    private static func scroll(panel: NSWindow, at item: NSRect, region: NSRect, horizontal: Bool) async throws -> [String: Any] {
        guard let content = panel.contentView else { throw Rejected("Missing native panel content") }
        let point = NSPoint(x: item.midX, y: item.midY)
        guard region.contains(point), panel.frame.contains(point),
              let view = content.hitTest(content.convert(panel.convertPoint(fromScreen: point), from: nil)) else {
            throw Rejected("Wheel point failed native hit testing")
        }
        var ancestor: NSView? = view
        while ancestor != nil && !(ancestor is NSScrollView) { ancestor = ancestor?.superview }
        guard let scroll = ancestor as? NSScrollView, let document = scroll.documentView else { throw Rejected("No scroll view for the target") }
        let clip = scroll.contentView, viewport = panel.convertToScreen(clip.convert(clip.bounds, to: nil))
        guard region.insetBy(dx: -3, dy: -3).contains(viewport),
              (horizontal ? document.bounds.width - clip.bounds.width : document.bounds.height - clip.bounds.height) > 1 else {
            throw Rejected("The hit target is outside the intended overflowing viewport")
        }
        let origin = clip.bounds.origin
        let distance = Int32(max(30, min(horizontal ? viewport.width : viewport.height,
                                          horizontal ? item.width : item.height) * 0.85))
        for direction: Int32 in [-1, 1] {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                      wheel1: horizontal ? 0 : direction * distance,
                                      wheel2: horizontal ? direction * distance : 0, wheel3: 0) else {
                throw Rejected("Wheel event unavailable")
            }
            event.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
            guard let wheel = NSEvent(cgEvent: event) else { throw Rejected("Wheel conversion failed") }
            view.scrollWheel(with: wheel)
            try await Task.sleep(for: .milliseconds(150))
            let changed = clip.bounds.origin
            if abs(horizontal ? changed.x - origin.x : changed.y - origin.y) > 1 { break }
        }
        let after = clip.bounds.origin
        guard abs(horizontal ? after.x - origin.x : after.y - origin.y) > 1 else { throw Rejected("Intended viewport did not move") }
        return ["before": NSStringFromPoint(origin), "after": NSStringFromPoint(after), "viewport": NSStringFromRect(viewport)]
    }
}
#endif
