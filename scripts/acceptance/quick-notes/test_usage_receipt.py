"""Replay the first hosted native receipt and ensure the failed transition remains required."""
import json
from pathlib import Path
import unittest
from zipfile import ZipFile

import run


class UsageReceiptTests(unittest.TestCase):
    def test_original_hosted_receipt_and_missing_transition(self):
        revision = "282d4300298b8cfce715a08c9ef7fd98c738fbf3"
        evidence = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage"
        with ZipFile(evidence / "sidebar-differences-282d4300/raw-receipts.zip") as archive:
            native = json.loads(archive.read("quick-notes-usage-evidence/usage/usage/native-quick-notes-receipt.json"))
        self.assertEqual(run.usage_checks(native, revision), {"modeAndStatus": True, "sourceMatches": True, "missing": []})
        self.assertFalse(run.usage_checks(native, "another-commit")["sourceMatches"])
        transition = "closing-last-task-list-idles-board"
        next(row for row in native["checks"] if row["check"] == transition)["passed"] = False
        self.assertEqual(run.usage_checks(native, revision)["missing"], [transition])


if __name__ == "__main__":
    unittest.main()
