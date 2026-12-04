import Foundation
import Testing
import RiftletCore
@testable import RiftletAdapters
@testable import NearpaneTray

struct ProductPreviewProgramTests {
    @Test func compiledAdaptationChangesTheInstalledObservationButKeepsTheClickProgram() throws {
        let original = try ChatGPTWebPageProgram.load()
        let adapted = ProductPreviewProgram.adapt(original)
        #expect(adapted.functionSource != original.functionSource)
        #expect(adapted.functionSource.components(separatedBy: "const scale = 2048 / Math.max(bitmap.width, bitmap.height);").count == 2)
        #expect(adapted.functionSource.utf8.count <= ChatGPTWebPageProgram.maximumSourceBytes)
        let marker = "\n  // RIFTLET_CLICK_PIN_END\n"
        #expect(adapted.functionSource.components(separatedBy: marker).first
                == original.functionSource.components(separatedBy: marker).first)
        #expect(adapted.pinSource == original.pinSource)
        #expect(adapted.sourceID == original.sourceID)
        #expect(adapted.maximumChunkBytes == original.maximumChunkBytes)
        #expect(adapted.inputDiscoveryTimeout == original.inputDiscoveryTimeout)
        #expect(ProductPreviewProgram.adapt(adapted).functionSource == adapted.functionSource)
    }

    @Test func anUnrecognizedResourceIsLeftUnchanged() throws {
        let original = try ChatGPTWebPageProgram.load()
        let changed = WebPageProgram(sourceID: original.sourceID,
            functionSource: original.functionSource + "\n// future resource",
            maximumChunkBytes: original.maximumChunkBytes,
            inputDiscoveryTimeout: original.inputDiscoveryTimeout, pinSource: original.pinSource)
        #expect(ProductPreviewProgram.adapt(changed).functionSource == changed.functionSource)
    }
}

@MainActor
struct ProductPreviewExecutorTests {
    private final class Browser: WebClickTargetPinning {
        var calls: [(WebBridgeAction, String)] = []
        var replies: [Result<Data, WebAdapterError>]
        init(_ replies: [Result<Data, WebAdapterError>]) { self.replies = replies }
        func requestPreparation(program: WebPageProgram, invalidate: Bool, maintain: Bool) {}
        func retirePreparation(program: WebPageProgram) {}
        func stopPreparingForExit(program: WebPageProgram) {}
        func finishRetirementForExit() async {}
        func abandonFrozenTarget(_ target: TargetLease, program: WebPageProgram) {}
        func targetForClick(eventUptime: TimeInterval) throws -> TargetLease { throw WebAdapterError.invalidTarget }
        func execute(_ command: WebBridgeCommand, program: WebPageProgram) async throws -> Data {
            calls.append((command.action, program.functionSource))
            return try replies.removeFirst().get()
        }
    }
    private func command(_ action: WebBridgeAction) -> WebBridgeCommand {
        let target = TargetLease(adapterID: "chatgpt-web", surface: .webChat,
            applicationID: "com.microsoft.edgemac", sessionID: "edge-kernel-v1:1:2:3",
            windowID: "4", tabID: "5", documentID: "document", composerID: "composer", draftGeneration: "draft")
        let identity = ObservationIdentity(operationID: UUID(), assetID: UUID(), attempt: 1,
            assetSHA256: String(repeating: "a", count: 64), target: target)
        return WebBridgeCommand(action: action, target: target, identity: identity)
    }

    @Test func missingOriginalObservationChannelUsesOnlyOneReadOfThePriorProgram() async throws {
        let original = try ChatGPTWebPageProgram.load(), adapted = ProductPreviewProgram.adapt(original)
        let receipt = Data("original observation".utf8)
        let browser = Browser([.failure(.invalidTarget), .success(receipt)])
        let executor = ProductPreviewExecutor(base: browser, originalProgram: original)
        let result = try await executor.execute(command(.observe), program: adapted)
        #expect(result == receipt)
        #expect(browser.calls.map { $0.0 } == [.observe, .observe])
        #expect(browser.calls.map { $0.1 } == [adapted.functionSource, original.functionSource])
    }

    @Test(arguments: [WebBridgeAction.captureTarget, .pinTarget, .releasePreparedTarget,
                      .renewPreparedTarget, .validate, .begin, .chunk, .commit, .discard])
    func aMissingChannelNeverRepeatsAnyOtherAction(_ action: WebBridgeAction) async throws {
        let original = try ChatGPTWebPageProgram.load(), adapted = ProductPreviewProgram.adapt(original)
        let browser = Browser([.failure(.invalidTarget)])
        let executor = ProductPreviewExecutor(base: browser, originalProgram: original)
        await #expect(throws: WebAdapterError.invalidTarget) {
            _ = try await executor.execute(command(action), program: adapted)
        }
        #expect(browser.calls.map { $0.0 } == [action])
    }

    @Test func aChangedTargetDoesNotTriggerASecondObservation() async throws {
        let original = try ChatGPTWebPageProgram.load(), adapted = ProductPreviewProgram.adapt(original)
        let browser = Browser([.failure(.nativeSelectionChanged)])
        let executor = ProductPreviewExecutor(base: browser, originalProgram: original)
        await #expect(throws: WebAdapterError.nativeSelectionChanged) {
            _ = try await executor.execute(command(.observe), program: adapted)
        }
        #expect(browser.calls.map { $0.0 } == [.observe])
    }
}
