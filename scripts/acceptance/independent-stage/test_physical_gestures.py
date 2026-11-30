import copy
import gzip
import json
from pathlib import Path
import tempfile
import unittest
import uuid

from physical_gestures import (Cycle, active_generation, fixture_group_controls, never_started,
                               opening_choice, preference, quiet_authority, returned_session, wal_returned)


class PhysicalGestureTests(unittest.TestCase):
    desktop = {"display": "screen", "current": 10, "ordinary": [{"id": i, "uuid": str(i)} for i in (10, 11, 12)]}

    def sample(self, state, at, origin="sidebar"):
        outside = state == "away"
        current = 11 if outside else 10
        rows = []
        for number in (1, 2, 3):
            held = state == "active" and number != 1
            rows.append({"pid": number, "birth": 123, "number": number, "space": 99 if held else 10,
                         "atHome": not held, "visible": not held and not outside, "minimized": False,
                         "frameMatches": True, "focused": state == "active" and number == 1})
        return {"desktop": {**self.desktop, "current": current}, "members": rows, "origin": origin, "end": at,
                "walReturned": state != "active", "focusStable": True, "onlyEnrolledOrdinaryVisible": True,
                "metrics": {"overview": int(state == "exposed"), "eligible": state != "exposed",
                            "stageManager": False, "start": at - 0.05, "end": at - 0.01}}

    def cycle(self, action):
        result = Cycle(action, "sidebar", self.desktop)
        for t in (10, 10.2):
            result.update(self.sample("active", t))
        self.assertEqual(result.state, "outbound")
        return result

    def test_desktop_round_trip_requires_original_selection_and_focus(self):
        cycle = self.cycle("desktopSwitch")
        for t in (10.4, 10.6):
            cycle.update(self.sample("away", t))
        self.assertEqual(cycle.state, "resume")
        wrong = self.sample("active", 11)
        wrong["members"][0]["focused"] = False
        cycle.update(wrong)
        self.assertEqual(cycle.state, "resume")
        for t in (11.1, 11.4):
            cycle.update(self.sample("active", t))
        self.assertEqual(cycle.state, "done")

    def test_overview_requires_fresh_independent_intervals_pause_wal_and_physical_return(self):
        for fail in ("eligible", "metricsExpired", "memberUnavailable", "walPending", "frame"):
            cycle = self.cycle("missionControl")
            for t in (10.4, 10.7):
                row = self.sample("exposed", t)
                if fail == "eligible":
                    row["metrics"]["eligible"] = True
                elif fail == "metricsExpired":
                    row["metrics"]["start"] = 9
                elif fail == "memberUnavailable":
                    row["members"][1] = None
                elif fail == "walPending":
                    row["walReturned"] = False
                else:
                    row["members"][0]["frameMatches"] = False
                cycle.update(row)
            self.assertNotIn(cycle.state, ("resume", "done"))
        cycle = self.cycle("missionControl")
        old = self.sample("exposed", 11)
        cycle.update(old)
        cycle.update(old)
        self.assertEqual(cycle.state, "yield")
        cycle.update(self.sample("exposed", 11.2))
        self.assertEqual(cycle.state, "resume")

    def test_lost_or_changed_pointer_origin_and_nonadjacent_desktop_do_not_pass(self):
        cycle = self.cycle("desktopSwitch")
        cycle.update(self.sample("active", 10.3, "desktop"))
        for t in (10.5, 10.7):
            cycle.update(self.sample("away", t))
        self.assertEqual(cycle.state, "initial")
        for late, destination in ((False, 12), (True, 11)):
            cycle = self.cycle("desktopSwitch")
            for t in (10.6, 10.9):
                changed = self.sample("away", t + (3 if late else 0))
                changed["desktop"]["current"] = destination
                cycle.update(changed)
            self.assertNotIn(cycle.state, ("resume", "done"))

    def test_app_expose_records_visibility_while_requiring_home(self):
        cycle = self.cycle("appExpose")
        for t in (10.4, 10.6):
            row = self.sample("exposed", t)
            row["members"][2]["visible"] = False
            cycle.update(row)
        self.assertEqual(cycle.state, "resume")

    def test_system_preference_conflicts_remain_unverified(self):
        self.assertEqual(preference("missionControl", "three", {"showMissionControlGestureEnabled": False}), "CONFLICT")
        self.assertEqual(preference("desktopSwitch", "off", {"TrackpadFourFingerHorizSwipeGesture": 2}), "CONFLICT")
        self.assertEqual(preference("appExpose", "unknown", {}), "UNVERIFIED")
        self.assertEqual(preference("appExpose", "off", {}), "DISABLED_BY_OPERATOR")
        self.assertEqual(preference("desktopSwitch", "four", {"TrackpadFourFingerHorizSwipeGesture": 2}), "FOUR")

    def test_exact_original_host_and_held_members_required_in_persisted_worker(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            owner = {"backend": "spaces", "generation": str(uuid.uuid4())}
            host = {"pid": 9, "birth": 100, "executable": "/usr/local/fixture/NearpaneHost"}
            row = self.sample("active", 10)
            owned = [{"hidden": {"window": {k: m[k] for k in ("pid", "birth", "number")}}, "owner": owner}
                     for m in row["members"] if not m["atHome"]]
            ledger = root / "stage-visibility-v1.json"
            self.assertIsNone(wal_returned(root))
            ledger.write_text(json.dumps({"version": 1, "owner": owner, "owned": owned}))
            lifecycle = root / ("spaces-lifecycle-" + owner["generation"] + ".json")
            lifecycle.write_text(json.dumps({"host": host, "owner": owner}))
            self.assertFalse(wal_returned(root))
            self.assertEqual(active_generation(root, host, row, Path(host["executable"])), owner["generation"])
            changed = copy.deepcopy(row)
            changed["members"][1]["birth"] += 1
            self.assertIsNone(active_generation(root, host, changed, Path(host["executable"])))
            self.assertIsNone(active_generation(root, {**host, "birth": 101}, row, Path(host["executable"])))
            ledger.write_text(json.dumps({"version": 1, "owned": []}))
            self.assertTrue(wal_returned(root))

    def test_return_without_new_worker_needs_same_quiet_authority_and_visible_cohort(self):
        initial = {"additionalOrdinarySurfaces": [{"window": 7, "owner": "originalHost"}]}
        with tempfile.TemporaryDirectory() as name:
            root = Path(name).resolve()
            original = quiet_authority(root)
            self.assertEqual(original["wal"], "absent")
            original["liveWorkerOrGuardian"] = []
            self.assertEqual(never_started(original, original, set(), initial, initial)["mode"],
                             "noWorkerStartedDuringEnrollment")
            self.assertIsNone(never_started(original, original, {"observed"}, initial, initial))
            self.assertIsNone(never_started(original, original, set(), initial, {"additionalOrdinarySurfaces": []}))
            self.assertIsNone(never_started(original, {**original, "liveWorkerOrGuardian": [49]}, set(), initial, initial))
            marker = root / ("spaces-owner-visibility-" + str(uuid.uuid4()) + ".jsonl")
            marker.write_text("prepared")
            self.assertIsNone(quiet_authority(root))
            marker.unlink()
            (root / "spaces-worker-unpaired.jsonl").write_text("")
            self.assertIsNone(quiet_authority(root))
            (root / "spaces-worker-unpaired.jsonl").unlink()
            ledger = root / "stage-visibility-v1.json"
            ledger.write_text('{"version":1,"owned":[]}')
            other = quiet_authority(root)
            self.assertEqual(other["wal"], "released")
            self.assertIsNone(never_started(original, {**other, "liveWorkerOrGuardian": []}, set(), initial, initial))
            ledger.write_text('{"version":1,"owned":[],"activeScopes":[{}]}')
            self.assertIsNone(quiet_authority(root))
            ledger.unlink()
            ledger.symlink_to(root / "missing")
            self.assertIsNone(quiet_authority(root))

    def test_cards_must_bind_lease_identity_scope_and_distinct_real_groups(self):
        ids = [str(uuid.uuid4()) for _ in range(6)]
        initial = self.sample("home", 10)
        initial["desktop"] = {"display": ids[0], "current": 10, "ordinary": [{"id": 10, "uuid": ids[1]}]}
        def group(identifier, hint, scope):
            return {"id": identifier, "nativeSpace": scope, "members": [{"windowHint": hint}]}
        hints = [{k: m[k] for k in ("pid", "birth", "number")} for m in initial["members"]]
        groups = [group(ids[2], hints[0], ids[1]), group(ids[3], hints[1], ids[1]),
                  group(ids[4], {**hints[2], "birth": 99}, ids[1]), group(ids[5], hints[2], ids[0])]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "stage-groups-v2.json").write_text(json.dumps({"version": 2, "displays": [{"id": ids[0], "groups": groups}]}))
            found = fixture_group_controls(root, initial)
            self.assertEqual(set(found), {ids[2].upper(), ids[3].upper()})
            cards = ["current-desktop-window:1:1", "native-held-group:" + ids[3].upper()]
            self.assertEqual(set(opening_choice(cards, found, initial)), set(cards))
            self.assertIsNone(opening_choice(cards[:1] + ["sidebar-visual-group:" + ids[3]], found, initial))
            self.assertIsNone(opening_choice(cards + [cards[0]], found, initial))

    def test_original_terminal_replayed_and_wrong_generation_or_host_rejected(self):
        evidence = Path(__file__).resolve().parents[3] / "engineering/verification/independent-stage/cloud-f722655d"
        original = next((evidence / "raw-full/independent-runtime/runtime/product/profile/Nearpane").rglob("spaces-lifecycle-*.json"))
        record = json.loads(original.read_bytes())
        generation = str(uuid.UUID(record["owner"]["generation"]))
        host = record["host"]
        executable = Path(host["executable"])
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            (root / original.name).write_bytes(original.read_bytes())
            (root / record["diagnostic"]).write_bytes(gzip.decompress((original.parent / (record["diagnostic"] + ".gz")).read_bytes()))
            (root / "stage-visibility-v1.json").write_text('{"version":1,"owned":[]}')
            stale = root / ("spaces-lifecycle-" + str(uuid.uuid4()) + ".json")
            stale.write_text("{}")
            self.assertIsNotNone(returned_session(root, {stale}, {generation}, host, executable))
            marker = root / ("spaces-owner-visibility-" + str(uuid.UUID(record["nonce"])) + ".jsonl")
            marker.write_text("dispatchMayHaveOccurred")
            self.assertIsNone(returned_session(root, {stale}, {generation}, host, executable))
            marker.unlink()
            marker.symlink_to(root / "absent-sidecar")
            self.assertIsNone(returned_session(root, {stale}, {generation}, host, executable))
            marker.unlink()
            self.assertIsNone(returned_session(root, {stale}, {str(uuid.uuid4())}, host, executable))
            self.assertIsNone(returned_session(root, {stale}, {generation}, {**host, "birth": 42}, executable))
            self.assertIsNone(returned_session(root, set(), {generation}, host, executable))


if __name__ == "__main__":
    unittest.main()
