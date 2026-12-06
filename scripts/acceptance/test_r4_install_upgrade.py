import copy
import json
import os
from contextlib import nullcontext
from pathlib import Path
import sqlite3
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
import uuid

import r4_install_upgrade as upgrade
import r4_public_upgrade_cloud as public_upgrade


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
        ident = {"id":upgrade.HOST, "team":upgrade.TEAM,"feed":upgrade.BETA_FEED,"source":"a"*40, "version":"0.1.0",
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

    def test_zip_candidate_requires_original_archive_and_tree_without_mounting_dmg(self):
        app = self.root / "Nearpane.app"
        app.mkdir()
        worker = "a" * 64
        verified = dict(spacesWorkerSHA256=worker)
        archives = {}
        for suffix in ("dmg", "zip"):
            path = self.root / f"Nearpane-0.1.0-121-arm64.{suffix}"
            path.write_bytes(suffix.encode())
            archives[path.name] = dict(sha256=upgrade.artifact_hash(path), byteCount=path.stat().st_size)
        upgrade.dump(self.root / "package-verification.json", dict(app=verified, artifacts=archives))
        release = SimpleNamespace(VERSION="0.1.0", BUILD=121, qualification_subject=Mock(),
                                  verify_app=Mock(return_value=verified), inspect_installer=Mock())
        appcast = SimpleNamespace(verify_host_archive=Mock())
        zipped = self.root / "Nearpane-0.1.0-121-arm64.zip"
        with patch.object(upgrade, "signed_app", return_value={"signed": True}), \
             patch.object(upgrade, "public_module_seals", return_value={upgrade.SPACES:dict(worker=worker)}), \
             patch.object(upgrade.importlib, "import_module", return_value=appcast), \
             patch.object(upgrade, "mounted", side_effect=AssertionError("ZIP must not mount a DMG")), \
             patch.object(upgrade, "cmd", side_effect=AssertionError("No DMG commands in ZIP verification")):
            subject = upgrade.candidate(self.root, release, installer="zip")
            self.assertEqual(subject["zipSHA256"], archives[zipped.name]["sha256"])
            appcast.verify_host_archive.assert_called_once_with(zipped, app)
            release.qualification_subject.assert_called_once_with(self.root)
            release.inspect_installer.assert_not_called()
            appcast.verify_host_archive.side_effect = ValueError("App tree differs")
            with self.assertRaisesRegex(ValueError, "App tree differs"):
                upgrade.candidate(self.root, release, installer="zip")
            zipped.write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "Wrong final ZIP"):
                upgrade.candidate(self.root, release, installer="zip")

    def test_zip_predecessor_requires_sealed_public_feed_signatures_and_same_app(self):
        with patch.dict(os.environ, {"NEARPANE_PUBLIC_PRESET":"spaces-r4"}):
            appcast = upgrade.importlib.import_module("prepare-update-appcast")
        archive = self.root / "Nearpane-0.0.3-118-arm64.zip"
        archive.write_bytes(b"original ZIP")
        prior = dict(version="0.0.3", build=118, source="a"*40, catalogSHA256="b"*64, publicKey="public-key")
        pin = dict(version=prior["version"], build=prior["build"], sourceRevision=prior["source"], catalogSHA256=prior["catalogSHA256"])
        web = "https://github.com/haohongfei2001-png/nearpane"
        url = web + "/releases/download/nearpane-v0.0.3/" + archive.name
        website = dict(schemaVersion=1, product="Nearpane", status="READY_FOR_PUBLIC_READBACK", architecture="arm64",
                       version=prior["version"], build=prior["build"], sourceCommit=prior["source"],
                       releaseURL=web + "/releases/tag/nearpane-v0.0.3",
                       download=dict(url=url.removesuffix(".zip") + ".dmg", sha256="c"*64, bytes=100))
        signature = "A"*86 + "=="
        body = (f'<rss version="2.0" xmlns:sparkle="{appcast.SPARKLE_NS}"><channel><item>'
                '<sparkle:version>118</sparkle:version><sparkle:shortVersionString>0.0.3</sparkle:shortVersionString>'
                f'<enclosure url="{url}" length="{archive.stat().st_size}" sparkle:edSignature="{signature}"/>'
                '</item></channel></rss>').encode()
        feed = body + f'<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {len(body)}\n-->\n'.encode()
        originals = {"website/release.json":json.dumps(website).encode(), "website/updates/nearpane/appcast.xml":feed}
        inventory = dict(sources=[dict(source=kind, path=path, revision="d"*40, sha256=upgrade.digest(originals[path]),
                                      version=prior["version"], build=prior["build"])
                                 for kind, path in (("publicWebsite", "website/release.json"),
                                                    ("publicFeed", "website/updates/nearpane/appcast.xml"))])
        inventory_path = self.root / "Nearpane.app/Contents/Resources/Release/R4ReleaseInventory.json"
        inventory_path.parent.mkdir(parents=True)
        inventory_path.write_text(json.dumps(inventory))
        release = SimpleNamespace(BUILD=121, read_predecessor=Mock(return_value=(b"catalog", pin)),
                                  info=Mock(return_value={"NearpaneR4Predecessor":pin}), release_versions=appcast.release.release_versions)
        system = self.root / "system"
        def read_or_verify(*args, **kwargs):
            if args[0] == "git":
                self.assertEqual(args[:4], ("git", "-C", upgrade.ROOT, "show"))
                return originals[args[-1].split(":", 1)[1]]
            self.assertEqual(args[:4], (system, "--verify-ed25519", prior["publicKey"], signature))
            return b""
        with patch.object(upgrade, "signed_app", return_value=prior), \
             patch.object(upgrade, "cmd", side_effect=read_or_verify) as verify, \
             patch.object(appcast, "verify_host_archive") as tree, \
             patch.object(upgrade, "mounted", side_effect=AssertionError("ZIP must not mount a DMG")):
            observed, source = upgrade.predecessor_zip(archive, self.root, release, system)
            self.assertEqual(observed, prior)
            self.assertEqual(source, dict(url=url, sha256=upgrade.artifact_hash(archive), byteCount=archive.stat().st_size,
                                          feedSHA256=upgrade.digest(feed)))
            self.assertEqual(len([c for c in verify.call_args_list if c.args[0] == system]), 2)
            tree.assert_called_once_with(archive, upgrade.APP)
            with patch.object(release, "read_predecessor", return_value=(b"changed", dict(pin, catalogSHA256="e"*64))), \
                 self.assertRaisesRegex(ValueError, "Unsealed"):
                upgrade.predecessor_zip(archive, self.root, release, system)
            originals["website/updates/nearpane/appcast.xml"] = feed + b" "
            with self.assertRaisesRegex(ValueError, "Changed sealed"):
                upgrade.predecessor_zip(archive, self.root, release, system)
            originals["website/updates/nearpane/appcast.xml"] = feed
            def reject_signature(*args, **kwargs):
                if args[0] != "git":
                    raise ValueError("Signature rejected")
                return read_or_verify(*args, **kwargs)
            with patch.object(upgrade, "cmd", side_effect=reject_signature), self.assertRaisesRegex(ValueError, "Signature rejected"):
                upgrade.predecessor_zip(archive, self.root, release, system)
            tree.side_effect = ValueError("App tree differs")
            with self.assertRaisesRegex(ValueError, "App tree differs"):
                upgrade.predecessor_zip(archive, self.root, release, system)
            archive.write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "Wrong original public ZIP"):
                upgrade.predecessor_zip(archive, self.root, release, system)

    def test_zip_session_keeps_recorded_input_and_refuses_dmg_phase(self):
        package = self.root / "package"
        package.mkdir()
        evidence = self.root / "observations"
        evidence.mkdir(mode=0o700)
        subject = {"zipSHA256":"a"*64}
        base = dict(installer="zip", candidate=subject, kind="clean", uid=os.getuid())
        upgrade.dump(evidence / "before.json", base)
        session = SimpleNamespace()
        command = ["r4_install_upgrade.py", "install-zip", "--candidate", str(package), "--evidence", str(evidence)]
        with patch.dict(os.environ, {"NEARPANE_PUBLIC_PRESET":"spaces-r4"}), \
             patch.object(upgrade.sys, "argv", command), \
             patch.object(upgrade, "candidate_release_module", return_value="packager"), \
             patch.object(upgrade, "candidate", return_value=subject) as checked, \
             patch.object(upgrade, "Session", return_value=session), patch.object(upgrade, "install_package") as install:
            upgrade.main()
            checked.assert_called_once_with(package, "packager", installer="zip")
            install.assert_called_once_with(session, evidence, package, base, "packager")
            install.reset_mock()
            command[1] = "install-dmg"
            with self.assertRaisesRegex(ValueError, "different installation source"):
                upgrade.main()
            install.assert_not_called()

    def test_zip_extraction_verifies_before_readback_and_never_mounts(self):
        archive, app = self.root / "candidate.zip", self.root / "Nearpane.app"
        checked = SimpleNamespace(verify_host_archive=Mock())
        def extract(*args, **kwargs):
            self.assertEqual(args[:4], ("/usr/bin/ditto", "-x", "-k", archive))
            (Path(args[4]) / "Nearpane.app").mkdir()
        with patch.object(upgrade.importlib, "import_module", return_value=checked), \
             patch.object(upgrade, "cmd", side_effect=extract) as copied, \
             patch.object(upgrade, "mounted", side_effect=AssertionError("ZIP must not mount a DMG")):
            with upgrade.installer_contents(archive, app, "zip") as readback:
                self.assertTrue(readback.is_dir())
                checked.verify_host_archive.assert_called_once_with(archive, app)
            self.assertFalse(readback.parent.exists())
            copied.reset_mock()
            checked.verify_host_archive.side_effect = ValueError("Unsafe or different App archive")
            with self.assertRaisesRegex(ValueError, "Unsafe or different"):
                with upgrade.installer_contents(archive, app, "zip"):
                    self.fail("Unverified ZIP must not yield an App")
            copied.assert_not_called()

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
        ident = dict(prior,feed=upgrade.BETA_FEED,version="0.1.0",build=106,source="5"*40,host="6"*64,cdhash="7"*40,tree="8"*64)
        subject = {"identity":ident,"dmgSHA256":"9"*64,"workerSHA256":"a"*64,"modules":{}}
        package = {"version":"0.1.0","build":106,"sourceRevision":ident["source"],
                   "app":{"executableSHA256":ident["host"],"bundleTreeSHA256":ident["tree"],"hostCDHash":ident["cdhash"],
                          "spacesWorkerSHA256":subject["workerSHA256"]},
                   "artifacts":{"Nearpane-0.1.0-106-arm64.dmg":{"sha256":subject["dmgSHA256"]},
                                "Nearpane-0.1.0-106-arm64.zip":{"sha256":"d"*64,"byteCount":128}}}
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
        zip_subject = dict(subject, zipSHA256="d"*64)
        archive = dict(name="Nearpane-0.1.0-106-arm64.zip", sha256="d"*64, byteCount=128)
        zip_delivery = dict(delivery, source="finalSignedZIP", candidate=zip_subject, archive=archive)
        zip_run = dict(run, installer="zip", candidate=zip_subject, installation=zip_delivery)
        upgrade.verify_run(zip_run, package, sparkle=False)
        for change in (dict(source="finalStapledDMG"), dict(source="unknown"), dict(archive=None),
                       dict(archive=dict(archive, sha256="e"*64)), dict(archive=dict(archive, byteCount=127))):
            with self.subTest(change=change), self.assertRaises(ValueError):
                upgrade.verify_run(dict(zip_run, installation=dict(zip_delivery, **change)), package, sparkle=False)
        with self.assertRaises(ValueError):
            upgrade.verify_run(dict(zip_run, installer="dmg"), package, sparkle=False)
        with self.assertRaisesRegex(ValueError, "signed ZIP"):
            upgrade.verify_run(dict(zip_run, candidate=subject, installation=dict(zip_delivery, candidate=subject)), package, sparkle=False)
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


