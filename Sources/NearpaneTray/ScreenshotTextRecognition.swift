import Foundation
import ImageIO
import VisionKit

/// On-demand Live Text only. VisionKit owns the model and request lifetime.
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
        do {
            try Task.checkCancellation()
            let analysis = try await ImageAnalyzer().analyze(image, orientation: orientation, configuration: config)
            try Task.checkCancellation()
            let text = analysis.transcript
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .noText : .text(text)
        } catch {
            return Task.isCancelled ? .cancelled : .unavailable
        }
    }
}
