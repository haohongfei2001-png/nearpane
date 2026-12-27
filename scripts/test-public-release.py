#!/usr/bin/env python3
"""Exercise public package rejection gates without signing or publishing anything."""
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import plistlib
import struct
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile

spec = importlib.util.spec_from_file_location("public_release", Path(__file__).with_name("public-release.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class DotPackagingTests(unittest.TestCase):
    def test_dot_signing_alone_never_selects_distribution(self):
        dot = release.dot_bundle
        identifier, package = dot.profile(True, False)
        self.assertEqual(identifier, "com.holdsnow.nearpane.dot-chromium")
        self.assertEqual(json.loads(package)["name"], "nearpane-dot")
        with self.assertRaises(ValueError):
            dot.profile(True, True)
        preview = dot.profile(False, False, preview=True)
        development = dot.profile(False, True)
        self.assertEqual(dot.profile(False, False), development)
        with self.assertRaises(ValueError):
            dot.profile(False, True, preview=True)
        with self.assertRaises(ValueError):
            dot.profile(True, False, preview=True)
        self.assertEqual(len({identifier, preview[0], development[0]}), 3)
        self.assertEqual(json.loads(preview[1])["name"], "nearpane-dot-preview")
        self.assertEqual(json.loads(development[1])["name"], "nearpane-dot-local")

    def test_both_component_and_explicit_enablement_required(self):
        with tempfile.TemporaryDirectory() as folder:
            host = Path(folder)
            exe = host / release.dot_bundle.COMPONENT / "Contents/MacOS/Electron"
            exe.parent.mkdir(parents=True)
            plist = host / "Contents/Info.plist"
            plist.write_bytes(plistlib.dumps({"NearpaneDotChromium": True}))
            with self.assertRaisesRegex(ValueError, "bundled"):
                release.dot_bundle.verify(host)
            exe.touch(mode=0o755)
            plist.write_bytes(plistlib.dumps({}))
            with self.assertRaisesRegex(ValueError, "enabled"):
                release.dot_bundle.verify(host)

    def test_dot_archive_matches_shipping_sources_only(self):
        dot = release.dot_bundle
        with tempfile.TemporaryDirectory() as folder:
            archive = Path(folder) / "app.asar"
            payload = bytearray()
            files = {}
            for name in (*dot.SOURCES, "package.json"):
                data = dot.PACKAGE if name == "package.json" else (dot.SOURCE / name).read_bytes()
                files[name] = {"offset": str(len(payload)), "size": len(data)}
                payload.extend(data)

            def pack():
                header = json.dumps({"files": files}).encode()
                length = len(header)
                archive.write_bytes(struct.pack("<4I", 4, length + 8, length + 4, length) + header + payload)
                return {"algorithm": "SHA256", "hash": hashlib.sha256(header).hexdigest()}

            digest = pack()
            dot.verify_payload(archive, digest)
            with self.assertRaisesRegex(ValueError, "resource"):
                dot.verify_payload(archive, digest, dot.LOCAL_PACKAGE)
            with self.assertRaisesRegex(ValueError, "integrity"):
                dot.verify_payload(archive, {})
            payload[0] ^= 1
            with self.assertRaisesRegex(ValueError, "resource"):
                dot.verify_payload(archive, pack())
            files["fixture.cjs"] = {}
            with self.assertRaisesRegex(ValueError, "inventory"):
                dot.verify_payload(archive, pack())


def catalog():
    return {"format": 1, "hostBuild": release.BUILD, "modules": [
        {"id": module_id, "version": release.VERSION, "bundleName": name,
         "bundleIdentifier": "com.holdsnow.nearpane.module." + slug,
         "archiveName": f"Nearpane-{release.VERSION}-{release.BUILD}-{slug}.zip",
         "sha256": "a" * 64, "byteCount": 4096,
         "url": release.DOWNLOAD_BASE + f"/Nearpane-{release.VERSION}-{release.BUILD}-{slug}.zip",
         "teamID": release.TEAM, "minimumHostBuild": release.BUILD,
         "maximumHostBuild": release.BUILD, "preinstalled": preinstalled}
        for slug, module_id, name, preinstalled in release.MODULES]}


def hypothetical_101_pin():
    # Test-only registration: never an assertion that these bytes were signed or
    # published. Production gains a 101 entry only from the actual new candidate.
    return {"hostBuild": 101, "moduleTag": "nearpane-modules-0.0.0-101",
            "sourceRevision": "1" * 40, "hostExecutableSHA256": "2" * 64,
            "sha256": "3" * 64, "byteCount": 300001}


def acceptance_fixture(root):
    evidence = root / "native.json"
    review = release.product_review.template({"NP-A": "P0", "NP-B": "P1"})
    review["counterexample"] = "test with storage offline"
    cases = {}
    for row in review["rows"]:
        row.update(status="PASS", observation="fixture for " + row["scope"], evidence=[evidence.name])
    for key, check in dict(release.product_review.SCENARIO_CHECKS, **{"NP-A":"combined_modules", "NP-B":"combined_modules"}).items():
        cases[key] = dict(check=check, status="PASS", observed="tested " + key)
        if key in release.product_review.MODES:
            cases[key].update(candidateRole="exiting", installMode=release.product_review.MODES[key])
    cases["version_delta"].update(baseline="prior release", conditions="test setup")
    cases["design_integration"].update(baseline="prior release", designReference="accepted design", conditions="same size")
    for key in ("NP-022-ARCHIVE-SCROLL", "NP-022-RAIL", "NP-022-SCREEN"):
        phases = ("before", "during", "during", "after") if key == "NP-022-RAIL" else ("before", "during", "after")
        samples = [dict(ms=i * 10, phase=phase) for i, phase in enumerate(phases)]
        for i, sample in enumerate(samples):
            if key == "NP-022-ARCHIVE-SCROLL":
                sample.update(scrollPt=i * 12, frameMs=8.3)
            elif key == "NP-022-RAIL":
                sample.update(heightPt=182 if i == 2 else 240, availablePt=239 if i == 2 else 280, overlapPt2=0)
            else:
                sample.update(display="B" if i == 1 else "A", frameMs=8.3, complete=True)
        cases[key].update(conditions="two screens, 120 Hz, test data", timeline=samples)
    evidence.write_text(json.dumps(dict(sourceRevision="a"*40, executableSHA256="b"*64, productCases=cases,
                                        checks=dict.fromkeys(release.REQUIRED_CHECKS, "PASS"))))
    entry = {"path": evidence.name, "sha256": release.sha(evidence)}
    archive = root / "candidate.zip"
    archive.write_bytes(b"test-only candidate artifact")
    package = {"sourceRevision": "a" * 40,
               "app": {"version": "0.0.22", "build": 145, "executableSHA256": "b" * 64},
               "signing": "DEVELOPER_ID", "sourceState": "clean",
               "notarization": "ACCEPTED_APP_MODULE_AND_DMG", "gatekeeper": "PASS",
               "artifacts": {archive.name: {"sha256": release.sha(archive), "byteCount": archive.stat().st_size}}}
    receipt = {"format": 1, "sourceRevision": package["sourceRevision"],
               "executableSHA256": package["app"]["executableSHA256"],
               "checks": {key: {"status": "PASS", "evidence": [entry]} for key in release.REQUIRED_CHECKS}}
    receipt["productReview"] = review
    return receipt, package


def synthetic_experience():
    def idle(version, build):
        return dict(status="MEASURED", exceeded=[], unavailable=[], macOS="27.0", arch="arm64",
                    onDiskVersion=version, onDiskBuild=build, samples=13, elapsedSeconds=60,
                    hostCPUPercent=0.1, familyCPUPercent=0.2, familyPeakMiB=90, familyEndMiB=85,
                    familyGrowthMiB=1, maxLiveChildren=1, embeddedDotSamples=0,
                    embeddedDotPeakMiB=0, hostEstimatedMilliwatts=None)

    def samples(version, build):
        return {"switch": [[15, 60, 120]] * 20, "input": [[20]] * 20, "load": [[16, 100]] * 20,
                "launch": [[811], [790], [803]], "idle": idle(version, build),
                **{k: dict(activeMs=10000, hitchesMs=[8.3]) for k in ("scroll", "drag", "transition")}}

    prior, current = samples("0.0.22", "145"), samples("0.0.23", "999")
    return {k: dict(kind=k, hz=120, source="synthetic fixture", baseline=prior[k], candidate=current[k])
            for k in current}


def accept_scroll_feel(receipt):
    receipt["checks"]["system_screenshot_collection"].update(status="PARTIAL", acceptedLimitation={
        "scope": "physical_trackpad_subjective_feel", "rationale": "Test-only bounded coverage decision",
        "decidedBy": "test-reviewer"})


class NotaryResumeTests(unittest.TestCase):
    def test_preserve_frozen_ticket_and_validate_on_every_run(self):
        for target in (Path("Nearpane.app"), Path("Nearpane.dmg")):
            for frozen, actions in ((False, ["staple", "validate"]), (True, ["validate"])):
                with patch.object(release, "cmd") as call:
                    release.ensure_stapled(target, frozen=frozen)
                    self.assertEqual([c.args for c in call.call_args_list],
                                     [("/usr/bin/xcrun", "stapler", op, target) for op in actions])

    def test_invalid_frozen_ticket_stops_without_restapling(self):
        with patch.object(release, "cmd", side_effect=ValueError("ticket")) as call:
            with self.assertRaisesRegex(ValueError, "ticket"):
                release.ensure_stapled(Path("Nearpane.app"), frozen=True)
            call.assert_called_once_with("/usr/bin/xcrun", "stapler", "validate", Path("Nearpane.app"))

    def test_dmg_mount_uses_canonical_temp_parent(self):
        with tempfile.TemporaryDirectory() as folder:
            parent = Path(folder).resolve()
            alias = parent / "alias"
            alias.symlink_to(parent, target_is_directory=True)
            with patch.object(release.tempfile, "TemporaryDirectory") as temp, patch.object(
                    release, "cmd", side_effect=ValueError("stop before attach")) as cmd:
                temp.return_value.__enter__.return_value = str(alias)
                with self.assertRaisesRegex(ValueError, "stop before attach"):
                    release.inspect_installer(Path("package.dmg"), Path("Nearpane.app"))
                self.assertEqual(cmd.call_args.args[-2], parent / "volume")


class PublicReleaseGates(unittest.TestCase):
    def setUp(self):
        mock = patch.object(release.product_review, "priorities", return_value={"NP-A": "P0", "NP-B": "P1"})
        mock.start()
        self.addCleanup(mock.stop)
        bindings = patch.dict(release.product_review.CHECK_BY_ISSUE, {"NP-A": "combined_modules", "NP-B": "combined_modules"})
        bindings.start()
        self.addCleanup(bindings.stop)

    def test_product_review_required_before_and_after_publication(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            for mutate in (
                lambda r: r.pop("productReview"),
                lambda r: r["productReview"].update(counterexample=" "),
                lambda r: r["productReview"]["rows"].pop(),
                lambda r: r["productReview"]["rows"].append(r["productReview"]["rows"][0]),
                lambda r: r["productReview"]["rows"][0].update(evidence=["not-checked"]),
                lambda r: r["productReview"]["rows"][0].update(observation=""),
                lambda r: r["productReview"]["rows"][0].update(status="FAIL"),
                lambda r: r["productReview"]["rows"][-2].update(status="DEFERRED", decidedBy="x", rationale="x"),
                lambda r: r["productReview"]["rows"][-1].update(status="DEFERRED"),
            ):
                bad = copy.deepcopy(receipt)
                mutate(bad)
                for pre in (False, True):
                    with self.assertRaises(ValueError):
                        release.validate_acceptance(bad, package, root, prepublish=pre)
            self.rewrite_cases(root, receipt, lambda c: c["NP-B"].update(status="DEFERRED"))
            with self.assertRaises(ValueError):
                release.validate_acceptance(receipt, package, root)
            receipt["productReview"]["rows"].append(dict(covers=["NP-B"], status="DEFERRED",
                observation="limited test scope", evidence=["native.json"], decidedBy="owner", rationale="test scope"))
            with self.assertRaises(ValueError):
                release.validate_acceptance(receipt, package, root)
            receipt["productReview"]["rows"][-1]["decisionRef"] = "owner decision fixture"
            self.assertEqual(release.validate_acceptance(receipt, package, root)[0]["covers"], ["NP-B"])

    def rewrite_cases(self, root, receipt, mutate):
        evidence = root / "native.json"
        data = json.loads(evidence.read_bytes())
        mutate(data["productCases"])
        evidence.write_text(json.dumps(data))
        for check in receipt["checks"].values():
            check["evidence"][0]["sha256"] = release.sha(evidence)

    def test_experience_follows_verified_app_before_and_after_publication(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            package["version"] = "0.0.23"  # An unrelated report field cannot change a frozen app's rules.
            for pre in (True, False):
                self.assertEqual(release.validate_acceptance(receipt, package, root, prepublish=pre), [])
            package["version"] = "0.0.22"
            package["app"].update(version="0.0.23", build=999)
            for pre in (True, False):
                with self.assertRaisesRegex(ValueError, "experience"):
                    release.validate_acceptance(receipt, package, root, prepublish=pre)
            rows = synthetic_experience()
            self.rewrite_cases(root, receipt, lambda c: c["version_delta"].update(experience=list(rows.values())))
            for pre in (True, False):
                self.assertEqual(release.validate_acceptance(receipt, package, root, prepublish=pre), [])

            original = json.loads((root / "native.json").read_bytes())["productCases"]
            for error, mutate in (
                ("drag", lambda r, c: r.pop("drag")),
                ("input", lambda r, c: r["input"].update(candidate=[[55]] * 20, investigation="reviewed")),
                ("input", lambda r, c: r["input"].update(candidate=[[32]] * 20, investigation="reviewed")),
                ("input", lambda r, c: r["input"].update(candidate=[[32]] * 20, investigation="reviewed",
                                                         retest=dict(source="repeat", candidate=[[32]] * 20))),
                ("idle", lambda r, c: r["idle"]["candidate"].update(onDiskBuild="145")),
                ("NP-022-ARCHIVE-SCROLL", lambda r, c: c["NP-022-ARCHIVE-SCROLL"]["timeline"][1].update(frameMs=100)),
                ("NP-022-SCREEN", lambda r, c: c["NP-022-SCREEN"]["timeline"][1].update(frameMs=125)),
            ):
                cases, rows = copy.deepcopy(original), synthetic_experience()
                mutate(rows, cases)
                cases["version_delta"]["experience"] = list(rows.values())
                self.rewrite_cases(root, receipt, lambda c: c.update(cases))
                for pre in (True, False):
                    with self.subTest(error=error, pre=pre), self.assertRaisesRegex(ValueError, error):
                        release.validate_acceptance(receipt, package, root, prepublish=pre)

    def test_reject_unrelated_wrong_direction_and_missing_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for change in (
                lambda cases: cases.clear(),
                lambda cases: cases.pop("NP-A"),
                lambda cases: cases["NP-A"].update(status="FAIL"),
                lambda cases: cases["NP-A"].update(status="DEFERRED"),
                lambda cases: cases["NP-B"].update(status="NOT_RUN"),
                lambda cases: cases["quit"].update(check="real_music_playback"),
                lambda cases: cases["update_now"].update(candidateRole="installed"),
                lambda cases: cases["update_on_quit"].update(installMode="immediate"),
                lambda cases: cases["cancel_retry"].update(installMode="on-quit"),
                lambda cases: cases["version_delta"].pop("baseline"),
            ):
                receipt, package = acceptance_fixture(root)
                self.rewrite_cases(root, receipt, change)
                for pre in (True, False):
                    with self.assertRaises(ValueError):
                        release.validate_acceptance(receipt, package, root, prepublish=pre)

    def test_design_comparison_needs_a_distinct_reference_and_actual_observations(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            package["app"].update(version="0.0.23", build=999)
            self.rewrite_cases(root, receipt, lambda c: c["version_delta"].update(
                experience=list(synthetic_experience().values())))

            def compare(**changes):
                design = dict(baseline="0.0.22", designReference="Saytile 原生转写面板",
                              conditions="同一段文字，窄窗、深色", observed="未改变字号，切板后行距仍一致")
                design.update(changes)
                self.rewrite_cases(root, receipt, lambda c: c["design_integration"].update(design))

            missing = dict(baseline="0.0.23", designReference="未核实", conditions="未对照", observed="未验")
            for pre in (True, False):
                for bad in (missing, *({k: v} for k, v in missing.items()), dict(baseline="nearpane-v0.0.23"),
                            dict(baseline="A" * 8), dict(conditions=" 尚未实测。 "), dict(observed="NOT_RUN")):
                    compare(**bad)
                    with self.subTest(pre=pre, bad=bad), self.assertRaisesRegex(ValueError, "design_integration"):
                        release.validate_acceptance(receipt, package, root, prepublish=pre)
                for baseline in ("0.0.22", "c" * 40, "0.0.23 修复前 cccccccc"):
                    compare(baseline=baseline)
                    self.assertEqual(release.validate_acceptance(receipt, package, root, prepublish=pre), [])

    def test_design_evidence_is_required_before_and_after_publication(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for key, change in (
                ("design_integration", lambda item: item.pop("designReference")),
                ("design_integration", lambda item: item.update(baseline="a"*40)),
                ("NP-022-MODULES", lambda item: item.update(check="combined_modules")),
                ("NP-022-VOICE-DAYS", lambda item: item.update(status="NOT_RUN")),
                ("NP-022-WRITE-TODAY", lambda item: item.update(status="FAIL")),
                ("NP-022-RAIL-PROOF", lambda item: item.update(observed="PASS")),
                ("NP-022-BOARD-DRAG", lambda item: item.update(status="PARTIAL")),
                ("NP-022-ARCHIVE-SCROLL", lambda item: item.update(conditions="")),
                ("NP-022-ARCHIVE-SCROLL", lambda item: [s.update(scrollPt=0) for s in item["timeline"]]),
                ("NP-022-ARCHIVE-SCROLL", lambda item: item["timeline"][1].update(frameMs=0)),
                ("NP-022-RAIL", lambda item: item["timeline"][1].update(heightPt=182)),
                ("NP-022-RAIL", lambda item: item["timeline"][1].update(overlapPt2=1)),
                ("NP-022-RAIL", lambda item: item["timeline"][1].update(ms=0)),
                ("NP-022-RAIL", lambda item: item["timeline"][2].update(heightPt=240, availablePt=280)),
                ("NP-022-RAIL", lambda item: item["timeline"][-1].update(heightPt=182, availablePt=239)),
                ("NP-022-RAIL", lambda item: item["timeline"][2].update(heightPt=181)),
                ("NP-022-SCREEN", lambda item: item["timeline"][-1].update(display="B")),
                ("NP-022-SCREEN", lambda item: item.pop("timeline")),
                ("NP-022-SCREEN", lambda item: item["timeline"].pop(1)),
                ("NP-022-SCREEN", lambda item: item["timeline"][1].update(phase="after")),
                ("NP-022-SCREEN", lambda item: item["timeline"][1].update(complete=False)),
                ("NP-022-SCREEN", lambda item: item["timeline"][0].update(display="B")),
            ):
                receipt, package = acceptance_fixture(root)
                receipt["productReview"]["requiredCases"] = []
                self.rewrite_cases(root, receipt, lambda cases: change(cases[key]))
                for pre in (True, False):
                    with self.subTest(key=key, change=change, pre=pre), self.assertRaisesRegex(ValueError, key):
                        release.validate_acceptance(receipt, package, root, prepublish=pre)

    def test_same_developer_reviews_once_and_legacy_failures_still_block(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            review = receipt["productReview"]
            self.assertNotIn("implementer", review)
            self.assertNotIn("reviewer", review)
            for pre in (True, False):
                self.assertEqual(release.validate_acceptance(receipt, package, root, prepublish=pre), [])
            review.update(reviewer="dev", implementer="dev")
            review["rows"].append(dict(covers=["NP-A"], status="PASS",
                observation="confirmed original issue", evidence=["native.json"]))
            self.assertEqual(release.validate_acceptance(receipt, package, root), [])
            review["rows"][-1]["status"] = "FAIL"
            with self.assertRaises(ValueError):
                release.validate_acceptance(receipt, package, root)
            review["rows"].pop()
            review["requiredCases"] = []
            self.rewrite_cases(root, receipt, lambda c: c.pop("NP-A"))
            with self.assertRaisesRegex(ValueError, "NP-A"):
                release.validate_acceptance(receipt, package, root)

    def test_a_music_log_cannot_be_reused_as_the_only_exit_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            for check in ("real_music_playback", "host_avoidance_disable_and_nonblocking_exit"):
                path = root / (check + ".txt")
                path.write_text("music played")
                receipt["checks"][check]["evidence"] = [{"path": path.name, "sha256": release.sha(path)}]
            with self.assertRaises(ValueError):
                release.validate_acceptance(receipt, package, root, prepublish=True)
            receipt, package = acceptance_fixture(root)
            data = json.loads((root / "native.json").read_bytes())
            data["checks"].pop("real_music_playback")
            (root / "native.json").write_text(json.dumps(data))
            self.rewrite_cases(root, receipt, lambda cases: None)
            with self.assertRaisesRegex(ValueError, "Unscoped shared evidence"):
                release.validate_acceptance(receipt, package, root)

    def test_current_candidate_requires_named_consistent_check_even_for_unique_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            name = "real_music_playback"
            log = root / "unique.log"
            log.write_text("FAIL")
            check = receipt["checks"][name]
            check["evidence"] = [{"path": log.name, "sha256": release.sha(log)}]
            # The prior release accepted a unique log. Keep historical receipts readable.
            self.assertEqual(release.validate_acceptance(receipt, package, root), [])
            package["app"].update(version="0.0.23", build=999)
            self.rewrite_cases(root, receipt, lambda c: c["version_delta"].update(
                experience=list(synthetic_experience().values())))
            check["evidence"][0]["sha256"] = release.sha(log)
            for pre in (True, False):
                with self.assertRaisesRegex(ValueError, name):
                    release.validate_acceptance(receipt, package, root, prepublish=pre)
            evidence = root / "unique.json"
            report = dict(sourceRevision=package["sourceRevision"],
                          executableSHA256=package["app"]["executableSHA256"], checks={name: "PASS"})

            def verify(data, *, shared=False, pre=False):
                evidence.write_text(json.dumps(data))
                check["evidence"] = [{"path": evidence.name, "sha256": release.sha(evidence)}]
                if shared:
                    check["evidence"].extend(receipt["checks"]["clean_install"]["evidence"])
                return release.validate_acceptance(receipt, package, root, prepublish=pre)

            for pre in (True, False):
                self.assertEqual(verify(report, pre=pre), [])
                for bad in (dict(report, checks={name: "FAIL"}), dict(report, checks={name: "PARTIAL"}),
                            dict(report, status="BLOCKED"), dict(report, status="PARTIAL"),
                            dict(report, status="SKIPPED"), dict(report, status="RUNNING"),
                            dict(report, status="MEASURED"), dict(report, sourceRevision="wrong"),
                            dict(report, executableSHA256="wrong")):
                    for shared in (True, False):
                        with self.subTest(bad=bad, shared=shared, pre=pre), self.assertRaises(ValueError):
                            verify(bad, shared=shared, pre=pre)
            accept_scroll_feel(receipt)
            self.assertEqual(verify(report)[0]["status"], "PARTIAL")
            partial = dict(report, checks={name: "PASS", "system_screenshot_collection": "PARTIAL"})
            self.assertEqual(verify(partial, shared=True)[0]["status"], "PARTIAL")
            # Approval on a different attachment cannot explain this report's partial status.
            partial["status"] = "PARTIAL"
            with self.assertRaises(ValueError):
                verify(partial, shared=True)
            receipt["checks"]["system_screenshot_collection"]["evidence"].append(check["evidence"][0])
            self.assertEqual(verify(partial, shared=True)[0]["status"], "PARTIAL")

    def test_overall_status_cannot_turn_an_incomplete_acceptance_into_a_pass(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            package["app"].update(version="0.0.23", build=999)
            self.rewrite_cases(root, receipt, lambda c: c["version_delta"].update(
                experience=list(synthetic_experience().values())))
            def validate(status, pre=False):
                return release.validate_acceptance(dict(receipt, status=status), package, root, prepublish=pre)
            for pre in (False, True):
                self.assertEqual(validate("PASS", pre), [])
                for status in ("PARTIAL", "ACCEPTED_WITH_LIMITATION", "SKIPPED", "FAIL", "NOT_RUN", None):
                    with self.subTest(pre=pre, status=status), self.assertRaises(ValueError):
                        validate(status, pre)
            accept_scroll_feel(receipt)
            for status in ("PARTIAL", "ACCEPTED_WITH_LIMITATION"):
                self.assertEqual(validate(status)[0]["status"], "PARTIAL")
            for status in ("FAIL", "SKIPPED", "NOT_RUN"):
                with self.subTest(status=status), self.assertRaises(ValueError):
                    validate(status)

    def test_usage_requires_verified_build_and_distribution(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(release, "ROOT", Path(tmp)):
            gate = Path(tmp) / "services/usage/verified.json"
            gate.parent.mkdir(parents=True)
            self.assertFalse(release.usage_eligible(True, "clean"))
            for build, prefix, valid in [(release.BUILD-1, "", False), (release.BUILD, "invalid", False),
                                         (release.BUILD, "", True)]:
                gate.write_text(json.dumps({"build":build, "endpoint":prefix +
                    "https://nearpane-usage.haohongfei2001.workers.dev/v1/daily"}))
                self.assertFalse(release.usage_eligible(False, "clean"))
                self.assertFalse(release.usage_eligible(True, "modified"))
                self.assertEqual(release.usage_eligible(True, "clean"), valid)

    def test_only_adhoc_development_host_uses_the_debug_host_signing_options(self):
        with patch.object(release, "cmd", return_value="") as command, \
             patch.object(release.signing, "require_developer_team", return_value=release.TEAM):
            for identity in ("-", "distribution-fixture"):
                seal, distribution = release.signer(identity)
                self.assertEqual(distribution, identity != "-")
                for identifier in (release.HOST_ID, "com.holdsnow.nearpane.automation"):
                    with self.subTest(identity=identity, identifier=identifier):
                        command.reset_mock()
                        seal(Path("fixture"), identifier)
                        args = command.call_args_list[0].args
                        self.assertIn("--timestamp" if distribution else "--timestamp=none", args)
                        if distribution or identifier != release.HOST_ID:
                            self.assertEqual(args[args.index("--options") + 1], "runtime")
                        else:
                            self.assertNotIn("--options", args)
                        command.assert_called_with("/usr/bin/codesign", "--verify", "--strict", Path("fixture"))

    def test_engineering_host_architecture_is_explicit_without_expanding_public_distribution(self):
        app = Path("/fixture/Nearpane.app")
        for output, expected in (("x86_64", ["x86_64"]), ("arm64", ["arm64"]),
                                 ("x86_64 arm64", ["arm64", "x86_64"])):
            with self.subTest(output=output), patch.object(release, "cmd", return_value=output):
                architectures = release.host_architectures(app, distribution=False)
                self.assertEqual(architectures, expected)
                self.assertEqual(release.archive_architecture(architectures), "-".join(expected))
                if "arm64" in expected:
                    self.assertEqual(release.host_architectures(app, distribution=True), expected)
                else:
                    with self.assertRaisesRegex(ValueError, "Apple silicon Host"):
                        release.host_architectures(app, distribution=True)
        for output in ("", "i386", "arm64 i386"):
            with self.subTest(output=output), patch.object(release, "cmd", return_value=output):
                with self.assertRaisesRegex(ValueError, "Unsupported Host architecture"):
                    release.host_architectures(app, distribution=False)

    def test_signed_helpers_must_cover_every_host_slice(self):
        with tempfile.TemporaryDirectory() as temporary:
            bundle = Path(temporary)
            for name in ("Host", "Helper"):
                (bundle / name).write_bytes(next(iter(release.signing.gate.MAGICS)) + name.encode())
            for required, helper, accepted in (
                    (("x86_64",), "arm64 x86_64", True),
                    (("x86_64",), "arm64", False),
                    (("arm64",), "x86_64", False),
                    (("arm64", "x86_64"), "arm64", False)):
                calls = []
                def native_command(*arguments):
                    calls.append(arguments)
                    if arguments[0] == "/usr/bin/lipo":
                        return " ".join(required) if Path(arguments[-1]).name == "Host" else helper
                    return "Signature=adhoc"
                with self.subTest(required=required, helper=helper), patch.object(release, "cmd", side_effect=native_command):
                    if accepted:
                        inventory = release.signed_binary_inventory(bundle, distribution=False,
                            required_architectures=required)
                        self.assertEqual(set(inventory), {"Host", "Helper"})
                        self.assertEqual(inventory["Helper"]["architectures"], ["arm64", "x86_64"])
                        verified = {Path(args[-1]).name for args in calls if args[:3] ==
                            ("/usr/bin/codesign", "--verify", "--strict")}
                        self.assertEqual(verified, {"Host", "Helper"})
                    else:
                        with self.assertRaisesRegex(ValueError, "Missing Host architecture slices"):
                            release.signed_binary_inventory(bundle, distribution=False,
                                required_architectures=required)

    def test_current_identity_uses_info_and_preserves_historical_pin(self):
        self.assertEqual(release.VERSION, release.RELEASE_IDENTITY["CFBundleShortVersionString"])
        self.assertEqual(str(release.BUILD), release.RELEASE_IDENTITY["CFBundleVersion"])
        preset = (Path(__file__).resolve().parents[1] / "Sources/NearpaneCore/PublicReleasePreset.swift").read_text()
        self.assertEqual(re.search(r'public static let version = "([^"]+)"', preset).group(1), release.VERSION)
        self.assertEqual(int(re.search(r'public static let build = ([0-9]+)', preset).group(1)), release.BUILD)
        self.assertEqual(release.MODULE_TAG, f"nearpane-modules-{release.VERSION}-{release.BUILD}")
        self.assertEqual(release.PUBLISHED_RIFTLET_BY_TAG[release.PUBLISHED_RIFTLET["moduleTag"]],
                         release.PUBLISHED_RIFTLET)

    def test_published_riftlet_reuse_rejects_other_host_or_archive_identity(self):
        pins = [release.PUBLISHED_RIFTLET, hypothetical_101_pin()]
        for pin in pins:
            tag = pin["moduleTag"]
            with self.subTest(tag=tag), patch.dict(release.PUBLISHED_RIFTLET_BY_TAG,
                    {p["moduleTag"]: p for p in pins}, clear=True), patch.multiple(
                    release, BUILD=pin["hostBuild"], MODULE_TAG=tag,
                    DOWNLOAD_BASE=release.DOWNLOAD_BASE.rsplit("/", 1)[0] + "/" + tag):
                self.assertEqual(release.published_riftlet_pin(), pin)
                self.assertTrue(release.requires_published_riftlet())
                self.check_published_riftlet_reuse_identity(pin)

    def check_published_riftlet_reuse_identity(self, pin):
        value = catalog()
        value["modules"][1].update(sha256=pin["sha256"], byteCount=pin["byteCount"])
        metadata = {"NearpaneSourceRevision": pin["sourceRevision"]}
        host = {"executableSHA256": pin["hostExecutableSHA256"]}
        self.assertEqual(release.published_riftlet_item(value, metadata, host), value["modules"][1])
        for mutate in (
            lambda c, m, h: c["modules"][1].update(sha256="e" * 64),
            lambda c, m, h: c["modules"][1].update(byteCount=c["modules"][1]["byteCount"] + 1),
            lambda c, m, h: c["modules"][1].update(teamID="WRONGTEAM0"),
            lambda c, m, h: c["modules"][1].update(url=c["modules"][1]["url"].replace(pin["moduleTag"], "another-tag")),
            lambda c, m, h: m.update(NearpaneSourceRevision="b" * 40),
            lambda c, m, h: h.update(executableSHA256="c" * 64),
        ):
            changed, info, verification = copy.deepcopy((value, metadata, host))
            mutate(changed, info, verification)
            with self.assertRaises(ValueError): release.published_riftlet_item(changed, info, verification)

    def test_registered_101_cannot_resign_without_original_candidate(self):
        pin = hypothetical_101_pin()
        with tempfile.TemporaryDirectory() as tmp:
            source, output = Path(tmp) / "Nearpane.app", Path(tmp) / "candidate"
            source.mkdir()
            with patch.dict(release.PUBLISHED_RIFTLET_BY_TAG, {pin["moduleTag"]: pin}), \
                    patch.multiple(release, BUILD=101, MODULE_TAG=pin["moduleTag"]), \
                    patch.object(release.sys, "platform", "darwin"), \
                    patch.object(release, "signer") as signer:
                with self.assertRaisesRegex(ValueError, "require --reuse-modules-from"):
                    release.prepare(source, output, "installed-product")
                signer.assert_not_called()
                self.assertFalse(output.exists())

    def test_unregistered_build_cannot_reuse_another_tag_and_invalid_pin_fails_closed(self):
        tag = "nearpane-modules-0.0.0-102"
        with patch.dict(release.PUBLISHED_RIFTLET_BY_TAG,
                        {release.PUBLISHED_RIFTLET["moduleTag"]: release.PUBLISHED_RIFTLET}, clear=True), \
                patch.multiple(release, BUILD=102, MODULE_TAG=tag,
                               DOWNLOAD_BASE=release.DOWNLOAD_BASE.rsplit("/", 1)[0] + "/" + tag):
            self.assertIsNone(release.published_riftlet_pin())
            self.assertFalse(release.requires_published_riftlet())
            with self.assertRaisesRegex(ValueError, "different host build/tag"):
                release.published_riftlet_item(catalog(), {}, {})
            with tempfile.TemporaryDirectory() as tmp:
                source, output = Path(tmp) / "Nearpane.app", Path(tmp) / "candidate"
                source.mkdir()
                with patch.object(release.sys, "platform", "darwin"), \
                        patch.object(release, "signer") as signer:
                    with self.assertRaisesRegex(ValueError, "No frozen Riftlet resource"):
                        release.prepare(source, output, "installed-product", Path(tmp) / "old-candidate")
                    signer.assert_not_called()
                    self.assertFalse(output.exists())
            with patch.dict(release.PUBLISHED_RIFTLET_BY_TAG, {tag: release.PUBLISHED_RIFTLET}):
                with self.assertRaisesRegex(ValueError, "different host build/tag"):
                    release.requires_published_riftlet()

    def test_all_published_modules_keep_their_original_source_and_bytes(self):
        for version, build in (("0.0.0", 101), ("0.0.2", 107)):
            tag = f"nearpane-modules-{version}-{build}"
            with self.subTest(tag=tag), patch.multiple(release, VERSION=version, BUILD=build, MODULE_TAG=tag,
                    DOWNLOAD_BASE=release.DOWNLOAD_BASE.rsplit("/", 1)[0] + "/" + tag):
                self.check_all_published_modules_keep_their_original_source_and_bytes(release.published_modules_pin())
                with tempfile.TemporaryDirectory() as tmp:
                    source, output = Path(tmp) / "Nearpane.app", Path(tmp) / "candidate"
                    source.mkdir()
                    with patch.object(release.sys, "platform", "darwin"), self.assertRaisesRegex(ValueError, "require --reuse-modules-from"):
                        release.prepare(source, output, "installed-product")
                    self.assertFalse(output.exists())
            with patch.multiple(release, BUILD=build + 1, MODULE_TAG=tag), self.assertRaisesRegex(ValueError, "different host build/tag"):
                release.published_modules_pin()

    def check_all_published_modules_keep_their_original_source_and_bytes(self, pin):
        value = catalog()
        for item in value['modules']:
            item.update(pin['modules'][item['id']])
        metadata = {'NearpaneSourceRevision': pin['sourceRevision']}
        origin = {'executableSHA256': pin['hostExecutableSHA256'], 'bundleTreeSHA256': pin['hostBundleTreeSHA256']}
        release.validate_published_modules(value, metadata, origin)
        for mutate in (
            lambda c, m, h: c['modules'][0].update(sha256='a' * 64),
            lambda c, m, h: c['modules'][1].update(byteCount=c['modules'][1]['byteCount'] + 1),
            lambda c, m, h: m.update(NearpaneSourceRevision='e' * 40),
            lambda c, m, h: h.update(bundleTreeSHA256='f' * 64),
            lambda c, m, h: h.update(executableSHA256='f' * 64),
        ):
            changed, identity, verification = copy.deepcopy((value, metadata, origin))
            mutate(changed, identity, verification)
            with self.assertRaises(ValueError):
                release.validate_published_modules(changed, identity, verification)

    def test_framework_archive_accepts_internal_links_and_rejects_escaping_or_cycles(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / 'music.zip'
            root = 'LyricTile.nearmodule'
            for target, accepted in (("Versions/A/code", True), ("../../outside", False), ("link", False)):
                with zipfile.ZipFile(archive, 'w') as zipped:
                    zipped.writestr(root + '/Versions/A/code', b'framework code')
                    link = zipfile.ZipInfo(root + '/link')
                    link.create_system = 3; link.external_attr = 0o120777 << 16
                    zipped.writestr(link, target)
                if accepted:
                    release.verify_module_archive_paths(archive, root)
                else:
                    with self.assertRaises(ValueError): release.verify_module_archive_paths(archive, root)

    def test_product_issue_categories_exist_in_real_acceptance_gates(self):
        supported = set(release.REQUIRED_CHECKS) - {"website_download_readback"}
        self.assertTrue(set(release.product_review.ISSUES_BY_CHECK) <= supported)
        self.assertTrue(set(release.product_review.SCENARIO_CHECKS.values()) <= supported)

    def test_continuous_notebook_and_automatic_update_are_required_gates(self):
        self.assertEqual(len(release.REQUIRED_CHECKS), 19)
        self.assertIn("continuous_notebook_input_and_recovery", release.REQUIRED_CHECKS)
        self.assertEqual(release.REQUIRED_CHECKS[-1], 'application_automatic_update')

    def test_development_bundle_stays_unpublished_and_release_documents_exist(self):
        self.assertNotIn("NearpaneReleasePreset", release.RELEASE_IDENTITY)
        for name in ("INSTALL.md", "PRIVACY.md"):
            path = release.ROOT / "docs/release" / release.VERSION / name
            self.assertTrue(path.is_file(), str(path))
            for module in ("截图板", "记事本", "待办板", "音乐板"):
                self.assertIn(module, path.read_text())

    def test_voice_input_is_available_to_the_host_without_other_new_capabilities(self):
        approved = {"com.apple.security.automation.apple-events": True,
                    "com.apple.security.device.audio-input": True}
        native = plistlib.loads((release.ROOT / "Resources/NearpaneHost.entitlements").read_bytes())
        self.assertEqual(native, approved)
        self.assertEqual(release.PUBLIC_ENTITLEMENTS, approved)

    def test_voice_runtime_rejects_missing_or_substituted_worker(self):
        with tempfile.TemporaryDirectory() as tmp:
            resources = Path(tmp) / "Resources"
            resources.mkdir()
            with self.assertRaisesRegex(ValueError, "Incomplete local voice runtime"):
                release.verify_voice_runtime(resources)
            helpers = resources.parent / "Helpers"
            helpers.mkdir()
            (helpers / "SaytileSherpa").write_bytes(b"wrong")
            with self.assertRaisesRegex(ValueError, "Incomplete local voice runtime"):
                release.verify_voice_runtime(resources)

    def test_embedded_saytile_requires_usage_text_and_its_own_verified_resources(self):
        with tempfile.TemporaryDirectory() as tmp:
            resources = Path(tmp).resolve()
            folder = resources / "Nearpane_SaytileKit.bundle/Contents/Resources"
            (folder / "LocalASR").mkdir(parents=True)
            (folder / "ConnectionSample.pcm").write_bytes(b"sample")
            for name in ("LocalASR", "ConnectionSample.pcm"):
                (resources / name).symlink_to((folder / name).relative_to(resources))
            info = dict(NSMicrophoneUsageDescription="语音收音", NSSpeechRecognitionUsageDescription="转写")
            with self.assertRaisesRegex(ValueError, "inventory"):
                release.verify_voice_resources(resources, info)
            with patch.object(release, "verify_resources") as check:
                release.verify_voice_resources(resources, info)
                check.assert_called_once()
                for key in info:
                    with self.assertRaisesRegex(ValueError, "usage description"):
                        release.verify_voice_resources(resources, dict(info, **{key: ""}))
                (resources / "LocalASR").unlink()
                (resources / "LocalASR").mkdir()
                with self.assertRaisesRegex(ValueError, "redirected"):
                    release.verify_voice_resources(resources, info)

    def test_retired_file_board_cannot_leave_a_host_runtime_or_download_permission(self):
        with tempfile.TemporaryDirectory() as tmp, \
                patch.object(release.signing.gate.update_runtime, "validate_configuration"), \
                patch.object(release.signing.gate.update_runtime, "validate_layout"):
            app = Path(tmp) / "Nearpane.app"
            duplicate = app / "Contents/Resources/SharedAttachments"
            duplicate.mkdir(parents=True)
            metadata = dict(release.RELEASE_IDENTITY, CFBundleIdentifier=release.HOST_ID,
                            NearpaneReleasePreset=release.VERSION)
            for key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSServices"):
                metadata.pop(key, None)
            for notice in (None, "unrelated speech module", release.dot_bundle.MICROPHONE_NOTICE):
                if notice is not None:
                    metadata["NSMicrophoneUsageDescription"] = notice
                release.write_plist(app / "Contents/Info.plist", metadata)
                with self.subTest(notice=notice), self.assertRaisesRegex(ValueError, "dot microphone notice"):
                    release.verify_app(app, distribution=False)
            metadata["NSMicrophoneUsageDescription"] = release.RELEASE_IDENTITY["NSMicrophoneUsageDescription"]
            with self.assertRaisesRegex(ValueError, "speech recognition notice"):
                release.verify_host_voice_usage(metadata)
            metadata["NSSpeechRecognitionUsageDescription"] = release.RELEASE_IDENTITY["NSSpeechRecognitionUsageDescription"]
            release.verify_host_voice_usage(metadata)
            for key in ("NSServices", "NSCameraUsageDescription"):
                release.write_plist(app / "Contents/Info.plist", dict(metadata, **{key: "unused"}))
                with self.subTest(key=key), self.assertRaisesRegex(ValueError, "Unreleased permissions"):
                    release.verify_app(app, distribution=False)
            self.assertNotIn("NSDownloadsFolderUsageDescription", metadata)
            for stale in ("runtime", "permission"):
                if stale == "permission":
                    duplicate.rmdir()
                    metadata["NSDownloadsFolderUsageDescription"] = "retired"
                release.write_plist(app / "Contents/Info.plist", metadata)
                with self.subTest(stale=stale), self.assertRaisesRegex(ValueError, "Retired file board"):
                    release.verify_app(app, distribution=False)

    def test_resource_reuse_requires_identical_info_upstream_and_runtime_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            bundles = [Path(tmp) / name for name in ("staged", "published")]
            for bundle in bundles:
                (bundle / "Contents/Resources/Upstream").mkdir(parents=True)
                release.write_plist(bundle / "Contents/Info.plist", {"CFBundleIdentifier": "example.resource", "CFBundleVersion": "100"})
                (bundle / "Contents/Resources/current.js").write_text("resource program")
                (bundle / "Contents/Resources/Upstream/source.json").write_text('{"commit":"pinned"}')
                (bundle / "Contents/_CodeSignature").mkdir()
                (bundle / "Contents/_CodeSignature/CodeResources").write_text(bundle.name)
            staged, published = bundles
            release.compare_resource_payloads(staged, published)
            for relative in ("Contents/Info.plist", "Contents/Resources/current.js", "Contents/Resources/Upstream/source.json"):
                path = staged / relative
                original = path.read_bytes()
                if path.name == "Info.plist":
                    release.write_plist(path, {"CFBundleIdentifier": "example.resource", "CFBundleVersion": "101"})
                else:
                    path.write_bytes(original + b"changed")
                with self.assertRaises(ValueError): release.compare_resource_payloads(staged, published)
                path.write_bytes(original)
            extra = staged / "Contents/Resources/extra"
            extra.write_bytes(b"untracked resource")
            with self.assertRaises(ValueError): release.compare_resource_payloads(staged, published)
            extra.unlink()
            original = (staged / "Contents/Resources/current.js").read_bytes()
            (staged / "Contents/Resources/current.js").unlink()
            with self.assertRaises(ValueError): release.compare_resource_payloads(staged, published)
            (staged / "Contents/Resources/current.js").write_bytes(original)
            extra.symlink_to("current.js")
            with self.assertRaises(ValueError): release.resource_payload_inventory(staged)
            extra.unlink()
            extra.write_bytes(next(iter(release.signing.gate.MAGICS)) + b"native payload")
            with self.assertRaises(ValueError): release.resource_payload_inventory(staged)
            extra.unlink()
            release.write_plist(staged / "Contents/Info.plist", {"CFBundleExecutable": "helper"})
            with self.assertRaises(ValueError): release.resource_payload_inventory(staged)

    def test_resource_archive_rejects_traversal_extra_roots_duplicates_and_links(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / "module.zip"
            safe = "Riftlet.nearmodule/Contents/Info.plist"
            with zipfile.ZipFile(archive, "w") as zipped: zipped.writestr(safe, b"resource")
            release.verify_resource_archive_paths(archive, "Riftlet.nearmodule")
            link = zipfile.ZipInfo("Riftlet.nearmodule/link")
            link.create_system = 3
            link.external_attr = 0o120777 << 16
            for bad in ("Riftlet.nearmodule/../../outside", "/absolute", "other-root/file",
                        "__MACOSX/extra", "Riftlet.nearmodule\\outside", safe, link):
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore", UserWarning)
                    with zipfile.ZipFile(archive, "w") as zipped:
                        zipped.writestr(safe, b"resource")
                        zipped.writestr(bad, b"outside")
                with self.assertRaises(ValueError): release.verify_resource_archive_paths(archive, "Riftlet.nearmodule")

    def test_catalog_preinstalls_both_verified_modules(self):
        release.validate_catalog(catalog())
        for mutate in (
            lambda c: c["modules"].append(copy.deepcopy(c["modules"][0])),
            lambda c: c["modules"][1].update(preinstalled=False),
            lambda c: c["modules"][0].update(preinstalled=False),
            lambda c: c["modules"][0].update(url="https://github.com/haohongfei2001-png/nearpane/releases/latest/download/appcast.xml"),
            lambda c: c["modules"][0].update(url=c["modules"][0]["url"].replace(release.MODULE_TAG, release.TAG)),
            lambda c: c["modules"][0].update(teamID="WRONGTEAM0"),
            lambda c: c["modules"][0].update(sha256="unknown"),
            lambda c: c["modules"][0].update(maximumHostBuild=99),
            lambda c: c["modules"][0].update(bundleName="../../Nearpane.app"),
            lambda c: c["modules"][0].update(byteCount=True),
        ):
            bad = catalog(); mutate(bad)
            with self.assertRaises(ValueError): release.validate_catalog(bad)

    def test_no_go_for_old_code_missing_evidence_or_modified_receipt(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            evidence = root / "native.json"
            receipt, package = acceptance_fixture(root)
            release.validate_acceptance(receipt, package, root)
            for mutate in (
                lambda r: r.update(sourceRevision="c" * 40),
                lambda r: r.update(executableSHA256="d" * 64),
                lambda r: r["checks"].pop("real_music_playback"),
                lambda r: r["checks"]["real_music_playback"].update(status="BLOCKED"),
                lambda r: r["checks"]["real_music_playback"].update(evidence=[]),
                lambda r: r["checks"]["real_music_playback"].update(evidence=[{"path": "../outside", "sha256": "a" * 64}]),
            ):
                bad = copy.deepcopy(receipt); mutate(bad)
                with self.assertRaises(ValueError): release.validate_acceptance(bad, package, root)
            staged = copy.deepcopy(receipt)
            staged["checks"]["website_download_readback"] = {"status": "NOT_RUN", "evidence": []}
            release.validate_acceptance(staged, package, root, prepublish=True)
            with self.assertRaises(ValueError): release.validate_acceptance(staged, package, root)
            staged["checks"]["real_music_playback"] = {"status": "NOT_RUN", "evidence": []}
            with self.assertRaises(ValueError): release.validate_acceptance(staged, package, root, prepublish=True)
            staged = copy.deepcopy(receipt)
            staged['checks']['website_download_readback'] = {'status': 'NOT_RUN', 'evidence': []}
            staged['checks']['application_automatic_update'] = {'status': 'NOT_RUN', 'evidence': []}
            with self.assertRaisesRegex(ValueError, 'application_automatic_update'):
                release.validate_acceptance(staged, package, root, prepublish=True)
            evidence.write_text("changed after review")
            with self.assertRaises(ValueError): release.validate_acceptance(receipt, package, root)

    def test_only_partial_scroll_feel_can_have_a_complete_release_decision(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            self.assertEqual(release.validate_acceptance(receipt, package, root), [])
            accept_scroll_feel(receipt)
            original = copy.deepcopy(receipt)
            limits = release.validate_acceptance(receipt, package, root)
            self.assertEqual(limits, [{"check": "system_screenshot_collection", "status": "PARTIAL",
                **receipt["checks"]["system_screenshot_collection"]["acceptedLimitation"]}])
            self.assertEqual(receipt, original)
            for status in ("FAIL", "NOT_RUN", "BLOCKED", "PASS"):
                bad = copy.deepcopy(receipt)
                bad["checks"]["system_screenshot_collection"]["status"] = status
                with self.subTest(status=status), self.assertRaises(ValueError):
                    release.validate_acceptance(bad, package, root)
            for decision in (None, {}, "accepted", {"scope": "physical_trackpad_subjective_feel"},
                             {"scope": "data_integrity", "rationale": "reason", "decidedBy": "reviewer"},
                             {"scope": "physical_trackpad_subjective_feel", "rationale": " ", "decidedBy": "reviewer"},
                             {"scope": "physical_trackpad_subjective_feel", "rationale": "reason", "decidedBy": False}):
                bad = copy.deepcopy(receipt)
                bad["checks"]["system_screenshot_collection"]["acceptedLimitation"] = decision
                with self.subTest(decision=decision), self.assertRaises(ValueError):
                    release.validate_acceptance(bad, package, root)
            for name in release.REQUIRED_CHECKS:
                if name == "system_screenshot_collection":
                    continue
                bad = copy.deepcopy(receipt)
                bad["checks"][name] = copy.deepcopy(bad["checks"]["system_screenshot_collection"])
                with self.subTest(check=name), self.assertRaises(ValueError):
                    release.validate_acceptance(bad, package, root, prepublish=True)

    def test_partial_scroll_feel_keeps_identity_evidence_and_other_gates(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            accept_scroll_feel(receipt)
            for mutate in (
                lambda r: r.update(sourceRevision="c" * 40),
                lambda r: r.update(executableSHA256="d" * 64),
                lambda r: r["checks"]["system_screenshot_collection"].pop("acceptedLimitation"),
                lambda r: r["checks"]["system_screenshot_collection"].update(evidence=[]),
                lambda r: r["checks"]["system_screenshot_collection"].update(evidence=[{"path": "native.json", "sha256": "e" * 64}]),
                lambda r: r["checks"]["system_screenshot_collection"].update(evidence=[{"path": "../native.json", "sha256": "e" * 64}]),
                lambda r: r["checks"]["host_avoidance_disable_and_nonblocking_exit"].update(status="FAIL"),
                lambda r: r["checks"]["application_automatic_update"].update(status="NOT_RUN"),
            ):
                bad = copy.deepcopy(receipt); mutate(bad)
                with self.assertRaises(ValueError): release.validate_acceptance(bad, package, root, prepublish=True)
            link = root / "linked.json"; link.symlink_to("native.json")
            bad = copy.deepcopy(receipt)
            bad["checks"]["system_screenshot_collection"]["evidence"] = [{"path": link.name, "sha256": release.sha(link)}]
            with self.assertRaises(ValueError): release.validate_acceptance(bad, package, root)
            (root / "native.json").write_text("changed evidence")
            with self.assertRaises(ValueError): release.validate_acceptance(receipt, package, root)

    def test_final_gate_reports_partial_without_weakening_package_checks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            receipt, package = acceptance_fixture(root)
            accept_scroll_feel(receipt)
            acceptance = root / "acceptance.json"
            release.write_json(root / "package-verification.json", package)
            with patch.object(release, "verify_app", return_value=package["app"]):
                for prepublish in (True, False):
                    receipt["checks"]["website_download_readback"]["status"] = "NOT_RUN" if prepublish else "PASS"
                    release.write_json(acceptance, receipt)
                    original = acceptance.read_bytes()
                    report = release.final_gate(root, acceptance, prepublish=prepublish)
                    self.assertEqual(report["decision"], "READY_FOR_PUBLIC_READBACK" if prepublish else "GO")
                    self.assertEqual(report["realProductAcceptance"], "ACCEPTED_WITH_LIMITATION")
                    self.assertEqual(report["acceptedLimitations"][0]["status"], "PARTIAL")
                    self.assertEqual(report["acceptedLimitations"][0]["check"], "system_screenshot_collection")
                    self.assertEqual(report["acceptanceSHA256"], release.sha(acceptance))
                    self.assertEqual(acceptance.read_bytes(), original)
                for key, value in (("signing", "AD_HOC"), ("sourceState", "dirty"),
                                   ("notarization", "NOT_RUN"), ("gatekeeper", "FAIL")):
                    bad = copy.deepcopy(package); bad[key] = value
                    release.write_json(root / "package-verification.json", bad)
                    with self.subTest(key=key), self.assertRaises(ValueError): release.final_gate(root, acceptance)
                release.write_json(root / "package-verification.json", package)
                check = receipt["checks"]["system_screenshot_collection"]
                check["status"] = "PASS"; check.pop("acceptedLimitation")
                release.write_json(acceptance, receipt)
                report = release.final_gate(root, acceptance)
                self.assertEqual(report["realProductAcceptance"], "PASS")
                self.assertNotIn("acceptedLimitations", report)
                accept_scroll_feel(receipt)
                release.write_json(acceptance, receipt)
                (root / "candidate.zip").write_bytes(b"changed candidate artifact")
                with self.assertRaisesRegex(ValueError, "artifact changed"): release.final_gate(root, acceptance)

    def test_resource_symlink_must_stay_inside_module(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = root / "module"; bundle.mkdir()
            (bundle / "payload").write_bytes(b"real payload")
            (bundle / "local").symlink_to("payload")
            self.assertIn("local", release.file_inventory(bundle))
            (root / "outside").write_bytes(b"must not package")
            (bundle / "outside").symlink_to("../outside")
            with self.assertRaises(ValueError): release.file_inventory(bundle)


if __name__ == "__main__": unittest.main()
