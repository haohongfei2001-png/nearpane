import gzip
import json
import unittest
from copy import deepcopy
from pathlib import Path

from run import retained_responder_observed


class RetainedResponderTests(unittest.TestCase):
    def setUp(self):
        directory = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage"
        archive = directory / "yellow-focus-46435965261/parked/runtime-parked-owner-sealed-input.json.gz"
        self.seal = json.loads(gzip.decompress(archive.read_bytes()))
        self.base = dict(self.seal["originalExperiment"], originalReturnConfirmed=True)
        self.source = self.base["source"]
        t, window = self.seal["sealed"], self.base["target"]
        self.arm = dict(source=self.source, observed=True, setAttempts=1, writeResult=0,
                        originalReturnConfirmed=True, usedForRetirement=False, priorSealed=t,
                        writeStart=t+.1, deadline=t+3, outcome="hiddenOriginalStillReceivesAfterResponderWrite",
                        before=dict(currentIsRetainedResponder=True, containerIsOriginal=True, containingNumber=window,
                                    originalResponder=dict(role="AXTextField", settable=True, boolean=True, supportsFocused=True)),
                        after=[dict(sample=dict(complete=True, end=t+x)) for x in (.2, .3)],
                        afterWriteRouting=dict(sent=True, verified=True, timestamp=t+.4, appDeliveries=1,
                                               receiverWindows=[window], appUnassignedDeliveries=0))

    def check(self, arm=None, base=None, seal=None, source=None):
        return retained_responder_observed(arm or self.arm, base or self.base, seal or self.seal,
                                          self.seal["nonce"], source or self.source)

    def test_original_input_is_sealed_and_cannot_qualify_another_source(self):
        self.assertTrue(self.check())
        self.assertFalse(self.check(source="originalMinimizedHome"))
        self.assertFalse(self.check(seal=dict(self.seal, nonce="different")))
        self.assertFalse(self.check(base=dict(self.base, expectedParking=self.base["originalHome"])))
        self.assertFalse(self.check(base=dict(self.base, originalReturnConfirmed=False)))
        self.assertFalse(self.check(arm=dict(self.arm, usedForRetirement=True)))

    def test_setter_requires_original_field_and_two_distinct_in_budget_samples(self):
        for changes in (dict(currentIsRetainedResponder=False), dict(containerIsOriginal=False), dict(containingNumber=1)):
            self.assertFalse(self.check(arm=dict(self.arm, before=dict(self.arm["before"], **changes))))
        for changes in (dict(setAttempts=2), dict(after=self.arm["after"][:1]), dict(after=self.arm["after"][:1]*2),
                        dict(writeResult=None), dict(deadline=self.arm["afterWriteRouting"]["timestamp"])):
            self.assertFalse(self.check(arm=dict(self.arm, **changes)))

    def test_unassigned_delivery_requires_returned_window_positive(self):
        arm = deepcopy(self.arm)
        arm["outcome"] = "originalAppReceivedWithoutWindowAfterResponderWrite"
        arm["afterWriteRouting"].update(receiverWindows=[], appUnassignedDeliveries=1)
        self.assertFalse(self.check(arm=arm))
        arm["returnedWindowPositive"] = deepcopy(self.arm["afterWriteRouting"])
        self.assertTrue(self.check(arm=arm))
        arm["returnedWindowPositive"]["receiverWindows"] = []
        self.assertFalse(self.check(arm=arm))


if __name__ == "__main__":
    unittest.main()
