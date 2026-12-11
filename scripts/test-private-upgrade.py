#!/usr/bin/env python3
"""Offline rehearsal checks with a synthetic bundle and no signing credentials."""
import base64
import importlib.util
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile

spec = importlib.util.spec_from_file_location("private", Path(__file__).with_name("prepare-private-upgrade.py"))
private = importlib.util.module_from_spec(spec)
spec.loader.exec_module(private)
release, smoke, feed = private.release, private.smoke, private.feed


class RehearsalTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.output = self.directory / "rehearsal"
        self.package = self.directory / "candidate"
        self.source = "a" * 40
        self.zip = self.package / smoke.TARGET_NAME
        info = self.package / "Nearpane.app/Contents/Info.plist"
        info.parent.mkdir(parents=True)
        info.write_bytes(plistlib.dumps(dict(CFBundleIdentifier=smoke.install.HOST, CFBundleVersion=smoke.TARGET_BUILD,
            CFBundleShortVersionString=smoke.TARGET_VERSION, NearpaneReleasePreset=smoke.TARGET_VERSION,
            NearpaneSourceRevision=self.source, NearpaneSourceState="clean")))
        with zipfile.ZipFile(self.zip, "w") as archive:
            archive.write(info, "Nearpane.app/Contents/Info.plist")
        dmg = self.zip.with_suffix(".dmg")
        dmg.write_bytes(b"installer")
        self.report = dict(format=1, version=release.VERSION, build=release.BUILD, sourceRevision=self.source,
            sourceState="clean", signing="DEVELOPER_ID", notarization="ACCEPTED_APP_MODULE_AND_DMG",
            gatekeeper="PASS", app={"test": True}, artifacts={
                p.name: dict(sha256=feed.sha(p), byteCount=p.stat().st_size) for p in (dmg, self.zip)})
        self.save()
        checks = patch.multiple(release, source_state=lambda: (self.source, "clean"),
                                verify_app=lambda app, distribution: {"test": distribution}, cmd=lambda *args: "")
        checks.start()
        self.addCleanup(checks.stop)

    def save(self):
        release.write_json(self.package / "package-verification.json", self.report)

    def test_wrong_source_incomplete_notarization_or_modified_bytes(self):
        for key, value in dict(sourceRevision="b" * 40, sourceState="modified", signing="ADHOC_ENGINEERING_ONLY",
                               notarization="NOT_RUN", gatekeeper="NOT_RUN", app={}).items():
            with self.subTest(key=key), patch.dict(self.report, {key: value}):
                self.save()
                with self.assertRaises(ValueError):
                    private.frozen_target(self.package, self.source)
        self.save()
        self.zip.write_bytes(b"changed")
        with self.assertRaises(ValueError):
            private.frozen_target(self.package, self.source)

    def test_target_and_both_signature_checks_before_local_output(self):
        signature = base64.b64encode(bytes(64)).decode()
        def fake_tool(tools, name, *args):
            if name == "generate_appcast":
                path = args[args.index("-o") + 1]
                url = args[args.index("--download-url-prefix") + 1] + self.zip.name
                path.write_text(f'<rss version="2.0" xmlns:s="{feed.SPARKLE_NS}"><channel><item>'
                    f'<s:version>{smoke.TARGET_BUILD}</s:version><s:shortVersionString>{smoke.TARGET_VERSION}</s:shortVersionString>'
                    f'<s:minimumSystemVersion>26.0</s:minimumSystemVersion><enclosure url="{url}" '
                    f'length="{self.zip.stat().st_size}" s:edSignature="{signature}"/></item></channel></rss>')
        with patch.object(private.sys, "platform", "darwin"), patch.object(feed, "verify_tools") as tools, \
             patch.object(feed, "run_tool", side_effect=fake_tool) as calls:
            result = private.prepare(self.package, self.source, self.directory, self.directory, self.output)
        tools.assert_called_once()
        self.assertEqual([c.args[1] for c in calls.call_args_list], ["generate_appcast", "sign_update", "sign_update"])
        self.assertTrue(all("--verify" in c.args for c in calls.call_args_list[1:]))
        self.assertEqual(calls.call_args_list[-1].args[-1], signature)
        self.assertEqual(result["enclosure"], "https://" + smoke.HOSTNAME + smoke.target_path(self.source))
        self.assertEqual(result["upgrade_feed_sha256"], feed.sha(self.output / smoke.FEED_NAME))
        self.assertEqual(json.loads((self.output / "private-upgrade.json").read_bytes()), result)



class RelaunchObservationTests(unittest.TestCase):
    def make_upgrade(self):
        upgrade = object.__new__(smoke.Upgrade)
        upgrade.active_identity = dict(pid=100,birthSeconds=50,birthMicros=1)
        upgrade.app = Path("/isolated/Applications/Nearpane.app")
        upgrade.runtime_app = upgrade.app
        upgrade.receipt = {"checks":{},"automaticRelaunchClaimed":False}
        upgrade.save = Mock()
        return upgrade

    def test_immediate_install_uses_the_real_control_after_exit_observation_is_armed(self):
        upgrade = self.make_upgrade()
        actions = []
        upgrade.observe_clean_exit = lambda label, action: (actions.append(label), action(upgrade.active_identity))
        upgrade.press = lambda ident: actions.append(ident)
        upgrade.terminate = Mock(side_effect=AssertionError("ordinary Quit must not be sent"))
        upgrade.install_immediately()
        self.assertEqual(actions, ["install-now","np.update.install-now"])
        upgrade.terminate.assert_not_called()
        self.assertFalse(upgrade.receipt["automaticRelaunchClaimed"])

    def test_auto_relaunch_never_calls_open_and_requires_a_new_live_process(self):
        upgrade = self.make_upgrade()
        old = dict(upgrade.active_identity)
        upgrade.launch = Mock(side_effect=AssertionError("manual open must not be sent"))
        upgrade.normal_open = Mock(side_effect=AssertionError("manual open must not be sent"))
        def observe(label, **kwargs):
            self.assertEqual(label,"automatic-relaunch-updated")
            self.assertIsNone(upgrade.active_identity)
            upgrade.active_identity = {**old,"birthMicros":2}
            upgrade.runtime_app = upgrade.app
        upgrade.observe_launch = Mock(side_effect=observe)
        upgrade.reopen_after_replacement(old,123)
        self.assertTrue(upgrade.receipt["automaticRelaunchClaimed"])
        upgrade.launch.assert_not_called()
        upgrade.normal_open.assert_not_called()
        upgrade.receipt["automaticRelaunchClaimed"] = False
        def same_process(label, **kwargs):
            upgrade.active_identity = old
            upgrade.runtime_app = upgrade.app
        upgrade.observe_launch.side_effect = same_process
        with self.assertRaises(ValueError):
            upgrade.reopen_after_replacement(old,123)
        self.assertFalse(upgrade.receipt["automaticRelaunchClaimed"])


if __name__ == "__main__":
    unittest.main()
