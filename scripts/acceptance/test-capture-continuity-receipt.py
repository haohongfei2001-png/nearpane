#!/usr/bin/env python3
"""Only synthetic receipt controls; this never runs the native capture driver."""
import runpy
import unittest
from pathlib import Path

validate = runpy.run_path(str(Path(__file__).with_name("experience-v24.py")))["validate_capture_continuity"]
REVISION = "fixture"


def observed():
    origin = [66, 42]
    offsets = [(24,20),(32,24),(40,28),(48,32),(56,36),(67,40),(78,45),(92,52),
               (106,60),(95,55),(82,47),(70,40),(55,32),(38,25),(20,14),
               (-16,-12),(-24,-17),(-34,-23),(-44,-28),(-32,-22),(-20,-12),(20,14),(54,36),(104,68)]
    value = {"status": "OBSERVED", "sourceCommit": REVISION,
             "source": {"kind": "desktopIndependentWindow", "wholeDisplay": False, "rawColorPixelsSaved": False,
                        "windowID": 5, "ownerPID": 2, "pixelScale": 1, "screenROI": [0,0,200,128], "appKitFrame": "fixture",
                        "panelClass": "InteractiveScreenshotSelectionPanel", "viewClass": "InteractiveScreenshotSelectionView"},
             "hostedCover": {"level": 101, "windowID": 4}, "postedEvents": 25, "receivedEvents": 25,
             "preflight": {"attempts": 4, "waitMS": 80, "qualified": True, "consecutiveStrictProofs": 2,
                           "firstDenial": {"reason": "stack-proof-rejected"}, "lastDenial": {"reason": "stack-proof-rejected"}},
             "cancelConfirmed": True, "originalsUnchanged": True, "leftButtonReleased": True,
             "frameOverflow": False, "measurementEndTime": 100.95, "cancelRequestedTime": 101.0}
    frames, events = [], []
    value["baselineFrame"] = dict(completeAlpha=True, outside=[43]*4, lowCount=0,
                                  presentation=99.9, received=99.91, alphaSHA256="a"*64)
    for i, (dx, dy) in enumerate([(0,0)]+offsets):
        t = 100+.025*i+(.12 if i>=10 else 0)
        kind = 1 if i == 0 else 6
        p = [origin[0]+dx, origin[1]+dy]
        target = [min(origin[0],p[0]),128-max(origin[1],p[1]),max(origin[0],p[0]),128-min(origin[1],p[1])]
        events.extend([dict(kind="posted", type=kind, time=t-.002, point=p, expectedPixels=target, windowID=5, overlayFrame="fixture"),
                       dict(kind="received", type=kind, time=t, point=p, windowID=5, overlayFrame="fixture", proofAfterTime=t+.001)])
        if i:
            frames.append(dict(completeAlpha=True, presentation=t+.008, received=t+.01, outside=[43]*4,
                               lowCount=360, lowBounds=target, interior=[3]*9, alphaSHA256="b"*64))
    value.update(innerCalibrationFrame=frames[0], frames=frames, dragEvents=events)
    return value


class SelectorReceiptTests(unittest.TestCase):
    def test_complete_observation(self):
        self.assertEqual(validate(observed(), REVISION)["status"], "PASS")

    def test_non_runs_keep_reason(self):
        self.assertEqual(validate(dict(status="NOT_RUN", sourceCommit=REVISION, reason="scope"), REVISION)["status"], "NOT_RUN")

    def test_preflight_refuses_input_until_two_strict_proofs(self):
        value = dict(status="NOT_RUN", sourceCommit=REVISION, reason="stack", postedEvents=0,
                     frames=[], dragEvents=[], preflight=dict(attempts=120, waitMS=4001, qualified=False,
                     consecutiveStrictProofs=0, firstDenial={"reason":"stack-proof-rejected"},
                     lastDenial={"reason":"stack-proof-rejected"}))
        self.assertEqual(validate(value, REVISION)["status"], "NOT_RUN")
        for key, bad in [("postedEvents", 1), ("frames", [{}]), ("source", {})]:
            with self.assertRaises(RuntimeError):
                validate(dict(value, **{key: bad}), REVISION)
        for alter in (lambda r:r.pop("preflight"),
                      lambda r:r["preflight"].update(consecutiveStrictProofs=1),
                      lambda r:r["preflight"].update(attempts=1),
                      lambda r:r["preflight"].update(qualified=False),
                      lambda r:r["preflight"].update(lastDenial=None)):
            value = observed(); alter(value)
            with self.assertRaises(RuntimeError):
                validate(value, REVISION)

    def test_real_alpha_failure_is_not_coverage_failure(self):
        for alter in (lambda r:r["frames"][5].update(outside=[0]*4),
                      lambda r:r["frames"][5].update(lowCount=0)):
            value = observed(); alter(value)
            self.assertEqual(validate(value, REVISION)["status"], "FAIL")

    def test_incomplete_cadence_keeps_partial(self):
        for alter in (lambda r:r["frames"].pop(9),
                      lambda r:r.update(leftButtonReleased=False),
                      lambda r:r["frames"].insert(6,dict(completeAlpha=False,idle=False,
                                                        presentation=r["frames"][5]["presentation"]+.005))):
            value = observed(); alter(value)
            self.assertEqual(validate(value, REVISION)["status"], "PARTIAL")

    def test_refuse_wrong_scope_identity_or_no_cancellation(self):
        for alter in (lambda r:r["source"].update(wholeDisplay=True),
                      lambda r:r["dragEvents"][5].update(windowID=99),
                      lambda r:r.update(cancelConfirmed=False),
                      lambda r:r["dragEvents"][6].update(expectedPixels=[0,0,1,1])):
            value = observed(); alter(value)
            with self.assertRaises(RuntimeError):
                validate(value, REVISION)


if __name__ == "__main__":
    unittest.main()
