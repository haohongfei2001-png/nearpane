import AVFoundation
import CoreAudio
import Testing
@testable import NearpaneVoice

struct VoiceInputRouteTests {
    @Test func lidBlocksOnlyAnIdentifiedBuiltInInput() {
        #expect(VoiceInputRoute.resolve(.available, builtIn: true, lidClosed: { true }) == .lidClosed)
        #expect(VoiceInputRoute.resolve(.available, builtIn: true, lidClosed: { nil }) == .available)
        #expect(VoiceInputRoute.resolve(.available, builtIn: true, lidClosed: { false }) == .available)
        #expect(VoiceInputRoute.resolve(.available, builtIn: false, lidClosed: { true }) == .available)
        #expect(VoiceInputRoute.resolve(.disconnected, builtIn: true, lidClosed: { true }) == .disconnected)
    }
    @MainActor @Test func fullscreenVoiceExplainsModuleAndTransitionStatesSeparatelyFromMicrophonePermission() {
        func reason(_ microphone: AVAuthorizationStatus, active: Bool = true, busy: Bool = false, running: Bool = false) -> String? {
            FullscreenVoiceButton.unavailableReason(active: active, busy: busy, running: running, microphone: microphone)
        }
        #expect(reason(.authorized) == nil)
        #expect(reason(.authorized, active: false) == "语音模块已关闭")
        #expect(reason(.authorized, busy: true) == "正在切换收音状态")
        #expect(reason(.denied, running: true) == nil)
        #expect(reason(.restricted)?.contains("限制") == true)
        #expect(reason(.notDetermined)?.contains("确认麦克风权限") == true)
        #expect(reason(.denied)?.contains("无法访问麦克风") == true)
    }

    @Test func theBoardCanStopAnArmedSessionEvenWhenNeitherDeviceNorGrantIsAvailable() {
        for microphone: AVAuthorizationStatus in [.authorized, .notDetermined, .denied, .restricted] {
            for route: VoiceInputRoute in [.available, .unknown, .disconnected, .lidClosed] {
                #expect(VoiceCaptureAction.resolve(running: true, armed: true, route: route, microphone: microphone) == .pause)
                let interrupted = VoiceCaptureAction.resolve(running: false, armed: true, route: route, microphone: microphone)
                #expect(interrupted == .stopReconnect && !interrupted.blocked)
            }
        }
    }

    @Test func theBoardSeparatesSystemRestrictionsFromAUserReversibleDenial() {
        func action(_ permission: AVAuthorizationStatus, _ route: VoiceInputRoute = .available) -> VoiceCaptureAction {
            .resolve(running: false, armed: false, route: route, microphone: permission)
        }
        #expect(action(.denied) == .settings && !action(.denied).blocked)
        #expect(action(.restricted) == .restricted && action(.restricted).blocked)
        #expect(action(.authorized) == .start)
        #expect(action(.notDetermined) == .start)
        #expect(action(.authorized, .unknown) == .start)
        #expect(action(.authorized, .disconnected) == .noDevice)
        #expect(action(.denied, .lidClosed).blocked)
    }

    @Test func defaultMustBeAliveAndHaveAnInputStream() {
        let size = UInt32(MemoryLayout<AudioStreamID>.size)
        #expect(VoiceInputRoute.read(defaultDevice: { 2 }, alive: { _ in 1 }, streamBytes: { _ in size }) == .available)
        #expect(VoiceInputRoute.read(defaultDevice: { 2 }, alive: { _ in 0 }, streamBytes: { _ in size }) == .disconnected)
        #expect(VoiceInputRoute.read(defaultDevice: { 2 }, alive: { _ in 1 }, streamBytes: { _ in 0 }) == .disconnected)
        #expect(VoiceInputRoute.read(defaultDevice: { 0 }, alive: { _ in nil }, streamBytes: { _ in nil }) == .disconnected)
    }

    @Test func unknownAndChangingRoutesDoNotClaimHardwareIsMissingOrReady() {
        var route: AudioDeviceID = 8
        #expect(VoiceInputRoute.read(defaultDevice: { route }, alive: { _ in 1 }, streamBytes: { _ in route = 9; return 4 }) == .unknown)
        #expect(VoiceInputRoute.read(defaultDevice: { nil }, alive: { _ in nil }, streamBytes: { _ in nil }) == .unknown)
        #expect(VoiceInputRoute.read(defaultDevice: { 2 }, alive: { _ in nil }, streamBytes: { _ in 4 }) == .unknown)
        #expect(VoiceInputRoute.read(defaultDevice: { 2 }, alive: { _ in 1 }, streamBytes: { _ in nil }) == .unknown)
        #expect(VoiceInputRoute.read(defaultDevice: { 2 }, alive: { _ in 1 }, streamBytes: { _ in 1 }) == .unknown)
    }
    @MainActor @Test func defaultSwitchRefreshesVisibleSettingsAndLastCloseRemovesListener() async throws {
        var registrations: [Bool] = []
        let monitor = VoiceInputRouteObservation { add in registrations.append(add); return true }
        let first = monitor.changes(), second = monitor.changes()
        #expect(registrations == [true])
        var sample = first.makeAsyncIterator()
        _ = try #require(await sample.next())
        // A default changes while both input devices remain plugged in.
        monitor.changed()
        _ = try #require(await sample.next())
        func waitUntilCancelled(_ stream: AsyncStream<Void>) -> Task<Void, Never> {
            Task { for await _ in stream {} }
        }
        let closed = waitUntilCancelled(first)
        closed.cancel(); await closed.value
        #expect(registrations == [true])
        let last = waitUntilCancelled(second)
        last.cancel(); await last.value
        for _ in 0..<100 where registrations == [true] { await Task.yield() }
        #expect(registrations == [true, false])
    }

}
