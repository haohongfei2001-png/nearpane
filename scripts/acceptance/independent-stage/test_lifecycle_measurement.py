import copy
import json
from pathlib import Path
import tempfile
import unittest

from evaluate import LIFECYCLE_CHECKS, SYSTEM_CHECKS, attach_lifecycle
from lifecycle_measurement import verify_measurement_source


class LifecycleMeasurementTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.app = "/Release/Nearpane.app"
        config = {"nonce": "fixture", "profile": str(self.root), "iterations": 3,
                  "fixtures": [{"pid": 51, "windows": [{"number": 7}, {"number": 8}]},
                               {"pid": 52, "windows": [{"number": 9}]}]}
        windows = [dict(number=w["number"], pid=f["pid"], space=1, home=1, homeRequired=True,
                        framePreserved=True, visibilityMatched=True) for f in config["fixtures"] for w in f["windows"]]
        reads = [dict(readStart=t, readEnd=t + 0.1, windows=windows,
                      focus={"focusedWindow": 7, "frontPID": 51, "verified": True}) for t in (1, 2)]
        self.event = dict(phase="appExpose", reason="appExposeSubtypeUnconfirmed", appExposeSubtypeConfirmed=False,
                          nativeOverviewObserved=True, realWindowsReturned=True, focusedGroupAutomaticallyResumed=True,
                          overviewReading={"mode": 1, "evidence": "signedDockMCIdentifier"}, focusedWindow=7,
                          entryObservations=reads, resumeObservations=copy.deepcopy(reads),
                          dockOverviewTree=dict(status="OBSERVED", ownerUnchanged=True, subtype="UNKNOWN",
                                                subtypeClassificationAttempted=False))
        system = dict.fromkeys(SYSTEM_CHECKS, "PASS")
        system.update(appExpose="UNKNOWN", desktopGestures="NOT_RUN")
        series = [dict(phase="R4SwitchConfirmed", step=f"singletonCycle/{i}", window=n)
                  for i, n in enumerate([7] + [8, 9, 7] * 3)]
        original = dict(system, nonce="fixture", profile=str(self.root), purpose="product", productScenario="full",
                        status="PRODUCT_R4_PASS", qualificationGranted=False, hostPID=33, hostBirth=34,
                        actualR4Inputs=10, events=[*series, self.event], foreignWindowReadback=True, cleanup=True,
                        stageWindowShutdown={"released": True}, shutdownReturnReadback={"confirmed": True, "observations": [{}, {}]})
        crash = dict(status="PASS", cleanup=True, crashRecovery={"status": "PASS"}, crashedWorkerTerminal={"confirmed": True},
                     restartReceipt={"hostExit": 0, "hostPID": 44, "status": "PASS", "originalLedgerUnchanged": True})
        restart = dict.fromkeys(LIFECYCLE_CHECKS, "PASS")
        restart.update(purpose="restartLifecycle", status="PRODUCT_LIFECYCLE_PASS", nonce="fixture", hostPID=44, hostBirth=45, cleanup=True,
                       foreignWindowReadback=True, actualR4Inputs=1, lifecycleAutomaticArrival="PASS",
                       lifecycleNewCardSwitch="PASS", sameProfileSelection=dict(status="PASS", hostPID=44, hostBirth=45, inputs=1))
        combined = attach_lifecycle(dict(original, hostCrashReceipt=crash, sameProfileRestart="PASS"), restart, {"exit": 0})
        children = [dict(command=c, exit=0) for c in ("ownedWindowQuit", "alreadyExited")]
        workspace = dict(status="READY", cleanup=True, process={"exit": 0})
        runtime = dict(system, productReceipt=combined, platformForeignMechanism="NOT_RUN",
                       fixtureCleanup=children, ciWorkspaceCleanup=workspace)
        self.summary = dict(runtime=runtime, source="NOT_RUN", productScenario="full", hostSampling="disabledByRequest",
                            revision="fixture-sha", candidate=dict(status="SUPPLIED", completeApp=self.app))
        self.raw = {"summary.json": runtime, "product/config.json": config, "product.json": {"exit": 0},
                    "product/product-result.json": original, "product-with-lifecycle.json": combined,
                    "product-crash/host-crash-result.json": crash, "product-crash/restart-product-result.json": restart,
                    "fixture-cleanup.json": children, "ci-workspace-cleanup-receipt.json": workspace}

    def check(self, outcome="failure"):
        for name, obj in self.raw.items():
            path = self.root / name
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_text(json.dumps(obj))
        verify_measurement_source(self.root, self.summary, self.app, "fixture-sha", outcome)

    def test_terminal_failure_can_measure_only_the_unclassified_hosted_overview(self):
        self.check()
        self.assertEqual(self.summary["runtime"]["appExpose"], "UNKNOWN")
        for outcome in ("success", "skipped", "cancelled"):
            with self.subTest(outcome=outcome), self.assertRaises(ValueError):
                self.check(outcome)

    def test_other_system_results_must_be_complete_even_when_runner_exits_zero(self):
        runtime = self.summary["runtime"]
        for key in SYSTEM_CHECKS:
            previous = runtime[key]
            for value in ("UNKNOWN", "FAIL", "BLOCKED", "NOT_RUN"):
                if value == previous:
                    continue
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    runtime[key] = value
                    self.check()
            runtime[key] = previous
        for record in (runtime, runtime["productReceipt"], self.raw["product/product-result.json"]):
            record["appExpose"] = "PASS"
        self.check("success")
        runtime["missionControl"] = "BLOCKED"
        with self.assertRaises(ValueError):
            self.check("success")

    def test_a_summary_flag_cannot_replace_the_original_overview_and_two_reads(self):
        for field, value in (("nativeOverviewObserved", False), ("appExposeSubtypeConfirmed", True),
                             ("entryObservations", self.event["entryObservations"][:1]),
                             ("resumeObservations", self.event["entryObservations"][:1]),
                             ("focusedWindow", 90), ("reason", "timeout"), ("dockOverviewTree", {"status": "UNKNOWN"})):
            previous = self.event[field]
            with self.subTest(field=field), self.assertRaises(ValueError):
                self.event[field] = value
                self.check()
            self.event[field] = previous

    def test_source_identity_and_raw_lifecycle_or_cleanup_disagreement_refuse_measurement(self):
        for key in ("fixture-cleanup.json", "product-with-lifecycle.json", "ci-workspace-cleanup-receipt.json",
                    "product-crash/host-crash-result.json", "product-crash/restart-product-result.json"):
            previous = self.raw[key]
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.raw[key] = {}
                self.check()
            self.raw[key] = previous
        self.summary["revision"] = "other"
        with self.assertRaises(ValueError):
            self.check()