class PublicModuleCycleTests(unittest.TestCase):
    def test_continues_the_original_upgrade_through_the_existing_module_phase(self):
        with tempfile.TemporaryDirectory() as temporary:
            evidence = Path(temporary)
            installed = dict(candidate=dict(identity=dict(cdhash="a" * 40)),
                             before=dict(generation=[1, 2]),
                             restart=dict(moduleState=dict(installed={}, removed=[upgrade.TRAY])))
            cycle = dict(candidate=installed["candidate"], generation=[1, 2],
                         initial=installed["restart"]["moduleState"])
            session = Mock()
            live = dict(pid=123, birthSeconds=456, birthMicros=7)
            session.start.return_value = live
            session.state.return_value = dict(hosts=[])
            session.ui.side_effect = lambda target, window, action, *args: (
                dict(issued=True, axError=0) if action == "press" else
                dict(nodes=[dict(identifier="module-download-" + upgrade.SPACES)]))
            driver = ["python3", "r4_install_upgrade.py"]
            common = ["--candidate", evidence / "candidate", "--evidence", evidence]

            def modules(command, **kwargs):
                self.assertEqual(command, [*driver, "modules", *map(str, common), "--window", "99"])
                self.assertTrue(kwargs["check"])
                (evidence / "module-cycle.json").write_text(json.dumps(cycle))

            with patch.object(upgrade, "cmd") as command, \
                 patch.object(public_upgrade, "module_window", return_value=(99, {"main-nav-modules"})), \
                 patch.object(public_upgrade.subprocess, "run", side_effect=modules) as phase:
                self.assertEqual(public_upgrade.complete_module_cycle(session, installed, driver, common, evidence), cycle)
            session.start.assert_called_once_with(installed["candidate"]["identity"])
            command.assert_called_once_with("/usr/bin/open", upgrade.APP)
            session.ui.assert_any_call(live, 99, "press", "main-nav-modules")
            session.quit.assert_not_called()  # The successful modules phase already quit this Host.
            phase.assert_called_once()

            for changed in (dict(generation=[1, 3]), dict(initial=dict(installed={}, removed=[])),
                            dict(candidate=dict(identity=dict(cdhash="b" * 40)))):
                altered = dict(cycle, **changed)
                with self.subTest(changed=changed), patch.object(upgrade, "cmd"), \
                     patch.object(public_upgrade, "module_window", return_value=(99, {"module-download-" + upgrade.SPACES})), \
                     patch.object(public_upgrade.subprocess, "run", side_effect=lambda *a, **kw:
                                  (evidence / "module-cycle.json").write_text(json.dumps(altered))), \
                     self.assertRaisesRegex(ValueError, "original upgraded profile"):
                    public_upgrade.complete_module_cycle(session, installed, driver, common, evidence)

    def test_failed_module_input_keeps_the_failure_and_normally_closes_the_original_host(self):
        session = Mock()
        live = dict(pid=123)
        session.start.return_value = live
        session.state.return_value = dict(hosts=[live])
        session.ui.return_value = dict(issued=False, axError=-25204)
        installed = dict(candidate=dict(identity=dict(cdhash="a" * 40)))
        with patch.object(upgrade, "cmd"), \
             patch.object(public_upgrade, "module_window", return_value=(99, {"main-nav-modules"})), \
             patch.object(public_upgrade.subprocess, "run") as phase, \
             self.assertRaisesRegex(ValueError, "did not accept module navigation"):
            public_upgrade.complete_module_cycle(session, installed, [], [], Path("/unused"))
        phase.assert_not_called()
        session.quit.assert_called_once_with(installed["candidate"]["identity"], live)

    def test_only_101_can_request_the_linked_module_cycle(self):
        environment = dict(GITHUB_ACTIONS="true", RUNNER_ENVIRONMENT="github-hosted",
                           GITHUB_REPOSITORY=public_upgrade.REPO, NEARPANE_PUBLIC_PRESET="spaces-r4")
        with patch.object(public_upgrade.sys, "platform", "darwin"), \
             patch.object(public_upgrade.platform, "machine", return_value="arm64"), \
             patch.object(public_upgrade.os, "geteuid", return_value=501), patch.dict(os.environ, environment):
            for build in (105, 123):
                with self.subTest(build=build), self.assertRaisesRegex(ValueError, "original 101 upgrade"):
                    public_upgrade.measure(SimpleNamespace(build=build, hosted_management=False, module_cycle=True))


