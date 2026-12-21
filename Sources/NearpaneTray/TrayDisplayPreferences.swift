import Foundation
import RiftletCore

/// Legacy file settings round-trip for rollback. No collector or file store is
/// initialized from these fields by the screenshot module.
struct TrayDisplayPreferences: Codable, Equatable {
    var version = 1
    var screenshotSeconds: TimeInterval? = 120
    var fileSeconds: TimeInterval? = nil
    var collectDownloads = false
    static let filename = "tray-display-settings.json"

    init(screenshotSeconds: TimeInterval? = 120, fileSeconds: TimeInterval? = nil, collectDownloads: Bool = false) {
        self.screenshotSeconds = screenshotSeconds; self.fileSeconds = fileSeconds
        self.collectDownloads = collectDownloads
    }
    private enum CodingKeys: String, CodingKey { case version, screenshotSeconds, fileSeconds, collectDownloads }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        guard values.contains(.screenshotSeconds) else { throw CocoaError(.coderReadCorrupt) }
        screenshotSeconds = try values.decodeIfPresent(Double.self, forKey: .screenshotSeconds)
        fileSeconds = values.contains(.fileSeconds) ? try values.decodeIfPresent(Double.self, forKey: .fileSeconds) : 600
        collectDownloads = try values.decodeIfPresent(Bool.self, forKey: .collectDownloads) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        if let screenshotSeconds { try values.encode(screenshotSeconds, forKey: .screenshotSeconds) }
        else { try values.encodeNil(forKey: .screenshotSeconds) }
        if let fileSeconds { try values.encode(fileSeconds, forKey: .fileSeconds) }
        else { try values.encodeNil(forKey: .fileSeconds) }
        try values.encode(collectDownloads, forKey: .collectDownloads)
    }
    func validate() throws {
        guard version == 1,
              [screenshotSeconds, fileSeconds].allSatisfy({ $0.map { $0.isFinite && (10...86_400).contains($0) } ?? true }) else {
            throw CocoaError(.coderReadCorrupt)
        }
    }
    static func load(in root: URL) throws -> Self {
        let canonical = root.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: canonical.path) {
            let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: canonical))
            try value.validate(); return value
        }
        // Earlier integrations could retain upstream lifecycle preferences under
        // different settings filenames. Read only the explicit duration key;
        // do not rewrite the source, reinterpret null as on, or import user media.
        let candidates = (try? FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])) ?? []
        for url in candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent.lowercased()
            guard url.pathExtension == "json", name.contains("settings") || name.contains("preferences") || name.contains("lifecycle"),
                  let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  (attributes.fileSize ?? Int.max) <= 65_536,
                  let data = try? Data(contentsOf: url),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let settings = object["lifecycle"] as? [String: Any] ?? object
            guard let raw = settings["archiveAfterSeconds"] else { continue }
            if raw is NSNull { return .init(screenshotSeconds: nil) }
            if let seconds = raw as? Double, seconds.isFinite, (60...600).contains(seconds) {
                return .init(screenshotSeconds: seconds)
            }
        }
        return .init()
    }
    func save(in root: URL) throws {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = root.appendingPathComponent(Self.filename)
        try encoder.encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    func isCurrent(_ row: AssetRecord, at now: Date) -> Bool {
        guard row.visibility == .visible else { return false }
        return isWithinScreenshotDisplayPeriod(row.image, at: now)
    }
    func isWithinScreenshotDisplayPeriod(_ image: ImportedAsset, at now: Date) -> Bool {
        screenshotSeconds.map { now < image.importedAt.addingTimeInterval($0) } ?? true
    }
}
