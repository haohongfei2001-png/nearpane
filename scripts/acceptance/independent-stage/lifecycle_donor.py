#!/usr/bin/env python3
"""Replay the original engineering acceptance Host, worker and data flow with the current fixture kit."""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import subprocess
import tempfile
import zipfile

from compare import bundle_identity, command
from mixed_donor import APP, BRANCH, REPO, api, donor_spec, engine_inputs, extract_candidate, provenance, require
from operator_mixed import signature
from profile_return import digest
from run import ROOT, atomic, execute, runtime_checks, select_toolchain

BASE = "independent-runtime/runtime/product/"
EXPECTED_ARTIFACT = {"runID": 46542761973, "jobID": 142285470625, "artifactID": 15438785955,
                     "productRevision": "1049dcf94ffe2903153d5686b7be4bf7a73c42cb",
                     "artifactSHA256": "19c44f4fac12994a283f234722247ceab1c904a5541ba0de644a807dc33189bb"}
EXPECTED_WORKSPACE = "5a83a8887740246284becf993c2fe15dc594584ba5b6b71b59c19eaa1e6ba2a4"
RAPID_ARTIFACT = {"runID": 46834186150, "jobID": 143298416250, "artifactID": 15581343573,
                  "productRevision": "4bc373e6052ab02d16082102aa01bf3c4ed9138b",
                  "artifactSHA256": "2447aecaa94e730526fb96720a14f1de5cfbf78e07f45bfd7551be6be6cf072f"}
SPLIT_ARTIFACT = {"runID": 46867444484, "jobID": 143412454951, "artifactID": 15595664928,
                  "productRevision": "0fac1e7e409a533f47f898c386add44fb553afa0",
                  "artifactSHA256": "1fc2fb47c62433614ea56623e9b6d8405bdc9e923c2e777eabac2142f6e9ab7c"}
SPLIT_WORKSPACE = "cad0a8e24c3d18c80e7ce78bb032d735fb79ad1347f5aaf48b244d8d8d8f6260"
RAPID_WORKSPACE = "669c98dfa00d63efd71d8d5abe7fc8b0f9bbc7164f6de8896ec1479ac2009e4d"
BINDINGS = ("Contents/Info.plist", "Contents/_CodeSignature/CodeResources",
            "Contents/MacOS/NearpaneHost", "Contents/Helpers/NearpaneSpacesEngine")


def restore_original(outer, workspace, app, *, split=False):
    # Actions stores framework links as regular aliases and loses execute permissions.
    # Take topology/modes from the same run's strictly verified ditto archive. Use
    # original acceptance bytes (including its old seal) from its own product directory.
    shutil.copytree(workspace, app, symlinks=True)
    prefix = BASE + APP + "/"
    with zipfile.ZipFile(outer) as zipped:
        names = [x for x in zipped.namelist() if x.startswith(prefix) and not x.endswith("/")]
        require(names and len(names) == len(set(names)), "missing or duplicated original acceptance files")
        names = {name[len(prefix):]: name for name in names}
        require(all(PurePosixPath(k).parts[:1] == ("Contents",) and ".." not in PurePosixPath(k).parts
                    and str(PurePosixPath(k)) == k for k in names), "invalid original product path")
        require(all(k in names for k in BINDINGS), "original acceptance seal, executable or worker unavailable")
        files = {}
        for path in sorted(app.rglob("*")):
            if not path.is_file() or path.is_symlink():
                continue
            rel = path.relative_to(app).as_posix()
            if rel not in names:
                path.unlink()  # A workspace-only resource in this private reconstruction.
                continue
            data = zipped.read(names[rel])
            expected = hashlib.sha256(data).hexdigest()
            if digest(path) != expected:
                path.write_bytes(data)
            files[rel] = expected
        for rel, member in names.items():
            target = (app / rel).resolve(strict=True)
            require(target.is_relative_to(app) and target.is_file()
                    and digest(target) == hashlib.sha256(zipped.read(member)).hexdigest(),
                    "original capture differs from restored file or alias: " + rel)
        original = json.loads(zipped.read(BASE + "product-result.json"))
        if split:
            split_event = [event for event in original.get("events", []) if event.get("phase") == "fullScreenSplitView"]
            subject = (original["actualR4Inputs"] == 22 and original["reasonBeforeCleanup"] == "realExternalR4ButtonNotAccepted"
                       and original["cleanup"] is False and original.get("nativeFullScreen") == "PASS"
                       and original.get("afterFullScreenR4Readiness", {}).get("controlReadyBeforeDeadline") is True
                       and len(split_event) == 1 and split_event[0].get("status") == "FAIL"
                       and (split_event[0].get("tile") or {}).get("issued") is True
                       and (split_event[0].get("pair") or {}).get("status") == "NOT_RUN")
        else:
            subject = (original["actualR4Inputs"] == 17 and original["reasonBeforeCleanup"] == "ordinaryGroupUnconfirmedAfterDesktopReveal"
                       and original["cleanup"] is True)
        require(original["purpose"] == "product" and original["productScenario"] == "full" and subject,
                "original full product receipt does not identify the requested failure")
    return files, {k: original[k] for k in ("nonce", "hostPID", "hostBirth", "profile", "reasonBeforeCleanup")}


