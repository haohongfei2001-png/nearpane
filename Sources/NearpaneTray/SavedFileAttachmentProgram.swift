import CryptoKit
import Foundation
import RiftletAdapters

/// The reviewed browser handoff is a shared Host capability. File use does not
/// instantiate the screenshot module, install its package, or create its queue.
enum SavedFileAttachmentProgram {
    // The supported destination currently accepts documents up to 512 MB. More
    // specific type/account limits are enforced by the actual receiving page.
    static let maximumBytes: Int64 = 512 * 1024 * 1024

    static func load() throws -> WebPageProgram {
        let original: WebPageProgram
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let root = Bundle.main.resourceURL else { throw WebAdapterError.programUnavailable }
            let url = root.appendingPathComponent("SharedAttachments/chatgpt-web-20261027.js")
            let source = try String(contentsOf: url, encoding: .utf8)
            original = WebPageProgram(sourceID: ChatGPTWebPageProgram.sourceID, functionSource: source,
                maximumChunkBytes: 256 * 1024, inputDiscoveryTimeout: 3)
        } else {
            original = try ChatGPTWebPageProgram.load()
        }
        return try adapt(original)
    }

    static func adapt(_ original: WebPageProgram) throws -> WebPageProgram {
        let digest = SHA256.hash(data: Data(original.functionSource.utf8))
            .map { String(format: "%02x", $0) }.joined()
        guard digest == ProductPreviewProgram.originalDigest else { throw WebAdapterError.programUnavailable }
        let compatible = ProductPreviewProgram.adapt(original)
        guard compatible.functionSource != original.functionSource else { throw WebAdapterError.programUnavailable }
        var source = compatible.functionSource
        func replace(_ old: String, _ new: String) throws {
            guard source.components(separatedBy: old).count == 2 else { throw WebAdapterError.programUnavailable }
            source = source.replacingOccurrences(of: old, with: new)
        }
        try replace("const MAX_BYTES = 128 * 1024 * 1024", "const MAX_BYTES = 512 * 1024 * 1024")
        try replace("typeof command.uploadName !== 'string' || !command.uploadName.startsWith(namePrefix)\n        || !/^[a-z0-9]{1,16}$/i.test(command.uploadName.slice(namePrefix.length))",
            #"typeof command.uploadName !== 'string' || !command.uploadName.length || /[\/\u0000]/.test(command.uploadName)"#)
        try replace(#"!/^image\/[a-z0-9][a-z0-9.+-]{0,63}$/i.test(command.mediaType)"#,
            #"!/^[a-z0-9][a-z0-9.+-]*\/[a-z0-9][a-z0-9.+-]*$/i.test(command.mediaType)"#)
        try replace("command.byteCount < 1", "command.byteCount < 0")
        // Files keep their real names. An older same-name card must never become
        // positive evidence for this operation; actual input is still reported.
        try replace("if (!surface) registry.blobWindowUntil = performance.now() + 10000;",
            "return; // Preserve new-card failure detection; do not infer file completion from image previews.")
        // Do not disguise an unhandled synthetic paste as a successful file
        // attachment. The receiving application's own file field is required.
        try replace("if (fallback && op.inputCount === 0 && validDraft(op.binding)",
                    "if (false && fallback && op.inputCount === 0 && validDraft(op.binding)")
        // The file transport observes the initial command until it settles;
        // screenshot-specific preview watchers add no evidence for PDFs/files.
        source = source.replacingOccurrences(of:
            "if (op.changeReturned && !op.start && !op.reportedCardFailure && sameDraft(op.binding)) watchHandoff(op);",
            with: "// The native file handoff has returned; no screenshot preview watcher.")
        source = source.replacingOccurrences(of: "op.converted = convertedBaseline(op, file);", with: "op.converted = null;")
        source = source.replacingOccurrences(of: "if (native.applicationID === 'com.microsoft.edgemac') op.encodedPreview = watchEncodedPreview(file, op.name);",
            with: "op.encodedPreview = null;")
        guard source.utf8.count <= ChatGPTWebPageProgram.maximumSourceBytes else { throw WebAdapterError.programUnavailable }
        return WebPageProgram(sourceID: original.sourceID, functionSource: source,
            maximumChunkBytes: compatible.maximumChunkBytes, inputDiscoveryTimeout: compatible.inputDiscoveryTimeout,
            pinSource: compatible.pinSource)
    }
}
