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
        let studyIdentity = ProcessInfo.processInfo.environment["NEARPANE_WORKSPACE_STUDY"]
        guard studyIdentity == nil || studyIdentity == session.directory.lastPathComponent else {
            throw Failure("Workspace study fixture identity mismatch.")
        }
        let workspaceStudy = studyIdentity != nil
        let motionIdentity = ProcessInfo.processInfo.environment["NEARPANE_WORKSPACE_MOTION_STUDY"]
        guard motionIdentity == nil || motionIdentity == session.directory.lastPathComponent else {
            throw Failure("Workspace motion fixture identity mismatch.")
        }
        let motionStudy = motionIdentity != nil
        var motionReceipts: [[String: Any]] = []
        guard let screen = SystemScreens.geometry().first, !fullDesktop || NSScreen.screens.count == 1 else {
            throw Failure("Full-desktop CI evidence requires one isolated display.")
        }
        let output = session.directory.appendingPathComponent("desktop-visual")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let voiceFixture = try JSONSerialization.jsonObject(with: Data(contentsOf: output.appendingPathComponent("voice-fixture.json")))
        let cohortDirectory = session.directory.appendingPathComponent("visual-documents")
        let native = try SidebarDesktopVerification(host: host, modules: modules, screen: screen,
            cohort: cohortDirectory.appendingPathComponent("windows.json"), support: session.support.appendingPathComponent("Nearpane")) { identifier, panel in
                if identifier == camera {
                    // Only the explicit control gallery keeps a live selector.
                    // The regular gallery photographs the idle image workspace
                    // after entering it and exiting via the real cover.
                    try await startAndExitCamera(in: panel, modules: modules, output: output)
                    return true
                }
                return try await UnifiedWorkbenchAcceptance.press(identifier, in: panel, diagnostics: output)
            }
        defer { native.stop() }
        window.orderOut(nil)
        let noteBody = workspaceStudy
            ? (1...24).map { "观察 \($0)：记录桌面上的想法，继续阅读和编辑同一份长笔记。" }.joined(separator: "\n")
            : "让工作留一点呼吸的空间。"
        guard native.seedNotes(body: noteBody) else { throw Failure("The isolated notebook fixture could not be saved.") }
        if workspaceStudy {
            // Preserve the same three imported images throughout this short
            // measurement run; expiry is verified by its own acceptance tool.
            modules.tray.setScreenshotDisplaySeconds(600)
            guard modules.tray.screenshotDisplaySeconds == 600 else {
                throw Failure("The isolated study screenshot lifetime was not saved.")
            }
        }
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
            var selectedTool: String? = nil

            var domain: String {
                if let selectedTool { return selectedTool }
                if count > 0 { return BuiltinCatalog.desktop }
                if independentTasks { return BuiltinCatalog.tasks }
                if edge.isHorizontal { return BuiltinCatalog.voice }
                if lyrics != "playing" { return BuiltinCatalog.lyrics }
                return BuiltinCatalog.screenshots
            }
        }
        var scenes = [
            Scene(name: "01-daily-three-spaces-light", count: 3, dark: false, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "02-daily-three-spaces-dark", count: 3, dark: true, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "03-lightweight-tools", count: 0, dark: false, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "04-full-one-space", count: 1, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "04a-full-one-space-independent-tasks", count: 1, dark: false, edge: .right, modules: full, lyrics: "playing", independentTasks: true),
            Scene(name: "05-full-three-spaces", count: 3, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "06-full-five-spaces", count: 5, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "07-full-eight-spaces", count: 8, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "08-full-dark", count: 3, dark: true, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "08a-full-dark-independent-tasks", count: 3, dark: true, edge: .right, modules: full, lyrics: "playing", independentTasks: true),
            Scene(name: "09-horizontal-tools", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "09a-horizontal-paused-voice", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "09b-horizontal-independent-tasks", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing", independentTasks: true),
            Scene(name: "10-horizontal-full", count: 3, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "11-horizontal-full-dark", count: 3, dark: true, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "11a-horizontal-full-dark-independent-tasks", count: 3, dark: true, edge: .bottom, modules: full, lyrics: "playing", independentTasks: true),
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
                  documentLayout: "group-halves", groupMemberCounts: [1, 2, 2])
        ]
        if workspaceStudy {
            scenes = []
            for domain in [BuiltinCatalog.memo, BuiltinCatalog.screenshots] {
                let order = [domain] + full.filter { $0 != domain }
                for count in [1, 3, 5] {
                    for dark in [false, true] {
                        let name = "study-\(domain)-\(count)-" + (dark ? "dark" : "light")
                        scenes.append(Scene(name: name, count: 0, dark: dark, edge: .right,
                            modules: Array(order.prefix(count)), lyrics: "playing", selectedTool: domain))
                    }
                }
            }
        }
        if motionStudy {
            scenes = [.right, .top].flatMap { (edge: SurfaceEdge) in
                [false, true].map { dark in
                    Scene(name: "motion-\(edge.rawValue)-" + (dark ? "dark" : "light"),
                          count: 0, dark: dark, edge: edge,
                          modules: [BuiltinCatalog.memo, BuiltinCatalog.lyrics, BuiltinCatalog.clock],
                          lyrics: "paused", selectedTool: BuiltinCatalog.memo)
                }
            }
        }
        func writeReceipt(_ status: String, error: String? = nil) {
            var receipt: [String: Any] = ["schema": 2, "status": status, "screenshots": pictures,
                "study": workspaceStudy ? "workspace-area" : "desktop-gallery",
                "fixtureSession": session.directory.lastPathComponent,
                "platform": ProcessInfo.processInfo.operatingSystemVersionString,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "display": ["width": screen.frame.width, "height": screen.frame.height, "scale": screen.backingScale],
                "visibleDisplayFrame": ["x": screen.visibleFrame.x, "y": screen.visibleFrame.y,
                    "width": screen.visibleFrame.width, "height": screen.visibleFrame.height],
                "fullDesktopCaptured": fullDesktop,
                "reducesTransparency": NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                "increasesContrast": NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
                "reducesMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                "pixels": "Raw WindowServer captures; no image retouching or cacheDisplay fallback",
                "materials": "Production per-panel behind-window native material, real desktop backdrop, app-only appearance override",
                "content": "Separately signed native AppKit document fixture; original sample text; actual captured window pixels",
                "voice": "Real VoiceModule/store/VoiceSurface using the existing VoiceInput injection seam; explicitly simulated capture, no microphone or AudioController",
                "voiceFixture": voiceFixture,
                "lastDocumentHandshake": native.metrics["documentHandshake"] ?? [:],
                "lastRenderReadiness": native.metrics["renderReadiness"] ?? [:],
                "qualification": "Visual composition only; playback snapshots and explicit DEBUG workgroup mappings are fixtures; actual native document pixels; no native membership or foreign-window Spaces dispatch qualification",
                "systemSettingsChanged": false]
            if motionStudy { receipt["motionStudy"] = motionReceipts }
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
                if workspaceStudy {
                    guard records.filter({ $0.kind == "note" }).map(\.body) == [noteBody] else {
                        throw Failure("The long-note fixture changed within the workspace study.")
                    }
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
                let activeVoice = !workspaceStudy && scene.name != "09a-horizontal-paused-voice"
                if enabled.contains(BuiltinCatalog.voice) {
                    guard await modules.setDesktopVisualVoice(active: activeVoice) else {
                        throw Failure("The strictly scoped, non-microphone voice fixture was unavailable.")
                    }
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
                try await native.present(edge: scene.edge, spaceCount: scene.count, domain: scene.domain, dark: scene.dark,
                                         documentLayout: scene.documentLayout, groupMemberCounts: scene.groupMemberCounts,
                                         documentCount: scene.documentCount, commandUptime: commandUptime)
                guard let panel = native.controller.window else { throw Failure("Native edge panel unavailable.") }
                panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
                var productionReaderOrder: [String: Any]?
                if scene.name == "23-group-overlapping-windows" {
                    productionReaderOrder = try await native.verifyPackagedReaderOrder()
                }
                let beforeCapture = try native.validateCaptureState()
                if motionStudy {
                    var replay = try await ExperienceV24Acceptance.captureWorkspaceSwitches(in: panel, name: scene.name, to: output)
                    replay["scene"] = scene.name
                    replay["edge"] = scene.edge.rawValue
                    replay["appearance"] = panel.effectiveAppearance.name.rawValue
                    motionReceipts.append(replay)
                    guard native.seedNotes(body: noteBody) else { throw Failure("Could not reset the isolated notes sample.") }
                    continue
                }
                if workspaceStudy && scene.domain == BuiltinCatalog.screenshots {
                    guard modules.tray.visibleIDs.count == 3 else {
                        throw Failure("The study must retain the same three imported screenshot samples.")
                    }
                }
                let beforeMeasurement = workspaceStudy
                    ? try workspaceMeasurement(in: panel, domain: scene.domain, enabledModules: scene.modules)
                    : nil
                let panelURL = output.appendingPathComponent(scene.name + "-sidebar.png")
                try capture(arguments: ["-x", "-o", "-l", String(panel.windowNumber), panelURL.path], target: panelURL)
                var result = try imageReceipt(panelURL)
                result["scene"] = scene.name; result["spaceCount"] = scene.count; result["edge"] = scene.edge.rawValue
                result["documentLayout"] = scene.documentLayout
                result["previewGrouping"] = scene.groupMemberCounts == nil
                    ? "Standalone window previews; paired document geometry is not a verified multi-window Space group"
                    : "Explicit visual fixture membership; one card per group through the production group canvas; native membership unknown; no dispatch qualification"
                result.merge(native.layoutMetrics) { _, observed in observed }
                result["appearance"] = panel.effectiveAppearance.name.rawValue
                result["requestedAppearance"] = scene.dark ? "dark" : "light"
                result["voiceCaptureSimulated"] = true
                result["voiceFixtureState"] = enabled.contains(BuiltinCatalog.voice) ? (activeVoice ? "speaking" : "paused") : "disabled"
                result["independentTaskBoard"] = scene.independentTasks
                result["trayVisibleIDs"] = modules.tray.visibleIDs.map(\.uuidString)
                result["trayRows"] = modules.tray.imageRowCount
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
                if let beforeMeasurement {
                    let after = try workspaceMeasurement(in: panel, domain: scene.domain, enabledModules: scene.modules)
                    let beforeData = try JSONSerialization.data(withJSONObject: beforeMeasurement, options: .sortedKeys)
                    let afterData = try JSONSerialization.data(withJSONObject: after, options: .sortedKeys)
                    guard beforeData == afterData else {
                        throw Failure("Native workspace geometry or accessibility settings changed during its screenshot.")
                    }
                    result["workspaceMeasurement"] = beforeMeasurement
                    result["measurementStableAcrossCapture"] = true
                    result["noteFixtureLineCount"] = noteBody.components(separatedBy: "\n").count
                    result["noteFixtureSHA256"] = SHA256.hash(data: Data(noteBody.utf8)).map { String(format: "%02x", $0) }.joined()
                }
                if scene.count > 0 && (scene.independentTasks || scene.name == "04-full-one-space") {
                    let board = scene.independentTasks ? BuiltinCatalog.tasks : BuiltinCatalog.memo
                    result["writingBoard"] = try await native.visitTool(board, edge: scene.edge, spaceCount: scene.count) { tool in
                        let kind = scene.independentTasks ? "task" : "note"
                        guard let row = records.first(where: { $0.kind == kind }) else { throw Failure("Missing writing sample.") }
                        let identifier = scene.independentTasks ? "task-board-editor-" + row.id.uuidString : "quick-notes-editor"
                        guard UnifiedWorkbenchAcceptance.nativeTextEditor(identifier, in: tool)?.string == row.body else {
                            throw Failure("The chosen writing board did not show its original content: " + board)
                        }
                        let url = output.appendingPathComponent(scene.name + "-writing-board.png")
                        try capture(arguments: ["-x", "-o", "-l", String(tool.windowNumber), url.path], target: url)
                        return ["screenshot": try imageReceipt(url)]
                    }
                }
                if scene.checkCaptureMenu {
                    result["captureMenu"] = try await native.visitTool(BuiltinCatalog.screenshots,
                        edge: scene.edge, spaceCount: scene.count) { tool in
                        try await verifyCaptureMenu(in: tool, modules: modules,
                            output: output, name: scene.name + "-capture-menu")
                    }
                }
                if scene.checkGroupScroll {
                    let beforeLyrics = native.layoutMetrics
                    var lyrics = try await native.visitTool(BuiltinCatalog.lyrics,
                        edge: scene.edge, spaceCount: scene.count) { tool in
                        try await SidebarLyricsViewportAcceptance.verify(in: tool, modules: modules,
                            output: output, name: scene.name + "-lyrics-viewport")
                    }
                    let afterLyrics = native.layoutMetrics
                    guard let beforeCards = beforeLyrics["nativeGroupCardFrames"] as? [String: [String: Double]],
                          let afterCards = afterLyrics["nativeGroupCardFrames"] as? [String: [String: Double]],
                          beforeCards == afterCards,
                          afterLyrics["panelFitPassed"] as? Bool == true,
                          afterLyrics["groupCardSizePassed"] as? Bool == true else {
                        throw Failure("The lyric viewport check changed the native group frames or panel extent.")
                    }
                    lyrics["groupFramesBefore"] = beforeCards
                    lyrics["groupFramesAfter"] = afterCards
                    lyrics["nativeGroupFramesUnchanged"] = true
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
            if workspaceStudy {
                writeReceipt("PASS")
                return
            }
            if motionStudy {
                guard motionReceipts.count == 4,
                      motionReceipts.allSatisfy({ $0["notesFocusAndReadback"] as? Bool == true }) else {
                    throw Failure("At least one workspace switch or notes readback did not pass.")
                }
                writeReceipt("PASS")
                return
            }
            guard let before = pictures.first(where: { $0["scene"] as? String == "26-dynamic-tools-before" }),
                  let restored = pictures.first(where: { $0["scene"] as? String == "29-dynamic-tools-restored" }),
                  let beforeFrame = before["panelFrame"] as? [String: Double],
                  let restoredFrame = restored["panelFrame"] as? [String: Double],
                  beforeFrame == restoredFrame else {
                throw Failure("The 0 → 3 → 8 → 0 group sequence did not restore the native tool panel extent.")
            }
            let groupFrames = ["27-dynamic-three-groups", "28a-dynamic-three-after-scroll", "30-dynamic-three-returned"].compactMap { name in
                pictures.first(where: { $0["scene"] as? String == name })?["nativeGroupCardFrames"] as? [String: [String: Double]]
            }
            guard groupFrames.count == 3, groupFrames.dropFirst().allSatisfy({ $0 == groupFrames[0] }) else {
                throw Failure("Reducing or reintroducing groups left a stale native scroll offset or changed the group card frames.")
            }
            try JSONSerialization.data(withJSONObject: ["passed": true, "sequence": [0, 3, 8, 3, 0, 3],
                "threeGroupNativeFramesRestored": true, "restoredGroupFrames": groupFrames[0],
                "initialPanelFrame": beforeFrame, "restoredPanelFrame": restoredFrame,
                "nativePanelFramesCompared": true, "modulePreviewWindowsCreated": false,
                "scope": "Actual native frame/card-size/scroll observations; explicit visual workgroup fixture; no engine scheduling assertion"],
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

    private static var camera: String { "nearpane-domain-" + BuiltinCatalog.screenshots }

    /// Observe actual mounted native view/AX frames. No dimensions are taken
    /// from WorkbenchComposition, and no view is moved to fit an expectation.
    private static func workspaceMeasurement(in panel: NSWindow, domain: String,
                                             enabledModules: [String]) throws -> [String: Any] {
        func frame(_ rect: NSRect) -> [String: Double] {
            ["x": Double(rect.minX), "y": Double(rect.minY),
             "width": Double(rect.width), "height": Double(rect.height)]
        }
        func shown(_ rect: NSRect) -> Bool {
            rect.minX.isFinite && rect.minY.isFinite && rect.width.isFinite && rect.height.isFinite
                && rect.width > 1 && rect.height > 1 && panel.frame.insetBy(dx: -1, dy: -1).contains(rect)
        }
        guard panel.isVisible,
              let workspace = UnifiedWorkbenchAcceptance.visibleDomainFrame(domain, in: panel),
              shown(workspace), let root = panel.contentView else {
            throw Failure("The study workspace has no independently observed native frame.")
        }
        let scroll: NSScrollView?
        if domain == BuiltinCatalog.memo {
            scroll = UnifiedWorkbenchAcceptance.nativeTextEditor("quick-notes-editor", in: panel)?.enclosingScrollView
        } else {
            var views = [root]
            var found: NSScrollView?
            while let view = views.popLast() {
                guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0 else { continue }
                views.append(contentsOf: view.subviews)
                if let candidate = view as? NSScrollView,
                   candidate.identifier?.rawValue == "nearpane-screenshot-scroll",
                   candidate.documentView is NSCollectionView {
                    found = candidate
                    break
                }
            }
            scroll = found
        }
        guard let scroll, scroll.window === panel, !scroll.isHiddenOrHasHiddenAncestor else {
            throw Failure("The selected board has no visible native content viewport.")
        }
        let clip = scroll.contentView
        let viewport = panel.convertToScreen(clip.convert(clip.visibleRect.intersection(clip.bounds), to: nil))
        guard shown(viewport) else { throw Failure("The native content viewport is clipped or unavailable.") }
        var entries: [[String: Any]] = []
        var entryBounds: NSRect?
        for module in enabledModules {
            guard let button = UnifiedWorkbenchAcceptance.nativeControlFrame("nearpane-domain-" + module, in: panel),
                  shown(button) else { throw Failure("The expected direct entry has no native control frame: " + module) }
            entries.append(["module": module, "frame": frame(button)])
            entryBounds = entryBounds.map { $0.union(button) } ?? button
        }
        guard let entryBounds else { throw Failure("The study has no observed direct entries.") }
        let boards = UnifiedWorkbenchAcceptance.nativeSemanticFrames(in: panel).filter {
            $0.identifier == "nearpane-domain-button-board"
        }.compactMap { $0.frame }
        let board = boards.first { candidate in
            let overlap = candidate.intersection(workspace)
            return shown(candidate) && candidate.insetBy(dx: -1, dy: -1).contains(entryBounds)
                && (overlap.isNull || overlap.width <= 1 || overlap.height <= 1)
        }
        return ["schema": 1, "domain": domain, "enabledModules": enabledModules,
            "contentKind": domain == BuiltinCatalog.memo ? "notebook" : "screenshots",
            "enabledEntryCount": entries.count, "panelFrame": frame(panel.frame),
            "workspaceFrame": frame(workspace), "contentViewportFrame": frame(viewport),
            "buttonBoardFrame": board.map { frame($0) as Any } ?? NSNull(),
            "buttonControlUnionFrame": frame(entryBounds), "entryFrames": entries,
            "buttonBoardObservation": board == nil ? "AX container unavailable; only actual control bounds are retained" : "Native AX container",
            "workspaceObservation": "Native AX workspace container, or existing mounted native viewport fallback",
            "contentViewportObservation": "Mounted NSScrollView contentView visibleRect in screen coordinates",
            "settings": "Default product dimensions and glass; right edge; automatic fit remains production behavior",
            "reduceTransparency": NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
            "increaseContrast": NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
            "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "scope": "Observed geometry and pixels only; no task completion, misclick, readability or compact-mode qualification"]
    }

    private static func startAndExitCamera(in panel: NSWindow, modules: EmbeddedModules, output: URL) async throws {
        let original = panel.windowNumber
        let saved = modules.tray.defaultCapture
        guard !modules.tray.captureSessionActive else { throw Failure("Unexpected active camera before domain entry.") }
        defer { modules.tray.endBoardCapture() }
        guard try await UnifiedWorkbenchAcceptance.press(camera, in: panel, diagnostics: output),
              try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls(["tray-capture-cancel"], in: panel,
                  diagnostics: output, name: "camera-entry-exit"),
              panel.windowNumber == original, modules.tray.captureSessionActive, modules.tray.captureSelection == saved,
              try await UnifiedWorkbenchAcceptance.press("tray-capture-cancel", in: panel, diagnostics: output),
              !modules.tray.captureSessionActive, modules.tray.captureSelection == nil,
              panel.windowNumber == original else {
            throw Failure("The native camera must start the saved mode and exit on its cover in the same panel.")
        }
        try await UnifiedWorkbenchAcceptance.waitForDomains([BuiltinCatalog.screenshots], in: panel)
    }

    private static func verifyCaptureMenu(in panel: NSWindow, modules: EmbeddedModules,
                                          output: URL, name: String) async throws -> [String: Any] {
        let modes = ["window", "region", "fullScreen"]
        let defaultMode = modules.tray.defaultCapture
        let original = panel.windowNumber
        let idleFrame = panel.frame
        let originals = modules.tray.visibleIDs
        guard !modules.tray.captureSessionActive, modules.tray.captureSelection == nil,
              try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls([camera],
                  in: panel, diagnostics: output, name: name + "-idle-controls"),
              let idleCameraFrame = UnifiedWorkbenchAcceptance.nativeControlFrame(camera, in: panel),
              UnifiedWorkbenchAcceptance.nativeControlFrame("tray-camera-entry", in: panel) == nil,
              modes.allSatisfy({ UnifiedWorkbenchAcceptance.nativeControlFrame("tray-capture-mode-" + $0, in: panel) == nil }) else {
            throw Failure("The idle image workspace must have just the camera in the selector.")
        }
        defer { modules.tray.endBoardCapture() }
        guard try await UnifiedWorkbenchAcceptance.press(camera, in: panel, diagnostics: output) else {
            throw Failure("The camera in the open screenshot workspace was not actionable.")
        }
        let active = String(describing: defaultMode)
        let identifiers = modes.map {
            $0 == active ? "tray-capture-cancel" : "tray-capture-mode-" + $0
        }
        guard try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls(identifiers, in: panel,
                  diagnostics: output, name: name + "-controls"),
              modules.tray.captureSessionActive, modules.tray.captureSelection == defaultMode,
              panel.windowNumber == original, panel.level == InteractiveScreenshotController.controlsWindowLevel,
              UnifiedWorkbenchAcceptance.nativeControlFrame(camera, in: panel) == nil,
              UnifiedWorkbenchAcceptance.nativeControlFrame("tray-capture-mode-" + active, in: panel) == nil else {
            throw Failure("The camera did not become three operable controls above the real selection overlay.")
        }
        try await UnifiedWorkbenchAcceptance.waitForDomains([BuiltinCatalog.screenshots], in: panel)
        let frames = identifiers.compactMap { UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: panel) }
        guard let slot = UnifiedWorkbenchAcceptance.captureSlotFrame(defaultMode, in: panel),
              panel.frame == idleFrame, frames.count == identifiers.count,
              abs(slot.minX - idleCameraFrame.minX) <= 1, abs(slot.minY - idleCameraFrame.minY) <= 1,
              abs(slot.width - idleCameraFrame.width) <= 1, abs(slot.height - idleCameraFrame.height) <= 1,
              frames.indices.allSatisfy({ first in
                  frames.indices.filter { $0 > first }.allSatisfy { second in
                      frames[first].insetBy(dx: 0.5, dy: 0.5).intersection(frames[second].insetBy(dx: 0.5, dy: 0.5)).isEmpty
                  }
              }) else {
            throw Failure("Capture controls must share the unchanged camera slot without overlapping or expanding the panel.")
        }
        let url = output.appendingPathComponent(name + "-sidebar.png")
        try capture(arguments: ["-x", "-o", "-l", String(panel.windowNumber), url.path], target: url)
        let result: [String: Any] = ["passed": true, "controls": zip(identifiers, frames).map {
            ["identifier": $0.0, "frame": NSStringFromRect($0.1)]
        }, "screenshot": try imageReceipt(url), "captureInvoked": modules.tray.captureSelection != nil,
            "windowNumber": original, "defaultMode": active,
            "idleCameraSlot": NSStringFromRect(idleCameraFrame), "activeCameraSlot": NSStringFromRect(slot),
            "scope": "Native camera action, three equal targets within the unchanged camera slot and exit cover in the same panel"]
        guard try await UnifiedWorkbenchAcceptance.press("tray-capture-cancel", in: panel, diagnostics: output),
              modules.tray.captureSelection == nil, !modules.tray.captureSessionActive,
              try await UnifiedWorkbenchAcceptance.visibleAccessibilityControls([camera], in: panel,
                  diagnostics: output, name: name + "-restored-camera") else {
            throw Failure("The visible cancel control did not end the screenshot session.")
        }
        try await UnifiedWorkbenchAcceptance.waitForDomains([BuiltinCatalog.screenshots], in: panel)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while panel.frame != idleFrame && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        guard panel.frame == idleFrame, panel.windowNumber == original, modules.tray.visibleIDs == originals,
              modules.tray.defaultCapture == defaultMode else {
            throw Failure("Camera cancellation changed the native workspace, original images or saved mode.")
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
