import Foundation
import Testing
@testable import LyricPlayback

/// Source regressions for connection failure classification. These supplied
/// identities are not evidence that a real player accepted a transport command.
struct PlayerConnectionRecoveryTests {
    @Test(arguments: [(UInt64(0), UInt64(0)), (0, 200), (100, 0)])
    func unknownIdentityRejectsControlWithoutClaimingThePlayerQuit(values: (UInt64, UInt64)) throws {
        let error = try #require(NativePlayerIdentityPolicy.failure(expectedStart: values.0, observedStart: values.1))
        guard case .unavailable = error else {
            Issue.record("Missing kernel identity must remain unavailable, not an asserted exit.")
            return
        }
        let process = PlayerProcess(player: .appleMusic, pid: 42, startMicros: values.0, version: "fixture")
        #expect(throws: error) {
            try NativePlayerIdentityPolicy.validate(process, observedStart: values.1, phase: "test_identity_unavailable")
        }
    }

    @Test func onlyTheSameKnownNativeInstancePassesTheIdentityGuard() throws {
        let process = PlayerProcess(player: .appleMusic, pid: 42, startMicros: 100, version: "fixture")
        try NativePlayerIdentityPolicy.validate(process, observedStart: 100, phase: "test_identity_match")
        #expect(NativePlayerIdentityPolicy.failure(expectedStart: 100, observedStart: 100) == nil)
        #expect(throws: PlaybackError.playerExited) {
            try NativePlayerIdentityPolicy.validate(process, observedStart: 200, phase: "test_identity_reused")
        }
    }

    @Test func anAppleEventEndpointFailureDoesNotProveTheNativeProcessExited() {
        let failure = AppleEventFailurePolicy.failure(code: -600, description: "Player is not running")
        guard case .unavailable(let message) = failure else {
            Issue.record("A raw Apple Event -600 must remain a connection failure.")
            return
        }
        #expect(!message.isEmpty)
        #expect(failure != .playerExited)
    }

    @Test func permissionTimeoutSelectionAndUnsupportedFailuresKeepTheirMeaning() {
        #expect(AppleEventFailurePolicy.failure(code: -1743, description: nil) == .authorizationDenied)
        #expect(AppleEventFailurePolicy.failure(code: -1712, description: nil) == .timeout)
        #expect(AppleEventFailurePolicy.failure(code: -1708, description: nil) == .unsupported)
        #expect(AppleEventFailurePolicy.failure(code: -10001, description: nil) == .selectionChanged)
        #expect(AppleEventFailurePolicy.failure(code: -9999, description: "Probe failed") == .unavailable("Probe failed"))
    }

    @Test func reconnectCannotStartAStoppedControllerOrSendACommand() async throws {
        let controller = PlaybackController()
        do {
            try await controller.reconnect()
            Issue.record("A stopped connection must require its normal module lifecycle.")
        } catch let failure as PlaybackError {
            guard case .unavailable = failure else {
                Issue.record("A stopped connection must report unavailable.")
                return
            }
        }
        let report = try await controller.diagnosticReport()
        let object = try #require(JSONSerialization.jsonObject(with: report) as? [String: Any])
        #expect((object["players"] as? [[String: Any]])?.isEmpty == true)
        #expect((object["commands"] as? [[String: Any]])?.isEmpty == true)
        #expect(object["selectedPlayer"] == nil || object["selectedPlayer"] is NSNull)
    }
}
