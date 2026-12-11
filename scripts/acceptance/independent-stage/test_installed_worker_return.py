import hashlib
import json
import tempfile
import unittest
import uuid
from pathlib import Path

from profile_return import INSTALLED_WORKER, PUBLIC_HOST_EXECUTABLE, worker_returns
from host_crash import retained_profile


class InstalledWorkerReturnTests(unittest.TestCase):
    def test_live_and_terminal_reads_identify_same_module_worker_and_profile(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            profile = root / "profile"
            home = profile / "Nearpane"
            binary = home / INSTALLED_WORKER
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"test worker")
            seal = hashlib.sha256(binary.read_bytes()).hexdigest()
            generation, nonce = str(uuid.uuid4()), str(uuid.uuid4())
            owner = dict(backend="spaces", generation=generation, environment=dict(engineRevision="a" * 40, hostCDHash="b" * 40))
            record = dict(schema=2, owner=owner, nonce=nonce, bootID=str(uuid.uuid4()), installedWorkerSHA256=seal,
                          host=dict(pid=601, birth=121, executable=PUBLIC_HOST_EXECUTABLE),
                          worker=dict(pid=602, birth=122, executable=str(binary)), diagnostic=f"spaces-worker-{nonce}.jsonl")
            lifecycle = home / f"spaces-lifecycle-{generation}.json"
            lifecycle.write_text(json.dumps(record))
            (home / "host-configuration.json").write_text("{}")
            (home / "stage-visibility-v1.json").write_text(json.dumps(dict(owner=owner, owned=[{}])))
            terminal = dict(event="spacesWorker", phase="released", lifecycleNonce=nonce, pid=602, birth=122,
                            parentPID=601, parentBirth=121, transport=0, status=0, owned=0, flags=0,
                            engineDestroyed=True, pendingDrained=True)
            (home / record["diagnostic"]).write_text(json.dumps(terminal) + "\n")
            def returned():
                return worker_returns(profile, [lifecycle])
            failures, rows = returned()
            self.assertEqual(failures, [])
            self.assertEqual(rows[0]["measuredWorkerSHA256"], seal)
            # A window can already be home while an empty owned Space still
            # prevents engine destruction; owned=0 alone cannot advance a phase.
            for patch in (dict(engineDestroyed=False), dict(pendingDrained=False), dict(flags=128), dict(status=2)):
                (home / record["diagnostic"]).write_text(json.dumps(dict(terminal, **patch)) + "\n")
                self.assertTrue(returned()[0])
            (home / record["diagnostic"]).write_text(json.dumps(terminal) + "\n")
            _, _, measured, _ = retained_profile(profile, dict(hostPID=601, hostBirth=121), Path(PUBLIC_HOST_EXECUTABLE), root)
            self.assertEqual(measured, record["worker"])
            alternate = root/"Nearpane Beta.app/Contents/MacOS/NearpaneHost"
            changed = dict(record,host=dict(record["host"],executable=str(alternate)))
            lifecycle.write_text(json.dumps(changed))
            self.assertEqual(returned()[0],[])
            self.assertEqual(returned()[1][0]["hostExecutable"],str(alternate))
            alternate_evidence = root/"alternate-return"
            alternate_evidence.mkdir()
            _, _, measured, _ = retained_profile(profile,dict(hostPID=601,hostBirth=121),alternate,alternate_evidence)
            self.assertEqual(measured,record["worker"])
            with self.assertRaisesRegex(ValueError,"crashedHostWorkerLifecycleUnconfirmed"):
                retained_profile(profile,dict(hostPID=601,hostBirth=121),Path(PUBLIC_HOST_EXECUTABLE),root)
            lifecycle.write_text(json.dumps(record))
            for changes in (dict(worker=dict(record["worker"], executable=str(root / "NearpaneSpacesEngine"))),
                            dict(host=dict(record["host"], executable="/tmp/NearpaneHost")), dict(schema=1), dict(installedWorkerSHA256="f" * 64)):
                lifecycle.write_text(json.dumps(dict(record, **changes)))
                self.assertTrue(returned()[0])
            lifecycle.write_text(json.dumps(record))
            marker = home / f"spaces-owner-visibility-{nonce}.jsonl"
            marker.write_text("outstanding")
            self.assertTrue(returned()[0])
            marker.unlink()
            binary.unlink()
            failures, rows = returned()
            self.assertEqual(failures, [])
            self.assertEqual(rows[0]["installedWorkerSHA256"], seal)
            self.assertIsNone(rows[0]["measuredWorkerSHA256"])
            with self.assertRaisesRegex(ValueError, "crashedHostWorkerLifecycleUnconfirmed"):
                retained_profile(profile, dict(hostPID=601, hostBirth=121), Path(PUBLIC_HOST_EXECUTABLE), root)
