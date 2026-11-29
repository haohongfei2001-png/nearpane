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
        native.seedNotes()
        var pictures: [[String: Any]] = []
        let initialAppearance = NSApp.appearance
        defer { NSApp.appearance = initialAppearance }
        let full = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.memo, BuiltinCatalog.clock]
        let daily = Array(full.prefix(3))
        struct Scene {
            let name: String, count: Int, dark: Bool, edge: SurfaceEdge, modules: [String], lyrics: String
            var tasksExpanded = false
            var documentLayout = "natural"
            var documentCount: Int? = nil
        }
        let scenes = [
            Scene(name: "01-daily-three-spaces-light", count: 3, dark: false, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "02-daily-three-spaces-dark", count: 3, dark: true, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "03-lightweight-tools", count: 0, dark: false, edge: .right, modules: daily, lyrics: "playing"),
            Scene(name: "04-full-one-space", count: 1, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "04a-full-one-space-inline-tasks", count: 1, dark: false, edge: .right, modules: full, lyrics: "playing", tasksExpanded: true),
            Scene(name: "05-full-three-spaces", count: 3, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "06-full-five-spaces", count: 5, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "07-full-eight-spaces", count: 8, dark: false, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "08-full-dark", count: 3, dark: true, edge: .right, modules: full, lyrics: "playing"),
            Scene(name: "08a-full-dark-inline-tasks", count: 3, dark: true, edge: .right, modules: full, lyrics: "playing", tasksExpanded: true),
            Scene(name: "09-horizontal-tools", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "09a-horizontal-paused-voice", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "09b-horizontal-inline-tasks", count: 0, dark: false, edge: .bottom, modules: full, lyrics: "playing", tasksExpanded: true),
            Scene(name: "10-horizontal-full", count: 3, dark: false, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "11-horizontal-full-dark", count: 3, dark: true, edge: .bottom, modules: full, lyrics: "playing"),
            Scene(name: "11a-horizontal-full-dark-inline-tasks", count: 3, dark: true, edge: .bottom, modules: full, lyrics: "playing", tasksExpanded: true),
            Scene(name: "12-lyrics-paused", count: 0, dark: false, edge: .right, modules: daily, lyrics: "paused"),
            Scene(name: "13-lyrics-no-lyrics", count: 0, dark: false, edge: .right, modules: daily, lyrics: "noLyrics"),
            Scene(name: "14-lyrics-no-song", count: 0, dark: false, edge: .right, modules: daily, lyrics: "exited"),
            Scene(name: "15-focused-window-light", count: 1, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "focused", documentCount: 1),
            Scene(name: "16-focused-window-dark", count: 1, dark: true, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "focused", documentCount: 1),
            Scene(name: "17-paired-windows-light", count: 2, dark: false, edge: .right, modules: daily, lyrics: "playing",
                  documentLayout: "paired", documentCount: 2)
        ]
        func writeReceipt(_ status: String, error: String? = nil) {
            var receipt: [String: Any] = ["schema": 1, "status": status, "screenshots": pictures,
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
                "qualification": "Visual composition only; playback snapshots are fixtures; no foreign-window Spaces dispatch qualification",
                "systemSettingsChanged": false]
            if let error { receipt["error"] = error }
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys, .prettyPrinted]) {
                try? data.write(to: output.appendingPathComponent("native-desktop-visual-receipt.json"), options: .atomic)
            }
        }
        do {
            var tasksExpanded = false
            for scene in scenes {
                // Scene setup uses the retained real disclosure button. The
                // dedicated Notes suite separately checks its unassisted frame
                // growth, same-window editing and durable data transitions.
                if scene.tasksExpanded != tasksExpanded {
                    guard let retainedPanel = native.controller.window,
                          try await UnifiedWorkbenchAcceptance.press("quick-notes-toggle-tasks", in: retainedPanel, diagnostics: output) else {
                        throw Failure("The retained Notes board did not accept its native task disclosure action.")
                    }
                    tasksExpanded = scene.tasksExpanded
                }
                NSApp.appearance = NSAppearance(named: scene.dark ? .darkAqua : .aqua)
                let settings: [String: Any] = ["edge": scene.edge.rawValue, "dark": scene.dark,
                    "count": scene.documentCount ?? max(3, scene.count), "layout": scene.documentLayout]
                try JSONSerialization.data(withJSONObject: settings, options: .sortedKeys)
                    .write(to: cohortDirectory.appendingPathComponent("command.json"), options: .atomic)
                try await Task.sleep(for: .milliseconds(500))
                let enabled = Set(scene.modules + (scene.count > 0 ? [BuiltinCatalog.desktop] : []))
                for preference in host.registry.preferences where preference.enabled != enabled.contains(preference.id) {
                    host.handle(.setEnabled(preference.id, enabled.contains(preference.id)))
                }
                for module in full + [BuiltinCatalog.desktop] { _ = host.moveModule(module, before: nil) }
                await modules.voice.waitForTransition()
                let activeVoice = scene.name != "09a-horizontal-paused-voice"
                guard await modules.setDesktopVisualVoice(active: activeVoice) else {
                    throw Failure("The strictly scoped, non-microphone voice fixture was unavailable.")
                }
                _ = modules.installLyricsVerificationState(scene.lyrics)
                try await native.present(edge: scene.edge, spaceCount: scene.count, dark: scene.dark,
                                         documentLayout: scene.documentLayout)
                guard let panel = native.controller.window else { throw Failure("Native edge panel unavailable.") }
                panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
                let panelURL = output.appendingPathComponent(scene.name + "-sidebar.png")
                try capture(arguments: ["-x", "-o", "-l", String(panel.windowNumber), panelURL.path], target: panelURL)
                var result = try imageReceipt(panelURL)
                result["scene"] = scene.name; result["spaceCount"] = scene.count; result["edge"] = scene.edge.rawValue
                result["documentLayout"] = scene.documentLayout
                result["previewGrouping"] = "Standalone window previews; paired document geometry is not a verified multi-window Space group"
                result.merge(native.layoutMetrics) { _, observed in observed }
                result["appearance"] = panel.effectiveAppearance.name.rawValue
                result["voiceCaptureSimulated"] = true
                result["voiceFixtureState"] = activeVoice ? "speaking" : "paused"
                result["notesTasksExpanded"] = scene.tasksExpanded
                result["notesDisclosureSetup"] = "Actual retained AX button; scene presentation follows setup; dynamic growth verified separately in Quick Notes"
                result["panelFrame"] = ["x": panel.frame.minX, "y": panel.frame.minY,
                                        "width": panel.frame.width, "height": panel.frame.height]
                result["gallery"] = native.metrics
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
                pictures.append(result)
                writeReceipt("RUNNING")
            }
            writeReceipt("PASS")
        } catch {
            writeReceipt("FAIL", error: error.localizedDescription)
            throw error
        }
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
