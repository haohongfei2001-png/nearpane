import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from compare import cleanup_gate, collect, comparison, distribution, singleton_samples


def product_receipt():
    events = []
    for index, milliseconds in enumerate((100, 200, 300, 400)):
        start = 10 + index * 5
        end = start + milliseconds / 1000
        step = f"singletonCycle/{index}"
        events += [{"phase": "R4AccessibilityButton", "step": step, "route": "externalAXPress",
                    "window": 50 + index, "inputUptime": start},
                   {"phase": "R4SwitchConfirmed", "step": step, "window": 50 + index,
                    "uptime": end, "pressToDoubleReadMS": milliseconds,
                    "observations": [{"readStart": start + .01, "readEnd": start + .02},
                                     {"readStart": end - .02, "readEnd": end - .01}]}]
    # The later stack failure remains a failure even if these four inputs were
    # measured and all native state was positively returned.
    return {"status": "FAIL", "reason": "stack", "events": events, "cleanup": True,
            "stageWindowShutdown": {"released": True},
            "shutdownReturnReadback": {"confirmed": True, "observations": [{}, {}]}}


def result_receipt():
    return {"engineReceipt": {"cleanup": True}, "productReceipt": product_receipt(),
            "ciWorkspaceCleanup": {"status": "READY", "cleanup": True, "process": {"exit": 0}},
            "fixtureCleanup": [{"exit": 0}, {"exit": 0}], "overall": "INCOMPLETE"}


def write_native_result(directory, result):
    directory.mkdir(exist_ok=True)
    profile = directory / "product/profile/Nearpane"
    profile.mkdir(parents=True)
    (profile / "stage-visibility-v1.json").write_text(json.dumps({"version": 1, "owned": []}))
    (directory / "summary.json").write_text(json.dumps(result))
    (directory / "config.json").write_text(json.dumps({"fixtures": [
        {"windows": [{"index": 0, "frame": [1, 2, 250, 202]}, {"index": 1, "frame": [300, 2, 250, 202]}]},
        {"windows": [{"index": 0, "frame": [600, 2, 250, 202]}]}]}))


