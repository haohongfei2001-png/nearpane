"""A failed notary wait or lost response must never resubmit the same archive."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
import uuid

import r4_notary


class NotaryTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        self.archive = root / 'Nearpane-test.zip'
        self.archive.write_bytes(b'original zip')
        self.record = root / 'app.json'
        self.identifier = str(uuid.uuid4())
        self.status = 'In Progress'
        self.fail_operation = None
        self.calls = []
        self.log_hash = self.sha(self.archive)

    @staticmethod
    def sha(file):
        return hashlib.sha256(file.read_bytes()).hexdigest()

    def command(self, *args):
        op = args[2]
        self.calls.append(op)
        if self.fail_operation == op:
            raise TimeoutError(op)
        if op == 'history':
            result = {'history':[{'name':self.archive.name,'status':'Accepted','id':self.identifier,
                                  'createdDate':'2099-01-01T00:00:00Z'}]}
        elif op == 'log':
            result = {'jobId':self.identifier,'status':'Accepted','sha256':self.log_hash,'archiveFilename':self.archive.name}
        else:
            result = {'id':self.identifier,'status':self.status if op == 'info' else 'Accepted'}
        return json.dumps(result)

    def run_submission(self):
        return r4_notary.submission(self.archive, self.record, 'test', self.sha, self.command, 'pinned-source')

    def test_resume_wait_and_verify_original_apple_log(self):
        self.fail_operation = 'wait'
        with self.assertRaises(TimeoutError):
            self.run_submission()
        self.assertEqual(json.loads(self.record.read_bytes())['id'], self.identifier)
        self.fail_operation = None
        self.assertEqual(self.run_submission()['status'], 'Accepted')
        self.assertEqual(self.calls.count('submit'), 1)
        self.assertTrue(self.record.with_suffix('.apple-log.json').is_file())
        self.archive.write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'bytes changed'):
            self.run_submission()

    def test_lost_submit_response_recovers_only_matching_bytes(self):
        self.fail_operation = 'submit'
        with self.assertRaises(TimeoutError):
            self.run_submission()
        self.fail_operation = None
        self.log_hash = 'wrong'
        with self.assertRaisesRegex(ValueError, 'one matching'):
            self.run_submission()
        self.log_hash = self.sha(self.archive)
        self.assertEqual(self.run_submission()['id'], self.identifier)
        self.assertEqual(self.calls.count('submit'), 1)

    def test_new_apple_log_cannot_describe_another_archive(self):
        self.log_hash = 'wrong'
        with self.assertRaisesRegex(ValueError, 'submitted bytes'):
            self.run_submission()
        self.assertFalse(self.record.with_suffix('.apple-log.json').exists())

    def test_excludes_concurrent_candidate_uploads(self):
        with r4_notary.exclusive(self.archive.parent), self.assertRaises(BlockingIOError):
            with r4_notary.exclusive(self.archive.parent):
                self.fail('overlapping upload')


if __name__ == '__main__':
    unittest.main()
