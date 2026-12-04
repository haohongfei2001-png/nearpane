import Foundation
import RiftletCore
import RiftletAdapters

/// Keeps read-only reconciliation available for drafts created before the
/// scaled-preview program changed the browser relay's source fingerprint.
@MainActor
final class ProductPreviewExecutor: WebClickTargetPinning {
    private let base: any WebClickTargetPinning
    private let originalProgram: WebPageProgram

    init(base: any WebClickTargetPinning, originalProgram: WebPageProgram) {
        self.base = base
        self.originalProgram = originalProgram
    }

    func requestPreparation(program: WebPageProgram, invalidate: Bool, maintain: Bool) {
        base.requestPreparation(program: program, invalidate: invalidate, maintain: maintain)
    }
    func retirePreparation(program: WebPageProgram) { base.retirePreparation(program: program) }
    func stopPreparingForExit(program: WebPageProgram) { base.stopPreparingForExit(program: program) }
    func finishRetirementForExit() async { await base.finishRetirementForExit() }
    func abandonFrozenTarget(_ target: TargetLease, program: WebPageProgram) {
        base.abandonFrozenTarget(target, program: program)
    }
    func targetForClick(eventUptime: TimeInterval) throws -> TargetLease {
        try base.targetForClick(eventUptime: eventUptime)
    }

    func execute(_ command: WebBridgeCommand, program: WebPageProgram) async throws -> Data {
        do {
            return try await base.execute(command, program: program)
        } catch let error as WebAdapterError {
            guard command.action == .observe, let identity = command.identity,
                  identity.target == command.target,
                  program.functionSource != originalProgram.functionSource,
                  error == .invalidTarget || error == .pageRejected(.bridgeUnavailable) else { throw error }
            // This reads the exact original operation through its existing
            // channel. It never prepares a target, repeats input, or retries
            // begin/chunk/commit after an uncertain result.
            return try await base.execute(command, program: originalProgram)
        }
    }
}
