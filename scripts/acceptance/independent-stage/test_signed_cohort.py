import copy
from contextlib import ExitStack, nullcontext, redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import threading
import time
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
import uuid

import build as fixture_build
import signed_cohort as cohort


class SignedCohortTests(unittest.TestCase):
    def test_fixture_copies_keep_the_original_candidate_for_launch_and_abort_return(self):
        with tempfile.TemporaryDirectory() as temporary, ExitStack() as mocks:
            root = Path(temporary).resolve()
            app = root / "Candidate.app"
            host = app / "Contents/MacOS/NearpaneHost"
            host.parent.mkdir(parents=True)
            host.write_bytes(b"candidate")
            candidate = root / "package"
            candidate.mkdir()
            package = {"sourceRevision": "a" * 40, "app": {"bundleTreeSHA256": "tree", "hostCDHash": "b" * 40,
                       "executableSHA256": "bytes"}}
            (candidate / "package-verification.json").write_text(json.dumps(package))
            operator = root / "operator"
            operator.mkdir(mode=0o700)
            subject = {"hostCDHash": "b" * 40, "workerSHA256": "c" * 64}
            plan = {"subject": {"boot": str(uuid.uuid4())}, "opening": {"display": str(uuid.uuid4()), "protectedTopology": {}},
                    "cohort": {"home": 4, "neighbor": 5, "pair": [{"id": 4}, {"id": 5}]}}
            release, publisher = Mock(), Mock()
            release.qualification_subject.return_value = subject
            release.inventory_digest.return_value = "tree"
            release.sha.return_value = "bytes"
            release.arm64_cdhash.return_value = "signed"
            release.R4_PIN_KEY = "pin"
            release.info.return_value = {"pin": {}}
            def stage(_candidate, support):
                support.mkdir(mode=0o700)
                return subject
            release.stage_qualification_fixture.side_effect = stage
            tools = {name: {"bundle": root / (name + ".app"), "binary": root / name, "sha256": "bytes", "cdhash": "signed"}
                     for name in cohort.IDS}
            launch = Mock(side_effect=ValueError("stop after real fixture setup"), history=[])
            launcher = Mock(return_value=launch)
            returned = Mock(return_value=True)
            processes = [Mock(pid=i, poll=lambda: 0, returncode=0) for i in (21, 22)]
            def fixture(directory, process, nonce, count):
                return {"birth": 77, "bundle": cohort.IDS["Fixture" + directory.name], "signedFixtureMode": "ordinary",
                        "windows": [{"index": i, "number": process.pid * 10 + i} for i in range(count)]}
            args = SimpleNamespace(app=app, scenario="full", native_card_driver=None, native_card_sha256=None,
                    candidate=candidate, kit=root / "kit", kit_manifest_sha256="kit", operator=operator,
                    observer=root / "observer", check_only=False)
            replacements = {"Path": lambda value: root if value == "/private/tmp" else Path(value),
                    "os": SimpleNamespace(getuid=lambda: 501, geteuid=lambda: 501, environ={"NEARPANE_PUBLIC_PRESET": "spaces-r4"}, umask=os.umask),
                    "exclusive_activity": lambda _: nullcontext(), "quiet_enrollment": lambda *_: (plan, (0, 0)),
                    "sign_identity": lambda *_: subject["hostCDHash"], "kit_subject": lambda *_a, **_k: tools,
                    "quiet_authority": lambda _: {}, "hardware": lambda: (0, 0), "wait_fixture": fixture,
                    "stamp": lambda *_: 77, "baseline": lambda *_: {"original": True}, "PhaseLauncher": launcher,
                    "aborted_return": returned, "readback_configuration": lambda *_: {},
                    "close_fixture": lambda *_: {"command": "ownedWindowQuit", "exit": 0}, "twice": lambda *_: [{}, {}]}
            original_mask = os.umask(0o077)
            try:
                for key, value in replacements.items():
                    mocks.enter_context(patch.object(cohort, key, value))
                mocks.enter_context(patch.object(cohort.importlib, "import_module", side_effect=lambda name: release if name == "public-release" else publisher))
                mocks.enter_context(patch.object(cohort.subprocess, "run"))
                mocks.enter_context(patch.object(cohort.subprocess, "Popen", side_effect=processes))
                mocks.enter_context(patch.object(cohort.subprocess, "check_output", side_effect=["Mac17,3", "26A428", "System Integrity Protection status: enabled."]))
                mocks.enter_context(redirect_stdout(io.StringIO()))
                with self.assertRaisesRegex(ValueError, "see signed cohort receipts"):
                    cohort.run(args)
                self.assertEqual(launcher.call_args.kwargs["app"], app)
                self.assertEqual(returned.call_args.kwargs["app"], app)
                record = json.loads(next(operator.glob("measurement-*.json")).read_bytes())
                self.assertEqual(record["hostExecutable"], str(host))
                result = json.loads(Path(record["result"]).read_bytes())
                self.assertEqual(result["hostExecutable"], str(host))
                self.assertTrue(result["physicalReturn"])
                self.assertEqual(result["status"], "UNKNOWN")
            finally:
                os.umask(original_mask)

    def test_candidate_app_uses_the_actual_bundle_without_redirecting_to_the_daily_install(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            app = root/"Nearpane Beta.app"
            host = app/"Contents/MacOS/NearpaneHost"
            host.parent.mkdir(parents=True)
            host.write_bytes(b"candidate")
            self.assertEqual(cohort.candidate_app(app),app)
            alias = root/"Alias.app"
            alias.symlink_to(app,target_is_directory=True)
            for wrong in (alias,Path("Nearpane Beta.app"),host):
                with self.subTest(path=wrong),self.assertRaises(ValueError):
                    cohort.candidate_app(wrong)
            host.unlink()
            other = root/"other-host"
            other.write_bytes(b"candidate")
            host.symlink_to(other)
            with self.assertRaises(ValueError):
                cohort.candidate_app(app)

    def test_live_process_generation_comes_from_kernel(self):
        import sys
        child=subprocess.Popen([sys.executable,"-c","import time;time.sleep(20)"])
        try:
            stamp,parent=cohort.live_identity(child.pid,Path(sys.executable).resolve())
            self.assertGreater(stamp,0)
            self.assertEqual(parent,os.getpid())
            self.assertEqual(cohort.stamp(child,Path(sys.executable).resolve()),stamp)
            with self.assertRaises(ValueError):
                cohort.stamp(child,Path("/usr/bin/false"))
        finally:
            child.terminate()
            child.wait()
        with self.assertRaises(ValueError):
            cohort.stamp(child,Path(sys.executable).resolve())

    def test_signature_and_exclusive_atomic_handoff(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t)
            def openssl(*args):
                subprocess.run(["/usr/bin/openssl",*args],check=True,capture_output=True)
            # Unrelated throwaway test material, not a Nearpane authority.
            openssl("ecparam","-name","prime256v1","-genkey","-noout","-out",root/"k")
            openssl("ec","-in",root/"k","-pubout","-outform","DER","-out",root/"pub")
            (root/"req").write_bytes(b"test\n")
            openssl("dgst","-sha256","-sign",root/"k","-out",root/"sig",root/"req")
            sig,key=(root/"sig").read_bytes(),(root/"pub").read_bytes()
            cohort.verify_der(b"test\n",sig,key)
            with self.assertRaises(ValueError):
                cohort.verify_der(b"test",sig,key)
            dest=root/"grant.der"
            cohort.publish_der(dest,sig)
            self.assertEqual(dest.read_bytes(),sig)
            self.assertEqual(dest.stat().st_nlink,1)
            with self.assertRaises(OSError):
                cohort.publish_der(dest,b"replacement")
            self.assertEqual(dest.read_bytes(),sig)

    def test_exact_request_types_uuid_and_geometry(self):
        nonce=str(uuid.uuid4())
        expected={"schema":1,"hostPID":73,"nonce":nonce,"phase":"product","home":41,
                  "fixtures":[{"number":9,"frame":{"x":-2.0,"y":16,"width":12,"height":14}}]}
        def check(x):
            cohort.validate_request(json.dumps(x).encode(),expected)
        check(dict(expected,nonce=nonce.upper()))
        for mutated in ({"schema":True},{"hostPID":73.0},{"phase":"restartLifecycle"},{"home":43},{"extra":0},
                        {"nonce":str(uuid.uuid4())},{"fixtures":[]},{"fixtures":[{"number":9,"frame":{"x":0,"y":16,"width":12,"height":14}}]}):
            with self.subTest(mutated=mutated), self.assertRaises(ValueError):
                check(dict(expected,**mutated))
        with self.assertRaises(ValueError):
            cohort.validate_request(b'{"schema":1,"schema":2}',expected)

    def test_three_originals_require_exact_owner_and_cg_window(self):
        owners=[{"pid":10+i,"birth":20+i,"directory":"/"+str(i),"executable":"/bin/"+str(i),"cdhash":"a"*40,
                 "windows":[{"index":j,"number":n} for j,n in enumerate(ns)]} for i,ns in enumerate(((91,92),(93,)))]
        engine={"enrolledWindows":[{**f,**w,"frame":[32,88,220,150]} for f in owners for w in f["windows"]]}
        fixed=cohort.grants_for(owners,engine)
        self.assertEqual([p["role"] for p in fixed],["A","B"])
        self.assertEqual(fixed[0]["windows"][1],{"index":1,"number":92,"frame":{"x":32,"y":88,"width":220,"height":150}})
        for key,value in (("number",91),("birth",8),("pid",3),("index",0)):
            bad=copy.deepcopy(engine)
            bad["enrolledWindows"][1][key]=value
            with self.assertRaises(ValueError):
                cohort.grants_for(owners,bad)
        with self.assertRaises(ValueError):
            cohort.grants_for(owners,{"enrolledWindows":engine["enrolledWindows"]+engine["enrolledWindows"][:1]})

    def test_exclusive_original_request_can_finish_writing_to_same_inode(self):
        from unittest.mock import Mock
        with tempfile.TemporaryDirectory() as t:
            path=Path(t)/"r4-cohort-request.json"
            path.touch(mode=0o600)
            writer=threading.Timer(.05,lambda:path.write_bytes(b"{}"))
            writer.start()
            try:
                self.assertEqual(cohort.await_file(path,Mock(poll=lambda:None),time.monotonic()+2),b"{}")
            finally:
                writer.join()
            pending=path.with_name("r4-cohort-signature.pending")
            pending.touch(mode=0o600)
            with self.assertRaises(ValueError):
                cohort.await_file(pending,Mock(poll=lambda:None),time.monotonic()+2)

    def test_private_evidence_rejects_symlinks_shared_permissions_and_hardlinks(self):
        with tempfile.TemporaryDirectory() as t:
            p=Path(t)/"receipt"
            p.write_bytes(b"owned");p.chmod(0o600)
            self.assertEqual(cohort.raw_file(p,limit=5,private=True),b"owned")
            with self.assertRaises(ValueError):
                cohort.raw_file(p,limit=4,private=True)
            p.chmod(0o644)
            with self.assertRaises(ValueError):
                cohort.raw_file(p,limit=8,private=True)
            p.chmod(0o600)
            other=p.with_name("other")
            other.symlink_to(p)
            with self.assertRaises(OSError):
                cohort.raw_file(other,limit=8,private=True)
            other.unlink();os.link(p,other)
            with self.assertRaises(ValueError):
                cohort.raw_file(p,limit=8,private=True)


class ResignMeasurementKitTests(unittest.TestCase):
    def kit(self, root):
        apps = {}
        for name, identifier in fixture_build.KIT_IDENTIFIERS.items():
            app = name in ("FixtureA", "FixtureB", "Controller")
            bundle = root / (name + ".app" if app else name)
            executable = bundle / "Contents/MacOS" / name if app else bundle
            executable.parent.mkdir(parents=True, exist_ok=True)
            executable.write_bytes((name + " cloud input").encode())
            row = {"bundle": identifier, "executable": "/unavailable/runner/" + name,
                   "sha256": cohort.sha(executable.read_bytes())}
            if app:
                row["app"] = "/unavailable/runner/" + name + ".app"
                (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps({
                    "CFBundleIdentifier": identifier, "CFBundleExecutable": name}))
            apps[name] = row
        manifest = {"schema": 1, "apps": apps, "sourceRevision": "a" * 40, "sourceState": "clean",
                    "archiveSHA256": "b" * 64}
        (root / "build.json").write_text(json.dumps(manifest))
        return manifest

    def release(self, root):
        raw = (root / "build.json").read_bytes()
        def seal(bundle, identifier):
            self.assertEqual((root / "build.json").read_bytes(), raw)
            executable = bundle / "Contents/MacOS" / bundle.stem if bundle.suffix == ".app" else bundle
            executable.write_bytes(executable.read_bytes() + b" Developer ID seal")
        release = Mock()
        release.require = cohort.require
        release.source_state.return_value = ("a" * 40, "clean")
        release.sha = lambda path: hashlib.sha256(path.read_bytes()).hexdigest()
        release.signer.return_value = (Mock(side_effect=seal), True)
        release.arm64_cdhash.return_value = "c" * 40
        return release

    def test_relocated_kit_is_signed_without_compiling_and_accepted_by_the_existing_subject(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            before = self.kit(root)
            original = (root / "build.json").read_bytes()
            release = self.release(root)
            with patch.object(fixture_build.importlib, "import_module", return_value=release), \
                    patch.object(fixture_build.subprocess, "run") as run:
                result = fixture_build.resign(root, cohort.sha(original))
                run.assert_not_called()
                tools = cohort.kit_subject(root, result["buildManifestSHA256"], "a" * 40, release, feedback=True)
            after = json.loads((root / "build.json").read_bytes())
            self.assertEqual(after["signing"], "DEVELOPER_ID")
            self.assertEqual(result["archiveSHA256"], before["archiveSHA256"])
            self.assertEqual(after["sourceRevision"], before["sourceRevision"])
            self.assertEqual(release.signer.call_args.args, ("installed-product",))
            self.assertEqual(release.signer.return_value[0].call_count, 6)
            self.assertEqual(set(tools), set(cohort.IDS) | {"FeedbackFrames"})
            for name, row in after["apps"].items():
                self.assertTrue(Path(row["executable"]).is_relative_to(root))
                self.assertEqual(row["sha256"], release.sha(Path(row["executable"])))
                self.assertNotEqual(row["sha256"], before["apps"][name]["sha256"])
                if "app" in row:
                    self.assertEqual(Path(row["app"]), root / (name + ".app"))

    def test_invalid_cloud_input_is_rejected_before_any_signing(self):
        for case in ("digest", "source", "dirty", "missing", "bytes", "redirected", "adhoc"):
            with self.subTest(case=case), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary).resolve()
                manifest = self.kit(root)
                if case == "source":
                    manifest["sourceRevision"] = "d" * 40
                elif case == "missing":
                    del manifest["apps"]["FeedbackFrames"]
                (root / "build.json").write_text(json.dumps(manifest))
                original = (root / "build.json").read_bytes()
                release = self.release(root)
                if case == "dirty":
                    release.source_state.return_value = ("a" * 40, "modified")
                elif case == "bytes":
                    (root / "FeedbackFrames").write_bytes(b"changed")
                elif case == "redirected":
                    (root / "FeedbackFrames").rename(root / "redirected-binary")
                    (root / "FeedbackFrames").symlink_to(root / "redirected-binary")
                with patch.object(fixture_build.importlib, "import_module", return_value=release), self.assertRaises(ValueError):
                    fixture_build.resign(root, "0" * 64 if case == "digest" else cohort.sha(original),
                                         "-" if case == "adhoc" else "installed-product")
                release.signer.assert_not_called()
                self.assertEqual((root / "build.json").read_bytes(), original)

    def test_signing_failure_keeps_the_original_manifest_for_recovery(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            self.kit(root)
            original = (root / "build.json").read_bytes()
            release = self.release(root)
            seal = release.signer.return_value[0].side_effect
            count = 0
            def fail_second(bundle, identifier):
                nonlocal count
                count += 1
                if count == 2:
                    raise subprocess.CalledProcessError(1, "codesign")
                seal(bundle, identifier)
            release.signer.return_value[0].side_effect = fail_second
            with patch.object(fixture_build.importlib, "import_module", return_value=release), self.assertRaises(subprocess.CalledProcessError):
                fixture_build.resign(root, cohort.sha(original))
            self.assertEqual((root / "build.json").read_bytes(), original)
            self.assertEqual(list(root.glob(".build-*.json")), [])


if __name__=="__main__":
    unittest.main()
