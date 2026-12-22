import Foundation
import NearpaneCore

enum IssuerReview {
    static let defaultApp = URL(fileURLWithPath:"/Applications/Nearpane.app",isDirectory:true)
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory:true)

    static func command(_ executable: String, _ arguments: [String], cwd: URL, maximumBytes: Int = 131_072) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:executable)
        process.currentDirectoryURL = cwd
        process.environment = ["PATH":"/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                               "HOME":FileManager.default.homeDirectoryForCurrentUser.path,
                               "NEARPANE_PUBLIC_PRESET":"spaces-r4", "GIT_OPTIONAL_LOCKS":"0"]
        process.arguments = arguments
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, output.count <= maximumBytes else { throw Refusal("Independent review failed") }
        return output
    }

    static func candidateApp(_ path: String) throws -> URL {
        let app = URL(fileURLWithPath:path,isDirectory:true)
        let executable = app.appendingPathComponent("Contents/MacOS/NearpaneHost")
        guard path.hasPrefix("/"), app.path == path, app.pathExtension.lowercased() == "app",
              OrdinaryProcessImage.canonicalPath(app) == path,
              let declared = Bundle(url:app)?.executableURL,
              OrdinaryProcessImage.canonicalPath(declared) == executable.path,
              OrdinaryProcessImage.canonicalPath(executable) == executable.path
        else { throw Refusal("Candidate must be its actual app bundle and Host executable") }
        return app
    }

    @MainActor static func installedAuthority(at installed: URL) throws -> StageR4ReleaseAuthority {
        guard try candidateApp(installed.path) == installed,
              let metadata = Bundle(url:installed)?.infoDictionary, let authority = StageR4ReleaseAuthority(metadata:metadata)
        else { throw Refusal("Canonical installed Host lacks the reviewed R4 candidate authority") }
        let requirement = #"=anchor apple generic and identifier "com.holdsnow.nearpane.alpha" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
        _ = try Self.command("/usr/bin/codesign",["--verify","--strict","--deep",installed.path],cwd:Self.root)
        _ = try Self.command("/usr/bin/codesign",["--verify","--strict","-R",requirement,installed.path],cwd:Self.root)
        let revision = try Self.command("/usr/bin/git",["rev-parse","HEAD"],cwd:Self.root)
        guard String(decoding:revision,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) == authority.revision,
              try Self.command("/usr/bin/git",["status","--porcelain","--untracked-files=normal"],cwd:Self.root).isEmpty
        else { throw Refusal("The issuer must execute the exact clean signed product source") }
        return authority
    }
}
