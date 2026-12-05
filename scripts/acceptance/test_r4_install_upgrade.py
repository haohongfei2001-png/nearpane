import copy
import json
from contextlib import nullcontext
from pathlib import Path
import sqlite3
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import uuid

import r4_install_upgrade as upgrade


class UpgradeTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name).resolve()
        self.active = str(uuid.uuid4())
        self.generation = self.root / "generations" / self.active
        self.genroot = self.generation / "Nearpane"
        self.genroot.mkdir(parents=True)
        (self.generation / "profile.version").write_bytes(b"Nearpane P5.3\n")
        (self.root / "writer.lock").touch()
        (self.root / "profile-index.json").write_text(json.dumps(dict(format=1, active=self.active, imports={})))
        self.rows = [dict(id=upgrade.TRAY, enabled=False, pinned=False), dict(id=upgrade.MUSIC, enabled=False, pinned=True)]
        self.write_config(self.rows)
        self.prefs = {"currentHost": {}, "anyHost": {"SUEnableAutomaticChecks":False, "SUAutomaticallyUpdate":False}}
        self.salt = uuid.uuid4().hex

    def write_config(self, rows):
        (self.genroot / "host-configuration.json").write_text(json.dumps(dict(edge="right", modules=rows)))

    def snapshot(self):
        return upgrade.profile(self.root, {}, None, self.prefs, self.salt)

    def test_original_module_order_preference_and_reset(self):
        old = self.snapshot()
        self.write_config([self.rows[0], dict(id=upgrade.SPACES, enabled=False, pinned=True), self.rows[1]])
        after = self.snapshot()
        upgrade.continuity(old, after)
        for key, value in (("modules", list(reversed(after["modules"]))), ("generation", [1,1]), ("root", [1,2]),
                           ("active", str(uuid.uuid4())), ("index", "changed"), ("preferences", {"anyHost":{}, "currentHost":{}})):
            altered = dict(after)
            altered[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                upgrade.continuity(old, altered)

    def test_data_survives_checkpoint_and_detects_edits_without_content_in_output(self):
        media = self.generation / "Riftlet/media"
        media.mkdir(parents=True)
        (media / "private-name.png").write_bytes(b"not exported")
        db = sqlite3.connect(self.generation / "Riftlet/queue.sqlite")
        self.addCleanup(db.close)
        db.execute("pragma journal_mode=wal")
        db.execute("create table assets (name)")
        db.execute("insert into assets values ('controlled-test-row')")
        db.commit()
        before = self.snapshot()
        db.execute("pragma wal_checkpoint(truncate)")
        after = self.snapshot()
        upgrade.continuity(before, after)
        self.assertEqual(after["data"]["personalFiles"], 1)
        self.assertNotIn("controlled-test-row", json.dumps(after))
        self.assertNotIn("private-name.png", json.dumps(after))
        db.execute("update assets set name='another test value'")
        db.commit()
        with self.assertRaisesRegex(ValueError, "data"):
            upgrade.continuity(before, self.snapshot())

    def test_changed_data_can_be_located_without_recording_names_or_values(self):
        folder = self.genroot / "Lyrics/Bindings"
        folder.mkdir(parents=True)
        file = folder / "a-private-song.json"
        file.write_text('{"artist":"a-private-artist","mode":1}')
        first = self.snapshot()
        file.write_text('{"mode":1,"artist":"a-private-artist"}')
        reordered = self.snapshot()
        key, = [k for k,v in first["dataFiles"].items() if v["kind"] == "Nearpane/Lyrics/Bindings/*"]
        self.assertNotEqual(first["dataFiles"][key]["digest"],reordered["dataFiles"][key]["digest"])
        self.assertEqual(first["dataFiles"][key]["jsonValueDigest"],reordered["dataFiles"][key]["jsonValueDigest"])
        with self.assertRaisesRegex(ValueError,"Original profile changed: data"):
            upgrade.continuity(first,reordered)
        file.write_text('{"mode":2,"artist":"a-private-artist"}')
        changed = self.snapshot()
        self.assertNotEqual(changed["dataFiles"][key]["jsonValueDigest"],first["dataFiles"][key]["jsonValueDigest"])
        self.assertNotIn("a-private-",json.dumps(changed))

    def test_only_the_exact_empty_boundary_journal_tolerates_reordered_keys(self):
        path = self.generation / upgrade.BOUNDARY_JOURNAL
        path.parent.mkdir(parents=True)
        path.write_bytes(upgrade.EMPTY_BOUNDARY_JOURNALS[0])
        first = self.snapshot()
        path.write_bytes(upgrade.EMPTY_BOUNDARY_JOURNALS[1])
        second = self.snapshot()
        upgrade.continuity(first,second,self.salt)
        for raw in (b'{"format":1,"windows":[1]}', b'{"format":1,"format":1,"windows":[]}',
                    b'{"format":1,"windows":[],"another":0}', b'{"format":true,"windows":[]}', b'{}'):
            path.write_bytes(raw)
            with self.subTest(raw=raw), self.assertRaisesRegex(ValueError,"Original profile changed: data"):
                upgrade.continuity(first,self.snapshot(),self.salt)
        path.write_bytes(upgrade.EMPTY_BOUNDARY_JOURNALS[1])
        (self.genroot/"user-file").write_bytes(b"different")
        with self.assertRaisesRegex(ValueError,"Original profile changed: data"):
            upgrade.continuity(first,self.snapshot(),self.salt)
        falsified = copy.deepcopy(second)
        falsified["data"]["digest"] = "a" * 64
        with self.assertRaisesRegex(ValueError,"Original profile changed: data"):
            upgrade.continuity(first,falsified,self.salt)
        with self.assertRaisesRegex(ValueError,"Original profile changed: data"):
            upgrade.continuity(first,second,"another salt")

    def test_old_four_file_receipt_requires_exact_full_inventories(self):
        path = self.generation / upgrade.BOUNDARY_JOURNAL
        path.parent.mkdir(parents=True)
        (path.parent/"owner.lock").touch()
        (self.generation/"Riftlet").mkdir()
        (self.generation/"Riftlet/instance.lock").touch()
        snapshots = []
        for raw in upgrade.EMPTY_BOUNDARY_JOURNALS:
            path.write_bytes(raw)
            snapshot = self.snapshot()
            del snapshot["dataFiles"]
            snapshots.append(snapshot)
        upgrade.continuity(*snapshots,self.salt)
        for key,value in (("count",5),("personalFiles",1),("digest","0"*64)):
            changed=copy.deepcopy(snapshots[1])
            changed["data"][key]=value
            with self.subTest(key=key), self.assertRaisesRegex(ValueError,"Original profile changed: data"):
                upgrade.continuity(snapshots[0],changed,self.salt)

    def test_redirect_and_tombstoned_old_package_refused(self):
        marker = self.genroot / "Modules" / (upgrade.MUSIC + ".removed")
        marker.parent.mkdir()
        marker.write_bytes(b"removed\n")
        (marker.parent / "Installed" / upgrade.MUSIC).mkdir(parents=True)
        with self.assertRaisesRegex(ValueError, "resurrected"):
            upgrade.module_state(marker.parent, {upgrade.MUSIC:{}}, None)
        (self.genroot / "redirected").symlink_to(self.root)
        with self.assertRaisesRegex(ValueError, "redirected"):
            upgrade.user_data(self.generation, self.salt)

    def test_wrong_hash_or_installer_not_qualified(self):
        ident = {"id":upgrade.HOST, "team":upgrade.TEAM,"feed":upgrade.FEED,"source":"a"*40, "version":"0.1.0",
                 "build":106,"host":"b"*64,"tree":"c"*64,"cdhash":"d"*40}
        expected = {"identity":ident,"dmgSHA256":"1"*64,"workerSHA256":"2"*64}
        package = {"version":"0.1.0","build":106,"sourceRevision":ident["source"],
                   "app":{"executableSHA256":ident["host"],"bundleTreeSHA256":ident["tree"],"hostCDHash":ident["cdhash"],
                          "spacesWorkerSHA256":expected["workerSHA256"]},
                   "artifacts":{"Nearpane-0.1.0-106-arm64.dmg":{"sha256":expected["dmgSHA256"]}}}
        upgrade.compare_target(expected,package)
        for key in ("host","tree","cdhash","source","team","feed","build"):
            other = copy.deepcopy(expected)
            other["identity"][key] = "foreign"
            with self.subTest(key=key), self.assertRaises(ValueError):
                upgrade.compare_target(other,package)
        with self.assertRaises(ValueError):
            upgrade.compare_target(dict(expected, dmgSHA256="0"*64),package)

    def test_catalog_and_sparkle_evidence_require_sha_admitted_attachments(self):
        data = {"observations":{"signed101Baseline":{"raw":"unindexed"}}}
        with self.assertRaisesRegex(ValueError, "Unhashed"):
            upgrade.verify_module_upgrade("r4_module_install_delete_and_101_upgrade",data,self.root,set(),{},None)
        with self.assertRaisesRegex(ValueError, "Missing real original"):
            upgrade.verify_run({"kind":"upgrade"}, {}, sparkle=True)

    def test_current_upgrade_is_bound_to_the_signed_donor_catalog_instead_of_a_historical_build(self):
        pin = dict(version="0.0.3", build=118, sourceRevision="a" * 40, catalogSHA256="b" * 64)
        package = dict(build=119, app=dict(predecessor=pin))
        prior = dict(version="0.0.3", build=118, source="a" * 40, catalogSHA256="b" * 64)
        upgrade.verify_published_predecessor(prior, package)
        for change in (dict(build=105), dict(build=113), dict(version="0.0.2"),
                       dict(source="c" * 40), dict(catalogSHA256="d" * 64)):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, "current predecessor"):
                upgrade.verify_published_predecessor(dict(prior, **change), package)
        for broken in (dict(build=118, app=dict(predecessor=pin)), dict(build=119, app={})):
            with self.assertRaisesRegex(ValueError, "current predecessor"):
                upgrade.verify_published_predecessor(prior, broken)

    def test_same_volume_exchange_keeps_the_original_inode_and_never_replays(self):
        # Sandbox copy/publish primitives only. No standard installation,
        # real DMG, signature, daily profile or GUI is involved.
        apps = self.root / "fixture-applications"
        apps.mkdir()
        location = apps / "Nearpane.app"
        location.mkdir()
        (location / "fixture").write_bytes(b"old")
        payload = self.root / "Nearpane.app"
        payload.mkdir()
        (payload / "fixture").write_bytes(b"new")
        output = self.root / "evidence"
        output.mkdir()
        (self.root/"Nearpane-0.1.0-106-arm64.dmg").touch()
        old = {"stamp":"old"}
        identity = {"version":"0.1.0","build":106,"stamp":"new"}
        def signed(app, _release):
            return {"old":old,"new":identity}[(app/"fixture").read_text()]
        salt = self.salt
        baseline = {"kind":"upgrade", "run":salt, "candidate":{"identity":identity},
                    "prior":old,"before":self.snapshot()}
        session = SimpleNamespace(root=self.root,state=lambda: {"hosts":[]},snapshot=lambda *args: baseline["before"])
        release = SimpleNamespace(signing=SimpleNamespace(check_continuity=lambda *args:None))
        original = upgrade.inode(location)
        with patch.object(upgrade.sys,"path",[str(upgrade.SCRIPTS),*upgrade.sys.path]):
            publisher = upgrade.importlib.import_module("publish-candidate")
        with patch.object(publisher,"require_stopped") as stopped, patch.object(upgrade,"APP",location), \
             patch.object(upgrade,"mounted",lambda path:nullcontext(payload)), \
             patch.object(upgrade,"signed_app",signed), patch.object(upgrade,"catalog_for",lambda app:{}), \
             patch.object(upgrade.sys,"path",[str(upgrade.SCRIPTS),*upgrade.sys.path]):
            upgrade.install_dmg(session,output,self.root,baseline,release)
            self.assertEqual(stopped.call_args.args[0],location)
            receipt = upgrade.document(output/"install-dmg.json")
            self.assertEqual(upgrade.inode(Path(receipt["stage"])/"Nearpane.app"),original)
            self.assertEqual((location/"fixture").read_bytes(),b"new")
            with self.assertRaisesRegex(ValueError, "fresh"):
                upgrade.install_dmg(session,output,self.root,baseline,release)

    def test_successor_requires_the_exact_installed_module_tree(self):
        seal = {"archive": "c"*64, "bundleTree":"d"*64, "worker":"1"*64}
        candidate = {"modules":{upgrade.SPACES:seal}}
        upgrade.compare_installed_modules({"installed":{upgrade.SPACES:dict(seal)}}, candidate)
        for field in seal:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError,"module tree"):
                upgrade.compare_installed_modules({"installed":{upgrade.SPACES:dict(seal, **{field:"2"*64})}}, candidate)

    def test_direct_upgrade_and_sparkle_are_separate_executions(self):
        prior = {"id":upgrade.HOST,"team":upgrade.TEAM,"feed":upgrade.FEED,"version":"0.0.0","build":101,
                 "source":"1"*40,"host":"2"*64,"cdhash":"3"*40,"publicKey":"test-key","tree":"4"*64}
        ident = dict(prior,version="0.1.0",build=106,source="5"*40,host="6"*64,cdhash="7"*40,tree="8"*64)
        subject = {"identity":ident,"dmgSHA256":"9"*64,"workerSHA256":"a"*64,"modules":{}}
        package = {"version":"0.1.0","build":106,"sourceRevision":ident["source"],
                   "app":{"executableSHA256":ident["host"],"bundleTreeSHA256":ident["tree"],"hostCDHash":ident["cdhash"],
                          "spacesWorkerSHA256":subject["workerSHA256"]},
                   "artifacts":{"Nearpane-0.1.0-106-arm64.dmg":{"sha256":subject["dmgSHA256"]},
                                "Nearpane-0.1.0-106-arm64.zip":{"sha256":"d"*64}}}
        def cycle(pid, signed):
            common = {"pid":pid,"birthSeconds":100,"birthMicros":pid}
            return {"live":dict(common, bundlePath=str(upgrade.APP), bundleID=upgrade.HOST,
                                executablePath=str(upgrade.APP/"Contents/MacOS/NearpaneHost"),
                                liveCDHash=signed["cdhash"],liveSignatureValid=True),
                    "exit":dict(common,normalRequestAccepted=True,kernelWaitStatus=0)}
        snap = self.snapshot()
        delivery = dict(source="finalStapledDMG",candidate=subject,run=self.salt,oldDirectory=[1,1],newDirectory=[1,2],
                        installedExactTree=True,originalRetained=True)
        run = {"run":self.salt,"kind":"upgrade","status":"PASS","canonicalInstallation":str(upgrade.APP),
               "candidate":subject,"before":snap,"after":snap,"restart":snap,"prior":prior,"installation":delivery,
               "cycles":[cycle(100,ident),cycle(110,ident)]}
        upgrade.verify_run(run,package,sparkle=False)
        with self.assertRaises(ValueError):
            upgrade.verify_run(run,package,sparkle=True)
        baseline = cycle(90,prior)
        proof = dict(feedSignatureVerified=True,archiveSignatureVerified=True,readyStatusAndInstallControl=True,
                     readyHostCDHash=prior["cdhash"],publicKey=ident["publicKey"],readyVersion=ident["version"],readyBuild=106,
                     feedSHA256="c"*64,archiveSHA256="d"*64,feedEndpoint="fixedPublic",oldLive=baseline["live"],oldQuit=baseline["exit"])
        signed = dict(run,kind="sparkle-public",installation=None,sparkle=proof)
        upgrade.verify_run(signed,package,sparkle=True)
        for key,value in (("archiveSHA256","e"*64),("readyBuild",105),("readyStatusAndInstallControl",False),
                          ("readyHostCDHash",ident["cdhash"]),("feedSignatureVerified",False),("feedEndpoint","signedEngineeringHTTPS")):
            with self.subTest(key=key), self.assertRaises(ValueError):
                upgrade.verify_run(dict(signed,sparkle=dict(proof,**{key:value})),package,sparkle=True)
        # The private path uses the actual sealed predecessor and the same
        # complete Sparkle observations, never a privileged legacy build100.
        official = dict(prior, version="0.0.1", build=105, catalogSHA256="a"*64)
        package["app"]["predecessor"] = dict(version=official["version"], build=official["build"],
            sourceRevision=official["source"], catalogSHA256=official["catalogSHA256"])
        binding = dict(predecessor=official, source=ident["source"], host=prior["host"], tree=prior["tree"],
                       feedURLSHA256="f"*64, feedSHA256=proof["feedSHA256"], archiveSHA256=proof["archiveSHA256"])
        engineering = dict(official, feed="signedEngineeringHTTPS", feedDigest="f"*64, privateMeasurement=binding)
        measured = dict(signed, kind="sparkle-engineering", prior=engineering,
                        sparkle=dict(proof, feedEndpoint="signedEngineeringHTTPS"))
        upgrade.verify_run(measured, package, sparkle=True)
        for changes in (dict(privateMeasurement=None), dict(build=100), dict(source="0"*40),
                        dict(catalogSHA256="0"*64), dict(feedDigest="0"*64)):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                upgrade.verify_run(dict(measured, prior=dict(engineering, **changes)), package, sparkle=True)
        wrong = copy.deepcopy(package)
        wrong["app"]["predecessor"]["sourceRevision"] = "0"*40
        with self.assertRaisesRegex(ValueError, "current predecessor"):
            upgrade.verify_run(measured, wrong, sparkle=True)

    def test_public_signed_feed_original_and_mutated(self):
        source = upgrade.ROOT / "website/updates/nearpane/appcast.xml"
        key = json.loads((upgrade.ROOT / "Dependencies/nearpane-update-channel.json").read_bytes())["ed25519PublicKey"]
        raw = source.read_bytes()
        signature, payload = upgrade.signed_feed_parts(raw)
        with self.assertRaises(ValueError):
            upgrade.signed_feed_parts(b" " + raw)
        body = self.root / "body"
        body.write_bytes(payload)
        binary = self.root / "readback"
        subprocess.run(["xcrun","swiftc","-parse-as-library",upgrade.HERE/"r4-install-readback.swift","-o",binary],check=True)
        args = [binary, "--verify-ed25519", key, signature, body]
        self.assertEqual(subprocess.run(args).returncode, 0)
        body.write_bytes(payload.replace(b"Nearpane",b"NearpanX"))
        self.assertNotEqual(subprocess.run(args).returncode, 0)


if __name__ == "__main__":
    unittest.main()
