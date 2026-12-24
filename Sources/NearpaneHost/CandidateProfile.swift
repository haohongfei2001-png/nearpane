#if canImport(SaytileKit)
import AppKit
import SQLite3
import ImageIO
import NearpaneCore
import NearpaneTray
import NearpaneUI
import RiftletCapture
import RiftletCore
import SaytileKit
import UniformTypeIdentifiers

/// Used only by the separately identified development candidate. Publish the first-run
/// directory as one unit so an interrupted seed never duplicates revisions or imports.
enum CandidateProfile {
    static let identifier = "com.holdsnow.nearpane.alpha"
    static var selected: Bool { PublicReleasePreset.localPreview || Bundle.main.bundleIdentifier == identifier || IndependentStagePolicy.workspaceRequested }

    static var containerName: String {
        if PublicReleasePreset.localPreview { return "Nearpane Preview 020 Profiles" }
        return IndependentStagePolicy.workspaceRequested ? "Nearpane Independent Stage Profiles" : "Nearpane Alpha Profiles"
    }

    @MainActor static func open(in parent: URL, publicRelease: Bool = PublicReleasePreset.isActive) async throws -> (ProfileLease, URL) {
        let fm = FileManager.default
        let root = parent.appendingPathComponent(containerName, isDirectory: true)
        try ProfileLease.checkPath(root)
        if !fm.fileExists(atPath: root.path) {
            try ProfileLease.ensureProfileParent(parent)
            try ProfileLease.checkPath(root)
            let stage = parent.appendingPathComponent(".nearpane-alpha-" + UUID().uuidString)
            let id = UUID().uuidString.lowercased()
            let generation = stage.appendingPathComponent("generations/" + id)
            try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: stage) }
            try fm.createDirectory(at: generation, withIntermediateDirectories: true)
            try await seed(at: generation, examples: false, publicRelease: publicRelease)
            let index: [String: Any] = ["format": 1, "active": id, "previous": NSNull(), "imports": [String: String]()]
            try JSONSerialization.data(withJSONObject: index, options: .sortedKeys)
                .write(to: stage.appendingPathComponent("profile-index.json"), options: .withoutOverwriting)
            do { try fm.moveItem(at: stage, to: root) }
            catch { guard fm.fileExists(atPath: root.path) else { throw error } }
        }
        if fm.fileExists(atPath: root.appendingPathComponent("transaction.json").path) {
            _ = try await ProfileHelper.run("recover", root: root)
        }
        // A previous Alpha may still own a schema-5 generation. Release our
        // probing lease before the helper takes the same exclusive writer lock.
        do {
            let lease = try ProfileLease(root: root)
            let active = try lease.activeGeneration(publicRelease: publicRelease)
            // The lease validates profile identity and paths. ExistingLibrary
            // checks the screenshot schema under its own lock before any writer
            // opens. An inactive optional store cannot veto the whole host.
            if publicRelease { return (lease, active) }
            if try inspectStores(in: active)["voiceSchema"] == 6 { return (lease, active) }
        }
        _ = try await ProfileHelper.run("upgrade-voice", root: root)
        let lease = try ProfileLease(root: root)
        let active = try lease.activeGeneration()
        guard try inspectStores(in: active)["voiceSchema"] == 6 else { throw CocoaError(.fileReadCorruptFile) }
        return (lease, active)
    }

    /// Check both formats before any domain constructor can run its writable migration code.
    static func inspectStores(in root: URL, counts: Bool = false) throws -> [String: Int] {
        var result: [String: Int] = [:]
        for (path, supported, table) in [("Nearpane/Voice/Saytile.sqlite", [5, 6], "recordings"),
                                         ("Riftlet/queue.sqlite", RiftletLibraryFormat.supported, "assets")] {
            let url = root.appendingPathComponent(path)
            if PublicReleasePreset.isActive && (table == "recordings" || !FileManager.default.fileExists(atPath: url.path)) { continue }
            for suffix in ["", "-wal", "-shm", "-journal"] {
                try ProfileLease.checkPath(URL(fileURLWithPath: url.path + suffix))
            }
            var db: OpaquePointer?
            let opened = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil)
            defer { sqlite3_close(db) }
            guard opened == SQLITE_OK else { throw inspectionError(opened) }
            func integer(_ sql: String) throws -> Int {
                var stmt: OpaquePointer?
                let prepared = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
                defer { sqlite3_finalize(stmt) }
                guard prepared == SQLITE_OK else { throw inspectionError(prepared) }
                let stepped = sqlite3_step(stmt)
                guard stepped == SQLITE_ROW else { throw inspectionError(stepped) }
                return Int(sqlite3_column_int64(stmt, 0))
            }
            let version = try integer("PRAGMA user_version")
            guard supported.contains(version) else {
                throw NSError(domain: "Nearpane.Profile", code: 4, userInfo: [NSLocalizedDescriptionKey: "这份资料的数据库格式与当前 Nearpane 不兼容。请使用对应的版本。"])
            }
            if counts {
                result[table] = try integer("SELECT count(*) FROM " + table)
            } else {
                // The database header's user_version can survive a damaged schema page.
                // Check an expected table without scanning its contents on normal startup.
                _ = try integer("SELECT EXISTS(SELECT 1 FROM " + table + " LIMIT 1)")
                if table == "recordings" { result["voiceSchema"] = version }
            }
        }
        return result
    }

    private static func inspectionError(_ code: Int32) -> NSError {
        let description: String
        switch code & 0xff {
        case SQLITE_CANTOPEN, SQLITE_READONLY, SQLITE_PERM, SQLITE_AUTH:
            description = "无法以只读方式核对数据库。请检查资料目录的读取权限；从备份恢复时，请使用完整的资料目录。"
        case SQLITE_BUSY, SQLITE_LOCKED:
            description = "数据库正在使用，请先正常退出占用这份资料的应用，再重新打开。"
        case SQLITE_CORRUPT:
            description = "SQLite 报告数据库结构损坏。请保留原件并检查完整备份。"
        case SQLITE_NOTADB:
            description = "SQLite 无法识别此数据库文件。请保留原件并核对资料来源。"
        default:
            description = "资料库的只读检查未能完成。已停止打开这份资料。"
        }
        return NSError(domain: "Nearpane.Profile.SQLite", code: Int(code),
                       userInfo: [NSLocalizedDescriptionKey: description])
    }

    @MainActor static func prepareFixture(in parent: URL, examples: Bool = false) async throws -> URL {
        let fm = FileManager.default
        let root = parent.appendingPathComponent("support")
        try ProfileLease.checkPath(root)
        if fm.fileExists(atPath: root.path) {
            for name in ["profile.version","Nearpane","Nearpane/Voice","Riftlet","Nearpane/host-configuration.json"] {
                try ProfileLease.checkPath(root.appendingPathComponent(name))
            }
            guard try Data(contentsOf: root.appendingPathComponent("profile.version")) == ProfileLease.marker else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return root
        }
        let stage = parent.appendingPathComponent(".nearpane-fixture-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        try await seed(at: stage, examples: examples)
        try fm.moveItem(at: stage, to: root)
        return root
    }

    @MainActor private static func seed(at stage: URL, examples: Bool, publicRelease: Bool = PublicReleasePreset.isActive) async throws {
        let fm = FileManager.default
        let support = stage.appendingPathComponent("Nearpane")
        let library = stage.appendingPathComponent("Riftlet")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        try Data().write(to: library.appendingPathComponent("instance.lock"), options: .withoutOverwriting)
        if !publicRelease {
            try await seedGallery(library, includeExamples: examples)
            let voice = try SaytileStore(directory: support.appendingPathComponent("Voice"))
            if examples {
                let row = try await voice.createRecording()
                try await voice.finishRecording(id: row.id)
                try await voice.saveEdit(recordingID: row.id, text: "示例手记\n雨停了。沿街的树叶还挂着水珠。")
            }
            try await voice.close()
        }
        var config = HostConfiguration()
        let screens = SystemScreens.geometry()
        config.preferredDisplayID = (publicRelease ? screens.first : (screens.dropFirst().first ?? screens.first))?.id
        try await FileConfigurationStore(url: support.appendingPathComponent("host-configuration.json")).save(config)
        try ProfileLease.marker.write(to: stage.appendingPathComponent("profile.version"))
    }

    private static func seedGallery(_ root: URL, includeExamples: Bool) async throws {
        let queue = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"))
        guard includeExamples else { return }
        let importer = PrivateAssetImporter(privateRoot: root, store: queue)
        let examples = root.appendingPathComponent("examples")
        try FileManager.default.createDirectory(at: examples, withIntermediateDirectories: false)
        for i in 0..<5 {
            let url = examples.appendingPathComponent("sample-\(i + 1).png")
            guard let c = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
            c.setFillColor(red: 0.13, green: 0.25 + 0.09 * Double(i), blue: 0.38, alpha: 1)
            c.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
            c.setStrokeColor(gray: 1, alpha: 0.9)
            c.setLineWidth(3)
            for x in 0...320 {
                let p = CGPoint(x: Double(x), y: 90 + 55 * sin(Double(x) / (16 + 6 * Double(i))))
                if x == 0 { c.move(to: p) } else { c.addLine(to: p) }
            }
            c.strokePath()
            guard let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(out, image, nil)
            guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
            try await importer.importFile(at: url, origin: .synthetic)
        }
    }
}
#endif
