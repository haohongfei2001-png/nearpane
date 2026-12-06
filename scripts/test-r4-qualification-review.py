import copy
import hashlib
import importlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
import uuid
from unittest.mock import Mock, patch

import r4_qualification_review as review
with patch.dict(os.environ, {"NEARPANE_PUBLIC_PRESET":"spaces-r4"}):
    product_release = importlib.import_module("public-release")


class FixedQualification(unittest.TestCase):
    def test_only_measured_required_spaces_checks(self):
        # The Swift verifier and Python issuer must review the same safety claims.
        source = (Path(__file__).resolve().parents[1]/"Sources/NearpaneCore/StageWindowEngineQualification.swift").read_text()
        def cases(pattern):
            match = re.search(pattern, source, re.S)
            self.assertIsNotNone(match)
            return set(re.findall(r"\.([A-Za-z]+)", match[1]))
        spaces = cases(r"case \.spaces: return \[(.*?)\]")
        self.assertEqual(review.PRODUCT_CHECKS, spaces)
        self.assertEqual(spaces, {"signedProductScenarios"})

    def product_fixture(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name).resolve()
        candidate = root/"candidate"
        host = candidate/"Nearpane.app/Contents/MacOS/NearpaneHost"
        host.parent.mkdir(parents=True)
        host.write_bytes(b"unit-test-host")
        host_sha = hashlib.sha256(host.read_bytes()).hexdigest()
        app = dict(executableSHA256=host_sha, spacesWorkerSHA256="b"*64, bundleTreeSHA256="c"*64, hostCDHash="d"*40)
        package = dict(sourceRevision="a"*40, app=app, artifacts={})
        env = dict(engineRevision=package["sourceRevision"], hostCDHash=app["hostCDHash"])
        def sha(path):
            if Path(path) == Path("/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"):
                return host_sha
            return hashlib.sha256(Path(path).read_bytes()).hexdigest()
        release = SimpleNamespace(R4=True, R4_QUALIFICATION=product_release.R4_QUALIFICATION,
            VERSION=product_release.VERSION, BUILD=product_release.BUILD, MODULES=product_release.MODULES,
            ROOT=product_release.ROOT, R4_PIN_KEY=product_release.R4_PIN_KEY, sha=sha,
            verify_r4_proof=Mock(), verify_installed_worker=Mock(),
            qualification_subject=Mock(return_value=dict(workerSHA256=app["spacesWorkerSHA256"],hostCDHash=app["hostCDHash"],evidenceID=str(uuid.uuid4()))),
            verify_app=Mock(return_value=app), inventory_digest=Mock(return_value=app["bundleTreeSHA256"]),
            verify_r4_module_set=Mock(), info=Mock(return_value={product_release.R4_PIN_KEY:{"test":"pin"}}),
            validate_pin=Mock(side_effect=lambda p:p), release_versions=SimpleNamespace(release_inventory=Mock(return_value={}),verify_predecessor=Mock()))
        names = {f"Nearpane-{release.VERSION}-{release.BUILD}-arm64.{ext}" for ext in ("zip","dmg")}
        names.update(f"Nearpane-{release.VERSION}-{release.BUILD}-{slug}.zip" for slug,*_ in release.MODULES)
        for name in names:
            file = candidate/name
            file.write_bytes(name.encode())
            package["artifacts"][name] = dict(byteCount=file.stat().st_size,sha256=sha(file))
        (candidate/"package-verification.json").write_text(json.dumps(package))
        checks = {}
        for name in release.R4_QUALIFICATION:
            raw, observation = name+"-raw.json", name+"-observation.json"
            (root/raw).write_text(json.dumps({"normalProfileReturn":{"matchingHostWorkers":[{}]}} if name == review.LIFECYCLE
                                           else {"measuredInteractiveMS":650}))
            (root/observation).write_text(json.dumps({"observations":{"originalHostExited":{"raw":raw}}}))
            checks[name] = dict(status="NOT_RUN" if name == review.INSTALL else "PASS",observation=observation,
                evidence=[dict(path=file,sha256=sha(root/file)) for file in (raw,observation)])
        receipt = dict(sourceRevision=package["sourceRevision"], **{k:app[k] for k in ("executableSHA256","spacesWorkerSHA256","bundleTreeSHA256")},checks=checks)
        acceptance = root/"acceptance.json"
        acceptance.write_text(json.dumps(receipt))
        return root,candidate,acceptance,receipt,package,env,release

    def test_native_scenarios_issue_one_bound_claim_without_inventing_benchmark_results(self):
        root,candidate,acceptance,receipt,package,env,release = self.product_fixture()
        with patch.object(review.importlib,"import_module",return_value=release), \
                patch.object(review,"verify_worker_archive",return_value={"owner":{"environment":env}}), \
                patch.object(review.subprocess,"run") as command, patch.object(review,"measured_comparison") as old_performance, \
                patch.object(review,"supplemental") as old_system:
            result = review.final_review(candidate,acceptance,candidate/"Nearpane.app")
        record = result["payload"]["record"]
        self.assertEqual(record["checks"],["signedProductScenarios","pass"])
        self.assertNotIn("comparison",record)
        self.assertEqual(record["environment"],env)
        measured = set(release.R4_QUALIFICATION)-{review.INSTALL}
        self.assertEqual({call.args[0] for call in release.verify_r4_proof.call_args_list},measured)
        self.assertEqual({item["check"] for item in result["originals"]},measured)
        self.assertEqual(set(result["evidenceFiles"]),{str(root/item["path"]) for name in measured for item in receipt["checks"][name]["evidence"]})
        self.assertEqual(set(result["journal"]),{str(acceptance),str(candidate/"package-verification.json")})
        self.assertEqual(set(result["bundleTrees"]),{str(candidate/"Nearpane.app")})
        command.assert_called_once_with(["/usr/bin/xcrun","stapler","validate",candidate/"Nearpane.app"],check=True)
        old_performance.assert_not_called()
        old_system.assert_not_called()
        raw = root/receipt["checks"][next(iter(measured-{review.LIFECYCLE}))]["evidence"][0]["path"]
        self.assertEqual(json.loads(raw.read_bytes())["measuredInteractiveMS"],650)

    def test_missing_failed_changed_or_foreign_native_originals_cannot_be_issued(self):
        root,candidate,acceptance,receipt,package,env,release = self.product_fixture()
        def native(changed):
            acceptance.write_text(json.dumps(changed))
            return review.native(release,package,acceptance)
        with patch.object(review,"verify_worker_archive",return_value={"owner":{"environment":env}}):
            for name in release.R4_QUALIFICATION:
                for status in ("FAIL","UNKNOWN","BLOCKED",*(() if name == review.INSTALL else ("NOT_RUN",))):
                    changed = copy.deepcopy(receipt)
                    changed["checks"][name]["status"] = status
                    with self.subTest(name=name,status=status),self.assertRaisesRegex(ValueError,"Missing original R4 scenario"):
                        native(changed)
                changed = copy.deepcopy(receipt)
                changed["checks"].pop(name)
                with self.subTest(missing=name),self.assertRaisesRegex(ValueError,"Missing original R4 scenario"):
                    native(changed)
            for key in ("sourceRevision","executableSHA256","spacesWorkerSHA256","bundleTreeSHA256"):
                with self.subTest(identity=key),self.assertRaisesRegex(ValueError,"another candidate"):
                    native(dict(receipt,**{key:"changed"}))
            changed = copy.deepcopy(receipt)
            changed["checks"][review.INSTALL]["status"] = "PASS"
            _, originals, _ = native(changed)
            self.assertIn(review.INSTALL,{r["check"] for r in originals})
            release.verify_r4_proof.side_effect = ValueError("original windows did not return")
            with self.assertRaisesRegex(ValueError,"windows did not return"):
                native(receipt)
            release.verify_r4_proof.side_effect = None
            for name, check in receipt["checks"].items():
                if name == review.INSTALL:
                    continue
                for item in check["evidence"]:
                    path = root/item["path"]
                    original = path.read_bytes()
                    path.write_bytes(original+b"changed after capture")
                    with self.subTest(changed=item["path"]),self.assertRaisesRegex(ValueError,"Changed original"):
                        native(receipt)
                    path.write_bytes(original)

    def test_actual_candidate_path_is_bound_through_review_without_the_daily_install(self):
        root,candidate,acceptance,receipt,package,env,release = self.product_fixture()
        installed = root/"Nearpane Beta.app"
        shutil.copytree(candidate/"Nearpane.app",installed)
        with patch.object(review.importlib,"import_module",return_value=release), \
                patch.object(review,"verify_worker_archive",return_value={"owner":{"environment":env}}), \
                patch.object(review.subprocess,"run"):
            result = review.final_review(candidate,acceptance,installed)
            self.assertEqual(set(result["bundleTrees"]),{str(candidate/"Nearpane.app"),str(installed)})
            self.assertTrue(all(call.kwargs["host_executable"] == installed/"Contents/MacOS/NearpaneHost"
                                for call in release.verify_r4_proof.call_args_list))
            self.assertIn(str(installed/"Contents/MacOS/NearpaneHost"),result["sealedFiles"])
            alias = root/"Alias.app"
            alias.symlink_to(installed,target_is_directory=True)
            with self.assertRaisesRegex(ValueError,"canonical"):
                review.final_review(candidate,acceptance,alias)

    def test_signatures_staples_and_changes_during_review_still_block_issuance(self):
        root,candidate,acceptance,receipt,package,env,release = self.product_fixture()
        with patch.object(review.importlib,"import_module",return_value=release), \
                patch.object(review,"verify_worker_archive",return_value={"owner":{"environment":env}}), \
                patch.object(review.subprocess,"run") as command:
            release.verify_app.side_effect = ValueError("invalid Developer ID signature")
            with self.assertRaisesRegex(ValueError,"Developer ID"):
                review.final_review(candidate,acceptance,candidate/"Nearpane.app")
            release.verify_app.side_effect = None
            command.side_effect = subprocess.CalledProcessError(1,"stapler")
            with self.assertRaises(subprocess.CalledProcessError):
                review.final_review(candidate,acceptance,candidate/"Nearpane.app")
            command.side_effect = None
            release.inventory_digest.side_effect = [package["app"]["bundleTreeSHA256"],"changed"]
            with self.assertRaisesRegex(ValueError,"tree changed"):
                review.final_review(candidate,acceptance,candidate/"Nearpane.app")
            release.inventory_digest.side_effect = None
            first = next(iter(receipt["checks"].values()))["evidence"][0]["path"]
            def change_raw(name,*args,**kwargs):
                if name == next(iter(release.R4_QUALIFICATION)):
                    (root/first).write_text("changed after verification")
            release.verify_r4_proof.side_effect = change_raw
            with self.assertRaisesRegex(ValueError,"changed during review"):
                review.final_review(candidate,acceptance,candidate/"Nearpane.app")

    def test_caller_cannot_submit_claimed_performance_or_a_different_host(self):
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder)/"manifest.json"
            file.write_text(json.dumps({"schema":1,"candidateSHA256":"a"*64,"status":"PASS","checks":{"all":"PASS"}}))
            for digest in ["b"*64,"a"*64]:
                with self.assertRaises((ValueError,KeyError)):
                    review.measured_comparison(file,{"app":{"executableSHA256":digest}})

    def test_platform_original_correlates_raw_login_ids_not_checkboxes(self):
        rows = [dict(hostPID=102+i,hostBirth=5000+i,source="CGSessionCopyCurrentDictionary",uptime=i+1,
                     loginDone=True,onConsole=True,uid=501,auditSessionID=421+i) for i in range(2)]
        header = dict(schema=1,clock="mach-continuous-ns",role="system-lifecycle",session=str(uuid.uuid4()),
                      boot=str(uuid.uuid4()),pid=333,birth=2323,codeSHA256="a"*64)
        source = [header] + [dict(hostPID=s["hostPID"],hostBirth=s["hostBirth"],continuousNS=i+1,
                                  CGSessionCopyCurrentDictionary={"kCGSSessionUserIDKey":501,"kCGSessionLoginDoneKey":True,
                                                                  "kCGSSessionOnConsoleKey":True},
                                  audit_session_self=s["auditSessionID"]) for i,s in enumerate(rows)]
        review.extra_events("loginRecovery",rows)
        review.platform_original("loginRecovery",source,rows)
        source[-1]["audit_session_self"] -= 1
        with self.assertRaisesRegex(ValueError,"audit sessions"):
            review.platform_original("loginRecovery",source,rows)
        rows[-1]["auditSessionID"] = rows[0]["auditSessionID"]
        with self.assertRaisesRegex(ValueError,"Distinct"):
            review.extra_events("loginRecovery",rows)

    def test_injected_loss_or_omitted_mission_control_entrance_rejected(self):
        data = [dict(uptime=i+1,function="SLSCopyManagedDisplaySpaces",returnedObject=(i != 1),userWindowWrites=0,faultInjection=False)
                for i in range(3)]
        review.extra_events("skyLightLoss",data)
        data[1]["faultInjection"] = True
        with self.assertRaisesRegex(ValueError,"WindowServer loss"):
            review.extra_events("skyLightLoss",data)
        entrances = [dict(uptime=1,source="configuredMissionControlEntrances",enabled=["keyboard","trackpad"]),
                     dict(uptime=2,entrance="trackpad",nativeAcquiredNS=1,nativeReleasedNS=2,syntheticEvents=0,userWindowWritesWhileOwned=0)]
        with self.assertRaisesRegex(ValueError,"entrance"):
            review.extra_events("allMissionControlEntrances",entrances)

    def test_product_timing_and_native_reference_from_same_direction(self):
        latency = {"p50":50.0,"p95":75.0,"p99":90.0}
        bounds = {k:{"upper":latency,"lower":latency} for k in ("firstMS","interactiveMS","settledMS","frameIntervalMS")}
        bounds.update(worstSettledMS={"upper":105.0},worstFrameGapMS={"upper":15.0})
        stat = {"bounds":bounds,"samples":101,"droppedPercent":0.2}
        d = {"nearpane":stat,"apple":stat,"fromGroup":"a","toGroup":"b"}
        resources={"idleMeanPercent":0.5,"burstPercent":{"p95":10},"steadyMemoryMaximumBytes":52000000,
                   "processCPUPercent":{"switch":{"WindowServer":{"p95":8},"replayd":{"p95":5}}}}
        test_report = {"status":"PASS","qualificationStatus":"PASS","physicalBenchmark":"OBSERVED",
                       "missingQualificationCoverage":{},"cases":[{"status":"PASS","qualificationStatus":"PASS",
                       "id":"case","directions":[d],"resources":{"nearpane":resources}}]}
        with tempfile.TemporaryDirectory() as folder:
            file=Path(folder)/"manifest.json"
            file.write_text(json.dumps({"candidateSHA256":"a"*64,"cases":[{"id":"case","nearpane":{"environment":{},"lifecycle":{},"session":"abc"}}]}))
            env={"displays":[{"idSHA256":"display","nominalHz":60}],"activeDisplay":"display","bootUUID":"example"}
            with patch.object(review.benchmark,"assess",return_value=test_report),patch.object(review.benchmark,"environment",return_value=env), \
                 patch.object(review.witness,"channel",return_value=({},[{"kind":"sleepWake","stableNotificationNS":10,"reconciledNS":1000000010}])):
                result=review.measured_comparison(file,{"app":{"executableSHA256":"a"*64}})
            self.assertEqual(result["samplesPerDirection"],101)
            self.assertEqual(result["reference"]["recoverySeconds"],1)
            self.assertEqual(result["memoryMB"],52)
            self.assertEqual(result["interactive"],latency)

            # Safety qualification keeps the measured slow result, without
            # fabricating an Apple comparison or changing a performance FAIL.
            test_report["status"] = test_report["cases"][0]["status"] = "FAIL"
            d.pop("apple")
            stat["samples"] = 8
            resources["steadyMemoryMaximumBytes"] = 180000000
            bounds["interactiveMS"]["upper"] = {"p50":300,"p95":450,"p99":550}
            with patch.object(review.benchmark,"assess",return_value=test_report),patch.object(review.benchmark,"environment",return_value=env), \
                 patch.object(review.witness,"channel",return_value=({},[])):
                result = review.measured_comparison(file,{"app":{"executableSHA256":"a"*64}})
                self.assertEqual(result["samplesPerDirection"],8)
                self.assertEqual(result["memoryMB"],180)
                self.assertEqual(result["interactive"]["p95"],450)
                self.assertNotIn("reference",result)
                test_report["qualificationStatus"] = "FAIL"
                with self.assertRaisesRegex(ValueError,"window safety"):
                    review.measured_comparison(file,{"app":{"executableSHA256":"a"*64}})


if __name__ == "__main__":
    unittest.main()
