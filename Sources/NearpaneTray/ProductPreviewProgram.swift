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
                      "document.visibilityState === 'visible' && visible(binding.editor)") else { return original }

        // The application already identifies this new card by the unique input
        // filename and original draft. Scaling, transcoding, browser zoom and a
        // different preview URL do not change which file crossed the input.
        let start = "    async function matches(original, url, converted) {"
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
