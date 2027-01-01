#!/usr/bin/env python3
"""Exercise the isolated recovery HTTP fixture, without macOS or a product process.

These checks qualify fault injection and its evidence only. Actual Cancel,
error UI, data preservation and upgrade recovery require the native smoke run.
"""
import hashlib
import http.client
import http.server
import importlib.util
import json
from pathlib import Path
import tempfile
import threading
import time
import unittest

spec = importlib.util.spec_from_file_location("private_upgrade", Path(__file__).with_name("private-upgrade-smoke.py"))
upgrade = importlib.util.module_from_spec(spec)
spec.loader.exec_module(upgrade)


class NotebookNavigationTests(unittest.TestCase):
    def test_uses_actual_library_controls_for_each_build(self):
        for build, initial, actions in [
            (140, "main-nav-library", ["main-nav-library", "settings-nav-memoArchive"]),
            (141, "settings-nav-memoArchive", ["settings-nav-memoArchive"]),
            (141, "main-go-back", ["main-go-back", "settings-nav-memoArchive"]),
            (141, "notebook-editor-document", []),
        ]:
            with self.subTest(build=build, initial=initial):
                driver = upgrade.Upgrade.__new__(upgrade.Upgrade)
                driver.build = str(build)
                driver.app = Path("Nearpane.app")
                seen = []
                def node(ident):
                    active = initial if not seen else ("notebook-editor-document" if seen[-1] == "settings-nav-memoArchive" else "settings-nav-memoArchive")
                    return {"id": active} if ident == active else None
                def press(ident):
                    self.assertIsNotNone(node(ident))
                    seen.append(ident)
                driver.node, driver.press = node, press
                driver.run = lambda *args: self.fail("unexpected reopen")
                self.assertEqual(driver.notebook()["id"], "notebook-editor-document")
                self.assertEqual(seen, actions)


class UpdateNavigationTests(unittest.TestCase):
    def test_reopening_actual_update_page_does_not_press_a_selected_row(self):
        for initial, expected in (("np.update.status", []), ("np.update.daily", []),
                ("settings-nav-app", ["settings-nav-app"]),
                ("main-nav-settings", ["main-nav-settings", "settings-nav-app"])):
            with self.subTest(initial=initial):
                driver = upgrade.Upgrade.__new__(upgrade.Upgrade)
                visible = {initial}
                seen = []
                driver.tree = lambda: visible.copy()
                driver.node = lambda key, rows=None: key if key in (visible if rows is None else rows) else None
                def press(key):
                    self.assertIn(key, visible)
                    seen.append(key)
                    visible.clear()
                    visible.add("np.update.daily" if key == "settings-nav-app" else "settings-nav-app")
                driver.press = press
                driver.settings()
                self.assertEqual(seen, expected)

    def test_published_predecessors_match_frozen_hosts_and_workflow(self):
        root = Path(__file__).resolve().parents[2]
        for build, version in (("141", "0.0.20"), ("143", "0.0.21"), ("145", "0.0.22"), ("147", "0.0.23"), ("149", "0.0.24")):
            with self.subTest(build=build):
                folder = root / "docs/release" / version
                publication = json.loads((folder / "PUBLICATION.json").read_bytes())
                package = json.loads((folder / "UPDATE-RELEASE.json").read_bytes())
                asset = publication["publicHostReadback"]
                self.assertEqual(upgrade.BASELINES[build], (
                    version, publication["sourceRevision"], asset["assetID"], asset["byteCount"],
                    asset["sha256"], package["executableSHA256"]))
        self.assertEqual(upgrade.BASE_BUILD, "149")
        self.assertGreater(int(upgrade.TARGET_BUILD), int(upgrade.BASE_BUILD))
        workflow = (root / ".github/workflows/public-release-000.yml").read_text()
        inputs = workflow.split("upgrade_baseline_build:", 1)[1].split("upgrade_install_mode:", 1)[0]
        self.assertIn(f"default: '{upgrade.BASE_BUILD}'", inputs)
        for build in upgrade.BASELINES:
            self.assertIn(f"'{build}'", inputs.split("options:", 1)[1].splitlines()[0])

    def test_upgrades_preserve_user_menu_location_order_and_disabled_modules(self):
        choices = [dict(id=upgrade.install.TASKS, enabled=True, pinned=False, inStatusMenu=True),
                   dict(id=upgrade.install.SPACE_MANAGEMENT, enabled=False, pinned=False)]
        for source, target in (("145", "147"), ("147", "149"), ("149", "151")):
            with self.subTest(source=source, target=target):
                same = lambda items: upgrade.preserved_choices(choices, items, source, target)
                self.assertTrue(same([choices[0], dict(choices[1], inStatusMenu=False)]))
                self.assertFalse(same([dict(choices[0], inStatusMenu=False), choices[1]]))
                self.assertFalse(same(choices[::-1]))
                self.assertFalse(same([choices[0], dict(choices[1], enabled=True)]))
                self.assertFalse(same(choices[:1]))

    def test_upgrade_only_allows_the_new_disabled_space_preference(self):
        memo = {"id": upgrade.install.NOTEBOOK, "enabled": True, "pinned": False}
        space = {"id": upgrade.install.SPACE_MANAGEMENT, "enabled": False, "pinned": False}
        same = lambda items: upgrade.preserved_choices([memo], items, "143", "145")
        self.assertTrue(same([memo]))
        self.assertTrue(same([memo, space]))
        for invalid in ([space], [memo, space, space], [memo, dict(space, enabled=True)],
                        [memo, dict(space, pinned=True)], [memo, dict(space, id="new")],
                        [dict(memo, pinned=True), space], [memo, dict(space, enabled=0)],
                        [dict(memo, enabled=1)], [memo, dict(space, extra=False)], [memo, memo, space]):
            self.assertFalse(same(invalid))
        self.assertFalse(upgrade.preserved_choices([memo], [memo, space], "145", "146"))
        self.assertFalse(upgrade.preserved_choices([memo], [memo, space], "141", "143"))


