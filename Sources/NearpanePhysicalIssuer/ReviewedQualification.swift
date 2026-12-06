import CryptoKit
import Darwin
import Foundation
import NearpaneCore

/// Product qualification is constructed from verified native originals. It never accepts an input payload.
struct ReviewedQualification {
    let bytes: Data, pin: PublicPin, output: URL
    let authority: StageR4ReleaseAuthority
    private let hashes: [String:String]
    private let bundleTrees: [String:String]

    private struct Original: Decodable { let check, raw, sha256: String }
    private struct Review: Decodable {
        let payload: StageR4ReleaseAuthority.Payload, pin: PublicPin, originals: [Original]
        let journal, evidenceFiles, sealedFiles, bundleTrees: [String:String]
    }

    @MainActor init(candidate: URL, acceptance: URL, installedApp: URL = IssuerReview.defaultApp) throws {
        let authority = try IssuerReview.installedAuthority(at:installedApp)
        guard let canonical = OrdinaryProcessImage.canonicalPath(candidate),
              let acceptancePath = OrdinaryProcessImage.canonicalPath(acceptance)
        else { throw Refusal("Sealed candidate directory or acceptance is unavailable") }
        let candidate = URL(fileURLWithPath: canonical, isDirectory: true)
        let output = candidate.appendingPathComponent(StageR4ReleaseAuthority.assetName)
        var file = stat()
        guard lstat(output.path,&file) == -1 && errno == ENOENT else { throw Refusal("Qualification output already exists") }
        let reviewer = #"""
        import contextlib, json, os, sys
        from pathlib import Path
        sys.path.insert(0,str(Path(sys.argv[1])/"scripts"))
        response = os.fdopen(os.dup(1), "w")
        os.dup2(2,1)
        with contextlib.redirect_stdout(sys.stderr):
            from r4_qualification_review import final_review
            report = final_review(*(Path(arg).resolve(strict=True) for arg in sys.argv[2:]))
        print(json.dumps(report,allow_nan=False),file=response,flush=True)
        """#
        let review = try JSONDecoder().decode(Review.self,from:IssuerReview.command("/opt/homebrew/bin/python3.12",
            ["-I","-B","-c",reviewer,IssuerReview.root.path,candidate.path,acceptance.path,installedApp.path],cwd:IssuerReview.root,maximumBytes:1_048_576))
        let p = review.payload
        guard review.pin == PublicPin(evidenceID:authority.evidence,publicKeyDER:authority.publicKeyDER),
              authority.validates(p), p.record.backend == .spaces, Set(p.record.checks.keys) == StageEngineCheck.required(for:.spaces),
              p.record.checks.values.allSatisfy({ $0 == .pass }), p.record.spacesBaseline == nil, p.record.comparison == nil,
              !review.originals.isEmpty, Set(review.originals.map(\.check)).count == review.originals.count,
              Set(review.originals.map(\.raw)).count == review.originals.count,
              review.originals.allSatisfy({ review.evidenceFiles[$0.raw] == $0.sha256 }),
              Set(review.journal.keys) == Set([acceptancePath,candidate.appendingPathComponent("package-verification.json").path]),
              !review.sealedFiles.isEmpty,
              Set(review.bundleTrees.keys) == Set([candidate.appendingPathComponent("Nearpane.app").path,installedApp.path])
        else { throw Refusal("Native product observations do not qualify this exact installed candidate") }
        var hashes = review.journal
        for files in [review.sealedFiles,review.evidenceFiles] {
            for (path,hash) in files {
                if let original = hashes.updateValue(hash,forKey:path), original != hash {
                    throw Refusal("Conflicting package and observation identities")
                }
            }
        }
        self.bytes = try encode(p); self.pin = review.pin; self.output = output; self.authority = authority; self.hashes = hashes
        self.bundleTrees = review.bundleTrees
        try recheck()
        let digest = SHA256.hash(data:bytes).map{ String(format:"%02x",$0) }.joined()
        guard let terminal = fopen("/dev/tty","r+"), isatty(fileno(terminal)) == 1 else { throw Refusal("Native product evidence needs a reviewing operator") }
        defer { fclose(terminal) }
        for (path,hash) in review.journal.sorted(by:{ $0.key < $1.key }) {
            fputs("\nReviewed measurement file: \(path)\n  SHA-256: \(hash)\n",terminal)
        }
        for original in review.originals {
            fputs("\n\(original.check)\n  Native observations: \(original.raw)\n  SHA-256: \(original.sha256)\n",terminal)
        }
        let expected = "QUALIFY " + digest
        fputs("\n\(review.evidenceFiles.count) indexed originals are bound to these native product observations.\nReview the observations above. To issue this product sidecar, type:\n\(expected)\n",terminal)
        fflush(terminal)
        var input = [CChar](repeating:0,count:96)
        guard fgets(&input,Int32(input.count),terminal) != nil,
              String(decoding:input.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)),as:UTF8.self).trimmingCharacters(in:.newlines) == expected
        else { throw Refusal("Product review was not completed") }
        try recheck()
    }

    func recheck() throws {
        for (path,expected) in hashes {
            let url = URL(fileURLWithPath:path)
            guard OrdinaryProcessImage.canonicalPath(url) == path else { throw Refusal("Review input moved") }
            let file = try FileHandle(forReadingFrom:url)
            defer { try? file.close() }
            var sha = SHA256()
            while let part = try file.read(upToCount:1024 * 1024), !part.isEmpty { sha.update(data:part) }
            guard sha.finalize().map({ String(format:"%02x",$0) }).joined() == expected else { throw Refusal("Review input changed") }
        }
        // Reuse the release packager's complete tree digest, including resources,
        // helper seals and symlinks, across operator review and final signing.
        let checker = #"""
        import importlib, json, sys
        from pathlib import Path
        sys.path.insert(0,str(Path(sys.argv[1])/"scripts"))
        release = importlib.import_module("public-release")
        for name, expected in json.loads(sys.argv[2]).items():
            path = Path(name)
            if path.resolve(strict=True) != path or release.inventory_digest(path) != expected:
                raise ValueError("Signed product tree changed during review")
        """#
        _ = try IssuerReview.command("/opt/homebrew/bin/python3.12",
            ["-I","-B","-c",checker,IssuerReview.root.path,String(decoding:try encode(bundleTrees),as:UTF8.self)],cwd:IssuerReview.root)
    }
}
