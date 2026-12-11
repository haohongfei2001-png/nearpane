import copy
import json
import os
from types import SimpleNamespace
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import patch

from signed_cohort import APP, HOST, observed_release_host, disposable_mode, phase_evidence_names, validate_scenario
from signed_selection import check_authorization, copy_original


class SelectionTests(unittest.TestCase):
    def setUp(self):
        self.plan={"opening":{"display":str(uuid.uuid4())},"cohort":{"home":11,"neighbor":12,
                   "pair":[{"id":11,"uuid":str(uuid.uuid4())},{"id":12,"uuid":str(uuid.uuid4())}]}}
        other = str(uuid.uuid4())
        self.plan["opening"]["protectedTopology"] = {"screens":[
            {"display":self.plan["opening"]["display"],"bounds":[0,0,1920,1080],"scale":2,"rotation":0},
            {"display":other,"bounds":[1920,0,800,1280],"scale":1,"rotation":90}],
            "otherDisplays":[{"display":other,"current":{"id64":31,"type":0},
                              "spaces":[{"id64":31,"type":0},{"id64":32,"type":4}]}]}
        self.config=dict(schema=1,nonce=str(uuid.uuid4()),purpose="product",productScenario="mixedSelection",
                         iterations=10,profile="profile",output="phase",fixtures=[],r4Controller="c",systemHelper="s")
        self.config["operatorRapid"] = dict(nonce=self.config["nonce"],home=11,pair=self.plan["cohort"]["pair"],
            display=self.plan["opening"]["display"],input=[1,2,3,4,5],protectedTopology=copy.deepcopy(self.plan["opening"]["protectedTopology"]))

    def test_same_bundle_id_requires_exact_running_release(self):
        child = SimpleNamespace(pid=448)
        release = SimpleNamespace(HOST_ID="com.holdsnow.nearpane.alpha", TEAM="team", VERSION="0.1.0", BUILD=108)
        signed = dict(identifier=release.HOST_ID, team=release.TEAM, version="0.1.0", build="108", source="a" * 40)
        target = dict(pid=child.pid, uid=os.getuid(), birthSeconds=53441, birthMicros=9124,
                      executablePath=str(HOST), bundlePath=str(APP), bundleID=release.HOST_ID,
                      liveCDHash="b" * 40, liveSignatureValid=True)
        metadata = dict(hostCDHash=target["liveCDHash"], sourceRevision=signed["source"])
        raw = dict(ok=True, issued=False, target=target, securedMetadata=signed)
        with patch("signed_cohort.stamp", return_value=53441009124), patch("signed_cohort.subprocess.check_output") as read:
            read.side_effect = lambda *args, **kwargs: json.dumps(raw)
            self.assertEqual(observed_release_host("inspector", child, metadata, release)["build"], "108")
            for row, field, wrong in ((signed, "build", "107"), (signed, "source", "f" * 40),
                                     (signed, "version", "0.0.2"), (target, "liveCDHash", "c" * 40),
                                     (target, "pid", 449), (target, "executablePath", "/another/NearpaneHost")):
                with patch.dict(row, {field: wrong}), self.assertRaises(ValueError):
                    observed_release_host("inspector", child, metadata, release)

    def test_only_the_natural_sibling_has_a_nonce_marked_keyboard_counter(self):
        self.assertEqual(disposable_mode("naturalSibling"),("signed-cohort-sibling-count","sibling-count"))
        self.assertEqual(disposable_mode("lastVisibleYellow"),("signed-cohort-yellow-observe","yellow-observe"))
        for scenario in ("full","mixedSelection","rapidTakeover","physicalGestures"):
            self.assertEqual(disposable_mode(scenario),("signed-cohort","ordinary"))

    def test_named_product_arms_are_separate_from_crash(self):
        for name in ("mixedSelection","rapidTakeover","lastVisibleYellow","naturalSibling","physicalGestures"):
            bad=dict(self.config,productScenario=name,purpose="hostCrash")
            with self.assertRaises(ValueError):
                validate_scenario(bad,self.plan,None,(1,2,3,4,5))
        for name in ("full","physicalGestures","mixedSelection"):
            validate_scenario(dict(self.config,productScenario=name),self.plan,None,(1,2,3,4,5))
        with self.assertRaises(ValueError):
            validate_scenario(dict(self.config,operatorRapid={}),self.plan,None,(1,2,3,4,5))
        with self.assertRaises(ValueError):
            validate_scenario(dict(self.config,productScenario="anything"),self.plan,None,(1,2,3,4,5))

    def test_rapid_scope_requires_exact_live_counters_and_ordinary_pair(self):
        hid=(1,2,4,8,16)
        binding=dict(self.config["operatorRapid"],input=list(hid))
        config=dict(self.config,productScenario="rapidTakeover",operatorRapid=binding)
        with patch("signed_cohort.hardware",return_value=hid),patch("signed_cohort.twice") as physical:
            validate_scenario(config,self.plan,None,hid)
            physical.assert_called_once()
            for key,value in (("nonce",str(uuid.uuid4())),("home",12),("pair",[]),("input",[0]*5)):
                with self.assertRaises(ValueError):
                    validate_scenario(dict(config,operatorRapid=dict(binding,**{key:value})),self.plan,None,hid)
            with self.assertRaises(ValueError):
                validate_scenario(config,self.plan,None,hid[:-1]+(17,))
        with patch("signed_cohort.hardware",return_value=hid),patch("signed_cohort.twice",side_effect=ValueError("occupied")):
            with self.assertRaises(ValueError):
                validate_scenario(config,self.plan,None,hid)

    def test_every_signed_scenario_retains_the_original_display_and_other_screen_topology(self):
        for scenario in ("full", "mixedSelection", "rapidTakeover", "sidebarPressureLeft", "physicalGestures"):
            config = dict(self.config, productScenario=scenario)
            with patch("signed_cohort.hardware", return_value=(1,2,3,4,5)), patch("signed_cohort.twice"):
                validate_scenario(config, self.plan, None, (1,2,3,4,5))
                for field, value in (("display",str(uuid.uuid4())),("home",12),("pair",[]),("protectedTopology",{})):
                    with self.subTest(scenario=scenario, field=field), self.assertRaises(ValueError):
                        validate_scenario(dict(config,operatorRapid=dict(config["operatorRapid"],**{field:value})), self.plan, None, (1,2,3,4,5))
                for change in ("current", "order", "geometry"):
                    bad = copy.deepcopy(config)
                    topology = bad["operatorRapid"]["protectedTopology"]
                    if change == "current":
                        topology["otherDisplays"][0]["current"] = {"id64":32,"type":4}
                    elif change == "order":
                        topology["otherDisplays"][0]["spaces"].reverse()
                    else:
                        topology["screens"][1]["bounds"][1] = 120
                    with self.subTest(scenario=scenario, change=change), self.assertRaises(ValueError):
                        validate_scenario(bad, self.plan, None, (1,2,3,4,5))
                with self.assertRaises(ValueError):
                    validate_scenario({k:v for k,v in config.items() if k != "operatorRapid"}, self.plan, None, (1,2,3,4,5))

    def test_phase_evidence_contains_original_consumption_and_static_signed_transcript(self):
        challenge=str(uuid.uuid4())
        paths=phase_evidence_names([{"phase":"product","directory":"/test/host."+challenge}])
        self.assertEqual(set(paths),{"r4-cohort-product.json",*("host."+challenge+"/"+p for p in
                                   ("config.json","r4-cohort-request.json","r4-cohort-consumed.json","r4-cohort-signature.der"))})
        with self.assertRaises(ValueError):
            phase_evidence_names([{"phase":"other","directory":"/test/host."+challenge}])

    def test_copy_never_follows_external_symlinks_or_replaces_an_attachment(self):
        import hashlib
        from types import SimpleNamespace
        release=SimpleNamespace(sha=lambda f:hashlib.sha256(f.read_bytes()).hexdigest())
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp).resolve()
            source=root/"original"; source.mkdir()
            outside=root/"extra";outside.write_bytes(b"outside")
            (source/"link").symlink_to(outside)
            with self.assertRaises(ValueError):
                copy_original(source/"link",root/"first",source,release)
            (source/"row").write_bytes(b"row")
            copy_original(source/"row",root/"first",source,release)
            with self.assertRaises(FileExistsError):
                copy_original(source/"row",root/"first",source,release)
            with self.assertRaises(ValueError):
                copy_original(source/"row",root/"second",source,release,"0"*64)

    def test_pair_cannot_be_replayed_with_different_package_or_another_window(self):
        from signed_cohort import sha
        from types import SimpleNamespace
        n=str(uuid.uuid4()); boot=str(uuid.uuid4()); evidence=str(uuid.uuid4())
        config=json.dumps({"profile":"/fixture/profile"}).encode()
        worker={"hostPID":41,"hostBirth":51,"hostCDHash":"a"*40,"installedWorkerSHA256":"e"*64,"bootID":boot}
        originals=[{"pid":88+i//2,"birth":19+i//2,"number":81+i,"index":i%2,"executable":"/fake/"+str(i//2),"frame":[0,2,3,4]}
                   for i in range(3)]
        grants=[{**{k:rows[0][k] for k in ("pid","birth","executable")},"windows":[{"number":r["number"],"index":r["index"],
                 "frame":dict(zip(("x","y","width","height"),r["frame"]))} for r in rows]} for rows in (originals[:2],originals[2:])]
        req={"purpose":"nearpane.r4.signed-product-cohort.v1","phase":"product","evidenceID":evidence,"sourceRevision":"0"*40,
             "hostCDHash":worker["hostCDHash"],"workerSHA256":worker["installedWorkerSHA256"],"hostPID":41,"hostBirth":51,
             "bootID":boot,"configurationSHA256":sha(config),"nonce":n,"home":42,"profile":"/fixture/profile/Nearpane",
             "profileInode":282,"profileDevice":2,"fixtures":grants}
        package={"sourceRevision":"0"*40,"app":{"hostCDHash":worker["hostCDHash"],"spacesWorkerSHA256":worker["installedWorkerSHA256"]}}
        run=SimpleNamespace(worker=worker,nonce=n,engine={"ordinaryHome":42,"enrolledWindows":originals})
        def verify(row):
            return check_authorization(json.dumps(row).encode(),b"",config,run,{"evidenceID":evidence,"publicKeyDER":""},package)
        with patch("signed_selection.verify_der"):
            self.assertEqual(verify(req),req)
            for name,value in (("sourceRevision","f"*40),("hostPID",39),("home",77),("configurationSHA256","7"*64)):
                with self.assertRaises(ValueError):
                    verify(dict(req,**{name:value}))
            altered=copy.deepcopy(req)
            altered["fixtures"][0]["windows"][1]["number"]=999
            with self.assertRaises(ValueError):
                verify(altered)
