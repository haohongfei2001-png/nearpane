import copy
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from operator_desktops import empty_pair, identify_pair, measured_return, receipt, twice
from physical_gestures import Cycle


class OperatorDesktopTests(unittest.TestCase):
    def setUp(self):
        self.original = {"display": "screen", "current": 1, "navigationOrder": [1, 2, 9],
                         "ordinary": [{"id": 1, "uuid": "original"}, {"id": 2, "uuid": "second"}]}
        self.opening = copy.deepcopy(self.original)
        self.opening.update(current=4, navigationOrder=[1, 2, 9, 4, 5])
        self.opening["ordinary"].extend([{"id": 4, "uuid": "first-owned"}, {"id": 5, "uuid": "second-owned"}])

    def test_only_added_adjacent_pair_and_exact_original_partition(self):
        self.assertEqual(identify_pair(self.original, self.opening)["neighbor"], 5)
        self.assertEqual(identify_pair(self.original, {**self.opening, "current": 5})["direction"], "left")
        changes = [{"display": "other"}, {"current": 1}, {"navigationOrder": [2, 1, 9, 4, 5]},
                   {"navigationOrder": [1, 2, 4, 9, 5]}, {"ordinary": self.opening["ordinary"][1:]},
                   {"ordinary": self.opening["ordinary"] + [{"id": 7, "uuid": "foreign"}]}]
        for change in changes:
            with self.subTest(change=change), self.assertRaises(ValueError):
                identify_pair(self.original, {**self.opening, **change})
        altered = copy.deepcopy(self.opening)
        altered["ordinary"][0]["uuid"] = "reallocated"
        with self.assertRaises(ValueError):
            identify_pair(self.original, altered)

    def test_no_unverified_ordinary_or_unresolved_surface_permitted(self):
        counts = {"ordinaryCount": 0, "unresolved": 0, "otherVerifiedSystem": True, "empty": True}
        row = {"status": "OBSERVED", "desktop": self.opening, "occupancy": {"4": counts, "5": counts}}
        self.assertTrue(empty_pair(row, self.opening, [4, 5]))
        for changed in ({"ordinaryCount": 1}, {"unresolved": 1}, {"otherVerifiedSystem": False}, {"empty": False}):
            self.assertFalse(empty_pair({**row, "occupancy": {"4": counts, "5": {**counts, **changed}}}, self.opening, [4, 5]))
        self.assertFalse(empty_pair(row, self.opening, [5]))
        self.assertFalse(empty_pair({**row, "desktop": self.original}, self.opening, [4, 5]))

    def test_other_display_topology_is_preserved_from_begin_to_pair_and_between_reads(self):
        topology = {"screens": [{"display": "screen"}, {"display": "other", "bounds": [1920, 0, 800, 1280]}],
                    "otherDisplays": [{"display": "other", "current": 12, "spaces": [12, 13]}]}
        original, opening = ({**value, "protectedTopology": copy.deepcopy(topology)} for value in (self.original, self.opening))
        self.assertEqual(identify_pair(original, opening)["neighbor"], 5)
        for change in ({**topology, "screens": topology["screens"][:1]},
                       {**topology, "otherDisplays": [{"display": "other", "current": 13, "spaces": [12, 13]}]},
                       {**topology, "otherDisplays": [{"display": "other", "current": 12, "spaces": [13, 12]}]}):
            changed = {**opening, "protectedTopology": change}
            with self.assertRaisesRegex(ValueError, "otherDisplayTopologyChanged"):
                identify_pair(original, changed)
            with patch("operator_desktops.time.sleep"), self.assertRaisesRegex(ValueError, "repeatWorkspaceReadbackUnavailable"):
                twice(iter([{"uptime": 1., "desktop": opening}, {"uptime": 2., "desktop": changed}]).__next__, lambda _: True)

    def test_double_read_must_advance_and_hold_same_desktop(self):
        one = {"uptime": 12., "desktop": self.opening}
        with patch("operator_desktops.time.sleep"):
            self.assertEqual(len(twice(iter([one, {**one, "uptime": 12.2}]).__next__, lambda x: True)), 2)
            with self.assertRaises(ValueError):
                twice(iter([one, one]).__next__, lambda x: True)
            with self.assertRaises(ValueError):
                twice(iter([one, {"uptime": 12.2, "desktop": self.original}]).__next__, lambda x: True)

    def test_outbound_cannot_use_the_original_user_desktop(self):
        cycle = Cycle("desktopSwitch", "desktop", self.opening, neighbor=5)
        cycle.state, cycle.anchor = "outbound", 1.
        with self.assertRaisesRegex(ValueError, "LeftTheOperatorPair"):
            cycle.update({"desktop": {**self.opening, "current": 2}, "metrics": {}, "end": 1.1})

    def test_release_binds_all_fixture_returns_to_the_same_host_pair_and_measurement(self):
        nonce = "d7041ee4-6ee4-4629-ae7a-d25747840ee2"
        plan = {"subject": {"boot": "original"}, "cohort": identify_pair(self.original, self.opening)}
        with tempfile.TemporaryDirectory() as name:
            root = Path(name).resolve()
            result = root / "result.json"
            record = {"hostSHA256": "sha", "hostPID": 12, "result": str(result), "subject": plan["subject"]}
            report = {"fixtureNonce": nonce, "hostPID": 12, "host": {"sha256": "sha"}, "operatorWorkspace": plan,
                      "generationUnchanged": True, "preferencesUnchanged": True,
                      "return": {"physicalTwice": True, "ledgerAndWorkers": {"mode": "neverStarted"}},
                      "fixtureExit": [{"command": "ownedWindowQuit", "exit": 0}] * 2}
            old = os.umask(0o077)
            try:
                receipt(root, "measurement-" + nonce, record)
                result.write_text(json.dumps(report))
                self.assertEqual(measured_return(root, result, plan), nonce)
                for bad in ({"hostPID": 3}, {"generationUnchanged": False}, {"fixtureExit": []},
                            {"operatorWorkspace": {**plan, "subject": {"boot": "other"}}}):
                    result.write_text(json.dumps({**report, **bad}))
                    with self.assertRaises(ValueError):
                        measured_return(root, result, plan)
            finally:
                os.umask(old)

    def test_signed_attachment_needs_return_of_the_same_private_profile_and_host(self):
        nonce = "d7041ee4-6ee4-4629-ae7a-d25747840ee2"
        grant = {"nonce": nonce, "challenge": "71203ebe-fac2-48ec-bbb5-f20a1154ecd4", "hostPID": 10, "hostBirth": 55}
        plan = {"subject": {"boot": "initial"}, "cohort": identify_pair(self.original, self.opening)}
        with tempfile.TemporaryDirectory() as name:
            folder = Path(name).resolve()
            result = folder / "result.json"
            old = os.umask(0o077)
            try:
                receipt(folder, "measurement-" + nonce, {"result": str(result), "subject": plan["subject"],
                        "hostPID": 10, "hostSHA256": "hash", "signedCohort": grant})
                report = {"fixtureNonce": nonce, "host": {"sha256": "hash"}, "hostPID": 10, "hostBirth": 55,
                          "signedCohort": grant, "operatorWorkspace": plan, "profileIdentityUnchanged": True,
                          "preferencesUnchanged": True, "return": {"physicalTwice": True, "ledgerAndWorkers": {"workers": [5]}},
                          "fixtureExit": [{"exit": 0, "command": "ownedWindowQuit"}] * 2}
                result.write_text(json.dumps(report))
                self.assertEqual(measured_return(folder, result, plan), nonce)
                for dirty in ({"profileIdentityUnchanged": False, "generationUnchanged": True},
                              {"hostBirth": 56}, {"signedCohort": dict(grant, challenge=nonce)}):
                    result.write_text(json.dumps(dict(report, **dirty)))
                    with self.assertRaises(ValueError):
                        measured_return(folder, result, plan)
            finally:
                os.umask(old)

    def test_original_receipts_cannot_be_overwritten_or_read_through_alias(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name).resolve()
            old = os.umask(0o077)
            try:
                receipt(root, "original", {"test": 1})
                self.assertEqual(receipt(root, "original"), {"test": 1})
                with self.assertRaises(FileExistsError):
                    receipt(root, "original", {"changed": True})
                (root / "alias.json").symlink_to(root / "original.json")
                with self.assertRaises(ValueError):
                    receipt(root, "alias")
            finally:
                os.umask(old)
