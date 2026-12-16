// External in-memory comparison only. Never emits lyric text or writes caches.
import Foundation
import CryptoKit

struct Input: Decodable {
    let lines: [String]
    let observed: String
    let simplified: Bool
}

@main struct ProjectionObserver {
    static func main() throws {
        let bytes = FileHandle.standardInput.readData(ofLength: 2_097_153)
        guard bytes.count <= 2_097_152 else { throw CocoaError(.fileReadTooLarge) }
        let input = try JSONDecoder().decode(Input.self, from: bytes)
        let projected = input.lines.map { value in
            input.simplified ? (value.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? value) : value
        }
        func normalized(_ value: String) -> String {
            value.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func hash(_ value: String) -> String {
            SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let expected = normalized(projected.joined(separator: "\n"))
        let observed = normalized(input.observed)
        let result: [String: Any] = ["sourceTextSHA256": hash(input.lines.joined(separator: "\n")),
            "expectedDisplaySHA256": hash(expected), "observedDisplaySHA256": hash(observed),
            "fullTextMatches": !expected.isEmpty && expected == observed,
            "cueCount": input.lines.count,
            "changedCueCount": zip(input.lines, projected).filter { pair in pair.0 != pair.1 }.count,
            "comparison": input.simplified ? "Traditional-Simplified" : "unchanged-original",
            "lyricTextExported": false]
        let output = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        FileHandle.standardOutput.write(output + Data("\n".utf8))
    }
}
