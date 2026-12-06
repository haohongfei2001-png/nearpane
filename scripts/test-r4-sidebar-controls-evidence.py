import copy
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
import uuid
from zipfile import ZipFile

import r4_sidebar_controls_evidence as controls


class ControlsTests(unittest.TestCase):
    def test_native_note_state_requires_explicit_menu_transition_and_retained_record(self):
        with tempfile.TemporaryDirectory() as t:
            p = Path(t).resolve()
            rid, nonce = str(uuid.uuid4()),str(uuid.uuid4())
            doc = {"schemaVersion":2,"records":[{"id":rid,"kind":"note","body":"private test value"}],"activeRecordID":rid}
            f = p/"sidebar-notebook.json"
            f.write_text(json.dumps(doc))
            before = controls.note_state(p,b"session")
            doc.pop("activeRecordID");f.write_text(json.dumps(doc))
            after = controls.note_state(p,b"session")
            row = dict(case="workspace-note",nonce=nonce,workerNonce=rid,before=before,after=after,
                       action=dict(case="workspace-note",nonce=nonce,start=1,end=3,window=11,editor="quick-notes-editor",
                                   action="结束当前记录",showMenu=1.6,press=2.0,axError=0,returnedControl="quick-notes-start"))
            controls.check_capture("workspace-note",row)
            self.assertNotIn("private test value",json.dumps(row))
            altered = copy.deepcopy(row);altered["after"]["recordsMAC"] = "wrong"
            with self.assertRaises(ValueError):
                controls.check_capture("workspace-note",altered)

    def test_real_files_and_missing_queue_is_distinguished_from_ax_omission(self):
        with tempfile.TemporaryDirectory() as t:
            p = Path(t).resolve()
            profile, tray = p/"Nearpane",p/"Riftlet"
            profile.mkdir(); files = tray/"files";files.mkdir(parents=True)
            for i in range(3):
                group = files/str(uuid.uuid4()); group.mkdir(); (group/f"private-local-file-{i}").write_bytes(b"test")
            original = controls.tray_state(profile)
            self.assertEqual(original["database"],"absentWithNoSidecars")
            self.assertNotIn("private-local-file",json.dumps(original))
            with sqlite3.connect(tray/"queue.sqlite") as db:
                db.execute("create table assets(id)")
                self.assertEqual(controls.tray_state(profile)["database"],"readOnlySQLite")
                db.execute("insert into assets values(1)");db.commit()
                with self.assertRaisesRegex(ValueError,"no screenshots"):
                    controls.tray_state(profile)

    def test_paused_copy_requires_same_ink_and_visible_real_glyph(self):
        n, rid = str(uuid.uuid4()),str(uuid.uuid4())
        a = {"start":3,"end":4,"window":9,"line":rid,"nonce":n,"hostPID":11,"hostBirth":222,"hostCDHash":"c","hostExecutable":"h"}
        sample = dict(a,event="sidebarControlRead",start=1,end=2,controls=[{"panel":9,"identifier":"voice-transcript-"+rid,
            "positiveVisibleTextRange":True,"readableFontPoints":15},{"panel":9,"identifier":"voice-capture-toggle","captureState":"paused"}])
        controls.readable_sample(sample,a)
        sample["controls"][1]["captureState"] = "standby"
        with self.assertRaises(ValueError):
            controls.readable_sample(sample,a)

    def test_actual_hosted_pressure_raw_replays_in_engineering_scope_only(self):
        archive = Path(__file__).resolve().parents[1]/"engineering/verification/independent-stage/sidebar-differences-81c4a5ca/raw-receipts.zip"
        with tempfile.TemporaryDirectory() as temp, ZipFile(archive) as z:
            root = Path(temp).resolve()
            r = next(n for n in z.namelist() if n.endswith("/runner-receipt.json"))
            packet = {"runner":r}
            for key,leaf in (("native","sidebar-pressure.json"),("copy","ax-voice-copy.json"),("toggle","ax-voice-capture-toggle.json")):
                packet[key] = str(Path(r).parent/"native"/leaf)
            paths = set(packet.values())
            for path in paths:
                z.extract(path,root)
            runner = json.loads((root/r).read_bytes()); packet["nonce"] = runner["session"]
            raw = controls.verify_controls("workspace-pressure",packet,root,paths,{"sourceRevision":runner["sourceCommit"]},None)
            self.assertEqual([s["groupCount"] for s in raw["scenes"]],[0,3,8,0])
            with self.assertRaises(ValueError):
                controls.verify_controls("workspace-pressure",dict(packet,nonce=str(uuid.uuid4())),root,paths,{"sourceRevision":runner["sourceCommit"]},None)
            with self.assertRaises(ValueError):
                controls.verify_controls("workspace-pressure",packet,root,paths,{"sourceRevision":"unrelated"},None)

    def test_signed_public_scope_requires_all_three_real_management_rows(self):
        n = str(uuid.uuid4())
        a = {"case":"release-preset","nonce":n,"start":1,"end":2,"window":10,"managementControl":"module-management","managedModuleIDs":sorted(controls.IDS)}
        row = {"case":a["case"],"nonce":n,"workerNonce":n,"action":a,"catalogIDs":sorted(controls.IDS)}
        controls.check_capture("release-preset",row)
        a["managedModuleIDs"].append("extra")
        with self.assertRaises(ValueError):
            controls.check_capture("release-preset",row)


if __name__ == "__main__":
    unittest.main()
