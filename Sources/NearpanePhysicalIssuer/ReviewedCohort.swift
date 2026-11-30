import CryptoKit
import Darwin
import Foundation
import NearpaneCore
import Security

struct ReviewedCohort {
    let bytes: Data
    let request: StageR4CohortAdmission.Request
    let directory: URL
    let pin: PublicPin
    private let images: [OrdinaryProcessImage]

    private struct Review: Decodable { let bytes: Data, pin: PublicPin }
    private static let app = URL(fileURLWithPath:"/Applications/Nearpane.app",isDirectory:true)
    private static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory:true)

    private static func command(_ executable: String, _ arguments: [String], cwd: URL) throws -> Data {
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
        guard process.terminationStatus == 0, output.count <= 131_072 else { throw Refusal("Independent review failed") }
        return output
    }

    @MainActor init(arguments: [String]) throws {
        let installed = Self.app
        guard let metadata = Bundle(url:installed)?.infoDictionary, let authority = StageR4ReleaseAuthority(metadata:metadata)
        else { throw Refusal("Canonical installed Host lacks the reviewed R4 candidate authority") }
        let requirement = #"=anchor apple generic and identifier "com.holdsnow.nearpane.alpha" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
        _ = try Self.command("/usr/bin/codesign",["--verify","--strict","--deep",installed.path],cwd:Self.root)
        _ = try Self.command("/usr/bin/codesign",["--verify","--strict","-R",requirement,installed.path],cwd:Self.root)
        let revision = try Self.command("/usr/bin/git",["rev-parse","HEAD"],cwd:Self.root)
        guard String(decoding:revision,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) == authority.revision,
              try Self.command("/usr/bin/git",["status","--porcelain","--untracked-files=normal"],cwd:Self.root).isEmpty
        else { throw Refusal("The issuer must execute the exact clean signed product source") }
        guard arguments.count == 7, [arguments[3],arguments[6]].allSatisfy({ hash in
            hash.utf8.count == 64 && hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        }) else { throw Refusal("Supply independently reviewed kit and observer SHA-256 digests") }
        let observer = URL(fileURLWithPath:arguments[5])
        guard OrdinaryProcessImage.canonicalPath(observer) == observer.path,
              try SHA256.hash(data:Data(contentsOf:observer)).map({String(format:"%02x",$0)}).joined() == arguments[6]
        else { throw Refusal("Different physical observer executable") }

        let reviewer = #"""
        import base64, contextlib, json, sys
        from pathlib import Path
        root = Path(sys.argv[1])
        sys.path.insert(0, str(root/"scripts/acceptance/independent-stage"))
        with contextlib.redirect_stdout(sys.stderr):
            from signed_cohort import independent_review
            raw, pin = independent_review(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), sys.argv[5], Path(sys.argv[6]), Path(sys.argv[7]))
        print(json.dumps({"bytes":base64.b64encode(raw).decode("ascii"),"pin":pin}))
        """#
        let result = try Self.command("/opt/homebrew/bin/python3",["-I","-B","-c",reviewer,Self.root.path] + arguments,cwd:Self.root)
        let review = try JSONDecoder().decode(Review.self,from:result)
        let r = try JSONDecoder().decode(StageR4CohortAdmission.Request.self,from:review.bytes)
        let dir = URL(fileURLWithPath:arguments[0],isDirectory:true)
        guard r.purpose == StageR4CohortAdmission.purpose, r.schema == 1, r.phaseDirectory.path == dir.path,
              review.bytes.count <= 16_384, review.pin == PublicPin(evidenceID:authority.evidence,publicKeyDER:authority.publicKeyDER),
              r.evidenceID == authority.evidence, r.sourceRevision == authority.revision, r.workerSHA256 == authority.workerSHA256,
              r.bootID == StageR4CohortAdmission.currentBootID(), r.fixtures.count == 2, Set(r.fixtures.map(\.role)) == ["A","B"]
        else { throw Refusal("Independent reviewer and original signed Host disagree") }
        var images = [OrdinaryProcessImage]()
        let participants = [(r.hostPID,r.hostBirth,installed.appendingPathComponent("Contents/MacOS/NearpaneHost").path,r.hostCDHash)]
            + r.fixtures.map { ($0.pid,$0.birth,$0.executable,$0.cdhash) }
        for (pid,birth,path,cdhash) in participants {
            let image = try OrdinaryProcessImage.read(pid)
            guard image.launch == birth, OrdinaryProcessImage.canonicalPath(image.executable) == path,
                  try OrdinaryProcessImage.signingDigest(pid).map({String(format:"%02x",$0)}).joined() == cdhash,
                  try OrdinaryProcessImage.read(pid) == image else { throw Refusal("Original process changed during authorization") }
            images.append(image)
        }
        self.request = r; bytes = review.bytes; directory = dir; pin = review.pin; self.images = images
        try recheck()
    }

    @MainActor func recheck() throws {
        let profile = URL(fileURLWithPath:request.profile)
        guard StageR4CohortAdmission.privateDirectory(directory) != nil, let st = StageR4CohortAdmission.privateDirectory(profile),
              st.st_dev == request.profileDevice, st.st_ino == request.profileInode,
              StageR4CohortAdmission.privateBytes(directory.appendingPathComponent("r4-cohort-request.json")) == bytes,
              let config = StageR4CohortAdmission.privateBytes(directory.appendingPathComponent("config.json")),
              SHA256.hash(data:config).map({String(format:"%02x",$0)}).joined() == request.configurationSHA256
        else { throw Refusal("Original challenge or profile changed") }
        for leaf in ["r4-cohort-signature.pending","r4-cohort-signature.der","r4-cohort-consumed.json"] {
            var info = stat()
            guard lstat(directory.appendingPathComponent(leaf).path,&info) == -1 && errno == ENOENT else {
                throw Refusal("Challenge was already answered")
            }
        }
        guard try images.allSatisfy({ try OrdinaryProcessImage.read($0.pid) == $0 }) else {
            throw Refusal("Original Host or fixture generation changed")
        }
    }
}
