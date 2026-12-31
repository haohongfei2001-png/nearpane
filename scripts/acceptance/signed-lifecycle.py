"""Unmodified, pinned 149 on a fresh hosted Mac. No daily product, TCC or updater overrides."""
import argparse
import re
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import traceback

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("upgrade", HERE / "private-upgrade-smoke.py")
u = importlib.util.module_from_spec(spec)
spec.loader.exec_module(u)
install, require, until = u.install, u.require, u.until
OLD = "4ae3ddbe4eb5d5edcc19d7f87f44826eeec9764c"
SOURCE = "da3c0bea319958d6f3bc9835824c507f446faa7a"
EXE = "e3f1151527736f70043a7806ae764039a21bf97c5bd4b454c1dfe1dd21fd7b0c"
u.MARKER = "NEARPANE_149_READBACK_28361"


class Lifecycle(u.Upgrade):
    def __init__(self):
        args = argparse.Namespace(expected_source=SOURCE, output=Path("build/observations"),
                                  release_id=int(os.environ["FIXED_RELEASE_ID"]),
                                  asset_id=int(os.environ["FIXED_ZIP_ID"]),
                                  sha256=os.environ["FIXED_ZIP_SHA"])
        require(args.release_id>0 and args.asset_id>0 and re.fullmatch(r"[a-f0-9]{64}", args.sha256),
                "Missing exact draft and signed archive identities")
        install.Smoke.__init__(self, args)
        self.updated = False
        self.controller = self.work / "native-control"
        self.receipt.update(engineeringReleaseID=args.release_id, zipAssetID=args.asset_id,
                            signedSuite=os.environ["SIGNED_SUITE"], scope="signed 149 hosted synthetic controls only",
                            driverSHA256=install.digest(Path(__file__)))
        self.save()

    def save(self):
        self.write("signed-observations.json", self.receipt)

    def passed(self, name, **details):
        self.receipt["checks"][name] = "PASS"
        self.receipt.setdefault("measurements", {})[name] = details
        self.save()
        print(name, "PASS", flush=True)

    def unpack(self, app):
        require(not app.exists() and not app.is_symlink() and self.work in app.parents,
                "Only a fresh, task-owned application path")
        app.parent.mkdir(exist_ok=True, mode=0o700)
        self.run("extract_signed_zip", ["/usr/bin/ditto", "-x", "-k", self.archive, app.parent], timeout=90)
        proof = self.verify_app(app, self.version, self.build, SOURCE)
        require(proof["executableSHA256"] == EXE, "Unexpected executable")
        return proof

    def predecessors(self):
        self.legacy={}
        for build in ("140","141"):
            version,source,aid,size,sha,exe = u.BASELINES[build]
            published=self.api("/releases/tags/nearpane-v"+version)
            require(not published["draft"] and not published["prerelease"] and published["published_at"]
                    and published["target_commitish"]==source and published["tag_name"]=="nearpane-v"+version,
                    "Unexpected public predecessor")
            archive=self.asset(published,aid,"Nearpane-"+version+"-"+build+"-arm64.zip",sha,size)
            path=self.work/("proof-"+build)
            path.mkdir(mode=0o700)
            self.run("unpack_"+build,["/usr/bin/ditto","-x","-k",archive,path],timeout=80)
            app=path/"Nearpane.app"
            proof=self.verify_app(app,version,build,source)
            require(proof["executableSHA256"]==exe,"Unexpected public predecessor executable")
            self.legacy[build]=(app,proof)
            self.passed("verifiedPrior"+build,archiveSHA=sha,source=source)

    def prepare(self):
        self.preflight()
        require(self.console_ready, "Requires unlocked fresh runner")
        result = self.run("Gatekeeper", ["/usr/sbin/spctl", "--status"])
        require(b"assessments enabled" in result.stdout + result.stderr, "Gatekeeper is not enabled")
        draft = self.api("/releases/" + str(self.args.release_id))
        require(draft["id"] == self.args.release_id and draft["draft"] is True and draft["prerelease"] is True
                and draft["published_at"] is None and draft["target_commitish"] == SOURCE
                and draft["tag_name"] == "nearpane-engineering-0.0.24-149-"+SOURCE[:7], "Wrong draft")
        self.archive = self.asset(draft, self.args.asset_id, u.TARGET_NAME, self.args.sha256)
        if os.environ["SIGNED_SUITE"] == "signed-writing": self.predecessors()
        if os.environ["SIGNED_SUITE"] == "signed-cold":
            self.archive = self.archive.rename(self.work / "current.zip")
            older = self.api("/releases/505087184")
            require(older["draft"] and not older["published_at"] and older["target_commitish"] == OLD and
                    older["tag_name"] == "nearpane-engineering-0.0.24-149-4ae3ddb", "Unexpected reference")
            ref = self.asset(older, 976820187, u.TARGET_NAME, "7d61e8a906a04fe82df45257681b249ff57601c4b5e62fb36fecb1013d9be366")
            folder = self.work / "reference"
            folder.mkdir(mode=0o700)
            self.run("unpack_ref", ["/usr/bin/ditto", "-x", "-k", ref, folder], timeout=90)
            self.other = folder / "Nearpane.app"
            self.other_proof = self.verify_app(self.other, self.version, self.build, OLD)
            require(self.other_proof["executableSHA256"] == "e7a51e7ad1c02509c3d3fbfdc011408b1e158c87ca2e15c301153f58dbde6b9e", "Invalid comparison host")
        os.environ.pop("GH_TOKEN", None)
        self.proof = self.unpack(self.app)
        import plistlib
        install.validate_app_identity(plistlib.loads((self.app/"Contents/Info.plist").read_bytes()), SOURCE)
        self.cdhash = self.proof["cdHash"]
        self.catalog = self.read_json(self.app / "Contents/Resources/OfficialModules.json")
        self.receipt.update(executableSHA256=EXE, signedArchiveSHA256=self.args.sha256, installedApp=str(self.app))
        self.run("controller", ["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework",
                   "ApplicationServices", "-framework", "Carbon", HERE/"stable-maturity/native-control.m",
                   "-o", self.controller], timeout=80)
        self.passed("exactDeveloperIDStapled149", **self.proof)

    def start(self):
        first = time.monotonic()
        self.baseline_profile = self.launch("initial", require_window=True)
        self.verify_installed_signatures(self.baseline_profile)
        self.root = Path(self.baseline_profile["root"])
        self.generation = self.root/"generations"/self.baseline_profile["active"]
        self.write_note()
        until(self.notebook_files_if_saved, 14, "No persistent note")
        self.passed("firstLaunchToPersistedAXEdit", wallSeconds=round(time.monotonic()-first, 3),
                    includesIdentityVerificationAndAutomation=True)
        self.terminate("first-exit")
        self.notes = self.notebook_files()
        self.passed("normalExit", notebook=self.notes)

    def check_note(self, name):
        require(u.MARKER in self.notebook().get("value", ""), "Synthetic note did not reopen")
        require(self.profile() == self.baseline_profile, "Unexpected profile, module or receipt change")
        self.terminate(name + "-quit")
        require(self.notebook_files() == self.notes, "A normal read modified a notebook file")
        self.passed(name, notebook=self.notes)

    def observe_pid(self, app):
        def pid():
            state = self.observe("pending")
            return next((p["pid"] for p in state["productProcesses"] if p["bundleID"] == install.HOST
                         and Path(p["bundlePath"]).resolve() == app), None)
        actual = until(pid, 15, "No process for exact copy")
        result = json.loads(self.run("bind", [self.session, "inspect", actual], log=False).stdout)
        target = result["target"]
        require(result["ok"] and target["liveCDHash"] == self.cdhash and target["pid"] == actual
                and target["bundleID"] == install.HOST and Path(target["bundlePath"]).resolve() == app,
                "Process identity differs from hosted copy")
        return target

    def cold_check(self):
        """One upper bound on first usable controls, including LaunchServices and AX traversal."""
        self.prepare()
        opened = self.normal_open
        sample = {}
        def measured_open(label):
            started = time.monotonic()
            launch = opened(label)
            deadline = started + 45
            request = self.work / "cold-tree.json"
            while time.monotonic() < deadline:
                candidates = [p for p in self.observe("cold-poll")["productProcesses"]
                              if p["bundleID"] == install.HOST and Path(p["bundlePath"]).resolve() == self.app]
                require(len(candidates) <= 1, "Multiple launch targets")
                if candidates:
                    pid = candidates[0]["pid"]
                    request.write_text(json.dumps(dict(operation="tree",pid=pid,bundlePath=str(self.app))))
                    proc = subprocess.run([self.controller, request], capture_output=True, timeout=12)
                    rows = json.loads(proc.stdout) if proc.returncode == 0 else []
                    controls = [row["id"] for row in rows if row.get("id", "").startswith(
                        ("main-nav-", "settings-nav-")) and row.get("AXEnabled",True) and "frame" in row]
                    if controls:
                        sample.update(pid=pid, controls=sorted(set(controls)),
                                      elapsedMs=round((time.monotonic()-started)*1000, 1))
                        return launch
                time.sleep(0.04)
            raise RuntimeError("No visible enabled navigation control")
        self.normal_open = measured_open
        probe = self.work / "first-windows"
        source = HERE / "signed-first-windows.swift"
        log = self.output / "first-windows.jsonl"
        self.run("build-first", ["xcrun","swiftc",source,"-o",probe], timeout=90)
        with log.open("xb") as output:
            child = subprocess.Popen([probe], stdout=output)
            try:
                until(lambda: log.stat().st_size > 0, 12, "No desktop baseline")
                self.start()
                require(child.poll() is None, "Window probe stopped early")
            finally:
                if child.poll() is None:
                    child.terminate()
                child.wait(timeout=8)
        rows = [json.loads(line) for line in log.read_text().splitlines()]
        require(len(rows)>5 and all(x["count"]>0 for x in rows), "Unavailable window stream")
        additions = [w for r in rows[1:] for w in r["new"]]
        require(any(w["pid"] == sample["pid"] for w in additions), "Missing host in stream")
        self.receipt["launchWindows"] = dict(driver=install.digest(source),sha256=install.digest(log),
            count=len(rows),maxGapMs=round(max(b["time"]-a["time"] for a,b in zip(rows,rows[1:]))*1000,1),
            owners=sorted({w["bundle"] or w["owner"] for w in additions}))
        self.save()
        self.normal_open = opened
        require(sample["pid"] == self.receipt["runtimeCopies"][0]["pid"], "Unverified sample PID")
        self.passed("firstOpenToEnabledNavigationUpperBound", **sample)
        self.normal_open = measured_open
        # Use the same runner, path, synthetic notebook and controller. Keep the
        # two signed copies intact and only exchange them after a clean exit.
        self.receipt["scope"] = "Paired QA only. Mixed revisions, not a release receipt."
        samples = self.receipt["pairedSamples"] = []
        current = SOURCE
        for n, source in enumerate([OLD, SOURCE, SOURCE, OLD, OLD, SOURCE, SOURCE, OLD, OLD, SOURCE]):
            require(self.active_identity is None and not self.writer_held(), "Still running")
            if source != current:
                tmp = self.work / "swap.app"
                require(not tmp.exists() and self.app.is_dir() and self.other.is_dir(), "Expected two owned copies")
                self.app.rename(tmp)
                self.other.rename(self.app)
                tmp.rename(self.other)
                current = source
            proof = self.proof if source == SOURCE else self.other_proof
            self.cdhash = proof["cdHash"]
            self.args.expected_source = source
            self.receipt["executableSHA256"] = proof["executableSHA256"]
            self.receipt["sourceRevision"] = source
            self.catalog = self.read_json(self.app / "Contents/Resources/OfficialModules.json")
            sample.clear()
            profile = self.launch("paired"+str(n),require_window=True)
            require(profile["active"] == self.baseline_profile["active"] and
                    profile["moduleChoices"] == self.baseline_profile["moduleChoices"], "Profile or choices changed")
            require(self.active_identity["pid"] == sample["pid"], "Unverified observation")
            samples.append(dict(index=n, source=source, warmup=n<2, **sample))
            require(u.MARKER in self.notebook().get("value",""), "Lost notebook")
            self.terminate("paired-out"+str(n))
            require(self.notebook_files()==self.notes, "Changed notes on read")
        self.normal_open = opened
        self.receipt["status"] = "PAIRED_OBSERVATIONS_ONLY"


