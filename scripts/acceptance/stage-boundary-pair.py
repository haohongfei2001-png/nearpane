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
        # Use the same two real overview transitions as the Host path.
        for mode in ("appexpose", "mc"):
            if mode == "mc":
                runner.target_action("front")
            runner.overview = mode
            assert not runner.scene()["foreignVisibleOrdinaryWindows"]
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
                raise RuntimeError(f"{mode} was not observed in the control")
            time.sleep(1.4)
            assert runner.native("dock")["marker"] == mode
            runner.native("exit-overview", **args)
            runner.await_ordinary(exiting=mode)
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
            runner.receipt.setdefault("controlOverviews", {})[mode] = samples
            print(mode, "without Nearpane", expected, samples, flush=True)
        histories = runner.receipt["controlOverviews"]
        runner.receipt.update(status="OBSERVED", before=expected, samples=histories["appexpose"],
                              changed=any(not probe["near"](row[i], expected[i])
                                          for series in histories.values() for row in series for i in expected))
        # Request Dock minimization only on the owned window. Distinguish the
        # system's actual response from focus, visibility or Stage placement.
        command = runner.target_action("minimize-first")["command"]
        trace = []
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            try:
                observation = runner.observe()
            except probe["Blocked"] as error:
                # AX may expose AXDialog before AppKit's manifest catches up.
                # Retry only the read, with the same target and strict observer.
                if (isinstance(error, probe["ScopeChanged"]) or
                        str(error) != "Native action/observation unavailable: ownedAXWindowIdentityChanged"):
                    raise
                time.sleep(.2)
                continue
            first, second = observation["windows"]
            assert set(expected) == {first["windowID"], second["windowID"]}
            state = dict(appKit=first["appKitMinimized"], ax=first["axMinimized"],
                         onScreen=first["cgOnScreen"], sibling=second["axMinimized"])
            if not trace or trace[-1] != state:
                trace.append(state)
            if state["ax"] and state["appKit"]:
                break
            time.sleep(.2)
        after = json.loads(runner.target_manifest.read_bytes())
        assert trace and after["command"] == command and after["geometryMutatorsAfterInitialPlacement"] == 0
        runner.receipt.update(minimizeResponse=trace, afterMinimize=after["windows"])
        print("Minimization without Nearpane", trace, after["windows"], flush=True)
        runner.target_action("deminimize-first")
        runner.save()
    finally:
        runner.cleanup()
    assert runner.receipt["cleanup"]["complete"]


