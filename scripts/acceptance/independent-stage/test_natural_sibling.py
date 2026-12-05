import copy
import json
from pathlib import Path
import tempfile
import unittest

from natural_sibling import ticket_proof, worker_focus_proof


class NaturalSiblingTicketTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.log = Path(self.directory.name) / "host.log"
        base = {"event": "spacesHostLifecycle", "epoch": 1, "intent": "5ECA729A-4E62-42EE-985E-877D489DC005"}
        self.rows = [dict(base, phase="worker-request-enter", operation=14, uptime=11.001, requestStartUptime=11, timeoutMilliseconds=3000),
                     dict(base, phase="worker-request-exit", operation=14, uptime=11.4, terminalReceipt=True, flags=174, status=0, cancelled=False),
                     dict(base, phase="worker-request-enter", operation=2, uptime=11.41, requestStartUptime=11.41),
                     dict(base, phase="worker-request-exit", operation=2, uptime=11.45, terminalReceipt=True, flags=174, status=0, cancelled=False)]
        self.proof = {"yellowRequested": 10, "naturalReadEnd": 10.9, "hiddenSpace": 70, "heldMember": "a", "originalMember": "a",
                      "remainingGroup": "pair", "originalGroup": "pair", "heldGroup": "single", "remainingMember": "b",
                      "siblingMember": "b", "restoredByHeldGroupPress": True, "siblingInput": {"confirmed": True, "posted": 17},
                      "samples": [{"removedFromDock": True, "start": t, "end": t + 0.08, "fixture": {"uptime": t - 0.02},
                                   "a0Spaces": [70]} for t in (11.6, 11.8)]}

    def read(self, proof=None, rows=None):
        self.log.write_text("".join(json.dumps(r) + "\n" for r in (self.rows if rows is None else rows)))
        return ticket_proof({"naturalSibling": self.proof if proof is None else proof}, self.log)

    def test_one_original_ticket_and_distinct_post_receipts(self):
        self.assertTrue(self.read()["confirmed"])

    def test_reissued_hide_different_intent_and_failed_readback_are_rejected(self):
        for key, value in (("intent", "B96FE778-CF1F-4A14-B65B-F867B1C3FA87"), ("flags", 142), ("status", 3), ("cancelled", True)):
            with self.subTest(key=key):
                rows = copy.deepcopy(self.rows)
                rows[-1][key] = value
                self.assertFalse(self.read(rows=rows)["confirmed"])
        self.assertFalse(self.read(rows=self.rows + [self.rows[0]])["confirmed"])

    def test_moved_native_handoff_stale_duplicate_or_late_proofs_are_rejected(self):
        self.assertFalse(self.read(dict(self.proof, naturalReadEnd=11.1))["confirmed"])
        for change in ({"end": 14.1}, {"fixture": {"uptime": 11.58}}, {"a0Spaces": [71]}, {"removedFromDock": False}):
            proof = copy.deepcopy(self.proof)
            proof["samples"][1].update(change)
            self.assertFalse(self.read(proof)["confirmed"])
        self.assertFalse(self.read(dict(self.proof, restoredByHeldGroupPress=False))["confirmed"])

    def test_original_worker_reads_and_scoped_raise(self):
        identity = {"pid": 202, "birth": 5400, "original": 56, "sibling": 57}
        proof = {"naturalSibling": {"a0": 56, "a1": 57, "beforeYellow": identity}}
        def decision(items, change=None):
            rows = []
            for n, kind in enumerate(items):
                obs = dict(identity, uptime=11 + n * .01)
                if kind == "raise":
                    obs.update(event="spacesMinimizedSiblingRaise", axError=0)
                else:
                    receiver = kind == "sibling"
                    obs.update(event="spacesMinimizedSiblingFocus", frontPID=202, frontBirth=5400,
                               disposition=1 if receiver else 2, actualFocus=57 if receiver else 56)
                rows.append(obs)
            if change:
                rows[-1].update(change)
            self.log.write_text("".join(json.dumps(r) + "\n" for r in rows))
            return worker_focus_proof(proof, {"start": 11, "hideEnd": 11.8}, self.log)
        retained = ["sibling"] * 4
        repaired = ["sibling", "sibling", "original", "original", "raise", "sibling", "sibling"]
        self.assertEqual(decision(retained)["route"], "visibleSiblingRetained")
        self.assertEqual(decision(repaired)["route"], "originalVisibleSiblingRaisedOnce")
        for sequence in (repaired[:-1], repaired + ["raise"], repaired + ["original"], retained[:2],
                         retained[:2] + ["raise"] + retained[:2]):
            self.assertFalse(decision(sequence)["confirmed"])
        for change in ({"uptime": 11.9}, {"pid": 201}, {"frontBirth": 5401}, {"actualFocus": 56}, {"uptime": 10.9}):
            self.assertFalse(decision(repaired, change)["confirmed"])


if __name__ == "__main__":
    unittest.main()