def main():
    u.hosted()
    mode = os.environ["SIGNED_SUITE"]
    require(os.environ.get("GITHUB_REF") == "refs/heads/qa/024-signed-ui-1231" and
            os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch" and
            os.environ.get("FIXED_SOURCE") == SOURCE and install.BUILD == "149" and
            install.VERSION == "0.0.24", "Unexpected verifier or candidate")
    require(mode in ("signed-cold","signed-writing","signed-draft","signed-display","signed-onboarding","signed-tasks","signed-paste","signed-modules","signed-undo","signed-base","signed-ime","signed-music"),"Unknown test")
    case = Lifecycle()
    try:
        if mode == "signed-cold":
            case.cold_check()
        elif mode in ("signed-tasks","signed-paste"):
            import signed_tasks
            case.receipt.update(tasksDriver=install.digest(Path(signed_tasks.__file__)))
            signed_tasks.run(case,u,paste=mode=="signed-paste")
        elif mode == "signed-modules":
            import signed_modules
            case.receipt.update(modulesDriver=install.digest(Path(signed_modules.__file__)))
            signed_modules.run(case,u)
        elif mode == "signed-base":
            import signed_base
            case.receipt.update(baseDriver=install.digest(Path(signed_base.__file__)))
            signed_base.run(case,u)
        elif mode == "signed-undo":
            import signed_undo
            case.receipt.update(undoDriver=install.digest(Path(signed_undo.__file__)))
            signed_undo.run(case,u)
        elif mode == "signed-ime":
            import signed_ime
            case.receipt.update(imeDriver=install.digest(Path(signed_ime.__file__)))
            signed_ime.run(case,u)
        elif mode == "signed-music":
            import signed_music
            case.receipt.update(musicDriver=install.digest(Path(signed_music.__file__)))
            signed_music.run(case,u)
        elif mode == "signed-onboarding":
            import signed_onboarding
            case.receipt.update(guideDriver=install.digest(Path(signed_onboarding.__file__)))
            signed_onboarding.run(case,u)
        elif mode == "signed-display":
            import signed_display
            case.receipt.update(displayDriver=install.digest(Path(signed_display.__file__)))
            signed_display.run(case,u)
        elif mode == "signed-draft":
            import signed_draft
            case.receipt.update(draftDriver=install.digest(Path(signed_draft.__file__)))
            signed_draft.run(case,u)
        else:
            import signed_writing
            case.receipt.update(writingDriver=install.digest(Path(signed_writing.__file__)))
            signed_writing.run(case,u)
    except Exception as error:
        case.receipt.update(status="BLOCKED" if isinstance(error,install.Blocked) else "FAIL", reason=str(error))
        traceback.print_exc()
        if case.active_identity:
            try:
                case.write("last-ax.json",case.tree())
            except Exception:
                pass
        return 1
    finally:
        case.save()
        print(case.receipt["status"], list(case.receipt["checks"]), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
