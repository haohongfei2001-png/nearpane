import base64
import copy
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import uuid

from r4_cohort_evidence import verify_worker_grant


def digest(data):
    return hashlib.sha256(data).hexdigest()


class CohortRawEvidence(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="unit-r4-cohort-replay-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.paths = set()
        self.nonce,self.challenge,self.evidence,self.boot = [str(uuid.uuid4()) for _ in range(4)]
        self.folder = "host." + self.challenge
        self.profile = "/private/tmp/nearpane-r4-product." + self.nonce + "/profile"
        self.worker = dict(workerExecutable=self.profile + "/Nearpane/Modules/Installed/com.holdsnow.nearpane.desktop/Spaces.nearmodule/Contents/Helpers/NearpaneSpacesEngine",
                           hostCDHash="a"*40,hostPID=123,hostBirth=1234)
        self.record = {"owner":{"evidence":self.evidence},"bootID":self.boot}
        def run(*args):
            return subprocess.check_output(["/usr/bin/openssl",*args],cwd=self.root,stderr=subprocess.DEVNULL)
        self.openssl = run
        run("ecparam","-name","prime256v1","-genkey","-noout","-out","test-key")
        public = run("pkey","-in","test-key","-pubout","-outform","DER")
        self.package = {"sourceRevision":"1"*40,"app":dict(qualificationPublicKeyDER=base64.b64encode(public).decode(),
                            qualificationPublicKeySHA256=digest(public),qualificationEvidenceID=self.evidence,spacesWorkerSHA256="b"*64)}
        f = {"x":10,"y":20,"width":300,"height":400}
        fixtures = [dict(role=role,pid=p,birth=p+1000, directory=role,executable=role+"/fixture",
                         windows=[dict(index=i,number=n,frame=f) for i,n in enumerate(numbers)])
                    for role,p,numbers in (("A",100,[81,82]),("B",101,[83]))]
        self.windows = {(p["pid"],p["birth"],w["number"]):((10,20,300,400),13,True) for p in fixtures for w in p["windows"]}
        config = json.dumps(dict(nonce=self.nonce,profile=self.profile,purpose="product",fixtures=fixtures)).encode()
        self.save(self.folder+"/config.json",config)
        grant = dict(schema=1,purpose="nearpane.r4.signed-product-cohort.v1",phase="product",nonce=self.nonce,challenge=self.challenge,
                     evidenceID=self.evidence,bootID=self.boot,hostPID=123,hostBirth=1234,hostCDHash="a"*40,profile=self.profile+"/Nearpane",
                     profileInode=8,profileDevice=7,scope={"display":self.boot,"nativeSpace":self.challenge},controllerSHA256="c"*64,home=13,sourceRevision="1"*40,workerSHA256="b"*64,configurationSHA256=digest(config),fixtures=fixtures)
        message = json.dumps(grant).encode() + b"\n"
        self.save(self.folder+"/r4-cohort-request.json",message)
        self.save(self.folder+"/r4-cohort-consumed.json",message)
        proof = run("dgst","-sha256","-sign","test-key",self.folder+"/r4-cohort-request.json")
        self.save(self.folder+"/r4-cohort-signature.der",proof)
        self.save("r4-cohort-product.json",json.dumps(dict(version=2,payload=base64.b64encode(message).decode(),
                                                            signature=base64.b64encode(proof).decode())).encode())

    def save(self, name, data):
        self.paths.add(name)
        path = self.root/name
        path.parent.mkdir(exist_ok=True,parents=True)
        path.write_bytes(data)

    def review(self,**changes):
        conditions = dict(phase="product",nonce=self.nonce,windows=self.windows)
        return verify_worker_grant(self.worker,self.record,self.paths,self.root,self.package,**(conditions|changes))

    def test_valid_fixed_cohort_and_old_ordinary_profile(self):
        self.assertEqual(self.review()["profile"],self.profile+"/Nearpane")
        self.worker["workerExecutable"] = "/Users/operator/Library/Application Support/Nearpane/Modules/Installed/worker"
        self.assertIsNone(self.review())

    def test_other_session_phase_owner_or_return(self):
        for change in (dict(nonce=str(uuid.uuid4())),dict(phase="restartLifecycle"),dict(windows={(100,1100,82)}),
                       dict(windows={k:((10,20,400,400),13,True) for k in self.windows})):
            with self.subTest(change=change),self.assertRaises(ValueError):
                self.review(**change)
        self.worker["hostBirth"] += 1
        with self.assertRaises(ValueError):
            self.review()

    def test_build_108_requires_the_original_running_candidate(self):
        app = self.package["app"]
        app.update(build=108, version="0.1.0", hostCDHash=self.worker["hostCDHash"],
                   bundleIdentifier="com.holdsnow.nearpane.alpha")
        self.worker["hostExecutable"] = "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"
        identity = dict(executable=self.worker["hostExecutable"], pid=123, birth=1234, cdhash=app["hostCDHash"],
                        identifier=app["bundleIdentifier"], team="ZB9D4T66QB", version="0.1.0", build="108",
                        source=self.package["sourceRevision"])
        with self.assertRaisesRegex(ValueError, "missing original"):
            self.review()
        name = self.folder + "/running-host.json"
        self.save(name, json.dumps(identity).encode())
        self.assertEqual(self.review()["hostPID"], 123)
        alternate = "/private/tmp/nearpane-beta/Nearpane Beta.app/Contents/MacOS/NearpaneHost"
        self.worker["hostExecutable"] = alternate
        with self.assertRaisesRegex(ValueError,"running Host"):
            self.review()
        identity["executable"] = alternate
        self.save(name,json.dumps(identity).encode())
        self.assertEqual(self.review()["hostPID"],123)
        for field, value in (("pid", 124), ("birth", 1235), ("version", "0.0.2"), ("build", "107"),
                             ("cdhash", "b"*40), ("source", "2"*40), ("executable", "/tmp/NearpaneHost")):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, "running Host"):
                self.save(name, json.dumps(identity | {field:value}).encode())
                self.review()

    def test_restart_requires_original_signed_product_and_crash_enrollment(self):
        product = json.loads((self.root/self.folder/"r4-cohort-request.json").read_bytes())
        def add_phase(phase,pid,inode,frame=None):
            grant = dict(product,phase=phase,hostPID=pid,challenge=str(uuid.uuid4()),profileInode=inode)
            if frame is not None:
                grant["fixtures"] = copy.deepcopy(product["fixtures"])
                for fixture in grant["fixtures"]:
                    for member in fixture["windows"]:
                        member["frame"] = dict(zip(("x","y","width","height"), frame))
            folder = "host."+grant["challenge"]
            config = json.loads((self.root/self.folder/"config.json").read_bytes())
            config["purpose"] = phase
            content = json.dumps(config).encode()
            grant["configurationSHA256"] = digest(content)
            self.save(folder+"/config.json",content)
            message = json.dumps(grant).encode()
            self.save(folder+"/r4-cohort-request.json",message)
            self.save(folder+"/r4-cohort-consumed.json",message)
            proof = self.openssl("dgst","-sha256","-sign","test-key",folder+"/r4-cohort-request.json")
            self.save(folder+"/r4-cohort-signature.der",proof)
            self.save("r4-cohort-"+phase+".json",json.dumps(dict(version=2,payload=base64.b64encode(message).decode(),
                                                       signature=base64.b64encode(proof).decode())).encode())
        add_phase("hostCrash",124,8)
        add_phase("restartLifecycle",125,8)
        self.worker["hostPID"] = 125
        self.assertEqual(self.review(phase="restartLifecycle")["profileInode"],8)
        returned_frame = (0,31,778,678)
        add_phase("hostCrash",126,8,returned_frame)
        add_phase("restartLifecycle",127,8,returned_frame)
        self.worker["hostPID"] = 127
        returned = {key:(returned_frame, value[1], value[2]) for key,value in self.windows.items()}
        self.assertEqual(self.review(phase="restartLifecycle", windows=returned)["profileInode"],8)
        with self.assertRaises(ValueError):
            self.review(phase="restartLifecycle")  # The new grant still requires its own actual frame.
        add_phase("hostCrash",128,9)
        with self.assertRaises(ValueError):
            self.review(phase="restartLifecycle")

    def test_unindexed_or_changed_original_and_wrong_sealed_key(self):
        for name in list(self.paths):
            with self.subTest(name=name):
                self.paths.remove(name)
                with self.assertRaises(ValueError):
                    self.review()
                self.paths.add(name)
        signature = self.folder+"/r4-cohort-signature.der"
        self.save(signature,b"changed original signature")
        with self.assertRaises(ValueError):
            self.review()
        self.package["app"]["qualificationPublicKeySHA256"] = "0"*64
        with self.assertRaises(ValueError):
            self.review()


if __name__ == "__main__":
    unittest.main()
