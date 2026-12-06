import Darwin
import Foundation
import NearpaneCore

func encode<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value) + Data([10])
}

func writeNew(_ bytes: Data, to url: URL) throws {
    let directory = url.deletingLastPathComponent()
    let tmp = directory.appendingPathComponent(".r4-issuer-" + UUID().uuidString)
    let fd = open(tmp.path,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
    guard fd >= 0 else { throw Refusal("Cannot create private output") }
    defer { unlink(tmp.path) }
    let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    try file.write(contentsOf:bytes)
    try file.synchronize()
    try file.close()
    guard link(tmp.path,url.path) == 0, unlink(tmp.path) == 0 else { throw Refusal("Output already exists or changed") }
    try ProfileLease.syncDirectory(directory)
}

@MainActor func initialize(_ path: String) throws {
    let url = URL(fileURLWithPath:path).standardizedFileURL
    let directory = url.deletingLastPathComponent()
    guard StageR4CohortAdmission.privateDirectory(directory) != nil else { throw Refusal("Pin output requires a canonical owner-only directory (0700)") }
    // Lock one owner-only directory per candidate, across invocations using different output files.
    let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/NearpanePhysicalIssuer")
    try FileManager.default.createDirectory(at:support,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    guard StageR4CohortAdmission.privateDirectory(support) != nil else { throw Refusal("Issuer directory changed") }
    let lock = open(support.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard lock >= 0 else { throw Refusal("Issuer directory unavailable") }
    defer { close(lock) }
    guard flock(lock,LOCK_EX) == 0 else { throw Refusal("Issuer lock unavailable") }
    let persistent = support.appendingPathComponent("pin-" + PublicReleasePreset.r4Version + "-" + String(PublicReleasePreset.r4Build) + ".json")
    let old = StageR4CohortAdmission.privateBytes(persistent)
    let output = StageR4CohortAdmission.privateBytes(url)
    var fs = stat()
    for (p, data) in [(persistent,old),(url,output)] where data == nil {
        guard lstat(p.path,&fs) == -1 && errno == ENOENT else { throw Refusal("Existing pin path is invalid") }
    }
    let key = try IssuerKey.open(create:old == nil && output == nil)
    let bytes = try encode(key.pin)
    for existing in [old,output].compactMap({ $0 }) {
        guard try JSONDecoder().decode(PublicPin.self,from:existing) == key.pin else { throw Refusal("Existing pin differs from the Keychain identity") }
    }
    if old == nil { try writeNew(bytes,to:persistent) }
    if output == nil && url.path != persistent.path { try writeNew(bytes,to:url) }
    print("Public R4 pin \(key.pin.evidenceID.uuidString) · \(url.path)")
}

@MainActor func run(_ arguments: [String]) throws {
    var args = arguments
    var app = IssuerReview.defaultApp
    if args.count >= 2, args[args.count - 2] == "--app" {
        guard args.first == "approve" || args.first == "issue" else { throw Refusal("--app is only for candidate review") }
        app = try IssuerReview.candidateApp(args[args.count - 1])
        args.removeLast(2)
    }
    if args == ["help"] || args == ["--help"] {
        print("init PIN_JSON\napprove PHASE_DIR CANDIDATE KIT KIT_MANIFEST_SHA256 OPERATOR_DIR OBSERVER OBSERVER_SHA256 [--app APP]\nissue CANDIDATE ACCEPTANCE_JSON [--app APP]")
    } else if args.count == 2 && args[0] == "init" {
        try initialize(args[1])
    } else if args.count == 8 && args[0] == "approve" {
        let challenge = try ReviewedCohort(arguments:Array(args.dropFirst()),installedApp:app)
        let key = try IssuerKey.open(create:false)
        let proof = try key.sign(challenge)
        try challenge.recheck()
        try writeNew(proof,to:challenge.directory.appendingPathComponent("r4-cohort-signature.pending"))
        print("Approved \(challenge.request.phase.rawValue) · \(challenge.request.challenge.uuidString)")
    } else if args.count == 3 && args[0] == "issue" {
        let paths = args.dropFirst().map { URL(fileURLWithPath:$0).standardizedFileURL }
        let review = try ReviewedQualification(candidate:paths[0],acceptance:paths[1],installedApp:app)
        let envelope = try IssuerKey.open(create:false).envelope(review)
        try review.recheck()
        try writeNew(envelope,to:review.output)
        print("Signed product qualification · \(review.output.path)")
    } else {
        throw Refusal("Expected init, a live cohort approval, or a complete measured device qualification")
    }
}
do { try run(Array(CommandLine.arguments.dropFirst())) }
catch { FileHandle.standardError.write(Data(("R4 issuer: " + error.localizedDescription + "\n").utf8)); exit(1) }
