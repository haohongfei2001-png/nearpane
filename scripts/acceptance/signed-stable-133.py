"""Read one frozen 133 draft and exercise it on fresh macOS runners only."""
import json
import os
from pathlib import Path
import plistlib
import re
import runpy
import subprocess
import sys
from types import SimpleNamespace

SCRIPTS = Path("candidate/scripts").resolve()
QA = Path("qa/audit").resolve()
ACCEPT = SCRIPTS / "acceptance"
up = SimpleNamespace(**runpy.run_path(str(ACCEPT / "private-upgrade-smoke.py")))
install, require, digest = up.install, up.require, up.digest
SOURCE = os.environ["FIXED_SOURCE"]
RELEASE, ZIP = int(os.environ["FIXED_RELEASE"]), int(os.environ["FIXED_ZIP"])
SHA = os.environ["FIXED_SHA"]
MODULES = ["Nearpane-0.0.13-133-" + kind + ".zip" for kind in ("lyrics", "riftlet")]


def fetch():
    # Only GETs, via the existing private-upgrade asset reader. No URLs or raw API responses in evidence.
    context = install.Smoke(SimpleNamespace(expected_source=SOURCE, output=Path("evidence/download")))
    draft = context.api(f"/releases/{RELEASE}")
    require(draft["id"] == RELEASE and draft["draft"] is True and draft["prerelease"] is True
            and draft["published_at"] is None and draft["target_commitish"] == SOURCE
            and draft["tag_name"] == f"nearpane-engineering-0.0.13-133-{SOURCE[:7]}", "Wrong draft")
    assets = {}
    for name in [up.TARGET_NAME, *MODULES]:
        asset, = [a for a in draft["assets"] if a["name"] == name]
        sha = SHA if name == up.TARGET_NAME else asset["digest"].removeprefix("sha256:")
        require(re.fullmatch("[a-f0-9]{64}", sha), "Missing asset digest")
        path = up.Upgrade.asset(context, draft, ZIP if name == up.TARGET_NAME else asset["id"], name, sha)
        assets[name] = dict(id=asset["id"], size=path.stat().st_size, sha256=sha)
    context.write("assets.json", dict(source=SOURCE, release=RELEASE, tag=draft["tag_name"], assets=assets))
    with open(os.environ["GITHUB_ENV"], "a") as env:
        print("INPUT_DIR=" + str(context.work), file=env)
    context.receipt.update(status="VERIFIED_DOWNLOAD_ONLY", scope="Unpublished ZIPs, not an installation")
    context.save()


def events(folder, name):
    return [e for e in map(json.loads, (folder / "events.jsonl").read_text().splitlines()) if e["event"] == name]


def check_history(folder):
    history, = events(folder, "cross-history-readback")
    for key in ("undoRestoredFirst", "redoRestoredSecond"):
        require(history[key] == {"notebook-editor-document": True, "quick-notes-editor": True}, key)
    groups = events(folder, "group-readback")
    require(len(groups) == 3 and {g["stage"] for g in groups} == {"both-main", "both-shelf", "alone-main"}
            and all(g["baselineRestored"] for g in groups), "Incomplete typing undo")


def check_search(folder):
    returned = events(folder, "return-readback")
    require([r["requestedOpen"] for r in returned] == [False, True, True, False] and
            all(r["beforeHash"] and r["beforeHash"] == r["afterHash"] for r in returned), "Return lost text")
    resumed = events(folder, "resumed-search")
    require([r["index"] for r in resumed] == [2, 3] and all(r["sameBody"] and r["value"] == "probe"
            and r["focus"]["AXIdentifier"] == "notebook-search" for r in resumed), "Query not resumed")
    evidence = {r["stage"]: r for r in events(folder, "evidence")}
    for case in ("caret", "partial", "all"):
        for step, query in [("opened", ""), ("typed", "findme"), ("explicit-field", "findmecontrol")]:
            row = evidence[case + "-" + step]
            require(row["query"] == query and row["focus"]["AXIdentifier"] == "notebook-search"
                    and row["body"] == "freshbaseanchor", "Find target or body changed: " + row["stage"])
    restart, = events(folder, "relaunched")
    require(restart["previous"] != restart["current"] and all(evidence["full-selection-" + s + "-relaunch"]["body"]
            == "freshbaseanchor" for s in ("before", "after")), "Missing restart persistence")


