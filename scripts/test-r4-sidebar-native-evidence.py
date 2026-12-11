#!/usr/bin/env python3
import copy
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import tempfile

from r4_sidebar_native_evidence import native_state, returned_windows, selected_group, selection_input
sys.path.insert(0,str(Path(__file__).parent/"acceptance"/"independent-stage"))
import signed_cohort
from signed_sidebar_native import checked_observer, frozen_release


class NativeOwnership(unittest.TestCase):
    def setUp(self):
        self.members = [dict(pid=p,birth=b,number=i,atHome=True,frameMatches=True,visible=True,minimized=False,
                             space=3,focused=i==21) for p,b,i in ((4,40,21),(4,40,22),(5,50,23))]
        self.keys = {(m["pid"],m["birth"],m["number"]) for m in self.members}
        self.off = dict(stageManagerEnabled=False,retainedPanelAX=True,regions=[7],panels=[dict(window=7)],nativeNotices=[],nativeThumbnail=None,
                        members=self.members,cards=[dict(identifier=f"current-desktop-window:{m['pid']}:{m['number']}",panel=7)
                                                   for m in self.members])
        self.on = dict(self.off,stageManagerEnabled=True,start=10,end=11,cards=[],nativeNotices=[7],nativeThumbnail=dict(
            managerExecutable="/System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager",
            managerPID=2,managerBirth=4,managerCDHash="a"*40,twin=12,role="AXButton",strip="sm.strip",cgAndAXHit=True,
            uptime=10.5,point=[20,30],buttonFrame=[0,0,50,50],members=[21,22]))

    def test_original_cards_actual_hint_and_signed_native_hit(self):
        panel = native_state(self.off,False,self.keys)
        self.assertEqual(native_state(self.on,True,self.keys,panel),7)
        for change in (dict(nativeNotices=[]),dict(retainedPanelAX=False),dict(panels=[dict(window=2)]),dict(cards=self.off["cards"][:1]),
                       dict(regions=[9]),dict(stageManagerEnabled=False),dict(members=self.members[:2])):
            with self.subTest(change=change), self.assertRaises(ValueError):
                native_state(dict(self.on,**change),True,self.keys,panel)
        for change in (dict(members=[21,99]),dict(members=[21,21]),dict(strip="sm.space"),dict(point=[50,0]),dict(cgAndAXHit=False),
                       dict(role="AXGroup"),dict(managerCDHash=""),dict(uptime=15)):
            with self.subTest(change=change), self.assertRaises(ValueError):
                native_state(dict(self.on,nativeThumbnail=dict(self.on["nativeThumbnail"],**change)),True,self.keys,panel)
        with self.assertRaises(ValueError):
            native_state(dict(self.off,cards=self.off["cards"][:2]),False,self.keys,panel)

    def test_home_reads_keep_original_navigation_and_windows_without_global_inventory_equality(self):
        topology = [dict(display="display",spaces=[dict(id=3,kind=0,current=1,uuid="home")])]
        worker = dict(pid=80,birth=800)
        rows = [dict(pid=m["pid"],birth=m["birth"],number=m["number"],frame=[0,31,400,300]) for m in self.members]
        baseline = dict(nonce="session",status="FOREIGN_BASELINE_OBSERVED",engineCreated=False,cleanup=True,
                        ordinaryHome=3,originalManagedDesktopTopology=topology,enrolledWindows=rows)
        windows = [dict(r,verified=True,identityMatches=True,foreignProcess=True,geometryPreserved=True,
                       expectedFrame=r["frame"],observedFrame=r["frame"],windowSpaceCount=1,spaceContainsWindow=True,
                       windowSpace=3,expectedSpace=3,expectedOnScreen=True,onScreen=True) for r in rows]
        observed = dict(worker,requested=True,verified=True,originalIdentityGone=True,
                        readBytes=0,readErrno=3,observedBirth=0)
        def read(start, inventory):
            return dict(schema=1,nonce="session",mode="home",status="INDEPENDENT_READBACK_PASS",windowWrites=0,cleanup=True,
                observations=[dict(uptime=start+i,verified=True,hostUnchanged=True,worker=observed,windows=windows,
                    observedSpaceInventory=inventory,originalInventoryRestored=False,originalManagedTopologyRestored=True,
                    managedBefore=topology,managedAfter=topology) for i in (0,.1)])
        opening, closing = read(1,[3,90]),read(2,[3,91])
        self.assertEqual(set(returned_windows(opening,closing,baseline,"session",worker)),self.keys)
        self.assertFalse(closing["observations"][0]["originalInventoryRestored"])
        for changed in (dict(baseline,nonce="other"),dict(baseline,originalManagedDesktopTopology=[]),
                        dict(baseline,enrolledWindows=rows[:2]),dict(baseline,ordinaryHome=4)):
            with self.subTest(),self.assertRaises(ValueError):
                returned_windows(opening,closing,changed,"session",worker)
        wrong = copy.deepcopy(closing)
        for sample in wrong["observations"]:
            for key in ("managedBefore","managedAfter"):
                sample[key] = [dict(display="display",spaces=[dict(id=3,kind=0,current=0,uuid="home")])]
        with self.assertRaises(ValueError):
            returned_windows(opening,wrong,baseline,"session",worker)

    def test_selection_uses_the_original_journal_and_two_actual_held_members(self):
        owner = dict(backend="spaces",generation="original")
        items = copy.deepcopy(self.members)
        for m in items[1:]: m.update(atHome=False,visible=False,space=9)
        sample = dict(status="SAMPLE",origin="sidebar",onlyEnrolledOrdinaryVisible=True,focusStable=True,desktop=dict(current=3),
                      metrics=dict(eligible=True,stageManager=False,overview=0),members=items)
        ledger = dict(owner=owner,version=1,owned=[dict(owner=owner,hidden=dict(window=m)) for m in items[1:]])
        selected_group(sample,ledger,owner,self.keys,3)
        for l, r in ((dict(ledger,owner=dict(owner,generation="second")),sample),(dict(ledger,owned=ledger["owned"][:1]),sample),
                     (ledger,dict(sample,origin="desktop")),(ledger,dict(sample,focusStable=False)),
                     (ledger,dict(sample,members=[dict(m,focused=False) for m in items]))):
            with self.subTest(), self.assertRaises(ValueError):
                selected_group(r,l,owner,self.keys,3)

    def test_controlled_card_binds_real_hit_focus_quiet_hardware_and_original_phase(self):
        nonce="d3cdf571-1ef9-4c99-a75d-30a363c78eae"; challenge="d718f832-1f7f-4401-8feb-78c23202a17a"
        card=dict(identifier="current-desktop-window:11:21",panel=43,frame=[0,2,54,30])
        host=dict(hostPID=51,hostBirth=200,hostCDHash="8"*40,hostExecutable="/Applications/Nearpane.app/Contents/MacOS/NearpaneHost")
        intent=dict(host,**card,nonce=nonce,challenge=challenge,driverSHA256="5"*64)
        counts=[12,7,0,8,20]
        action=dict(intent,event="ownershipCardAXPress",source="controlledAXPress",beforeHID=counts,issued=True,
                    ax=0,centerAXHit=True,center=[27,17],start=2,actionUptime=3,end=4)
        sample=dict(start=6,members=[dict(focused=True,pid=11,number=21)])
        hid=dict(source="controlledAXPress",before=counts,after=counts)
        def check(h=hid, a=action, selected=sample):
            selection_input(h,selected,controlled=(intent,a,dict(end=1,cards=[card]),host,nonce,challenge))
        check()
        for changed in (dict(ax=1),dict(hostPID=52),dict(challenge=nonce),dict(centerAXHit=False),dict(actionUptime=7),
                        dict(center=[30,20]),dict(panel=5)):
            with self.subTest(changed=changed),self.assertRaises(ValueError):
                check(a=dict(action,**changed))
        click=dict(before=counts,after=[13,*counts[1:]])
        selection_input(click,sample)   # Original physical evidence still replays.
        with self.assertRaises(ValueError): check(h=dict(hid,after=click["after"]))
        with self.assertRaises(ValueError): selection_input(hid,sample)
        with self.assertRaises(ValueError): check(selected=dict(sample,members=[dict(focused=True,pid=11,number=22)]))

    def test_observer_digest_and_boot_must_stay_pinned(self):
        tool = Path(__file__).resolve()
        pin = {"observerSHA256":"a"*64, "boot":"original"}
        with patch("signed_sidebar_native.subject",return_value=pin):
            self.assertEqual(checked_observer(tool,"a"*64,expected=pin),(tool,pin))
            for digest,expected in (("b"*64,pin),("a"*64,dict(pin,boot="other"))):
                with self.subTest(), self.assertRaises(ValueError):
                    checked_observer(tool,digest,expected=expected)

    def test_no_new_frozen_host_scenario_or_admission(self):
        plan = dict(cohort=dict(home=3,pair=[dict(id=3),dict(id=4)]),
                    opening=dict(display="display",protectedTopology=["original"]))
        fields = dict(schema=1,nonce="n",purpose="product",iterations=10,profile="p",output="o",
                      fixtures=[],r4Controller="c",systemHelper="s",operatorRapid=dict(nonce="n",home=3,
                          pair=plan["cohort"]["pair"],display="display",input=[],protectedTopology=["original"]))
        signed_cohort.validate_scenario(dict(fields,productScenario="physicalGestures"),plan,None,())
        with self.assertRaises(ValueError):
            signed_cohort.validate_scenario(dict(fields,productScenario="sidebarNativeOwnership"),plan,None,())
        self.assertEqual(signed_cohort.disposable_mode("physicalGestures"), signed_cohort.disposable_mode("sidebarNativeOwnership"))

    def test_observer_cannot_replace_the_frozen_release_source(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            (root/"package-verification.json").write_text('{"sourceRevision":"sealed"}')
            with patch("signed_sidebar_native.subprocess.check_output",side_effect=[str(root),"different"]):
                with self.assertRaisesRegex(ValueError,"exact clean candidate"):
                    frozen_release(root,root)
            with patch("signed_sidebar_native.subprocess.check_output",side_effect=[str(root),"sealed"," M scripts/public-release.py"]):
                with self.assertRaisesRegex(ValueError,"exact clean candidate"):
                    frozen_release(root,root)


if __name__ == "__main__":
    unittest.main()
