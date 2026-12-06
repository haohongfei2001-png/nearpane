"""Exercise the offline geometry join. Cryptographic and worker raw replay have their own tests."""
import copy
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from uuid import uuid4

sys.path.insert(0,str(Path(__file__).parent/"acceptance/independent-stage"))
from signed_cohort import disposable_mode, validate_scenario
from r4_sidebar_evidence import actual_visible_and_held, member_bounds, verify_geometry_cases, verify_member_frame


class GeometryCases(unittest.TestCase):
    def test_single_window_fills_the_canvas_without_cropping_its_offscreen_pixels(self):
        original = dict(frame=[-230,70,100,60],cgFrame=[-230,70,100,60])
        canvas = dict(panel=9,frame=[40,80,200,100])
        tile = dict(panel=9,frame=[40+50/3,80,500/3,100])
        content = member_bounds([original])
        verify_member_frame(tile,original,canvas,content)
        for changed in (dict(tile,panel=10),dict(tile,frame=[40+50/3+2,80,500/3,100]),
                        dict(tile,frame=[40+50/3,80,400/3,100])):
            with self.subTest(changed=changed),self.assertRaises(ValueError):
                verify_member_frame(changed,original,canvas,content)
        with self.assertRaises(ValueError):
            verify_member_frame(tile,dict(original,cgFrame=[-228,70,100,60]),canvas,content)

    def test_visible_pair_uses_actual_group_control_and_two_live_members(self):
        group,held_id,generation=(str(uuid4()) for _ in range(3))
        member_ids=[str(uuid4()) for _ in range(3)]
        windows=[dict(pid=20+i%2,birth=200+i%2,number=40+i) for i in range(3)]
        rosters=[dict(w,visible=i<2,atHome=i<2,space=2 if i<2 else 7,minimized=False) for i,w in enumerate(windows)]
        sample=dict(stageManagerEnabled=False,home=2,members=rosters,cards=[{"identifier":s} for s in
            ("stage-group-select:"+group,"native-held-group:"+held_id,"held-window:"+member_ids[2])])
        def wal(indices,key):
            return dict(owner={"generation":generation},owned=[dict(original={"window":windows[i]},
                hidden={"window":windows[i],"hiddenSpaceID":7},group=key,member=member_ids[i]) for i in indices])
        original,following=wal([2],held_id),wal([0,1],group)
        actual_visible_and_held(sample,original,following,group,generation)
        for case in ("historical","mixedMembership","wrongGeneration","duplicateCard"):
            row=copy.deepcopy(sample); later=copy.deepcopy(following)
            if case=="historical": row["cards"][0]["identifier"]="observed-window-group:"+group
            if case=="mixedMembership": row["members"][2].update(visible=True,atHome=True,space=2)
            if case=="wrongGeneration": later["owner"]["generation"]=str(uuid4())
            if case=="duplicateCard": row["cards"].append({"identifier":"native-held-group:"+group})
            with self.subTest(case=case),self.assertRaises(ValueError):
                actual_visible_and_held(row,original,later,group,generation)

    def test_signed_scope_requires_product_phase_with_original_fields(self):
        display = str(uuid4())
        plan = dict(cohort=dict(home=11,pair=[dict(id=11,uuid=str(uuid4())),dict(id=12,uuid=str(uuid4()))]),
                    opening=dict(display=display,protectedTopology=dict(screens=[
                        dict(display=display,bounds=[0,0,1920,1080],scale=2,rotation=0)],otherDisplays=[])))
        counters = (1,2,3,4,5)
        base = dict(schema=1,nonce=str(uuid4()),purpose="product",iterations=10,profile="profile",output="phase",
                    fixtures=[],r4Controller="Controller",systemHelper="SplitViewHelper")
        base["operatorRapid"] = dict(nonce=base["nonce"],home=11,pair=plan["cohort"]["pair"],display=display,
                                     input=list(counters),protectedTopology=plan["opening"]["protectedTopology"])
        for name in ("sidebarPairGeometry","sidebarOverlapGeometry"):
            self.assertEqual(disposable_mode(name),("signed-cohort-geometry","geometry"))
            config = dict(base,productScenario=name)
            validate_scenario(config,plan,None,counters)
            for bad in (dict(config,purpose="restartLifecycle"),dict(config,stageWriter=True)):
                with self.assertRaises(ValueError):
                    validate_scenario(bad,plan,None,counters)

    def test_original_case_owner_press_and_geometry(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        indexed = {}
        def add(name, content):
            indexed[name] = copy.deepcopy(content)
            (root/name).write_text(json.dumps(content))
            return name
        cases = []
        returned = {}
        def check_home(raw, nonce, worker, mode):
            return [10], returned[worker["generation"]]
        for kind in ("singleton","pair","overlap"):
            nonce, group, generation = map(str,(uuid4(),uuid4(),uuid4()))
            ids = [str(uuid4()) for _ in range(3)]
            worker = dict(hostPID=30,hostBirth=31,hostExecutable="/Applications/Nearpane.app/Contents/MacOS/NearpaneHost",
                          hostCDHash="1"*40,generation=generation)
            owner = dict(generation=generation)
            boxes = [[0,0,35,40], [14 if kind=="overlap" else 50,12,44,50], [5,62,20,30]]
            # Explicit expected image bounds for a 100x100 inner canvas. Each
            # composition shares one transform; the unrelated third window is excluded.
            projected = {
                "singleton": [[6.25,0,87.5,100],boxes[1]],
                "pair": [[0,17.0213,37.2340,42.5532],[53.1915,29.7872,46.8085,53.1915]],
                "overlap": [[3.2258,0,56.4516,64.5161],[25.8065,19.3548,70.9677,80.6452]],
            }[kind]
            members = [dict(pid=101+i,birth=80+i,number=21+i,frame=r,cgFrame=r,visible=True,atHome=True,
                            minimized=False,space=10) for i,r in enumerate(boxes)]
            selected = 0 if kind=="singleton" else 1
            parked = {i for i in range(selected+1)}
            records, tiles = [], []
            for i in parked:
                window = {k:members[i][k] for k in ("pid","birth","number")}
                life = str(uuid4())
                records.append(dict(group=group,member=ids[i],original=dict(lifetime=life,window=window),
                                    hidden=dict(lifetime=life,window=window,hiddenSpaceID=13)))
                tiles.append(dict(panel=9,identifier="held-window:"+ids[i],frame=projected[i]))
            ledger = dict(owner=owner,pending=None,owned=records)
            base = dict(schema=1,event="sidebarGroupRead",nonce=nonce,home=10,stageManagerEnabled=False,
                        display=[0,0,100,100],**{k:v for k,v in worker.items() if k!="generation"})
            display = str(uuid4())
            container = "native-window-group:" + group
            children = ["native-space-window:" + f"{display}:10:{m['pid']}:{m['number']}" for m in members[:2]]
            visible_cards = [dict(identifier=container,panel=9,frame=[-8,-8,116,116]),
                             dict(identifier="stage-group-select:"+group,parentGroup=container,panel=9,frame=[-8,-8,116,116])]
            visible_cards.extend(dict(identifier=child,parentGroup=container,panel=9,frame=projected[i])
                                 for i,child in enumerate(children))
            before = dict(base,start=1,end=2,displayID=display,frontToBack=[21,22,23],
                          members=[dict(m,visible=i in parked,atHome=i in parked) for i,m in enumerate(members)],
                          cards=visible_cards,intersections=[dict(members=children,point=[40,30],axStatus=0,receiver=children[0])])
            held = dict(base,start=3,end=4,frontToBack=[],members=[
                dict(m,visible=i not in parked,atHome=i not in parked,space=13 if i in parked else 10) for i,m in enumerate(members)],
                cards=[dict(panel=9,identifier="native-held-group:"+group,frame=[0,0,100,100]),*tiles],intersections=[
                    dict(members=["held-window:"+m for m in ids[:2]],point=[40,30],axStatus=0,receiver="held-window:"+ids[0])])
            restored = dict(base,start=7,end=8,frontToBack=[members[selected]["number"],21] if selected else [21],
                            members=[dict(m,focused=i==selected,visible=i in parked,atHome=i in parked) for i,m in enumerate(members)])
            restored2 = dict(restored,start=9,end=10)
            case = dict(nonce=nonce,group=group,selectedMember=ids[selected],generation=generation,worker=worker,checkpoints=[])
            for step,row in zip(("visible","held","restored1","restored2"),(before,held,restored,restored2),strict=True):
                prefix = kind+"-"+step
                request = dict(hostPID=30,hostBirth=31,nonce=nonce,generation=generation,group=group,selected=ids[selected],step=step,
                               **{"case":kind})
                file = add(prefix+".json",row)
                point = dict(sample=file,request=add(prefix+".request",request),wal=add(prefix+".wal",ledger))
                case["checkpoints"].append(point)
                if step in ("visible","held"):
                    case[step] = file
                else:
                    case.setdefault("restored",[]).append(file)
                if step == "held":
                    case["ledger"] = point["wal"]
            target = "held-window:"+ids[selected]
            case.update(homeRead=add(kind+"home",{}),
                        press=add(kind+"press",dict(status="ISSUED",issued=True,axError=0,nonce=nonce,selectedIdentifier=target,
                                                    actionStartedUptime=5,actionReturnedUptime=6)),
                        pressRequest=add(kind+"pressRequest",dict(nonce=nonce,identifiers=[target],host=dict(pid=30,birth=31))))
            returned[generation] = {(m["pid"],m["birth"],m["number"]):(tuple(m["frame"]),10,True) for m in members}
            cases.append(case)
        def replay():
            verify_geometry_cases({"cases":cases},root,set(indexed),{},None)
        with patch("r4_lifecycle_gate.verify_worker_archive",side_effect=lambda w,*a,**kw:{"owner":{"generation":w["generation"]}}), \
             patch("r4_lifecycle_gate.check_readback",side_effect=check_home):
            replay()
            for case, mutation in (
                ("pair", lambda r: r["cards"].pop()),
                ("pair", lambda r: r["cards"].append(dict(identifier="current-desktop-window:101:21"))),
                ("pair", lambda r: r["cards"][-1].update(parentGroup="native-window-group:"+str(uuid4()))),
                ("pair", lambda r: r["cards"][-1].update(identifier="native-space-window:other:10:102:22")),
                ("pair", lambda r: r["cards"][-1].update(frame=r["cards"][-2]["frame"])),
                ("pair", lambda r: r["cards"][-1].update(panel=12)),
                ("pair", lambda r: r.update(display=[0,0,0,100])),
                ("pair", lambda r: r["cards"][1].update(frame=[0,0,100,100])),
                ("pair", lambda r: r["cards"][-1].update(frame=r["members"][1]["frame"])),
                ("overlap", lambda r: r["intersections"][0].update(receiver=r["cards"][-1]["identifier"])),
            ):
                with self.subTest(case=case,mutation=mutation):
                    path = case + "-visible.json"
                    changed = copy.deepcopy(indexed[path])
                    mutation(changed)
                    (root/path).write_text(json.dumps(changed))
                    with self.assertRaises(ValueError): replay()
                    (root/path).write_text(json.dumps(indexed[path]))
            for kind in ("singleton","pair","overlap"):
                with self.subTest(old_display_projection=kind):
                    path = kind + "-held.json"
                    changed = copy.deepcopy(indexed[path])
                    for tile, original in zip(changed["cards"][1:],indexed[kind+"-visible.json"]["members"]):
                        tile["frame"] = original["frame"]
                    (root/path).write_text(json.dumps(changed))
                    with self.assertRaises(ValueError): replay()
                    (root/path).write_text(json.dumps(indexed[path]))
            for key,field,value in ((cases[1]["checkpoints"][0]["wal"],"owner",{"generation":cases[0]["generation"]}),
                                    (cases[2]["press"],"actionStartedUptime",3),(cases[0]["press"],"issued",False)):
                with self.subTest(field=field):
                    original = indexed[key]
                    (root/key).write_text(json.dumps(dict(original,**{field:value})))
                    with self.assertRaises(ValueError): replay()
                    (root/key).write_text(json.dumps(original))


if __name__ == "__main__":
    unittest.main()
