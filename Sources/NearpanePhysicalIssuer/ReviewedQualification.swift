import CryptoKit
import Darwin
import Foundation
import NearpaneCore

/// Device qualification is constructed from measured originals. This initializer never accepts an input payload.
struct ReviewedQualification {
    let bytes: Data, pin: PublicPin, output: URL
    let authority: StageR4ReleaseAuthority
    private let hashes: [String:String]

    private struct Original: Decodable { let check, raw, sha256, events: String }
    private struct Review: Decodable {
        let payload: StageR4ReleaseAuthority.Payload, pin: PublicPin, originals: [Original], journal: [String:String], sealedFiles: [String:String]
    }

    @MainActor init(candidate: URL, acceptance: URL, performance: URL, supplemental: URL) throws {
        let authority = try IssuerReview.installedAuthority()
        guard let canonical = OrdinaryProcessImage.canonicalPath(candidate) else { throw Refusal("Sealed candidate directory is unavailable") }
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
        let review = try JSONDecoder().decode(Review.self,from:IssuerReview.command("/opt/homebrew/bin/python3",
            ["-I","-B","-c",reviewer,IssuerReview.root.path,candidate.path,acceptance.path,performance.path,supplemental.path],cwd:IssuerReview.root))
        let p = review.payload
        guard review.pin == PublicPin(evidenceID:authority.evidence,publicKeyDER:authority.publicKeyDER),
              authority.validates(p), p.record.backend == .spaces, Set(p.record.checks.keys) == StageEngineCheck.required(for:.spaces),
              p.record.checks.values.allSatisfy({ $0 == .pass }), p.record.spacesBaseline == nil,
              review.originals.count == 3, Set(review.originals.map(\.check)) == ["loginRecovery","skyLightLoss","allMissionControlEntrances"],
              review.journal.count == 4, review.sealedFiles.count == 7 else { throw Refusal("Independent observations do not qualify this exact installed candidate") }
        var hashes = review.journal
        for (path,hash) in review.sealedFiles {
            guard hashes.updateValue(hash,forKey:path) == nil else { throw Refusal("Overlapping package and observation inputs") }
        }
        for entry in review.originals {
            guard hashes.updateValue(entry.sha256,forKey:entry.raw) == nil else { throw Refusal("Reused system evidence") }
        }
        self.bytes = try encode(p); self.pin = review.pin; self.output = output; self.authority = authority; self.hashes = hashes
        try recheck()
        let digest = SHA256.hash(data:bytes).map{ String(format:"%02x",$0) }.joined()
        // The three external system originals contain native evidence whose full meaning requires operator review.
        guard let terminal = fopen("/dev/tty","r+"), isatty(fileno(terminal)) == 1 else { throw Refusal("Independent system evidence needs a reviewing operator") }
        defer { fclose(terminal) }
        for (path,hash) in review.journal.sorted(by:{ $0.key < $1.key }) {
            fputs("\nReviewed measurement file: \(path)\n  SHA-256: \(hash)\n",terminal)
        }
        for original in review.originals {
            fputs("\n\(original.check)\n  Native original: \(original.raw)\n  SHA-256: \(original.sha256)\n  Original observations: \(original.events)\n",terminal)
        }
        let expected = "QUALIFY " + digest
        fputs("\nVerify the three original system observations listed above. To issue only this device sidecar, type:\n\(expected)\n",terminal)
        fflush(terminal)
        var input = [CChar](repeating:0,count:96)
        guard fgets(&input,Int32(input.count),terminal) != nil,
              String(decoding:input.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)),as:UTF8.self).trimmingCharacters(in:.newlines) == expected
        else { throw Refusal("Device review was not completed") }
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
    }
}
