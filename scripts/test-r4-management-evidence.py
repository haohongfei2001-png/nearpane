from copy import deepcopy
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from uuid import uuid4

from r4_management_evidence import FAMILY, digest, inventory_hash, verify_management, verify_reads
from r4_sidebar_controls_evidence import CANON, HOST, IDS, verify_controls


class OrdinaryManagement(unittest.TestCase):
    def setUp(self):
        self.nonce=str(uuid4())
        self.code="b"*40
        host=dict(schema=1,nonce=self.nonce,hostPID=90,hostBirth=123,window=30,hostCDHash=self.code,hostExecutable=CANON)
        control=lambda module: dict(module=module,identifier="module-download-"+module,role="AXButton",
                                    frame=[2,3,40,12],exactAXHit=True,topWindow=30)
        rows=[control(m) for m in sorted(IDS)]
        base=dict(host, event="ordinaryManagementRead",originalAX=True,windowIdentifier="nearpane-main-window",
                  windowRole="AXStandardWindow",management="module-management",windowFrame=[0,0,190,200])
        receipt = {k:host[k] for k in ("hostExecutable","hostCDHash","hostPID","hostBirth")}
        receipt.update(signingIdentifier=HOST,team="ZB9D4T66QB",command=CANON)
        self.reads=[dict(base,start=4,end=5,controls=rows[:2]),dict(base,start=6,end=7,controls=rows[1:]),
                    dict(host,event="ordinaryManagementFinished",ordinaryLaunch=True,readCount=2,windowWrites=0,
                         openingIdentity=dict(receipt,uptime=3),closingIdentity=dict(receipt,uptime=8))]

    def test_user_scrolling_retains_original_signed_window_and_all_real_controls(self):
        self.assertEqual(verify_reads(self.reads,self.nonce,self.code)["window"],30)
        alternate = "/private/tmp/nearpane-beta/Nearpane Beta.app/Contents/MacOS/NearpaneHost"
        rows = deepcopy(self.reads)
        for row in rows:
            row["hostExecutable"] = alternate
        for key in ("openingIdentity","closingIdentity"):
            rows[-1][key].update(hostExecutable=alternate,command=alternate)
        self.assertEqual(verify_reads(rows,self.nonce,self.code)["hostExecutable"],alternate)
        rows[-1]["closingIdentity"]["command"] = CANON
        with self.assertRaises(ValueError):
            verify_reads(rows,self.nonce,self.code)
        for i, key, value in ((0,"windowIdentifier","other"),(1,"hostPID",93),(1,"window",32),(1,"start",4),
                              (1,"controls",[]),(1,"originalAX",False),(2,"ordinaryLaunch",False),(2,"windowWrites",1),
                              (2,"hostCDHash","c"*40)):
            raw=deepcopy(self.reads);raw[i][key]=value
            with self.subTest(index=i,key=key),self.assertRaises(ValueError):
                verify_reads(raw,self.nonce,self.code)
        for key,value in (("topWindow",99),("exactAXHit",False),("frame",[180,3,50,12]),("role","AXGroup"),
                          ("module","foreign")):
            raw=deepcopy(self.reads);raw[1]["controls"][1][key]=value
            with self.subTest(key=key),self.assertRaises(ValueError):
                verify_reads(raw,self.nonce,self.code)

    def test_only_the_original_pressable_module_deletion_link_is_accepted(self):
        rows=deepcopy(self.reads)
        control=rows[1]["controls"][0]
        control.update(role="AXLink",identifier="module-delete-"+control["module"],pressActionAvailable=True)
        verify_reads(rows,self.nonce,self.code)
        for change in (dict(pressActionAvailable=False),dict(identifier="module-download-"+control["module"])):
            invalid=deepcopy(rows)
            invalid[1]["controls"][0].update(change)
            with self.subTest(change=change),self.assertRaises(ValueError):
                verify_reads(invalid,self.nonce,self.code)

    def test_original_display_pixels_show_the_control_beneath_a_dock_rectangle(self):
        rows=deepcopy(self.reads); row=rows[1]; row["controls"]=deepcopy(row["controls"]); control=row["controls"][0]
        control["topWindow"]=6
        proof=dict(filter="exactDockWindow",dockPID=42,dockBirth=1234,dockWindow=6,dockLayer=20,
                   crop=control["frame"],original="a"*64,excludingDock="a"*64,repeated="a"*64,
                   excludingHost="b"*64,totalPixels=480,changedWithoutHost=300,centerDeltaWithoutHost=22,visible=True)
        control["composite"]=proof
        row.update(frontPID=90,visibleCandidates=[dict(identifier=control["identifier"],frame=control["frame"],topBundle="com.apple.dock",
                   topLayer=20,topNumber=6,topPID=42,hitPID=90,hitError=0,originalTopWindow=False,originalControlHit=True,composite=proof)])
        verify_reads(rows,self.nonce,self.code)
        for key,bad in (("excludingDock","c"*64),("excludingHost","a"*64),("repeated","d"*64),
                        ("centerDeltaWithoutHost",0),("changedWithoutHost",0),("dockWindow",30)):
            invalid=deepcopy(rows)
            invalid[1]["controls"][0]["composite"][key]=bad
            with self.subTest(key=key),self.assertRaises(ValueError):
                verify_reads(invalid,self.nonce,self.code)

    def test_catalog_and_process_belong_to_same_candidate_and_scoped_operation(self):
        package=dict(version="1.0",build=107,sourceRevision="7"*40,app=dict(hostCDHash=self.code,executableSHA256="4"*64),
                     modules=[dict(id=m) for m in sorted(IDS)])
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp).resolve()
            packet=dict(kind=FAMILY,nonce=self.nonce,catalog="catalog.json",info="Info.plist",reads="read.jsonl",
                        inventory="tree.json",closingSeal="return.json")
            paths={v for k,v in packet.items() if k not in {"nonce","kind"}}
            (root/"catalog.json").write_text(json.dumps(dict(format=1,hostBuild=107,modules=package["modules"])))
            (root/"Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=HOST,CFBundleShortVersionString="1.0",CFBundleVersion="107",
                  NearpaneSourceRevision=package["sourceRevision"],NearpaneSourceState="clean",NearpaneReleasePreset="1.0")))
            inv={"Contents/MacOS/NearpaneHost":{"sha256":package["app"]["executableSHA256"],"byteCount":1000}}
            for name,path in (("catalog.json","Resources/OfficialModules.json"),("Info.plist","Info.plist")):
                raw=(root/name).read_bytes()
                inv["Contents/"+path]=dict(sha256=digest(raw),byteCount=len(raw))
            (root/"tree.json").write_text(json.dumps(inv))
            package["app"]["bundleTreeSHA256"]=inventory_hash(inv)
            (root/"read.jsonl").write_text("\n".join(json.dumps(r) for r in self.reads))
            (root/"return.json").write_text(json.dumps(dict(nonce=self.nonce,hostPID=90,hostBirth=123,window=30,hostCDHash=self.code,
                bundleTreeSHA256=inventory_hash(inv),catalogSHA256=inv["Contents/Resources/OfficialModules.json"]["sha256"])))
            self.assertEqual(verify_controls("release-preset",packet,root,paths,package,None)["catalogIDs"],sorted(IDS))
            for kind in ("release-files","workspace-pressure","workspace-copy"):
                with self.subTest(kind=kind),self.assertRaises(ValueError):
                    verify_controls(kind,packet,root,paths,package,None)
            for key in ("executableSHA256","bundleTreeSHA256","hostCDHash"):
                wrong=deepcopy(package);wrong["app"][key]="0"*40
                with self.subTest(key=key),self.assertRaises(ValueError):
                    verify_management(packet,root,paths,wrong)
            with self.assertRaises(ValueError):
                verify_management(dict(packet,worker={"pid":90}),root,paths,package)
            (root/"catalog.json").write_text("{}")
            with self.assertRaises(ValueError):
                verify_management(packet,root,paths,package)


if __name__=="__main__":
    unittest.main()