class RecoveryTransportTests(unittest.TestCase):
    def test_local_records_are_unambiguous_and_leave_original_hosts_intact(self):
        original = b"127.0.0.1 localhost\n# nearpane.com (unused)"
        self.assertEqual(upgrade.isolated_hosts(original),
                         b"127.0.0.1\tnearpane.com\n::1\tnearpane.com\n" + original)
        for record in [b"::1 nearpane.com", b"127.0.0.1 localhost NEARPANE.COM"]:
            with self.assertRaises(ValueError):
                upgrade.isolated_hosts(original + b"\n" + record)

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="nearpane-recovery-http-")
        self.work = Path(self.temp.name)
        self.feed = b"<rss><channel>fixed signed feed fixture</channel></rss>"
        self.archive = bytes(range(256)) * (16 * 1024)
        (self.work / "appcast.xml").write_bytes(self.feed)
        (self.work / upgrade.TARGET_NAME).write_bytes(self.archive)
        self.archive_path = upgrade.target_path("a" * 40)
        self.set_mode("normal")
        work, route = self.work, self.archive_path
        class Handler(upgrade.UpgradeRequestHandler):
            fixture_work = work
            archive_path = route
            slow_chunk_seconds = .003
            slow_limit_seconds = 3
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": .01})
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=3)
        self.temp.cleanup()

    def set_mode(self, mode):
        pending = self.work / "transfer-mode.pending"
        pending.write_text(json.dumps({"mode": mode}))
        pending.replace(self.work / "transfer-mode.json")

    def request(self, route=None, **headers):
        conn = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=4)
        conn.request("GET", route or self.archive_path, headers={"Host": upgrade.HOSTNAME, **headers})
        return conn, conn.getresponse()

    def finished(self, mode):
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            path = self.work / "requests.jsonl"
            rows = [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []
            matches = [row for row in rows if row.get("event") == "finished" and row.get("mode") == mode
                       and row["path"] == self.archive_path]
            if matches:
                return matches[-1]
            time.sleep(.01)
        self.fail("No final transfer observation for " + mode)

    def assert_originals(self):
        self.assertEqual((self.work / "appcast.xml").read_bytes(), self.feed)
        self.assertEqual((self.work / upgrade.TARGET_NAME).read_bytes(), self.archive)

    def test_normal_transfer_returns_original_bytes_and_matching_digest(self):
        conn, response = self.request()
        self.assertEqual(response.status, 200)
        self.assertEqual(response.read(), self.archive)
        conn.close()
        row = self.finished("normal")
        self.assertTrue(row["complete"])
        self.assertEqual(row["byteCount"], len(self.archive))
        self.assertEqual(row["sha256"], hashlib.sha256(self.archive).hexdigest())
        self.assertFalse(row["clientDisconnected"])
        self.assert_originals()

    def test_http503_changes_only_archive_transport_and_retry_returns_original_bytes(self):
        self.set_mode("unavailable")
        conn, response = self.request()
        self.assertEqual(response.status, 503)
        self.assertNotEqual(response.read(), self.archive)
        conn.close()
        self.assertEqual(self.finished("unavailable")["status"], 503)
        conn, response = self.request(upgrade.FEED_PATH)
        self.assertEqual(response.status, 200)
        self.assertEqual(response.read(), self.feed)
        conn.close()
        self.set_mode("normal")
        conn, response = self.request(Range="bytes=8192-")
        self.assertEqual(response.status, 200)
        self.assertEqual(response.read(), self.archive)
        conn.close()
        self.assert_originals()

    def test_client_cancellation_is_observed_as_disconnected_incomplete_transfer(self):
        self.set_mode("slow")
        conn, response = self.request()
        self.assertEqual(response.read(8192), self.archive[:8192])
        response.close()
        conn.close()
        row = self.finished("slow")
        self.assertFalse(row["complete"])
        self.assertTrue(row["clientDisconnected"])
        self.assertGreater(row["byteCount"], 0)
        self.assertLess(row["byteCount"], len(self.archive))
        self.assertNotIn("stoppedByFixture", row)
        self.assert_originals()

    def test_fixture_mode_change_cannot_masquerade_as_user_cancellation(self):
        self.set_mode("slow")
        conn, response = self.request()
        response.read(8192)
        self.set_mode("unavailable")
        with self.assertRaises(http.client.IncompleteRead):
            response.read()
        conn.close()
        row = self.finished("slow")
        self.assertFalse(row["complete"])
        self.assertFalse(row["clientDisconnected"])
        self.assertEqual(row["stoppedByFixture"], "mode_changed")
        self.assert_originals()

    def test_fixture_serves_no_unpinned_path_host_or_query(self):
        for path, headers in [("/missing", {}), (self.archive_path, {"Host": "example.invalid"}),
                              (self.archive_path + "?other=1", {})]:
            with self.subTest(path=path, headers=headers):
                conn, response = self.request(path, **headers)
                self.assertEqual(response.status, 404)
                response.read()
                conn.close()

    def test_unrecognized_fault_mode_is_rejected(self):
        self.set_mode("replace-archive")
        with self.assertRaisesRegex(ValueError, "Unknown isolated transfer mode"):
            upgrade.transfer_mode(self.work)


if __name__ == "__main__":
    unittest.main()
