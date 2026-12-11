#!/usr/bin/env python3
"""Replay existing selection or native split scenarios on a complete, pinned hosted Release."""
import argparse
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import posixpath
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile

from compare import bundle_identity, command
from evaluate import SYSTEM_CHECKS
from profile_return import digest
from run import ROOT, atomic, execute, runtime_checks, select_toolchain

REPO = "haohongfei2001-png/nearpane"
BRANCH = "pro/independent-stage-engine-20261126"
WORKFLOW = ".github/workflows/independent-stage.yml"
BASE = "Nearpane-independent-candidate"
APP = "NearpaneIndependentStage.app"
LANE = "product-lifecycle"
ENGINE_INPUTS = ("Engine/nearpane-window-engine", "scripts/build-window-engine.sh",
                 "scripts/r4_release_versions.py", "Sources/NearpaneCore/PublicReleasePreset.swift",
                 "scripts/acceptance/independent-stage/package.py", "Resources/NearpaneHost.entitlements")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/actions/{path}"]))


def donor_spec(spec):
    match = re.fullmatch(r"([1-9][0-9]{0,17})@([0-9a-f]{40})", spec)
    require(match, "donor requires workflow run ID@exact lowercase git SHA")
    return int(match[1]), match[2]


def provenance(run_id, revision, run, jobs, artifacts, *, split=False, lifecycle_replay=False):
    repo = run["repository"]
    lane = "full" if any(job.get("name") == "Independent Stage (full)" for job in jobs) else ("native-split-host" if split else LANE)
    branches = {BRANCH}
    if split and lane != "full":
        branches.add("codex/pr16-native-split-" + revision[:8])
    require(run["id"] == run_id and run["head_sha"] == revision
            and run["status"] in (("in_progress", "completed") if lane == "full" else ("completed",))
            and run["event"] in (("push", "workflow_dispatch") if lane == "full" else ("workflow_dispatch",))
            and run["path"] == WORKFLOW and run["head_branch"] in branches
            and repo["full_name"] == run["head_repository"]["full_name"] == REPO
            and repo["id"] == run["head_repository"]["id"] and run["run_attempt"] == 1,
            "donor repository, run, branch, workflow, attempt or revision mismatch")
    selected = [job for job in jobs if job["name"] == f"Independent Stage ({lane})"]
    require(len(selected) == 1 and selected[0]["run_id"] == run_id
            and selected[0]["head_sha"] == revision and selected[0]["run_attempt"] == 1
            and (lane != "full" or selected[0].get("status") == "completed"),
            "donor job identity mismatch")
    steps = selected[0]["steps"]
    required_steps = ("Build complete candidate with embedded tools", "Preserve every terminal result and candidate")
    source_checks = "NOT_RUN"
    # This engineering replay keeps a real source failure in its receipt; it
    # cannot turn an unexecuted check into evidence or grant release qualification.
    require(not lifecycle_replay or (lane == "full" and not split),
            "lifecycle replay requires an executed full source result")
    if lane == "full":
        source = [step["conclusion"] for step in steps
                  if step["name"] == "Rust, FFI, group lifecycle and R4 integration source tests"]
        require(source == ["success"] or (lifecycle_replay and source == ["failure"]),
                "missing completed donor source result" if lifecycle_replay else "missing successful donor source tests")
        source_checks = "PASS" if source == ["success"] else "FAIL"
    for name in required_steps:
        require([step["conclusion"] for step in steps if step["name"] == name] == ["success"],
                f"missing successful donor step: {name}")
    name = f"nearpane-independent-stage-{revision}-{lane}"
    matching = [item for item in artifacts if item["name"] == name]
    require(len(matching) == 1, "missing or ambiguous candidate artifact")
    item = matching[0]
    origin = item["workflow_run"]
    require(origin["id"] == run_id and origin["head_sha"] == revision and origin["head_branch"] == run["head_branch"]
            and origin["repository_id"] == origin["head_repository_id"] == repo["id"]
            and item["expired"] is False and re.fullmatch(r"sha256:[0-9a-f]{64}", item["digest"])
            and type(item["id"]) is int and item["id"] > 0 and item["size_in_bytes"] > 0,
            "artifact origin, expiry or digest mismatch")
    return {"runID": run_id, "runAttempt": 1, "productRevision": revision, "workflow": WORKFLOW,
            "lane": lane, "sourceBranch": run["head_branch"], "jobID": selected[0]["id"], "jobConclusion": selected[0]["conclusion"],
            "sourceChecks": source_checks, "qualificationGranted": False,
            "artifactID": item["id"], "artifactName": name, "artifactSHA256": item["digest"][7:],
            "artifactSize": item["size_in_bytes"]}


def engine_inputs(revision, harness):
    inputs = {}
    for path in ENGINE_INPUTS:
        donor_tree = command("git", "rev-parse", f"{revision}:{path}")
        require(donor_tree == command("git", "rev-parse", f"{harness}:{path}"),
                "candidate/harness engine or acceptance packaging input changed: " + path)
        inputs[path] = donor_tree
    return inputs


