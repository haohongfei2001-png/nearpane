// Link against the exact DEBUG/testable NearpaneUI, LyricCore, LyricPlayback,
// LyricUI and their dependencies already built for the candidate. Run with one
// NEW absolute output directory. Drive externally through WindowServer clicks.
// This mounts the production HostLyricsManagementView with synthetic playback;
// it is not a real Music session or signed-Host integration acceptance.
import AppKit
import SwiftUI
import LyricCore
import LyricPlayback
import LyricUI
@testable import NearpaneUI

@MainActor private final class LyricsRowWindow: NSWindow {
    var observedMouseDown: ((NSEvent) -> Void)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { observedMouseDown?(event) }
        super.sendEvent(event)
    }
}

@MainActor private final class LyricsRowFixture: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let output: URL
    private var lyrics: HostLyrics!
    private var window: LyricsRowWindow!
    private var hosting: NSHostingView<AnyView>!
    private var page = LyricAuxiliaryPage.settings.rawValue
    private var requests: [[String: Any]] = []
    private var lastMouseDown: [String: Any] = [:]
    private var mouseSequence = 0
    private var events: FileHandle?

    init(output: URL) { self.output = output; super.init() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let eventFile = output.appendingPathComponent("events.jsonl")
            guard FileManager.default.createFile(atPath: eventFile.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            events = try FileHandle(forWritingTo: eventFile)
            lyrics = HostLyrics(directory: output.appendingPathComponent("synthetic-lyrics"), verificationOnly: true)
            try lyrics.start()
            let recording = LyricDomain.RecordingIdentity(fingerprint: "lyrics-row-hit-fixture",
                platformIDs: [], isrc: nil, title: "歌词行点击验证", artists: ["合成测试"],
                album: nil, durationMS: 100_000, versionTags: [])
            let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
                sessionID: UUID(), generation: 1, recording: recording)
            let snapshot = PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: nil, state: .paused)
            guard lyrics.installVerificationSnapshot(snapshot, document: document(recording: recording)),
                  !lyrics.module.model.ownsSession else { throw CocoaError(.coderInvalidValue) }
            lyrics.requestManagementPage = { [weak self] requested in self?.opened(requested) }
            hosting = NSHostingView(rootView: AnyView(Color.clear))
            window = LyricsRowWindow(contentRect: CGRect(x: 100, y: 100, width: 760, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Nearpane 歌词行原生验证"
            window.identifier = .init("nearpane-lyrics-row-fixture")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = hosting
            window.observedMouseDown = { [weak self] event in self?.mouseDown(event) }
            render()
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try publish("ready")
        } catch {
            try? JSONSerialization.data(withJSONObject: ["error": error.localizedDescription], options: [.sortedKeys])
                .write(to: output.appendingPathComponent("failure.json"), options: .atomic)
            NSApp.terminate(nil)
        }
    }

    private func document(recording: LyricDomain.RecordingIdentity) -> LyricDomain.Document {
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .documentedPermission, contentEvidenceURL: nil,
            reviewedAt: Date(timeIntervalSince1970: 0), evidenceRevision: "synthetic-row-hit-fixture",
            territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: "合成测试文字")
        let lines = ["第一行合成歌词", "第二行合成歌词", "第三行合成歌词"]
        let cues: [LyricDomain.Cue] = lines.enumerated().map { index, text in
            .init(id: "synthetic-\(index)", text: text, sourceStartMS: Int64(index) * 10_000,
                sourceEndMS: Int64(index + 1) * 10_000, tokens: [], linkedCueID: nil, agentID: nil)
        }
        return .init(id: UUID(), schemaVersion: 1, contentHash: "lyrics-row-hit-synthetic-v1", recording: recording,
            source: .init(providerID: "local", providerRecordID: nil, sourceURL: nil,
                fetchedAt: Date(timeIntervalSince1970: 0), revisionOrETag: nil, contributorCredit: nil, rights: rights),
            originalFormat: .ttmlAppleAMLL, timingLevel: .line,
            sourceTiming: .init(sourceAdvanceMS: nil, interpretation: .absent, rawOffset: nil),
            lanes: [.init(id: "lead", kind: .lead, languageBCP47: "zh-Hans", cues: cues)], instrumental: false)
    }

    private func render() {
        let current = page
        hosting.rootView = AnyView(VStack(spacing: 0) {
            HStack {
                if current != LyricAuxiliaryPage.settings.rawValue {
                    Button("返回音乐设置") { [weak self] in self?.back() }
                        .accessibilityIdentifier("lyrics-row-fixture-back")
                }
                Spacer()
                Text(current).font(.caption.monospaced())
                    .accessibilityIdentifier("lyrics-row-fixture-current-page")
            }
            .padding(16)
            Divider()
            HostLyricsManagementView(lyrics: lyrics, page: current)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.accessibilityEnabled, true))
    }

    private func mouseDown(_ event: NSEvent) {
        mouseSequence += 1
        let point = event.locationInWindow
        let screen = window.convertPoint(toScreen: point)
        lastMouseDown = ["sequence": mouseSequence, "eventTimestamp": event.timestamp,
            "windowNumber": event.windowNumber, "windowX": point.x, "windowY": point.y,
            "screenX": screen.x, "screenY": screen.y]
        try? publish("mouseDown")
    }

    private func opened(_ requested: String) {
        requests.append(["page": requested, "uptime": ProcessInfo.processInfo.systemUptime,
            "mouseDown": lastMouseDown])
        page = requested
        render()
        try? publish("managementRequest")
    }

    private func back() {
        lyrics.module.model.presentation = nil
        page = LyricAuxiliaryPage.settings.rawValue
        render()
        try? publish("returnedToSettings")
    }

    private func publish(_ event: String) throws {
        let value: [String: Any] = ["event": event, "pid": ProcessInfo.processInfo.processIdentifier,
            "uptime": ProcessInfo.processInfo.systemUptime, "windowNumber": window?.windowNumber ?? 0,
            "layer": "WindowServer-backed shared HostLyricsManagementView; synthetic playback; not signed Host",
            "page": page, "requests": requests, "lastMouseDown": lastMouseDown,
            "ownsPlaybackSession": lyrics?.module.model.ownsSession == true,
            "syntheticDocumentPresent": lyrics?.module.model.document != nil]
        var row = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        try row.write(to: output.appendingPathComponent("state.json"), options: .atomic)
        row.append(0x0A)
        try events?.write(contentsOf: row)
    }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        lyrics?.stop()
        try? publish("terminated")
        try? events?.close()
    }
}

@main private enum LyricsRowEntry {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2, CommandLine.arguments[1].hasPrefix("/") else { exit(2) }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        guard !FileManager.default.fileExists(atPath: output.path) else { exit(2) }
        do { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
        catch { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let fixture = LyricsRowFixture(output: output)
        app.delegate = fixture
        withExtendedLifetime(fixture) { app.run() }
    }
}
