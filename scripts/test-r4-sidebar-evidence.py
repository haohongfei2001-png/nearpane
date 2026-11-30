import copy
import gzip
import json
from pathlib import Path
import unittest
import zipfile

from r4_sidebar_evidence import edge_pressure, external_pressure, group_layout, group_return, group_selection, notebook

EVIDENCE = Path(__file__).resolve().parent.parent / "engineering/verification/independent-stage"


class SidebarReceipts(unittest.TestCase):
    def test_original_closed_wheel_events_and_unchanged_sizes(self):
        with zipfile.ZipFile(EVIDENCE / "sidebar-differences-81c4a5ca/raw-receipts.zip") as archive:
            scene = json.loads(archive.read(next(n for n in archive.namelist() if n.endswith("native/sidebar-pressure.json"))))
        edge_pressure(scene, "left")
        for change in ("marker", "copy", "return", "card"):
            altered = copy.deepcopy(scene)
            crowded = altered["scenes"][2]
            if change == "marker":
                crowded["groupWheel"][1]["wheel"]["marker"] = crowded["groupWheel"][0]["wheel"]["marker"]
            elif change == "copy":
                crowded["voiceCopy"] = "{20, 17}"
            elif change == "return":
                altered["scenes"][3]["visibleFileRows"] = 1
            else:
                crowded["groupsReached"].pop()
            with self.subTest(change=change), self.assertRaises(ValueError):
                edge_pressure(altered, "left")

    def test_original_mixed_full_remains_failed(self):
        raw = next((EVIDENCE / "cloud-f722655d").rglob("product-result.json.gz"))
        actual = json.loads(gzip.decompress(raw.read_bytes()))
        with self.assertRaises(ValueError):
            group_selection(actual)
        # Exercise the selection-only reads from the failed run separately. This does
        # not restate the original product result as passing.
        from r4_sidebar_evidence import selection_observations
        selection_observations(actual["events"])
        first = next(r for r in actual["events"] if r.get("step") == "exactMemberWithinCombinedGroup"
                     and r.get("phase") == "R4PhysicalPoll" and r["observation"]["verified"])
        first["observation"]["focus"]["focusedWindow"] += 1
        with self.assertRaises(ValueError):
            selection_observations(actual["events"])

    def test_actual_explicit_note_end_requires_durable_reread(self):
        for archive_path in EVIDENCE.glob("sidebar-differences-*/raw-receipts.zip"):
            with zipfile.ZipFile(archive_path) as archive:
                paths = [n for n in archive.namelist() if n.endswith("native-quick-notes-receipt.json")]
                if paths:
                    receipt = json.loads(archive.read(paths[0]))
                    break
        notebook(receipt)
        next(r for r in receipt["checks"] if r["check"] == "open-tasks-durable")["passed"] = False
        with self.assertRaises(ValueError):
            notebook(receipt)

    def test_real_window_order_is_required_at_overlapping_point(self):
        group = "13424dbf-e95b-49a7-8362-8600cbe66c4c"
        ids = ["88ae2e2c-1938-4c3c-9924-dce9dc8182ca", "82938433-b6e0-40c9-9939-d65c320bcf6d"]
        records, source, held, cards = [], [], [], []
        for num, x in enumerate((0, 20, 80), 1):
            identity = {"number": num, "pid": 500, "birth": 3000}
            box = [x, 0, 60, 50]
            source.append(dict(identity, visible=True, atHome=True, minimized=False, frame=box, cgFrame=box))
            held.append(dict(identity, visible=num == 3, atHome=num == 3, minimized=False, space=12 if num == 3 else 17))
            if num < 3:
                member = ids[num - 1]
                original = {"window": identity, "lifetime": member}
                records.append({"group": group, "member": member, "original": original, "hidden": dict(original, hiddenSpaceID=17)})
                cards.append({"identifier": "held-window:" + member, "frame": [x / 2, 0, 30, 25], "panel": 90})
        base = {"home": 12, "stageManagerEnabled": False, "display": [0, 0, 100, 100]}
        before = dict(base, end=10, members=source, frontToBack=[2, 1, 3])
        cards.append({"identifier": "native-held-group:" + group, "frame": [0, 0, 50, 50], "panel": 90})
        hit = {"members": ["held-window:" + m for m in ids], "point": [15, 10], "axStatus": 0, "receiver": "held-window:" + ids[1]}
        after = dict(base, start=11, cards=cards, members=held, intersections=[hit])
        self.assertEqual(group_layout(before, after, {"owned": records}, group), "overlap")
        initial = dict(before, start=12, end=13, members=[
            dict(row, visible=row["number"] != 3, atHome=row["number"] != 3, focused=row["number"] == 2)
            for row in source])
        repeat = copy.deepcopy(dict(initial, start=14, end=15))
        after["end"] = 11.5
        group_return(before, after, [initial, repeat], {"owned": records}, group, ids[1])
        repeat["members"][0]["frame"][2] += 5
        with self.assertRaises(ValueError):
            group_return(before, after, [initial, repeat], {"owned": records}, group, ids[1])
        before["frontToBack"].reverse()
        with self.assertRaises(ValueError):
            group_layout(before, after, {"owned": records}, group)

    def test_public_tray_pressure_uses_its_original_files_and_observed_windows(self):
        stages, samples = [], {}
        files = ["tray-saved-file-" + str(i) for i in range(3)]
        for n in (0, 3, 8, 0):
            paths = []
            for page in range(4 if n == 8 else 1):
                path = str(len(samples))
                paths.append(path)
                cards = [{"identifier": "current-desktop-window:101:" + str(i), "frame": [0, 20, 80, 30],
                          "viewport": [0, 0, 100, 200]} for i in range(2 * page, min(n, 2 * page + 2))]
                cells = [{"identifier": key, "frame": [i * 35, 120, 30, 30], "panel": 9,
                          "viewport": [0, 100, 120, 60]} for i, key in enumerate(files)]
                samples[path] = {"start": len(samples) + 1, "end": len(samples) + 1.1, "stageManagerEnabled": False,
                                 "panels": [{"window": 9, "frame": [0, 0, 120, 600]}], "display": [0, 0, 900, 600],
                                 "home": 5, "documents": [{"pid": 101, "number": i, "minimized": False, "onscreen": True,
                                                           "spaces": [5]} for i in range(n)], "cards": cards, "controls": cells}
            stages.append({"samples": paths})
        packet = {"stages": stages}
        external_pressure(packet, "left", samples.__getitem__, files)
        with self.assertRaises(ValueError):
            external_pressure(packet, "right", samples.__getitem__, files)
        samples[stages[2]["samples"][-1]]["cards"] = []
        with self.assertRaises(ValueError):
            external_pressure(packet, "left", samples.__getitem__, files)


if __name__ == "__main__":
    unittest.main()
