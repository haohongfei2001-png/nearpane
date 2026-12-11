import copy
import hashlib
import json
import tempfile
import unittest
import uuid
import zipfile
from pathlib import Path
from unittest.mock import patch

from evaluate import original_windows_returned
from native_split_series import audit_cohort, fresh_cohort, run_series, verify_pair
from run import atomic, runtime_checks


class NativeSplitSeriesTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        raw = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage/native-split-control-46904981579/raw-evidence.zip"
        with zipfile.ZipFile(raw) as original:
            def load(name):
                return json.loads(original.read("runtime/" + name + ".json"))
            self.config, self.engine, self.old = load("config"), load("engine-result"), load("summary")
            self.workspace = {name: load(name) for name in (
                "ci-workspace-state", "ci-workspace-prepare", "ci-workspace-cleanup",
                "ci-workspace-prepare-receipt", "ci-workspace-cleanup-receipt")}

    def pair(self):
        # Seed positive and negative *verifier fixtures* from the original pair.
        # The archived run's three-window return actually failed.
        engine, config = self.engine, self.config
        loan = self.old["ciWorkspacePreparation"]["created"]
        sw = engine["nativeSplitControl"]
        op = copy.deepcopy(sw)
        rows = [dict(pid=t["pid"], birth=t["birth"], number=t["number"], expectedSpace=loan["id"], windowSpace=loan["id"],
                     windowSpaceCount=1, expectedOnScreen=True, onScreen=1, foreignProcess=True, geometryPreserved=True,
                     identityMatches=True, spaceContainsWindow=True, verified=True, expectedFrame=t["frame"], observedFrame=t["frame"],
                     sameOriginalAX=True, axMinimized=False, axFullscreen=False) for t in engine["enrolledWindows"]]
        def home_read(t):
            reads = [dict(start=t+i, end=t+i+.1, verified=True, originalInventoryRestored=True,
                          inventoryBefore=engine["originalSpaceInventory"], inventoryAfter=engine["originalSpaceInventory"],
                          windows=copy.deepcopy(rows), originalHomeCurrent=True,current=loan["id"],currentUUID=loan["uuid"],
                          currentType=0,currentCount=1) for i in (0,1)]
            return {"verified": True, "reads": reads}
        folder = self.root / "pair-1"
        folder.mkdir(exist_ok=True)
        for name in ("sourceBeforeTile", "siblingBeforeTile"):
            op[name] = dict(returned=True,readbacks=[dict(sameOriginalAX=True,originalHomeCurrent=True) for _ in range(2)])
        owner = config["fixtures"][0]
        for name in ("tile","pair"):
            atomic(folder / f"native-split-{name}.request.json",
                   dict(operation=name, nonce=config["nonce"], originalSpaces=engine["originalSpaceInventory"], home=loan["id"],
                        fixturePID=owner["pid"], fixtureBirth=owner["birth"], fixtureExecutable=owner["executable"],
                        numbers=[w["number"] for w in owner["windows"]]))
            atomic(folder / f"native-split-{name}.result.json", op[name])
            op[name]["helperProcess"] = dict(pid=4242, terminated=True, exit=0)
        for i,r in enumerate(op["pairReadbacks"]):
            r["uptime"] = 4 + i
            r["screen"] = [0,0,1024,768]
        return dict(ordinal=1,status="OBSERVED",directory="pair-1",opening=home_read(1),closing=home_read(7),operation=op),loan

    def test_archived_pair_does_not_prove_three_originals_returned(self):
        self.assertTrue(self.engine["nativeSplitControl"]["observed"])
        self.assertFalse(original_windows_returned(self.engine,self.config,self.engine["finalObservations"]))
        self.assertEqual(self.old["nativeSplitControl"], "INCOMPLETE")

    def test_first_real_home_return_replays_without_changing_any_observation(self):
        evidence = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage"
        with zipfile.ZipFile(evidence / "native-split-series-47074290676/raw-evidence.zip") as original:
            original.extractall(self.root)
        folder = self.root / "runtime/cohort-1"
        def read(name):
            return json.loads((folder / (name + ".json")).read_bytes())
        result, config, engine = read("summary"), read("config"), read("engine-result")
        self.assertTrue(audit_cohort(folder, 1, result)["returned"])
        entry = read("split-series")["pairs"][0]
        loan = result["ciWorkspacePreparation"]["created"]
        fields = [
            (entry["closing"], "verified", "three original home returns"),
            (entry["operation"]["sourceBeforeTile"], "returned", "fresh original receivers"),
            (entry["operation"]["tile"]["helperProcess"], "terminated", "system helper did not exit"),
            (entry["operation"]["visitRemainingNativeSpace"], "arrived", "original fullscreen tile visit"),
        ]
        for row, key, reason in fields:
            original = row[key]
            self.assertIs(type(original), int)
            self.assertEqual(original, 1)
            for bad in (False, 0, -1, 2, 1.0, "1", None):
                with self.subTest(key=key, value=bad), self.assertRaisesRegex(ValueError, reason):
                    row[key] = bad
                    verify_pair(folder, 1, entry, engine, config, loan)
            row[key] = original
        entry["closing"]["reads"][1]["windows"][0]["sameOriginalAX"] = 1
        with self.assertRaisesRegex(ValueError, "original ordinary AX windows"):
            verify_pair(folder, 1, entry, engine, config, loan)

    def test_pair_requires_both_raw_actions_and_each_of_the_three_original_home_reads(self):
        entry,loan=self.pair()
        self.assertEqual(verify_pair(self.root,1,entry,self.engine,self.config,loan), (1,8.1))
        def wrong_geometry(e): e["operation"]["pairReadbacks"][1]["frames"][0][2] = 30
        def reused_measurement(e): e["closing"]["reads"][1]["start"] = 7
        def other_home(e): e["closing"]["reads"][0]["windows"][1]["windowSpace"] = 1
        def stale_ax(e): e["opening"]["reads"][1]["windows"][2]["sameOriginalAX"] = False
        def stale_inventory(e): e["closing"]["reads"][1]["inventoryAfter"] = [1]
        def unclosed(e): e["operation"]["pair"]["helperProcess"]["terminated"] = False
        for change in (wrong_geometry,reused_measurement,other_home,stale_ax,stale_inventory,unclosed):
            value=copy.deepcopy(entry)
            change(value)
            with self.subTest(change=change.__name__),self.assertRaises(ValueError):
                verify_pair(self.root,1,value,self.engine,self.config,loan)
        (self.root/"pair-1/native-split-tile.request.json").write_text("{}")
        with self.assertRaisesRegex(ValueError,"helper request"):
            verify_pair(self.root,1,entry,self.engine,self.config,loan)


    def test_mission_control_visit_uses_the_original_pair_directory_and_helper(self):
        entry, loan = self.pair()
        pair = entry["operation"]
        owner = self.config["fixtures"][0]
        counts = [2, 1, 0, 4, 5]
        op = "visitOriginalSplitSibling"
        folder = self.root / entry["directory"]
        request = json.loads((folder / "native-split-pair.request.json").read_text())
        request.update(operation=op, originalInput=counts, nativeSpace=pair["halfSpace"])
        action = dict(operation=op, nonce=self.config["nonce"].lower(), fixturePID=owner["pid"], fixtureBirth=owner["birth"],
                      home=loan["id"], nativeSpace=pair["halfSpace"], numbers=request["numbers"], issued=True,
                      axError=0, physicalGestureClaimed=False, qualificationGranted=False, arrived=True,
                      route="systemMissionControlOriginalFullscreenTileAXPress", verifiedInputAfter=counts)
        atomic(folder / f"native-split-{op}.request.json", request)
        atomic(folder / f"native-split-{op}.result.json", action)
        pair["visitRemainingNativeSpace"] = dict(inputBefore=counts, arrived=True, systemVisit=dict(
            action, helperProcess=dict(pid=124, terminated=True, exit=0)))
        self.assertEqual(verify_pair(self.root, 1, entry, self.engine, self.config, loan), (1, 8.1))
        atomic(folder / f"native-split-{op}.request.json", dict(request, nativeSpace=loan["id"]))
        with self.assertRaisesRegex(ValueError, "original system helper request"):
            verify_pair(self.root, 1, entry, self.engine, self.config, loan)

    def test_cohort_replays_the_controller_fixtures_and_the_actual_loan_receipts(self):
        entry, _ = self.pair()
        cleanup = [dict(pid=f["pid"], birth=f["birth"], directory=f["directory"], exit=0, command="ownedWindowQuit")
                   for f in self.config["fixtures"]]
        series = dict(nonce=self.config["nonce"], requested=1, pairs=[entry], observed=True)
        engine = dict(self.engine, status="NATIVE_SPLIT_CONTROL_OBSERVED", cleanup=True,
                      finalObservations=entry["closing"]["reads"], nativeSplitControl=series)
        result = dict(self.old, nativeSplitControl="OBSERVED", engineReceipt=engine, fixtureCleanup=cleanup)
        for name, contents in dict(self.workspace, config=dict(self.config, nativeSplitSeriesPairs=1),
                                   engine=dict(status="PASS", exit=0), **{"engine-result": engine,
                                   "split-series": series, "fixture-cleanup": cleanup}).items():
            atomic(self.root / (name + ".json"), contents)
        self.assertEqual(audit_cohort(self.root, 1, result)["pairs"], 1)
        state = copy.deepcopy(self.workspace["ci-workspace-state"])
        state["latest"]["records"] = []
        atomic(self.root / "ci-workspace-state.json", state)
        with self.assertRaisesRegex(ValueError, "original runner desktop catalogue"):
            audit_cohort(self.root, 1, result)
        atomic(self.root / "ci-workspace-state.json", self.workspace["ci-workspace-state"])
        atomic(self.root / "ci-workspace-cleanup.json", {"exit": 0})
        with self.assertRaisesRegex(ValueError, "original workspace helper receipt"):
            audit_cohort(self.root, 1, result)

    def test_no_hosted_context_never_builds_or_starts_fixtures(self):
        with patch("run.build") as build:
            result=runtime_checks(self.root/"local",{},self.root/"archive",None,1,"a"*40,product_scenario="nativeSplitSeries")
        self.assertEqual(result["nativeSplitSeries"],"BLOCKED")
        build.assert_not_called()

    def test_reused_process_or_loan_refused_before_pairing(self):
        prep=self.old["ciWorkspacePreparation"]
        owners=[(f["pid"],f["birth"]) for f in self.config["fixtures"]]
        for old_nonce,old_owners,old_loan in [(self.config["nonce"],[],str(uuid.uuid4())),
            (str(uuid.uuid4()),owners,str(uuid.uuid4())),(str(uuid.uuid4()),[],prep["created"]["uuid"].lower())]:
            prior=dict(nonce=old_nonce,owners=old_owners,loanUUID=old_loan,originalCurrent=prep["originalCurrent"])
            with self.subTest(prior=prior),self.assertRaises(ValueError):
                fresh_cohort(self.config,prep,[prior])

    def test_first_failed_return_preserves_later_cohorts_as_not_run(self):
        archive=self.root/"mock-archive"
        archive.write_bytes(b"unit-test")
        def build(a,p,**_):
            p.mkdir()
            atomic(p/"build.json",dict(sourceRevision="unit",sourceState="clean",apps={},archiveSHA256=hashlib.sha256(a.read_bytes()).hexdigest()))
            return {}
        calls=[]
        def cohort(folder,n,apps,prior):
            calls.append(n)
            folder.mkdir()
            return {"nativeSplitControl":"INCOMPLETE","engineReceipt":self.engine}
        result=run_series(self.root/"test",archive,"unit",build,cohort,atomic)
        self.assertEqual(calls,[1])
        self.assertEqual([r["pairs"] for r in result["rounds"]],[1,1,2])
        self.assertEqual([r["status"] for r in result["rounds"]],["INCOMPLETE","NOT_RUN","NOT_RUN"])
        self.assertEqual(result["nativeSplitSeries"],"INCOMPLETE")


if __name__ == "__main__":
    unittest.main()