class Reader(install.Smoke):
    def save(self):
        self.write("readback.json", self.receipt)

    def prepare(self):
        self.preflight()
        require(self.console_ready, "No unlocked hosted desktop")
        gate = self.run("gatekeeper", ["/usr/sbin/spctl", "--status"])
        require(b"assessments enabled" in gate.stdout + gate.stderr, "Gatekeeper unavailable")
        root = Path(os.environ["INPUT_DIR"])
        host = root / up.TARGET_NAME
        require(digest(host) == SHA, "Host ZIP changed")
        self.app.parent.mkdir()
        self.run("extract", ["ditto", "-x", "-k", host, self.app.parent], timeout=90)
        proof = up.Upgrade.verify_app(self, self.app, "0.0.13", "133", SOURCE)
        install.validate_app_identity(plistlib.loads((self.app / "Contents/Info.plist").read_bytes()), SOURCE)
        self.cdhash = proof["cdHash"]
        self.receipt.update(identity=proof, executableSHA256=proof["executableSHA256"], sourceZIP=SHA)
        sys.path.insert(0, str(SCRIPTS))
        release = SimpleNamespace(**runpy.run_path(str(SCRIPTS / "public-release.py")))
        resources = self.app / "Contents/Resources"
        self.catalog = json.loads((resources / "OfficialModules.json").read_bytes())
        release.validate_catalog(self.catalog)
        require({p.name for p in (resources / "BundledModules").iterdir()} == {MODULES[0]}, "Embedded module set")
        for item in self.catalog["modules"]:
            archive = root / item["archiveName"]
            require(archive.name in MODULES and archive.stat().st_size == item["byteCount"]
                    and digest(archive) == item["sha256"], "Unsigned or stale module bytes")
            if item["preinstalled"]:
                require(digest(resources / "BundledModules" / archive.name) == item["sha256"], "Embedded music mismatch")
            release.verify_module_archive_paths(archive, item["bundleName"])
            self.run("extract_module", ["ditto", "-x", "-k", archive, self.work])
            package = self.work / item["bundleName"]
            self.signature(package, item["bundleIdentifier"])
            info = plistlib.loads((package / "Contents/Info.plist").read_bytes())
            require((info["NearpaneModuleID"], info["CFBundleShortVersionString"], str(info["CFBundleVersion"]))
                    == (item["id"], "0.0.13", "133"), "Incorrect module build")
        self.write("catalog.json", self.catalog)
        self.receipt["checks"]["pinnedNotarizedHostAndTwoSignedModuleArchives"] = "PASS"
        self.save()
        self.launch("first-open", require_window=True)
        require(self.runtime_app == self.app, "Unexpected runtime path")
        self.receipt["checks"]["firstOpenAndPreinstalledMusic"] = "PASS"
        self.save()

    def exercise(self, mode):
        os.environ.update(APP=str(self.app), USAGE_SOURCE=SOURCE, USAGE_VERSION="0.0.13", USAGE_BUILD="133")
        identity = ["--expected-source", SOURCE, "--version", "0.0.13", "--build", "133"]

        def drive(name, script, *args, **options):
            dest = self.output / name
            cmd = ["bash" if script.endswith(".sh") else "python3", QA / script, *args]
            with (self.output / (dest.name + ".log")).open("w") as log:
                subprocess.run(cmd, env={**os.environ, "OUT": str(dest), **options}, stdout=log,
                               stderr=subprocess.STDOUT, timeout=360, check=True)
            return dest

        drive("startup/setup", "ui.sh")
        if mode == "notes":
            check_history(drive("undo", "usage-009-native-undo.py", NP_CROSS_ONLY="1"))
            self.receipt["checks"]["crossSurfaceUndoRedo"] = "PASS"
            self.save()
            check_search(drive("find", "usage-009-physical-search.py"))
            return
        if mode == "transfer":
            finder = drive("finder", "usage-009-files-filter.py", NP_MULTI_DELIVERY="1")
            result, = events(finder, "multi-result")
            require(result["groupSize"] == 2 and all(result[k] for k in
                    ("singleControl", "pairMatched", "repeatedPairMatched", "originalsPreserved")), "Finder mismatch")
            self.receipt["checks"]["singleAndRepeatedMultipleFinderDeliveries"] = "PASS"
            self.save()
            drive(mode, "file_use.py", self.app, self.output / mode, *identity, "--warehouse", "--changed-source")
        else:
            drive(mode, "music_use.py", self.app, self.output / mode, *identity, "--lyrics",
                  NP_TEST_LYRIC_RANGE="1", NP_TEST_LYRIC_EDGE="1")
        result = json.loads((self.output / mode / "receipt.json").read_bytes())
        require(result["status"] == "COMPLETED" and result["source"] == SOURCE and all(result["checks"].values())
                and result["host"]["executableSHA256"] == self.receipt["executableSHA256"], "Incomplete readback")
        if mode == "music":
            verifier = runpy.run_path(str(ACCEPT / "verify-lyric-selection.py"))
            self.write("selection.json", verifier["verify"](result))
        else:
            change = result["changedSource"]
            require(result["positiveControls"].get("board") and change["missingAtOriginalPath"]
                    and change["originalSHA256"] == change["movedSHA256"] != change["replacementSHA256"],
                    "Board delivery or source replacement not established")


def main(mode):
    require(sys.platform == "darwin" and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and os.environ.get("GITHUB_REPOSITORY") == up.REPO, "Fresh hosted desktop required")
    require(re.fullmatch("[0-9a-f]{40}", SOURCE) and re.fullmatch("[0-9a-f]{64}", SHA) and RELEASE > 0 and ZIP > 0
            and subprocess.check_output(["git", "-C", "candidate", "rev-parse", "HEAD"], text=True).strip() == SOURCE
            and (install.VERSION, install.BUILD) == ("0.0.13", "133"), "Unpinned target")
    if mode == "fetch":
        return fetch()
    require(mode in ("music", "transfer", "notes") and not os.getenv("GH_TOKEN") and not os.getenv("GITHUB_TOKEN"),
            "Unexpected reader environment")
    reader = Reader(SimpleNamespace(expected_source=SOURCE, output=Path("evidence") / mode))
    reader.receipt.update(scope=mode, notTested=["screen recording", "Riftlet download from production",
                          "single-click attachment", "public installation or upgrade"])
    try:
        reader.prepare()
        reader.exercise(mode)
        reader.receipt["checks"][mode] = "PASS"
        reader.receipt["status"] = "PASSED_SCENARIO_ONLY"
    except Exception as exc:
        reader.receipt.update(status="INCOMPLETE", reason=str(exc)[:500])
        raise
    finally:
        reader.save()


if __name__ == "__main__":
    main(sys.argv[1])
