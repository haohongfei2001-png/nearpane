import copy
import gzip
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
import zipfile

import r4_native_runtime_evidence as gate

ARCHIVE = Path(__file__).resolve().parents[1] / "engineering/verification/independent-stage"


def raw(path):
    return json.loads(gzip.decompress(path.read_bytes()) if path.suffix == ".gz" else path.read_bytes())


class NativeReleaseGateTests(unittest.TestCase):
    def test_home_return_binds_managed_navigation_without_rewriting_raw_inventory(self):
        topology = [{"display":"display", "spaces":[{"id":7,"kind":0,"current":1,"uuid":"home"}]}]
        enrolled = [dict(pid=pid,birth=pid+100,number=number,frame=[0,31,400,300],executable=f"/fixture/{pid}")
                    for pid,number in ((20,53),(20,55),(30,56))]
        rows = [dict(pid=r["pid"],birth=r["birth"],number=r["number"],verified=True,identityMatches=True,
                     geometryPreserved=True,expectedFrame=r["frame"],observedFrame=r["frame"],spaceContainsWindow=True,
                     windowSpaceCount=1,onScreen=1,windowSpace=7,expectedSpace=7) for r in enrolled]
        sample = dict(verified=True,hostUnchanged=True,originalInventoryRestored=False,observedSpaceInventory=[7,99],
                      originalManagedTopologyRestored=True,managedBefore=topology,managedAfter=topology,windows=rows)
        engine = dict(originalSpaceInventory=[7],originalManagedDesktopTopology=topology,ordinaryHome=7,enrolledWindows=enrolled)
        request = dict(nonce="original",windows=enrolled,originalSpaceInventory=[7],originalManagedDesktopTopology=topology)
        receipt = dict(nonce="original",mode="home",windowWrites=0,cleanup=True,status="INDEPENDENT_READBACK_PASS",
                       observations=[dict(copy.deepcopy(sample),uptime=t) for t in (1,2)])
        run = SimpleNamespace(engine=engine,nonce="original",originals={gate.identity(r) for r in enrolled},
                              read=lambda name: request if name.endswith("-config.json") else receipt)
        gate.Runtime.check_home(run,"return")
        self.assertFalse(receipt["observations"][0]["originalInventoryRestored"])
        for row,key,value in ((request,"originalManagedDesktopTopology",[]),
                              (receipt["observations"][0],"managedAfter",[]),
                              (receipt["observations"][0],"originalInventoryRestored",True)):
            previous = row[key]
            with self.subTest(key=key):
                row[key] = value
                with self.assertRaises(ValueError):
                    gate.Runtime.check_home(run,"return")
                row[key] = previous

    def test_actual_failed_last_window_does_not_become_a_successful_ticket(self):
        archive = ARCHIVE / "last-visible-yellow-46520392636/raw-evidence.zip"
        with zipfile.ZipFile(archive) as stored, TemporaryDirectory() as temp:
            product = json.loads(stored.read("runtime/product/product-result.json"))
            trace = Path(temp) / "product.stderr.log"
            trace.write_bytes(stored.read("runtime/product.stderr.log"))
            self.assertFalse(gate.last_visible_yellow.ticket_proof(product, trace)["confirmed"])
            with self.assertRaisesRegex(ValueError, "Original native notice"):
                gate.last_window(SimpleNamespace(product=product, trace=trace))

    def test_real_last_window_signed_finder_read_and_matching_restore(self):
        archive = ARCHIVE / "last-visible-yellow-46524580801/raw-evidence.zip"
        with zipfile.ZipFile(archive) as stored, TemporaryDirectory() as temp:
            product = json.loads(stored.read("runtime/product/product-result.json"))
            summary = json.loads(stored.read("runtime/summary.json"))
            trace = Path(temp) / "product.stderr.log"
            trace.write_bytes(stored.read("runtime/product.stderr.log"))
            proof = product["lastVisibleYellow"]
            run = SimpleNamespace(product=product, trace=trace,
                originals={(r["pid"], r["birth"], r["window"]) for r in proof["enrolled"]},
                worker=summary["productReceipt"]["originalProfileReturn"]["matchingHostWorkers"][0])
            gate.last_window(run)
            ends = gate.last_visible_yellow.ticket_proof(product, trace)["independentPostEnds"]
            sample = next(r for r in proof["samples"] if r["end"] == ends[0])
            sample["ownerContextOpen"]["ownerFocusAXError"] = -25201
            with self.assertRaisesRegex(ValueError, "unknown"):
                gate.last_window(run)
            sample["ownerContextOpen"]["ownerFocusAXError"] = -25212
            for row in product["events"]:
                if row.get("phase") == "R4PhysicalPoll" and row.get("step") == "yellowButtonRestore":
                    row["observation"]["focus"]["focusedWindow"] = proof["enrolled"][1]["window"]
            with self.assertRaisesRegex(ValueError, "Restored original focus"):
                gate.last_window(run)

    def test_original_deadline_cannot_be_extended(self):
        path = ARCHIVE / "mixed-selection-46506178237/product-product-result.json.gz"
        product = raw(path)
        gate.check_physical_deadlines(product)
        press = next(e for e in product["events"] if e["phase"] == "R4AccessibilityButton")
        press["physicalDeadlineUptime"] += 8
        with self.assertRaisesRegex(ValueError, "deadline"):
            gate.check_physical_deadlines(product)

    def test_actual_rapid_queue_and_missing_original_trace(self):
        path = ARCHIVE / "rapid-takeover-46517636592/runtime"
        product = raw(path / "product/product-result.json.gz")
        profile = raw(path / "summary.json.gz")["productReceipt"]["originalProfileReturn"]
        with TemporaryDirectory() as temp:
            trace = Path(temp) / "product.stderr.log"
            original = gzip.decompress((path / "product.stderr.log.gz").read_bytes())
            trace.write_bytes(original)
            run = SimpleNamespace(product=product, engine=raw(path / "engine-result.json"), trace=trace, profile=profile)
            waits = gate.rapid_queue(run)
            self.assertEqual(len(waits), 3)
            self.assertGreater(waits[1], 0)
            trace.write_bytes(b"\n".join(line for line in original.splitlines() if b'"navigation-dequeue"' not in line))
            with self.assertRaisesRegex(ValueError, "navigation phase"):
                gate.rapid_queue(run)

    def test_actual_positive_f18_and_ambiguous_or_unassigned_receivers(self):
        data = raw(ARCHIVE / "target-sibling-45150b0d/receipt.json")
        key = data["siblingInput"]
        first, second = data["windows"]
        pid, birth = data["fixtureOwner"]["pid"], data["fixtureOwner"]["birth"]
        originals = {(pid, birth, first), (pid, birth, second)}
        nonce = raw(ARCHIVE / "target-sibling-45150b0d/independent-home.json")["nonce"]
        source = dict(beforeYellow=data["fixtureOwner"], a0=first, a1=second, hiddenSpace=key["before"]["a0Spaces"][0],
                      siblingInput=key)
        gate.check_keyboard_counts(source, nonce, originals, key["before"]["start"])
        for field, value in (("a0Count", 1), ("a1Count", 0), ("unassignedCount", 1), ("marker", 0)):
            with self.subTest(field=field):
                wrong = copy.deepcopy(source)
                wrong["siblingInput"]["after"]["fixture"][field] = value
                with self.assertRaises(ValueError):
                    gate.check_keyboard_counts(wrong, nonce, originals, key["before"]["start"])
        with self.assertRaises(ValueError):
            gate.check_keyboard_counts(source, nonce, originals, key["posted"])

    def test_unindexed_source_and_pass_wrapper_fail(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "summary.json").write_text('{"status":"PASS"}')
            with self.assertRaisesRegex(ValueError, "Missing indexed"):
                gate.Runtime("lastVisibleYellow", "summary.json", root, {"summary.json"}, {}, None)
            facts = {k: {"raw": "summary.json"} for k in ("nativeYellow", "sameMemberRestored", "windowsReturned")}
            facts["windowsReturned"] = {"raw": "another/summary.json"}
            with self.assertRaisesRegex(ValueError, "different sessions"):
                gate.verify_runtime_evidence(gate.YELLOW, {"observations": facts}, root, set(), {}, None)

    def test_engineering_run_is_rejected_even_with_real_takeover(self):
        path = ARCHIVE / "rapid-takeover-46517636592/runtime"
        names = ("summary.json", "product/product-result.json", "engine-result.json", "product/config.json", "product.json")
        with TemporaryDirectory() as temp:
            root = Path(temp)
            for name in names:
                original = path / name
                dest = root / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(original.read_bytes() if original.is_file() else gzip.decompress(original.with_suffix(".json.gz").read_bytes()))
            with self.assertRaisesRegex(ValueError, "target OS"):
                gate.Runtime("rapidTakeover", "summary.json", root, set(names), {}, None)

    def test_uncaptured_presentation_not_replaced_by_model_time(self):
        sample = {name: {"durationMS": 1.0} for name in gate.TIMING.values()}
        source = {"status": "OBSERVATIONS_RECORDED", "samples": [
            {"kind": kind, "metrics": copy.deepcopy(sample)} for kind in ("singleton", "pair", "member")]}
        self.assertEqual(gate.measured_values(source, [0, 2, 3])["actualInputQueueMS"], [1, 1, 1, 0, 2, 3])
        source["samples"][0]["metrics"]["feedbackPresented"]["durationMS"] = None
        with self.assertRaisesRegex(ValueError, "actually presented"):
            gate.measured_values(source, [0, 2, 3])


if __name__ == "__main__":
    unittest.main()
