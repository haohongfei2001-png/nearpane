import Foundation
import Vision

/// User-initiated, local recognition only. A single worker serializes Vision
/// requests; cancelled requests waiting for the worker do not start recognition.
actor ScreenshotTextRecognition {
    static let shared = ScreenshotTextRecognition()

    enum Result: Equatable, Sendable {
        case text(String)
        case noText
        case unavailable
        case cancelled
    }

    /// Vision documents cancel() as aborting a request in progress. The
    /// wrapped request is configured and read only on this actor; cancellation
    /// is the sole cross-thread call.
    private final class AbortableRequest: @unchecked Sendable {
        let request = VNRecognizeTextRequest()
        func cancel() { request.cancel() }
    }

    func recognize(_ original: Data) async -> Result {
        guard !Task.isCancelled else { return .cancelled }
        let abortable = AbortableRequest()
        let request = abortable.request
        request.recognitionLevel = .accurate
        // Screenshots contain identifiers, numbers, code and mixed languages.
        // Do not deliberately rewrite the recognised text as corrected prose.
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        do {
            let supported = try request.supportedRecognitionLanguages()
            let preferred = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
            if !preferred.isEmpty { request.recognitionLanguages = preferred }
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try VNImageRequestHandler(data: original, options: [:]).perform([request])
            } onCancel: {
                abortable.cancel()
            }
            guard !Task.isCancelled else { return .cancelled }
            let lines = (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first?.string
            }
            let text = lines.joined(separator: "\n")
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .noText : .text(text)
        } catch {
            return Task.isCancelled ? .cancelled : .unavailable
        }
    }
}