class FrozenProduct:
    def __init__(self, app, revision, files):
        self.app, self.revision = app, revision
        info = plistlib.loads((app / BINDINGS[0]).read_bytes())
        require(info.get("NearpaneIndependentStageAcceptance") == 1 and "NearpaneIndependentStageWorkspace" not in info
                and info.get("NearpaneStageEngineABI") == 1 and info.get("CFBundleExecutable") == "NearpaneHost"
                and info.get("CFBundleIdentifier") == "com.holdsnow.nearpane.independent-stage-candidate",
                "only the original isolated ABI-1 acceptance Host can be replayed")
        self.digests = {k: files[k] for k in BINDINGS}
        self.identity = bundle_identity(app, revision)
        self.signatures = self.read_signatures()
        self.executable = app / BINDINGS[2]

    def read_signatures(self):
        observed = {"host": signature(self.app), "worker": signature(self.app / BINDINGS[3])}
        for k, identifier in (("host", "com.holdsnow.nearpane.independent-stage-candidate"),
                              ("worker", "com.holdsnow.nearpane.spaces-engine")):
            sig = observed[k]
            require(sig["Identifier"] == identifier and sig["Signature"] == "adhoc"
                    and re.fullmatch("[0-9a-f]{40}", sig["CDHash"] or ""), "donated engineering code identity mismatch")
        return observed

    def verify(self, app):
        require(app == self.app and bundle_identity(app, self.revision) == self.identity
                and all(digest(app / k) == v for k, v in self.digests.items())
                and self.read_signatures() == self.signatures, "original acceptance Host or worker changed")
        return self.executable


