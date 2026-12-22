import json
from pathlib import Path
import tempfile
import unittest

from canary_focus import evaluate_canary


class CanaryEvidenceTests(unittest.TestCase):
    def test_original_receiver_gap_is_not_a_successful_home_read(self):
        for defect in (None, "wrongOwner", "partial", "otherReceiver", "missingDelay", "recycledPreGapSample", "creditedGap", "wrongForwardMembership", "missingReverse", "floatKey"):
            with self.subTest(defect=defect), tempfile.TemporaryDirectory() as tmp:
                out = Path(tmp)
                (out/"FixtureA").mkdir()
                targets = [{"number":n,"pid":51 if n<3 else 64,"birth":9} for n in (1,2,3)]
                endpoint = dict.fromkeys(("retainedObjectFocused","originalIdentity","ownerKey","originalHomeVisible"),True)
                endpoint["systemFocus"] = {"frontmostTrue":True,"frontmostRead":0}
                focus = {"event":"fixtureFocusAXEndpoint","observations":[endpoint]*2}
                ticket = {"event":"engineReceipt","operation":8,"ticket":12,"phase":"launch-canary","status":0,"submit":0,"poll":0}
                logs = [focus,ticket,focus]
                (out/"engine.log").write_text("\n".join(map(json.dumps,logs)))
                gap = {"event":"spacesLaunchFrontmostGap","originalPID":51,"observedPID":51,"receiverPID":51,"originalBirth":9,
                       "observedBirth":9,"originalWindow":1,"focusNumber":1,"axError":-25204,"systemAppError":0,"focusError":0,
                       "numberError":0,"ownerAtStart":1,"retainedReceiverMatched":1,"visibleOrdinary":1,"ownerAtEnd":1}
                if defect == "wrongOwner": gap["observedBirth"] += 1
                sample = {"event":"spacesLaunchHome","phase":"sample","window":42,"confirmedHome":12,"previousHome":0,"focusSame":1,"focusReadError":0,
                          "reverseContains":True,"deadlineReached":False,"twoMatchingHomes":False}
                reads = [sample, dict(sample,focusSame=0,confirmedHome=0,previousHome=12,focusReadError=-25204,frontmostGapWindow=1),sample,
                         dict(sample,previousHome=12,twoMatchingHomes=True)]
                if defect == "partial": reads.pop()
                if defect == "otherReceiver": reads[1]["frontmostGapWindow"] = 2
                if defect == "recycledPreGapSample": reads[2] = dict(sample,twoMatchingHomes=True)
                if defect == "creditedGap": reads[1]["confirmedHome"] = 12
                if defect == "missingReverse": reads[1]["reverseContains"] = False
                pairs = []
                for index,row in enumerate(reads):
                    memberships = [17] if defect == "wrongForwardMembership" and index == 1 else [12]
                    pairs += [{"event":"spacesLaunchHome","phase":"membership","window":42,
                               "memberships":memberships,"currentOrdinary":[12]}, row]
                (out/"engine.stderr.log").write_text("\n".join(map(json.dumps,[gap]+pairs)))
                if defect != "missingDelay":
                    (out/"FixtureA/canary-frontmost-delay.json").write_text(json.dumps({
                        "nonce":"session","pid":51,"birth":9,"window":1,"originalReadTimedOut":True,
                        "actualFrontmostAtReturn":True,"originalStillKey":1.0 if defect == "floatKey" else 1}))
                engines = {"cleanup": True,"enrolledWindows":targets,"nonce":"session","engineCreated":True,"windowWrites":0,
                           "qualificationGranted":False,"originalSpaceInventory":[12],"ordinaryHome":12,
                           "status":"CANARY_FRONTMOST_OBSERVED","finalObservations":[{"verified":True,
                               "inventoryBefore":[12],"inventoryAfter":[12],"windows":[dict(t,verified=True) for t in targets]}]*2}
                obs = evaluate_canary(out,"receiver-delay",engines,{"nonce":"session"},[{"exit":0,"command":"ownedWindowQuit"}]*2,
                                      {"status":"READY","cleanup":True})
                self.assertEqual(obs["status"],"OBSERVED" if defect is None else "INCOMPLETE")
