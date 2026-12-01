#!/usr/bin/env python3
"""Bind explicit evidence into a NEW private acceptance draft; NEVER grant PASS."""
import argparse, ast, copy, hashlib, json, plistlib, re, subprocess
from pathlib import Path

def need(ok, message):
    if not ok:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def read_file(path):
    need(path.is_file() and not path.is_symlink(), "Expected regular file: " + str(path))
    return path.read_bytes()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("repo", "candidate", "inputs", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    repo, candidate, input_path = args.repo.resolve(), args.candidate.resolve(), args.inputs.absolute()
    output = args.output.absolute()
    need(not output.exists() and not output.is_symlink(), "Output must be a new directory")
    plan_bytes = read_file(Path(__file__).with_name("gate-draft.json"))
    input_bytes = read_file(input_path)
    plan, supplied = json.loads(plan_bytes), json.loads(input_bytes)
    revision = plan["sourceRevision"]
    need(supplied["format"] == 1 and supplied["sourceRevision"] == revision, "Input revision mismatch")
    need(all(c["status"] == "NOT_RUN" for c in plan["checks"].values()), "Seed must be unqualified")
    source = subprocess.check_output(["git", "-C", str(repo), "show", revision + ":scripts/public-release.py"])
    need(digest(source) == plan["sourceBindings"]["releaseGateSHA256"], "Frozen gate source changed")
    names = next(ast.literal_eval(n.value) for n in ast.parse(source).body
                 if isinstance(n, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "REQUIRED_CHECKS" for t in n.targets))
    need(set(names) == set(plan["checks"]), "Original 18 checks required")
    package_path = candidate / "package-verification.json"
    package_bytes = read_file(package_path)
    package = json.loads(package_bytes)
    binding = plan["candidateBinding"]
    need(digest(package_bytes) == binding["packageVerificationSHA256"], "Frozen package receipt differs")
    need(package["sourceRevision"] == revision and package["sourceState"] == "clean"
         and package["version"] == "0.0.1" and package["build"] == 105, "Candidate identity mismatch")
    need(package["signing"] == "DEVELOPER_ID" and package["notarization"] == "ACCEPTED_APP_MODULE_AND_DMG"
         and package["gatekeeper"] == "PASS", "Final signed/notarized candidate required")
    host_sha = package["app"]["executableSHA256"]
    need(re.fullmatch(r"[0-9a-f]{64}", host_sha) is not None, "Invalid Host SHA")
    need(host_sha == binding["executableSHA256"] == plan["executableSHA256"]
         and package["app"]["bundleTreeSHA256"] == binding["bundleTreeSHA256"], "Frozen candidate seal differs")
    app = candidate / "Nearpane.app"
    need(digest(read_file(app / "Contents/MacOS/NearpaneHost")) == host_sha, "Actual Host differs")
    info = plistlib.loads(read_file(app / "Contents/Info.plist"))
    need(info["CFBundleShortVersionString"] == "0.0.1" and str(info["CFBundleVersion"]) == "105"
         and info["NearpaneSourceRevision"] == revision and info["NearpaneSourceState"] == "clean", "Actual Info differs")
    mapping = supplied["inputPaths"]
    need(set(mapping) == set(plan["inputGroups"]), "Input groups missing or unknown")
    staged, by_group, inherited = {}, {}, {}
    def stage(path, relative, expected=None):
        data = read_file(path)
        value = digest(data)
        need(expected is None or value == expected, "Evidence changed: " + str(path))
        need(relative not in staged, "Duplicate destination")
        staged[relative] = data
        return {"path": relative, "sha256": value}
    for name, item in plan["historicalEvidence"].items():
        path = repo / item["repoPath"]
        inherited[name] = stage(path, "evidence/inherited/" + name + "/" + path.name, item["sha256"])
    for name, paths in mapping.items():
        need(isinstance(paths, list) and all(isinstance(p, str) and p for p in paths), "Expected file list: " + name)
        by_group[name] = []
        for index, raw in enumerate(paths):
            path = Path(raw)
            if not path.is_absolute():
                path = input_path.parent / path
            by_group[name].append(stage(path, f"evidence/current/{name}/{index:02d}-{path.name}"))
    by_group["signed_candidate"].insert(0, stage(package_path, "evidence/current/signed_candidate/package-verification.json"))
    checks = copy.deepcopy(plan["checks"])
    for check in checks.values():
        check["evidence"] = [inherited[name] for name in check["inheritedEvidenceRefs"]]
        check["evidence"] += [item for name in check["requiredInputGroups"] for item in by_group[name]]
        if "watcher_101" in check["inheritedEvidenceRefs"]:
            check["evidence"] += by_group["external_collection"]
        check["pendingInputGroups"] = [name for name in check["requiredInputGroups"] if not by_group[name]]
        check["qualificationState"] = "PENDING_ROOT_REVIEW"
    receipt = {"format": 1, "kind": "UNQUALIFIED_105_DRAFT", "decision": "HOLD",
               "sourceRevision": revision, "executableSHA256": host_sha, "checks": checks,
               "historicalEvidence": plan["historicalEvidence"],
               "scopeReview": "NOT_RUN: files are copied and hashed, not interpreted or promoted to PASS"}
    index = {"format": 1, "sourceRevision": revision, "executableSHA256": host_sha,
             "planSHA256": digest(plan_bytes), "inputMapSHA256": digest(input_bytes),
             "packageSHA256": digest(package_bytes), "groups": by_group,
             "state": "ALL_18_GATES_NOT_RUN_PENDING_ROOT_QUALIFICATION"}
    output.mkdir(parents=True, exist_ok=False)
    for relative, data in staged.items():
        path = output / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    for name, data in (("acceptance.json", receipt), ("qualification-input-index.json", index)):
        (output / name).write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"output": str(output), "checks": len(checks), "PASS": 0,
                      "pendingInputs": sorted({n for c in checks.values() for n in c["pendingInputGroups"]})}))
if __name__ == "__main__":
    main()
