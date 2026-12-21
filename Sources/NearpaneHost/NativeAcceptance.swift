#if canImport(RiftletCore) && canImport(SaytileKit)
import AppKit
import AVFoundation
import Speech
import CryptoKit
import NearpaneCore
import NearpaneUI
import RiftletCore
import SaytileKit

/// Both CLI modes address only fresh, marked fixtures in this checkout's ignored build folder.
struct NativeAcceptanceSession {
    let directory: URL
    var support: URL { directory.appendingPathComponent("support") }

    private struct Marker: Codable, Equatable {
        let version: Int
        let session: UUID
        let executableSHA256: String
    }

    /// Explicit fixture CLI only. Use the same locale, reservation and asset code as the pinned domain.
    /// No AudioController, TCC request, application window or recognition session is created.
    func reportChineseAssets(prepare: Bool) async -> Never {
        let before = await AppleSpeechService.availability()
        var receipt: [String: Any] = ["session": directory.lastPathComponent, "supported": before.supported,
                                      "wasInstalled": before.installed, "preparationRequested": prepare]
        if prepare, before.supported, !before.installed {
            do { try await AppleSpeechService.prepare() }
            catch {
                receipt["errorDomain"] = (error as NSError).domain
                receipt["errorCode"] = (error as NSError).code
            }
        }
        let after = await AppleSpeechService.availability()
        receipt["installed"] = after.installed
        receipt["micAuthorization"] = AVCaptureDevice.authorizationStatus(for: .audio).rawValue
        receipt["speechAuthorization"] = SFSpeechRecognizer.authorizationStatus().rawValue
        do {
            let data = try JSONSerialization.data(withJSONObject: receipt, options: .sortedKeys)
            try FileHandle.standardOutput.write(contentsOf: data + Data([10]))
        } catch { exit(3) }
        exit(prepare && !after.installed ? 3 : 0)
    }

