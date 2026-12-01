"""No update/network activity: exercise the restrictive hosted transport."""

import base64
import json
from pathlib import Path
import tempfile
import unittest
import zipfile
from unittest.mock import patch

import r4_sparkle_cloud as cloud


class HostedFixtureTests(unittest.TestCase):
    def setUp(self):
        self.source = "a" * 40
        self.stem, self.tag = cloud.zip_info(self.source)
        self.target = {
            "name": self.stem + "-arm64.zip",
            "id": 3,
            "digest": "sha256:" + "0" * 64,
            "state": "uploaded",
            "size": 300,
        }
        self.feed = {
            "name": "engineering-private-appcast-20261201T000000Z-abcdef12.xml",
            "id": 4,
            "digest": "sha256:" + "1" * 64,
            "state": "uploaded",
            "size": 100,
        }
        self.packet = {
            "name": cloud.fixture_name(self.source),
            "id": 5,
            "digest": "sha256:" + "2" * 64,
            "state": "uploaded",
            "size": 999,
        }
        self.meta = {
            "id": 2,
            "draft": True,
            "prerelease": True,
            "tag_name": self.tag,
            "target_commitish": self.source,
            "assets": [self.target, self.feed, self.packet],
        }

    def test_exact_private_delivery_only(self):
        bound, approved, packet = cloud.metadata_inputs(self.meta, self.source, 3, "0" * 64, 2)
        self.assertEqual((bound["asset"], approved["feedAssetID"], packet["id"]), (3, 4, 5))
        for overrides in (
            {"draft": False},
            {"prerelease": False},
            {"target_commitish": "main"},
            {"assets": [self.target, self.feed, dict(self.packet, name="any.zip")]},
            {"assets": self.meta["assets"] + [dict(self.packet, id=6)]},
        ):
            with self.subTest(overrides=overrides), self.assertRaises(ValueError):
                cloud.metadata_inputs(dict(self.meta, **overrides), self.source, 3, "0" * 64, 2)

    def test_only_one_extra_baseline_for_the_assigned_job(self):
        name = cloud.extra_name(self.source, 42)
        extra = dict(self.packet, name=name, id=6)
        combined = dict(self.meta, assets=[*self.meta["assets"], extra])
        original, allowed = cloud.split_renewal(combined, self.source, 42)
        self.assertEqual(original, self.meta)
        self.assertEqual(allowed, extra)
        foreign, _ = cloud.split_renewal(combined, self.source, 43)
        with self.assertRaises(ValueError):
            cloud.metadata_inputs(foreign, self.source, 3, "0" * 64, 2)
        with self.assertRaises(ValueError):
            cloud.split_renewal(dict(self.meta, assets=[*combined["assets"], extra]), self.source, 42)

    def test_jwt_can_expire_before_storage(self):
        payload = base64.urlsafe_b64encode(b'{"exp":1640995500}').decode().rstrip("=")
        url = "https://release-assets.githubusercontent.com/local?se=2022-01-01T02%3A00%3A00Z&jwt=a." + payload + ".b"
        with patch.object(cloud.time, "time", return_value=1640995200):
            self.assertEqual(cloud.remaining(url), 300)
        with self.assertRaises(ValueError):
            cloud.remaining(url.replace("release-assets.githubusercontent.com", "example.com"))

    def test_fresh_host_opens_settings_section_then_rereads_the_update_page(self):
        from types import SimpleNamespace
        from unittest.mock import Mock

        session = SimpleNamespace(tools=Path("/tmp"), ui=Mock())
        target = {"pid": 3, "birthSeconds": 1, "birthMicros": 1}
        windows = {"pid": 3, "processBirth": 1_000_001, "windows": [{"number": 34, "layer": 0, "onScreen": True}]}
        nav = {}

        def tree(identifier):
            return {"nodes": [{"identifier": identifier}]}

        ok = {"issued": True, "axError": 0, "actionUptime": 1.2}
        session.ui.side_effect = [
            tree("main-nav-settings"),
            ok,
            tree("main-nav-settings"),
            tree("settings-nav-app"),
            ok,
            tree("np.update.status"),
        ]
        with patch.object(cloud.upgrade, "run_json", return_value=windows):
            for _ in range(3):
                self.assertIsNone(cloud.ready_window(session, target, nav))
            self.assertEqual(cloud.ready_window(session, target, nav), 34)
        self.assertEqual(list(nav), ["main-nav-settings", "settings-nav-app"])

    def test_new_round_cannot_borrow_an_earlier_job_xml_or_package(self):
        run = {"id": 42, "created_at": "2026-12-01T00:00:00Z"}
        names = cloud.fresh_names(self.source, run)
        self.assertNotEqual(names, cloud.fresh_names(self.source, dict(run, id=43)))
        rss = dict(self.feed, name=names[0], id=7)
        packet = dict(self.packet, name=names[1], id=8)
        base, extra = cloud.fresh_assets(dict(self.meta, assets=[*self.meta["assets"], rss, packet]), names)
        self.assertEqual(base, self.meta)
        self.assertEqual(extra, [rss, packet])
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            cloud.fresh_assets(dict(base, assets=[rss, rss, packet]), names)
        with self.assertRaisesRegex(ValueError, "Malformed"):
            cloud.fresh_assets(dict(base, assets=[dict(rss, size=200000), packet]), names)

    def test_archive_rejects_unexpected_file_before_reading(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "fixture.zip"
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("../arbitrary", "x")
            with self.assertRaisesRegex(ValueError, "inventory"):
                cloud.extract_packet(path, Path(folder), self.stem)

    def test_failed_phase_preserves_guard_cycle_and_stopped_profile_before_cleanup(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            destination = root / "artifacts"
            destination.mkdir()
            evidence = root / "original"
            evidence.mkdir()
            stamp = "1796087156360783000"
            try:
                cloud.upgrade.require(False, "Incomplete or duplicate original module preference")
            except ValueError as exc:
                reason = cloud.upgrade.failure_observation("installed", exc)
            self.assertEqual(reason["reason"], "Incomplete or duplicate original module preference")
            self.assertEqual(reason["observerSites"][-1]["function"], "require")
            with self.assertRaises(ValueError) as outside:
                raise ValueError("https://private.invalid/signed")
            error = cloud.upgrade.failure_observation("installed", outside.exception)
            self.assertNotIn("private.invalid", str(error))
            raw = {f"failure-{stamp}.json": reason, f"cycle-1-{stamp}.json": {"exit": {"kernelWaitStatus": 0}},
                   f"stopped-profile-1-{stamp}.json": {"generation": [1, 2]}}
            for name, value in raw.items():
                cloud.upgrade.dump(evidence / name, value)
            (evidence / "unrelated.json").write_text('{"private":true}')
            with patch.object(cloud, "OUTPUT", destination), patch.object(cloud.upgrade, "cmd", side_effect=ValueError("exit 1")):
                with self.assertRaisesRegex(ValueError, "exit 1"):
                    cloud.observe_phase(["observer"], "installed", evidence, timeout=5)
            self.assertEqual({f.name for f in destination.iterdir()}, set(raw))
            for name in raw:
                self.assertEqual((destination / name).read_bytes(), (evidence / name).read_bytes())

    def test_no_working_capability_export(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            destination = root / "artifacts"
            destination.mkdir()
            receipt = root / "before.json"
            with patch.object(cloud, "OUTPUT", destination):
                receipt.write_text(
                    json.dumps({"feed": "https://release-assets.githubusercontent.com/example?sig=simulation"})
                )
                with self.assertRaisesRegex(ValueError, "Private URL"):
                    cloud.safe_copy(receipt)
                self.assertFalse((destination / receipt.name).exists())
                receipt.write_text(json.dumps({"feedSHA256": "0" * 64}))
                cloud.safe_copy(receipt)
                self.assertEqual(json.loads((destination / receipt.name).read_bytes()), {"feedSHA256": "0" * 64})


if __name__ == "__main__":
    unittest.main()
