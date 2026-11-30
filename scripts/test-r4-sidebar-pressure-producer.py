"""Reject disconnected signed Host, fixture roster, pressure projection and real AX scrolls."""
import copy
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
from uuid import uuid4

sys.path.insert(0,str(Path(__file__).parent/"acceptance/independent-stage"))
from signed_cohort import PRESSURE, disposable_mode
from r4_sidebar_evidence import pressure_projections


class PressureArms(unittest.TestCase):
    def test_fixture_mode_and_real_edges(self):
        self.assertEqual(set(PRESSURE.values()),{"top","bottom","left","right"})
        for name in PRESSURE:
            self.assertEqual(disposable_mode(name),("signed-cohort-pressure","pressure"))
        self.assertEqual(disposable_mode("full"),("signed-cohort","ordinary"))

    def packet(self):
        nonce,challenge,generation=(str(uuid4()) for _ in range(3))
        worker=dict(hostPID=500,hostBirth=9,hostCDHash="c"*40,generation=generation)
        original={(2,33,44),(2,33,45),(3,22,77)}
        all_docs=original|{(2,33,90+n) for n in range(5)}
        run={"stages":[],"homeBefore":"before","homeAfter":"after"}
        payload={"before":{},"after":{}}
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
                payload["scroll"]=dict(nonce=nonce,challenge=challenge,hostPID=500,hostBirth=9,hostCDHash="c"*40,
                                       event="signedSidebarScroll",action="AXIncrement",axis="horizontal",window=200,
                                       anchor=anchor,before=0,after=.12,start=start+3,end=start+4)
                payload["afterScroll"]=dict(payload[sample],start=start+5,end=start+6)
                stage.update(samples=[sample,"afterScroll"],scroll=["scroll"])
            run["stages"].append(stage)
        return run,payload,worker,nonce,original

    def test_real_receiver_action_and_three_originals_remain_bound_at_every_quantity(self):
        run,payload,worker,nonce,original=self.packet()
        with patch("r4_lifecycle_gate.check_readback",return_value=([2],{w:([1,2,3,4],2,True) for w in original})):
            pressure_projections(run,"top",payload.__getitem__,worker,nonce)
            for key,field,value in [("input3","originalGeneration",str(uuid4())),("input2","uptime",1),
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
