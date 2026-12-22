#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import AVFoundation
import CryptoKit
import Foundation
import NearpaneCore
import NearpaneUI
import RiftletCore
import RiftletCapture
import SaytileKit

/// Full-desktop visual evidence is admitted only on a disposable CI desktop.
/// A local candidate may capture its own panel with the real system backdrop,
/// but never persists a full user desktop through this entry point.
@MainActor enum SidebarDesktopAcceptance {
    private struct Documents: Decodable {
        struct Window: Decodable { let number: UInt32 }
        let pid: Int32
        let executable: String
        let windows: [Window]
    }
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func prepareAssets(_ session: NativeAcceptanceSession) async throws {
        guard ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_DESKTOP_VISUAL"] == session.directory.lastPathComponent else {
            throw Failure("Visual fixture identity mismatch.")
        }
        if ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] == session.directory.lastPathComponent {
            guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else { throw Failure("CI desktop required.") }
            try await prepareVoiceFixture(session)
            return
        }
        let documents = try JSONDecoder().decode(Documents.self,
            from: Data(contentsOf: session.directory.appendingPathComponent("visual-documents/windows.json")))
        let process = try OrdinaryProcessImage.read(documents.pid)
        guard process.executable.path == documents.executable,
              NSRunningApplication(processIdentifier: documents.pid)?.bundleIdentifier == "com.holdsnow.visualdocuments" else {
            throw Failure("Document fixture identity mismatch.")
        }
        let library = session.support.appendingPathComponent("Riftlet")
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        let importer = PrivateAssetImporter(privateRoot: library, store: store)
        let assets = session.directory.appendingPathComponent("visual-document-captures")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        for (index, document) in documents.windows.prefix(3).enumerated() {
            let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, document.number) as? [[String: Any]] ?? []
            guard rows.count == 1, rows.first?[kCGWindowOwnerPID as String] as? Int32 == documents.pid else {
                throw Failure("The exact document window disappeared.")
            }
            let target = assets.appendingPathComponent("document-\(index + 1).png")
            try capture(arguments: ["-x", "-o", "-l", String(document.number), target.path], target: target)
            try await importer.importFile(at: target, origin: .synthetic)
        }
        try await prepareVoiceFixture(session)
    }

    private static func prepareVoiceFixture(_ session: NativeAcceptanceSession) async throws {
        let directory = session.support.appendingPathComponent("Nearpane/Voice")
        let voice = try SaytileStore(directory: directory)
        do {
            let input = directory.appendingPathComponent("synthetic-visual-input.wav")
            // The existing Saytile capture tests use this 120/660 Hz signal.
            // The public fixture ingress runs VAD → PCMJournal → SQLite with
            // recognition disabled; it never opens an input or output device.
            try autoreleasepool {
                guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false),
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3_200),
                      let samples = buffer.int16ChannelData?[0] else { throw Failure("Synthetic PCM allocation failed.") }
                buffer.frameLength = 3_200
                for index in 0..<3_200 {
                    let time = Double(index) / 16_000
                    samples[index] = Int16(10_000 * sin(2 * .pi * 120 * time) + 4_000 * sin(2 * .pi * 660 * time))
                }
                let file = try AVAudioFile(forWriting: input, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: false)
                try file.write(from: buffer)
            }
            _ = try await AudioDiagnostics.exerciseCaptureFixture(url: input, repetitions: 1, store: voice)
            let rows = try await voice.listRecordings()
            guard rows.count == 1, let record = rows.first else { throw Failure("Synthetic capture did not produce exactly one owned recording.") }
            let ticket = try await voice.beginRecognition(recordingID: record.id)
            guard try await voice.applyRecognition(ticket: ticket,
                text: "把这几个窗口放在一起。先核对布局，再把今天的想法整理下来。", isFinal: true) else {
                throw Failure("Synthetic transcript publication was rejected.")
            }
            try await voice.finishRecording(id: record.id)
            try await voice.finishRecognition(ticket: ticket)
            _ = try await AudioDiagnostics.recoverAudio(store: voice)
            guard let completed = try await voice.recording(id: record.id), !completed.isRecording,
                  completed.audioState == .available, completed.recognitionState == .completed else {
                throw Failure("Synthetic voice fixture failed actual audio recovery.")
            }
            let chunks = try await voice.audioChunks(recordingID: record.id)
            let audioFrames = chunks.reduce(Int64(0)) { $0 + $1.frames }
            guard audioFrames > 0 else { throw Failure("Synthetic voice fixture has no durable PCM frames.") }
            let metadata: [String: Any] = ["synthetic": true, "microphoneUsed": false, "recognizerUsed": false,
                "ingress": "AudioDiagnostics.exerciseCaptureFixture / VAD / PCMJournal / SQLite",
                "signal": "Saytile LocalModelRoutingTests 120/660 Hz test signal; 3200 input frames at 16000 Hz",
                "transcript": "Explicit sample text published through begin/apply/finishRecognition",
                "recordingID": record.id.uuidString, "audioFrames": audioFrames,
                "recoveryVerified": true, "recognitionState": "completed", "audioState": "available"]
            let output = session.directory.appendingPathComponent("desktop-visual")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys, .prettyPrinted])
                .write(to: output.appendingPathComponent("voice-fixture.json"), options: .atomic)
            try await voice.close()
        } catch { try? await voice.close(); throw error }
    }

    static func run(session: NativeAcceptanceSession, host: HostSession,
                    modules: EmbeddedModules, window: NSWindow) async throws {
        let fullDesktop = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
        guard let screen = SystemScreens.geometry().first, !fullDesktop || NSScreen.screens.count == 1 else {
            throw Failure("Full-desktop CI evidence requires one isolated display.")
        }
        let output = session.directory.appendingPathComponent("desktop-visual")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let voiceFixture = try JSONSerialization.jsonObject(with: Data(contentsOf: output.appendingPathComponent("voice-fixture.json")))
        let cohortDirectory = session.directory.appendingPathComponent("visual-documents")
        let native = try SidebarDesktopVerification(host: host, modules: modules, screen: screen,
            cohort: cohortDirectory.appendingPathComponent("windows.json"), support: session.support.appendingPathComponent("Nearpane"))
        defer { native.stop() }
        window.orderOut(nil)
        if ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_PRESSURE"] == session.directory.lastPathComponent {
            #if NEARPANE_LEGACY_FILES
            try await SidebarPressureAcceptance.run(native: native, session: session, host: host, modules: modules, output: output)
            return
            #else
            throw Failure("The requested legacy file-board pressure scenario requires the retired file board.")
            #endif
        }
        guard native.seedNotes() else { throw Failure("The isolated notebook fixture could not be saved.") }
        var pictures: [[String: Any]] = []
        var currentScene = "setup"
        var failureDiagnostics: [String: Any] = [:]
        let initialAppearance = NSApp.appearance
        defer { NSApp.appearance = initialAppearance }
        let full = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.memo, BuiltinCatalog.clock]
        let daily = Array(full.prefix(3))
        struct Scene {
            let name: String, count: Int, dark: Bool, edge: SurfaceEdge, modules: [String], lyrics: String
            var independentTasks = false
            var documentLayout = "natural"
            var documentCount: Int? = nil
            var groupMemberCounts: [Int]? = nil
            var checkCaptureMenu = false
            var checkGroupScroll = false
            var horizontalHeight: Double? = nil
            var lyricViewportHeight: CGFloat? = nil
            var activeModuleID: String? = nil
        }
        let scenes = [
            Scene(name: "01-daily-three-spaces-light", count: 3, dark: false, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "02-daily-three-spaces-dark", count: 3, dark: true, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "03-lightweight-tools", count: 0, dark: false, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "04-full-one-space", count: 1, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "04a-full-one-space-independent-tasks", count: 1, dark: false, edge: .right, modules: full, lyrics: "playing", independentTasks: true, activeModuleID: BuiltinCatalog.tasks),
            Scene(name: "05-full-three-spaces", count: 3, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "06-full-five-spaces", count: 5, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "07-full-eight-spaces", count: 8, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "08-full-dark", count: 3, dark: true, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "08a-full-dark-independent-tasks", count: 3, dark: true, edge: .right, modules: full, lyrics: "playing", independentTasks: true, activeModuleID: BuiltinCatalog.tasks),
            Scene(name: "09-horizontal-tools", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "09a-horizontal-paused-voice", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing", activeModuleID: BuiltinCatalog.voice),
            Scene(name: "09b-horizontal-independent-tasks", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing", independentTasks: true, activeModuleID: BuiltinCatalog.tasks),
            Scene(name: "10-horizontal-full", count: 3, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "11-horizontal-full-dark", count: 3, dark: true, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "11a-horizontal-full-dark-independent-tasks", count: 3, dark: true, edge: .bottom, modules: full, lyrics: "playing", independentTasks: true, activeModuleID: BuiltinCatalog.tasks),
            Scene(name: "12-lyrics-paused", count: 0, dark: false, edge: .right, modules: daily, lyrics: "paused"),
            Scene(name: "13-lyrics-no-lyrics", count: 0, dark: false, edge: .right, modules: daily, lyrics: "noLyrics"),
            Scene(name: "14-lyrics-no-song", count: 0, dark: false, edge: .right, modules: daily, lyrics: "exited"),
            Scene(name: "15-focused-window-light", count: 1, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "focused", documentCount: 1),
            Scene(name: "16-focused-window-dark", count: 1, dark: true, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "focused", documentCount: 1),
            Scene(name: "17-paired-windows-light", count: 2, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "paired", documentCount: 2),
            Scene(name: "18-group-single-work-area", count: 1, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "group-focused", groupMemberCounts: [1]),
            Scene(name: "19-group-two-halves-light", count: 1, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "group-halves", groupMemberCounts: [2]),
            Scene(name: "20-group-two-halves-dark", count: 1, dark: true, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "group-halves", groupMemberCounts: [2]),
            Scene(name: "21-group-horizontal-dark", count: 3, dark: true, edge: .bottom, modules: full, lyrics: "playing",
                  documentLayout: "group-halves", groupMemberCounts: [2, 1, 1], checkCaptureMenu: true),
            Scene(name: "22-group-manual-proportions", count: 1, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "group-unequal", groupMemberCounts: [2]),
            Scene(name: "23-group-overlapping-windows", count: 1, dark: true, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "group-overlap", groupMemberCounts: [2]),
            Scene(name: "24-group-three-windows", count: 1, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "group-tiles", groupMemberCounts: [3]),
            Scene(name: "25-group-four-windows", count: 1, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "group-tiles", groupMemberCounts: [4]),
            Scene(name: "26-dynamic-tools-before", count: 0, dark: false, edge: .right, modules: full, lyrics: "playing",
                  documentLayout: "group-focused", groupMemberCounts: []),
            Scene(name: "27-dynamic-three-groups", count: 3, dark: false, edge: .right, modules: full, lyrics: "playing",
                  documentLayout: "group-halves", groupMemberCounts: [1, 2, 2]),
            Scene(name: "28-dynamic-eight-groups", count: 8, dark: false, edge: .right, modules: full, lyrics: "playing",
                  documentLayout: "group-focused", groupMemberCounts: Array(repeating: 1, count: 8),
                  checkCaptureMenu: true, checkGroupScroll: true),
            Scene(name: "28a-dynamic-three-after-scroll", count: 3, dark: false, edge: .right, modules: full, lyrics: "playing",
                  documentLayout: "group-halves", groupMemberCounts: [1, 2, 2]),
            Scene(name: "29-dynamic-tools-restored", count: 0, dark: false, edge: .right, modules: full, lyrics: "playing",
                  documentLayout: "group-focused", groupMemberCounts: []),
            Scene(name: "30-dynamic-three-returned", count: 3, dark: false, edge: .right, modules: full, lyrics: "playing",
                  documentLayout: "group-halves", groupMemberCounts: [1, 2, 2]),
            Scene(name: "31-horizontal-minimum-lyrics", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing",
                  horizontalHeight: 160, lyricViewportHeight: 160)
        ]
        func writeReceipt(_ status: String, error: String? = nil) {
            var receipt: [String: Any] = ["schema": 2, "status": status, "screenshots": pictures,
                "platform": ProcessInfo.processInfo.operatingSystemVersionString,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "display": ["width": screen.frame.width, "height": screen.frame.height, "scale": screen.backingScale],
                "fullDesktopCaptured": fullDesktop,
                "reducesTransparency": NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                "increasesContrast": NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
                "pixels": "Raw WindowServer captures; no image retouching or cacheDisplay fallback",
                "materials": "Production per-panel behind-window native material, real desktop backdrop, app-only appearance override",
                "content": "Separately signed native AppKit document fixture; original sample text; actual captured window pixels",
                "voice": "Real VoiceModule/store/VoiceSurface using the existing VoiceInput injection seam; explicitly simulated capture, no microphone or AudioController",
                "voiceFixture": voiceFixture,
                "lastDocumentHandshake": native.metrics["documentHandshake"] ?? [:],
                "lastRenderReadiness": native.metrics["renderReadiness"] ?? [:],
                "qualification": "Visual composition only; playback snapshots and explicit DEBUG workgroup mappings are fixtures; actual native document pixels; no native membership or foreign-window Spaces dispatch qualification",
                "systemSettingsChanged": false]
            if let error { receipt["error"] = error }
            if !failureDiagnostics.isEmpty { receipt["failureDiagnostics"] = failureDiagnostics }
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys, .prettyPrinted]) {
                try? data.write(to: output.appendingPathComponent("native-desktop-visual-receipt.json"), options: .atomic)
            }
        }
        do {
            var independentTasks = false
            for scene in scenes {
                currentScene = scene.name
                // The notebook and tasks are separate boards. Seed the task
                // domain only for the scenes that enable its own board.
                if scene.independentTasks != independentTasks {
                    guard native.seedNotes(includingTasks: scene.independentTasks) else {
                        throw Failure("The isolated task board fixture could not be saved.")
                    }
                    independentTasks = scene.independentTasks
                }
                let records = modules.quickNotesVerificationState.records
                guard records.contains(where: { $0.kind == "note" && !$0.body.isEmpty }),
                      records.contains(where: { $0.kind == "task" }) == scene.independentTasks else {
                    throw Failure("The visual fixture did not contain its declared separate notebook and task content.")
                }
                NSApp.appearance = NSAppearance(named: scene.dark ? .darkAqua : .aqua)
                var settings: [String: Any] = ["edge": scene.edge.rawValue, "dark": scene.dark,
                    "count": scene.groupMemberCounts.map { max(1, $0.reduce(0, +)) } ?? scene.documentCount ?? max(3, scene.count),
                    "layout": scene.documentLayout]
                if let groups = scene.groupMemberCounts { settings["groupSizes"] = groups }
                let commandUptime = ProcessInfo.processInfo.systemUptime
                try JSONSerialization.data(withJSONObject: settings, options: .sortedKeys)
                    .write(to: cohortDirectory.appendingPathComponent("command.json"), options: .atomic)
                let enabled = Set(scene.modules + (scene.independentTasks ? [BuiltinCatalog.tasks] : [])
                    + (scene.count > 0 ? [BuiltinCatalog.desktop] : []))
                for preference in host.registry.preferences where preference.enabled != enabled.contains(preference.id) {
                    await host.handle(.setEnabled(preference.id, enabled.contains(preference.id)))
                }
                guard host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.tasks && $0.enabled }) == scene.independentTasks else {
                    throw Failure("The independent task board did not follow the requested scene state.")
                }
                for module in full + [BuiltinCatalog.tasks, BuiltinCatalog.desktop] { _ = await host.moveModule(module, before: nil) }
                await modules.voice.waitForTransition()
                let activeVoice = scene.name != "09a-horizontal-paused-voice"
                guard await modules.setDesktopVisualVoice(active: activeVoice) else {
                    throw Failure("The strictly scoped, non-microphone voice fixture was unavailable.")
                }
                if scene.name == "26-dynamic-tools-before" {
                    // Compare the same tool content across the group sequence.
                    // The ordinary 120s screenshot lifetime can expire halfway
                    // through this gallery; expiry is exercised by V2.3.
                    // Use the existing setting only in this disposable profile.
                    modules.tray.setScreenshotDisplaySeconds(600)
                    guard modules.tray.screenshotDisplaySeconds == 600 else {
                        throw Failure("The isolated gallery screenshot display setting was not saved.")
                    }
                }
                _ = modules.installLyricsVerificationState(scene.lyrics)
                let selectedModuleID = scene.activeModuleID ?? (scene.count > 0 ? BuiltinCatalog.desktop : BuiltinCatalog.lyrics)
                let displayedSpaceCount = selectedModuleID == BuiltinCatalog.desktop ? scene.count : 0
                let documentCount = scene.groupMemberCounts.map { max(1, $0.reduce(0, +)) }
                    ?? scene.documentCount ?? max(3, scene.count)
                // Only the selected workspace changes. The document command,
                // original window identities and running modules stay intact.
                func presentDomain(_ id: String, requestedAt: TimeInterval) async throws {
                    let showsSpaces = id == BuiltinCatalog.desktop
                    try await native.present(edge: scene.edge, spaceCount: showsSpaces ? scene.count : 0, dark: scene.dark,
                        documentLayout: scene.documentLayout, groupMemberCounts: showsSpaces ? scene.groupMemberCounts : nil,
                        documentCount: documentCount, commandUptime: requestedAt,
                        horizontalHeight: scene.horizontalHeight, activeModuleID: id,
                        documentGroupMemberCounts: showsSpaces ? nil : scene.groupMemberCounts)
                }
                try await presentDomain(selectedModuleID, requestedAt: commandUptime)
                guard let panel = native.controller.window else { throw Failure("Native edge panel unavailable.") }
                func restoreSelectedDomain(capture: [String: Any], layout: [String: Any], frame: NSRect) async throws -> [String: Any] {
                    try await presentDomain(selectedModuleID, requestedAt: ProcessInfo.processInfo.systemUptime)
                    let restoredCapture = try native.validateCaptureState()
                    let restoredLayout = native.layoutMetrics
                    guard native.controller.window === panel, panel.frame == frame,
                          let originalWindows = capture["physicalWindows"] as? [[String: Any]],
                          let restoredWindows = restoredCapture["physicalWindows"] as? [[String: Any]],
                          try JSONSerialization.data(withJSONObject: originalWindows, options: .sortedKeys)
                            == JSONSerialization.data(withJSONObject: restoredWindows, options: .sortedKeys),
                          restoredLayout["panelFitPassed"] as? Bool == true,
                          restoredLayout["groupCardSizePassed"] as? Bool == true else {
                        throw Failure("Returning to the selected domain changed its native panel, original document identities or geometry.")
                    }
                    if selectedModuleID == BuiltinCatalog.desktop {
                        guard let before = layout["nativeGroupCardFrames"] as? [String: [String: Double]],
                              let after = restoredLayout["nativeGroupCardFrames"] as? [String: [String: Double]],
                              before == after else {
                            throw Failure("Returning to Spaces did not restore its native group-card geometry.")
                        }
                    }
                    return ["passed": true, "selectedModuleID": selectedModuleID,
                        "sameNativePanel": true, "originalWindowIdentitiesAndGeometryPreserved": true,
                        "selectedDomainGeometryRestored": true,
                        "captureBoundary": ["before": capture, "after": restoredCapture],
                        "restoredGallery": native.metrics, "restoredLayout": restoredLayout]
                }
                panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
                var productionReaderOrder: [String: Any]?
                if scene.name == "23-group-overlapping-windows" {
                    productionReaderOrder = try await native.verifyPackagedReaderOrder()
                }
                let beforeCapture = try native.validateCaptureState()
                let panelURL = output.appendingPathComponent(scene.name + "-sidebar.png")
                try capture(arguments: ["-x", "-o", "-l", String(panel.windowNumber), panelURL.path], target: panelURL)
                var result = try imageReceipt(panelURL)
                result["scene"] = scene.name; result["spaceCount"] = displayedSpaceCount; result["edge"] = scene.edge.rawValue
                result["selectedModuleID"] = selectedModuleID
                result["fixtureGroupCount"] = scene.count
                result["documentWindowCount"] = documentCount
                result["documentLayout"] = scene.documentLayout
                result["previewGrouping"] = displayedSpaceCount == 0
                    ? "Selected tool domain; original native document cohort retained without visible window cards"
                    : (scene.groupMemberCounts == nil
                        ? "Standalone window previews; paired document geometry is not a verified multi-window Space group"
                        : "Explicit visual fixture membership; one card per group through the production group canvas; native membership unknown; no dispatch qualification")
                result.merge(native.layoutMetrics) { _, observed in observed }
                result["appearance"] = panel.effectiveAppearance.name.rawValue
                result["voiceCaptureSimulated"] = true
                result["voiceFixtureState"] = activeVoice ? "speaking" : "paused"
                result["independentTaskBoard"] = scene.independentTasks
                result["trayVisibleIDs"] = modules.tray.visibleIDs.map(\.uuidString)
                result["trayRows"] = modules.tray.rowCount
                result["screenshotDisplaySeconds"] = modules.tray.screenshotDisplaySeconds.map { $0 as Any } ?? NSNull()
                result["notesFixtureSetup"] = "Continuous prose and independent task data in the isolated profile; actual native editing and task controls verified separately in Quick Notes"
                result["panelFrame"] = ["x": Double(panel.frame.minX), "y": Double(panel.frame.minY),
                                        "width": Double(panel.frame.width), "height": Double(panel.frame.height)]
                result["gallery"] = native.metrics
                if let productionReaderOrder { result["productionReaderOrder"] = productionReaderOrder }
                if fullDesktop {
                    let desktopURL = output.appendingPathComponent(scene.name + "-desktop.png")
                    try capture(arguments: ["-x", "-D", "1", desktopURL.path], target: desktopURL)
                    result["desktop"] = try imageReceipt(desktopURL)
                } else {
                    let contextURL = output.appendingPathComponent(scene.name + "-context.png")
                    let mainTop = NSScreen.screens.first?.frame.maxY ?? CGFloat(screen.frame.height)
                    let context = panel.frame.insetBy(dx: -8, dy: -8)
                        .intersection(NSRect(x: screen.frame.x, y: screen.frame.y,
                                             width: screen.frame.width, height: screen.frame.height)).integral
                    let rect = "\(Int(context.minX)),\(Int(mainTop - context.maxY)),\(Int(context.width)),\(Int(context.height))"
                    try capture(arguments: ["-x", "-R" + rect, contextURL.path], target: contextURL)
                    result["context"] = try imageReceipt(contextURL)
                }
                result["captureBoundary"] = ["passed": true, "before": beforeCapture,
                    "after": try native.validateCaptureState()]
                if let viewportHeight = scene.lyricViewportHeight {
                    let beforeLyrics = try native.validateCaptureState()
                    var lyrics = try await SidebarLyricsViewportAcceptance.verify(in: panel, modules: modules,
                        output: output, name: scene.name + "-lyrics-viewport", viewportHeight: viewportHeight)
                    lyrics["captureBoundary"] = ["passed": true, "before": beforeLyrics,
                        "after": try native.validateCaptureState()]
                    result["lyricsViewport"] = lyrics
                }
                if scene.checkCaptureMenu {
                    let originalCapture = try native.validateCaptureState()
                    let originalLayout = native.layoutMetrics, originalFrame = panel.frame
                    try await presentDomain(BuiltinCatalog.screenshots, requestedAt: ProcessInfo.processInfo.systemUptime)
                    let beforeMenu = try native.validateCaptureState()
                    var menu = try await verifyCaptureMenu(in: panel, modules: modules,
                        output: output, name: scene.name + "-capture-menu")
                    menu["captureBoundary"] = ["passed": true, "before": beforeMenu,
                        "after": try native.validateCaptureState()]
                    menu["selectedModuleID"] = BuiltinCatalog.screenshots
                    menu["domainReturn"] = try await restoreSelectedDomain(capture: originalCapture,
                        layout: originalLayout, frame: originalFrame)
                    result["captureMenu"] = menu
                }
                if scene.checkGroupScroll {
                    let originalCapture = try native.validateCaptureState()
                    let originalLayout = native.layoutMetrics, originalFrame = panel.frame
                    try await presentDomain(BuiltinCatalog.lyrics, requestedAt: ProcessInfo.processInfo.systemUptime)
                    let beforeLyricsCapture = try native.validateCaptureState()
                    var lyrics = try await SidebarLyricsViewportAcceptance.verify(in: panel, modules: modules,
                        output: output, name: scene.name + "-lyrics-viewport")
                    lyrics["captureBoundary"] = ["passed": true, "before": beforeLyricsCapture,
                        "after": try native.validateCaptureState()]
                    lyrics["selectedModuleID"] = BuiltinCatalog.lyrics
                    // Compare the Spaces geometry before leaving and after
                    // returning. Each domain keeps its own natural panel extent.
                    lyrics["domainReturn"] = try await restoreSelectedDomain(capture: originalCapture,
                        layout: originalLayout, frame: originalFrame)
                    lyrics["groupFramesBefore"] = originalLayout["nativeGroupCardFrames"]
                    lyrics["groupFramesAfter"] = native.layoutMetrics["nativeGroupCardFrames"]
                    lyrics["nativeGroupFramesRestored"] = true
                    result["lyricsViewport"] = lyrics
                    result["groupScroll"] = try await native.exerciseGroupScroll()
                    let beforeScrollCapture = try native.validateCaptureState()
                    let scrollURL = output.appendingPathComponent(scene.name + "-scrolled-sidebar.png")
                    try capture(arguments: ["-x", "-o", "-l", String(panel.windowNumber), scrollURL.path], target: scrollURL)
                    result["scrolledSidebar"] = try imageReceipt(scrollURL)
                    result["scrolledCaptureBoundary"] = ["passed": true, "before": beforeScrollCapture,
                        "after": try native.validateCaptureState()]
                }
                pictures.append(result)
                writeReceipt("RUNNING")
            }
            guard let before = pictures.first(where: { $0["scene"] as? String == "26-dynamic-tools-before" }),
                  let restored = pictures.first(where: { $0["scene"] as? String == "29-dynamic-tools-restored" }),
                  let beforeFrame = before["panelFrame"] as? [String: Double],
                  let restoredFrame = restored["panelFrame"] as? [String: Double],
                  beforeFrame == restoredFrame else {
                throw Failure("Returning to the same lyric domain after the 0 → 3 → 8 → 0 group sequence did not restore its native panel extent.")
            }
            let groupScenes = ["27-dynamic-three-groups", "28a-dynamic-three-after-scroll", "30-dynamic-three-returned"].compactMap { name in
                pictures.first(where: { $0["scene"] as? String == name })
            }
            let groupFrames = groupScenes.compactMap { $0["nativeGroupCardFrames"] as? [String: [String: Double]] }
            let groupScrolls = groupScenes.compactMap { $0["nativeGroupScroll"] as? [String: Any] }
            let documentFrames = groupScrolls.compactMap { $0["cardFramesInDocument"] as? [String: [String: Double]] }
            let documentBounds = groupScrolls.compactMap { $0["documentBounds"] as? [String: Double] }
            let viewports = groupScrolls.compactMap { $0["viewportBounds"] as? [String: Double] }
            let selectedGroups = groupScrolls.compactMap { $0["selectedGroups"] as? [String] }
            guard groupScenes.count == 3, groupFrames.count == 3, groupScrolls.count == 3,
                  documentFrames.count == 3, documentBounds.count == 3, viewports.count == 3, selectedGroups.count == 3,
                  groupFrames[0] == groupFrames[2],
                  documentFrames.dropFirst().allSatisfy({ $0 == documentFrames[0] }),
                  documentBounds.dropFirst().allSatisfy({ $0 == documentBounds[0] }),
                  viewports.dropFirst().allSatisfy({ $0["width"] == viewports[0]["width"] && $0["height"] == viewports[0]["height"] }),
                  selectedGroups.dropFirst().allSatisfy({ $0 == selectedGroups[0] }),
                  groupScrolls.allSatisfy({ $0["originInBounds"] as? Bool == true }) else {
                throw Failure("Reducing or reintroducing groups changed content geometry, selection, valid scroll bounds or the rebuilt panel's card frames.")
            }
            guard let eight = pictures.first(where: { $0["scene"] as? String == "28-dynamic-eight-groups" }),
                  let wheel = eight["groupScroll"] as? [String: Any], let afterWheel = wheel["nativeAfter"] as? [String: Any],
                  let originalOrigin = afterWheel["origin"] as? [String: Double],
                  let reducedOrigin = groupScrolls[1]["origin"] as? [String: Double],
                  let range = groupScrolls[1]["originRange"] as? [String: Double],
                  let x = originalOrigin["x"], let y = originalOrigin["y"],
                  let minX = range["minX"], let maxX = range["maxX"], let minY = range["minY"], let maxY = range["maxY"],
                  reducedOrigin == ["x": min(maxX, max(minX, x)), "y": min(maxY, max(minY, y))] else {
                throw Failure("Shrinking the group list did not clamp the user's native scroll position to the new legal extent.")
            }
            try JSONSerialization.data(withJSONObject: ["passed": true, "sequence": [0, 3, 8, 3, 0, 3],
                "threeGroupContentFramesPreserved": true, "rebuiltGroupNativeFramesRestored": true,
                "reducedGroupScrollClamped": true, "userScrollPositionPreserved": true,
                "threeGroupScrollStates": groupScrolls, "restoredGroupFrames": groupFrames[0],
                "initialPanelFrame": beforeFrame, "restoredPanelFrame": restoredFrame,
                "nativePanelFramesCompared": true, "modulePreviewWindowsCreated": false,
                "scope": "Dual-surface selection with the original document cohort; matching-domain native geometry and legal scroll clamping; absolute frame restoration after removal/recreation; explicit visual groups, no engine scheduling assertion or forced scroll reset"],
                options: [.sortedKeys, .prettyPrinted])
                .write(to: output.appendingPathComponent("dynamic-group-layout.json"), options: .atomic)
            writeReceipt("PASS")
        } catch {
            // Preserve the rejected state for diagnosis without admitting it as
            // a passing scene. These raw screenshots may contain transitional
            // or missing pixels; they never count as accepted scene evidence.
            failureDiagnostics = ["passed": false, "scene": currentScene,
                "gallery": native.metrics, "layout": native.layoutMetrics,
                "scope": "Rejected native state, for diagnosis only; not accepted screenshot evidence"]
            if let panel = native.controller.window, panel.isVisible {
                let target = output.appendingPathComponent("failed-" + currentScene + "-sidebar.png")
                do {
                    try capture(arguments: ["-x", "-o", "-l", String(panel.windowNumber), target.path], target: target)
                    failureDiagnostics["sidebar"] = try imageReceipt(target)
                } catch { failureDiagnostics["sidebarCaptureError"] = error.localizedDescription }
            }
            if fullDesktop {
                let target = output.appendingPathComponent("failed-" + currentScene + "-desktop.png")
                do {
                    try capture(arguments: ["-x", "-D", "1", target.path], target: target)
                    failureDiagnostics["desktop"] = try imageReceipt(target)
                } catch { failureDiagnostics["desktopCaptureError"] = error.localizedDescription }
            }
            writeReceipt("FAIL", error: error.localizedDescription)
            throw error
        }
    }

    private static func verifyCaptureMenu(in panel: NSWindow, modules: EmbeddedModules,
                                          output: URL, name: String) async throws -> [String: Any] {
        // The 0.0.19 camera selector starts the session. Mode buttons
        // exist only after that press replaces the ordinary button board.
        let entry = "nearpane-domain-" + BuiltinCatalog.screenshots
        let expected = modules.tray.defaultCapture
        guard !modules.tray.captureSessionActive,
              try await UnifiedWorkbenchAcceptance.press(entry, in: panel, diagnostics: output) else {
            throw Failure("The idle camera selector did not receive the capture request.")
        }
        defer { modules.tray.endBoardCapture() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while modules.tray.captureSelection == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let selection = modules.tray.captureSelection, selection == expected else {
            throw Failure("The camera selector did not start its configured default session.")
        }
        let active = String(describing: selection)
        let identifiers = ["window", "region", "fullScreen"].map {
            $0 == active ? "tray-capture-cancel" : "tray-capture-mode-" + $0
        }
        guard try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls(identifiers, in: panel,
                  diagnostics: output, name: name + "-controls") else {
            throw Failure("The in-board capture choices are not all visible and operable.")
        }
        let frames = identifiers.compactMap { UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: panel) }
        let valid = frames.count == identifiers.count && frames.allSatisfy { $0.width >= 24 && $0.height >= 26 }
            && frames.indices.allSatisfy { first in
                frames.indices.filter { $0 > first }.allSatisfy { second in
                    frames[first].insetBy(dx: 0.5, dy: 0.5).intersection(frames[second].insetBy(dx: 0.5, dy: 0.5)).isEmpty
                }
            }
        guard valid else { throw Failure("Capture choices overlap or fall below their usable in-board hit size.") }
        let url = output.appendingPathComponent(name + "-sidebar.png")
        try capture(arguments: ["-x", "-o", "-l", String(panel.windowNumber), url.path], target: url)
        let result: [String: Any] = ["passed": true, "controls": zip(identifiers, frames).map {
            ["identifier": $0.0, "frame": NSStringFromRect($0.1)]
        }, "screenshot": try imageReceipt(url), "captureInvoked": modules.tray.captureSelection != nil,
            "scope": "Actual native AX button action and observed nonoverlapping control frames in the same board"]
        guard try await UnifiedWorkbenchAcceptance.press("tray-capture-cancel", in: panel, diagnostics: output),
              !modules.tray.captureSessionActive && modules.tray.captureSelection == nil else {
            throw Failure("The camera cancellation control did not end its own session.")
        }
        return result
    }

    /// Optional failure diagnostics for another isolated native acceptance path.
    /// This uses WindowServer pixels, without requiring a surviving Host panel.
    static func captureDisplay(_ display: CGDirectDisplayID, name: String, to output: URL) throws -> [String: Any] {
        let bounds = CGDisplayBounds(display).integral
        guard display != kCGNullDirectDisplay, !bounds.isEmpty, !bounds.isInfinite else {
            throw Failure("The diagnostic display is unavailable.")
        }
        let url = output.appendingPathComponent(name + ".png")
        let region = "\(Int(bounds.minX)),\(Int(bounds.minY)),\(Int(bounds.width)),\(Int(bounds.height))"
        try capture(arguments: ["-x", "-R" + region, url.path], target: url)
        var receipt = try imageReceipt(url)
        receipt["method"] = "WindowServer screenshot of the actual display"
        receipt["displayID"] = display; receipt["bounds"] = NSStringFromRect(bounds)
        return receipt
    }

    private static func capture(arguments: [String], target: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: target.path) else {
            throw Failure("WindowServer capture unavailable. No substitute image was generated.")
        }
    }

    private static func imageReceipt(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard let image = NSBitmapImageRep(data: data), image.pixelsWide > 20, image.pixelsHigh > 20 else {
            throw Failure("Invalid native screenshot.")
        }
        return ["file": url.lastPathComponent, "pixelsWide": image.pixelsWide, "pixelsHigh": image.pixelsHigh,
                "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()]
    }
}
#endif
