import copy
import unittest

from evaluate import lifecycle_baseline_verified


class ProductLifecycleBaselineTests(unittest.TestCase):
    def setUp(self):
        owners=[dict(pid=p,birth=p+20,executable=f"/kit/{p}",directory=f"/fixtures/{p}",windows=[
              {"index":i,"number":n} for i,n in enumerate(numbers)]) for p,numbers in ((41,(10,11)),(42,(12,)))]
        enrolled=[{**{k:f[k] for k in ("pid","birth","executable","directory")},**w,"frame":[24,30,120,180]}
                  for f in owners for w in f["windows"]]
        rows=[dict(pid=w["pid"],birth=w["birth"],number=w["number"],expectedSpace=7,windowSpace=7,windowSpaceCount=1,
                   expectedOnScreen=True,onScreen=1,foreignProcess=True,geometryPreserved=True,identityMatches=True,
                   spaceContainsWindow=True,verified=True,expectedFrame=w["frame"],observedFrame=w["frame"]) for w in enrolled]
        self.config=dict(engineScenario="productLifecycleBaseline",fixtures=owners,nonce="fixture")
        sample=dict(verified=True,originalInventoryRestored=True,inventoryBefore=[1,7],inventoryAfter=[1,7],windows=rows)
        self.engine=dict(engineScenario="productLifecycleBaseline",status="FOREIGN_BASELINE_OBSERVED",nonce="fixture",
                         engineCreated=False,cleanup=True,qualificationGranted=False,foreignProcesses=True,R4ProductPath="NOT_RUN",
                         windowWrites=0,setupAXWrites=0,fixtureFocusCommands=0,originalSpaceInventory=[1,7],
                         ordinaryHome=7,enrolledWindows=enrolled,baselineFinalObservations=[sample,copy.deepcopy(sample)])

    def test_exact_three_originals_two_samples_and_unmodified_inventory(self):
        self.assertTrue(lifecycle_baseline_verified(self.engine,self.config))
        for patch in ({"engineCreated":True},{"windowWrites":1},{"setupAXWrites":1},{"fixtureFocusCommands":1},
                      {"originalSpaceInventory":[1,7,7]},{"ordinaryHome":8},{"nonce":"other"},{"status":"FOREIGN_ENGINE_PASS"},
                      {"baselineFinalObservations":self.engine["baselineFinalObservations"][:1]}):
            with self.subTest(patch=patch):
                self.assertFalse(lifecycle_baseline_verified(dict(self.engine,**patch),self.config))
        changed=copy.deepcopy(self.config);changed["fixtures"][1]["birth"]+=1
        self.assertFalse(lifecycle_baseline_verified(self.engine,changed))

    def test_false_same_profiles_or_windows_do_not_start_the_product(self):
        for patch in ({"verified":False},{"windowSpace":1},{"windowSpaceCount":2},{"observedFrame":[30,30,120,180]},
                      {"spaceContainsWindow":False},{"birth":22},{"expectedOnScreen":False}):
            changed=copy.deepcopy(self.engine)
            changed["baselineFinalObservations"][1]["windows"][0].update(patch)
            with self.subTest(patch=patch):
                self.assertFalse(lifecycle_baseline_verified(changed,self.config))
        changed=copy.deepcopy(self.engine);changed["baselineFinalObservations"][0]["inventoryBefore"]=[7,1]
        self.assertFalse(lifecycle_baseline_verified(changed,self.config))