def verify_archive_names(zipped):
    links = set()
    names = set()
    for entry in zipped.infolist():
        raw = entry.filename.rstrip("/")
        path = PurePosixPath(raw)
        require(path.parts and path.parts[0] == APP and str(path) == raw and ".." not in path.parts
                and raw not in names, "invalid or duplicate candidate ZIP path")
        names.add(raw)
        if stat.S_ISLNK(entry.external_attr >> 16):
            target = zipped.read(entry).decode()
            destination = posixpath.normpath(posixpath.join(str(path.parent), target))
            require(not target.startswith("/") and ".." not in PurePosixPath(target).parts
                    and destination.startswith(APP + "/"), "candidate link outside bundle")
            links.add(path)
    require(not any(link in PurePosixPath(name).parents for name in names for link in links),
            "candidate ZIP contains an entry under a symlink")


def extract_candidate(outer, private, receipt, *, lifecycle_replay=False):
    require(outer.stat().st_size == receipt["artifactSize"] and digest(outer) == receipt["artifactSHA256"],
            "downloaded Actions artifact digest mismatch")
    with zipfile.ZipFile(outer) as artifacts:
        for suffix in (".json", ".sha256", ".zip"):
            name = BASE + suffix
            require(artifacts.namelist().count(name) == 1, "missing or duplicate original release file: " + name)
        manifest = json.loads(artifacts.read(BASE + ".json"))
        source_checks = "PASS" if receipt["lane"] == "full" else "NOT_RUN"
        if lifecycle_replay:
            require(receipt["lane"] == "full" and receipt.get("sourceChecks") in ("PASS", "FAIL"),
                    "lifecycle replay requires an executed full source result")
            source_checks = receipt["sourceChecks"]
        else:
            require(receipt.get("sourceChecks", source_checks) == source_checks, "donor source result mismatch")
        require(manifest == {"schema": 1, "revision": receipt["productRevision"],
                             "sourceChecks": source_checks,
                             "fullBuild": "PASS", "bundleSignature": "PASS", "qualificationGranted": False},
                "candidate build manifest mismatch")
        checksum = artifacts.read(BASE + ".sha256").decode().splitlines()
        require(len(checksum) == 1, "candidate checksum file mismatch")
        match = re.fullmatch(r"([a-f0-9]{64})  (?:/[^\r\n]*/)?Nearpane-independent-candidate\.zip", checksum[0])
        require(match, "candidate checksum filename mismatch")
        inner = private / (BASE + ".zip")
        with artifacts.open(BASE + ".zip") as source, inner.open("xb") as dest:
            shutil.copyfileobj(source, dest)
    require(digest(inner) == match[1], "candidate ZIP digest mismatch")
    with zipfile.ZipFile(inner) as zipped:
        verify_archive_names(zipped)
    subprocess.run(["ditto", "-x", "-k", inner, private], check=True)
    app = (private / APP).resolve(strict=True)
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    require(info.get("NearpaneIndependentStageWorkspace") == 1 and not info.get("NearpaneIndependentStageAcceptance")
            and info.get("CFBundleIdentifier") == "com.holdsnow.nearpane.independent-stage-candidate"
            and info.get("NearpaneSourceRevision") == receipt["productRevision"] and info.get("NearpaneStageEngineABI") == 1,
            "candidate is not the complete original ABI-1 workspace")
    identity = bundle_identity(app, receipt["productRevision"])
    subprocess.run([app / "Contents/Helpers/NearpaneSpacesEngine", "--protocol-selftest"], check=True)
    return app, {"candidateArchiveSHA256": match[1], "originalBuildManifest": manifest,
                 "originalBundle": identity, "engineABI": 1}


