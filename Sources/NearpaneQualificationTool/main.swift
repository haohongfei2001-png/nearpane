import Foundation
import NearpaneCore

enum QualificationToolError: Error { case arguments, input, evidence, signature }

func readFile(_ path: String, limit: Int) throws -> Data {
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { try? file.close() }
    guard let data = try file.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit else {
        throw QualificationToolError.input
    }
    return data
}

@MainActor func run(_ args: [String]) async throws {
    guard args.count >= 4 else { throw QualificationToolError.arguments }
    let metadata = try PropertyListSerialization.propertyList(from: readFile(args[1], limit: 1_048_576),
                                                               options: [], format: nil)
    guard let info = metadata as? [String: Any], let authority = StageR4ReleaseAuthority(metadata: info) else {
        throw QualificationToolError.input
    }
    let expectedCDHash = args[2]
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    switch (args[0], args.count) {
    case ("stage", 5):
        let app = URL(fileURLWithPath: args[1]).deletingLastPathComponent().deletingLastPathComponent()
        let profile = URL(fileURLWithPath: args[4], isDirectory: true)
        guard let bundle = Bundle(url: app) else { throw QualificationToolError.input }
        let store = OfficialModuleStore(root: profile.appendingPathComponent("Modules"), bundle: bundle)
        _ = try await store.stageSpacesQualificationArchive(URL(fileURLWithPath: args[3]))
    case ("payload", 5):
        let payload = try JSONDecoder().decode(StageR4ReleaseAuthority.Payload.self, from: readFile(args[3], limit: 65_536))
        guard authority.validates(payload), payload.record.environment.hostCDHash == expectedCDHash else {
            throw QualificationToolError.evidence
        }
        try encoder.encode(payload).write(to: URL(fileURLWithPath: args[4]), options: .withoutOverwriting)
    case ("envelope", 6):
        let envelope = StageR4ReleaseAuthority.Envelope(payload: try readFile(args[3], limit: 65_536),
                                                        signature: try readFile(args[4], limit: 128))
        let bytes = try encoder.encode(envelope)
        guard authority.verify(bytes)?.environment.hostCDHash == expectedCDHash else { throw QualificationToolError.signature }
        try bytes.write(to: URL(fileURLWithPath: args[5]), options: .withoutOverwriting)
    case ("verify", 4):
        let data = try readFile(args[3], limit: StageR4ReleaseAuthority.maximumBytes)
        guard authority.verify(data)?.environment.hostCDHash == expectedCDHash else { throw QualificationToolError.signature }
    default:
        throw QualificationToolError.arguments
    }
}

do { try await run(Array(CommandLine.arguments.dropFirst())) }
catch {
    FileHandle.standardError.write(Data("Rejected R4 qualification: \(error)\n".utf8))
    exit(EXIT_FAILURE)
}
