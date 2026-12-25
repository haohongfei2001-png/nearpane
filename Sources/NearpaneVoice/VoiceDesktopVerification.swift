#if DEBUG
import AppKit
import Foundation
import SaytileKit

/// Uses the same injection seam as native VoiceSurface tests. Only a separately
/// identified, executable-bound desktop-visual profile can create this object.
/// No AudioController, microphone, speech recognizer or network client is built.
@MainActor public final class VoiceDesktopVerification {
    public let module: VoiceModule

    public init?(directory: URL, session: UUID) {
        let identifier = session.uuidString.lowercased()
        guard Bundle.main.bundleIdentifier == "com.holdsnow.nearpane.alpha",
              CommandLine.arguments.contains("--native-settings-readback"),
              CommandLine.arguments.contains(identifier),
              ProcessInfo.processInfo.environment["NEARPANE_SIDEBAR_DESKTOP_VISUAL"] == identifier,
              directory.resolvingSymlinksInPath().path == directory.path,
              directory.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == identifier else {
            return nil
        }
        module = VoiceModule(openStore: { try SaytileStore(directory: directory) },
            makeInput: { _, changed in DesktopVisualInput(changed: changed) })
    }

    public func setActive(_ active: Bool) async -> Bool {
        await module.waitForTransition()
        guard module.active, !module.rows.isEmpty,
              module.rows.allSatisfy({ $0.recognitionState == .completed && $0.audioState == .available }) else { return false }
        if module.capture.isRunning != active { await module.toggle(requestPermission: false) }
        return module.capture.isRunning == active
    }
}

@MainActor private final class DesktopVisualInput: VoiceInput {
    let changed: (CaptureState, Float, String?) -> Void
    init(changed: @escaping (CaptureState, Float, String?) -> Void) { self.changed = changed }
    func start(requestPermission: Bool) async throws { changed(.speaking, 0.56, nil) }
    func pause() async { changed(.paused, 0, nil) }
    func retry(_ id: UUID) async throws {}
    func playArchive(_ members: [UUID], id: UUID, notice: @escaping (String?) -> Void,
                     ended: @escaping () -> Void) async throws {}
    func stopArchivePlayback() {}
    func revokeCloud() {}
    func configure(_ configuration: RecognitionConfiguration) async {}
    func shutdown() async { changed(.paused, 0, nil) }
}
#endif
