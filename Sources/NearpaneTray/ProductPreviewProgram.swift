import CryptoKit
import Foundation
import RiftletAdapters

/// Host compatibility for the installed ChatGPT handoff program. Target identity,
/// original bytes and one input per invocation remain in the upstream transport.
/// Focus loss and a transformed thumbnail are presentation facts, not rejection
/// criteria for a user-selected draft or an already returned file input.
enum ProductPreviewProgram {
    static let originalDigest = "72a7f8174d5eefa3cdcbd466408ebd5a35d236e585bcfc14b330eb3a95bbf995"

    static func adapt(_ original: WebPageProgram) -> WebPageProgram {
        let digest = SHA256.hash(data: Data(original.functionSource.utf8))
            .map { String(format: "%02x", $0) }.joined()
        guard digest == originalDigest else { return original }
        var source = original.functionSource
        func replace(_ old: String, _ new: String) -> Bool {
            guard source.components(separatedBy: old).count == 2 else { return false }
            source = source.replacingOccurrences(of: old, with: new)
            return true
        }
        // The host checks the actual native window/tab immediately before input.
        // Selecting the sidebar, an attachment menu, or another control in the
        // same composer must not destroy the click's document-local receiver.
        guard replace("=== parts.form, true, acceptsAuxiliaryFocus);",
                      "=== parts.form, false, acceptsAuxiliaryFocus);"),
              replace("    globalThis.addEventListener('blur', retireWrites);",
                      "    // Native selection, navigation and visibility still retire changed targets."),
              replace("document.visibilityState === 'visible' && document.hasFocus() && visible(binding.editor)",
                      "document.visibilityState === 'visible' && visible(binding.editor)"),
              replace("      if (pending.size >= 3) { forget(); fail('CLICK_PIN_LIMIT'); }",
                      "      // Actual user clicks are not limited by the former hover-preparation pool.") else { return original }

        // A file field or attachment opener may be mounted/replaced after the
        // click. The native tab and editor own the action, not an old DOM node.
        let preparationStart = "  function prepareAttachment(binding, generation) {"
        let preparationEnd = "  function preserveSelection(binding) {"
        guard let preparationLower = source.range(of: preparationStart),
              let preparationUpper = source.range(of: preparationEnd, range: preparationLower.upperBound..<source.endIndex)
        else { return original }
        source.replaceSubrange(preparationLower.lowerBound..<preparationUpper.lowerBound, with: """
          function prepareAttachment(binding, generation) {
            const entries = entryControls(binding), field = directInput(binding, entries);
            return {field, opener: entries.length === 1 ? entries[0] : null,
              current: () => generation.writable(), close() {}};
          }

        """)
        guard replace("""
            if (prepared?.field && input !== prepared.field)
              return retire('targetInvalidBeforeInput', 'prepare', 'targetChanged');
            const enabledField = input && prepared?.acceptsEnabledField?.(input);
            if (input && (!prepared || input === prepared.field || enabledField)) {
        """, """
            if (input) {
        """), replace("execute(input, false, enabledField ? prepared.acceptsEnabledField : undefined)", "execute(input)"),
              replace("""
            if (prepared && (!prepared.opener || !entries.includes(prepared.opener)))
              return retire('attachmentEntryUnavailable', 'entry', 'entryUnavailable');
            return discoverThroughEntry(op, prepared ? [prepared.opener] : entries, execute, retire);
        """, """
            return discoverThroughEntry(op, entries, execute, retire);
        """) else { return original }

        // Before any setter has run, the same original editor can receive a
        // normal image-paste event when the page exposes no usable file picker.
        // It contains only this File, changes no system clipboard or draft text,
        // and is never attempted after a submitted/uncertain file input.
        guard replace("  const retire = (reason, stage, cause) => {", """
          let fallbackInput = null;
          const retire = (reason, stage, cause) => {
            const fallback = fallbackInput;
            if (fallback && op.inputCount === 0 && validDraft(op.binding)
                && ['attachmentEntryUnavailable','attachmentInputNotCreated'].includes(reason)) {
              fallbackInput = null;
              return fallback();
            }
        """), replace("  const run = () => {", """
          fallbackInput = () => {
            const binding = op.binding;
            if (!validDraft(binding)) return retire('targetInvalidBeforeInput', 'prepare', 'targetChanged');
            if (registry.busy.has(binding.form)) return retire('inputExecutionBusy', 'prepare', 'executionBusy');
            const restore = preserveSelection(binding);
            try {
              const paste = new ClipboardEvent('paste', {clipboardData: transfer,
                bubbles: true, cancelable: true, composed: true});
              if (paste.clipboardData?.files.length !== 1)
                return retire('inputPreparationFailed', 'prepare', 'unsupportedInput');
              op.recoverySurface = op.mediaType === 'image/png' ? recoverySurface(op) : null;
              op.oldErrorMembers = failureShellBeforeInput(op.name);
              op.previewBaseline = new WeakMap([...document.querySelectorAll(previewSelector)].map(node => [node, previewValue(node)]));
              op.converted = convertedBaseline(op, file);
              if (native.applicationID === 'com.microsoft.edgemac') op.encodedPreview = watchEncodedPreview(file, op.name);
              registry.files.set(file, op);
              registry.busy.add(binding.form);
              // Once entered, an exception/observation miss stays unknown.
              op.inputCount = 1; op.inputSequence = tick(); op.inputTime = performance.now();
              op.blobSerialBeforeInput = registry.blobSerial ?? 0; registry.blobWindowUntil = op.inputTime + 10000;
              diag.stage = 'change'; diag.setterEntered = true;
              binding.editor.dispatchEvent(paste);
              op.changeReturned = true; diag.changeReturned = true; diag.stage = 'observation';
              if (op.mediaType === 'image/png') rememberEnrolledDraft(binding, registry.witnessGeneration);
            } catch (error) {
              diag.exceptionType = exceptionName(error); diag.cause = 'deliveryUncertain';
            } finally {
              registry.busy.delete(binding.form); op.executionPending = false; restore();
            }
            if (op.inputCount === 0) return retire('inputPreparationFailed', 'prepare', 'unsupportedInput');
            const result = observe(op);
            if (op.changeReturned && !op.start && !op.reportedCardFailure && sameDraft(op.binding)) watchHandoff(op);
            return result;
          };
          const run = () => {
        """) else { return original }

        // The application already identifies this new card by the unique input
        // filename and original draft. Scaling, transcoding, browser zoom and a
        // different preview URL do not change which file crossed the input.
        let start = "    // Each slice ends on a three-byte boundary. Do not materialize another"
        let end = "    const altered = record =>"
        guard let lower = source.range(of: start), let upper = source.range(of: end, range: lower.upperBound..<source.endIndex)
        else { return original }
        source.replaceSubrange(lower.lowerBound..<upper.lowerBound, with: """
            async function matches(original, url, converted) {
              return current() && image.complete && image.naturalWidth > 0
                && image.currentSrc === source;
            }

        """)
        guard replace("""
                if (!src || !(src.startsWith('data:image/png;base64,') || src.startsWith('data:image/jpeg;base64,'))
                    || (candidate.currentSrc && candidate.currentSrc !== src) || src.length > 23 + 4 * Math.ceil(maxEncodedBytes / 3)) return 'unavailable';
        """, """
                if (!src || (candidate.currentSrc && candidate.currentSrc !== src)) return 'unavailable';
        """),
              replace("    if (op.changeReturned) item.state = 'inputTriggered';", """
            if (op.changeReturned) {
              item.state = 'inputTriggered';
              // This is the historical fact recorded at the guarded input
              // boundary, even if observation later loses the original editor.
              item.belongsToOriginalDraft = true;
            }
        """) else { return original }

        let sections = source.components(separatedBy: "\n  // RIFTLET_CLICK_PIN_END\n")
        guard sections.count == 2, source.utf8.count <= ChatGPTWebPageProgram.maximumSourceBytes else { return original }
        let pin = sections[0].split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.drop(while: { $0 == " " }) }.joined(separator: "\n") + "\n  return 'refused';\n}"
        guard pin.utf8.count < 20 * 1024 else { return original }
        return WebPageProgram(sourceID: original.sourceID, functionSource: source,
            maximumChunkBytes: original.maximumChunkBytes,
            inputDiscoveryTimeout: original.inputDiscoveryTimeout, pinSource: pin)
    }
}
