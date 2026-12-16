#!/usr/bin/env python3
"""Pure receipt rejection regressions; no Mac process, browser or network."""
import copy
import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("signed_business", Path(__file__).with_name("signed-stable-136.py"))
business = importlib.util.module_from_spec(spec)
spec.loader.exec_module(business)
online_spec = importlib.util.spec_from_file_location("online_music", Path(__file__).with_name("signed-online-music-136.py"))
online = importlib.util.module_from_spec(online_spec)
online_spec.loader.exec_module(online)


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

    def test_actual_observer_c_boolean_does_not_look_like_missing_access(self):
        # Actual signed run 49934960400: AX permission was granted, encoded 1.
        observed = json.loads('{"ax":1,"post":true,"screen":true}')
        self.assertTrue(business.native_access_ready(observed))
        for changed in ({"ax": 0}, {"post": False}, {"screen": None}, {"ax": "1"}, {"ax": 1.0}):
            with self.subTest(changed=changed):
                self.assertFalse(business.native_access_ready({**observed, **changed}))


class OnlineCacheTests(unittest.TestCase):
    def test_local_binding_or_changed_original_cannot_qualify_online(self):
        raw = b"Self-authored fixture source"
        sample = {"title": "Owned metadata", "artist": "Owned artist", "expectedProvider": "netease"}
        document = {"recording": {"fingerprint": "owned", "title": sample["title"], "artists": [sample["artist"]]},
                    "instrumental": False, "source": {"providerID": "netease", "providerRecordID": "123"},
                    "contentHash": hashlib.sha256(raw).hexdigest(),
                    "lanes": [{"kind": "lead", "cues": [{"text": "Authored one"}, {"text": "Authored two"}, {"text": "Authored three"}]}]}
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "Automatic").mkdir()
            index = {"automatic": {"owned": {"file": "owned.json"}}, "bindings": {}}
            (root / "index-v1.json").write_text(json.dumps(index))
            envelope = {"document": document, "raw": {"bytes": base64.b64encode(raw).decode()}}
            path = root / "Automatic/owned.json"
            path.write_text(json.dumps(envelope))
            self.assertEqual(online.read_document(root, sample)[0], path)
            envelope["raw"]["bytes"] = base64.b64encode(b"different source bytes").decode()
            path.write_text(json.dumps(envelope))
            with self.assertRaisesRegex(ValueError, "Source byte hash differs"):
                online.read_document(root, sample)
            index["bindings"] = {"owned": "bound.json"}
            (root / "index-v1.json").write_text(json.dumps(index))
            with self.assertRaisesRegex(ValueError, "must not use local lyric bindings"):
                online.read_document(root, sample)

    def test_plain_lead_order_and_background_are_not_confused(self):
        value = {"lanes": [{"kind": "lead", "cues": [{"text": "Later", "sourceStartMS": 900},
            {"text": "First", "sourceStartMS": 200}, {"text": "Same time", "sourceStartMS": 200},
            {"text": "Untimed"}, {"text": "  "}]}, {"kind": "translation", "cues": [{"text": "Other lane"}]}]}
        self.assertEqual(online.lead_lines(value), ["First", "Same time", "Later", "Untimed"])


if __name__ == "__main__":
    unittest.main()
