import copy
import json
import unittest
from pathlib import Path

from evaluate import original_menu_tracked, original_selection_readbacks, host_split_observed, lifecycle_baseline_verified, split_inventory_status, split_navigation_status


class ProductLifecycleBaselineTests(unittest.TestCase):
    def test_received_original_menu_and_left_timings(self):
        source = dict(pid=41, birth=61, number=10)
        actions = [dict(level=i, action="AXPress", error=0, began=t, ended=t + 1) for i, t in enumerate([2, 6, 9])]
        before = [dict(level=i, uptime=t, presentation="closed") for i, t in enumerate([1, 5])]
        opened = [dict(level=i, uptime=t, presentation="open", exactChildHit=True) for i, t in enumerate([4, 8])]
        trace = dict(observer=dict(started=True, overflow=False), actions=actions, before=before, confirmedOpen=opened)
        tile = dict(menuOwnerPID=41, menuOwnerBirth=61, menuSource=10, leftPressBegan=9, leftPressEnded=10, menuTracking=trace)
        self.assertTrue(original_menu_tracked(tile, source))
        self.assertFalse(original_menu_tracked(dict(tile, leftPressBegan=8), source))
        self.assertFalse(original_menu_tracked(tile, dict(source, birth=60)))
        for change in (dict(observer=dict(started=True, overflow=True)), dict(actions=actions[1:]),
                       dict(before=[dict(before[0], presentation="unknown"), before[1]]),
                       dict(confirmedOpen=[opened[0], dict(opened[1], uptime=11)]),
                       dict(confirmedOpen=[opened[0], dict(opened[1], exactChildHit=False)])):
            self.assertFalse(original_menu_tracked(dict(tile, menuTracking=dict(trace, **change)), source))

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

    @staticmethod
    def inventory(start, ids=(1, 4, 4), kinds=(0, 3, 3)):
        samples = [dict(started=start+i, ended=start+i+.02, current=1, display="original",
                        managedDesktops=[dict(id=1, type=0, uuid="")],
                        numbers=list(ids), types=list(kinds)) for i in (0, 1)]
        return dict(status="OBSERVED", process=dict(status="PASS", exit=0), nonce="fixture",
                    selector=15, runID="123", attempt="1", boot="original", samples=samples)

    def test_only_complete_stable_global_inventory_proves_desktop_cleanup(self):
        before, after = self.inventory(2), self.inventory(8)
        desktop = dict(status="READY", cleanup=True, current=1, originalCurrent=1)
        def verdict(final, initial=before):
            return split_inventory_status(initial, final, "fixture", desktop)
        self.assertEqual(verdict(after), "PASS")
        for changed in (self.inventory(8, (1, 4, 4, 21), (0, 3, 3, 3)),
                        self.inventory(8, (1, 4), (0, 3)), self.inventory(8, (1, 4, 4), (0, 4, 4))):
            self.assertEqual(verdict(changed), "FAIL")
        for invalid in (None, {}, dict(after, nonce="other"), dict(after, boot="other"),
                        dict(after, selector=7), dict(after, samples=after["samples"][:1]),
                        self.inventory(2), self.inventory(8, (1, 4, 4), (0, 3, -1)),
                        self.inventory(8, (1, 4, 4), (0, 3, 4))):
            self.assertEqual(verdict(invalid), "UNKNOWN")
        unstable = self.inventory(8)
        unstable["samples"][1]["numbers"].append(21)
        unstable["samples"][1]["types"].append(3)
        self.assertEqual(verdict(unstable), "UNKNOWN")
        self.assertEqual(verdict(after, None), "UNKNOWN")

    def test_managed_return_keeps_private_inventory_changes_as_facts(self):
        before = self.inventory(2)
        after = self.inventory(8, (1, 4, 4, 13), (0, 3, 3, 3))
        desktop = dict(status="READY", cleanup=True, current=1, originalCurrent=1)
        self.assertEqual(split_inventory_status(before, after, "fixture", desktop), "FAIL")
        self.assertEqual(split_navigation_status(before, after, "fixture", desktop), "PASS")
        # Private IDs may also change between samples; that never fabricates a
        # stable raw inventory or changes the original user navigation.
        after["samples"][1]["numbers"].append(14)
        after["samples"][1]["types"].append(3)
        self.assertEqual(split_inventory_status(before, after, "fixture", desktop), "UNKNOWN")
        self.assertEqual(split_navigation_status(before, after, "fixture", desktop), "PASS")
        for field, value in (("managedDesktops", None), ("managedDesktops", []),
                             ("managedDesktops", [dict(id=1, type=0)])):
            changed = copy.deepcopy(after)
            changed["samples"][1][field] = value
            self.assertEqual(split_navigation_status(before, changed, "fixture", desktop), "UNKNOWN")
        for field, value in (("uuid", "replacement"), ("type", 4), ("id", 13)):
            changed = copy.deepcopy(after)
            for row in changed["samples"]:
                row["managedDesktops"][0][field] = value
            self.assertNotEqual(split_navigation_status(before, changed, "fixture", desktop), "PASS")
        fullscreen = self.inventory(8, (1, 4, 4, 17), (0, 3, 3, 4))
        for row in fullscreen["samples"]:
            row["managedDesktops"].append(dict(id=17, type=4, uuid="native-fullscreen"))
        self.assertEqual(split_navigation_status(before, fullscreen, "fixture", desktop), "FAIL")
        self.assertEqual(split_navigation_status(before, dict(after, boot="different"), "fixture", desktop), "UNKNOWN")

    def test_captured_cancel_selection_requires_real_nested_focus_frames_and_membership(self):
        path = Path(__file__).with_name("testdata") / "native-split-cancel-47415937203-selection.json"
        original = json.loads(path.read_text())
        def verified(sample):
            return original_selection_readbacks(*(sample[key] for key in
                ("reads", "enrolled", "held", "home", "pressed", "confirmed")))
        self.assertTrue(all("verified" not in row for row in original["reads"]))
        self.assertTrue(verified(original))
        for keys, value in [(("reads", 0, "focus", "focusedWindow"), 54),
                            (("reads", 0, "focus", "focusedWindowRead"), False),
                            (("reads", 1, "windows", 0, "pid"), 2573),
                            (("reads", 1, "windows", 1, "space"), 12),
                            (("reads", 1, "windows", 1, "onScreen"), True),
                            (("reads", 1, "windows", 0, "framePreserved"), False),
                            (("reads", 1, "readStart"), original["reads"][0]["readStart"]),
                            (("reads", 1, "windows"), []),
                            (("reads",), [{"verified": True}, {"verified": True}])]:
            with self.subTest(field=keys):
                changed = copy.deepcopy(original)
                leaf = changed
                for key in keys[:-1]:
                    leaf = leaf[key]
                leaf[keys[-1]] = value
                self.assertFalse(verified(changed))

    def test_host_split_needs_a_real_r4_choice_hidden_companions_native_divider_and_independent_cleanup(self):
        choice = dict(step="beforeNativeSplitView", window=10, selection="choice")
        pair = dict(issued=True, originalDividerConfirmed=True)
        split = dict(phase="fullScreenSplitView", status="PASS", tile=dict(issued=True, axError=0), pair=pair,
                     heldBeforeMenu=[dict(pid=41,birth=61,window=11,space=14,home=7),dict(pid=42,birth=62,window=12,space=15,home=7)],
                     inactiveWindowsHandedBack=True, sameNativeSpaceAndSplitGeometry=True, nativeFullScreenSpace=22,
                     splitObservations=[dict(space=22, windows=[10,11]) for _ in range(2)],
                     sourceReturnBeforeOwnerFocus=[{},{}], returnObservations=[{},{}])
        def selection_read(t):
            rows = [dict(pid=w["pid"], number=w["number"], home=7, space=space, onScreen=i == 0,
                         homeRequired=i == 0, visibilityMatched=True, framePreserved=True, frameRequired=True)
                    for i, (w, space) in enumerate(zip(self.engine["enrolledWindows"], (7, 14, 15)))]
            focus = dict(required=True, verified=True, frontUnchanged=True, focusedElementTypeConfirmed=True,
                         expectedPID=41, frontPIDBefore=41, frontPID=41, expectedWindow=10, focusedWindow=10,
                         rootTimeoutSetError=0, focusedWindowRead=0, focusedTimeoutSetError=0)
            return dict(readStart=t, readEnd=t + .01, received=t + .02, uptime=t + .02, windows=rows, focus=focus)
        p = dict(status="NATIVE_SPLIT_HOST_RETURNED", productScenario="nativeSplitHost", purpose="product", nonce="fixture",
                 hostExit=0, qualificationGranted=False, cleanup=True, foreignWindowReadback=True, fullScreenSplitView="PASS",
                 actualR4Inputs=1, independentWorkersAndHomeReturned=True, shutdownReturnReadback=dict(confirmed=True, observations=[{},{}]),
                 events=[dict(choice,phase="R4AccessibilityButton",route="externalAXPress",newSelection=True,inputUptime=1),
                         dict(choice,phase="R4SwitchConfirmed",uptime=4,observations=[selection_read(2),selection_read(3)]),
                         dict(choice,phase="R4SelectionSettled",exactMember=True),split])
        cleanup=[dict(command="ownedWindowQuit",exit=0) for _ in range(2)]
        desktop=dict(status="READY",cleanup=True,current=1,originalCurrent=1)
        before, after = self.inventory(2), self.inventory(8)
        def accepted(product=p, children=cleanup, workspace=desktop, closing=after):
            return host_split_observed(self.engine,self.config,product,children,workspace,before,closing)
        self.assertTrue(accepted())
        self.assertFalse(accepted(closing=None))
        self.assertTrue(accepted(closing=self.inventory(8,(1,4,4,21),(0,3,3,3))))
        for field, value in (("nonce","other"),("cleanup",False),("actualR4Inputs",2),("independentWorkersAndHomeReturned",False)):
            self.assertFalse(accepted(dict(p, **{field:value})))
        for change in ({"pair":dict(pair,issued=False)},{"pair":dict(pair,originalDividerConfirmed=False)},
                       {"splitObservations":[]},{"heldBeforeMenu":list(reversed(split["heldBeforeMenu"]))},
                       {"status":"BLOCKED"},{"returnObservations":[]}):
            self.assertFalse(accepted(dict(p,events=p["events"][:-1]+[dict(split,**change)])))
        self.assertFalse(accepted(dict(p,events=p["events"][1:])))
        self.assertFalse(accepted(children=cleanup[:1]))
        self.assertFalse(accepted(workspace=dict(desktop,cleanup=False)))

        # The frozen Host still expects a pair. Its one documented refusal is
        # expected here, only alongside a separately confirmed chooser cancellation.
        n = self.engine["nonce"]
        a, b, _ = self.engine["enrolledWindows"]
        invitation = dict(cancelFixtureNonce=n, nativeSpace=22, source=a["number"])
        withheld = dict(invitation, issued=False, operation="pair", status="BLOCKED", reason="independentFixtureRequestedCancel")
        original = dict(nonce=n, home=self.engine["ordinaryHome"], fixturePID=a["pid"], fixtureBirth=a["birth"],
                        numbers=[a["number"], b["number"]])
        divider = dict(divider=61, pid=a["pid"], birth=a["birth"], source=a["number"], sibling=b["number"], nonce=n)
        implicit = dict(invitation, operation="cancelPicker", issued=True, status="ISSUED", divider=61,
                        route="escapeToOriginalNativeDividerPicker", dividerReads=[dict(divider, sampleUptime=i) for i in (1, 2)])
        cancelled = dict(split, status="BLOCKED", tile=dict(split["tile"],originalTile=original), pair=withheld,
                         exitRoute="originalChooser", pickerCancellation=implicit, exitRequests=[], residualRequired=False,
                         splitObservations=[], sameNativeSpaceAndSplitGeometry=False,
                         sourceAfterPickerCancel={"returned":True,"readbacks":[{},{}]})
        refusal = dict(status="FAIL", reason="independentFixtureRequestedCancel", statusBeforeCleanup="FAIL",
                       reasonBeforeCleanup="independentFixtureRequestedCancel", fullScreenSplitView="BLOCKED", hostExit=1)
        config = dict(self.config, nativeSplitCancelFixture=n)
        def cancelled_ok(row, **change):
            product = dict(p, **refusal, events=p["events"][:-1]+[row])
            product.update(change)
            return host_split_observed(self.engine,config,product,cleanup,desktop,before,after)
        self.assertTrue(cancelled_ok(cancelled))
        self.assertFalse(cancelled_ok(cancelled, reason="productionRestoreIncomplete"))
        self.assertFalse(cancelled_ok(cancelled, independentWorkersAndHomeReturned=False))
        for change in (dict(pair=dict(withheld,issued=True)), dict(pair=dict(withheld,source=b["number"])),
                       dict(exitRequests=[{"issued":True}]), dict(exitRoute="unknownPairState"),
                       dict(tile=dict(cancelled["tile"],originalTile=dict(original,home=99))),
                       dict(sourceAfterPickerCancel={"returned":False,"readbacks":[]}),
                       dict(pickerCancellation=dict(implicit,issued=False)),
                       dict(pickerCancellation=dict(implicit,dividerReads=[dict(divider,sampleUptime=1)]*2)),
                       dict(pickerCancellation=dict(implicit,cancelFixtureNonce="unrelated"))):
            self.assertFalse(cancelled_ok(dict(cancelled,**change)))