    init(id: String, prepare: Bool, mergeLab: Bool = false) throws {
        guard let uuid = UUID(uuidString: id), id == uuid.uuidString.lowercased(),
              Bundle.main.bundleURL.pathExtension == "app", let executable = Bundle.main.executableURL else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let fm = FileManager.default
        let parent: URL
        if mergeLab {
            // The signed, nonce-bound Host already opened its one-shot fixture cohort.
            // This profile stays in that same protected directory during LaunchServices startup.
            #if DEBUG
            guard prepare, Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.host",
                  Bundle.main.object(forInfoDictionaryKey: "NearpaneNativeMergeFixtureProtocol") as? Int == 1,
                  Bundle.main.object(forInfoDictionaryKey: "NearpaneNativeMergeNonce") as? String == id else {
                throw CocoaError(.fileReadNoPermission)
            }
            parent = Bundle.main.bundleURL.deletingLastPathComponent()
            guard parent.path == "/private/tmp/nearpane-apple-merge." + id,
                  parent.path == parent.resolvingSymlinksInPath().path else { throw CocoaError(.fileReadNoPermission) }
            #else
            throw CocoaError(.featureUnsupported)
            #endif
        } else {
            // LaunchServices does not inherit the checkout's working directory. Only an
            // already prepared, executable-bound acceptance session may use this override.
            let checkout = prepare ? nil : ProcessInfo.processInfo.environment["NEARPANE_ACCEPTANCE_CHECKOUT"]
            let repo = URL(fileURLWithPath: checkout ?? fm.currentDirectoryPath)
            guard repo.path.hasPrefix("/"), repo.standardizedFileURL.path == repo.resolvingSymlinksInPath().path
            else { throw CocoaError(.fileReadNoPermission) }
            guard fm.fileExists(atPath: repo.appendingPathComponent("Dependencies/domains.lock.json").path) else {
                throw CocoaError(.fileNoSuchFile)
            }
            parent = repo.appendingPathComponent("build/native-acceptance")
        }
        directory = parent.appendingPathComponent(id)
        let markerURL = directory.appendingPathComponent("session.json")
        let bytes = try Data(contentsOf: executable, options: .mappedIfSafe)
        let marker = Marker(version: 2, session: uuid, executableSHA256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        if prepare {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            guard parent.resolvingSymlinksInPath().path == parent.path, mkdir(directory.path, 0o700) == 0 else {
                throw CocoaError(.fileWriteFileExists)
            }
            if !CandidateProfile.selected {
                let library = support.appendingPathComponent("Riftlet")
                try fm.createDirectory(at: library, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try Data().write(to: library.appendingPathComponent("instance.lock"), options: .withoutOverwriting)
                _ = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
            }
            try JSONEncoder().encode(marker).write(to: markerURL, options: .withoutOverwriting)
        } else {
            for url in [directory, markerURL, support, support.appendingPathComponent("Nearpane"), support.appendingPathComponent("Riftlet")] {
                guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw CocoaError(.fileReadNoPermission) }
            }
            let attributes = try fm.attributesOfItem(atPath: directory.path)
            guard (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                  (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
                  try JSONDecoder().decode(Marker.self, from: Data(contentsOf: markerURL)) == marker else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }
}

/// Observes the actual panel inside the separately invoked acceptance app. Never records text, audio, URLs or screen pixels.
@MainActor final class NativeAcceptanceProbe {
    private let sink: FileHandle
    private var timer: Timer?
    private var localMouse: Any?
    private var activation: NSObjectProtocol?
    private var notifications: [NSObjectProtocol] = []
    private var last: State?
    private var lastTime = -Double.infinity
    private struct State: Encodable, Equatable {
        let visible, key, active, layoutMatches, hasTranscript, trayConnected, voiceEnabled, editorFocused, mayAttach, collecting: Bool
        let foreground, micAuthorization, speechAuthorization: Int
        let voice: String
        let effectiveAppearance: String?
        let recordings: [UUID]
        let trayCount: Int
        let trayIDs: String
        let pid, windowID: Int
        let requestedPanel, observedPanel, visibleArea: CGRect?
    }
    private struct Event: Encodable {
        let kind: String
        let time, uptime: Double
        let state: State
    }
    static func matchesPlacement(requested: CGRect?, observed: CGRect, area: CGRect?) -> Bool {
        guard let requested, let area, !requested.isEmpty, !observed.isEmpty, !area.isEmpty,
              !area.isInfinite, !requested.isInfinite, !observed.isInfinite else { return false }
        let tolerance = area.insetBy(dx: -1, dy: -1)
        return tolerance.contains(requested) && tolerance.contains(observed)
            && abs(observed.minX - requested.minX) <= 1 && abs(observed.minY - requested.minY) <= 1
            && abs(observed.width - requested.width) <= 1 && abs(observed.height - requested.height) <= 1
    }

    init(session: NativeAcceptanceSession, host: HostSession, modules: EmbeddedModules, surface: EdgeWindowController,
         screens: @escaping @MainActor () -> [ScreenGeometry]) throws {
        guard let run = ProcessInfo.processInfo.environment["NEARPANE_ACCEPTANCE_RUN"],
              UUID(uuidString: run)?.uuidString.lowercased() == run else { throw CocoaError(.fileReadInvalidFileName) }
        let url = session.directory.appendingPathComponent("events-" + run + ".jsonl")
        try Data().write(to: url, options: .withoutOverwriting)
        sink = try FileHandle(forWritingTo: url)
        // Per-window appearance in an executable-bound, secondary-only fixture. Finder
        // launches and the system appearance never enter this path.
        let env = ProcessInfo.processInfo.environment
        let localAppearance = env["NEARPANE_APPEARANCE_SESSION"] == session.directory.lastPathComponent
        if localAppearance {
            guard CommandLine.arguments.dropFirst().first == "--native-acceptance-secondary",
                  let request = env["NEARPANE_PANEL_APPEARANCE"], ["aqua", "darkAqua"].contains(request),
                  let window = surface.window, NSScreen.screens.count == 2,
                  let side = NSScreen.screens.last, side.frame.contains(window.frame),
                  !side.frame.intersects(NSScreen.screens[0].frame), window.ignoresMouseEvents,
                  let appearance = NSAppearance(named: request == "aqua" ? .aqua : .darkAqua) else {
                throw CocoaError(.featureUnsupported)
            }
            window.appearance = appearance
        }
        let sample: @MainActor (String) -> Void = { [weak self, weak host, weak modules, weak surface] kind in
            guard let self, let host, let modules, let surface, let window = surface.window else { return }
            // SurfacePlacement describes the entire reserved strip. The
            // workbench may be just the button board, or expand to a tool.
            let displays = screens()
            let target = displays.first { $0.id == host.configuration.preferredDisplayID } ?? displays.first
            let area = target.map { screen in
                let rect = screen.visibleFrame
                return CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            }
            let requested = surface.hasPlacement ? surface.requestedFrame : nil
            let layoutMatches = Self.matchesPlacement(requested: requested, observed: window.frame, area: area)
            let voice: String
            switch modules.voice.capture {
            case .paused: voice = "paused"
            case .starting: voice = "starting"
            case .listening: voice = "standby"
            case .speaking: voice = "speaking"
            case .interrupted: voice = "interrupted"
            }
            let ids = modules.tray.visibleIDs
            let fingerprint = SHA256.hash(data: Data(ids.map(\.uuidString).joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
            self.record(kind, State(visible: window.isVisible, key: window.isKeyWindow, active: NSApp.isActive, layoutMatches: layoutMatches,
                hasTranscript: !modules.voice.transcript.isEmpty, trayConnected: modules.tray.connected, voiceEnabled: modules.voice.active,
                editorFocused: (window.firstResponder as? NSTextView)?.isEditable == true,
                mayAttach: modules.tray.mayAttach, collecting: modules.tray.collectionEnabled,
                foreground: Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0),
                micAuthorization: AVCaptureDevice.authorizationStatus(for: .audio).rawValue,
                speechAuthorization: SFSpeechRecognizer.authorizationStatus().rawValue,
                voice: voice, effectiveAppearance: localAppearance ? window.effectiveAppearance.name.rawValue : nil,
                recordings: modules.voice.openRecordingIDs, trayCount: ids.count, trayIDs: fingerprint,
                pid: Int(ProcessInfo.processInfo.processIdentifier), windowID: window.windowNumber,
                requestedPanel: requested, observedPanel: window.frame, visibleArea: area))
        }
        modules.voice.acceptanceEvent = sample
        modules.tray.acceptanceEvent = sample
        localMouse = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                if let panel = surface.window, event.window === panel, let content = panel.contentView {
                    let hit = content.hitTest(content.convert(event.locationInWindow, from: nil))
                    sample((hit as? NSTextView)?.isEditable == true ? "editorClick" : "panelClick")
                }
            }
            return event
        }
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main) { _ in MainActor.assumeIsolated { sample("foregroundChanged") } }
        sample("opened")
        for (name, object, kind) in [(NSWindow.didBecomeKeyNotification, surface.window as AnyObject?, "panelBecameKey"),
                                     (NSApplication.didBecomeActiveNotification, NSApp as AnyObject?, "appActivated")] {
            notifications.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { _ in
                MainActor.assumeIsolated { sample(kind) }
            })
        }
        let timer = Timer(timeInterval: 0.3, repeats: true) { _ in MainActor.assumeIsolated { sample("sample") } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    private func record(_ kind: String, _ state: State) {
        let now = ProcessInfo.processInfo.systemUptime
        guard kind != "sample" || state != last || now - lastTime >= 5 else { return }
        do {
            var bytes = try JSONEncoder().encode(Event(kind: kind, time: Date().timeIntervalSince1970, uptime: now, state: state))
            bytes.append(10)
            try sink.write(contentsOf: bytes)
            last = state
            lastTime = now
        } catch { timer?.invalidate(); NSLog("Native acceptance evidence write failed") }
    }
    func finish() {
        timer?.invalidate()
        if let localMouse { NSEvent.removeMonitor(localMouse) }
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        notifications.forEach(NotificationCenter.default.removeObserver)
        if let last { record("drained", last) }
        try? sink.close()
    }
}
#endif
