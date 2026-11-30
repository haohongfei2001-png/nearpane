import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile
import uuid

from last_visible_yellow import ticket_proof


class OriginalYellowTests(unittest.TestCase):
    def setUp(self):
        uid = lambda: str(uuid.uuid4()).upper()
        self.owner, self.intent, self.notice = uid(), uid(), uid()
        self.enrolled = [dict(pid=p, birth=b, window=w, home=4, group=uid(), member=uid(), lifetime=uid())
                         for p,b,w in [(10,100,21),(10,100,22),(11,110,23)]]
        first, sibling, other = self.enrolled
        for r in [sibling, other]:
            r["hiddenSpace"] = 9
        surface = {"confirmed": True, "onscreen": False}
        context = dict(ownerPID=10, ownerBirth=100, ownerFocusAXError=-25212, frontPID=5, frontBirth=50)
        base = dict(originalReceivers=True, homeCurrent=True, ownerContextOpen=context, ownerContextClose=context,
                    a0AXMin=False, a1AXMin=False, a0HomeListed=False, a0Spaces=[9], a1Spaces=[9],
                    a0Surface=surface, a1Surface=surface, dockBirth=900, originalDockTileCount=0)
        def observation(t):
            return dict(base, start=t, end=t+0.04, fixture=dict(uptime=t, command=2, a0Mini=False, a1Mini=False))
        mini = dict(observation(11.02), a0AXMin=True, a0Spaces=[4], a0HomeListed=True, originalDockTileCount=1,
                    fixture=dict(uptime=11.01, command=2, a0Mini=True))
        self.proof = dict(yellowRequested=11., yellowAcknowledged=True, restoreRequested=16., enrolled=self.enrolled,
            originalGroup=first["group"], originalMember=first["member"], lifetime=first["lifetime"], ownerGeneration=self.owner,
            originalVisibleAlternates=[], keyboardInputs=0, beforeYellow=dict(dockBirth=900, fixture=dict(command=1)),
            hiddenSpace=9, held=[dict(r, hiddenSpace=9) for r in self.enrolled], heldGroup=first["group"], heldMember=first["member"],
            heldPhysical=[{},{}], samples=[mini, observation(12.2), observation(12.4)], beforeRestore=observation(15.))
        self.presses = [dict(phase="R4AccessibilityButton", step=step, route="externalAXPress", newSelection=True,
            selectedIdentifier="native-held-group:" + first["group"], group=first["group"], window=21, inputUptime=stamp)
            for step,stamp in (("lastVisiblePrepare",10),("yellowButtonRestore",16.1))]
        identity = {k:first[k] for k in ("window","pid","birth")}
        self.rows = []
        def event(t, source, phase, **fields):
            self.rows.append(dict(event=source, phase=phase, uptime=t, **fields))
        host, core, worker = "independentStageProduct", "stageEngineLifecycle", "spacesHostLifecycle"
        event(11.1,host,"minimize-window-notice",key=identity,notification="AXWindowMiniaturized")
        for t,phase in [(11.2,"minimize-notice-pending"),(11.3,"minimize-notice-confirmed")]:
            event(t,host,phase,key=identity,generation=self.owner,noticeID=self.notice)
        event(11.4,core,"minimized-original-command",**first,generation=self.owner,noticeID=self.notice,intent=self.intent)
        same = dict(intent=self.intent,epoch=2)
        success = dict(terminalReceipt=True,status=0, flags=174,cancelled=False)
        event(11.5,worker,"worker-request-enter",**same,operation=14,requestStartUptime=11.5,timeoutMilliseconds=3000)
        event(11.8,worker,"worker-request-exit",**same,operation=14,**success)
        event(11.9,worker,"worker-request-enter",**same,operation=2,requestStartUptime=11.9)
        event(12.,worker,"worker-request-exit",**same,operation=2,**success)
        for i,t in enumerate([12.15,12.35]):
            event(t,core,"minimized-original-post",generation=self.owner,intent=self.intent,window=21,lifetime=first["lifetime"],
                  hiddenSpace=9,index=i,sequence=21+i)
        event(12.43,host,"minimize-event-retired",key=identity,generation=self.owner)

    def proof_for(self, proof=None, rows=None):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"trace"
            path.write_text("".join(json.dumps(r)+"\n" for r in self.rows if rows is None or r in rows))
            return ticket_proof({"lastVisibleYellow":self.proof if proof is None else proof, "events":self.presses},path)

    def test_original_notice_worker_and_peer_leases_join_the_physical_double_read(self):
        proof = self.proof_for()
        self.assertTrue(proof["confirmed"],proof)
        self.assertEqual(proof["dockMode"],"standaloneWindowTile")
        self.assertEqual(proof["originalPostSequences"],[21,22])
        self.assertEqual([round(t, 2) for t in proof["independentPostEnds"]], [12.24, 12.44])

    def test_rejection_before_dispatch_is_not_a_missing_cleanup(self):
        proof = self.proof_for(rows=self.rows[:3])
        self.assertFalse(proof["confirmed"])
        self.assertEqual(proof["operation14"],"NO_MATCHING_REQUEST_IN_TRACE")
        self.assertEqual(proof["notices"],[self.notice])

    def test_original_refusal_before_preparation_requires_live_transport_diagnostics(self):
        self.rows = self.rows[:3]
        original = self.rows[2]
        self.rows.append(dict(original, phase="minimize-drain-rejected", error="incomplete", uptime=11.4))
        self.rows.insert(0, dict(event="spacesHostLifecycle", phase="worker-request-enter", uptime=10.9))
        self.assertEqual(self.proof_for()["operation14"], "NOT_DISPATCHED")

    def test_unchanged_minimized_state_expired_ticket_and_substituted_peer_reject(self):
        for mutation in ("stale", "peer", "native"):
            proof = copy.deepcopy(self.proof)
            if mutation == "stale":
                proof["samples"][2].update(start=15.,end=15.2)
            elif mutation == "peer":
                proof["held"][1]["member"] = proof["held"][0]["member"]
            else:
                proof["beforeRestore"]["a0AXMin"] = True
            self.assertFalse(self.proof_for(proof)["confirmed"])

    def test_another_owner_notice_or_a_second_hide_never_qualifies(self):
        for phase in ("minimize-notice-confirmed","worker-request-enter"):
            rows = list(self.rows)
            first = next(row for row in rows if row["phase"] == phase)
            if phase == "minimize-notice-confirmed":
                first["noticeID"] = str(uuid.uuid4())
                self.assertFalse(self.proof_for()["confirmed"])
                first["noticeID"] = self.notice
            else:
                self.rows.append(first.copy())
                self.assertFalse(self.proof_for()["confirmed"])

