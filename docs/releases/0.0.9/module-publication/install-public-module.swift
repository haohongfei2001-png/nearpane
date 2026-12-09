// Native diagnostic CLI linked to the final candidate's unmodified NearpaneCore.
// Uses OfficialModuleStore defaults: real URLSession download, extraction and signature checks.
// Usage: install-public-module <signed-app> <new-isolated-module-root>
import Darwin
import Foundation
import CryptoKit
import NearpaneCore

@main struct InstallPublicModule {
    @MainActor static func main() async {
        do { try await install() }
        catch {
            FileHandle.standardError.write(Data("Public module installation failed: \(error)\n".utf8))
            exit(1)
        }
    }
    @MainActor private static func install() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 2, args.allSatisfy({ $0.hasPrefix("/") }) else { exit(2) }
        let appURL = URL(fileURLWithPath: args[0], isDirectory: true)
        let moduleRoot = URL(fileURLWithPath: args[1], isDirectory: true)
        guard !FileManager.default.fileExists(atPath: moduleRoot.path),
              let app = Bundle(url: appURL), let identifier = app.bundleIdentifier,
              identifier == "com.holdsnow.nearpane.alpha",
              app.object(forInfoDictionaryKey: "NearpaneSourceRevision") as? String == "ef3ba8739587fe2cc17217132878a9bd9b20d6f9",
              app.object(forInfoDictionaryKey: "NearpaneSourceState") as? String == "clean",
              let build = (app.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init),
              build == 129, let catalogURL = app.url(forResource: "OfficialModules", withExtension: "json")
        else { throw OfficialModuleError.catalog }
        let seal = Process()
        seal.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        seal.arguments = ["--verify", "--deep", "--strict", "-R",
            "=anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(PublicReleasePreset.teamID)\"",
            appURL.path]
        try seal.run(); seal.waitUntilExit()
        guard seal.terminationStatus == 0 else { throw OfficialModuleError.signature }
        let catalog = try JSONDecoder().decode(OfficialModuleCatalog.self, from: Data(contentsOf: catalogURL)).validated(for: build)
        guard let artifact = catalog.modules.first(where: { $0.id == BuiltinCatalog.screenshots }),
              artifact.url.absoluteString == "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-0.0.9-129/Nearpane-0.0.9-129-riftlet.zip"
        else { throw OfficialModuleError.catalog }
        let store = OfficialModuleStore(root: moduleRoot, catalog: catalog, hostBuild: build)
        try await store.install(artifact.id)
        let installed = store.isInstalled(artifact.id)
        let permitted = await store.permitsStart(artifact.id)
        guard installed, permitted else { throw OfficialModuleError.notInstalled }
        let receipt = moduleRoot.appendingPathComponent("Installed/" + artifact.id + "/install-receipt.json")
        let executable = appURL.appendingPathComponent("Contents/MacOS/NearpaneHost")
        let hostHash = SHA256.hash(data: try Data(contentsOf: executable)).map { String(format: "%02x", $0) }.joined()
        let result: [String: Any] = [
            "source": "Final candidate compiled NearpaneCore; default production network transport and trust checks",
            "sourceRevision": "ef3ba8739587fe2cc17217132878a9bd9b20d6f9",
            "hostExecutableSHA256": hostHash, "hostBuild": build,
            "moduleID": artifact.id, "version": artifact.version, "requestedURL": artifact.url.absoluteString,
            "archiveSHA256": artifact.sha256, "archiveByteCount": artifact.byteCount,
            "fetchOverrideUsed": false, "signatureOverrideUsed": false, "extractionOverrideUsed": false,
            "bundledDirectoryProvided": false, "moduleRootExistedBefore": false, "installInvocationCount": 1,
            "isInstalled": installed, "permitsStart": permitted, "moduleRoot": moduleRoot.path,
            "receiptPath": receipt.path, "receipt": try JSONSerialization.jsonObject(with: Data(contentsOf: receipt))
        ]
        let output = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try FileHandle.standardOutput.write(contentsOf: output + Data("\n".utf8))
    }
}
