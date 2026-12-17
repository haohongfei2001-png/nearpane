#!/usr/bin/env python3
"""Select a passed native baseline for Stage observation, then check out that source.

Uncompiled work on the branch is not qualified by this observation. Only the two
current System Settings drivers are copied onto the exact validated baseline.
"""
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SUPPORTED_BRANCHES = {"feature/stable-007-core-experience", "pro/stable-0.0.15-workflow"}
BRANCH = os.environ.get("GITHUB_REF_NAME", "")
STABLE_WORKFLOW = ".github/workflows/stable-006-development.yml"
SOURCE_STEP = "Verify shared host and module behavior"
DRIVERS = {"scripts/acceptance/stage-manager-coexistence.py", "scripts/acceptance/stage-manager-control.swift"}
NONCOMPILING = DRIVERS | {".github/workflows/stage-manager-observation.yml",
                        ".github/scripts/stage-manager-cache.py", "ISSUE_CENTER.md"}
REPORT = ROOT / "build/stage-manager-observation/selection.json"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True)


def api(path, **query):
    command = ["gh", "api", "--method", "GET", f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}"]
    for key, value in query.items():
        command.extend(["-f", f"{key}={value}"])
    return json.loads(subprocess.check_output(command, text=True, timeout=40))


def changed_sources(revision, current):
    changed = git("diff", "--name-only", "--no-renames", "-z", revision, current, "--").rstrip("\0").split("\0")
    changed = [path for path in changed if path]
    blocked = set(changed) - NONCOMPILING - {STABLE_WORKFLOW}
    if STABLE_WORKFLOW in changed:
        # Permit only the two push-path exclusions, not build/test/cache changes.
        exclusions = {f"- '!{path}'" for path in DRIVERS}
        before, after = (git("show", f"{sha}:{STABLE_WORKFLOW}") for sha in (revision, current))
        normalize = lambda text: [line for line in text.splitlines() if line.strip() not in exclusions]
        if normalize(before) != normalize(after):
            blocked.add(STABLE_WORKFLOW)
    return changed, sorted(blocked)


def select(current, candidates):
    runs = api("actions/workflows/stable-006-development.yml/runs", branch=BRANCH, per_page=10)["workflow_runs"]
    for run in runs[:10]:
        revision = run["head_sha"]
        record = {"runID": run["id"], "revision": revision}
        candidates.append(record)
        if run.get("head_branch") != BRANCH or run["status"] != "completed":
            record["rejected"] = "Stable run has not completed on the requested branch"
            continue
        try:
            changed, blocked = changed_sources(revision, current)
        except subprocess.CalledProcessError:
            record["rejected"] = "Revision is unavailable in this checkout"
            continue
        record["changedInputs"] = blocked
        if BRANCH == "pro/stable-0.0.15-workflow" and blocked:
            record["rejected"] = "Current Stable observation requires matching compiled inputs"
            continue
        jobs = api(f"actions/runs/{run['id']}/jobs", filter="latest", per_page=100)["jobs"]
        passed = any(step.get("name") == SOURCE_STEP and step.get("status") == "completed"
                     and step.get("conclusion") == "success"
                     for job in jobs if job.get("name") == "native" for step in job.get("steps", []))
        if passed:
            return {"validatedRevision": revision, "validatedRunID": run["id"],
                    "validatedRunURL": run["html_url"], "sourceTestStep": SOURCE_STEP,
                    "changedSinceValidated": changed, "changedCompiledInputs": blocked,
                    "scope": "Exact validated source checkout; current System Settings drivers only",
                    "compiledInputsMatchDriverRevision": not blocked}
        record["rejected"] = "Stable source test step did not complete successfully"
    raise RuntimeError("No passed native baseline in the last 10 Stable runs. Complete Stable source tests first.")


def main():
    report = {"schema": 1, "status": "FAIL", "candidates": []}
    REPORT.parent.mkdir(parents=True, exist_ok=True)
    try:
        current = git("rev-parse", "HEAD").strip()
        report["driverRevision"] = current
        if BRANCH not in SUPPORTED_BRANCHES or os.environ.get("GITHUB_REF") != "refs/heads/" + BRANCH:
            raise RuntimeError("Stage-only cache selection requires a supported branch")
        report.update(select(current, report["candidates"]))
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            output.write("validated_revision=" + report["validatedRevision"] + "\n")
        report["status"] = "SELECTED"
        print("Validated compiled sources:", report["validatedRevision"], "Driver revision:", current)
        return 0
    except (OSError, KeyError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        report["reason"] = str(error)
        print("::error::" + str(error))
        return 1
    finally:
        REPORT.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    raise SystemExit(main())
