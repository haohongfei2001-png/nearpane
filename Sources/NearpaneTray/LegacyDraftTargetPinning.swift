import Foundation
import RiftletAdapters
import RiftletCore

/// Retained only for the original isolated-draft acceptance and migration tests.
/// Public 0.0.0 attachment uses the upstream 1.0.11 pre-click executor directly.
@MainActor protocol LegacyDraftTargetPinning: WebBridgeExecutor {
    func targetForClick(program: WebPageProgram) throws -> Task<TargetLease, Error>
}

extension ChromeAppleEventsExecutor: LegacyDraftTargetPinning {
    func targetForClick(program: WebPageProgram) throws -> Task<TargetLease, Error> {
        let frozen = try targetForClick(eventUptime: ProcessInfo.processInfo.systemUptime)
        return Task { frozen }
    }
}
