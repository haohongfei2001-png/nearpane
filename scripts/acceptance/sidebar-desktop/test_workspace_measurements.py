"""Synthetic receipt tests only; these do not qualify native views or screenshots."""
from __future__ import annotations

import copy
import csv
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from workspace_measurements import build_report, summarize, write_report


def frame(x, y, width, height):
    return dict(x=x, y=y, width=width, height=height)


class WorkspaceMeasurementsTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        # This is intentionally not a native image: tests exercise artifact
        # binding and arithmetic, while the native producer validates PNGs.
        data = b"synthetic screenshot hash-binding fixture; not native evidence"
        (self.directory / "fixture.png").write_bytes(data)
        self.image = dict(file="fixture.png", sha256=hashlib.sha256(data).hexdigest(), pixelsWide=384, pixelsHigh=800)
        self.native = dict(status="PASS", study="workspace-area", fixtureSession="synthetic-session",
            sourceCommit="synthetic-source", platform="synthetic-platform", fullDesktopCaptured=True,
            display=dict(width=1440, height=900, scale=2), visibleDisplayFrame=frame(0, 0, 1440, 875), screenshots=[])
        for domain in ("memo", "screenshots"):
            for count in (1, 3, 5):
                for appearance in ("light", "dark"):
                    board_height = 72 if count <= 3 else 132
                    workspace_height = 260 if domain == "memo" else 144
                    enabled = [domain] + [f"aux-{index}" for index in range(count - 1)]
                    entries = [dict(module=module, frame=frame(108 + (index % 3) * 60,
                        108 + (index // 3) * 60, 56, 56)) for index, module in enumerate(enabled)]
                    measurement = dict(schema=1, domain=domain, contentKind="notebook" if domain == "memo" else "screenshots",
                        enabledModules=enabled, enabledEntryCount=count,
                        panelFrame=frame(100, 100, 192, board_height + 8 + workspace_height),
                        workspaceFrame=frame(100, 100 + board_height + 8, 192, workspace_height),
                        contentViewportFrame=frame(108, 108 + board_height + 8, 176, workspace_height - 16),
                        buttonBoardFrame=frame(100, 100, 192, board_height),
                        buttonControlUnionFrame=frame(108, 108, 56 if count == 1 else 176, 56 if count <= 3 else 116),
                        entryFrames=entries, settings="synthetic defaults", reduceTransparency=False,
                        increaseContrast=False, reduceMotion=True, buttonBoardObservation="Synthetic native receipt shape")
                    shot = dict(self.image, scene=f"{domain}-{count}-{appearance}", requestedAppearance=appearance,
                        appearance="NSAppearanceNameAqua" if appearance == "light" else "NSAppearanceNameDarkAqua",
                        selectedDomain=domain, workspaceExposed=True, measurementStableAcrossCapture=True,
                        noteFixtureLineCount=24, noteFixtureSHA256="a" * 64, desktop=dict(self.image),
                        trayVisibleIDs=["synthetic-image-1", "synthetic-image-2", "synthetic-image-3"],
                        captureBoundary=dict(passed=True), workspaceMeasurement=measurement)
                    self.native["screenshots"].append(shot)

    def test_compares_point_areas_without_multiplying_by_retina_pixels(self):
        report = summarize(self.native, self.directory)
        self.assertEqual(len(report["rows"]), 12)
        memo = next(row for row in report["rows"] if row["domain"] == "memo" and row["entryCount"] == 1)
        self.assertEqual(memo["panelFrame"]["width"], 192)
        self.assertEqual(memo["contentViewportArea"], 176 * 244)
        self.assertAlmostEqual(memo["contentViewportShareOfPanel"], 176 * 244 / (192 * 340))
        five = next(row for row in report["comparisons"] if row["domain"] == "memo" and row["entryCounts"] == [1, 5])
        self.assertEqual(five["panelAreaChange"], 192 * 60)
        self.assertEqual(five["contentViewportAreaChange"], 0)
        self.assertLess(five["contentShareChange"], 0)
        self.assertEqual(report["status"], "RECORDED")
        self.assertTrue(report["notMeasured"])

    def test_missing_board_stays_unknown_instead_of_using_button_union(self):
        for shot in self.native["screenshots"]:
            shot["workspaceMeasurement"]["buttonBoardFrame"] = None
        report = summarize(self.native, self.directory)
        self.assertTrue(all(row["buttonBoardShareOfPanel"] is None for row in report["rows"]))
        self.assertTrue(all(row["buttonControlBoundsShareOfPanel"] > 0 for row in report["rows"]))

    def test_rejects_old_gallery_failed_capture_and_unstable_measurement(self):
        for edit in (lambda receipt: receipt.update(study="desktop-gallery"),
                     lambda receipt: receipt.update(status="FAIL"),
                     lambda receipt: receipt["screenshots"][0].update(measurementStableAcrossCapture=False)):
            with self.subTest(edit=edit):
                value = copy.deepcopy(self.native)
                edit(value)
                with self.assertRaises(ValueError):
                    summarize(value, self.directory)

    def test_requires_captured_images_and_exact_hashes_including_desktop_context(self):
        self.native["screenshots"][0]["desktop"]["sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "hash mismatch"):
            summarize(self.native, self.directory)
        self.native["screenshots"][0]["desktop"] = dict(self.image)
        (self.directory / "fixture.png").unlink()
        with self.assertRaisesRegex(ValueError, "Missing captured screenshot"):
            summarize(self.native, self.directory)

    def test_rejects_changed_accessibility_settings_or_fixture_within_a_comparison(self):
        for field in ("reduceTransparency", "increaseContrast", "reduceMotion"):
            value = copy.deepcopy(self.native)
            value["screenshots"][-1]["workspaceMeasurement"][field] = not value["screenshots"][-1]["workspaceMeasurement"][field]
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, "changed within"):
                summarize(value, self.directory)
        self.native["screenshots"][-1]["noteFixtureSHA256"] = "b" * 64
        with self.assertRaisesRegex(ValueError, "changed within"):
            summarize(self.native, self.directory)

    def test_rejects_incomplete_or_duplicate_matrix(self):
        for shots in (self.native["screenshots"][:-1], self.native["screenshots"] + self.native["screenshots"][:1]):
            with self.subTest(count=len(shots)), self.assertRaisesRegex(ValueError, "incomplete or duplicated"):
                summarize(dict(self.native, screenshots=shots), self.directory)

    def test_rejects_expired_or_replaced_image_samples_between_entry_counts(self):
        self.native["screenshots"][-1]["trayVisibleIDs"] = ["synthetic-image-2", "synthetic-image-3"]
        with self.assertRaisesRegex(ValueError, "three imported samples"):
            summarize(self.native, self.directory)
        self.native["screenshots"][-1]["trayVisibleIDs"] = ["synthetic-image-2", "synthetic-image-3", "synthetic-image-4"]
        with self.assertRaisesRegex(ValueError, "samples changed"):
            summarize(self.native, self.directory)

    def test_rejects_invalid_native_geometry_and_invented_entry_counts(self):
        measurement = self.native["screenshots"][0]["workspaceMeasurement"]
        for key, replacement in (("contentViewportFrame", frame(100, 100, float("nan"), 100)),
                                 ("contentViewportFrame", frame(100, 100, 2000, 100)),
                                 ("enabledEntryCount", 5),
                                 ("reduceTransparency", None)):
            value = copy.deepcopy(self.native)
            value["screenshots"][0]["workspaceMeasurement"][key] = replacement
            with self.subTest(key=key), self.assertRaises(ValueError):
                summarize(value, self.directory)
        self.assertEqual(measurement["enabledEntryCount"], 1)

    def test_records_real_high_contrast_appearance_without_claiming_a_toggled_setting(self):
        for shot in self.native["screenshots"]:
            shot["workspaceMeasurement"]["increaseContrast"] = True
            shot["appearance"] = ("NSAppearanceNameAccessibilityHighContrastDarkAqua"
                if shot["requestedAppearance"] == "dark" else "NSAppearanceNameAccessibilityHighContrastAqua")
        report = summarize(self.native, self.directory)
        self.assertTrue(report["system"]["increaseContrast"])
        self.native["screenshots"][0]["appearance"] = "NSAppearanceNameDarkAqua"
        with self.assertRaisesRegex(ValueError, "appearance does not match"):
            summarize(self.native, self.directory)

    def test_retained_receipt_hash_csv_and_panel_only_capture_scope(self):
        self.native["fullDesktopCaptured"] = False
        for shot in self.native["screenshots"]:
            shot.pop("desktop")
        path = self.directory / "native-desktop-visual-receipt.json"
        path.write_text(json.dumps(self.native))
        report = build_report(path)
        self.assertEqual(report["nativeReceiptSHA256"], hashlib.sha256(path.read_bytes()).hexdigest())
        self.assertFalse(report["fullDesktopCaptured"])
        self.assertTrue(all(row["contextScreenshot"] is None for row in report["rows"]))
        for key in ("context", "desktop"):
            self.native["screenshots"][0][key] = {}
            with self.assertRaisesRegex(ValueError, "Unexpected local desktop"):
                summarize(self.native, self.directory)
            del self.native["screenshots"][0][key]
        write_report(report, self.directory)
        with (self.directory / "workspace-area-study.csv").open() as stream:
            rows = list(csv.DictReader(stream))
        self.assertEqual(len(rows), 12)
        self.assertEqual(rows[0]["panelWidth"], "192")
        self.assertEqual(rows[0]["reduceTransparency"], "False")
        self.assertTrue((self.directory / "workspace-area-study.json").is_file())


if __name__ == "__main__":
    unittest.main()
