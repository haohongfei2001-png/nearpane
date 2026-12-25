#if DEBUG && canImport(RiftletCore) && canImport(NearpaneLyricsModule)
import AppKit
import CoreGraphics
import CoreMedia
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import ImageIO
import ScreenCaptureKit
import SwiftUI
import NearpaneCore
import NearpaneUI
import NearpaneTray
import RiftletCore
import RiftletCapture

/// DEBUG-only, single-window alpha evidence. No display stream, no raw color
/// pixels or screenshots are saved. The frame callback never touches AppKit.
private final class SelectionContinuitySampler: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Frame: Sendable {
        let status: Int
        let presentation: Double?
        let received: Double
        let idle: Bool
        var completeAlpha: Bool = false
        var outside: [Int] = []
        var lowBounds: [Int] = []
        var lowCount: Int = 0
        var interior: [Int] = []
        var alphaMin: Int = -1
        var alphaMax: Int = -1
        var alphaDigest: String = ""
        var json: [String: Any] {
            ["status": status, "presentation": presentation as Any? ?? NSNull(), "received": received,
             "idle": idle, "completeAlpha": completeAlpha, "outside": outside, "lowBounds": lowBounds, "interior": interior,
             "lowCount": lowCount, "alphaMin": alphaMin, "alphaMax": alphaMax, "alphaSHA256": alphaDigest]
        }
    }
    private let lock = NSLock()
    private var frames: [Frame] = []
    private var overflow = false
    private let width: Int, height: Int
    init(width: Int, height: Int) { self.width = width; self.height = height }

    func snapshot() -> (frames: [Frame], overflow: Bool) { lock.withLock { (frames, overflow) } }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                            of type: SCStreamOutputType) {
        guard type == .screen else { return }
        let received = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let attachments = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,
            createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        let status = attachments?[.status] as? Int ?? -1
        var frame = Frame(status: status, presentation: time.isFinite ? time : nil,
                          received: received.isFinite ? received : -1, idle: status == SCFrameStatus.idle.rawValue)
        if status == SCFrameStatus.complete.rawValue,
           let image = CMSampleBufferGetImageBuffer(sampleBuffer),
           CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
           CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height,
           CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess {
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            if let storage = CVPixelBufferGetBaseAddress(image) {
                let bytes = storage.assumingMemoryBound(to: UInt8.self)
                let stride = CVPixelBufferGetBytesPerRow(image)
                if stride >= width * 4 {
                    var alpha = Data(capacity: width * height)
                    var minX = width, minY = height, maxX = -1, maxY = -1
                    var minAlpha = 255, maxAlpha = 0
                    for y in 0..<height {
                        for x in 0..<width {
                            let a = bytes[y * stride + x * 4 + 3]
                            alpha.append(a)
                            let value = Int(a)
                            minAlpha = min(minAlpha, value); maxAlpha = max(maxAlpha, value)
                            // The real product draws a 1% region hole and a 17%
                            // surround. The outline/size badge is never in this low band.
                            if value > 0 && value <= 12 {
                                minX = min(minX, x); minY = min(minY, y)
                                maxX = max(maxX, x); maxY = max(maxY, y); frame.lowCount += 1
                            }
                        }
                    }
                    let corners = [(4, 4), (width - 5, 4), (4, height - 5), (width - 5, height - 5)]
                    frame.outside = corners.map { x, y in Int(bytes[y * stride + x * 4 + 3]) }
                    frame.lowBounds = maxX >= minX ? [minX, minY, maxX, maxY] : []
                    if maxX - minX >= 4 && maxY - minY >= 4 {
                        let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
                        frame.interior = (-1...1).flatMap { dy in (-1...1).map { dx in
                            Int(bytes[(cy + dy) * stride + (cx + dx) * 4 + 3])
                        } }
                    }
                    frame.alphaMin = minAlpha; frame.alphaMax = maxAlpha
                    frame.alphaDigest = SHA256.hash(data: alpha).map { String(format: "%02x", $0) }.joined()
                    frame.completeAlpha = true
                }
            }
        }
        lock.withLock {
            if frames.count < 300 { frames.append(frame) } else { overflow = true }
        }
    }
}

/// The executable-bound, disposable profile observes a separate NSWindow making
/// real AppKit fullscreen transitions. No presentation classification is injected.
@MainActor enum ExperienceV24Acceptance {
    private static let targetBundleIdentifier = "com.nearpane.acceptance.fullscreen-target"

    // Independent default-width reference from the 2026-12-23 owner
    // decision (Visual Authority V2.9 and Adaptive Workbench §1). The rail is
    // the same 240 × 68 board transposed, NOT the old count × 60 + 8 strip.
    // Its exact hit centres are measured from the actual AX rectangles.
    // These native fixtures exercise one/two ordinary domains; the three-key
    // cover keeps the existing camera location, adding the centre key to a pair.
    private static let defaultSelectorLength: CGFloat = 240

    private static func defaultCentres(count: Int, capturing: Bool) -> [CGFloat]? {
        switch (count, capturing) {
        case (1, false): [120]
        case (2, false): [60, 180]
        case (3, false): [48, 120, 192]
        case (4, false): [33, 91, 149, 207]
        case (1, true), (3, true): [48, 120, 192]
        case (2, true): [60, 120, 180]
        default: nil
        }
    }

