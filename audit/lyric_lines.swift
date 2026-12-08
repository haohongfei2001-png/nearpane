import Foundation
import Vision
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let req = VNRecognizeTextRequest()
req.recognitionLevel = .accurate
req.usesLanguageCorrection = false
req.recognitionLanguages = CommandLine.arguments.count > 2 ? CommandLine.arguments[2].components(separatedBy: ",") : ["en-US"]
do {
    try VNImageRequestHandler(url: url).perform([req])
    let rows: [[String: Any]] = (req.results ?? []).compactMap { obs in
        guard let text = obs.topCandidates(1).first?.string else { return nil }
        let rect = obs.boundingBox
        return ["text": text, "cx": Double(rect.midX), "cy": Double(1 - rect.midY)]
    }
    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: rows))
} catch {
    FileHandle.standardError.write(Data(String(describing: error).utf8))
    exit(1)
}
