import copy
import gzip
import json
import subprocess
import sys
import tempfile
import unittest
import uuid
from pathlib import Path

from rapid_takeover import first_window_change_proof, native_write_proof, overlap_proof, takeover_proof


class RapidNativeWriteTests(unittest.TestCase):
    def setUp(self):
        originals = [dict(pid=10+i, birth=100+i, window=20+i, group=f"group{i}") for i in range(3)]
        choices = [dict(group=f"group{i}", job=f"job{i}", epoch=7, inputUptime=10+i,
                        accepted=10+i+.01, dequeued=10+i+.1, finished=11+i+.1,
                        precedingJob=f"job{i-1}" if i else None) for i in range(3)]
        self.product = dict(actualR4Inputs=3, rapidSelection=dict(epoch=7, originalBindings=originals, choices=choices),
                            events=[dict(phase="R4AccessibilityButton", route="externalAXPress", selection=c["job"],
                                         inputUptime=c["inputUptime"], group=c["group"], window=o["window"])
                                    for c, o in zip(choices, originals)])
        self.enrolled = [dict(pid=o["pid"], birth=o["birth"], number=o["window"]) for o in originals]
        request = dict(event="spacesHostLifecycle", operation=3, intent="native-intent", epoch=1,
                       requestStartUptime=10.2)
        self.rows = [dict(request, phase="worker-request-enter", uptime=10.21),
                     dict(request, phase="worker-request-exit", uptime=10.3, status=0, flags=174,
                          terminalReceipt=True, step="complete", cancelled=False)]

    def observe(self, rows=None):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "product.stderr.log"
            path.write_text("ignored non-JSON\n" + "\n".join(json.dumps(r) for r in (self.rows if rows is None else rows)))
            return native_write_proof(self.product, self.enrolled, path)

    def test_completed_bound_hide_or_show_proves_transaction_write_only(self):
        for operation, flags in ((3, 174), (4, 45)):
            for row in self.rows:
                row["operation"] = operation
            self.rows[1]["flags"] = flags
            proof = self.observe()
            self.assertEqual(proof["nativeWriteBeforeInput"], "OBSERVED")
            self.assertEqual(proof["ordinaryWriterInFlightAfterWrite"], "NOT_PROVEN")
            self.assertEqual(proof["zeroWriteBeforeInput"], "NOT_PROVEN")
            self.assertEqual(proof["evidence"][0]["nextJob"], "job1")

    def test_unpaired_failed_canary_restore_or_late_request_is_not_write_proof(self):
        for defect in ("unpaired", "failed", "canary", "restore", "missingFlags", "cancelled", "late", "beforeJob"):
            rows = copy.deepcopy(self.rows)
            if defect == "unpaired": rows.pop(0)
            elif defect == "failed": rows[1]["status"] = 1
            elif defect in ("canary", "restore"):
                for row in rows: row["operation"] = 8 if defect == "canary" else 5
            elif defect == "missingFlags": rows[1]["flags"] = 2
            elif defect == "cancelled": rows[1]["cancelled"] = True
            elif defect == "late": rows[1]["uptime"] = 11.05
            else:
                for row in rows: row["requestStartUptime"] = 10
            with self.subTest(defect=defect):
                self.assertEqual(self.observe(rows)["nativeWriteBeforeInput"], "NOT_PROVEN")

    def test_request_progress_preserves_its_enter_until_the_real_exit(self):
        progress = [dict(self.rows[0], phase="worker-request-submit-started", uptime=10.22),
                    dict(self.rows[0], phase="worker-request-poll-started", uptime=10.23)]
        rows = [self.rows[0], *progress, self.rows[1]]
        proof = self.observe(rows)
        self.assertEqual(proof["nativeWriteBeforeInput"], "OBSERVED")
        self.assertEqual(len(proof["evidence"]), 1)
        self.assertEqual(proof["evidence"][0]["writeReturned"], 10.3)
        # An actual failed exit consumes that attempt; a duplicate later exit
        # cannot borrow the original enter and manufacture a successful write.
        failed = dict(self.rows[1], status=1)
        self.assertEqual(self.observe([*rows[:-1], failed, self.rows[1]])["nativeWriteBeforeInput"], "NOT_PROVEN")

    def test_actual_input_and_original_binding_must_match_old_running_job(self):
        for defect in ("otherPredecessor", "notOverlapping", "otherEpoch", "noActualPress", "otherBirth"):
            product = copy.deepcopy(self.product)
            if defect == "otherPredecessor": self.product["rapidSelection"]["choices"][1]["precedingJob"] = "other"
            elif defect == "notOverlapping": self.product["rapidSelection"]["choices"][0]["finished"] = 10.9
            elif defect == "otherEpoch": self.product["rapidSelection"]["choices"][1]["epoch"] = 9
            elif defect == "noActualPress": self.product["events"][1]["route"] = "directEngine"
            else: self.product["rapidSelection"]["originalBindings"][0]["birth"] += 1
            with self.subTest(defect=defect):
                self.assertEqual(self.observe()["nativeWriteBeforeInput"], "NOT_PROVEN")
            self.product = product

    def test_only_real_focus_setter_inside_still_running_writer_proves_that_case(self):
        focus = dict(event="stageCurrentWindowFocus", pid=10, birth=100, window=20, requiresRaise=True,
                     began=10.2, uptime=11.05, completed=False,
                     setters=[dict(action="raise", executed=True, returned=True, axError=0, began=10.25, uptime=10.3)])
        proof = self.observe([focus])
        self.assertEqual(proof["ordinaryWriterInFlightAfterWrite"], "OBSERVED")
        for defect in ("endedBeforeInput", "otherBirth", "coldFocus", "noSetter", "failedSetter"):
            row = copy.deepcopy(focus)
            if defect == "endedBeforeInput": row["uptime"] = 10.5
            elif defect == "otherBirth": row["birth"] += 1
            elif defect == "coldFocus": row["requiresRaise"] = False
            elif defect == "noSetter": row["setters"] = []
            else: row["setters"][0]["axError"] = -25204
            with self.subTest(defect=defect):
                observed = self.observe([row])
                self.assertEqual(observed["ordinaryWriterInFlightAfterWrite"], "NOT_PROVEN")
                self.assertEqual(observed["nativeWriteBeforeInput"], "OBSERVED" if defect == "endedBeforeInput" else "NOT_PROVEN")

    def test_missing_trace_is_not_zero_write_and_duplicate_events_are_bounded(self):
        self.assertEqual(self.observe([])["zeroWriteBeforeInput"], "NOT_PROVEN")
        self.assertEqual(len(self.observe(self.rows * 30)["evidence"]), 1)

    def test_external_first_change_precedes_second_input_and_keeps_all_original_identities(self):
        self.product["nonce"] = "original-run"
        before = [dict(r, home=12, space=12, spaceContainsWindow=True, homeContainsWindow=True,
                       onScreen=True, frame=[20, 30, 250, 202]) for r in self.enrolled]
        after = copy.deepcopy(before)
        after[1].update(space=15, homeContainsWindow=False, onScreen=False)
        receipt = dict(nonce="original-run", status="ISSUED", issued=True, axError=0, inputUptime=10,
                       firstWindowChange=dict(status="OBSERVED", observedUptime=10.5, deadlineUptime=12.5,
                           waitedForProductSettlement=False, before=before, after=after, changedWindows=[21]))
        engine = dict(enrolledWindows=self.enrolled, ordinaryHome=12)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "r4-press-first.result.json"
            for defect in (None, "noChange", "late", "otherBirth", "reverseMissing", "missingOriginal", "wrongPress", "settled",
                           "integerMembership", "integerVisibility"):
                row = copy.deepcopy(receipt)
                proof = row["firstWindowChange"]
                if defect == "noChange": proof["after"] = copy.deepcopy(before)
                elif defect == "late": proof["observedUptime"] = 11.01
                elif defect == "otherBirth": proof["after"][0]["birth"] += 1
                elif defect == "reverseMissing": proof["after"][1]["spaceContainsWindow"] = False
                elif defect == "missingOriginal": proof["after"].pop()
                elif defect == "wrongPress": row["inputUptime"] = 11
                elif defect == "settled": proof["waitedForProductSettlement"] = True
                elif defect in ("integerMembership", "integerVisibility"):
                    key = "homeContainsWindow" if defect == "integerMembership" else "onScreen"
                    proof["before"][0][key], proof["after"][1][key] = 1, 0
                path.write_text(json.dumps(row))
                with self.subTest(defect=defect):
                    self.assertEqual(first_window_change_proof(self.product, engine, Path(directory))["status"],
                                     "OBSERVED" if defect is None else "NOT_PROVEN")