def verify_kit(kit, harness):
    raw = json.loads((kit / "build.json").read_bytes())
    helper = kit / "SplitViewHelper"
    row = raw["apps"]["SplitViewHelper"]
    sig = signature(helper)
    require(raw["sourceRevision"] == harness and raw["sourceState"] == "clean" and row["executable"] == str(helper)
            and sig["Identifier"] == row["bundle"] == "com.holdsnow.nearpane.independent-stage-split-helper"
            and re.fullmatch("[0-9a-f]{40}", sig["CDHash"] or "") and row["sha256"] == digest(helper),
            "external system helper does not match the clean harness")
    return {"harnessRevision": harness, "path": str(helper), "sha256": row["sha256"], "signature": sig,
            "kitManifestSHA256": digest(kit / "build.json")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("donor")
    parser.add_argument("--rapid-takeover", action="store_true", help="replay the 108 donor for one A/B/C selection and return")
    args = parser.parse_args()
    scenario, iterations = ("rapidTakeover", 1) if args.rapid_takeover else ("full", 3)
    expected = RAPID_ARTIFACT if args.rapid_takeover else EXPECTED_ARTIFACT
    expected_workspace = RAPID_WORKSPACE if args.rapid_takeover else EXPECTED_WORKSPACE
    os.umask(0o077)
    out = args.output.resolve()
    out.mkdir(exist_ok=False)
    summary = {"schema": 1, "productScenario": scenario, "iterations": iterations, "qualificationGranted": False}
    try:
        require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
                and os.environ.get("GITHUB_REPOSITORY") == REPO and os.environ.get("GITHUB_REF_NAME") == BRANCH
                and os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch", "original hosted engineering branch required")
        run, revision = donor_spec(args.donor)
        split = not args.rapid_takeover and run == SPLIT_ARTIFACT["runID"]
        if split:
            expected, expected_workspace = SPLIT_ARTIFACT, SPLIT_WORKSPACE
        require((run, revision) == (expected["runID"], expected["productRevision"]), "unexpected donor")
        harness = command("git", "rev-parse", "HEAD")
        require(harness == os.environ["GITHUB_SHA"] and not command("git", "status", "--porcelain"), "clean harness required")
        prefix = f"runs/{run}"
        proof = provenance(run, revision, api(prefix), api(prefix + "/attempts/1/jobs?per_page=100")["jobs"],
                           api(prefix + "/artifacts?per_page=100")["artifacts"])
        require(all(proof[k] == v for k,v in expected.items()), "original donor artifact identity changed")
        if subprocess.run(["git", "cat-file", "-e", revision + "^{commit}"], cwd=ROOT, capture_output=True).returncode:
            subprocess.run(["git", "fetch", "--no-tags", "--depth=1", f"https://github.com/{REPO}.git", revision],
                           cwd=ROOT, check=True)
        proof["identicalControllerEngineInputs"] = engine_inputs(revision, harness)
        summary.update(revision=revision, harnessRevision=harness)
        with tempfile.TemporaryDirectory(dir=out.parent, prefix="lifecycle-donor-") as folder:
            private = Path(folder).resolve()
            outer = private / "artifact.zip"
            with outer.open("xb") as stream:
                subprocess.run(["gh", "api", f"repos/{REPO}/actions/artifacts/{proof['artifactID']}/zip"], stdout=stream, check=True)
            for key in ("GH_TOKEN", "GITHUB_TOKEN"):
                os.environ.pop(key, None)
            workspace, details = extract_candidate(outer, private, proof)
            require(details["candidateArchiveSHA256"] == expected_workspace, "original workspace archive differs")
            app = private / "product" / APP
            files, original = restore_original(outer, workspace, app, split=split)
            product = FrozenProduct(app, revision, files)
            proof.update(details, originalRunProduct=original, originalAcceptanceBundle=product.identity,
                         signatures=product.signatures, originalAcceptanceFiles=files, harnessRevision=harness)
            atomic(out / "donor.json", proof)
            env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
            if split:
                env["NEARPANE_SPLIT_BOUNDARY_DIAGNOSTIC"] = "1"
                summary["splitBoundaryObservation"] = "externalReadOnly"
            if args.rapid_takeover:
                env.pop("NEARPANE_R4_FEEDBACK_FRAMES", None)
                summary["externalFeedbackObserver"] = "NOT_RUN"
            summary["toolchain"] = select_toolchain(env)
            result = execute(["bash", "scripts/build-window-engine.sh"], out, "build-controller-engine", env)
            require(result["status"] == "PASS", "external controller engine build failed")
            archive = Path((out / "build-controller-engine.log").read_text().splitlines()[-1]).resolve(strict=True)
            summary["runtime"] = runtime_checks(out / "runtime", env, archive, app, iterations, revision, host_sampling=False,
                product_scenario=scenario, product_lifecycle_baseline=not args.rapid_takeover, frozen_product=product)
            product.verify(app)
            summary["externalHelper"] = verify_kit(out / "runtime/kit", harness)
            expected_result = "RAPID_TAKEOVER_OBSERVED" if args.rapid_takeover else "PASS"
            return 0 if summary["runtime"]["R4ProductPath"] == expected_result else 1
    except (KeyError, ValueError, OSError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        summary.update(status="BLOCKED", reason=str(error))
        return 2
    finally:
        atomic(out / "summary.json", summary)


if __name__ == "__main__":
    raise SystemExit(main())
