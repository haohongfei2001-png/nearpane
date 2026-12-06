import copy
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import time
import unittest
import uuid

import signed_cohort as cohort


class SignedCohortTests(unittest.TestCase):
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


if __name__=="__main__":
    unittest.main()