def frame_coverage(runtime):
    timing = (runtime.get("productReceipt") or {}).get("mixedTiming") or {}
    distributions = timing.get("distributionBySelection", {})
    return {kind: metrics["feedbackPresented"] for kind, metrics in distributions.items()
            if "feedbackPresented" in metrics}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("donor")
    lane = parser.add_mutually_exclusive_group()
    lane.add_argument("--split-lane", choices=("native-split-host", "native-split-cancel"))
    lane.add_argument("--rapid-selection", action="store_true")
    parser.add_argument("--trace-policy", choices=("production", "diagnostic"), default="production",
                        help="Mixed-selection tracing; split and rapid lanes retain diagnostic tracing")
    args = parser.parse_args()
    os.umask(0o077)
    out = args.output.resolve()
    out.mkdir(exist_ok=False)
    scenario = {"native-split-host": "nativeSplitHost", "native-split-cancel": "nativeSplitCancel"}.get(args.split_lane, "mixedSelection")
    if args.rapid_selection:
        scenario = "rapidSelection"
    iterations = 1 if args.split_lane or args.rapid_selection else 3
    summary = {"schema": 1, "productScenario": scenario, "iterations": iterations, "qualificationGranted": False}
    if args.rapid_selection:
        summary["rapidInputMode"] = ("afterFirstPhysicalWindowChange" if os.environ.get("NEARPANE_R4_RAPID_FIRST_WINDOW_CHANGE") == "1"
                                     else "naturalConsecutivePresses")
    try:
        require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
                and os.environ.get("GITHUB_REPOSITORY") == REPO and os.environ.get("GITHUB_REF_NAME") == BRANCH
                and os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch", "dedicated hosted dispatch required")
        run_id, revision = donor_spec(args.donor)
        harness = command("git", "rev-parse", "HEAD")
        require(harness == os.environ["GITHUB_SHA"], "checkout/harness revision mismatch")
        summary.update(revision=revision, harnessRevision=harness)
        prefix = f"runs/{run_id}"
        receipt = provenance(run_id, revision, api(prefix), api(prefix + "/attempts/1/jobs?per_page=100")["jobs"],
                             api(prefix + "/artifacts?per_page=100")["artifacts"], split=bool(args.split_lane))
        if subprocess.run(["git", "cat-file", "-e", revision + "^{commit}"], cwd=ROOT, capture_output=True).returncode:
            subprocess.run(["git", "fetch", "--no-tags", "--depth=1", f"https://github.com/{REPO}.git", revision],
                           cwd=ROOT, check=True)
        receipt["identicalBuildInputs"] = engine_inputs(revision, harness)
        receipt["harnessRevision"] = harness
        with tempfile.TemporaryDirectory(dir=out.parent, prefix="mixed-donor-") as directory:
            private = Path(directory).resolve()
            outer = private / "actions.zip"
            with outer.open("xb") as stream:
                subprocess.run(["gh", "api", f"repos/{REPO}/actions/artifacts/{receipt['artifactID']}/zip"],
                               stdout=stream, check=True)
            os.environ.pop("GH_TOKEN", None)
            os.environ.pop("GITHUB_TOKEN", None)
            app, details = extract_candidate(outer, private, receipt)
            receipt.update(details)
            atomic(out / "donor.json", receipt)
            env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
            mode = env.setdefault("NEARPANE_R4_FEEDBACK_FRAMES", "0" if args.split_lane or args.rapid_selection else "1")
            require(mode in ("0", "1"), "invalid feedback observer mode")
            summary["externalFeedbackObserver"] = "requested" if mode == "1" else "disabledByRequest"
            summary["toolchain"] = select_toolchain(env)
            build = execute(["bash", "scripts/build-window-engine.sh"], out, "build-controller-engine", env)
            require(build["status"] == "PASS", "controller engine build failed")
            archive = Path((out / "build-controller-engine.log").read_text().splitlines()[-1]).resolve(strict=True)
            require(bundle_identity(app, revision) == receipt["originalBundle"], "supplied Release changed")
            summary["externalControllerArchiveSHA256"] = digest(archive)
            summary["runtime"] = runtime_checks(out / "runtime", env, archive, app, iterations, revision,
                                                host_sampling=False, product_scenario=scenario,
                                                trace_policy="diagnostic" if args.split_lane or args.rapid_selection else args.trace_policy)
            if args.rapid_selection:
                runtime = summary["runtime"]
                children = runtime.get("fixtureCleanup", [])
                changed = (env.get("NEARPANE_R4_RAPID_FIRST_WINDOW_CHANGE") != "1" or
                           runtime.get("productReceipt", {}).get("rapidFirstWindowChange", {}).get("status") == "OBSERVED")
                return 0 if (runtime.get("R4ProductPath") == "RAPID_SELECTION_COMPLETE"
                             and changed and runtime.get("engine") == "PASS" and len(children) == 2
                             and all(child.get("exit") == 0 for child in children)
                             and not any(runtime.get(key) in ("FAIL", "UNKNOWN") for key in
                                         ("status", "platformForeignMechanism", *SYSTEM_CHECKS))) else 1
            if args.split_lane:
                required = "NATIVE_SPLIT_HOST_OBSERVED" if scenario == "nativeSplitHost" else "NATIVE_SPLIT_CANCEL_OBSERVED"
                return 0 if summary["runtime"].get("R4ProductPath") == required else 1
            observed = frame_coverage(summary["runtime"])
            summary["feedbackPresentedBySelection"] = observed
            positive = any(row["available"] > 0 for row in observed.values())
            if summary["runtime"]["R4ProductPath"] != "MIXED_SELECTION_COMPLETE":
                return 1
            if mode == "1":
                return 0 if positive else 1
            require(set(observed) == {"singleton", "pair", "member"} and not positive,
                    "timing-only measurement requires three explicit unavailable feedback distributions")
            return 0
    except (KeyError, ValueError, OSError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        summary.update(status="BLOCKED", reason=str(error))
        return 2
    finally:
        atomic(out / "summary.json", summary)


if __name__ == "__main__":
    raise SystemExit(main())
