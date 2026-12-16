#!/usr/bin/env python3
"""Pure receipt rejection regressions; no Mac process, browser or network."""
import copy
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("signed_business", Path(__file__).with_name("signed-stable-136.py"))
business = importlib.util.module_from_spec(spec)
spec.loader.exec_module(business)


class ReceiptTests(unittest.TestCase):
    def setUp(self):
        self.previous = [{"name": "existing.txt", "sha256": "b" * 64, "size": 17}]
        self.expected = {"sha256": "a" * 64, "byteCount": 9231, "width": 500, "height": 400}
        self.original = {"name": "original.png", "sha256": "a" * 64, "size": 9231, "width": 500, "height": 400}
        self.receipt = {"kind": "drop", "trusted": True, "accepted": True,
                        "textPreserved": True, "submitCount": 0,
                        "attachments": self.previous + [self.original]}

    def test_original_and_preexisting_attachment_are_required_together(self):
        self.assertTrue(business.transfer_valid(self.receipt, self.expected, self.previous))
        for changed in ({"sha256": "c" * 64}, {"size": 300}, {"width": 50}, {"height": 40}):
            receipt = copy.deepcopy(self.receipt)
            receipt["attachments"][-1].update(changed)
            with self.subTest(changed=changed):
                self.assertFalse(business.transfer_valid(receipt, self.expected, self.previous))
        for attachments in ([self.original], [self.original, *self.previous], [*self.previous, self.original, self.original]):
            receipt = {**self.receipt, "attachments": attachments}
            with self.subTest(attachments=attachments):
                self.assertFalse(business.transfer_valid(receipt, self.expected, self.previous))

    def test_dom_synthesis_rejection_or_draft_mutation_is_not_success(self):
        for changed in ({"trusted": False}, {"accepted": False}, {"textPreserved": False},
                        {"submitCount": 1}, {"kind": "input-change"}):
            with self.subTest(changed=changed):
                self.assertFalse(business.transfer_valid({**self.receipt, **changed}, self.expected, self.previous))

    def test_ax_identity_alone_does_not_own_mouse_delivery(self):
        hit = {"rc": 0, "pid": 52, "nativeWindow": {"number": 9, "pid": 52}}
        self.assertTrue(business.owns_point(hit, 52))
        for changed in ({"nativeWindow": {"number": 9, "pid": 99}}, {"nativeWindow": {}},
                        {"pid": 99}, {"rc": -25204}, {"nativeWindow": {"number": 0, "pid": 52}}):
            with self.subTest(changed=changed):
                self.assertFalse(business.owns_point({**hit, **changed}, 52))


if __name__ == "__main__":
    unittest.main()
