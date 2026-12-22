import Foundation
import LyricCore
#if os(macOS)
import AppKit
import CPlayerBridge
#endif

/// The final claim is the dispatch boundary. Cancellation can revoke queued
/// work until that point; an Apple Event already dispatched cannot be recalled.
final class PauseRecoveryPermit: @unchecked Sendable {
    private let lock = NSLock()
    private var available = true
    func invalidate() { lock.withLock { available = false } }
    func claimDispatch() -> Bool {
        lock.withLock {
            guard available else { return false }
            available = false
            return true
        }
    }
}

final class AppleEventClient: @unchecked Sendable {
    static let revision = "holdsnow-appleevents-v4"
    private let queue = DispatchQueue(label: "com.holdsnow.lyrictile.apple-events", qos: .utility)
    func authorize(_ player: PlayerID) async -> Int32 {
        #if os(macOS)
        guard player == .appleMusic || player == .spotify else { return 0 }
        return await withCheckedContinuation { continuation in
            // The system prompt may remain open while the user decides. Keep it
            // off both the main thread and the bounded observation queue.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: LTPAuthorizePlayer(player == .spotify))
            }
        }
        #else
        return -600
        #endif
    }
    func read(_ process: PlayerProcess, artwork: Bool = false) async throws -> PlayerObservation {
        #if os(macOS)
        let data: Data = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: LTPReadPlayer(process.pid, process.startMicros, process.player == .spotify, artwork)) }
        }
        let received = PlaybackClock.now()
        let response = try JSONDecoder().decode(BridgeResponse.self, from: data)
        try response.checkError(phase: "bridge_read_response", process: process)
        let state = LyricDomain.PlaybackState(rawValue: response.state ?? "unknown") ?? .unknown
        let duration = process.player == .spotify
            ? response.duration.flatMap { MediaTime.clampedMilliseconds($0) }
            : MediaTime.seconds(response.duration)
        let position = AppleEventPositionClock.positionAtReceipt(
            seconds: response.positionSeconds, sampledUptimeMicros: response.sampleUptimeMicros,
            received: received, state: state, durationMS: duration)
        let artworkData = response.artworkBase64.flatMap { Data(base64Encoded: $0) }
        // Scripts can declare a route while an individual ad/stream cannot
        // execute it. Keep source restrictions; a delayed acknowledgement alone
        // does not permanently revoke a user's ability to try again.
        let hasTrack = response.title?.isEmpty == false || response.trackID?.isEmpty == false
        let restricted = (response.trackID ?? response.spotifyURL ?? "").hasPrefix("spotify:ad:")
        let capabilities = TransportCapabilities(canPlay: state != .unknown,
            canPause: state != .unknown, canNext: hasTrack && !restricted, canPrevious: hasTrack && !restricted,
            canSeek: position != nil && (duration ?? 0) > 0 && hasTrack && !restricted)
        return PlayerObservation(process: process, mediaPID: process.pid, mediaProcessStart: process.startMicros,
            title: response.title, artist: response.artist, album: response.album,
            platformID: response.persistentID ?? response.trackID ?? response.spotifyURL,
            durationMS: duration, positionMS: position, state: state, rate: state == .playing ? 1 : 0,
            stamp: received, capabilities: capabilities,
            artwork: artworkData.flatMap { $0.count <= 8 * 1024 * 1024 ? $0 : nil },
            artworkURL: response.artworkURL.flatMap { URL(string: $0) }, sourceIsCurrent: false,
            quality: position == nil ? .unavailable : .coarseSourceAnchor, restricted: restricted)
        #else
        throw PlaybackError.unavailable(LyricLocalization.text("Apple Events 需要 macOS。", "Apple Events requires macOS."))
        #endif
    }
    func send(_ command: TransportCommand, to process: PlayerProcess) async throws {
        #if os(macOS)
        try NativePlayerIdentityPolicy.validate(process, observedStart: LTPProcessStartMicros(process.pid), phase: "before_command")
        let seconds: Double
        if case .seek(let milliseconds) = command {
            guard milliseconds >= 0 else { throw PlaybackError.unsupported }; seconds = Double(milliseconds) / 1000
        } else { seconds = 0 }
        let data: Data = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: LTPCommandPlayer(process.pid, process.startMicros, process.player == .spotify, command.name, seconds)) }
        }
        let response = try JSONDecoder().decode(BridgeResponse.self, from: data)
        try response.checkError(phase: "bridge_command_response", process: process)
        guard response.accepted == true else { throw PlaybackError.notConfirmed(LyricLocalization.text("播放器没有确认接收", "The player did not confirm the command.")) }
        #else
        throw PlaybackError.unavailable(LyricLocalization.text("Apple Events 需要 macOS。", "Apple Events requires macOS."))
        #endif
    }
    func pauseIfSameRecording(_ observation: PlayerObservation, permit: PauseRecoveryPermit) async throws {
        #if os(macOS)
        let process = observation.process
        guard let trackID = observation.platformID, !trackID.isEmpty else { throw PlaybackError.selectionChanged }
        try Task.checkCancellation()
        try NativePlayerIdentityPolicy.validate(process, observedStart: LTPProcessStartMicros(process.pid), phase: "before_pause_recovery")
        let data: Data = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: LTPPausePlayerIfCurrentTrack(process.pid, process.startMicros,
                    process.player == .spotify, trackID, { permit.claimDispatch() }))
            }
        }
        let response = try JSONDecoder().decode(BridgeResponse.self, from: data)
        try response.checkError(phase: "pause_recovery_response", process: process)
        guard response.accepted == true else { throw PlaybackError.notConfirmed(LyricLocalization.text("播放器没有确认接收暂停", "The player did not accept the pause command.")) }
        #else
        throw PlaybackError.unavailable(LyricLocalization.text("Apple Events 需要 macOS。", "Apple Events requires macOS."))
        #endif
    }
    func release() async {
        #if os(macOS)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { LTPReleasePlayers(); continuation.resume() }
        }
        #endif
    }
}