class RapidTakeoverTests(unittest.TestCase):
    def setUp(self):
        archived = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage/rapid-selection-46406981053"
        self.product = json.loads(gzip.decompress((archived / "runtime-product-product-result.json.gz").read_bytes()))
        self.engine = json.loads((archived / "runtime-engine-result.json").read_bytes())
        self.initial = self.product["rapidSelection"]["originalBindings"]
        self.enrolled = self.engine["enrolledWindows"]

    def test_replays_two_real_overlaps_and_rejects_wrong_pending_focus_or_timestamps(self):
        overlap = overlap_proof(self.product, self.enrolled)
        self.assertTrue(overlap["confirmed"])
        self.assertEqual([round(ms, 3) for ms in overlap["overlapMS"]], [99.611, 627.363])
        for defect in ("sequential", "wrongPending", "wrongFocus", "wrongActiveMember", "duplicateRead"):
            product = copy.deepcopy(self.product)
            choices = product["rapidSelection"]["choices"]
            if defect == "sequential":
                choices[0]["activityEnded"] = choices[1]["accepted"]
            elif defect == "wrongPending":
                choices[0]["pendingAfterCompletion"] = choices[0]["request"]
            elif defect == "wrongFocus":
                for e in product["events"]:
                    if e["phase"] == "rapidSelectionFinalPhysicalPoll":
                        e["focus"]["focusedWindow"] = self.initial[0]["window"]
            elif defect == "wrongActiveMember":
                next(e for e in product["events"] if e["phase"] == "R4SelectionSettled")["selectedMember"] = self.initial[0]["member"]
            else:
                reads = next(e for e in product["events"] if e["phase"] == "rapidSelectionFinalFocus")["observations"]
                reads[1] = reads[0]
            with self.subTest(defect=defect):
                self.assertFalse(overlap_proof(product, self.enrolled)["confirmed"])

    def test_takeover_join_requires_prior_owner_and_same_worker_home_and_non_shutdown_transition(self):
        original = self.initial[-1]
        generation = str(uuid.uuid4()).upper()
        self.product.update(hostPID=234, hostBirth=567)  # Synthetic worker/Host join only.
        home = self.engine["ordinaryHome"]
        end = overlap_proof(self.product, self.enrolled)["finalReadEnd"]
        rows = [dict(pid=w["pid"], number=w["number"], onScreen=False, framePreserved=True, space=home, home=home)
                for w in self.enrolled if w["number"] != original["window"]]
        self.product["rapidTakeover"] = dict({k:original[k] for k in ("pid","birth","window")}, ownerGeneration=generation,
            requested=end+1, entryObserved=end+2, returnRequested=end+6, ended=end+7,
            entryIssued=True, entryAcknowledged=True, returnAcknowledged=True, yielded=True, returnedFromFullscreen=True,
            home=home, fullscreen=home+1, homeDuringFullscreen=[dict(readStart=end+2,readEnd=end+3,windows=rows),
                                                                  dict(readStart=end+4,readEnd=end+5,windows=rows)])
        event = dict(event="independentStageProduct", phase="host-system-takeover", generation=generation,
                     terminationOwnsLane=False, uptime=end+2)
        worker = dict(path=f"profile/spaces-lifecycle-{generation.lower()}.json", hostPID=self.product["hostPID"],
                      hostBirth=self.product["hostBirth"])
        with tempfile.TemporaryDirectory() as sandbox:
            path = Path(sandbox) / "product.stderr.log"
            for defect in (None, "lateTakeover", "wrongGeneration", "shutdown", "missingReturn",
                           "otherHost", "wrongCompanion", "wrongReceiver"):
                product = copy.deepcopy(self.product)
                row, w = event.copy(), worker.copy()
                if defect == "lateTakeover": row["uptime"] = end+8
                if defect == "wrongGeneration": row["generation"] = str(uuid.uuid4())
                if defect == "shutdown": row["terminationOwnsLane"] = True
                if defect == "otherHost": w["hostBirth"] += 1
                if defect == "wrongCompanion": product["rapidTakeover"]["homeDuringFullscreen"][0]["windows"][0]["onScreen"] = True
                if defect == "wrongReceiver": product["rapidTakeover"]["window"] = self.initial[0]["window"]
                path.write_text(json.dumps(row)+"\n")
                observed = takeover_proof(product,self.engine,path,{"matchingHostWorkers":[w],"ledgers":["test-ledger"],"confirmed": defect != "missingReturn"})
                with self.subTest(defect=defect):
                    self.assertEqual(observed["confirmed"],defect is None)


class NativeFullscreenControlTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "darwin", "requires the real AppKit fixture serializer")
    def test_original_owner_serializes_both_style_mask_values_as_json_booleans(self):
        source = r'''#define main fixture_app_main
#include "fixture.m"
#undef main
int main(void) {
    @autoreleasepool {
        NSArray *values=@[fixtureFullscreenFlag(0),fixtureFullscreenFlag(NSWindowStyleMaskFullScreen)];
        NSData *json=[NSJSONSerialization dataWithJSONObject:values options:0 error:NULL];
        fwrite(json.bytes,1,json.length,stdout);
        return 0;
    }
}
'''
        with tempfile.TemporaryDirectory() as tmp:
            binary = Path(tmp) / "flag"
            subprocess.run(["xcrun", "clang", "-I", str(Path(__file__).parent), "-x", "objective-c", "-fobjc-arc",
                            "-", "-framework", "AppKit", "-framework", "QuartzCore", "-framework", "CoreGraphics",
                            "-framework", "Foundation", "-framework", "Security", "-o", str(binary)], input=source, text=True, check=True)
            self.assertEqual(subprocess.check_output([binary]), b"[false,true]")

    def test_global_duplicate_is_distinct_from_window_forward_and_raw_return(self):
        from rapid_takeover import native_fullscreen_control
        target = dict(pid=11, birth=12, number=13)
        home = dict(start=0, end=0.1, ownerFullscreen=False, current=2, currentType=0, currentCount=1,
                    cgPID=11, cgBirth=12, cgVisible=1, windowForward=[2], currentReverse=[13], **{"global": [2, 1]}, closingGlobal=[2, 1])
        full = dict(home, ownerFullscreen=True, current=3, currentType=4, windowForward=[3], **{"global": [3, 3, 2, 1]})
        proof = dict(pid=11, birth=12, window=13, home=2, originalInventory=[1, 2], before=home, afterExit=dict(home, start=4, end=5),
                     entryRequests=1, exitRequests=1, entryAcknowledged=True, exitAcknowledged=True, observed=True, windowsReturned=True,
                     entrySamples=[dict(full, start=1, end=1.2), dict(full, start=2, end=2.2)])
        for mutation in ("none", "rawRemainder", "mixedForward", "wrongOwner", "duplicateRead"):
            p = copy.deepcopy(proof)
            if mutation == "rawRemainder":
                p["afterExit"]["closingGlobal"].append(20)
            elif mutation == "mixedForward":
                p["entrySamples"][1]["windowForward"] = [3, 20]
            elif mutation == "wrongOwner":
                p["entrySamples"][1]["cgBirth"] += 1
            elif mutation == "duplicateRead":
                p["entrySamples"][1] = p["entrySamples"][0]
            r = native_fullscreen_control(p, [1, 2], [{}, {}, target])
            with self.subTest(mutation):
                self.assertEqual(r["confirmed"], mutation == "none")
                if mutation == "none":
                    self.assertEqual([(s["globalOccurrences"], s["windowForward"]) for s in r["fullscreenReads"]], [(2, [3]), (2, [3])])


