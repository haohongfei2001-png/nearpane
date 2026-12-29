import Foundation
import ImageIO
import VisionKit
import Vision

/// On-demand, on-device recognition. Only an empty Live Text result needs a second read.
/// No index, temporary image, clipboard access or scanning at launch.
struct ScreenshotTextRecognition: Sendable {
    static let shared = ScreenshotTextRecognition()

    enum Result: Equatable, Sendable {
        case text(String)
        case noText
        case unavailable
        case cancelled
    }

    func recognize(_ original: Data) async -> Result {
        guard !Task.isCancelled else { return .cancelled }
        // ImageIO can report a partial PNG as complete and render blank
        // lines. Require the PNG end chunk before accepting a transcript.
        if original.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
           !original.suffix(12).elementsEqual([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]) {
            return .unavailable
        }
        guard ImageAnalyzer.isSupported,
              let source = CGImageSourceCreateWithData(original as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { return .unavailable }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (info?[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        var config = ImageAnalyzer.Configuration([.text])
        config.locales = ["zh-Hans", "zh-Hant", "en-US"]
        let result = await analyzeText {
            let analysis = try await ImageAnalyzer().analyze(image, orientation: orientation, configuration: config)
            return analysis.transcript
        }
        return confirmEmpty(result, image: image, orientation: orientation)
    }

    // An available Live Text service can return an empty transcript for a
    // legible image. Reuse the decoded pixels, never the clipboard or file.
    func confirmEmpty(_ result: Result, image: CGImage, orientation: CGImagePropertyOrientation) -> Result {
        guard !Task.isCancelled else { return .cancelled }
        guard result == .noText else { return result }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        do {
            try VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:]).perform([request])
            guard !Task.isCancelled else { return .cancelled }
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? .noText : .text(text)
        } catch {
            return Task.isCancelled ? .cancelled : .unavailable
        }
    }

    // The system analysis service can interrupt or invalidate a connection between two
    // requests. Repeat only that read, once, with a fresh analyzer. Decoding
    // and the caller's clipboard transaction each still happen just once.
    func analyzeText(_ read: () async throws -> String) async -> Result {
        do {
            try Task.checkCancellation()
            let text: String
            do {
                text = try await read()
            } catch let error as CocoaError where error.code == .xpcConnectionInvalid || error.code == .xpcConnectionInterrupted {
                try Task.checkCancellation()
                text = try await read()
            }
            try Task.checkCancellation()
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .noText : .text(text)
        } catch {
            return Task.isCancelled ? .cancelled : .unavailable
        }
    }
}