class UnmatchedDirectoryTests(unittest.TestCase):
    def test_original_yellow_readbacks_do_not_identify_space_17(self):
        from rapid_takeover import cursor_inspection_request
        archive = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage/last-visible-yellow-46520392636/raw-evidence.zip"
        with zipfile.ZipFile(archive) as raw:
            engine = json.loads(raw.read("runtime/engine-result.json"))
            home = json.loads(raw.read("runtime/product/yellow-original-home.json"))
            worker = json.loads(raw.read("runtime/product/yellow-home-and-worker-0.json"))
        self.assertIsNone(cursor_inspection_request(engine, worker["observations"][0]["worker"], [worker, home]))
        for sample in (worker, home):
            row, = sample["observations"]
            self.assertEqual(set(row["observedSpaceInventory"]) - set(engine["originalSpaceInventory"]), {17})
            self.assertFalse(row["originalInventoryRestored"])

    def test_signed_cursor_observation_cannot_promote_an_unrestored_directory(self):
        from run import record_cursor_occupants
        source = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage/rapid-takeover-46511337501"
        worker_read = source / "runtime-product-rapid-home-and-worker-exit-0.json"
        worker = json.loads(worker_read.read_bytes())["observations"][0]["worker"]
        product = dict(independentHomeAfterHost=json.loads((source/"runtime-product-rapid-original-home.json").read_bytes()),
                       independentWorkerReturn=False)
        with tempfile.TemporaryDirectory() as name, patch("run.execute", return_value={"exit":0}) as invoked, patch(
                "run.feedback_capture.document", return_value={"status":"CURSOR_OCCUPANTS_OBSERVED", "rawInventoryRestored":False}):
            out = Path(name)
            record_cursor_occupants(product, json.loads((source/"runtime-engine-result.json").read_bytes()),
                                    [worker], worker_read, out, {"CIWorkspace":{"executable":"owned-reader"}}, {})
            self.assertEqual(invoked.call_count, 1)
            self.assertEqual(product["systemCursorObservation"]["status"], "CURSOR_OCCUPANTS_OBSERVED")
            self.assertFalse(product["independentWorkerReturn"])
            self.assertFalse(product["independentHomeAfterHost"]["cleanup"])


if __name__ == "__main__":
    unittest.main()
