"""Reject disconnected signed Host, fixture roster, pressure projection and real AX scrolls."""
import copy
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
from uuid import uuid4

sys.path.insert(0,str(Path(__file__).parent/"acceptance/independent-stage"))
from signed_cohort import PRESSURE, disposable_mode
from r4_sidebar_evidence import pressure_projections, pressure_scroll
from signed_sidebar_pressure import file_moves


class PressureArms(unittest.TestCase):
    def test_fixture_mode_and_real_edges(self):
        self.assertEqual(set(PRESSURE.values()),{"top","bottom","left","right"})
        for name in PRESSURE:
            self.assertEqual(disposable_mode(name),("signed-cohort-pressure","pressure"))
        self.assertEqual(disposable_mode("full"),("signed-cohort","ordinary"))

    def test_file_history_uses_measured_clip_and_can_return_along_either_axis(self):
        key="tray-saved-file-"+str(uuid4())
        anchor=dict(identifier=key,panel=200,frame=[3,4,20,20],viewport=[0,0,45,45])
        sample=dict(cards=[],controls=[anchor])
        action=dict(schema=1,anchor=key,window=200,action="AXValue",axis="vertical",direction="forward",
                    before=.25,after=.75,minimum=0,maximum=1,anchorFrame=anchor["frame"],viewport=anchor["viewport"])
        pressure_scroll(action,sample,"top")
        pressure_scroll(dict(action,axis="horizontal",direction="backward",after=.1,action="AXDecrement"),sample,"top")
        for field,wrong in (("window",201),("anchorFrame",[5,4,20,20]),("viewport",[0,0,80,45]),
                            ("direction","backward"),("action","AXDecrement"),("minimum",.5),("axis","unknown")):
            with self.subTest(field=field),self.assertRaises(ValueError):
                pressure_scroll(dict(action,**{field:wrong}),sample,"top")
        rail=dict(anchor,identifier="current-desktop-window:14:18")
        with self.assertRaises(ValueError):
            pressure_scroll(dict(action,anchor=rail["identifier"]),dict(sample,cards=[rail]),"top")
        sweep=[("vertical","forward"),("horizontal","forward"),("vertical","backward"),("horizontal","backward")]
        for frame,direction in (([3,40,20,20],("vertical","forward")),([-8,4,20,20],("horizontal","backward")),
                                ([40,4,20,20],("horizontal","forward")),([3,-15,20,20],("vertical","backward"))):
            self.assertEqual(file_moves({key:dict(anchor,frame=frame)},{key},sweep)[0],direction)
        self.assertEqual(file_moves({}, {key},sweep),sweep)

    def test_hidden_indicator_needs_real_input_and_independent_original_content_movement(self):
        key="file-board-item-"+str(uuid4())
        row=dict(identifier=key,panel=200,frame=[3,4,20,20],viewport=[0,0,45,45])
        first=dict(cards=[],controls=[row])
        second=dict(cards=[],controls=[dict(row,frame=[3,-8,20,20])])
        action=dict(schema=2,route="nativeViewport",anchor=key,window=200,axis="vertical",direction="forward",
                    action="AXScrollDownByPage",actionsRead=0,advertisedActions=["AXScrollDownByPage"],axError=0,
                    issued=True,beforeHID=[1,2,3,4,5],afterHID=[1,2,3,4,5],start=1,inputUptime=2,end=3,
                    anchorFrame=row["frame"],viewport=row["viewport"])
        pressure_scroll(action,first,"top",second)
        new=dict(row,identifier="file-board-item-"+str(uuid4()))
        pressure_scroll(action,first,"top",dict(cards=[],controls=[new]))
        with self.assertRaises(ValueError): pressure_scroll(action,first,"top")
        with self.assertRaises(ValueError): pressure_scroll(action,first,"top",first)
        with self.assertRaises(ValueError): pressure_scroll(action,first,"top",dict(cards=[],controls=[dict(row,frame=[3,8,20,20])]))
        for field,value in (("schema",1),("issued",False),("axError",-25204),("advertisedActions",[]),
                            ("afterHID",[1,2,3,4,6]),("inputUptime",4),("before",0),("window",201)):
            with self.subTest(field=field),self.assertRaises(ValueError):
                pressure_scroll(dict(action,**{field:value}),first,"top",second)
        group=dict(row,identifier="current-desktop-window:2:44")
        group_action=dict(action,anchor=group["identifier"])
        pressure_scroll(group_action,dict(cards=[group],controls=[]),"left",
                        dict(cards=[dict(group,frame=[3,-8,20,20])],controls=[]))
        with self.assertRaises(ValueError):
            pressure_scroll(group_action,dict(cards=[group],controls=[]),"top",dict(cards=[group],controls=[]))

    def test_private_wheel_records_posting_without_inventing_native_scrollbar_values(self):
        key="file-board-item-"+str(uuid4())
        row=dict(identifier=key,panel=200,frame=[3,4,20,20],viewport=[0,0,45,45])
        first=dict(cards=[],controls=[row]); second=dict(cards=[],controls=[dict(row,frame=[-8,4,20,20])])
        action=dict(schema=2,route="nativeViewport",anchor=key,window=200,axis="horizontal",direction="forward",
                    action="CGScrollWheel",actionsRead=0,advertisedActions=[],issued=True,posted=True,
                    sourceState="private",tap="session",inputPoint=[13,14],wheelDelta=-30,
                    beforeHID=[0]*5,afterHID=[0]*5,start=1,inputUptime=2,end=3,
                    anchorFrame=row["frame"],viewport=row["viewport"])
        pressure_scroll(action,first,"top",second)
        for field,value in (("posted",False),("sourceState","hid"),("tap","hid"),("wheelDelta",30),
                            ("inputPoint",[100,100]),("advertisedActions",["AXScrollRightByPage"]),("maximum",1)):
            with self.subTest(field=field),self.assertRaises(ValueError):
                pressure_scroll(dict(action,**{field:value}),first,"top",second)

    def packet(self):
        nonce,challenge,generation=(str(uuid4()) for _ in range(3))
        worker=dict(hostPID=500,hostBirth=9,hostCDHash="c"*40,generation=generation)
        original={(2,33,44),(2,33,45),(3,22,77)}
        all_docs=original|{(2,33,90+n) for n in range(5)}
        run={"stages":[],"homeBefore":"before","homeAfter":"after"}
        payload={"before":{},"after":{},"before-delivery/engine-result.json":dict(nonce=nonce,
            originalManagedDesktopTopology=[dict(display="display",spaces=[dict(id=2,kind=0,current=1,uuid="home")])])}
        for i,n in enumerate((0,3,8,0)):
            docs=original if n==3 else all_docs if n==8 else set()
            start=2+i*10
            input_key=f"input{i}"; sample=f"sample{i}"; states=[f"{i}-A",f"{i}-B"]
            native=[dict(pid=p,birth=b,number=w,group=str(uuid4()),frame=[1,2,3,4]) for p,b,w in sorted(docs)]
            payload[input_key]=dict(nonce=nonce,challenge=challenge,hostPID=500,hostBirth=9,count=n,originalGeneration=generation,
                                    groups=native,request=str(uuid4()),edge="top",uptime=start)
            for file,(pid,birth) in zip(states,((2,33),(3,22))):
                payload[file]=dict(pid=pid,birth=birth,signedFixtureMode="pressure",nonce=nonce,
                                   windows=[dict(number=w,visible=(p,b,w) in docs,miniaturized=False,frame=[1,94,3,4])
                                            for p,b,w in sorted(docs|original) if p==pid])
            anchor="current-desktop-window:2:44"
            panel_row={"identifier":anchor,"panel":200,"viewport":[0,0,30,30],"frame":[0,0,20,20]}
            payload[sample]=dict(start=start+1,end=start+2,display=[0,0,150,100],additionalOrdinaryCount=0,documents=native,controls=[],cards=[panel_row])
            stage=dict(samples=[sample],fixtures=states,scroll=[],projection=input_key)
            if n==8:
                payload["scroll"]=dict(schema=1,nonce=nonce,challenge=challenge,hostPID=500,hostBirth=9,hostCDHash="c"*40,
                                       event="signedSidebarScroll",action="AXIncrement",axis="horizontal",window=200,
                                       anchor=anchor,before=0,after=.12,start=start+3,end=start+4)
                payload["afterScroll"]=dict(payload[sample],start=start+5,end=start+6)
                stage.update(samples=[sample,"afterScroll"],scroll=["scroll"])
            run["stages"].append(stage)
        return run,payload,worker,nonce,original

    def test_real_receiver_action_and_three_originals_remain_bound_at_every_quantity(self):
        run,payload,worker,nonce,original=self.packet()
        with patch("r4_lifecycle_gate.check_readback",return_value=([2],{w:([1,2,3,4],2,True) for w in original})) as readback:
            pressure_projections(run,"top",payload.__getitem__,worker,nonce)
            self.assertEqual([call.kwargs["managed_topology"] for call in readback.call_args_list],
                             [payload["before-delivery/engine-result.json"]["originalManagedDesktopTopology"]]*2)
            for key,field,value in [("before-delivery/engine-result.json","nonce",str(uuid4())),
                    ("before-delivery/engine-result.json","originalManagedDesktopTopology",[]),
                    ("input3","originalGeneration",str(uuid4())),("input2","uptime",1),
                    ("input2","groups",payload["input1"]["groups"]),("2-A","signedFixtureMode","ordinary"),
                    ("2-B","nonce",str(uuid4())),("sample2","display",[0,0,150,110]),("sample2","additionalOrdinaryCount",1),("sample2","documents",[]),
                    ("scroll","window",201),("scroll","start",0),("scroll","hostPID",510),
                    ("scroll","after",0),("scroll","anchor","current-desktop-window:2:99")]:
                changed=copy.deepcopy(payload)
                changed[key][field]=value
                with self.subTest(key=key,field=field),self.assertRaises(ValueError):
                    pressure_projections(run,"top",changed.__getitem__,worker,nonce)


if __name__=="__main__":
    unittest.main()
