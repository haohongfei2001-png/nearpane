import json
from pathlib import Path
import re
import tempfile
import unittest
import uuid
from unittest.mock import patch

import r4_qualification_review as review


class FixedQualification(unittest.TestCase):
    def test_only_measured_required_spaces_checks(self):
        # The Swift verifier and Python issuer must review the same safety claims.
        source = (Path(__file__).resolve().parents[1]/"Sources/NearpaneCore/StageWindowEngineQualification.swift").read_text()
        def cases(pattern):
            match = re.search(pattern, source, re.S)
            self.assertIsNotNone(match)
            return set(re.findall(r"\.([A-Za-z]+)", match[1]))
        common = cases(r"let common: Set<Self> = \[(.*?)\]")
        historical = cases(r"static let historicalBenchmarkChecks: Set<Self> = \[(.*?)\]")
        spaces = cases(r"case \.spaces: return common\.subtracting\(historicalBenchmarkChecks\)\.union\(\[(.*?)\]\)")
        expected = (common-historical)|spaces
        self.assertEqual(review.EXTRAS|review.NATIVE_CHECKS|review.PERF_CHECKS,expected)
        self.assertTrue({"normalQuitRecovery","crashRecovery","exactKeyboardReceiver","boundedResourceUseAndRecovery"} <= expected)
        self.assertTrue({"pairedApplePerformance","hundredPerDirection","thousandTransitions","sixtyAndHighRefresh"}.isdisjoint(expected))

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
