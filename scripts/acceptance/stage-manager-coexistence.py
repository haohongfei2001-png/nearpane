#!/usr/bin/env python3
"""Observe real Stage Manager with the production panel on a disposable cloud Mac.

An observation is not a product PASS: desktop images must establish actual
thumbnail clearance. System Settings is restored in finally; no defaults/TCC or
private WindowServer API is used. The production application is not replaced.
"""
import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]


class NotRun(Exception):
    pass


def write(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")


def confirmed_state(result, target):
    """A submitted action or matching switch alone cannot settle onboarding."""
    confirmations = result.get("readbackConfirmations")
    pending = result.get("pendingStageManagerModalCount")
    return (result.get("status") == "OK" and result.get("helperExitCode") == 0
            and result.get("current") is target and type(pending) is int and pending == 0
            and type(confirmations) is int and confirmations >= 2)


def verify_observations(output, revision, targets, *, require_expanded=True):
    # The test checkpoints each scene and preserves partial observations on failure.
    # File existence alone does not establish a complete A/B experiment.
    observation = json.loads((output / "native-observations.json").read_bytes())
    if observation.get("status") != "OBSERVED" or observation.get("sourceCommit") != revision:
        raise RuntimeError("Unexpected native Stage Manager observation identity")
    if observation.get("schema") != (2 if require_expanded else 1):
        raise RuntimeError("Unexpected Stage Manager observation schema for compiled source")
    expected = {f"{surface}-{mode}-{t['label']}": t["pid"]
                for surface in ("main-open", "sidebar-only")
                for mode in ("join-all", "auxiliary") for t in targets}
    for sample in observation["samples"]:
        name = sample["name"]
        pid = expected.pop(name, None)
        if (not pid or sample.get("targetActivated") is not True or sample.get("targetPID") != pid
                or sample.get("frontmostPID") != pid or sample.get("screenshot") != name + ".png"
                or not (output / sample["screenshot"]).stat().st_size):
            raise RuntimeError(f"Incomplete Stage Manager observation {name}")
        if not require_expanded:
            continue
        expanded = sample.get("expandedNotebook") or {}
        image = output / (name + "-notebook.png")
        if (not all(expanded.get(key) is True for key in (
                "editorVisible", "sameForeground", "windowServerVisible", "screenshotCaptured"))
                or expanded.get("screenshot") != image.name or not image.is_file() or not image.stat().st_size
                or expanded.get("clearancePoints") != 8 or expanded.get("clearanceViolations") != 0):
            raise RuntimeError(f"Incomplete or obstructed expanded notebook {name}")
    if expected:
        raise RuntimeError(f"Missing Stage Manager observations {sorted(expected)}")
    if not require_expanded:
        return len(observation["samples"]), None
    return len(observation["samples"]), sum(
        bool(s["expandedNotebook"].get("thumbnailFrames")) and
        s["expandedNotebook"].get("clearanceObserved") is True for s in observation["samples"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/stable-development/stage-manager")
    args = parser.parse_args()
    from desktop_policy import require_isolated
    require_isolated()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    receipt = dict(schema=1, status="NOT_RUN", scope="Real Stage Manager public-API A/B experiment",
                   thumbnailClearance="REQUIRES_VISUAL_REVIEW", productionBehaviorChanged=False)
    helper = None
    original = None
    children = []
    stage = None
    failed = False

    def control(target, phase):
        environment = dict(os.environ, NEARPANE_STAGE_MANAGER_DIAGNOSTICS=str(output / ("system-settings-" + phase)))
        result = subprocess.run([str(helper), "stage", target], capture_output=True, text=True, env=environment, timeout=60)
        if result.stderr:
            with (output / "system-settings.log").open("a") as log:
                log.write(result.stderr)
        value = json.loads(result.stdout.strip().splitlines()[-1])
        value["helperExitCode"] = result.returncode
        return value

    try:
        revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
        compiled_revision = os.environ.get("NEARPANE_STAGE_MANAGER_COMPILED_REVISION") or revision
        receipt.update(sourceCommit=revision, compiledSourceRevision=compiled_revision,
                       driverSourceRevision=os.environ.get("NEARPANE_STAGE_MANAGER_DRIVER_REVISION") or revision)
        if sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true":
            receipt["reason"] = "Requires the disposable macOS GitHub Actions desktop"
            return 0
        stage = Path(tempfile.mkdtemp(prefix="nearpane-stage-coexistence-"))
        helper = stage / "StageProbe"
        with (output / "build.log").open("wb") as log:
            subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(ROOT / "scripts/acceptance/stage-manager-control.swift"),
                            "-o", str(helper)], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=90)
        setup = control("on", "setup")
        write(output / "setup.json", setup)
        original = setup.get("original")
        if setup.get("status") != "OK":
            if setup.get("status") == "NOT_RUN":
                raise NotRun(setup.get("reason", "System Stage Manager is unavailable"))
            if (setup.get("changeRequested") is True and original is False
                    and setup.get("lastReadback") is False and setup.get("stageManagerModalObserved") is False):
                # Preserve the failed native interaction in setup.json. A cloud
                # desktop which stayed off never exercised the product A/B test;
                # it is an unrun precondition, not a passing coexistence result.
                # Restoration below must still succeed or the run fails.
                raise NotRun("System Settings stayed off after the native switch interaction; Stage Manager A/B was not run")
            raise RuntimeError(setup.get("reason", "Stage Manager setup failed"))
        if not confirmed_state(setup, True):
            raise RuntimeError("System Settings did not settle Stage Manager as on with no pending introduction; A/B observation was not run")
        targets = []
        for label in ("A", "B"):
            app = stage / ("Stage fixture " + label + ".app")
            bundle_id = "com.holdsnow.nearpane.stage-probe." + label.lower()
            binary = app / "Contents/MacOS/StageProbe"
            binary.parent.mkdir(parents=True)
            shutil.copyfile(helper, binary)
            binary.chmod(0o755)
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(
                CFBundleIdentifier=bundle_id,
                CFBundleExecutable="StageProbe", CFBundleName="Stage fixture " + label, CFBundlePackageType="APPL")))
            subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
            ready = stage / (label + ".json")
            log = (output / ("target-" + label + ".log")).open("wb")
            child = subprocess.Popen([str(binary), "window", "Nearpane Stage " + label, str(ready)],
                                     stdout=log, stderr=subprocess.STDOUT)
            children.append((child, log))
            end = time.monotonic() + 10
            while not ready.exists() and child.poll() is None and time.monotonic() < end:
                time.sleep(0.1)
            if not ready.exists():
                raise RuntimeError("Disposable target " + label + " did not create a window")
            target = json.loads(ready.read_text())
            target.update(label=label, appPath=str(app.resolve()), bundleIdentifier=bundle_id)
            targets.append(target)
        write(output / "targets.json", targets)
        environment = dict(os.environ, NEARPANE_STAGE_MANAGER_NATIVE="1", NEARPANE_STAGE_MANAGER_OUTPUT=str(output),
                           NEARPANE_STAGE_MANAGER_SOURCE=compiled_revision)
        with (output / "native-test.log").open("wb") as log:
            # The AppKit host keeps async activation alive until Testing completes;
            # SwiftPM's async-main entry can otherwise exit 0 with a partial receipt.
            result = subprocess.run(["bash", "scripts/test-native-appkit.sh", "--skip-build", "--no-parallel",
                                     "--filter", "StageManagerCoexistenceTests"], cwd=ROOT, env=environment,
                                    stdout=log, stderr=subprocess.STDOUT, timeout=120)
        if result.returncode != 0 or not (output / "native-observations.json").exists():
            raise RuntimeError("The production-panel observation fixture failed; see native-test.log")
        # The isolated driver job checks out the validated Swift baseline,
        # which can predate the expanded-notebook fixture. Full source runs
        # always require the new observations, including every image.
        fixture = ROOT / "Tests/NearpaneUITests/StageManagerCoexistenceTests.swift"
        require_expanded = (not os.environ.get("NEARPANE_STAGE_MANAGER_COMPILED_REVISION")
                            or '"expandedNotebook"' in fixture.read_text())
        count, with_thumbnails = verify_observations(output, compiled_revision, targets,
                                                    require_expanded=require_expanded)
        receipt.update(status="OBSERVED", sampleCount=count, expandedNotebookCount=count if require_expanded else 0,
                       expandedWithObservedClearance=with_thumbnails,
                       reason="Review native desktop images before choosing a production collection behavior")
    except NotRun as error:
        receipt.update(status="NOT_RUN", reason=str(error))
    except Exception as error:
        receipt.update(status="FAIL", reason=str(error))
        failed = True
    finally:
        # A helper timeout or malformed stdout must not lose the pre-AXPress state.
        checkpoint = output / "system-settings-setup/state.json"
        if original is None and checkpoint.exists():
            try:
                value = json.loads(checkpoint.read_text()).get("original")
                if isinstance(value, bool):
                    original = value
            except (OSError, ValueError) as error:
                receipt["restorationCheckpointError"] = str(error)
        for child, log in children:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait(timeout=5)
            log.close()
        if helper is not None and original is not None:
            try:
                restored = control("on" if original else "off", "restored")
                write(output / "restored.json", restored)
                receipt["restored"] = confirmed_state(restored, original)
                if not receipt["restored"]:
                    receipt.update(status="FAIL", restorationError=restored)
                    failed = True
            except Exception as error:
                receipt.update(status="FAIL", restored=False, restorationError=str(error))
                failed = True
        if stage is not None:
            shutil.rmtree(stage, ignore_errors=True)
        write(output / "runner-receipt.json", receipt)
        print(json.dumps(receipt, ensure_ascii=False))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
