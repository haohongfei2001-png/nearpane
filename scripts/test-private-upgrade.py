#!/usr/bin/env python3
"""Offline rehearsal checks with a synthetic bundle and no signing credentials."""
import base64
import importlib.util
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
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


if __name__ == "__main__":
    unittest.main()
