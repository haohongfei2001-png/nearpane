// Link against the candidate's compiled NearpaneCore and WindowGeometryCore.
// Usage: install-local-module <signed-app> <archive-directory> <isolated-module-root>
// The app must be stopped before changing its isolated module installation.
// This exercises production installation with a local transport; it does not
// demonstrate that the candidate's release download URL has been published.
import Darwin
import Foundation
import NearpaneCore

@main struct InstallLocalModule {
    @MainActor static func main() async {
        do { try await install() }
        catch {
            FileHandle.standardError.write(Data("Local module installation failed: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor private static func install() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 3, args.allSatisfy({ $0.hasPrefix("/") }) else {
            FileHandle.standardError.write(Data("Usage: install-local-module <signed-app> <archive-directory> <isolated-module-root>\n".utf8))
            exit(2)
        }
        let appURL = URL(fileURLWithPath: args[0], isDirectory: true)
        let archives = URL(fileURLWithPath: args[1], isDirectory: true)
        let moduleRoot = URL(fileURLWithPath: args[2], isDirectory: true)
        guard let app = Bundle(url: appURL), let identifier = app.bundleIdentifier,
              ["com.holdsnow.nearpane", "com.holdsnow.nearpane.alpha"].contains(identifier),
              let build = (app.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init),
              let catalogURL = app.url(forResource: "OfficialModules", withExtension: "json") else {
            throw OfficialModuleError.catalog
        }
        let seal = Process()
        seal.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        seal.arguments = ["--verify", "--deep", "--strict", "-R",
            "=anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(PublicReleasePreset.teamID)\"",
            appURL.path]
        try seal.run(); seal.waitUntilExit()
        guard seal.terminationStatus == 0 else { throw OfficialModuleError.signature }
        let catalog = try JSONDecoder().decode(OfficialModuleCatalog.self,
            from: Data(contentsOf: catalogURL)).validated(for: build)
        guard let artifact = catalog.modules.first(where: { $0.id == BuiltinCatalog.screenshots }) else {
            throw OfficialModuleError.catalog
        }
        let archive = archives.appendingPathComponent(artifact.archiveName)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-local-module-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        // Only the transport differs. Default extraction, manifest verification,
        // official signature checks, receipt writing and rollback remain active.
        let store = OfficialModuleStore(root: moduleRoot, catalog: catalog, hostBuild: build, fetch: { url in
            guard url == artifact.url else { throw OfficialModuleError.catalog }
            let copy = work.appendingPathComponent(UUID().uuidString + ".zip")
            try FileManager.default.copyItem(at: archive, to: copy)
            return copy // The production installer removes its downloaded copy.
        })
        try await store.install(artifact.id)
        guard store.isInstalled(artifact.id), await store.permitsStart(artifact.id) else {
            throw OfficialModuleError.notInstalled
        }
        let receipt = moduleRoot.appendingPathComponent("Installed/" + artifact.id + "/install-receipt.json")
        let result: [String: Any] = [
            "source": "Local candidate archive; production trust checks",
            "hostBuild": build, "moduleID": artifact.id, "version": artifact.version,
            "archiveSHA256": artifact.sha256, "archiveByteCount": artifact.byteCount,
            "networkRequests": 0, "moduleRoot": moduleRoot.path,
            "receipt": try JSONSerialization.jsonObject(with: Data(contentsOf: receipt))
        ]
        let output = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try FileHandle.standardOutput.write(contentsOf: output + Data("\n".utf8))
    }
}
