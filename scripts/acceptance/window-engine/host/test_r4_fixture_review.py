import base64
import importlib.util
import json
import uuid
from unittest.mock import Mock
from pathlib import Path
import subprocess
import tempfile
import unittest

p = Path(__file__).with_name("review-r4-fixture.py")
s = importlib.util.spec_from_file_location("review_r4_fixture", p)
review = importlib.util.module_from_spec(s)
s.loader.exec_module(review)


class SignedFixtureReviewTests(unittest.TestCase):
    def test_live_request_requires_exact_bytes_and_pinned_ephemeral_key(self):
        with tempfile.TemporaryDirectory() as temp:
            def ssl(*args):
                return subprocess.check_output(["/usr/bin/openssl", *args], cwd=temp, stderr=subprocess.DEVNULL)
            def key(name):
                ssl("ecparam","-name","prime256v1","-genkey","-noout","-out",name)
                return {"publicKeyDER": base64.b64encode(ssl("pkey","-in",name,"-pubout","-outform","DER")).decode()}
            a,b = key("a.pem"),key("b.pem")
            request = b'{"purpose":"unit-test","hostPID":714,"hostBirth":123}\n'
            (Path(temp)/"message").write_bytes(request)
            signature = ssl("dgst","-sha256","-sign","a.pem","message")
            review.verify_grant(a,request,signature)
            for pin, data in ((b,request),(a,request.rstrip()),(a,request.replace(b"714",b"715"))):
                with self.assertRaises(ValueError):
                    review.verify_grant(pin,data,signature)

    def test_full_credential_must_pass_product_verification_and_match_exact_observed_environment(self):
        evidence_id = str(uuid.uuid4())
        observed = dict(evidenceID=evidence_id, workerSHA256="a"*64,
                        ordinaryEnvironment=dict(topology="c"*64, permissions=["accessibility", "screenCapture"]))
        package = Mock(R4_SIDECAR_LIMIT=98304)
        with tempfile.TemporaryDirectory() as tmp:
            sidecar = Path(tmp) / "envelope.json"
            def write(env):
                payload = dict(workerSHA256=observed["workerSHA256"], record=dict(evidence=evidence_id, environment=env))
                sidecar.write_text(json.dumps(dict(payload=base64.b64encode(json.dumps(payload).encode()).decode())))
            write(observed["ordinaryEnvironment"])
            matched = review.match_independent_qualification(package, Path(tmp), sidecar, observed)
            self.assertEqual(matched["ordinaryProductRun"], "NOT_RUN")
            self.assertEqual(package.qualification_operation.call_args.args[1], "verify")
            write(dict(observed["ordinaryEnvironment"], topology="b"*64))
            with self.assertRaises(ValueError):
                review.match_independent_qualification(package, Path(tmp), sidecar, observed)
            package.qualification_operation.side_effect = ValueError("product rejected missing checks")
            with self.assertRaisesRegex(ValueError,"product rejected"):
                review.match_independent_qualification(package, Path(tmp), sidecar, observed)

    def test_two_production_environment_reads_cannot_use_the_fixture_identity(self):
        subject = {"hostCDHash":"a"*40, "sourceRevision":"b"*40}
        env = dict(hostCDHash="a"*40, engineRevision="b"*40, osBuild="26A428", hardware="Mac17,3", sipEnabled=True,
                   topology="c"*64, windowClass="ordinary-standard", permissions=["accessibility","screenCapture"])
        raw = dict(ordinaryEnvironmentUnchanged=True, ordinaryEnvironmentBefore=env, ordinaryEnvironmentAfter=dict(env),
                   permissions={"accessibility":True, "screenCapture":True, "listenEvent":False, "postEvent":False})
        self.assertEqual(review.ordinary_environment(raw, subject)["topology"],"c"*64)
        for change in (dict(windowClass="enrolled-fixture-only"),dict(topology="d"*64),dict(permissions=["accessibility"]),
                       dict(hostCDHash="e"*40),dict(sipEnabled=False)):
            with self.assertRaises(ValueError):
                review.ordinary_environment(dict(raw, ordinaryEnvironmentAfter=dict(env, **change)),subject)
        with self.assertRaises(ValueError):
            review.ordinary_environment(dict(raw,ordinaryEnvironmentUnchanged=False),subject)


if __name__ == "__main__":
    unittest.main()