def ordinary_exit(runner, probe):
    """Neither involve nor assume Dock minimization in the geometry comparison."""
    runner.receipt["scope"] = "Both overviews, then normal quit with two ordinary windows"
    try:
        runner.build()
        runner.isolate_desktop()
        runner.start_target_and_host()
        runner.await_avoidance()
        runner.overview_cycle("appexpose")
        runner.overview_cycle("mc")
        runner.normal_quit("ordinary-after-overviews")
        # Match the candidate's ordinary-window contract. Build 141 retired
        # layout restoration, including creation of the recovery journal.
        preserve = int(runner.args.build) >= 141
        expected = runner.applied if preserve else runner.original
        if not preserve:
            assert runner.journal()["windows"] == []
        for _ in range(2):
            if preserve:
                runner.assert_no_legacy_layout()
            probe["observed_frames"](runner.observe(), expected)
            time.sleep(.65)
        assert runner.initial_hashes == {"binary": probe["digest"](runner.binary),
                                         "info": probe["digest"](runner.app / "Contents/Info.plist")}
        runner.passed("normal-exit-preserved-both-current-frames-without-journal" if preserve else
                      "normal-exit-restored-both-original-frames-and-emptied-the-journal")
        runner.receipt.update(status="PASS", original=runner.original, managed=runner.applied)
        print("Ordinary exit after overviews", runner.original, runner.applied, flush=True)
    except Exception as error:
        runner.receipt.update(status="FAIL", error=str(error))
        raise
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

    runner_type = probe["Runner"]
    if os.environ.get("SUITE") == "stage-button":
        control_source = Path(__file__).parent / "stable-maturity/native-control.m"
        click = helper.with_name("click-button")
        subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Cocoa", "-framework",
                        "Carbon", "-framework", "ApplicationServices", control_source, "-o", click], check=True)

        class NativeClick(runner_type):
            def target_action(self, action):
                if action != "minimize-first":
                    return super().target_action(action)
                value = self.send_target_action("front-first")
                first = value["windows"][0]
                assert value["pid"] == self.target.pid and value["canMinimizeFirst"]
                request = self.stage / "button.json"
                request.write_text(json.dumps(dict(operation="click", pid=self.target.pid,
                    bundlePath=str(self.target_binary.parents[2]), windowIdentifier=first["identifier"],
                    identifier="AXMinimizeButton")))
                result = subprocess.run([click, request], timeout=10, capture_output=True, text=True)
                print("Native minimize click", first["identifier"], result.returncode, result.stdout, flush=True)
                result.check_returncode()
                self.record("native-minimize-click", dict(window=first, control=json.loads(result.stdout)))
                return value

        runner_type = NativeClick

    active = os.environ["SCENARIO"] == "stage-on"
    state = control(active, "setup")
    original = state.get("original")
    try:
        assert type(original) is bool and stage["confirmed_state"](state, active)
        options = dict(app=Path(os.environ["APP"]), build=os.environ["USAGE_BUILD"],
                       version=os.environ["USAGE_VERSION"], expected_source=os.environ["USAGE_SOURCE"],
                       engineering_candidate=True, fixture_identity="-", temporarily_hide_other_apps=True,
                       fullscreen_quit=None)
        if os.environ["SCENARIO"] == "stage-held":
            # Start off. Require the standard miniaturization notifications and a
            # real minimized frame before turning Stage Manager on for Quit.
            class HeldWindow(runner_type):
                def normal_quit(self, label, button=None):
                    if label == "single-normal-quit":
                        before = self.observe()
                        probe["observed_frames"](before, self.applied, minimized_index=0)
                        self.record("minimized-stage-off", before)
                        assert stage["confirmed_state"](control(True, "before-quit"), True)
                        self.send_target_action("front")
                        self.await_preserved(minimized_index=0)
                        self.record("minimized-stage-on", self.observe())
                        self.passed("real-minimized-window-held-through-stage-enable")
                    return super().normal_quit(label, button)

            # Keep App Expose and Mission Control in the independent overview
            # matrix. Here exercise only the Stage transition across a real
            # minimization and preserve every pre/post-quit geometry check.
            runner = HeldWindow(SimpleNamespace(output=out / "with-host", **options))
            runner.receipt["scope"] = "Minimize while off, enable Stage Manager, quit, then restore"
            try:
                runner.build()
                runner.isolate_desktop()
                runner.start_target_and_host()
                runner.await_avoidance()
                runner.minimized_quit()
                assert runner.initial_hashes == {"binary": probe["digest"](runner.binary),
                                                 "info": probe["digest"](runner.app / "Contents/Info.plist")}
                runner.receipt.update(status="PASS", managed=runner.applied)
                print("Minimized through Stage Manager and normal exit", runner.applied, flush=True)
            except Exception as error:
                runner.receipt.update(status="FAIL", error=str(error))
                raise
            finally:
                runner.cleanup()
            assert runner.receipt["cleanup"]["complete"]
            return
        unmanaged(runner_type(SimpleNamespace(output=out / "without-host", **options)), probe)
        assert stage["confirmed_state"](control(active, "before-host"), active)
        if os.environ.get("SUITE") == "overview":
            ordinary_exit(probe["Runner"](SimpleNamespace(output=out / "ordinary-exit", **options)), probe)
            return
        # Keep the original per-window, journal, minimization and exit checks strict.
        status = runner_type(SimpleNamespace(output=out / "with-host", **options)).run()
        if status:
            raise SystemExit(status)
    finally:
        if type(original) is bool:
            assert stage["confirmed_state"](control(original, "restored"), original)


if __name__ == "__main__":
    main()
