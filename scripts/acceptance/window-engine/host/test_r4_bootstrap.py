import copy
import unittest
import uuid

from r4_bootstrap import observed_cycle


class FirstSessionReceiptTests(unittest.TestCase):
    def setUp(self):
        self.target = dict(home=4, fixturePID=218, fixtureBirth=9726151, targetWindow=17, frame=[8, 12, 260, 180])
        phases = ["before", "beforeHide", "parked", "parked", "returned", "returned", "afterRelease", "afterRelease"]
        ops = ["launch", "hide", "parkedRead", "parkedRead", "show", "returnedRead", "returnedRead"]
        rows = [dict(phase=phase, pid=218, birth=9726151, window=17, nativeID=9 if phase == "parked" else 4,
                     reverse=[9 if phase == "parked" else 4], forwardHits=1, onActiveSpace=phase != "parked") for phase in phases]
        receipts = [dict(operation=name, intent=str(uuid.uuid4()), status=0, epoch=1,
                         nativeID=9 if name in ("hide", "parkedRead") else 4, frame=[8, 12, 260, 180],
                         flags=(2 if name == "parkedRead" else 1) | 4 | 8 | 32) for name in ops]
        self.raw = dict(observations=rows, receipts=receipts, hiddenSpace=9, workerTerminalObserved=True, safeToRollback=True)

    def test_raw_identity_membership_geometry_and_epoch(self):
        self.assertTrue(observed_cycle(self.raw, self.target))
        for key, field, value in [("observations", "birth", 98), ("observations", "reverse", [9, 4]),
                                  ("observations", "onActiveSpace", True), ("receipts", "nativeID", 4),
                                  ("receipts", "frame", [8, 12, 30, 12]), ("receipts", "epoch", 2),
                                  ("receipts", "flags", 8)]:
            with self.subTest(key=key, field=field):
                wrong = copy.deepcopy(self.raw)
                wrong[key][2][field] = value
                self.assertFalse(observed_cycle(wrong, self.target))

    def test_two_distinct_readbacks_original_restore_and_exit(self):
        for field in ("workerTerminalObserved", "safeToRollback"):
            self.assertFalse(observed_cycle(dict(self.raw, **{field: False}), self.target))
        wrong = copy.deepcopy(self.raw)
        wrong["observations"].pop()
        self.assertFalse(observed_cycle(wrong, self.target))
        wrong = copy.deepcopy(self.raw)
        wrong["receipts"][3]["intent"] = wrong["receipts"][2]["intent"]
        self.assertFalse(observed_cycle(wrong, self.target))