/// An unavailable kernel identity is not proof that a player exited. Both an
/// unavailable identity and a reused PID still reject every control command.
enum NativePlayerIdentityPolicy {
    static func failure(expectedStart: UInt64, observedStart: UInt64) -> PlaybackError? {
        guard expectedStart != 0, observedStart != 0 else {
            return .unavailable(LyricLocalization.text("暂时无法确认播放器连接，请重新连接后再试。", "The player connection could not be verified. Reconnect and try again."))
        }
        return expectedStart == observedStart ? nil : .playerExited
    }
    static func validate(_ process: PlayerProcess, observedStart: UInt64, phase: String) throws {
        guard let failure = failure(expectedStart: process.startMicros, observedStart: observedStart) else { return }
        transportDiagnostic(phase, process: process, observedStart: observedStart)
        throw failure
    }
}

/// procNotFound can also come from ScriptingBridge's cached endpoint. Only the
/// process census / kernel birth check establishes that the selected instance
/// exited; a raw Apple Event -600 must not assert that a live player has quit.
enum AppleEventFailurePolicy {
    static func failure(code: Int, description: String?) -> PlaybackError {
        switch code {
        case -1743: .authorizationDenied
        case -600: .unavailable(LyricLocalization.text("暂时无法连接播放器，请点击“重新连接”后再试。", "The player could not be reached. Choose Reconnect and try again."))
        case -1712: .timeout
        case -1708: .unsupported
        case -10001: .selectionChanged
        default: .unavailable(description ?? "Apple Events error \(code)")
        }
    }
}

/// All callers pass source-defined stage names. No song, lyric, path or raw
/// error description enters the optional system log.
func transportDiagnostic(_ phase: String, process: PlayerProcess? = nil,
                         observedStart: UInt64 = 0, status: Int32 = 0) {
    #if os(macOS)
    LTPRecordTransportDiagnostic(phase, process?.pid ?? 0, process?.startMicros ?? 0, observedStart, status)
    #endif
}

