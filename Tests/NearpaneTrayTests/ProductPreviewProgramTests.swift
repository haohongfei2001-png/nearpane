import Foundation
import Testing
import RiftletCore
@testable import RiftletAdapters
@testable import NearpaneTray

@MainActor struct ProductPreviewProgramTests {
    @Test func ordinaryAttachmentDoesNotRequirePreviewsOrPermanentBrowserFocus() throws {
        let original = try ChatGPTWebPageProgram.load()
        let adapted = ProductPreviewProgram.adapt(original)
        #expect(adapted.functionSource != original.functionSource)
        #expect(adapted.functionSource.utf8.count <= ChatGPTWebPageProgram.maximumSourceBytes)
        #expect(adapted.pinSource != original.pinSource)
        #expect(adapted.pinSource?.contains("=== parts.form, false, acceptsAuxiliaryFocus);") == true)
        #expect(!adapted.functionSource.contains("globalThis.addEventListener('blur', retireWrites);"))
        #expect(adapted.functionSource.contains("item.belongsToOriginalDraft = true;"))
        #expect(!adapted.functionSource.contains("bitmap.width !== image.naturalWidth"))
        #expect(adapted.sourceID == original.sourceID)
        #expect(adapted.maximumChunkBytes == original.maximumChunkBytes)
        #expect(adapted.inputDiscoveryTimeout == original.inputDiscoveryTimeout)
        #expect(ProductPreviewProgram.adapt(adapted).functionSource == adapted.functionSource)
    }

    @Test func onlyHostFocusCanSelectThePreviouslyUsedBrowser() {
        #expect(ProductAttachmentFocus.choosesPreviousBrowser(frontPID: 100, hostPID: 100))
        #expect(!ProductAttachmentFocus.choosesPreviousBrowser(frontPID: 200, hostPID: 100))
        #expect(!ProductAttachmentFocus.choosesPreviousBrowser(frontPID: nil, hostPID: 100))
    }

    @Test func anUnrecognizedResourceIsLeftUnchanged() throws {
        let original = try ChatGPTWebPageProgram.load()
        let changed = WebPageProgram(sourceID: original.sourceID,
            functionSource: original.functionSource + "\n// future resource",
            maximumChunkBytes: original.maximumChunkBytes,
            inputDiscoveryTimeout: original.inputDiscoveryTimeout, pinSource: original.pinSource)
        #expect(ProductPreviewProgram.adapt(changed).functionSource == changed.functionSource)
    }

    #if NEARPANE_LEGACY_FILES
    @Test func sharedFileProgramRetainsTheNativeTargetAndOneShotInputWhileAcceptingDocuments() throws {
        let original = try ChatGPTWebPageProgram.load()
        let file = try SavedFileAttachmentProgram.adapt(original)
        #expect(file.functionSource.utf8.count <= ChatGPTWebPageProgram.maximumSourceBytes)
        #expect(file.pinSource == ProductPreviewProgram.adapt(original).pinSource)
        #expect(file.functionSource.contains("op.committed = true; // Once-only"))
        #expect(file.functionSource.contains("file = new File(op.chunks, op.name"))
        #expect(file.functionSource.contains("Reflect.apply(setter, this, [files])"))
        #expect(!file.functionSource.contains("command.uploadName.startsWith(namePrefix)"))
        #expect(!file.functionSource.contains(#"!/^image\/[a-z0-9]"#))
        #expect(file.functionSource.contains("if (false && fallback"))
        #expect(file.functionSource.contains("Preserve new-card failure detection"))
        #expect(file.functionSource.contains("const MAX_BYTES = 512 * 1024 * 1024"))
        let changed = WebPageProgram(sourceID: original.sourceID, functionSource: original.functionSource + "\n// future resource")
        #expect(throws: WebAdapterError.programUnavailable) { try SavedFileAttachmentProgram.adapt(changed) }
    }
    #endif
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