class CurrentPublishedZIPTests(unittest.TestCase):
    def test_current_manifest_comes_from_the_candidate_seal(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            release_root = root / "Nearpane.app/Contents/Resources/Release"
            release_root.mkdir(parents=True)
            go = dict(version="0.0.5",build=123,sourceCommit="a"*40)
            raw = json.dumps(go).encode()
            sealed = dict(source="publicWebsite",revision="b"*40,sha256=upgrade.digest(raw))
            (release_root / "R4ReleaseInventory.json").write_text(json.dumps(dict(sources=[sealed])))
            (root / "package-verification.json").write_text(json.dumps(dict(app=dict(predecessor=dict(
                version="0.0.5",build=123,sourceRevision="a"*40,catalogSHA256="c"*64)))))
            with patch.object(upgrade,"cmd",return_value=raw) as read:
                self.assertEqual(public_upgrade.public_manifest(root,123),go)
                self.assertEqual(read.call_args.args[-1],"b"*40+":website/release.json")
                read.return_value = json.dumps(dict(go,sourceCommit="d"*40)).encode()
                with self.assertRaises(ValueError):
                    public_upgrade.public_manifest(root,123)

    def test_published_zip_is_verified_before_any_predecessor_launch_without_building_it(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            app = root / "Applications/Nearpane.app"
            app.parent.mkdir()
            payload = b"original published ZIP"
            go = dict(version="0.0.5",build=123,sourceCommit="a"*40)
            identity = dict(version="0.0.5",build=123,source="a"*40)
            asset = dict(id=12,name="Nearpane-0.0.5-123-arm64.zip",state="uploaded",
                         size=len(payload),digest="sha256:"+upgrade.digest(payload))
            tag = dict(tag_name="nearpane-v0.0.5",target_commitish="a"*40,draft=False,prerelease=False,assets=[asset])
            def api(path, *, token, destination=None):
                if destination:
                    destination.write_bytes(payload)
                else:
                    return tag
            def command(*args):
                self.assertEqual(args[0],"/usr/bin/ditto")
                if "-x" in args:
                    (args[-1] / "Nearpane.app").mkdir()
                return b""
            session = SimpleNamespace(root=root/"Profiles",tools=root/"Tools")
            with patch.object(upgrade,"APP",app),patch.object(public_upgrade,"git_api",side_effect=api), \
                 patch.object(upgrade,"cmd",side_effect=command) as commands, \
                 patch.object(upgrade,"run_json",return_value=dict(cleanProductState=True)), \
                 patch.object(upgrade,"signed_app",return_value=identity), \
                 patch.object(upgrade,"predecessor_zip",return_value=(identity,{})) as verify:
                archive, found = public_upgrade.install_public_zip(root,"test-token",session,object(),go)
                self.assertEqual(found,identity)
                self.assertEqual(archive.read_bytes(),payload)
                self.assertEqual(verify.call_args.args[0],archive)
                self.assertEqual(verify.call_args.args[-1],session.tools/"system")
                self.assertEqual(commands.call_count,2)
                tag["target_commitish"] = "f"*40
                with self.assertRaises(ValueError):
                    public_upgrade.install_public_zip(root,"test-token",session,object(),go)
                self.assertEqual(commands.call_count,2)


if __name__ == "__main__":
    unittest.main()
