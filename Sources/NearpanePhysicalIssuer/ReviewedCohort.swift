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
    @MainActor init(arguments: [String], installedApp: URL = IssuerReview.defaultApp) throws {
        let installed = installedApp
        let authority = try IssuerReview.installedAuthority(at:installed)
        guard arguments.count == 7, [arguments[3],arguments[6]].allSatisfy({ hash in
            hash.utf8.count == 64 && hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        }) else { throw Refusal("Supply independently reviewed kit and observer SHA-256 digests") }
        let observer = URL(fileURLWithPath:arguments[5])
        guard OrdinaryProcessImage.canonicalPath(observer) == observer.path,
              try SHA256.hash(data:Data(contentsOf:observer)).map({String(format:"%02x",$0)}).joined() == arguments[6]
        else { throw Refusal("Different physical observer executable") }

        let reviewer = #"""
        import base64, contextlib, json, os, sys
        from pathlib import Path
        root = Path(sys.argv[1])
        sys.path.insert(0, str(root/"scripts/acceptance/independent-stage"))
        response = os.fdopen(os.dup(1), "w")
        os.dup2(2,1)
        with contextlib.redirect_stdout(sys.stderr):
            from signed_cohort import independent_review
            raw, pin = independent_review(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), sys.argv[5], Path(sys.argv[6]), Path(sys.argv[7]), app=Path(sys.argv[9]))
        print(json.dumps({"bytes":base64.b64encode(raw).decode("ascii"),"pin":pin}),file=response,flush=True)
        """#
        let result = try IssuerReview.command("/opt/homebrew/bin/python3.12",["-I","-B","-c",reviewer,IssuerReview.root.path] + arguments + [installed.path],cwd:IssuerReview.root)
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