    private static func hasDefaultRow(_ keys: [String], in window: NSWindow) -> Bool {
        guard let centres = defaultCentres(count: keys.count, capturing: false),
              abs(window.frame.width - defaultSelectorLength) <= 0.5,
              abs(window.frame.height - 68) <= 0.5,
              UnifiedWorkbenchAcceptance.visibleDomainIDs(in: window).isEmpty else { return false }
        let frame = window.frame
        let buttons = keys.compactMap { UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: window) }
        return buttons.count == centres.count && zip(buttons, centres).allSatisfy { button, centre in
            abs(button.width - 56) <= 0.5 && abs(button.height - 56) <= 0.5 &&
            abs(button.midX - (frame.minX + centre)) <= 0.5 && abs(button.midY - frame.midY) <= 0.5
        }
    }

    static func hasColumn(_ keys: [String], in window: NSWindow, folded: Bool, left: Bool = false,
                          capturing mode: TrayCapture? = nil) -> Bool {
        guard let centres = defaultCentres(count: keys.count, capturing: mode != nil) else { return false }
        let frame = window.frame
        if folded {
            guard abs(frame.width - 68) <= 0.5, abs(frame.height - defaultSelectorLength) <= 0.5,
                  UnifiedWorkbenchAcceptance.visibleDomainIDs(in: window).isEmpty else { return false }
        } else {
            guard frame.width > 76, frame.height >= defaultSelectorLength - 0.5 else { return false }
        }
        let x = left ? frame.minX + 6 : frame.maxX - 62
        let frames: [CGRect]
        if let mode {
            guard UnifiedWorkbenchAcceptance.captureSlotFrame(mode, in: window) != nil,
                  keys.allSatisfy({ UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: window) == nil })
            else { return false }
            frames = TrayCapture.menuCases.compactMap { choice in
                let key = choice == mode ? "tray-capture-cancel" : "tray-capture-mode-" + String(describing: choice)
                return UnifiedWorkbenchAcceptance.nativeControlFrame(key, in: window)
            }.sorted { $0.maxY > $1.maxY }
        } else {
            // Keep the configured order, not merely the set of valid frames.
            frames = keys.compactMap { UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: window) }
        }
        return frames.count == centres.count && zip(frames, centres).allSatisfy { button, centre in
            abs(button.width - 56) <= 0.5 && abs(button.height - 56) <= 0.5 &&
            abs(button.minX - x) <= 0.5 && abs(button.midY - (frame.maxY - centre)) <= 0.5
        }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        let targetPredicates: [String: Bool]?
        let targetValues: [String: String]?
        let capturePhase: String?
        init(_ message: String, targetPredicates: [String: Bool]? = nil, targetValues: [String: String]? = nil,
             capturePhase: String? = nil) {
            errorDescription = message; self.targetPredicates = targetPredicates; self.targetValues = targetValues
            self.capturePhase = capturePhase
        }
    }

    private struct CaptureCover: Decodable {
        let kind: String
        let windowID: Int
        let visible: Bool
        let opaque: Bool
        let level: Int
        let frame: [Double]
    }

    private static var hostedCaptureFixture: Bool {
        ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" &&
            ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted"
    }

    /// A role is diagnostic metadata only. No external title, image, process
    /// path or user-app identifier is logged. Not even a verified Apple
    /// system owner becomes an exception to the coverage proof.
    private static func coverageRole(pid: Int32, level: Int) -> [String: Any] {
        var facts: [String: Any] = ["level": level,
            "systemDockLevel": Int(CGWindowLevelForKey(.dockWindow))]
        if hostedCaptureFixture, let app = NSRunningApplication(processIdentifier: pid),
           let identifier = app.bundleIdentifier, identifier.hasPrefix("com.apple."),
           [app.bundleURL, app.executableURL].compactMap({ $0?.path }).contains(where: {
               $0.hasPrefix("/System/Library/") || $0.hasPrefix("/System/Applications/")
           }) {
            facts["verifiedSystemBundle"] = identifier
        } else { facts["owner"] = "unidentified/non-system" }
        return facts
    }

    private static func validatedCover(_ target: Target, kind: String, expected: CGRect) -> CaptureCover? {
        guard hostedCaptureFixture, let cover = target.captureCover, cover.kind == kind,
              cover.visible, cover.opaque, cover.windowID > 0, cover.windowID != target.windowID,
              cover.level == NSWindow.Level.popUpMenu.rawValue,
              cover.level < InteractiveScreenshotController.selectionWindowLevel.rawValue,
              cover.frame.count == 4, cover.frame.allSatisfy(\.isFinite),
              CGRect(x: cover.frame[0], y: cover.frame[1], width: cover.frame[2], height: cover.frame[3]) == expected
        else { return nil }
        return cover
    }

    private struct Target: Decodable {
        let nonce: String
        let pid: Int32
        let command: String
        let phase: String
        let nativeFullscreen: Bool
        let windowID: Int
        let visible: Bool
        let displayUUID: String
        let frame: [Double]
        let bundleIdentifier: String
        let runningApplicationBundleIdentifier: String
        let bundleIsApplication: Bool
        let activationPolicy: Int
        let bundleNonce: String
        let sourceRevision: String
        let captureWitness: Bool?
        let captureCover: CaptureCover?
    }

    private struct ApplicationVisibility {
        let app: NSRunningApplication
        let originallyHidden: Bool
        let eligible: Bool
        var hideRequested = false
        var hideAccepted: Bool?
        var hiddenObserved = false
        var restoreAccepted: Bool?
        var restoreRequests = 0
        var lastRestoreUptime: TimeInterval?

        var restorationOwed: Bool { eligible && !originallyHidden && hideRequested }
    }

    private struct Continuity: Equatable {
        let tray: ObjectIdentifier
        let lyricModel: String
        let lyricSession: UUID?
        let recording: String?
        let playback: String

        @MainActor init(_ modules: EmbeddedModules) {
            tray = ObjectIdentifier(modules.tray)
            lyricModel = modules.lyricsVerificationModelIdentity
            lyricSession = modules.lyricsVerificationSessionID
            recording = modules.lyricsVerificationRecordingFingerprint
            playback = modules.lyricsVerificationPlaybackState
        }
        var receipt: [String: Any] {
            ["trayIdentity": String(describing: tray), "lyricModelIdentity": lyricModel,
             "lyricSession": lyricSession?.uuidString ?? "absent", "recording": recording ?? "absent",
             "playback": playback, "contentSource": "Authored isolated lyric fixture; no player is controlled"]
        }
    }

    static func run(session: NativeAcceptanceSession, host: HostSession, modules: EmbeddedModules,
                    mainWindow: NSWindow) async throws {
        let nonce = session.directory.lastPathComponent
        guard ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24"] == nonce,
              let path = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24_TARGETS"] else {
            throw Failure("Executable-bound V2.4 session and independent target are required")
        }
        let targetURL = URL(fileURLWithPath: path).standardizedFileURL
        guard targetURL.deletingLastPathComponent() == session.directory.standardizedFileURL,
              targetURL.resolvingSymlinksInPath() == targetURL else {
            throw Failure("The target manifest must belong to this disposable session")
        }
        let output = session.directory.appendingPathComponent("experience-v24")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let library = session.support.appendingPathComponent("Riftlet")
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        let commandURL = session.directory.appendingPathComponent("v24-target-command.json")
        let primary = EdgeWindowController(host: host, modules: modules)
        let panels = DisplayPanels(host: host, primary: primary, domains: modules)
        let pointer = NSEvent.mouseLocation
        let previousPresentationChanged = host.presentationChanged
        let camera = "nearpane-domain-" + BuiltinCatalog.screenshots
        let lyrics = "nearpane-domain-" + BuiltinCatalog.lyrics
        let notebook = "nearpane-domain-" + BuiltinCatalog.memo
        let cancel = "tray-capture-cancel"
        let modes: [TrayCapture] = [.window, .region, .fullScreen]
        func buttons(capturing active: TrayCapture? = nil) -> [String] {
            if let active {
                return modes.map { $0 == active ? cancel : "tray-capture-mode-" + String(describing: $0) }
            }
            return host.registry.preferences.filter { $0.enabled && $0.id != BuiltinCatalog.lyrics }.map { "nearpane-domain-" + $0.id }
        }
        var checks: [[String: Any]] = []
        var pictures: [[String: Any]] = []
        var transitions: [[String: Any]] = []
        var targetIdentity: (pid: Int32, window: Int, display: String)?
        var targetIdentityFailure: [String: Any]?
        let emptyDesktopRequested = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24_EMPTY_DESKTOP"] == nonce
        var emptyDesktop: [String: Any] = ["status": "not_exercised", "requested": emptyDesktopRequested,
            "reason": emptyDesktopRequested ? "stage_not_reached" : "session_nonce_not_enabled"]
        var applicationVisibility: [ApplicationVisibility] = []
        var applicationRestoreRequested = false
        var applicationRestoreVerified = false

        func applicationVisibilityEvidence() -> [[String: Any]] {
            applicationVisibility.map { item in
                // Process IDs and visibility only. No window title, document,
                // application path or other user's content enters the receipt.
                ["pid": item.app.processIdentifier, "originallyHidden": item.originallyHidden,
                 "eligibleForTemporaryHide": item.eligible, "hideRequested": item.hideRequested,
                 "hideAccepted": item.hideAccepted ?? false, "hiddenObservedAfterRequest": item.hiddenObserved,
                 "restorationOwed": item.restorationOwed, "restoreRequested": item.restoreRequests > 0,
                 "restoreAccepted": item.restoreAccepted ?? false,
                 "restoreRequestCount": item.restoreRequests,
                 "terminated": item.app.isTerminated, "currentlyHidden": item.app.isHidden]
            }
        }
        func observeApplicationVisibility() {
            for index in applicationVisibility.indices where applicationVisibility[index].restorationOwed {
                if applicationVisibility[index].app.isHidden { applicationVisibility[index].hiddenObserved = true }
            }
        }
        func applicationRestorationComplete() -> Bool {
            !applicationVisibility.contains(where: \.restorationOwed) || (applicationRestoreVerified &&
                applicationVisibility.allSatisfy { !$0.restorationOwed || $0.app.isTerminated || !$0.app.isHidden })
        }
        func writeApplicationRestoration() {
            guard emptyDesktopRequested else { return }
            let value: [String: Any] = ["schema": 2, "restoreRequested": applicationRestoreRequested,
                "visibilityVerifiedAcrossRunLoopTurns": applicationRestoreVerified,
                "restoredOrTerminated": applicationRestorationComplete(), "applications": applicationVisibilityEvidence(),
                "scope": "Original-visible applications on the retained NSRunningApplication instances for which this trial issued hide, regardless of synchronous Bool returns; no process was quit or relaunched"]
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("empty-desktop-restoration.json"), options: .atomic)
            }
        }
        func visibilityRunLoopTurn() async {
            // isHidden is cached until the next common-mode main RunLoop turn:
            // https://developer.apple.com/documentation/appkit/nsrunningapplication
            // A continuation-backed timer also lets cleanup proceed after task
            // cancellation; repeatedly swallowing Task.sleep cancellation would
            // spin on the MainActor and keep those cached properties stale.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let timer = Timer(timeInterval: 0.2, repeats: false) { _ in continuation.resume() }
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        func restoreApplications() async -> Bool {
            applicationRestoreRequested = true
            applicationRestoreVerified = false
            guard applicationVisibility.contains(where: \.restorationOwed) else {
                applicationRestoreVerified = true
                writeApplicationRestoration()
                return true
            }
            observeApplicationVisibility()
            // A failed/cancelled stage can reach cleanup before an asynchronous
            // hide becomes visible. Observe that case longer, even if every
            // hide() returned false and all cached states initially say visible.
            let lateHidePossible = applicationVisibility.contains {
                $0.restorationOwed && !$0.hiddenObserved && !$0.app.isTerminated
            }
            let began = ProcessInfo.processInfo.systemUptime
            var visibleSince: TimeInterval?
            while ProcessInfo.processInfo.systemUptime - began < 20 {
                let now = ProcessInfo.processInfo.systemUptime
                for index in applicationVisibility.indices where applicationVisibility[index].restorationOwed {
                    // Reuse the original instance, never a PID lookup that might
                    // target a replacement process. Originally-hidden apps are
                    // outside this loop, including on every failure path.
                    let application = applicationVisibility[index].app
                    guard !application.isTerminated else { continue }
                    if applicationVisibility[index].restoreRequests == 0 ||
                        (application.isHidden && now - (applicationVisibility[index].lastRestoreUptime ?? 0) >= 1) {
                        applicationVisibility[index].restoreRequests += 1
                        applicationVisibility[index].lastRestoreUptime = now
                        applicationVisibility[index].restoreAccepted = application.unhide()
                    }
                }
                await visibilityRunLoopTurn()
                observeApplicationVisibility()
                let observed = ProcessInfo.processInfo.systemUptime
                if applicationVisibility.allSatisfy({ !$0.restorationOwed || $0.app.isTerminated || !$0.app.isHidden }) {
                    if visibleSince == nil { visibleSince = observed }
                    if observed - (visibleSince ?? observed) >= 0.6 && observed - began >= (lateHidePossible ? 8 : 0.6) {
                        applicationRestoreVerified = true
                        break
                    }
                } else { visibleSince = nil }
            }
            writeApplicationRestoration()
            return applicationRestorationComplete()
        }

        func readTarget() throws -> Target {
            let target = try JSONDecoder().decode(Target.self, from: Data(contentsOf: targetURL))
            guard target.nonce == nonce, target.pid > 0, target.pid != getpid(),
                  target.windowID > 0, target.windowID <= Int(UInt32.max),
                  target.frame.count == 4, target.frame.allSatisfy(\.isFinite),
                  target.frame[2] > 0, target.frame[3] > 0,
                  UUID(uuidString: target.displayUUID) != nil else { throw Failure("Target identity is invalid") }
            // Each live value is sampled once and shared by the unchanged
            // conjunction and its failure receipt. Cleanup must not replace a
            // transient failure with a later successful NSRunningApplication read.
            let hostSource = Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String
            let application = NSRunningApplication(processIdentifier: target.pid)
            let terminated = application?.isTerminated
            let runningBundleID = application?.bundleIdentifier
            let runningPolicy = application?.activationPolicy
            let bundleURL = application?.bundleURL
            let bundle = bundleURL.flatMap { Bundle(url: $0) }
            let packageType = bundle?.object(forInfoDictionaryKey: "CFBundlePackageType") as? String
            let bundleNonce = bundle?.object(forInfoDictionaryKey: "NearpaneAcceptanceNonce") as? String
            let bundleSource = bundle?.object(forInfoDictionaryKey: "NearpaneAcceptanceSourceRevision") as? String
            let predicates: [String: Bool] = [
                "manifestBundleIdentifier": target.bundleIdentifier == targetBundleIdentifier,
                "manifestRunningBundleIdentifier": target.runningApplicationBundleIdentifier == targetBundleIdentifier,
                "manifestIsApplication": target.bundleIsApplication,
                "manifestRegular": target.activationPolicy == NSApplication.ActivationPolicy.regular.rawValue,
                "manifestBundleNonce": target.bundleNonce == nonce,
                "manifestSourceRevision": target.sourceRevision == hostSource,
                "applicationExists": application != nil, "applicationNotTerminated": terminated == false,
                "applicationBundleIdentifier": runningBundleID == targetBundleIdentifier,
                "applicationRegular": runningPolicy == .regular,
                "applicationBundleURLAvailable": bundleURL != nil,
                "applicationBundleExtension": bundleURL?.pathExtension == "app", "bundleCanOpen": bundle != nil,
                "bundlePackageType": packageType == "APPL", "bundleNonce": bundleNonce == nonce,
                "bundleSourceRevision": bundleSource == target.sourceRevision]
            guard predicates.values.allSatisfy({ $0 }) else {
                let values: [String: String] = [
                    "scope": "Same read that failed; owned target identity only; no retry",
                    "uptime": String(ProcessInfo.processInfo.systemUptime),
                    "manifestNonce": target.nonce, "expectedNonce": nonce, "pid": String(target.pid),
                    "hostPID": String(getpid()), "windowID": String(target.windowID), "phase": target.phase,
                    "manifestBundleIdentifier": target.bundleIdentifier,
                    "manifestRunningBundleIdentifier": target.runningApplicationBundleIdentifier,
                    "expectedBundleIdentifier": targetBundleIdentifier,
                    "manifestIsApplication": String(target.bundleIsApplication),
                    "manifestActivationPolicy": String(target.activationPolicy), "manifestBundleNonce": target.bundleNonce,
                    "manifestSourceRevision": target.sourceRevision, "hostSourceRevision": hostSource ?? "absent",
                    "applicationTerminated": terminated.map { String($0) } ?? "unavailable",
                    "applicationBundleIdentifier": runningBundleID ?? "unavailable",
                    "applicationActivationPolicy": runningPolicy.map { String($0.rawValue) } ?? "unavailable",
                    "applicationBundleExtension": bundleURL?.pathExtension ?? "unavailable",
                    "bundlePackageType": packageType ?? "unavailable", "bundleNonce": bundleNonce ?? "unavailable",
                    "bundleSourceRevision": bundleSource ?? "unavailable"]
                throw Failure("Target must be an independent regular application with this session and source identity",
                              targetPredicates: predicates, targetValues: values)
            }
            if let identity = targetIdentity {
                guard target.pid == identity.pid, target.windowID == identity.window,
                      target.displayUUID == identity.display else { throw Failure("Independent target identity changed") }
            } else { targetIdentity = (target.pid, target.windowID, target.displayUUID) }
            return target
        }
        @discardableResult func sendTarget(_ action: String) throws -> String {
            let id = UUID().uuidString
            let bytes = try JSONSerialization.data(withJSONObject: ["id": id, "nonce": nonce, "action": action])
            try bytes.write(to: commandURL, options: .atomic)
            return id
        }
        func refresh() { panels.update(screens: SystemScreens.geometry(), presentingOnly: targetIdentity?.display) }
        func fullscreenPanel() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "np.fullscreen.panel" }
        }
        func observation() -> DesktopFullscreenObservation {
            guard let identity = targetIdentity else { return .unknown }
            return host.bus.desktop?.fullscreenObservation(for: identity.display, now: Date(),
                uptime: ProcessInfo.processInfo.systemUptime) ?? .unknown
        }
        func nativeTargetObserved() -> Bool {
            guard let identity = targetIdentity, case let .native(window) = observation() else { return false }
            return window.pid == identity.pid && Int(window.number) == identity.window
        }
        func ordinaryObserved() -> Bool {
            if case .ordinary = observation() { return true }
            return false
        }
        func emptyDesktopObserved() -> Bool {
            guard let identity = targetIdentity, case .ordinary(nil) = observation() else { return false }
            return host.bus.desktop?.native?.emptyDesktopDisplayIDs?.contains(identity.display) == true
        }
        func evidence() -> [String: Any] {
            var value: [String: Any] = ["provider": "Production NativeDesktopProvider.packaged; public read-only snapshot",
                "fixtureFullscreenSet": panels.fixtureFullscreen != nil,
                "missionControl": panels.missionControlDispatchState,
                "missionControlEvidence": panels.missionControlDispatchEvidence,
                "captureSelection": modules.tray.captureSelection.map { String(describing: $0) } ?? "idle",
                "trayIssue": modules.tray.issue ?? "none",
                "ordinaryPanelVisible": primary.window?.isVisible ?? false,
                "surfaceMinimized": host.configuration.surfaceMinimized,
                "surfaceHidden": host.configuration.surfaceHidden,
                "emptyDesktopProofPresent": host.bus.desktop?.native?.emptyDesktopDisplayIDs != nil,
                "emptyDesktopDisplayIDs": host.bus.desktop?.native?.emptyDesktopDisplayIDs ?? []]
            if let window = primary.window {
                let boards = window.contentView?.subviews.first { $0 is NSHostingView<EdgeSurfaceView> }
                value["ordinaryPanel"] = ["number": window.windowNumber, "frame": NSStringFromRect(window.frame),
                    "mountedBoardsPresent": boards != nil, "mountedBoardsHidden": boards?.isHidden ?? false,
                    "nodes": UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)]
            }
            if let snapshot = host.bus.desktop {
                // Only diagnostic predicates and process/window numbers. Never
                // persist foreign titles, application paths, or window content.
                var sample: [String: Any] = ["revision": snapshot.revision,
                    "structurallyValid": snapshot.isStructurallyValid,
                    "nativeFresh": snapshot.nativeIsFresh(now: Date(), uptime: ProcessInfo.processInfo.systemUptime),
                    "freshness": snapshot.freshness.rawValue, "topologyConsistent": snapshot.topologyConsistent,
                    "windowCount": snapshot.windows.count]
                if let native = snapshot.native {
                    sample["population"] = native.population.rawValue
                    sample["accessibility"] = native.accessibility.rawValue
                    sample["spaces"] = native.spaces.rawValue
                    sample["windowLimitReached"] = native.windowLimitReached
                    sample["sampleDuration"] = native.endedUptime - native.beganUptime
                    sample["sampleAge"] = ProcessInfo.processInfo.systemUptime - native.endedUptime
                    if let diagnostic = native.emptyDesktopDiagnostic,
                       let data = try? JSONEncoder().encode(diagnostic),
                       let detail = try? JSONSerialization.jsonObject(with: data) {
                        sample["emptyDesktopDiagnostic"] = detail
                    }
                }
                if let identity = targetIdentity,
                   let display = snapshot.displays.first(where: { $0.id == identity.display }) {
                    let visible = snapshot.windows.filter {
                        $0.metadata?.globalFrame.geometry.intersection(display.frame.geometry) != nil
                    }
                    sample["targetWindowInWorkInventory"] = snapshot.windows.contains {
                        $0.metadata?.pid == identity.pid && $0.metadata?.number == UInt32(identity.window)
                    }
                    sample["targetDisplayWindowCount"] = visible.count
                    sample["windowEvidenceTruncated"] = visible.count > 32
                    sample["windowEvidence"] = visible.prefix(32).map { item -> [String: Any] in
                        var detail: [String: Any] = ["confidence": item.confidence.rawValue,
                            "assignedToTargetDisplay": item.displayID == identity.display]
                        if let metadata = item.metadata {
                            detail["pid"] = metadata.pid; detail["number"] = metadata.number
                            detail["ownedTarget"] = metadata.pid == identity.pid && metadata.number == UInt32(identity.window)
                            detail["presentation"] = metadata.presentation.rawValue
                            detail["fullScreen"] = metadata.fullScreen.map { $0 as Any } ?? NSNull()
                            detail["minimized"] = metadata.minimized.map { $0 as Any } ?? NSNull()
                            detail["standardNumberMatches"] = metadata.axStandardWindowNumber == metadata.number
                            detail["processBirthKnown"] = (metadata.launchMicroseconds ?? 0) > 0
                            detail["elementKnown"] = metadata.element != nil
                            detail["frontToBack"] = metadata.frontToBack
                        }
                        return detail
                    }
                }
                value["snapshot"] = sample
            } else { value["snapshotPresent"] = false }
            switch observation() {
            case let .native(window):
                value["observation"] = "native"
                value["observedWindow"] = ["pid": window.pid, "number": window.number, "processBirth": window.launch]
            case let .ordinary(workspace):
                value["observation"] = "ordinary"; value["workspacePresent"] = workspace != nil
            case .unknown: value["observation"] = "unknown"
            }
            if let target = try? readTarget() {
                value["ownedTarget"] = ["pid": target.pid, "windowNumber": target.windowID,
                    "phase": target.phase, "nativeFullscreen": target.nativeFullscreen, "display": target.displayUUID,
                    "bundleIdentifier": target.bundleIdentifier,
                    "selfRunningApplicationBundleIdentifier": target.runningApplicationBundleIdentifier,
                    "hostRunningApplicationBundleIdentifier": NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier ?? "absent",
                    "bundleIsApplication": target.bundleIsApplication, "activationPolicy": target.activationPolicy,
                    "sourceRevision": target.sourceRevision]
            }
            if let window = fullscreenPanel() {
                value["panel"] = ["number": window.windowNumber, "frame": NSStringFromRect(window.frame),
                    "controls": UnifiedWorkbenchAcceptance.nativeSemanticFrames(in: window).map {
                        ["id": $0.identifier, "role": $0.role, "frame": $0.frame.map(NSStringFromRect) ?? "unavailable"]
                    }]
            }
            return value
        }
        func writeReceipt(_ status: String, error: String? = nil) {
            var value: [String: Any] = ["schema": 1, "status": status, "checks": checks,
                "pictures": pictures, "transitions": transitions, "lastObservedState": evidence(),
                "emptyDesktop": emptyDesktop, "applicationVisibilityRestoration": applicationVisibilityEvidence(),
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "profile": "Disposable executable-bound NativeAcceptanceSession; installed user profile untouched",
                "nativeUI": "Production DisplayPanels + FullscreenToolPanelController + EdgeSurfaceView; no classified fixture snapshot",
                "assistiveAccessibilityEnvironmentEnabled": NativeVerificationAccessibility.isEnabled,
                "accessibilityScope": "Public SwiftUI accessibilityEnabled on this DEBUG nonce-bound fixture for native control discovery; normal product defaults and system permissions are unchanged",
                "input": "CGEvent through the desktop; local monitor verifies same-window down/current control hit and up. An explicitly witnessed native NSButton result also accepts AppKit tracking consuming up, with posted up and released left button recorded separately",
                "playbackScope": "Authored playing and paused lyric fixtures check model/selection continuity; no actual player or remote lyric claim",
                "captureScope": "Real screenshot selection/mode changes and cancellation; opt-in committed region readback is reported separately in capture-rollover.json",
                "displayScope": "Real connected display geometry; all four edges on the owned target display. Physical display rotation and hotplug are not simulated or claimed",
                "systemScope": "Actual enter/exit of an owned native-fullscreen window. Mission Control, Dock and trackpad gestures are not synthesized or claimed",
                "visualReview": "Raw WindowServer state images and timed transition keyframes require visual review; matching hashes/counts do not qualify visual polish",
                "capturePermission": CGPreflightScreenCaptureAccess(), "eventPermission": CGPreflightPostEventAccess(),
                "voiceOverEnabled": NSWorkspace.shared.isVoiceOverEnabled]
            if let error { value["error"] = error }
            if let targetIdentityFailure { value["targetIdentityFailure"] = targetIdentityFailure }
            if let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent("receipt.json"), options: .atomic)
            }
        }
        func require(_ name: String, _ condition: Bool, detail: [String: Any] = [:]) throws {
            checks.append(["name": name, "passed": condition, "detail": detail])
            if !condition { throw Failure(name) }
        }
        func waitFor(_ name: String, refreshProvider: Bool = false,
                     _ condition: @MainActor () throws -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while ContinuousClock.now < deadline {
                if refreshProvider { await host.refreshDesktop() }
                refresh()
                if try condition() { return }
                try await Task.sleep(for: .milliseconds(refreshProvider ? 250 : 40))
            }
            checks.append(["name": "timeout-" + name, "passed": false, "detail": evidence()])
            throw Failure("Native state did not complete: " + name)
        }
        func targetCommand(_ action: String, finalPhase: String? = nil) async throws {
            let id = try sendTarget(action)
            try await waitFor("target-" + action) {
                let target = try readTarget()
                if target.phase.hasSuffix("failed") { throw Failure("AppKit target reported " + target.phase) }
                return target.command == id && finalPhase.map { target.phase == $0 } != false
            }
        }
        func picture(_ name: String, _ window: NSWindow) async throws {
            let original = observation(), frame = window.frame, number = window.windowNumber
            let revision = host.bus.desktop?.revision
            // SwiftUI may flatten the outer scroll group. Check the owned
            // window and all of its actual button frames on the active Space.
            let rail = fullscreenPanel() === window && panels.isSidebarMinimized &&
                window.isOnActiveSpace && hasColumn(buttons(), in: window, folded: true)
            var captured: [String: Any]
            do {
                do { captured = try await captureNativePicture(window, name: name, to: output) }
                catch {
                    guard rail, (error as? Failure)?.capturePhase == "before",
                          case let .native(expected) = original, let invalid = host.bus.desktop,
                          revision.map({ invalid.revision > $0 }) == true,
                          invalid.freshness == .transient, !invalid.topologyConsistent,
                          !invalid.nativeIsFresh(now: Date(), uptime: ProcessInfo.processInfo.systemUptime),
                          !window.isVisible, window.contentView == nil, window.windowNumber == number,
                          let target = try? readTarget(), target.nativeFullscreen, target.phase == "fullscreen", target.visible,
                          target.pid == expected.pid, target.windowID == Int(expected.number) else { throw error }
                    let diagnostic = name + "-first-attempt-capture-diagnostic.json"
                    try FileManager.default.copyItem(at: output.appendingPathComponent(name + "-capture-diagnostic.json"),
                                                    to: output.appendingPathComponent(diagnostic))
                    let started = ProcessInfo.processInfo.systemUptime
                    var recaptured = false
                    var detail: [String: Any] = ["firstDiagnostic": diagnostic, "firstError": error.localizedDescription,
                        "firstFailure": evidence(), "maximumRecaptures": 1, "recoveryLimitSeconds": 15]
                    defer {
                        detail["elapsedMS"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
                        checks.append(["name": name + "-observation-recapture", "passed": recaptured, "detail": detail])
                    }
                    try await waitFor(name + "-fresh-native-rail", refreshProvider: true) {
                        let target = try readTarget()
                        guard target.nativeFullscreen, target.phase == "fullscreen", target.visible else {
                            throw Failure("The original target left fullscreen during observation recovery: " + name)
                        }
                        guard let fresh = host.bus.desktop, fresh.sessionID == invalid.sessionID,
                              fresh.revision > invalid.revision, case let .native(actual) = observation() else { return false }
                        guard actual.pid == expected.pid, actual.launch == expected.launch, actual.number == expected.number else {
                            throw Failure("The native target identity changed during observation recovery: " + name)
                        }
                        return fullscreenPanel() === window && window.windowNumber == number && window.frame == frame &&
                            window.isVisible && window.alphaValue > 0 && window.contentView != nil &&
                            window.isOnActiveSpace && panels.isSidebarMinimized &&
                            hasColumn(buttons(), in: window, folded: true)
                    }
                    detail["recoveryElapsedMS"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    detail["restoredState"] = evidence()
                    captured = try await captureNativePicture(window, name: name, to: output)
                    recaptured = true
                }
            }
            catch {
                checks.append(["name": name + "-native-capture", "passed": false,
                    "detail": ["diagnostic": name + "-capture-diagnostic.json",
                               "rawImageIfCaptured": name + "-raw-unqualified.png",
                               "qualification": "UNQUALIFIED; not included in accepted pictures"]])
                throw error
            }
            var image = captured
            try require(name + "-WindowServer-image", image["method"] as? String == "WindowServer SCScreenshotManager" &&
                image["windowServerVisible"] as? Bool == true && image["renderFallback"] as? Bool == false)
            image["nativeFrame"] = NSStringFromRect(window.frame)
            pictures.append(image)
        }
        func configure(_ edge: SurfaceEdge, enabled: Bool = true) async throws {
            guard let id = targetIdentity?.display else { throw Failure("No target display") }
            var settings = host.panelPresentationSettings(on: id)
            settings.edge = edge; settings.fullscreenTools.enabled = enabled
            settings.fullscreenTools.corner = .topRight
            settings.fullscreenTools.verticalFraction = nil
            await host.setDisplaySettings(settings, id: id)
            refresh()
            try require("saved-" + edge.rawValue + "-fullscreen-" + String(enabled),
                host.configuration.displays[id]?.edge == edge && host.configuration.displays[id]?.fullscreenTools.enabled == enabled)
        }
        func continuity(_ name: String, baseline: Continuity) throws {
            let current = Continuity(modules)
            try require(name, current == baseline && modules.tray.connected && !modules.lyricsVerificationOwnsSession,
                        detail: current.receipt)
        }
        func verifyRail(_ edge: SurfaceEdge, _ name: String) async throws -> NSWindow {
            try await waitFor(name, refreshProvider: true) {
                guard nativeTargetObserved(), let window = fullscreenPanel() else { return false }
                return panels.isSidebarMinimized && window.isOnActiveSpace &&
                    hasColumn(buttons(), in: window, folded: true)
            }
            guard let window = fullscreenPanel(), let identity = targetIdentity,
                  let screen = SystemScreens.geometry().first(where: { $0.id == identity.display }) else {
                throw Failure("No actual fullscreen rail window")
            }
            let frame = window.frame, visible = screen.visibleFrame
            let physical = CGRect(x: screen.frame.x, y: screen.frame.y, width: screen.frame.width, height: screen.frame.height)
            guard let nativeScreen = NSScreen.screens.first(where: { $0.frame == physical }) else {
                throw Failure("The target display has no matching native screen")
            }
            // The menu's reveal area remains reachable even when macOS expands
            // visibleFrame during fullscreen. Measure it from public system
            // geometry rather than treating the physical top row as usable UI.
            let menuHeight = max(NSStatusBar.system.thickness, nativeScreen.safeAreaInsets.top)
            let safeTop = min(visible.y + visible.height, physical.maxY - menuHeight)
            let screenRect = CGRect(x: visible.x, y: visible.y, width: visible.width, height: safeTop - visible.y)
            let controls = buttons()
                .compactMap { UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: window) }
            let distance = edge == .left ? frame.minX - screenRect.minX : screenRect.maxX - frame.maxX
            // The rail may move away from native controls. Check its side,
            // safe bounds and direction independently of the placement solver.
            let onRequestedSide = edge == .bottom ? frame.midY < screenRect.midY : frame.midY > screenRect.midY
            try require(name + "-68pt-vertical-column", abs(frame.width - 68) <= 0.5 && abs(frame.height - defaultSelectorLength) <= 0.5 &&
                abs(distance) <= 0.5 && onRequestedSide && screenRect.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                detail: ["frame": NSStringFromRect(frame), "edge": edge.rawValue,
                         "observedWidth": frame.width, "observedEdgeInset": distance,
                         "observedHeight": frame.height, "toolbarClearance": screenRect.maxY - frame.maxY,
                         "displayFrame": NSStringFromRect(screenRect), "menuRevealHeight": menuHeight])
            try require(name + "-normal-control-hit-areas", Set(buttons()) == [camera, notebook] &&
                hasColumn(buttons(), in: window, folded: true), detail: ["controls": controls.map(NSStringFromRect)])
            try require(name + "-one-panel-no-Spaces", primary.window?.isVisible != true &&
                NSApp.windows.filter { $0.isVisible && $0.identifier?.rawValue == "np.fullscreen.panel" }.count == 1 &&
                !host.registry.preferences.contains { $0.id == BuiltinCatalog.desktop && $0.enabled } &&
                !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("desktop-reserved-region", in: window))
            return window
        }
        func verifyExpanded(_ name: String, sameAs window: NSWindow, from rail: NSRect, left: Bool = false) async throws {
            try await waitFor(name) {
                fullscreenPanel() === window && !panels.isSidebarMinimized &&
                    window.isOnActiveSpace &&
                    UnifiedWorkbenchAcceptance.visibleDomainIDs(in: window) == [BuiltinCatalog.memo] &&
                    hasColumn(buttons(), in: window, folded: false, left: left)
            }
            try require(name + "-same-window", fullscreenPanel() === window && primary.window?.isVisible != true)
            let frame = window.frame
            try require(name + "-anchored-inward-workspace", abs(frame.maxY - rail.maxY) <= 0.5 &&
                abs(left ? frame.minX - rail.minX : frame.maxX - rail.maxX) <= 0.5 &&
                UnifiedWorkbenchAcceptance.visibleDomainFrame(BuiltinCatalog.memo, in: window).map {
                    frame.insetBy(dx: -0.5, dy: -0.5).contains($0) &&
                        (left ? $0.minX >= rail.maxX : $0.maxX <= rail.minX)
                } == true, detail: ["before": NSStringFromRect(rail), "after": NSStringFromRect(frame)])
            try require(name + "-no-Spaces", !UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier("desktop-reserved-region", in: window))
        }
        func verifyCapture(_ mode: TrayCapture, in window: NSWindow, name: String) async throws {
            let keys = buttons(capturing: mode)
            try await waitFor(name) {
                modules.tray.captureSessionActive && modules.tray.captureSelection == mode &&
                    UnifiedWorkbenchAcceptance.visibleDomainIDs(in: window) == [BuiltinCatalog.screenshots] &&
                    UnifiedWorkbenchAcceptance.nativeControlFrame(camera, in: window) == nil &&
                    hasColumn(buttons(), in: window, folded: false, capturing: mode)
            }
            let frames = keys.compactMap { UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: window) }
            try require(name + "-three-mode-slots-with-active-cover",
                frames.count == 3 && keys.contains(cancel) &&
                UnifiedWorkbenchAcceptance.nativeControlFrame(lyrics, in: window) == nil &&
                UnifiedWorkbenchAcceptance.nativeControlFrame(notebook, in: window) == nil &&
                UnifiedWorkbenchAcceptance.nativeControlFrame("tray-capture-mode-" + String(describing: mode), in: window) == nil &&
                modules.tray.defaultCapture == .window,
                detail: ["keys": keys, "frames": frames.map(NSStringFromRect)])
        }

        host.presentationChanged = refresh
        panels.refresh = refresh
        defer {
            // The runner also terminates only its own target process. A command
            // here leaves no intentionally stranded fullscreen test window.
            try? sendTarget("exit")
            // Every path that issued hide awaits restoreApplications before
            // reaching this synchronous teardown. Never launch cleanup here and
            // allow Host termination to race its asynchronous visibility change.
            writeApplicationRestoration()
            modules.tray.collapseMenu()
            panels.stop(); primary.close()
            host.presentationChanged = previousPresentationChanged
            CGWarpMouseCursorPosition(CGPoint(x: pointer.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - pointer.y))
        }
        do {
            _ = try readTarget()
            try require("independent-target-application-identity", true, detail: evidence())
            try require("screen-recording-authorized", CGPreflightScreenCaptureAccess())
            try require("physical-input-authorized", CGPreflightPostEventAccess())
            try require("real-provider-no-injected-classification", panels.fixtureFullscreen == nil)
            for preference in host.registry.preferences {
                _ = await host.handle(.setEnabled(preference.id,
                    [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.lyrics].contains(preference.id)))
            }
            await modules.tray.connect()
            modules.tray.setDefaultCapture(.window)
            try require("real-tray-connected", modules.tray.connected && modules.tray.captureEntry)
            try require("paused-lyric-fixture-installed", modules.installLyricsVerificationState("paused"))
            _ = modules.clearLyricsVerificationControls()
            let baseline = Continuity(modules)
            let originalAssets = try await store.assets(includeUsed: true).map(\.id).sorted { $0.uuidString < $1.uuidString }
            let originalVisible = modules.tray.visibleIDs
            try await configure(.right)
            mainWindow.orderOut(nil)
            try await targetCommand("front", finalPhase: "ordinary")
            try await waitFor("ordinary-desktop-before-fullscreen", refreshProvider: true) {
                ordinaryObserved() && primary.window?.isVisible == true && fullscreenPanel() == nil
            }
            try require("ordinary-native-observation", ordinaryObserved(), detail: evidence())
            if let window = primary.window {
                try await UnifiedWorkbenchAcceptance.waitForDomains([], in: window)
                try require("paused-music-has-no-key-or-workspace",
                    UnifiedWorkbenchAcceptance.nativeControlFrame(lyrics, in: window) == nil &&
                    UnifiedWorkbenchAcceptance.nativeControlFrame(notebook, in: window) != nil)
                try require("ordinary-default-row-240-by-68-with-56pt-hits",
                    hasDefaultRow(buttons(), in: window),
                    detail: ["frame": NSStringFromRect(window.frame),
                        "buttons": buttons().compactMap { UnifiedWorkbenchAcceptance.nativeControlFrame($0, in: window) }.map(NSStringFromRect)])
                try await picture("01-ordinary-before-fullscreen", window)
            }

            guard let ordinaryWindow = primary.window,
                  let mountedBoards = ordinaryWindow.contentView?.subviews.first(where: { $0 is NSHostingView<EdgeSurfaceView> }) else {
                throw Failure("The ordinary sidebar has no retained module surface")
            }
            let preferencesBeforeMinimize = host.registry.preferences
            let statesBeforeMinimize = host.registry.states
            let settingsBeforeMinimize = host.configuration.displays
            // This fixture owns its DisplayPanels rather than the app delegate's
            // menu target. Invoke that same production command explicitly; the
            // subsequent open/close operations must be physical control hits.
            await panels.toggleSidebarMinimization()
            try await waitFor("ordinary-minimized-visible-rail", refreshProvider: true) {
                ordinaryObserved() && fullscreenPanel() == nil && primary.window === ordinaryWindow && ordinaryWindow.isVisible &&
                    host.configuration.surfaceMinimized && !host.configuration.surfaceHidden && !mountedBoards.isHidden &&
                    panels.isSidebarMinimized && hasColumn(buttons(), in: ordinaryWindow, folded: true)
            }
            let minimizedFrame = ordinaryWindow.frame
            try require("ordinary-minimize-command-keeps-visible-68pt-column",
                Set(buttons()) == [camera, notebook] && hasColumn(buttons(), in: ordinaryWindow, folded: true) &&
                mountedBoards.superview === ordinaryWindow.contentView && !mountedBoards.isHidden,
                detail: ["entry": "Production DisplayPanels.toggleSidebarMinimization; same command used by the menu",
                    "nativeMenuInvoked": false, "windowNumber": ordinaryWindow.windowNumber,
                    "frame": NSStringFromRect(minimizedFrame)])
            // Preserve the actual compact board before the first physical hit.
            try JSONSerialization.data(withJSONObject: evidence(), options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("01a-ordinary-minimized-state.json"), options: .atomic)
            try await picture("01a-ordinary-minimized-rail", ordinaryWindow)
            for cycle in 1...2 {
                if cycle == 2 {
                    try await click(camera, in: ordinaryWindow, requireTopmost: true)
                    try await verifyCapture(.window, in: ordinaryWindow, name: "ordinary-column-camera-start")
                    try await picture("01b-ordinary-camera-from-column", ordinaryWindow)
                    try await click(cancel, in: ordinaryWindow, requireTopmost: true)
                }
                try await click(notebook, in: ordinaryWindow, requireTopmost: true)
                try await waitFor("ordinary-rail-expanded-\(cycle)") {
                    primary.window === ordinaryWindow && ordinaryWindow.isVisible &&
                        !mountedBoards.isHidden && !panels.isSidebarMinimized &&
                        !modules.tray.captureSessionActive && modules.tray.captureSelection == nil &&
                        UnifiedWorkbenchAcceptance.visibleDomainIDs(in: ordinaryWindow) == [BuiltinCatalog.memo] &&
                        hasColumn(buttons(), in: ordinaryWindow, folded: false)
                }
                try require("ordinary-rail-physical-click-retains-sidebar-\(cycle)",
                    ordinaryObserved() && fullscreenPanel() == nil && mountedBoards.superview === ordinaryWindow.contentView &&
                    abs(ordinaryWindow.frame.maxX - minimizedFrame.maxX) <= 0.5 &&
                    host.configuration.surfaceMinimized && !host.configuration.surfaceHidden,
                    detail: ["input": "Observed CGEvent mouse-down/up on the actual rail control",
                        "windowNumber": ordinaryWindow.windowNumber, "frame": NSStringFromRect(ordinaryWindow.frame)])
                try continuity("ordinary-rail-expansion-retains-domains-\(cycle)", baseline: baseline)
                if cycle == 1 { try await picture("01b-ordinary-click-expanded", ordinaryWindow) }
                try await click(notebook, in: ordinaryWindow, requireTopmost: true)
                try await waitFor("ordinary-rail-refolded-\(cycle)") {
                    ordinaryObserved() && fullscreenPanel() == nil && primary.window === ordinaryWindow &&
                        ordinaryWindow.isVisible && !mountedBoards.isHidden && ordinaryWindow.frame == minimizedFrame &&
                        panels.isSidebarMinimized && hasColumn(buttons(), in: ordinaryWindow, folded: true)
                }
                try require("ordinary-physical-close-restores-same-rail-\(cycle)",
                    mountedBoards.superview === ordinaryWindow.contentView && host.configuration.surfaceMinimized &&
                    !host.configuration.surfaceHidden,
                    detail: ["windowNumber": ordinaryWindow.windowNumber, "frame": NSStringFromRect(ordinaryWindow.frame)])
            }
            try await picture("01c-ordinary-click-refolded", ordinaryWindow)
            await panels.toggleSidebarMinimization()
            try await waitFor("ordinary-minimization-command-restored") {
                !host.configuration.surfaceMinimized && !mountedBoards.isHidden &&
                    primary.window === ordinaryWindow && ordinaryWindow.isVisible && fullscreenPanel() == nil
            }
            let retainedAssets = try await store.assets(includeUsed: true).map(\.id).sorted { $0.uuidString < $1.uuidString }
            try require("ordinary-minimization-keeps-preferences-and-content",
                host.registry.preferences == preferencesBeforeMinimize && host.registry.states == statesBeforeMinimize &&
                host.configuration.displays == settingsBeforeMinimize && retainedAssets == originalAssets &&
                modules.tray.visibleIDs == originalVisible && modules.tray.captureSelection == nil && modules.tray.defaultCapture == .window)
            try continuity("ordinary-minimization-restores-original-domains", baseline: baseline)

            try await targetCommand("enter", finalPhase: "fullscreen")
            let window = try await verifyRail(.right, "02-right-rail")
            let rightRail = window.frame
            let enteredTarget = try readTarget()
            try require("actual-native-fullscreen-identified", enteredTarget.nativeFullscreen && nativeTargetObserved(), detail: evidence())
            try continuity("entering-fullscreen-retains-domains", baseline: baseline)
            window.appearance = NSAppearance(named: .aqua)
            try await picture("02-right-rail-light", window)
            window.appearance = NSAppearance(named: .darkAqua)
            try await picture("03-right-rail-dark", window)
            window.appearance = NSAppearance(named: .aqua)

            // Time-stamped, raw compositor frames accompany the state images;
            // visual quality is reviewed from those frames, never inferred from
            // control identifiers or the existence of an animation declaration.
            let openingFrames = try await clickWithKeyframes(notebook, in: window,
                                                            name: "04-expand", to: output)
            transitions.append(["name": "right-expand", "frames": openingFrames,
                "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion])
            try await verifyExpanded("right-expanded", sameAs: window, from: rightRail)
            try continuity("expanding-retains-domains", baseline: baseline)
            try await picture("04-right-expanded", window)

            // Camera is an action. The first press both selects the image tray
            // and starts the saved mode. The cover replaces that mode in situ.
            try await click(camera, in: window)
            try await verifyCapture(.window, in: window, name: "default-window-capture")
            try await picture("05-fullscreen-window-capture", window)
            try await click("tray-capture-mode-region", in: window)
            try await verifyCapture(.region, in: window, name: "region-capture")
            try await picture("06-fullscreen-region-capture", window)
            try await click("tray-capture-mode-fullScreen", in: window)
            try await verifyCapture(.fullScreen, in: window, name: "fullscreen-capture-mode")
            try await picture("07-fullscreen-screen-capture", window)
            try require("mode-switch-keeps-saved-default-and-column-anchor",
                modules.tray.defaultCapture == .window && fullscreenPanel() === window &&
                abs(window.frame.maxX - rightRail.maxX) <= 0.5 && abs(window.frame.maxY - rightRail.maxY) <= 0.5 &&
                Continuity(modules) == baseline, detail: evidence())
            try await click(cancel, in: window)
            try await waitFor("cover-stops-capture-leaving-tray-open") {
                !modules.tray.captureSessionActive && modules.tray.captureSelection == nil &&
                    fullscreenPanel() === window && !panels.isSidebarMinimized &&
                    UnifiedWorkbenchAcceptance.visibleDomainIDs(in: window) == [BuiltinCatalog.screenshots] &&
                    UnifiedWorkbenchAcceptance.nativeControlFrame(cancel, in: window) == nil &&
                    hasColumn(buttons(), in: window, folded: false)
            }
            try await Task.sleep(for: .milliseconds(350))
            let afterCancel = try await store.assets(includeUsed: true).map(\.id).sorted { $0.uuidString < $1.uuidString }
            try require("cancel-no-late-screenshot-or-data-loss", afterCancel == originalAssets &&
                modules.tray.visibleIDs == originalVisible && !modules.tray.captureSessionActive)
            try await picture("08-tray-open-after-cancel", window)
            try await click(camera, in: window)
            try await verifyCapture(.window, in: window, name: "active-tray-restarts-saved-capture")
            try await picture("09-right-camera-restarted", window)
            try await click(cancel, in: window)
            try await click(notebook, in: window)
            try await verifyExpanded("notebook-after-capture", sameAs: window, from: rightRail)
            try require("capture-cover-restores-selector", !modules.tray.captureSessionActive &&
                modules.tray.captureSelection == nil && modules.tray.defaultCapture == .window)
            try continuity("paused-session-retained-after-capture", baseline: baseline)
            try require("start-playback-behind-notebook", modules.installLyricsVerificationState("playing"))
            try await verifyExpanded("playing-does-not-displace-notebook", sameAs: window, from: rightRail)
            try await click(notebook, in: window)
            try await UnifiedWorkbenchAcceptance.waitForDomains([BuiltinCatalog.lyrics], in: window)
            try require("music-returns-without-a-button", UnifiedWorkbenchAcceptance.nativeControlFrame(lyrics, in: window) == nil)
            let playing = Continuity(modules)
            let ownedContent = NSPoint(x: enteredTarget.frame[0] + enteredTarget.frame[2] / 2,
                                       y: enteredTarget.frame[1] + enteredTarget.frame[3] / 2)
            let restingControlsVisible = NSWorkspace.shared.isVoiceOverEnabled
            try require("owned-content-point-outside-sidebar", !window.frame.contains(ownedContent))
            try require("pointer-leaves-lyric-board", await UnifiedWorkbenchAcceptance.movePointer(to: ownedContent))
            try await waitFor("playing-lyrics-resting-controls") {
                modules.lyricsVerificationControlsVisible == restingControlsVisible
            }
            try await picture(restingControlsVisible ? "10a-playing-lyrics-voiceover-controls" : "10a-playing-lyrics-quiet", window)
            guard let musicFrame = UnifiedWorkbenchAcceptance.nativeSemanticFrames(in: window).first(where: {
                $0.identifier == "nearpane-lyrics-card" && $0.role == "AXScrollArea" &&
                    $0.frame.map { $0.width > 20 && $0.height > 20 &&
                        window.frame.insetBy(dx: -0.5, dy: -0.5).contains($0) } == true
            })?.frame else {
                checks.append(["name": "mounted-music-board-native-tree", "passed": false,
                    "detail": UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)])
                throw Failure("The actual mounted music board has no visible native frame")
            }
            try require("pointer-enters-actual-lyric-board", await UnifiedWorkbenchAcceptance.movePointer(
                to: NSPoint(x: musicFrame.midX, y: musicFrame.midY)))
            try await waitFor("playing-native-hover-controls") { modules.lyricsVerificationControlsVisible }
            try require("hover-keeps-playing-playback", Continuity(modules) == playing,
                detail: ["boardFrame": NSStringFromRect(musicFrame), "input": "Real mouse move into mounted production card"])
            try await picture("10b-playing-lyrics-native-hover", window)
            try require("pointer-leaves-actual-lyric-board", await UnifiedWorkbenchAcceptance.movePointer(to: ownedContent))
            try await waitFor("playing-hover-return") {
                modules.lyricsVerificationControlsVisible == restingControlsVisible
            }
            try await picture("10c-playing-lyrics-returned", window)
            try await click(notebook, in: window)
            try await verifyExpanded("notebook-hides-playing-music", sameAs: window, from: rightRail)
            try require("pause-behind-notebook", modules.installLyricsVerificationState("paused"))
            try continuity("same-session-after-pause", baseline: baseline)
            let closingFrames = try await clickWithKeyframes(notebook, in: window,
                                                            name: "11-collapse", to: output)
            transitions.append(["name": "right-collapse", "frames": closingFrames,
                "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion])
            let collapsed = try await verifyRail(.right, "11-right-collapsed")
            try require("right-same-window-after-close", collapsed === window && collapsed.frame == rightRail)

            for (index, edge) in [SurfaceEdge.left, .top, .bottom].enumerated() {
                try await configure(edge)
                let prefix = String(format: "%02d", index + 12) + "-" + edge.rawValue
                let sameWindow = try await verifyRail(edge, prefix + "-rail")
                try require(prefix + "-same-native-window", sameWindow === window)
                try await picture(prefix + "-rail", sameWindow)
                let rail = sameWindow.frame
                try await click(notebook, in: sameWindow)
                try await verifyExpanded(prefix + "-expanded", sameAs: sameWindow, from: rail, left: edge == .left)
                try continuity(prefix + "-domain-continuity", baseline: baseline)
                try await picture(prefix + "-expanded", sameWindow)
                try await click(notebook, in: sameWindow)
                let returned = try await verifyRail(edge, prefix + "-returned")
                try require(prefix + "-same-window-after-close", returned === window && returned.frame == rail)
            }

            try await configure(.right, enabled: false)
            try await waitFor("fullscreen-opt-out", refreshProvider: true) {
                nativeTargetObserved() && fullscreenPanel() == nil && primary.window?.isVisible != true
            }
            try require("opt-out-hides-tools-without-reserving-fullscreen", nativeTargetObserved() &&
                fullscreenPanel() == nil && primary.window?.isVisible != true, detail: evidence())
            try continuity("opt-out-keeps-domains", baseline: baseline)
            try await configure(.right)
            _ = try await verifyRail(.right, "15-reenabled-default-collapsed")
            let retainedTarget = try readTarget()
            try require("fullscreen-application-keeps-its-entire-native-frame", retainedTarget.nativeFullscreen &&
                retainedTarget.frame == enteredTarget.frame,
                detail: ["enteredFrame": enteredTarget.frame, "retainedFrame": retainedTarget.frame])

            try await targetCommand("exit", finalPhase: "ordinary")
            try await waitFor("native-exit-restores-ordinary", refreshProvider: true) {
                ordinaryObserved() && fullscreenPanel() == nil && primary.window?.isVisible == true
            }
            try require("native-exit-restores-same-boards", try !readTarget().nativeFullscreen && ordinaryObserved(), detail: evidence())
            try continuity("returned-desktop-keeps-domains", baseline: baseline)
            let finalAssets = try await store.assets(includeUsed: true).map(\.id).sorted { $0.uuidString < $1.uuidString }
            try require("final-assets-and-saved-capture-preference-preserved", finalAssets == originalAssets &&
                modules.tray.visibleIDs == originalVisible && modules.tray.defaultCapture == .window && modules.tray.captureSelection == nil)
            if let ordinary = primary.window { try await picture("16-ordinary-returned", ordinary) }
            if emptyDesktopRequested {
                emptyDesktop = ["status": "RUNNING", "requested": true,
                    "scope": "Real second native-fullscreen exit to a positively observed empty desktop; same production provider and panels"]
                try await targetCommand("enter", finalPhase: "fullscreen")
                let secondRail = try await verifyRail(.right, "17-fullscreen-before-empty-return")
                try require("empty-return-starts-from-actual-native-fullscreen", nativeTargetObserved(), detail: evidence())
                emptyDesktop["beforeExit"] = evidence()
                try await picture("17-fullscreen-before-empty-return", secondRail)

                guard let targetPID = targetIdentity?.pid else { throw Failure("Empty-desktop target identity missing") }
                applicationVisibility = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { application in
                    let hidden = application.isHidden
                    let eligible = application.processIdentifier != getpid() && application.processIdentifier != targetPID &&
                        !hidden && !application.isTerminated
                    return ApplicationVisibility(app: application, originallyHidden: hidden, eligible: eligible)
                }
                for index in applicationVisibility.indices where applicationVisibility[index].eligible {
                    let application = applicationVisibility[index].app
                    applicationVisibility[index].hideRequested = true
                    applicationVisibility[index].hideAccepted = application.hide()
                }
                try await waitFor("empty-return-other-applications-hidden") {
                    observeApplicationVisibility()
                    return applicationVisibility.allSatisfy { !$0.eligible || $0.app.isTerminated || $0.app.isHidden }
                }
                try require("empty-return-other-applications-observed-hidden", applicationVisibility.allSatisfy {
                    !$0.eligible || $0.app.isTerminated || ($0.hideRequested && $0.app.isHidden)
                }, detail: ["applications": applicationVisibilityEvidence()])
                mainWindow.orderOut(nil)
                try await targetCommand("exit-hide", finalPhase: "ordinary-hidden")
                try await waitFor("native-exit-restores-empty-desktop", refreshProvider: true) {
                    let target = try readTarget()
                    guard !target.nativeFullscreen, !target.visible, emptyDesktopObserved(), fullscreenPanel() == nil,
                          let ordinary = primary.window, ordinary.isVisible,
                          let selector = UnifiedWorkbenchAcceptance.nativeControlFrame("nearpane-domain-" + BuiltinCatalog.screenshots, in: ordinary),
                          ordinary.frame.insetBy(dx: -0.5, dy: -0.5).contains(selector) else { return false }
                    return true
                }
                try require("empty-desktop-positive-native-proof-and-restored-boards", emptyDesktopObserved() &&
                    primary.window?.isVisible == true && fullscreenPanel() == nil, detail: evidence())
                guard let restored = primary.window else { throw Failure("No ordinary panel after empty-desktop return") }
                try await click(camera, in: restored)
                try await waitFor("empty-desktop-return-screenshot-controls-reachable") {
                    modules.tray.captureSessionActive && modules.tray.captureSelection == .window &&
                        UnifiedWorkbenchAcceptance.visibleDomainIDs(in: restored) == [BuiltinCatalog.screenshots] &&
                        buttons(capturing: .window).allSatisfy { key in
                            UnifiedWorkbenchAcceptance.nativeControlFrame(key, in: restored).map {
                                restored.frame.insetBy(dx: -0.5, dy: -0.5).contains($0)
                            } == true
                        }
                }
                try await picture("18a-ordinary-empty-desktop-screenshots", restored)
                try await click(cancel, in: restored)
                try await click(notebook, in: restored)
                try await UnifiedWorkbenchAcceptance.waitForDomains([BuiltinCatalog.memo], in: restored)
                try require("resume-after-empty-return", modules.installLyricsVerificationState("playing"))
                try await click(notebook, in: restored)
                try await UnifiedWorkbenchAcceptance.waitForDomains([BuiltinCatalog.lyrics], in: restored)
                func lyricDomainReachable() -> Bool {
                    let lyricContentVisible = UnifiedWorkbenchAcceptance.nativeSemanticFrames(in: restored).contains {
                        $0.identifier == "nearpane-lyrics-card" && $0.role == "AXScrollArea" &&
                            $0.frame.map { $0.width > 20 && $0.height > 20 &&
                                restored.frame.insetBy(dx: -0.5, dy: -0.5).contains($0) } == true
                    }
                    return UnifiedWorkbenchAcceptance.visibleDomainFrame(BuiltinCatalog.lyrics, in: restored).map {
                        $0.width > 20 && $0.height > 20 && restored.frame.insetBy(dx: -0.5, dy: -0.5).contains($0)
                    } == true && lyricContentVisible && UnifiedWorkbenchAcceptance.visibleDomainIDs(in: restored) == [BuiltinCatalog.lyrics]
                }
                // Domain content can mount before its coalesced NSPanel refit.
                // Wait for the same full-viewport assertion without calling
                // refresh()/place(), which would conceal a broken refit callback.
                let lyricDeadline = ContinuousClock.now.advanced(by: .seconds(3))
                while !lyricDomainReachable(), ContinuousClock.now < lyricDeadline {
                    try await Task.sleep(for: .milliseconds(40))
                }
                try require("empty-desktop-return-lyric-domain-reachable", lyricDomainReachable())
                try continuity("empty-desktop-return-keeps-playing-models", baseline: playing)
                emptyDesktop["observedReturn"] = evidence()
                if let ordinary = primary.window { try await picture("18-ordinary-empty-desktop-return", ordinary) }
                try require("pause-on-empty-desktop", modules.installLyricsVerificationState("paused"))
                try await UnifiedWorkbenchAcceptance.waitForDomains([], in: restored)
                try continuity("empty-desktop-return-keeps-domain-models", baseline: baseline)
                let emptyReturnAssets = try await store.assets(includeUsed: true).map(\.id).sorted { $0.uuidString < $1.uuidString }
                try require("empty-desktop-return-keeps-existing-data", emptyReturnAssets == originalAssets &&
                    modules.tray.visibleIDs == originalVisible && modules.tray.captureSelection == nil && modules.tray.defaultCapture == .window)

                let visibilityRestored = await restoreApplications()
                try require("only-temporarily-hidden-applications-restored", visibilityRestored,
                            detail: ["applications": applicationVisibilityEvidence()])
                try await targetCommand("show", finalPhase: "ordinary")
                emptyDesktop["status"] = "PASS"
                emptyDesktop["applicationRestorationConfirmed"] = true
            }
            // A disposable coverage surface is explicitly created only
            // after the selector and its raised controls are already live.
            let hostedModes = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24_OWNED_MODES"] == nonce && Self.hostedCaptureFixture
            func ownedCommand(_ action: String, phase: String) async throws {
                let id = try sendTarget(action)
                let deadline = ContinuousClock.now.advanced(by: .seconds(12))
                while ContinuousClock.now < deadline {
                    let target = try readTarget()
                    if target.command == id && target.phase == phase { return }
                    if target.phase.hasSuffix("failed") { break }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw Failure("Owned target did not complete " + action)
            }
            func closeCaptureCover() async throws {
                try await ownedCommand("capture-cover-close", phase: "ordinary")
                guard try readTarget().captureCover == nil else { throw Failure("Owned cover did not close") }
            }
            if ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24_CAPTURE_CONTINUITY"] == nonce,
               Self.hostedCaptureFixture {
                try await targetCommand("front", finalPhase: "ordinary")
                if let board = primary.window {
                    try await captureRollover(tray: modules.tray, board: board, target: readTarget(),
                        library: library, store: store, output: output, prepareCover: {
                            try await ownedCommand("capture-region-cover", phase: "ordinary")
                            return try readTarget()
                        }, continuityOnly: true)
                    try await closeCaptureCover()
                } else {
                    try JSONSerialization.data(withJSONObject: ["status": "NOT_RUN",
                        "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                        "reason": "The ordinary owned board did not return."]).write(
                        to: output.appendingPathComponent("capture-continuity.json"), options: .atomic)
                }
            }
            if ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V24_CAPTURE_ROLLOVER"] == nonce {
                try await targetCommand("front", finalPhase: "ordinary")
                if let board = primary.window {
                    var prepareCover: (@MainActor () async throws -> Target)?
                    if hostedModes {
                        prepareCover = {
                            try await ownedCommand("capture-region-cover", phase: "ordinary")
                            return try readTarget()
                        }
                    } else { prepareCover = nil }
                    try await captureRollover(tray: modules.tray, board: board, target: readTarget(),
                                             library: library, store: store, output: output, prepareCover: prepareCover)
                    if hostedModes { try await closeCaptureCover() }
                } else {
                    let result = ["status": "NOT_RUN", "reason": "The ordinary owned board did not return."]
                    try JSONSerialization.data(withJSONObject: result).write(
                        to: output.appendingPathComponent("capture-rollover.json"), options: .atomic)
                }
            }
            if hostedModes {
                var cases: [[String: Any]] = []
                do {
                    try await ownedCommand("capture-witness", phase: "ordinary")
                    if let board = primary.window {
                        cases.append(try await commitOwnedCaptureMode(.window, tray: modules.tray, board: board,
                            target: readTarget(), library: library, store: store))
                    } else { cases.append(["mode": "window", "status": "NOT_RUN", "reason": "Owned ordinary board unavailable."]) }
                    try await ownedCommand("enter", phase: "fullscreen")
                    let deadline = ContinuousClock.now.advanced(by: .seconds(8))
                    var board: NSWindow?
                    while ContinuousClock.now < deadline {
                        await host.refreshDesktop(); refresh()
                        if nativeTargetObserved(), let panel = fullscreenPanel(), panel.isVisible && panel.isOnActiveSpace {
                            board = panel; break
                        }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    if let board {
                        cases.append(try await commitOwnedCaptureMode(.fullScreen, tray: modules.tray, board: board,
                            target: readTarget(), library: library, store: store))
                    } else {
                        cases.append(["mode": "fullScreen", "status": "NOT_RUN", "reason": "No observed owned native-fullscreen board."])
                    }
                } catch {
                    let attempted = Set(cases.compactMap { $0["mode"] as? String })
                    for mode in ["window", "fullScreen"] where !attempted.contains(mode) {
                        cases.append(["mode": mode, "status": "NOT_RUN", "reason": error.localizedDescription])
                    }
                }
                // Restore the independent target's ordinary presentation before
                // returning to the existing acceptance cleanup path.
                if (try? readTarget().nativeFullscreen) == true {
                    do { try await ownedCommand("exit", phase: "ordinary") }
                    catch {
                        if let index = cases.firstIndex(where: { $0["mode"] as? String == "fullScreen" }),
                           cases[index]["status"] as? String != "FAIL" {
                            cases[index]["status"] = "PARTIAL"
                            cases[index]["reason"] = "Owned native fullscreen return could not be confirmed."
                        }
                    }
                }
                // Full Screen is the product's whole-display mode, independent
                // of whether an application occupies a native fullscreen Space.
                // Preserve the original native-Space result; if it could not
                // safely run, try a separate full-display opaque synthetic cover.
                if cases.first(where: { $0["mode"] as? String == "fullScreen" })?["status"] as? String == "NOT_RUN",
                   (try? readTarget().nativeFullscreen) == false {
                    do {
                        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
                        var board: NSWindow?
                        while ContinuousClock.now < deadline {
                            await host.refreshDesktop(); refresh()
                            if ordinaryObserved(), let panel = primary.window, panel.isVisible { board = panel; break }
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        if let board {
                            cases.append(try await commitOwnedCaptureMode(.fullScreen, tray: modules.tray, board: board,
                                target: readTarget(), library: library, store: store, prepareCover: {
                                    try await ownedCommand("capture-display-cover", phase: "ordinary")
                                    return try readTarget()
                                }))
                            try await closeCaptureCover()
                        } else {
                            cases.append(["mode": "fullScreenDisplay", "status": "NOT_RUN", "reason": "Ordinary board did not return."])
                        }
                    } catch {
                        if let index = cases.firstIndex(where: { $0["mode"] as? String == "fullScreenDisplay" }) {
                            if cases[index]["status"] as? String != "FAIL" {
                                cases[index]["status"] = "PARTIAL"; cases[index]["reason"] = error.localizedDescription
                            }
                        } else { cases.append(["mode": "fullScreenDisplay", "status": "NOT_RUN", "reason": error.localizedDescription]) }
                    }
                } else {
                    cases.append(["mode": "fullScreenDisplay", "status": "NOT_RUN",
                                  "reason": "Not a fallback for an actual product failure or an already completed native-Space capture."])
                }
                try JSONSerialization.data(withJSONObject: [
                    "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                    "cases": cases, "scope": "Only the disposable owned target and hosted single-display fixture. Original PNGs not copied to evidence."
                ], options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("capture-owned-modes.json"),
                    options: .atomic)
            }
            writeReceipt("PASS")
        } catch {
            if let failure = error as? Failure, let predicates = failure.targetPredicates, let values = failure.targetValues {
                targetIdentityFailure = ["predicates": predicates, "values": values,
                    "failedPredicates": predicates.filter { !$0.value }.map(\.key).sorted()]
            }
            var observedFailure = evidence()
            if let window = fullscreenPanel() {
                observedFailure["fullscreenPanel"] = [
                    "number": window.windowNumber, "frame": NSStringFromRect(window.frame),
                    "visibleDomainIDs": UnifiedWorkbenchAcceptance.visibleDomainIDs(in: window).sorted(),
                    "nodes": UnifiedWorkbenchAcceptance.nativeAccessibilityDiagnostics(in: window)]
            }
            modules.tray.collapseMenu()
            let visibilityRestored = await restoreApplications()
            if applicationVisibility.contains(where: \.restorationOwed) {
                checks.append(["name": "failure-cleanup-application-visibility-observed",
                               "passed": visibilityRestored, "detail": ["applications": applicationVisibilityEvidence()]])
            }
            if emptyDesktop["status"] as? String == "RUNNING" { emptyDesktop["status"] = "FAIL" }
            if let window = fullscreenPanel() { try? await picture("failed-fullscreen-state", window) }
            else if let window = primary.window, window.isVisible { try? await picture("failed-ordinary-state", window) }
            if (try? readTarget().phase) == "ordinary-hidden" {
                try? await targetCommand("show", finalPhase: "ordinary")
            } else { try? await targetCommand("exit", finalPhase: "ordinary") }
            checks.append(["name": "failure-context-before-target-cleanup", "passed": false, "detail": observedFailure])
            writeReceipt("FAIL", error: error.localizedDescription)
            throw error
        }
    }


    /// Opt-in disposable same-package acceptance. It never sends events to
    /// Apple Screenshot or to a non-owned application. The independent opaque
    /// fixture must cover the entire candidate region, not just its endpoints.
    private static func captureRollover(tray: TrayModule, board: NSWindow, target: Target,
                                        library: URL, store: QueueStore, output: URL,
                                        prepareCover: (@MainActor () async throws -> Target)? = nil,
                                        continuityOnly: Bool = false) async throws {
        var receipt: [String: Any] = ["status": "NOT_RUN", "postedEvents": 0,
            "scope": continuityOnly ? "Only the independently captured owned selector alpha during a cancelled physical drag; not display composition"
                : "Nearpane region mode via real local input; six authored crops, original PNGs and tray-only samples",
            "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown"]
        var rounds: [[String: Any]] = []
        var posted = 0
        defer {
            receipt["rounds"] = rounds
            receipt["postedEvents"] = posted
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent(continuityOnly ? "capture-continuity.json" : "capture-rollover.json"),
                                options: .atomic)
            }
            tray.collapseMenu()
        }
        func unavailable(_ reason: String) { receipt["reason"] = reason }
        guard target.visible, target.phase == "ordinary", !target.nativeFullscreen,
              tray.visibleIDs.isEmpty, try await store.assets(includeUsed: true).isEmpty,
              CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess(),
              let main = NSScreen.screens.first, board.isVisible else {
            unavailable("Owned ordinary fixture, empty disposable tray, board or existing macOS permissions unavailable.")
            return
        }
        func quartz(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: main.frame.maxY - point.y) }
        let frame = CGRect(x: target.frame[0], y: target.frame[1], width: target.frame[2], height: target.frame[3])
        // The hosted stripes deliberately cross x=25% of the cover. Each
        // crop samples both sides of this authored boundary, not just its size.
        let boundary = frame.minX + frame.width / 4
        let p = CGPoint(x: prepareCover == nil ? ceil(frame.minX + frame.width * 0.20) : floor(boundary) - 40,
                        y: ceil(frame.minY + frame.height * 0.20))
        let maxRect = CGRect(x: p.x, y: p.y, width: 200, height: 128)
        let expectedFixtureFrame = CGRect(origin: quartz(CGPoint(x: frame.minX, y: frame.maxY)), size: frame.size)
        guard frame.insetBy(dx: 20, dy: 40).contains(maxRect),
              main.frame.contains(maxRect), board.screen?.frame == main.frame,
              !board.frame.intersects(maxRect) else {
            unavailable("No approved input/capture rectangle wholly inside the owned primary-screen fixture.")
            return
        }
        var fixtureID = target.windowID
        var fixtureLevel: Int?
        struct Surface {
            let id: Int
            let pid: Int32
            let level: Int
            let frame: CGRect
            let alpha: Double
        }
        var surfaceDenial: [String: Any] = [:]
        func surfaceProof(_ region: CGRect) -> (overlay: Surface, fixture: Surface)? {
            let roi = CGRect(origin: quartz(CGPoint(x: region.minX, y: region.maxY)), size: region.size)
            guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID) as? [[String: Any]] else {
                surfaceDenial = ["reason": "missing-windowserver-list"]
                return nil
            }
            var covering: [Surface] = []
            for item in list {
                guard let alpha = (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                      let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds), alpha.isFinite,
                      [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) else {
                    surfaceDenial = ["reason": "unreadable-windowserver-row-geometry"]
                    return nil
                }
                guard alpha > 0, rect.intersects(roi) else { continue }
                guard let id = (item[kCGWindowNumber as String] as? NSNumber)?.intValue,
                      let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      let level = (item[kCGWindowLayer as String] as? NSNumber)?.intValue else {
                    surfaceDenial = ["reason": "unreadable-intersecting-window-identity"]
                    return nil
                }
                covering.append(.init(id: id, pid: pid, level: level, frame: rect, alpha: alpha))
                if id == fixtureID && pid == target.pid { break }
            }
            guard covering.count == 2, let overlay = covering.first, let fixture = covering.last,
                  overlay.pid == getpid(), overlay.level == InteractiveScreenshotController.selectionWindowLevel.rawValue,
                  overlay.frame.contains(roi), fixture.id == fixtureID, fixture.pid == target.pid,
                  fixture.alpha == 1, fixture.frame.contains(roi),
                  fixtureLevel.map({ fixture.level == $0 && fixture.frame == expectedFixtureFrame }) != false,
                  NSApp.windows.contains(where: { $0.windowNumber == overlay.id && $0.isVisible && $0 is NSPanel })
            else {
                surfaceDenial = ["reason": "stack-proof-rejected", "intersectingCount": covering.count,
                    "stack": covering.prefix(8).map { row in
                        var facts: [String: Any] = ["owner": row.pid == getpid() ? "host"
                            : (row.pid == target.pid && row.id == fixtureID ? "fixture" : "other"),
                         "level": row.level, "coversROI": row.frame.contains(roi)]
                        if row.pid != getpid() && (row.pid != target.pid || row.id != fixtureID) {
                            facts["identityEvidence"] = Self.coverageRole(pid: row.pid, level: row.level)
                        }
                        return facts
                    }]
                return nil
            }
            surfaceDenial = [:]
            return (overlay, fixture)
        }

        // The existing board click helper also witnesses WindowServer delivery.
        // Do not call it before checking that its live control belongs to the panel.
        func safeBoardControl(_ id: String) -> Bool {
            guard let control = physicalControlFrame(id, in: board) else { return false }
            return NSWindow.windowNumber(at: CGPoint(x: control.midX, y: control.midY),
                                         belowWindowWithWindowNumber: 0) == board.windowNumber
        }

        let camera = "nearpane-domain-" + BuiltinCatalog.screenshots
        guard safeBoardControl(camera) else { unavailable("The owned camera control is not topmost."); return }
        do { try await click(camera, in: board, requireTopmost: true) }
        catch { unavailable("The owned camera click had no verified result."); return }
        let regionControl = "tray-capture-mode-region"
        let modeDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !safeBoardControl(regionControl), ContinuousClock.now < modeDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard safeBoardControl(regionControl) else { unavailable("The owned Region mode control is not topmost."); return }
        do { try await click(regionControl, in: board, requireTopmost: true) }
        catch { unavailable("The owned Region mode click had no verified result."); return }
        guard tray.captureSelection == .region, tray.captureSessionActive else {
            unavailable("The product did not enter Region mode."); return
        }

        if let prepareCover {
            do {
                let observed = try await prepareCover()
                guard observed.pid == target.pid, observed.windowID == target.windowID,
                      let cover = validatedCover(observed, kind: "region", expected: frame) else {
                    unavailable("Hosted opaque region cover geometry/identity not proved."); return
                }
                fixtureID = cover.windowID; fixtureLevel = cover.level
                receipt["hostedCover"] = ["windowID": cover.windowID, "level": cover.level,
                                         "frame": NSStringFromRect(frame), "pattern": "four authored vertical sRGB stripes"]
            } catch { unavailable(error.localizedDescription); return }
        }

        if continuityOnly {
            guard prepareCover != nil, hostedCaptureFixture, fixtureLevel != nil else {
                unavailable("Selector continuity requires the independently proved opaque hosted cover."); return
            }
            let before = try await store.assets(includeUsed: true).map(\.id)
            let padded = maxRect.insetBy(dx: -2, dy: -2)
            func continuityProof() -> NSWindow? {
                guard let pair = surfaceProof(padded) else { return nil }
                guard let panel = NSApp.windows.first(where: { $0.windowNumber == pair.overlay.id }),
                      panel.isVisible, panel is NSPanel, !panel.isOpaque,
                      String(describing: type(of: panel)) == "InteractiveScreenshotSelectionPanel",
                      panel.contentView.map({ String(describing: type(of: $0)) }) == "InteractiveScreenshotSelectionView",
                      panel.level == InteractiveScreenshotController.selectionWindowLevel else {
                    surfaceDenial = ["reason": "unconfirmed-owned-selector-class-or-state"]
                    return nil
                }
                return panel
            }
            // The target's orderFront/manifest may precede WindowServer
            // publication. As in the six-region fixture, allow only a bounded
            // wait for the original strict stack; never reorder or admit an
            // unknown intersecting surface. Require two consecutive samples
            // of the same real panel before opening any stream or drag.
            let started = ProcessInfo.processInfo.systemUptime
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            var attempts = 0, consecutive = 0
            var firstDenial: [String: Any]? = nil, lastDenial: [String: Any]? = nil
            var previous: (panel: NSWindow, frame: CGRect, scale: CGFloat)? = nil
            let origin = CGPoint(x: maxRect.minX + 66, y: maxRect.minY + 42)
            while ContinuousClock.now < deadline {
                attempts += 1
                var valid: NSWindow? = nil
                if let panel = continuityProof() {
                    if !CGPreflightScreenCaptureAccess() || !CGPreflightPostEventAccess() {
                        surfaceDenial = ["reason": "existing-capture-or-input-permission-unavailable"]
                    } else if CGEventSource.buttonState(.combinedSessionState, button: .left) {
                        surfaceDenial = ["reason": "left-button-busy"]
                    } else if !tray.captureSessionActive || tray.captureSelection != .region ||
                              NSScreen.screens.count != 1 || panel.screen?.frame != main.frame {
                        surfaceDenial = ["reason": "selector-or-single-display-state-changed"]
                    } else if NSWindow.windowNumber(at: origin, belowWindowWithWindowNumber: 0) != panel.windowNumber {
                        surfaceDenial = ["reason": "appkit-topmost-not-overlay"]
                    } else { valid = panel }
                }
                if let panel = valid {
                    if let previous, previous.panel === panel, previous.frame == panel.frame,
                       previous.scale == panel.backingScaleFactor { consecutive += 1 }
                    else { consecutive = 1 }
                    previous = (panel, panel.frame, panel.backingScaleFactor)
                    if consecutive == 2 { break }
                } else {
                    if firstDenial == nil { firstDenial = surfaceDenial }
                    lastDenial = surfaceDenial; previous = nil; consecutive = 0
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            let qualified = consecutive == 2
            receipt["preflight"] = ["attempts": attempts,
                "waitMS": (ProcessInfo.processInfo.systemUptime - started) * 1000,
                "qualified": qualified, "consecutiveStrictProofs": consecutive,
                "firstDenial": firstDenial as Any? ?? NSNull(),
                "lastDenial": lastDenial as Any? ?? NSNull()]
            let result: [String: Any]
            if qualified {
                result = await observeSelectionContinuity(tray: tray, roi: maxRect, main: main, proof: continuityProof)
            } else {
                result = ["status": "NOT_RUN", "postedEvents": 0, "dragEvents": [], "frames": [],
                          "reason": "The original strictly owned selector/cover stack did not settle within the preflight bound."]
            }
            for (key, value) in result { receipt[key] = value }
            posted = result["postedEvents"] as? Int ?? 0
            let after = try await store.assets(includeUsed: true).map(\.id)
            receipt["originalsUnchanged"] = before == after && tray.visibleIDs.isEmpty
            if receipt["originalsUnchanged"] as? Bool != true {
                receipt["status"] = "FAIL"; unavailable("The cancelled gesture changed the original archive.")
            }
            if !surfaceDenial.isEmpty { receipt["surfaceDenial"] = surfaceDenial }
            return
        }
        var ids: [UUID] = []
        for index in 1...6 {
            let width = CGFloat(136 + index * 8), height = CGFloat(88 + index * 4)
            let area = CGRect(origin: p, size: CGSize(width: width, height: height))
            let end = CGPoint(x: area.maxX, y: area.maxY)
            let middle = CGPoint(x: area.midX, y: area.midY)
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            var initial: (overlay: Surface, fixture: Surface)?
            while initial == nil, ContinuousClock.now < deadline {
                initial = surfaceProof(area.insetBy(dx: -2, dy: -2))
                if initial == nil { try await Task.sleep(for: .milliseconds(25)) }
            }
            guard let initial, !CGEventSource.buttonState(.combinedSessionState, button: .left),
                  NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) == initial.overlay.id else {
                receipt["status"] = posted == 0 ? "NOT_RUN" : "PARTIAL"
                receipt["surfaceDenial"] = initial == nil ? surfaceDenial : [
                    "reason": CGEventSource.buttonState(.combinedSessionState, button: .left)
                        ? "left-button-busy" : "appkit-topmost-not-overlay"]
                unavailable("Cannot prove that every pixel is covered by the Nearpane overlay and independent opaque fixture.")
                return
            }
            let tag = Int64.random(in: 1...Int64.max)
            let started = ProcessInfo.processInfo.systemUptime
            func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime - started) * 1_000 }
            var delivered: [CGEventType] = []
            var events: [[String: Any]] = []
            var wrongWindow = false
            let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
                MainActor.assumeIsolated {
                    guard let native = event.cgEvent, native.getIntegerValueField(.eventSourceUserData) == tag else { return }
                    guard event.windowNumber == initial.overlay.id else { wrongWindow = true; return }
                    delivered.append(native.type)
                    events.append(["kind": "received", "type": native.type.rawValue,
                                   "window": event.windowNumber, "ms": elapsed()])
                }
                return event
            }
            var down = false
            var releaseMS: Double?
            var last = p
            func post(_ type: CGEventType, at point: CGPoint) -> Bool {
                guard let proof = surfaceProof(area.insetBy(dx: -2, dy: -2)),
                      proof.overlay.id == initial.overlay.id, proof.overlay.frame == initial.overlay.frame,
                      proof.fixture.frame == initial.fixture.frame,
                      NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == initial.overlay.id,
                      let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: quartz(point),
                                          mouseButton: .left) else { return false }
                event.setIntegerValueField(.eventSourceUserData, value: tag)
                let timestamp = elapsed()
                events.append(["kind": "posted", "type": type.rawValue, "ms": timestamp,
                               "overlayFrame": NSStringFromRect(proof.overlay.frame), "point": NSStringFromPoint(point)])
                posted += 1
                if type == .leftMouseUp { releaseMS = timestamp }
                event.post(tap: .cghidEventTap)
                last = point
                return true
            }
            func wait(_ type: CGEventType, times: Int = 1) async throws -> Bool {
                let delivery = ContinuousClock.now.advanced(by: .milliseconds(650))
                while !wrongWindow, delivered.filter({ $0 == type }).count < times,
                      ContinuousClock.now < delivery {
                    try await Task.sleep(for: .milliseconds(8))
                }
                return !wrongWindow && delivered.filter { $0 == type }.count == times
            }
            let roiSampler = Task { @MainActor in
                if index < 4 { return [CaptureRolloverSample]() }
                return await captureRolloverSamples(board, index: index, output: output, started: started,
                                                   visibleIDs: { tray.visibleIDs })
            }
            defer {
                roiSampler.cancel()
                if down {
                    // Cancel the incomplete selector first. A cleanup
                    // mouse-up must never commit even an owned synthetic crop.
                    tray.collapseMenu()
                    if let release = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                                             mouseCursorPosition: quartz(last), mouseButton: .left) {
                        release.setIntegerValueField(.eventSourceUserData, value: tag)
                        release.postToPid(getpid())
                    }
                }
                if let monitor { NSEvent.removeMonitor(monitor) }
            }
            down = post(.leftMouseDown, at: p)
            guard down, try await wait(.leftMouseDown),
                  post(.leftMouseDragged, at: middle), try await wait(.leftMouseDragged),
                  post(.leftMouseDragged, at: end), try await wait(.leftMouseDragged, times: 2),
                  post(.leftMouseUp, at: end) else {
                receipt["status"] = posted == 0 ? "NOT_RUN" : "PARTIAL"
                rounds.append(["shot": index, "events": events])
                unavailable("Stopped physical gesture: exact owned target proof or local input delivery was lost.")
                return
            }
            down = false
            guard try await wait(.leftMouseUp), let releaseMS else {
                receipt["status"] = "PARTIAL"
                rounds.append(["shot": index, "events": events])
                unavailable("Physical mouse-up was not witnessed on the verified overlay.")
                return
            }
            let through = ContinuousClock.now.advanced(by: .seconds(4))
            var added: [AssetRecord] = []
            while ContinuousClock.now < through {
                if prepareCover != nil && (surfaceProof(area.insetBy(dx: -2, dy: -2)) == nil || !CGPreflightScreenCaptureAccess()) {
                    receipt["status"] = "PARTIAL"; receipt["surfaceDenial"] = surfaceDenial
                    rounds.append(["shot": index, "events": events])
                    unavailable("Owned ROI coverage or permission changed during exposure; original not inspected."); return
                }
                added = try await store.assets(includeUsed: true).filter { !ids.contains($0.id) }
                if added.count > 1 || (added.count == 1 && tray.visibleIDs.last == added.first?.id) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            guard added.count == 1, let row = added.first, tray.visibleIDs.last == row.id else {
                receipt["status"] = "FAIL"
                rounds.append(["shot": index, "events": events, "visibleIDs": tray.visibleIDs.map(\.uuidString)])
                unavailable("Owned gesture was delivered but a single new original did not arrive in the tray.")
                return
            }
            let trayObservedMS = elapsed()
            let image = row.image
            let png = library.appendingPathComponent("media", isDirectory: true).appendingPathComponent(image.fileName)
            let filenameValid = !image.fileName.isEmpty && !image.fileName.contains("/") && !image.fileName.contains("..")
            let original: Data? = filenameValid && png.resolvingSymlinksInPath() == png.standardizedFileURL
                ? (try? Data(contentsOf: png)) : nil
            let digest = original.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
            let decoder = original.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
            let properties = decoder.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] }
            let pixelWidth = (properties?[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? -1
            let pixelHeight = (properties?[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? -1
            let pattern = prepareCover != nil ? decoder.map {
                Self.witnessPixels($0, samples: [(x: 16 / Double(width), y: 0.5, color: 0),
                                                 (x: 64 / Double(width), y: 0.5, color: 1)])
            } : nil
            let originalsQualified = digest == image.sha256 &&
                pixelWidth == Int((width * main.backingScaleFactor).rounded()) &&
                pixelHeight == Int((height * main.backingScaleFactor).rounded()) &&
                (prepareCover == nil || pattern?.matched == true)
            ids.append(row.id)
            let orderMatches = tray.visibleIDs == Array(ids.suffix(4))
            let samples = await roiSampler.value
            rounds.append(["shot": index, "events": events, "originalID": row.id.uuidString,
                           "originalSHA256": digest ?? "unavailable", "width": pixelWidth, "height": pixelHeight,
                           "trayOrderMatches": orderMatches, "originalQualified": originalsQualified,
                           "authoredStripeSamplesRGBA": pattern?.pixels as Any? ?? NSNull(),
                           "releaseMS": releaseMS, "firstObservedInTrayMS": trayObservedMS,
                           "releaseToObservedTrayMS": trayObservedMS - releaseMS,
                           "overlayAfterTray": surfaceProof(area.insetBy(dx: -2, dy: -2)).map {
                               ["windowID": $0.overlay.id, "frame": NSStringFromRect($0.overlay.frame)] as [String: Any]
                           } as Any? ?? NSNull(),
                           "visibleIDs": tray.visibleIDs.map(\.uuidString),
                           "trayOnlySamples": samples.map(\.json)])
            guard originalsQualified, orderMatches, tray.captureSelection == .region else {
                receipt["status"] = "FAIL"
                unavailable("Delivered capture did not preserve original dimensions/hash, authored color boundary, tray order or Region mode.")
                return
            }
        }
        guard safeBoardControl("tray-capture-cancel") else {
            receipt["status"] = "PARTIAL"; unavailable("All six captures qualified, but owned in-place X not topmost."); return
        }
        do { try await click("tray-capture-cancel", in: board, requireTopmost: true) }
        catch { receipt["status"] = "PARTIAL"; unavailable("X delivery could not be witnessed."); return }
        let closed = ContinuousClock.now.advanced(by: .seconds(2))
        while tray.captureSessionActive, ContinuousClock.now < closed { try await Task.sleep(for: .milliseconds(20)) }
        let stored = try await store.assets(includeUsed: true).map(\.id)
        receipt["status"] = !tray.captureSessionActive && Set(stored) == Set(ids) && tray.visibleIDs == Array(ids.suffix(4))
            ? "PASS" : "FAIL"
        receipt["distinctOriginals"] = Set(stored).count
        receipt["activeAfterX"] = tray.captureSessionActive
        receipt["visualScope"] = "Sparse, timestamped tray-only IOSurface stills; not continuous overlay video."
    }

    private static func witnessPixels(_ source: CGImageSource,
        samples: [(x: Double, y: Double, color: Int)]) -> (matched: Bool, pixels: [[Int]]) {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width >= 40, image.height >= 40,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return (false, []) }
        let colors = [[204, 20, 31], [26, 189, 38], [31, 61, 214], [212, 184, 20]]
        var observed: [[Int]] = []
        for sample in samples {
            guard colors.indices.contains(sample.color), (0.05...0.95).contains(sample.x),
                  (0.05...0.95).contains(sample.y) else { return (false, observed) }
            let region = CGRect(x: Int(Double(image.width) * sample.x) - 2,
                                y: Int(Double(image.height) * sample.y) - 2, width: 5, height: 5)
            guard let patch = image.cropping(to: region) else { return (false, observed) }
            var pixel = [UInt8](repeating: 0, count: 4)
            let rendered = pixel.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.interpolationQuality = .high
                context.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            let values = pixel.map(Int.init)
            observed.append(values)
            guard rendered, values[3] >= 245,
                  zip(values.prefix(3), colors[sample.color]).allSatisfy({ abs($0.0 - $0.1) <= 30 }) else {
                return (false, observed)
            }
        }
        return (true, observed)
    }

    /// Additional opt-in hosted case: submit one real native click in each
    /// non-region mode. Every full-display pixel must be covered by the owned
    /// opaque fixture, except Host-only surfaces excluded by the real backend.
    /// Any ambiguous external surface stops the trial; no screenshot or event
    /// may be sent to a personal session or an unknown window.
    private static func commitOwnedCaptureMode(_ mode: TrayCapture, tray: TrayModule, board: NSWindow,
        target: Target, library: URL, store: QueueStore,
        prepareCover: (@MainActor () async throws -> Target)? = nil) async throws -> [String: Any] {
        let full = mode == .fullScreen
        let coveredDisplay = full && prepareCover != nil
        var targetID = target.windowID
        var coverLevel: Int?
        var result: [String: Any] = ["mode": coveredDisplay ? "fullScreenDisplay" : (full ? "fullScreen" : "window"),
                                     "status": "NOT_RUN", "targetWindowID": targetID, "postedEvents": 0]
        func unavailable(_ reason: String, status: String = "NOT_RUN") -> [String: Any] {
            result["reason"] = reason; result["status"] = status; return result
        }
        defer { tray.collapseMenu() }
        do {
        guard hostedCaptureFixture, target.captureWitness == true, target.visible,
              target.nativeFullscreen == (full && !coveredDisplay),
              target.phase == (full && !coveredDisplay ? "fullscreen" : "ordinary"),
              CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess(),
              NSScreen.screens.count == 1, let screen = NSScreen.screens.first,
              board.isVisible, board.screen?.frame == screen.frame, !tray.captureSessionActive else {
            return unavailable("Owned authored target, single display, idle selector or existing permissions unavailable.")
        }
        let frame = coveredDisplay ? screen.frame : CGRect(x: target.frame[0], y: target.frame[1], width: target.frame[2], height: target.frame[3])
        func quartz(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: screen.frame.maxY - p.y) }
        let actualTarget = CGRect(origin: quartz(CGPoint(x: frame.minX, y: frame.maxY)), size: frame.size)
        let actualDisplay = CGRect(origin: quartz(CGPoint(x: screen.frame.minX, y: screen.frame.maxY)), size: screen.frame.size)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard frame.width >= 200, frame.height >= 160, screen.frame.contains(frame),
              !board.frame.insetBy(dx: -8, dy: -8).contains(point),
              !full || actualTarget == actualDisplay else {
            return unavailable("Target geometry is not an entirely owned display or safe window centre.")
        }
        // Window capture uses a single -l window ID; full display capture
        // excludes this Host only. Unknown rows cannot be treated as harmless.
        func safeStack() -> Bool {
            guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]] else { return false }
            for row in rows {
                guard let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha.isFinite,
                      let raw = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: raw),
                      [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite),
                      let id = (row[kCGWindowNumber as String] as? NSNumber)?.intValue,
                      let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      let level = (row[kCGWindowLayer as String] as? NSNumber)?.intValue else {
                    result["coverageDenial"] = ["reason": "unreadable-windowserver-row"]; return false
                }
                guard alpha > 0, !rect.isEmpty else { continue }
                if pid == target.pid && id == targetID {
                    let match = rect == actualTarget && alpha == 1 && coverLevel.map({ $0 == level }) != false
                    if !match { result["coverageDenial"] = ["reason": "owned-surface-frame-opacity-level"] }
                    else { result.removeValue(forKey: "coverageDenial") }
                    return match
                }
                if full && rect.intersects(actualDisplay) && pid != getpid() {
                    result["coverageDenial"] = ["reason": "foreign-surface-before-owned-cover",
                        "coversDisplay": rect.contains(actualDisplay),
                        "identityEvidence": Self.coverageRole(pid: pid, level: level)]
                    return false
                }
            }
            return false
        }
        if !coveredDisplay && !safeStack() {
            return unavailable("The WindowServer inventory does not prove the exact owned capture scope.")
        }
        func patternFacts(_ source: CGImageSource) -> (matched: Bool, pixels: [[Int]]) {
            Self.witnessPixels(source, samples: [0.35, 0.65].flatMap { y in
                (0..<4).map { (x: (Double($0) + 0.5) / 4, y: y, color: $0) }
            })
        }
        func size(_ source: CGImageSource) -> [Int]? {
            guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let w = (p[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
                  let h = (p[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
                  w > 0, h > 0 else { return nil }
            return [w, h]
        }
        let expectedSize: [Int]
        if full {
            expectedSize = [Int((frame.width * screen.backingScaleFactor).rounded()),
                            Int((frame.height * screen.backingScaleFactor).rounded())]
        } else {
            // Native -l includes macOS's actual window shadow, so a logical
            // NSWindow-size guess cannot be the pixel contract. Observe the
            // same synthetic window directly once with the fixed public CLI.
            let temporary = FileManager.default.temporaryDirectory
                .appendingPathComponent("nearpane-owned-window-reference-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false,
                                                     attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: temporary) }
            let png = temporary.appendingPathComponent("reference.png")
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            child.arguments = ["-x", "-t", "png", "-l", String(target.windowID), png.path]
            child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
            do { try child.run() } catch { return unavailable("The system's exact owned-window reference could not run.") }
            let limit = ContinuousClock.now.advanced(by: .seconds(5))
            while child.isRunning && ContinuousClock.now < limit && safeStack() {
                try await Task.sleep(for: .milliseconds(40))
            }
            if child.isRunning {
                child.terminate()
                let cleanup = ContinuousClock.now.advanced(by: .milliseconds(500))
                while child.isRunning && ContinuousClock.now < cleanup { try? await Task.sleep(for: .milliseconds(20)) }
                if child.isRunning {
                    Darwin.kill(child.processIdentifier, SIGKILL)
                    let killed = ContinuousClock.now.advanced(by: .milliseconds(300))
                    while child.isRunning && ContinuousClock.now < killed { try? await Task.sleep(for: .milliseconds(20)) }
                }
                return unavailable("Owned-window reference timed out or lost its scope.")
            }
            guard child.terminationStatus == 0, safeStack(),
                  let source = CGImageSourceCreateWithURL(png as CFURL, nil), let dimensions = size(source),
                  patternFacts(source).matched else { return unavailable("Owned-window reference dimensions or authored stripes not verified.") }
            expectedSize = dimensions
        }
        result["expectedPixels"] = expectedSize
        let originalIDs = Set(try await store.assets(includeUsed: true).map(\.id))
        func boardClick(_ id: String) async -> Bool {
            let limit = ContinuousClock.now.advanced(by: .seconds(2))
            while ContinuousClock.now < limit {
                if let control = physicalControlFrame(id, in: board),
                   NSWindow.windowNumber(at: CGPoint(x: control.midX, y: control.midY), belowWindowWithWindowNumber: 0) == board.windowNumber {
                    do { try await click(id, in: board, requireTopmost: true); return true } catch { return false }
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return false
        }
        guard await boardClick("nearpane-domain-" + BuiltinCatalog.screenshots) else {
            return unavailable("The native camera control is not an observed owned hit.")
        }
        if full {
            guard await boardClick("tray-capture-mode-fullScreen") else {
                return unavailable("The native full-screen mode control is not an observed owned hit.")
            }
        }
        guard tray.captureSelection == mode, tray.captureSessionActive else { return unavailable("Requested mode did not activate.") }
        if let prepareCover, coveredDisplay {
            do {
                let observed = try await prepareCover()
                guard observed.pid == target.pid, observed.windowID == target.windowID,
                      let cover = validatedCover(observed, kind: "display", expected: frame) else {
                    return unavailable("Hosted full-display cover is not a proved opaque, exact full-display surface.")
                }
                targetID = cover.windowID; coverLevel = cover.level
                result["targetWindowID"] = targetID
                result["hostedCover"] = ["windowID": targetID, "level": cover.level, "frame": NSStringFromRect(frame),
                                         "pattern": "four authored vertical sRGB stripes"]
            } catch { return unavailable(error.localizedDescription) }
        }
        guard safeStack() else { return unavailable("The WindowServer inventory does not prove the exact owned capture scope.") }
        func ownedOverlay() -> Int? {
            guard safeStack(), !CGEventSource.buttonState(.combinedSessionState, button: .right) else { return nil }
            let id = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
            guard id > 0, NSApp.windows.contains(where: {
                $0.windowNumber == id && $0.isVisible && $0 is NSPanel &&
                    $0.level.rawValue == InteractiveScreenshotController.selectionWindowLevel.rawValue
            }) else { return nil }
            // Identical native hit contract: skip this Host's windows only.
            // The first foreign hit must be the exact independently owned ID.
            let own = Set(NSApp.windows.map(\.windowNumber).filter { $0 > 0 })
            var below = id, visited = Set([id])
            while visited.count <= own.count {
                let hit = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: below)
                guard hit > 0, visited.insert(hit).inserted else { return nil }
                if !own.contains(hit) { return hit == targetID ? id : nil }
                below = hit
            }
            return nil
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var overlay = ownedOverlay()
        while overlay == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25)); overlay = ownedOverlay()
        }
        guard let overlay, !CGEventSource.buttonState(.combinedSessionState, button: .left) else {
            return unavailable("No verified product selector and exact owned target hit.")
        }
        let tag = Int64.random(in: 1...Int64.max)
        var received: [CGEventType] = [], posted = 0
        var held = false
        defer {
            if held {
                // Cancel first so targeted cleanup cannot confirm a stale shot.
                tray.collapseMenu()
                if let release = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                    mouseCursorPosition: quartz(point), mouseButton: .left) {
                    release.setIntegerValueField(.eventSourceUserData, value: tag); release.postToPid(getpid())
                }
            }
        }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            MainActor.assumeIsolated {
                if event.windowNumber == overlay, let native = event.cgEvent,
                   native.getIntegerValueField(.eventSourceUserData) == tag { received.append(native.type) }
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        func post(_ type: CGEventType) -> Bool {
            guard ownedOverlay() == overlay, let event = CGEvent(mouseEventSource: nil, mouseType: type,
                mouseCursorPosition: quartz(point), mouseButton: .left) else { return false }
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            event.post(tap: .cghidEventTap); posted += 1; result["postedEvents"] = posted
            held = type == .leftMouseDown
            return true
        }
        func wait(_ type: CGEventType) async throws -> Bool {
            let limit = ContinuousClock.now.advanced(by: .milliseconds(650))
            while !received.contains(type) && ContinuousClock.now < limit && safeStack() {
                try await Task.sleep(for: .milliseconds(8))
            }
            return received.contains(type)
        }
        guard post(.leftMouseDown) else { return unavailable("Mouse-down was not posted to the owned selector.") }
        if !(try await wait(.leftMouseDown)) || !post(.leftMouseUp) {
            return unavailable("Owned input proof was lost before mouse-up.", status: "PARTIAL")
        }
        result["postedEvents"] = posted
        guard try await wait(.leftMouseUp) else { return unavailable("Mouse-up was not witnessed.", status: "PARTIAL") }
        result["receivedEvents"] = received.map(\.rawValue)
        result["overlayWindowID"] = overlay
        let through = ContinuousClock.now.advanced(by: .seconds(8))
        var added: [AssetRecord] = []
        while ContinuousClock.now < through {
            guard safeStack(), CGPreflightScreenCaptureAccess() else {
                return unavailable("Capture scope or existing permission changed during exposure.", status: "PARTIAL")
            }
            added = try await store.assets(includeUsed: true).filter { !originalIDs.contains($0.id) }
            if added.count > 1 || (added.count == 1 && tray.visibleIDs.last == added.first?.id) { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        guard added.count == 1, let row = added.first, tray.visibleIDs.last == row.id else {
            return unavailable("Both owned mouse events delivered but one original did not arrive.", status: "FAIL")
        }
        let image = row.image
        let png = library.appendingPathComponent("media", isDirectory: true).appendingPathComponent(image.fileName)
        guard !image.fileName.isEmpty, !image.fileName.contains("/"), !image.fileName.contains(".."),
              png.resolvingSymlinksInPath() == png.standardizedFileURL,
              let data = try? Data(contentsOf: png), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let dimensions = size(source) else { return unavailable("New owned PNG unreadable.", status: "FAIL") }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let pattern = patternFacts(source)
        result["originalID"] = row.id.uuidString
        result["originalSHA256"] = digest
        result["observedPixels"] = dimensions
        result["authoredStripeSamplesRGBA"] = pattern.pixels
        result["patternMatches"] = pattern.matched
        guard digest == image.sha256, dimensions == expectedSize, pattern.matched,
              tray.captureSessionActive, tray.captureSelection == mode else {
            return unavailable("The original did not match the native-size contract, authored stripe positions, or continuous selection.", status: "FAIL")
        }
        guard await boardClick("tray-capture-cancel") else { return unavailable("Owned X was not available.", status: "PARTIAL") }
        let closed = ContinuousClock.now.advanced(by: .seconds(2))
        while tray.captureSessionActive && ContinuousClock.now < closed { try await Task.sleep(for: .milliseconds(20)) }
        let after = Set(try await store.assets(includeUsed: true).map(\.id))
        result["activeAfterX"] = tray.captureSessionActive
        guard !tray.captureSessionActive, after == originalIDs.union([row.id]) else {
            return unavailable("Cancellation did not preserve exactly the admitted original set.", status: "FAIL")
        }
        result["status"] = "PASS"
        return result
        } catch {
            return unavailable(error.localizedDescription, status: (result["postedEvents"] as? Int ?? 0) > 0 ? "PARTIAL" : "NOT_RUN")
        }
    }

    /// Opt-in separate observation. The existing opaque-cover proof is used
    /// before/after every gesture event. The independent window filter can
    /// never sample the desktop or an unowned window even on a later stack change.
    private static func observeSelectionContinuity(tray: TrayModule, roi: CGRect, main: NSScreen,
        proof: @MainActor () -> NSWindow?) async -> [String: Any] {
        var result: [String: Any] = ["status": "NOT_RUN", "postedEvents": 0, "dragEvents": [], "frames": []]
        guard let panel = proof(), let selectionView = panel.contentView, panel.windowNumber > 0,
              !panel.isOpaque, panel.isVisible, tray.captureSelection == .region, tray.captureSessionActive,
              NSScreen.screens.count == 1, panel.screen?.frame == main.frame, !CGEventSource.buttonState(.combinedSessionState, button: .left),
              CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess() else {
            result["reason"] = "The strictly owned selector/cover/input scope was unavailable."; return result
        }
        let number = panel.windowNumber, panelFrame = panel.frame, scale = panel.backingScaleFactor
        let expectedQuartz = CGRect(x: panelFrame.minX, y: main.frame.maxY - panelFrame.maxY,
                                    width: panelFrame.width, height: panelFrame.height)
        let localROI = CGRect(x: roi.minX - panelFrame.minX, y: panelFrame.maxY - roi.maxY,
                              width: roi.width, height: roi.height)
        guard scale.isFinite, scale > 0, panelFrame.contains(roi),
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        else { result["reason"] = "The independently owned SC source inventory was unavailable."; return result }
        let sources = content.windows.filter {
            Int($0.windowID) == number && $0.owningApplication?.processID == getpid()
        }
        guard sources.count == 1, let source = sources.first, source.isOnScreen, source.frame == expectedQuartz,
              proof() === panel, panel.frame == panelFrame else {
            result["reason"] = "The single-window source identity or compositor geometry was not proved."; return result
        }
        let filter = SCContentFilter(desktopIndependentWindow: source)
        guard CGFloat(filter.pointPixelScale) == scale else {
            result["reason"] = "Independent-window pixel scale did not match the actual selector."; return result
        }
        let config = SCStreamConfiguration()
        config.sourceRect = localROI
        config.width = Int((localROI.width * scale).rounded())
        config.height = Int((localROI.height * scale).rounded())
        guard (16...800).contains(config.width), (16...800).contains(config.height) else {
            result["reason"] = "Selector sample dimensions were outside the bounded synthetic ROI."; return result
        }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 3
        config.showsCursor = false
        config.capturesAudio = false
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        config.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 0)
        let sampler = SelectionContinuitySampler(width: config.width, height: config.height)
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        let queue = DispatchQueue(label: "nearpane.acceptance.selector-alpha")
        result["source"] = ["windowID": number, "ownerPID": getpid(), "kind": "desktopIndependentWindow",
                            "quartzFrame": NSStringFromRect(expectedQuartz), "appKitFrame": NSStringFromRect(panelFrame), "roi": NSStringFromRect(localROI),
                            "screenROI": [Double(roi.minX), Double(roi.minY), Double(roi.width), Double(roi.height)],
                            "panelClass": String(describing: type(of: panel)),
                            "viewClass": String(describing: type(of: selectionView)), "pixelScale": scale, "width": config.width, "height": config.height,
                            "requestedFPS": 60, "wholeDisplay": false, "rawColorPixelsSaved": false]
        let tag = Int64.random(in: 1...Int64.max)
        let origin = CGPoint(x: roi.minX + 66, y: roi.minY + 42)
        let offsets: [(CGFloat, CGFloat)] = [
            (24,20),(32,24),(40,28),(48,32),(56,36),(67,40),(78,45),(92,52),
            (106,60),(95,55),(82,47),(70,40),(55,32),(38,25),(20,14),
            (-16,-12),(-24,-17),(-34,-23),(-44,-28),(-32,-22),(-20,-12),(20,14),(54,36),(104,68)]
        var events: [[String: Any]] = [], received = 0, posted = 0
        var wrongWindow = false, down = false, cancellationReceived = false
        var last = origin
        var activeStream = false
        var monitor: Any?
        func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
        func quartz(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: main.frame.maxY - p.y) }
        func validProof() -> Bool {
            proof() === panel && panel.contentView === selectionView && panel.windowNumber == number && panel.frame == panelFrame &&
                tray.captureSelection == .region && tray.captureSessionActive && NSScreen.screens.count == 1 &&
                panel.screen?.frame == main.frame && panel.backingScaleFactor == scale && CGPreflightScreenCaptureAccess() && CGPreflightPostEventAccess()
        }
        func releaseAfterCancel() {
            guard down else { return }
            if let release = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                                     mouseCursorPosition: quartz(last), mouseButton: .left) {
                release.setIntegerValueField(.eventSourceUserData, value: tag)
                release.postToPid(getpid()) // never a desktop mouse-up that could commit
            }
            down = false
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            // All interrupted paths retire the selector before releasing the
            // physical press. A cleanup mouse-up can never commit a crop.
            tray.collapseMenu()
            releaseAfterCancel()
        }
        func hold(_ duration: Duration) async throws {
            let end = ContinuousClock.now.advanced(by: duration)
            while ContinuousClock.now < end {
                guard validProof() else { throw Failure("Owned selector/cover proof changed during the held interval.") }
                try await Task.sleep(for: .milliseconds(4))
            }
            guard validProof() else { throw Failure("Owned selector/cover proof changed at the held interval end.") }
        }
        func expected(_ p: CGPoint) -> [Double] {
            let minX = min(p.x, origin.x), maxX = max(p.x, origin.x)
            let minY = min(p.y, origin.y), maxY = max(p.y, origin.y)
            return [Double((minX - roi.minX) * scale), Double((roi.maxY - maxY) * scale),
                    Double((maxX - roi.minX) * scale), Double((roi.maxY - minY) * scale)]
        }
        func post(_ type: CGEventType, at point: CGPoint) async throws {
            guard validProof(), roi.contains(point),
                  NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == number,
                  let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: quartz(point),
                                      mouseButton: .left) else { throw Failure("Selector input scope changed.") }
            let wanted = received + 1
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            events.append(["kind": "posted", "type": type.rawValue, "time": now(),
                           "point": [Double(point.x), Double(point.y)], "expectedPixels": expected(point),
                           "windowID": number, "overlayFrame": NSStringFromRect(panel.frame)])
            posted += 1
            if type == .leftMouseDown { down = true }
            last = point
            event.post(tap: .cghidEventTap)
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
            while received < wanted, !wrongWindow, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(2))
            }
            guard received == wanted, !wrongWindow, validProof(), !events.isEmpty else {
                throw Failure("No exact post/receive selector identity witness.")
            }
            events[events.count - 1]["proofAfterTime"] = now()
            events[events.count - 1]["overlayFrame"] = NSStringFromRect(panel.frame)
        }
        func calibrated(_ frame: SelectionContinuitySampler.Frame, low: Bool) -> Bool {
            frame.completeAlpha && frame.outside.count == 4 &&
                frame.outside.allSatisfy { (35...51).contains($0) } &&
                frame.presentation.map { abs(frame.received - $0) < 1 } == true &&
                (low ? frame.lowCount > 30 : frame.lowCount == 0)
        }
        func waitFrame(after time: Double, low: Bool) async throws -> SelectionContinuitySampler.Frame {
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(700))
            while ContinuousClock.now < deadline {
                guard validProof() else { throw Failure("Owned selector/cover proof changed during alpha calibration.") }
                if let frame = sampler.snapshot().frames.first(where: {
                    ($0.presentation ?? -.infinity) >= time && calibrated($0, low: low)
                }) { return frame }
                try await Task.sleep(for: .milliseconds(8))
            }
            throw Failure("Independent complete-frame transparency/time calibration unavailable.")
        }
        do {
            guard validProof() else { throw Failure("Exact selector proof lost before stream start.") }
            try stream.addStreamOutput(sampler, type: .screen, sampleHandlerQueue: queue)
            let start = now()
            try await stream.startCapture()
            activeStream = true
            let baseline = try await waitFrame(after: start - 0.01, low: false)
            result["baselineFrame"] = baseline.json
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .keyDown]) { event in
                // AppKit local monitors are synchronous on the main thread.
                // Extract values here and never transfer NSEvent/CGEvent
                // through assumeIsolated's Sendable result or closure.
                guard let native = event.cgEvent, native.getIntegerValueField(.eventSourceUserData) == tag else { return event }
                let windowNumber = event.windowNumber
                let keyDown = event.type == .keyDown
                let keyCode = keyDown ? event.keyCode : 0
                let location = keyDown ? CGPoint.zero : event.locationInWindow
                let rawType = native.type.rawValue
                MainActor.assumeIsolated {
                    guard windowNumber == number else { wrongWindow = true; return }
                    if keyDown {
                        cancellationReceived = keyCode == 53
                    } else {
                        let p = panel.convertPoint(toScreen: location)
                        guard abs(p.x - last.x) <= 1, abs(p.y - last.y) <= 1 else {
                            wrongWindow = true; return
                        }
                        received += 1
                        events.append(["kind": "received", "type": rawType, "time": now(),
                                       "windowID": windowNumber, "point": [Double(p.x), Double(p.y)]])
                    }
                }
                return event
            }
            try await post(.leftMouseDown, at: origin)
            let calibrationTime = now()
            try await post(.leftMouseDragged, at: CGPoint(x: origin.x + offsets[0].0, y: origin.y + offsets[0].1))
            let innerCalibration = try await waitFrame(after: calibrationTime, low: true)
            let intended = expected(last)
            guard innerCalibration.lowBounds.count == 4,
                  zip(innerCalibration.lowBounds, intended).allSatisfy({ abs(Double($0.0) - $0.1) <= 3 * Double(scale) }) else {
                throw Failure("Transparent alpha mask did not align with independently known calibration geometry.")
            }
            result["innerCalibrationFrame"] = innerCalibration.json
            result["status"] = "PARTIAL"
            for (index, offset) in offsets.dropFirst().enumerated() {
                try await hold(.milliseconds(index == 8 ? 120 : 20))
                try await post(.leftMouseDragged, at: CGPoint(x: origin.x + offset.0, y: origin.y + offset.1))
            }
            try await hold(.milliseconds(80))
            guard validProof(), !wrongWindow, NSApp.keyWindow === panel,
                  let cancel = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true),
                  let end = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false) else {
                throw Failure("No safe owned selector cancellation input witness.")
            }
            // Stop observing the window before cancelling and withdrawing it.
            // A terminal stream notification does not describe the held overlay.
            result["measurementEndTime"] = now()
            try await stream.stopCapture(); activeStream = false
            guard validProof(), NSApp.keyWindow === panel else { throw Failure("Selector proof changed before cancellation.") }
            result["cancelRequestedTime"] = now()
            cancel.setIntegerValueField(.eventSourceUserData, value: tag)
            end.setIntegerValueField(.eventSourceUserData, value: tag)
            cancel.postToPid(getpid()); end.postToPid(getpid())
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(700))
            while (tray.captureSessionActive || tray.captureSelection != nil || !cancellationReceived),
                  !wrongWindow, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(8))
            }
            guard cancellationReceived, !wrongWindow, !tray.captureSessionActive, tray.captureSelection == nil else {
                throw Failure("Escape did not produce the witnessed selector cancellation.")
            }
            releaseAfterCancel()
            try await Task.sleep(for: .milliseconds(40))
            result["cancelConfirmed"] = true
            result["leftButtonReleased"] = !CGEventSource.buttonState(.combinedSessionState, button: .left)
            result["status"] = "OBSERVED"
        } catch {
            result["reason"] = error.localizedDescription
        }
        if activeStream {
            do { try await stream.stopCapture() }
            catch { result["status"] = "PARTIAL"; result["reason"] = "The selector stream did not stop cleanly." }
        }
        // Only complete self-owned alpha statistics are exported; no raw RGB
        // or images from the stream, cover, other windows or display.
        let snapshot = sampler.snapshot()
        result["frames"] = snapshot.frames.map(\.json)
        result["frameOverflow"] = snapshot.overflow
        result["dragEvents"] = events
        result["postedEvents"] = posted
        result["receivedEvents"] = received
        return result
    }

    private struct CaptureRolloverSample: Sendable {
        let file: String, requestMS: Double, completionMS: Double
        let idsAtRequest: [String], idsAtCompletion: [String]
        let boardWindow: Int, boardFrame: String, roi: String, width: Int, height: Int
        var json: [String: Any] {
            ["file": file, "requestMS": requestMS, "completionMS": completionMS,
             "idsAtRequest": idsAtRequest, "idsAtCompletion": idsAtCompletion,
             "boardWindow": boardWindow, "boardFrame": boardFrame,
             "roi": roi, "width": width, "height": height]
        }
    }

    private static func captureRolloverSamples(_ board: NSWindow, index: Int, output: URL, started: TimeInterval,
                                                visibleIDs: () -> [UUID]) async -> [CaptureRolloverSample] {
        var samples: [CaptureRolloverSample] = []
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let source = content.windows.first(where: { Int($0.windowID) == board.windowNumber &&
                  $0.owningApplication?.processID == getpid() }) else { return [] }
        let filter = SCContentFilter(desktopIndependentWindow: source)
        for sample in 0..<8 where !Task.isCancelled {
            guard board.isVisible, Int(source.windowID) == board.windowNumber,
                  let captureFrame = UnifiedWorkbenchAcceptance.visibleDomainFrame(BuiltinCatalog.screenshots, in: board),
                  board.frame.insetBy(dx: -0.5, dy: -0.5).contains(captureFrame), !captureFrame.isEmpty else { break }
            let roi = CGRect(x: captureFrame.minX - board.frame.minX, y: board.frame.maxY - captureFrame.maxY,
                             width: captureFrame.width, height: captureFrame.height).integral
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = roi
            configuration.width = max(1, Int((roi.width * board.backingScaleFactor).rounded()))
            configuration.height = max(1, Int((roi.height * board.backingScaleFactor).rounded()))
            configuration.showsCursor = false
            let idsAtRequest = visibleIDs().map(\.uuidString)
            let requested = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
                  !Task.isCancelled else { break }
            let completed = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            let file = "capture-rollover-\(index)-sample-\(sample).png"
            let url = output.appendingPathComponent(file)
            guard let encoder = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { break }
            CGImageDestinationAddImage(encoder, image, nil)
            guard CGImageDestinationFinalize(encoder) else { break }
            samples.append(.init(file: file, requestMS: requested, completionMS: completed,
                                 idsAtRequest: idsAtRequest, idsAtCompletion: visibleIDs().map(\.uuidString),
                                 boardWindow: board.windowNumber, boardFrame: NSStringFromRect(board.frame),
                                 roi: NSStringFromRect(roi), width: image.width, height: image.height))
            try? await Task.sleep(for: .milliseconds(60))
        }
        return samples
    }

    /// AppKit may expose the identifier on NSButton and its AXButton role on
    /// NSButtonCell. Read the unique native control without changing AX roles.
    private static func physicalControlFrame(_ identifier: String, in window: NSWindow) -> NSRect? {
        if let frame = UnifiedWorkbenchAcceptance.nativeControlFrame(identifier, in: window) { return frame }
        guard let button = physicalButton(identifier, in: window) else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private static func physicalButton(_ identifier: String, in window: NSWindow) -> NSButton? {
        guard window.isVisible, let content = window.contentView else { return nil }
        var pending = [content]
        var buttons: [NSButton] = []
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            guard let button = view as? NSButton, button.window === window,
                  button.accessibilityIdentifier() == identifier, button.isEnabled,
                  !button.isHiddenOrHasHiddenAncestor else { continue }
            let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
            let visible = button.visibleRect.intersection(button.bounds)
            guard frame.origin.x.isFinite, frame.origin.y.isFinite, frame.width.isFinite, frame.height.isFinite,
                  frame.width > 1, frame.height > 1, visible.width > 1, visible.height > 1,
                  window.frame.contains(frame) else { continue }
            buttons.append(button)
        }
        return buttons.count == 1 ? buttons[0] : nil
    }

    static func click(_ identifier: String, in window: NSWindow,
                      inKeyPadding: Bool = false,
                      requireTopmost: Bool = true,
                      nativeControlResult: (@MainActor () -> Bool)? = nil,
                      afterMouseUp: (@MainActor () async throws -> Void)? = nil) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        func same(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5 &&
                abs(a.width - b.width) <= 0.5 && abs(a.height - b.height) <= 0.5
        }
        func usableHitArea(_ frame: CGRect) -> Bool {
            if identifier == "tray-capture-cancel" || identifier.hasPrefix("tray-capture-mode-") {
                return abs(frame.width - 56) <= 1 && abs(frame.height - 56) <= 1
            }
            return frame.width >= 20 && frame.height >= 20
        }
        // After the board refolds the AX frame can already be final while the
        // compositor still routes input elsewhere. Never post a speculative click.
        func ownsInput(_ point: NSPoint) -> Bool {
            window.isOnActiveSpace && !window.ignoresMouseEvents &&
                NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber &&
                !CGEventSource.buttonState(.combinedSessionState, button: .left)
        }
        var waitingForInput = false
        var observedTop = 0
        while ContinuousClock.now < deadline {
            guard window.isVisible, let frame = physicalControlFrame(identifier, in: window),
                  usableHitArea(frame), window.frame.insetBy(dx: -0.5, dy: -0.5).contains(frame) else {
                try await Task.sleep(for: .milliseconds(40)); continue
            }
            if inKeyPadding && abs(frame.width - 56) > 0.5 { throw Failure("Expected a full-size rail key") }
            let before = window.frame
            let point = NSPoint(x: inKeyPadding ? frame.minX + 7 : frame.midX, y: frame.midY)
            guard await UnifiedWorkbenchAcceptance.movePointer(to: point) else { throw Failure("Pointer did not reach " + identifier) }
            if requireTopmost && !ownsInput(point) {
                waitingForInput = true
                observedTop = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
                continue
            }
            try await Task.sleep(for: .milliseconds(60))
            guard let current = physicalControlFrame(identifier, in: window),
                  same(frame, current), same(before, window.frame), usableHitArea(current),
                  hypot(NSEvent.mouseLocation.x - point.x, NSEvent.mouseLocation.y - point.y) <= 1 else { continue }
            let nativeButton = nativeControlResult == nil ? nil : physicalButton(identifier, in: window)
            let nativeResultBeforeInput = nativeControlResult?()
            if nativeControlResult != nil {
                guard let nativeButton, !nativeButton.isContinuous else {
                    throw Failure("The tracking result requires a unique noncontinuous native button: " + identifier)
                }
                guard nativeResultBeforeInput == false else {
                    throw Failure("The native button result was already satisfied before input: " + identifier)
                }
            }
            let expectedWindowNumber = window.windowNumber
            let started = ProcessInfo.processInfo.systemUptime
            var downPostedAt: TimeInterval?, upPostedAt: TimeInterval?
            var downReceived = false, upReceived = false, expectedHit = false
            var nativeResultObserved = false
            var leftButtonReleased: Bool?
            var deliveryFailure: String?
            var events: [[String: Any]] = []
            func diagnostic(_ status: String) -> String {
                let detail: [String: Any] = [
                    "status": status, "control": identifier, "windowNumber": expectedWindowNumber,
                    "postedPoint": NSStringFromPoint(point), "controlFrameBeforePost": NSStringFromRect(current),
                    "waitedForInputOwnership": waitingForInput,
                    "topWindowAtObservation": NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0),
                    "ignoresMouseEvents": window.ignoresMouseEvents, "activeSpace": window.isOnActiveSpace,
                    "windowFrameBeforePost": NSStringFromRect(before),
                    "mouseDownPostedMS": downPostedAt.map { ($0 - started) * 1_000 } as Any? ?? NSNull(),
                    "mouseUpPostedMS": upPostedAt.map { ($0 - started) * 1_000 } as Any? ?? NSNull(),
                    "postedMouseUp": upPostedAt != nil, "localMouseDownObserved": downReceived,
                    "localMouseUpObserved": upReceived, "sameControlDownHit": expectedHit,
                    "nativeTrackingResultRequested": nativeControlResult != nil,
                    "nativeResultSatisfiedBeforeInput": nativeResultBeforeInput as Any? ?? NSNull(),
                    "nativeTrackingResultObserved": nativeResultObserved,
                    "leftButtonReleased": leftButtonReleased as Any? ?? NSNull(),
                    "completionWitness": upReceived ? "localMouseUp" : (nativeResultObserved ? "nativeControlResult" : "none"),
                    "elapsedMS": (ProcessInfo.processInfo.systemUptime - started) * 1_000, "events": events
                ]
                guard let data = try? JSONSerialization.data(withJSONObject: detail, options: [.sortedKeys]),
                      let text = String(data: data, encoding: .utf8) else { return identifier }
                return text
            }
            let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                MainActor.assumeIsolated {
                    let isDown = event.type == .leftMouseDown
                    guard isDown ? !downReceived : !upReceived else { return }
                    let received = ProcessInfo.processInfo.systemUptime
                    let screenPoint = event.window?.convertPoint(toScreen: event.locationInWindow)
                    let liveFrame = physicalControlFrame(identifier, in: window)
                    let sameWindow = event.windowNumber == expectedWindowNumber
                    events.append([
                        "type": isDown ? "mouseDown" : "mouseUp", "windowNumber": event.windowNumber,
                        "eventPoint": screenPoint.map(NSStringFromPoint) as Any? ?? NSNull(),
                        "locationInWindow": NSStringFromPoint(event.locationInWindow),
                        "controlFrame": liveFrame.map(NSStringFromRect) as Any? ?? NSNull(),
                        "receivedMS": (received - started) * 1_000,
                        "deliveryMS": (isDown ? downPostedAt : upPostedAt).map { (received - $0) * 1_000 } as Any? ?? NSNull()
                    ])
                    if !sameWindow { deliveryFailure = "Physical mouse-\(isDown ? "down" : "up") reached a different window" }
                    if isDown {
                        downReceived = true
                        expectedHit = sameWindow && screenPoint.map { liveFrame?.contains($0) == true } == true
                    } else {
                        upReceived = true
                    }
                }
                return event
            }
            func post(_ type: CGEventType) throws {
                let quartz = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
                guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: quartz,
                                          mouseButton: .left) else { throw Failure("No mouse event") }
                if type == .leftMouseDown { downPostedAt = ProcessInfo.processInfo.systemUptime }
                else { upPostedAt = ProcessInfo.processInfo.systemUptime }
                event.post(tap: .cghidEventTap)
            }
            var released = false, succeeded = false
            defer {
                print("Native physical click " + diagnostic(succeeded ? "PASS" : "FAIL"))
                if !released { try? post(.leftMouseUp) }
                if let monitor { NSEvent.removeMonitor(monitor) }
            }
            if requireTopmost && (!ownsInput(point) || window.windowNumber != expectedWindowNumber) {
                released = true // no mouse-down issued
                throw Failure("Lost input ownership before mouse-down: " + diagnostic("FAIL"))
            }
            try post(.leftMouseDown)
            // CGEvent.post queues input; a 30ms timer does not prove AppKit has
            // dispatched it. Wait for this one event within the existing budget,
            // never repeat a click or accept an actual wrong-window/geometry hit.
            while !downReceived && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            guard downReceived else { throw Failure("Physical mouse-down was not delivered: " + diagnostic("FAIL")) }
            if let deliveryFailure { throw Failure(deliveryFailure + ": " + diagnostic("FAIL")) }
            guard expectedHit else { throw Failure("Physical mouse-down missed: " + diagnostic("FAIL")) }
            try post(.leftMouseUp); released = true
            try await afterMouseUp?()
            while !upReceived && ContinuousClock.now < deadline {
                // NSButton tracks its mouse-up inside a nested AppKit loop,
                // which NSEvent's local monitor is documented not to observe.
                // Only an explicit, newly reached product result can witness
                // that path; posting alone never proves a completed click.
                if let nativeControlResult, nativeButton != nil, upPostedAt != nil {
                    leftButtonReleased = !CGEventSource.buttonState(.combinedSessionState, button: .left)
                    if leftButtonReleased == true, nativeControlResult() {
                        nativeResultObserved = true
                        break
                    }
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard upReceived || nativeResultObserved else {
                throw Failure("Physical mouse-up had no delivery or native-control result witness: " + diagnostic("FAIL"))
            }
            if let deliveryFailure { throw Failure(deliveryFailure + ": " + diagnostic("FAIL")) }
            succeeded = true
            return
        }
        if waitingForInput {
            throw Failure("No input ownership for \(identifier) top=\(observedTop) expected=\(window.windowNumber) active=\(window.isOnActiveSpace) ignores=\(window.ignoresMouseEvents)")
        }
        throw Failure("The visible control did not stabilize: " + identifier)
    }

    /// Read the real compositor surface without changing the production panel's
    /// sharing policy. The legacy screencapture -l path can reject sharingType.none;
    /// a view render is never evidence for the fullscreen rail or its boards.
    private static func captureNativePicture(_ window: NSWindow, name: String,
                                             to output: URL) async throws -> [String: Any] {
        guard let view = window.contentView else { throw Failure("Missing native content view: " + name) }
        let diagnosticFile = name + "-capture-diagnostic.json"
        var diagnostic: [String: Any] = ["schema": 1, "name": name, "status": "RUNNING",
            "qualification": "UNQUALIFIED", "method": "WindowServer SCScreenshotManager",
            "renderFallback": false, "ownerPID": getpid(),
            "initialContentViewIdentity": String(describing: ObjectIdentifier(view)),
            "scope": "Owned fixture window only; diagnostic pixels are not accepted visual evidence"]
        func writeDiagnostic() throws {
            try JSONSerialization.data(withJSONObject: diagnostic, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(diagnosticFile), options: .atomic)
        }
        func windowState() -> [String: Any] {
            ["windowNumber": window.windowNumber, "appKitFrame": NSStringFromRect(window.frame),
             "visible": window.isVisible, "alpha": window.alphaValue,
             "backingScale": window.backingScaleFactor, "sharingType": window.sharingType.rawValue,
             "windowLevel": window.level.rawValue,
             "contentViewIdentity": window.contentView.map { String(describing: ObjectIdentifier($0)) } ?? "absent",
             "contentViewMatchesInitial": window.contentView === view,
             "contentBounds": window.contentView.map { NSStringFromRect($0.bounds) } ?? "absent"]
        }

        struct Sample {
            let number: Int
            let appKit: CGRect
            let quartz: CGRect
            let scale: CGFloat
            let sharing: UInt
        }
        func close(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 &&
                abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
        }
        func sample(_ phase: String) throws -> Sample {
            var observation = windowState()
            diagnostic[phase] = observation
            guard window.isVisible, window.alphaValue > 0, window.windowNumber > 0,
                  window.contentView === view, window.backingScaleFactor > 0,
                  let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] else {
                throw Failure("Native window is no longer visible: " + name, capturePhase: phase)
            }
            let matches = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == window.windowNumber &&
                ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() }
            observation["ownedWindowServerMatches"] = matches.count
            if let row = matches.first {
                observation["quartzAlpha"] = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? -1
                observation["quartzSharingState"] = (row[kCGWindowSharingState as String] as? NSNumber)?.intValue ?? -1
                observation["quartzLayer"] = (row[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
                if let bounds = row[kCGWindowBounds as String] as? [String: Any],
                   let rectangle = CGRect(dictionaryRepresentation: bounds as CFDictionary) {
                    observation["quartzFrame"] = NSStringFromRect(rectangle)
                }
            }
            diagnostic[phase] = observation
            guard matches.count == 1, let row = matches.first,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
                  let values = row[kCGWindowBounds as String] as? [String: Any],
                  let quartz = CGRect(dictionaryRepresentation: values as CFDictionary),
                  quartz.width > 0, quartz.height > 0, !quartz.isInfinite, !quartz.isNull else {
                throw Failure("WindowServer has no unambiguous visible owned window: " + name)
            }
            guard let primary = NSScreen.screens.first else { throw Failure("No primary display for native geometry") }
            let frame = window.frame
            let expected = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
            observation["expectedQuartzFrame"] = NSStringFromRect(expected)
            observation["appKitMatchesQuartzWithinOnePoint"] = close(quartz, expected)
            diagnostic[phase] = observation
            guard close(quartz, expected) else { throw Failure("AppKit and WindowServer geometry disagree: " + name) }
            return .init(number: window.windowNumber, appKit: frame, quartz: quartz,
                         scale: window.backingScaleFactor, sharing: window.sharingType.rawValue)
        }
        func unchanged(_ current: Sample, from first: Sample) -> Bool {
            current.number == first.number && current.appKit == first.appKit &&
                close(current.quartz, first.quartz) && current.scale == first.scale && current.sharing == first.sharing
        }
        func pixelStatistics(_ image: CGImage) throws -> (visible: Bool, receipt: [String: Any]) {
            let count = image.width * image.height
            var rgba = [UInt8](repeating: 0, count: count * 4)
            let decoded = rgba.withUnsafeMutableBytes { memory -> Bool in
                guard let context = CGContext(data: memory.baseAddress, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
                    return false
                }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard decoded else { throw Failure("Compositor pixel inspection failed: " + name) }
            var positiveAlpha = 0, opaque = 0
            var minimum = [UInt8](repeating: 255, count: 4), maximum = [UInt8](repeating: 0, count: 4)
            for offset in stride(from: 0, to: rgba.count, by: 4) {
                for channel in 0..<4 {
                    minimum[channel] = min(minimum[channel], rgba[offset + channel])
                    maximum[channel] = max(maximum[channel], rgba[offset + channel])
                }
                if rgba[offset + 3] > 0 { positiveAlpha += 1 }
                if rgba[offset + 3] == 255 { opaque += 1 }
            }
            return (positiveAlpha > 0, ["decodedFormat": "premultiplied RGBA8, byteOrder32Big",
                "totalPixels": count, "alphaZeroPixels": count - positiveAlpha,
                "alphaPositivePixels": positiveAlpha, "alphaOpaquePixels": opaque,
                "channelMin": minimum.map(Int.init), "channelMax": maximum.map(Int.init)])
        }

        do {
            diagnostic["phase"] = "settling"
            diagnostic["initialWindow"] = windowState()
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            diagnostic["phase"] = "before-shareable-content"
            let before = try sample("before")
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let sources = content.windows.filter { Int($0.windowID) == before.number && $0.owningApplication?.processID == getpid() }
            diagnostic["ownedScreenCaptureKitMatches"] = sources.count
            if let source = sources.first {
                diagnostic["screenCaptureKitSource"] = ["windowNumber": source.windowID,
                    "ownerPID": source.owningApplication?.processID ?? -1, "onScreen": source.isOnScreen,
                    "frame": NSStringFromRect(source.frame), "matchesBeforeQuartzWithinOnePoint": close(source.frame, before.quartz)]
            }
            diagnostic["phase"] = "before-capture-source-validation"
            guard sources.count == 1, let source = sources.first, source.isOnScreen,
                  close(source.frame, before.quartz), unchanged(try sample("immediatelyBeforeCapture"), from: before) else {
                throw Failure("The owned ScreenCaptureKit source changed before capture: " + name)
            }
            let filter = SCContentFilter(desktopIndependentWindow: source)
            diagnostic["screenCaptureKitFilter"] = ["contentRect": NSStringFromRect(filter.contentRect),
                "pointPixelScale": filter.pointPixelScale,
                "contentPixelsWide": Double(filter.contentRect.width) * Double(filter.pointPixelScale),
                "contentPixelsHigh": Double(filter.contentRect.height) * Double(filter.pointPixelScale)]
            let configuration = SCStreamConfiguration()
            diagnostic["configurationDefaults"] = ["width": configuration.width, "height": configuration.height,
                "scalesToFit": configuration.scalesToFit, "captureResolution": configuration.captureResolution.rawValue,
                "showsCursor": configuration.showsCursor, "ignoreShadowsSingleWindow": configuration.ignoreShadowsSingleWindow]
            configuration.width = max(1, Int((before.appKit.width * before.scale).rounded()))
            configuration.height = max(1, Int((before.appKit.height * before.scale).rounded()))
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = true
            // Independent-window output must use the requested pixel dimensions.
            // This changes only the evidence capture, never the production panel.
            configuration.scalesToFit = true
            diagnostic["configuration"] = ["width": configuration.width, "height": configuration.height,
                "showsCursor": configuration.showsCursor, "ignoreShadowsSingleWindow": configuration.ignoreShadowsSingleWindow,
                "scalesToFit": configuration.scalesToFit, "captureResolution": configuration.captureResolution.rawValue]
            diagnostic["phase"] = "capture-requested"
            try writeDiagnostic()
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: configuration)
            // Sample immediately after the await, before PNG encoding can add
            // latency. Preserve its error until the owned raw pixels are saved.
            let afterResult = Result { try sample("after") }
            diagnostic["image"] = ["width": image.width, "height": image.height,
                "bytesPerRow": image.bytesPerRow, "bitsPerPixel": image.bitsPerPixel]
            diagnostic["pixelPredicates"] = ["widthEqualsConfiguration": image.width == configuration.width,
                "heightEqualsConfiguration": image.height == configuration.height,
                "widthGreaterThanTwenty": image.width > 20, "heightGreaterThanTwenty": image.height > 20]
            diagnostic["phase"] = "preserving-unqualified-pixels"
            let rawFile = name + "-raw-unqualified.png", rawTarget = output.appendingPathComponent(rawFile)
            guard let destination = CGImageDestinationCreateWithURL(rawTarget as CFURL, "public.png" as CFString, 1, nil) else {
                throw Failure("Compositor PNG output is unavailable: " + name)
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw Failure("Compositor PNG encoding failed: " + name) }
            let data = try Data(contentsOf: rawTarget)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            diagnostic["rawImage"] = ["file": rawFile, "sha256": digest, "qualification": "UNQUALIFIED"]
            let pixels = try pixelStatistics(image)
            diagnostic["pixelStatistics"] = pixels.receipt
            diagnostic["hasVisiblePixels"] = pixels.visible
            diagnostic["phase"] = "after-capture-validation"
            let after = try afterResult.get()
            diagnostic["statePredicates"] = ["windowNumberUnchanged": after.number == before.number,
                "appKitFrameExactlyUnchanged": after.appKit == before.appKit,
                "quartzFrameUnchangedWithinOnePoint": close(after.quartz, before.quartz),
                "backingScaleUnchanged": after.scale == before.scale,
                "sharingTypeUnchanged": after.sharing == before.sharing,
                "allStatePredicates": unchanged(after, from: before)]
            try writeDiagnostic()
            guard unchanged(after, from: before), image.width == configuration.width, image.height == configuration.height,
                  image.width > 20, image.height > 20 else {
                throw Failure("The compositor image did not retain its observed window and geometry: " + name)
            }
            guard pixels.visible else { throw Failure("The compositor returned a fully transparent owned window: " + name) }
            let file = name + ".png", target = output.appendingPathComponent(file)
            try FileManager.default.moveItem(at: rawTarget, to: target)
            diagnostic.removeValue(forKey: "rawImage")
            diagnostic["validatedImage"] = ["file": file, "sha256": digest]
            diagnostic["status"] = "CAPTURE_CHECKS_PASSED"
            diagnostic["qualification"] = "VISUAL_REVIEW_PENDING"
            diagnostic["phase"] = "completed"
            try writeDiagnostic()
            return ["file": file, "method": "WindowServer SCScreenshotManager", "renderFallback": false,
                    "windowNumber": before.number, "ownerPID": getpid(), "windowServerVisible": true,
                    "windowServerVisibleBeforeAndAfter": true, "geometryStableBeforeAndAfter": true,
                    "quartzFrameBefore": NSStringFromRect(before.quartz), "quartzFrameAfter": NSStringFromRect(after.quartz),
                    "sharingTypeUnchanged": true, "sharingType": before.sharing,
                    "contentWidth": view.bounds.width, "contentHeight": view.bounds.height,
                    "pixelsWide": image.width, "pixelsHigh": image.height, "backingScale": before.scale,
                    "hasVisiblePixels": true, "pixelStatistics": pixels.receipt,
                    "appearance": window.effectiveAppearance.name.rawValue, "diagnostic": diagnosticFile,
                    "sha256": digest]
        } catch {
            diagnostic["status"] = "FAIL"
            diagnostic["qualification"] = "UNQUALIFIED"
            diagnostic["error"] = error.localizedDescription
            diagnostic["windowAtFailure"] = windowState()
            try? writeDiagnostic()
            throw error
        }
    }

    private static func clickWithKeyframes(_ identifier: String, in window: NSWindow,
                                          name: String, to output: URL) async throws -> [[String: Any]] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let source = content.windows.first(where: { Int($0.windowID) == window.windowNumber &&
            $0.owningApplication?.processID == getpid() }) else { throw Failure("Owned compositor source is missing") }
        let filter = SCContentFilter(desktopIndependentWindow: source)
        var frames: [[String: Any]] = []
        func controls() -> [[String: String]] {
            ["nearpane-domain-" + BuiltinCatalog.screenshots,
             "nearpane-domain-" + BuiltinCatalog.memo].compactMap { id in
                guard let frame = UnifiedWorkbenchAcceptance.nativeControlFrame(id, in: window) else { return nil }
                return ["identifier": id, "appKitScreenFrame": NSStringFromRect(frame)]
            }
        }
        try await click(identifier, in: window, afterMouseUp: {
            let began = ProcessInfo.processInfo.systemUptime
            for index in 0..<6 {
                let configuration = SCStreamConfiguration()
                let frame = window.frame, scale = window.backingScaleFactor
                configuration.width = max(1, Int((frame.width * scale).rounded()))
                configuration.height = max(1, Int((frame.height * scale).rounded()))
                configuration.showsCursor = false
                let controlsAtRequest = controls()
                let requested = (ProcessInfo.processInfo.systemUptime - began) * 1_000
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                let completed = (ProcessInfo.processInfo.systemUptime - began) * 1_000
                let frameAtCompletion = window.frame, controlsAtCompletion = controls()
                let file = name + "-keyframe-" + String(format: "%02d", index) + ".png"
                let url = output.appendingPathComponent(file)
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
                    throw Failure("Keyframe output is unavailable")
                }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else { throw Failure("Keyframe encoding failed") }
                let data = try Data(contentsOf: url)
                frames.append(["file": file, "method": "WindowServer SCScreenshotManager",
                    "requestedAfterMouseUpMS": requested,
                    "completedAfterMouseUpMS": completed,
                    "nativeFrameAtCompletion": NSStringFromRect(frameAtCompletion),
                    "nativeControlsAtRequest": controlsAtRequest, "nativeControlsAtCompletion": controlsAtCompletion,
                    "nativeFrameAtRequest": NSStringFromRect(frame), "pixelsWide": image.width, "pixelsHigh": image.height,
                    "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()])
                try await Task.sleep(for: .milliseconds(12))
            }
        })
        return frames
    }
}
#endif