/// A time-of-day change is not elapsed media time. The Objective-C bridge
/// and PlaybackClock both sample NSProcessInfo.systemUptime in this process.
/// Keep the existing two-second freshness limit and coarse qualification.
enum AppleEventPositionClock {
    static func positionAtReceipt(seconds: Double?, sampledUptimeMicros: UInt64?,
                                  received: LyricDomain.MonotonicStamp,
                                  state: LyricDomain.PlaybackState, durationMS: Int64?) -> Int64? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        if state != .playing {
            return MediaTime.clampedMilliseconds(seconds * 1_000, duration: durationMS)
        }
        let receiptMicros = received.nanoseconds / 1_000
        guard let sampledUptimeMicros, receiptMicros >= sampledUptimeMicros else { return nil }
        let elapsedMicros = receiptMicros - sampledUptimeMicros
        guard elapsedMicros <= 2_000_000 else { return nil }
        return MediaTime.clampedMilliseconds(seconds * 1_000 + Double(elapsedMicros) / 1_000, duration: durationMS)
    }
}

private struct BridgeResponse: Decodable, Sendable {
    var errorCode: Int?
    var error: String?
    var accepted: Bool?
    var state: String?
    var title: String?
    var artist: String?
    var album: String?
    var duration: Double?
    var positionSeconds: Double?
    var sampleUptimeMicros: UInt64?
    var persistentID: String?
    var trackID: String?
    var spotifyURL: String?
    var artworkURL: String?
    var artworkBase64: String?
    func checkError(phase: String, process: PlayerProcess) throws {
        guard let errorCode else { return }
        transportDiagnostic(phase, process: process, status: Int32(clamping: errorCode))
        throw AppleEventFailurePolicy.failure(code: errorCode, description: error)
    }
}

enum EnvironmentSignal: Sendable { case playersChanged, playbackChanged, sleep, wake }

@MainActor enum PlayerEnvironment {
    static func systemBuild() -> String {
        #if os(macOS)
        return LTPSystemBuild()
        #else
        return "unsupported"
        #endif
    }
    static func running() -> [PlayerProcess] {
        #if os(macOS)
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard !app.isTerminated, let bundle = app.bundleIdentifier, let id = PlayerID(bundleID: bundle) else { return nil }
            let bundleInfo = app.bundleURL.flatMap(Bundle.init(url:))
            let version = bundleInfo?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
            let build = bundleInfo?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
            return PlayerProcess(player: id, pid: app.processIdentifier, startMicros: LTPProcessStartMicros(app.processIdentifier), version: version, build: build)
        }
        #else
        return []
        #endif
    }
    static func processStart(_ pid: Int32) -> UInt64 {
        #if os(macOS)
        return LTPProcessStartMicros(pid)
        #else
        return 0
        #endif
    }
    static func open(_ player: PlayerID) async {
        #if os(macOS)
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first {
            running.activate(); return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration(); configuration.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        #endif
    }
}

@MainActor final class PlaybackEnvironmentObserver {
    #if os(macOS)
    private var workspaceTokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []
    #endif
    init(sink: @escaping @Sendable (EnvironmentSignal) -> Void) {
        #if os(macOS)
        let center = NSWorkspace.shared.notificationCenter
        for (name, signal) in [(NSWorkspace.didLaunchApplicationNotification, EnvironmentSignal.playersChanged),
                               (NSWorkspace.didTerminateApplicationNotification, .playersChanged),
                               (NSWorkspace.willSleepNotification, .sleep), (NSWorkspace.didWakeNotification, .wake)] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in sink(signal) })
        }
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            distributedTokens.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in sink(.playbackChanged) })
        }
        #endif
    }
    func stop() {
        #if os(macOS)
        for token in workspaceTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        for token in distributedTokens { DistributedNotificationCenter.default().removeObserver(token) }
        workspaceTokens.removeAll(); distributedTokens.removeAll()
        #endif
    }
}
