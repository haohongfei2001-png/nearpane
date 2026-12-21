#!/usr/bin/env python3
"""Compare real App Exposé geometry on disposable Macs with and without a Host."""
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import time
from types import SimpleNamespace


def unmanaged(runner, probe):
    """Use the candidate's independently signed window fixture, without starting Nearpane."""
    runner.receipt.update(scope="App Exposé control, no Host launched", launchScope="target-only",
                          hostEnvironmentOverrides=[])
    runner.save()
    try:
        runner.build()
        runner.isolate_desktop()
        with (runner.output / "target.log").open("wb") as log:
            runner.target = subprocess.Popen([runner.target_binary, runner.stage, runner.nonce],
                                             env=runner.env, stdout=log, stderr=subprocess.STDOUT)
        deadline = time.monotonic() + 15
        while not runner.target_manifest.exists() and runner.target.poll() is None and time.monotonic() < deadline:
            time.sleep(.1)
        manifest = json.loads(runner.target_manifest.read_bytes())
        assert (manifest["pid"], manifest["nonce"], manifest["bundleID"]) == (
            runner.target.pid, runner.nonce, probe["TARGET_ID"])
        runner.target_identity = runner.observe()["target"]
        runner.session("inspect", runner.target.pid)
        runner.target_action("front")
        runner.await_ordinary()
        before = runner.observe()
        expected = {w["windowID"]: probe["rectangle"](w["axFrame"]) for w in before["windows"]}
        probe["observed_frames"](before, expected)
        assert len(expected) == 2 and not runner.scene()["foreignVisibleOrdinaryWindows"]
        mode = runner.overview = "appexpose"
        args = dict(manifest=str(runner.target_manifest), nonce=runner.nonce, mode=mode)
        entered = runner.native("enter-overview", **args)
        assert entered.get("issued") and entered.get("accepted")
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            state = runner.native("dock")
            if state["visibility"] == "exposed" and state["marker"] == mode:
                break
            time.sleep(.1)
        else:
            raise RuntimeError("App Exposé was not observed in the control")
        time.sleep(1.4)
        assert runner.native("dock")["marker"] == mode
        runner.native("exit-overview", **args)
        runner.await_ordinary()
        runner.overview = None
        samples = []
        for _ in range(2):
            observation = runner.observe()
            assert observation["geometryMutatorsAfterInitialPlacement"] == 0
            assert {w["windowID"] for w in observation["windows"]} == set(expected)
            rows = observation["windows"]
            assert all(probe["near"](w["axFrame"], w["cgFrame"]) for w in rows)
            samples.append({w["windowID"]: w["axFrame"] for w in rows})
            time.sleep(.65)
        runner.receipt.update(status="OBSERVED", before=expected, samples=samples,
                              changed=any(not probe["near"](r[i], expected[i]) for r in samples for i in expected))
        print("App Exposé without Nearpane", expected, samples, flush=True)
    finally:
        runner.cleanup()
    assert runner.receipt["cleanup"]["complete"]


def main():
    if not (sys.platform == "darwin" and os.getenv("GITHUB_ACTIONS") == "true"
            and os.getenv("RUNNER_ENVIRONMENT") == "github-hosted"):
        raise SystemExit("Only the disposable hosted desktop is supported")
    source = Path("candidate-source/scripts/acceptance").resolve()
    probe = runpy.run_path(str(source / "public-boundary-107.py"))
    stage = runpy.run_path(str(source / "stage-manager-coexistence.py"))
    out = Path(os.environ["OUT"])
    helper = Path(os.environ["RUNNER_TEMP"]) / "stage-probe"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", source / "stage-manager-control.swift",
                    "-o", helper], check=True, timeout=90)

    def control(active, label):
        env = dict(os.environ, NEARPANE_STAGE_MANAGER_DIAGNOSTICS=str(out / ("settings-" + label)))
        result = subprocess.run([helper, "stage", "on" if active else "off"], capture_output=True,
                                text=True, env=env, timeout=90)
        value = json.loads(result.stdout.strip().splitlines()[-1])
        value["helperExitCode"] = result.returncode
        stage["write"](out / (label + ".json"), value)
        return value

    active = os.environ["SCENARIO"] == "stage-on"
    state = control(active, "setup")
    original = state.get("original")
    try:
        assert type(original) is bool and stage["confirmed_state"](state, active)
        options = dict(app=Path(os.environ["APP"]), build=os.environ["USAGE_BUILD"],
                       version=os.environ["USAGE_VERSION"], expected_source=os.environ["USAGE_SOURCE"],
                       engineering_candidate=True, fixture_identity="-", temporarily_hide_other_apps=True,
                       fullscreen_quit=None)
        unmanaged(probe["Runner"](SimpleNamespace(output=out / "without-host", **options)), probe)
        assert stage["confirmed_state"](control(active, "before-host"), active)
        # Keep the original per-window, journal, minimization and exit checks strict.
        status = probe["Runner"](SimpleNamespace(output=out / "with-host", **options)).run()
        if status:
            raise SystemExit(status)
    finally:
        if type(original) is bool:
            assert stage["confirmed_state"](control(original, "restored"), original)


if __name__ == "__main__":
    main()