class CursorInspectionTests(unittest.TestCase):
    def test_both_original_returns_must_identify_only_the_same_two_system_occupants(self):
        from rapid_takeover import cursor_inspection_request
        directory = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage/rapid-takeover-46511337501"
        engine = json.loads((directory / "runtime-engine-result.json").read_bytes())
        reports = [json.loads((directory / path).read_bytes()) for path in (
            "runtime-product-rapid-home-and-worker-exit-0.json", "runtime-product-rapid-original-home.json")]
        worker = reports[0]["observations"][0]["worker"]
        for change in (None, "extraMissing", "anotherOccupant", "unknownSigner", "sameRead", "workerLive", "windowNotHome"):
            trial = copy.deepcopy(reports)
            details = trial[1]["unmatchedInventoryDiagnostic"]["extraDetails"][0]
            if change == "extraMissing":
                trial[1]["unmatchedInventoryDiagnostic"]["closing"].pop()
            elif change == "anotherOccupant":
                details["closingOccupants"][1] += 1
            elif change == "unknownSigner":
                details["owners"][0]["appleAnchorResult"] = -1
            elif change == "sameRead":
                trial[1]["observations"][0]["uptime"] = trial[0]["observations"][0]["uptime"]
            elif change == "workerLive":
                trial[0]["observations"][0]["worker"]["originalIdentityGone"] = False
            elif change == "windowNotHome":
                trial[1]["observations"][0]["windows"][1]["verified"] = False
            with self.subTest(change=change):
                seed = cursor_inspection_request(engine, worker, trial)
                if change is None:
                    self.assertEqual((seed["windows"], seed["pid"], seed["extra"]), ([81, 82], 167, 20))
                else:
                    self.assertIsNone(seed)


if __name__ == "__main__":
    unittest.main()