class NativeComparisonTests(unittest.TestCase):
    def test_even_sample_median_does_not_relabel_nearest_rank_receipt(self):
        result = distribution([1, 2, 3, 4])
        self.assertEqual(result["medianMS"], 2.5)
        self.assertEqual(result["nearestRankP50MS"], 2)
        self.assertEqual(result["p95MS"], 4)

    def test_later_product_failure_preserved_while_completed_cycles_are_extracted(self):
        original = product_receipt()
        untouched = copy.deepcopy(original)
        measured = singleton_samples(original, 1)
        self.assertEqual(len(measured["samples"]), 4)
        self.assertFalse(measured["missingOrInvalidSteps"])
        self.assertEqual(original, untouched)
        self.assertEqual(original["status"], "FAIL")

    def test_ambiguous_nonexternal_or_incomplete_physical_evidence_is_not_a_sample(self):
        for mutation in ("duplicate", "notExternal", "singleRead", "overlappingReads", "nan", "mismatch"):
            with self.subTest(mutation=mutation):
                product = product_receipt()
                press, confirmed = product["events"][:2]
                if mutation == "duplicate": product["events"].append(copy.deepcopy(press))
                if mutation == "notExternal": press["route"] = "inProcess"
                if mutation == "singleRead": confirmed["observations"].pop()
                if mutation == "overlappingReads": confirmed["observations"][1]["readStart"] = press["inputUptime"]
                if mutation == "nan": confirmed["pressToDoubleReadMS"] = float("nan")
                if mutation == "mismatch": confirmed["window"] = 999
                result = singleton_samples(product, 1)
                self.assertNotIn("singletonCycle/0", result["samples"])
                self.assertEqual(result["missingOrInvalidSteps"], ["singletonCycle/0"])

    def test_only_common_labels_are_reported_and_incomplete_series_cannot_claim_improvement(self):
        measurement = singleton_samples(product_receipt(), 1)
        runs = [{"label": label, "measurement": copy.deepcopy(measurement),
                 "cleanup": {"confirmed": True}, "conditions": [[1, 2], [3]]} for label in "ABBA"]
        complete = comparison(runs, "ABBA", 1)
        self.assertEqual(complete["status"], "COMPARABLE")
        self.assertEqual(complete["cold"]["A"]["samples"], 2)
        self.assertEqual(complete["warm"]["A"]["samples"], 6)
        del runs[2]["measurement"]["samples"]["singletonCycle/3"]
        incomplete = comparison(runs, "ABBA", 1)
        self.assertEqual(incomplete["status"], "INCOMPLETE")
        self.assertNotIn("singletonCycle/3", incomplete["sharedSteps"])
        self.assertNotIn("candidateMedianChangePercent", incomplete["warm"])

    def test_changed_fixture_layout_does_not_become_controlled_comparison(self):
        runs = [{"label": label, "measurement": singleton_samples(product_receipt(), 1),
                 "cleanup": {"confirmed": True}, "conditions": [[index], [3]]}
                for index, label in enumerate("AB")]
        self.assertEqual(comparison(runs, "AB", 1)["status"], "INCOMPLETE")

    def test_cleanup_requires_every_native_phase_and_persisted_release(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary) / "runtime"
            result = result_receipt()
            write_native_result(directory, result)
            self.assertTrue(cleanup_gate(result, directory)["confirmed"])
            for name, change in (
                    ("worker", lambda r: r["engineReceipt"].update(cleanup=False)),
                    ("product", lambda r: r["productReceipt"]["stageWindowShutdown"].update(released=False)),
                    ("doubleReturn", lambda r: r["productReceipt"]["shutdownReturnReadback"].update(observations=[{}])),
                    ("workspace", lambda r: r["ciWorkspaceCleanup"].update(cleanup=False)),
                    ("fixture", lambda r: r["fixtureCleanup"][0].update(exit=-9)),
                    ("crash", lambda r: r["productReceipt"].update(hostCrashReceipt={"status": "FAIL", "cleanup": False}))):
                with self.subTest(name=name):
                    failed = copy.deepcopy(result); change(failed)
                    self.assertFalse(cleanup_gate(failed, directory)["confirmed"])
            ledger = directory / "product/profile/Nearpane/stage-visibility-v1.json"
            ledger.write_text(json.dumps({"version": 1, "owned": [], "releases": [{"restored": False}]}))
            self.assertFalse(cleanup_gate(result, directory)["confirmed"])

    def test_orchestrator_stops_before_second_native_run_on_cleanup_failure(self):
        self.run_collect(failed_cleanup=True)

    def test_orchestrator_keeps_later_failures_and_actual_per_run_revisions(self):
        self.run_collect(failed_cleanup=False)

    def run_collect(self, failed_cleanup):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            archive = output / "archive.a"; archive.write_bytes(b"common external controller")
            bundles = {label: {"app": str(output / (label + ".app")), "revision": label.lower() * 40} for label in "AB"}
            called = []
            def execute(directory, env, actual_archive, app, iterations, revision, host_sampling):
                called.append(revision)
                self.assertFalse(host_sampling)
                self.assertEqual(actual_archive, archive)
                self.assertEqual(app, Path(bundles["A" if revision == "a" * 40 else "B"]["app"]))
                result = result_receipt()
                result["productReceipt"]["cleanup"] = not failed_cleanup
                write_native_result(directory, result)
                return result
            with patch("compare.host_identity", return_value={"boot": "same"}), \
                    patch("compare.bundle_identity", side_effect=lambda app, revision: bundles[revision[0].upper()]), \
                    patch("compare.runtime_checks", side_effect=execute):
                report = collect(output, {}, archive, bundles, "ABBA", 1, {"boot": "same"})
            self.assertEqual(called, ["a" * 40] if failed_cleanup else [c.lower() * 40 for c in "ABBA"])
            self.assertTrue(all(r["productStatus"] == "FAIL" for r in report["runs"]))
            self.assertTrue(all(r["originalOverall"] == "INCOMPLETE" for r in report["runs"]))
            self.assertEqual(report["comparison"]["status"], "INCOMPLETE" if failed_cleanup else "COMPARABLE")
            self.assertFalse(report["qualificationGranted"])
            if failed_cleanup: self.assertEqual(report["stoppedReason"], "cleanupUnconfirmed")


if __name__ == "__main__":
    unittest.main()
